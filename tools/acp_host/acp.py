"""A small ACP (Agent Client Protocol) client: JSON-RPC 2.0 over the agent's stdin/stdout (ONR-14, ONR-16).

One Roof is the client. It advertises no file system and no terminal, so the agent uses its own tools, and every
tool call that needs consent arrives as `session/request_permission`, which goes to `approver` (an Inbox card).
Any other client method the agent tries (fs/*, terminal/*) is refused: One Roof never acts on the agent's behalf
without a card.
"""
from __future__ import annotations

import json
import queue
import subprocess
import threading
import time
from dataclasses import dataclass, field
from typing import Callable

CARD_KINDS = ("Files", "Shell", "Send", "Spend", "Account", "Unknown")

_SEND = ("send", "email", "mail", "message", "reply", "post", "tweet", "publish")
_SPEND = ("buy", "purchase", "pay", "book", "order", "checkout", "subscribe", "charge")
_ACCOUNT = ("account", "password", "login", "sign in", "signin", "settings", "delete account", "token", "oauth")


def card_kind(tool_call: dict) -> str:
    """Which Inbox card a permission request becomes. Unknown kinds still ask (never auto-allowed)."""
    kind = str(tool_call.get("kind") or "").lower()
    title = str(tool_call.get("title") or "").lower()
    if kind == "execute" or "terminal" in title or "shell" in title:
        return "Shell"
    if any(w in title for w in _SPEND):
        return "Spend"
    if any(w in title for w in _SEND):
        return "Send"
    if any(w in title for w in _ACCOUNT):
        return "Account"
    if kind in ("edit", "delete", "move") or any(w in title for w in ("write", "patch", "edit", "delete", "file")):
        return "Files"
    return "Unknown"


@dataclass
class Permission:
    session_id: str
    title: str
    card: str
    tool_call: dict
    options: list[dict]

    def option(self, want: str) -> dict | None:
        """want: 'allow_once' | 'reject_once'. Never picks an 'always' option."""
        for o in self.options:
            k = str(o.get("kind") or o.get("optionId") or "")
            if k == want or k.startswith(want):
                return o
        if want == "reject_once":
            for o in self.options:
                if str(o.get("kind") or "").startswith("reject"):
                    return o
        return None


@dataclass
class Stats:
    started: float = field(default_factory=time.monotonic)
    updates: dict = field(default_factory=dict)
    tool_calls: int = 0
    permissions: list = field(default_factory=list)


class AcpError(RuntimeError):
    pass


class AcpClient:
    def __init__(self, cmd: list[str], env: dict[str, str], cwd: str,
                 approver: Callable[[Permission], str],
                 on_update: Callable[[dict], None] | None = None,
                 log: Callable[[str, dict], None] | None = None,
                 stderr_path: str | None = None):
        self.approver = approver  # returns 'allow_once' | 'deny'
        self.on_update = on_update or (lambda u: None)
        self.log = log or (lambda d, m: None)
        self.stats = Stats()
        err = open(stderr_path, "a") if stderr_path else subprocess.DEVNULL
        self.proc = subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=err,
                                     env=env, cwd=cwd, text=True, bufsize=1)
        self._inbox: queue.Queue = queue.Queue()
        self._id = 0
        self._wlock = threading.Lock()
        threading.Thread(target=self._read, daemon=True, name="acp-reader").start()

    # --- wire --------------------------------------------------------------------------------------------
    def _read(self):
        assert self.proc.stdout
        for line in self.proc.stdout:
            line = line.strip()
            if not line:
                continue
            try:
                m = json.loads(line)
            except ValueError:
                self.log("in-raw", {"line": line[:500]})
                continue
            self.log("in", m)
            self._inbox.put(m)
        self._inbox.put(None)

    def _send(self, m: dict):
        self.log("out", m)
        with self._wlock:
            assert self.proc.stdin
            self.proc.stdin.write(json.dumps(m) + "\n")
            self.proc.stdin.flush()

    def request(self, method: str, params: dict, timeout: float = 600) -> dict:
        self._id += 1
        i = self._id
        self._send({"jsonrpc": "2.0", "id": i, "method": method, "params": params})
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            try:
                m = self._inbox.get(timeout=0.5)
            except queue.Empty:
                continue
            if m is None:
                raise AcpError(f"the agent exited during {method}")
            if m.get("id") == i and "method" not in m:
                if "error" in m:
                    raise AcpError(f"{method}: {m['error'].get('message', m['error'])}")
                return m.get("result") or {}
            self._handle(m)
        raise AcpError(f"timeout after {timeout:.0f}s on {method}")

    def _handle(self, m: dict):
        meth = m.get("method")
        if meth == "session/update":
            u = (m.get("params") or {}).get("update") or {}
            k = u.get("sessionUpdate", "?")
            self.stats.updates[k] = self.stats.updates.get(k, 0) + 1
            if k == "tool_call":
                self.stats.tool_calls += 1
            self.on_update(u)
        elif meth == "session/request_permission":
            p = m.get("params") or {}
            tc = p.get("toolCall") or {}
            perm = Permission(session_id=str(p.get("sessionId", "")), title=str(tc.get("title") or p.get("title") or "an action"),
                              card=card_kind(tc), tool_call=tc, options=list(p.get("options") or []))
            try:
                answer = self.approver(perm)
            except Exception:
                answer = "deny"  # no answer means no
            pick = perm.option("allow_once") if answer == "allow_once" else perm.option("reject_once")
            outcome = {"outcome": "selected", "optionId": pick["optionId"]} if pick else {"outcome": "cancelled"}
            self.stats.permissions.append({"title": perm.title, "card": perm.card, "answer": answer})
            self._send({"jsonrpc": "2.0", "id": m["id"], "result": {"outcome": outcome}})
        elif "id" in m and meth:
            self._send({"jsonrpc": "2.0", "id": m["id"],
                        "error": {"code": -32601, "message": f"One Roof does not offer {meth} to this agent"}})

    # --- ACP calls -----------------------------------------------------------------------------------------
    def initialize(self) -> dict:
        return self.request("initialize", {
            "protocolVersion": 1,
            "clientCapabilities": {"fs": {"readTextFile": False, "writeTextFile": False}, "terminal": False},
            "clientInfo": {"name": "one-roof", "version": "acp-host-0.1"}}, timeout=600)   # a first start installs its runtime

    def new_session(self, cwd: str) -> dict:
        return self.request("session/new", {"cwd": cwd, "mcpServers": []}, timeout=120)

    def prompt(self, session_id: str, text: str) -> dict:
        return self.request("session/prompt", {"sessionId": session_id, "prompt": [{"type": "text", "text": text}]})

    def cancel(self, session_id: str):
        self._send({"jsonrpc": "2.0", "method": "session/cancel", "params": {"sessionId": session_id}})

    def close(self):
        try:
            if self.proc.stdin:
                self.proc.stdin.close()
            self.proc.wait(timeout=10)
        except Exception:
            self.proc.terminate()

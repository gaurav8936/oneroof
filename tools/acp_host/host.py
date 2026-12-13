#!/usr/bin/env python3
"""One Roof's ACP host for Hermes Agent (ONR-HERMES-POC): the process a Hermes session runs in roofd.

    roof hermes [--profile NAME] [--cwd DIR]        (starts a One Roof session running this)
    python3 host.py --profile default               (what that session runs)

- Starts the capped model gateway; Hermes only ever sees its loopback URL and a throwaway token.
- Writes Hermes' locked config (no terminal tool, manual approvals, no update checks) and starts it with a clean env.
- Speaks ACP to it; your lines in this session are its prompts; its words stream back here.
- Every permission it asks for becomes a typed card in One Roof's Inbox (Mac, iPhone, iPad): Allow once or Deny.
- Reports Working / Ready to One Roof (OSC 7501), keeps receipts and a per-call cost ledger, prints cost per turn.

Profile: ~/Library/Application Support/One Roof/agents/hermes/<profile>/profile.json (written with defaults the first
time; edit it to change the model, the cap or the key file). Standard library only.
"""
from __future__ import annotations

import argparse
import base64
import datetime as dt
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
from acp_host import acp, gateway, launch  # noqa: E402

APP_SUPPORT = Path.home() / "Library" / "Application Support" / "One Roof"
# Defaults for a new profile. Point install_dir at a Hermes Agent checkout (NousResearch/hermes-agent, MIT) and
# key_file at a file holding your model key; the key never leaves this Mac's gateway.
DEFAULT_PROFILE = {
    "install_dir": str(Path.home() / "hermes-agent"),
    "runtime_dir": str(Path.home() / "hermes-agent" / ".hermes-runtime"),
    "upstream": "https://api.fireworks.ai/inference/v1",
    "key_file": str(Path.home() / ".config" / "oneroof" / "hermes-model-key.txt"),
    "key_prefix": "fw_",
    "model": "accounts/fireworks/models/deepseek-v4p1-flash",
    "allow_models": ["accounts/fireworks/models/deepseek-v4p1-flash"],
    "price_in": 3.0,
    "price_out": 10.0,
    "cap_usd_day": 2.0,
    "toolsets": ["web", "file", "todo"],
}

DIM, BOLD, RESET = "\033[2m", "\033[1m", "\033[0m"


def out(s: str = "", end: str = "\n"):
    sys.stdout.write(s + end)
    sys.stdout.flush()


def osc7501(state: str, msg: str | None = None):
    """Tell One Roof what this session is doing (ProgramStatus): working / idle / done."""
    fields = [f"state={state}", "app=" + base64.b64encode(b"Hermes").decode()]
    if msg:
        fields.append("msg=" + base64.b64encode(msg[:1500].encode()).decode())
    sys.stdout.write("\033]7501;" + ":".join(fields) + "\a")
    sys.stdout.flush()


def receipt(row: dict):
    d = APP_SUPPORT / "receipts"
    d.mkdir(parents=True, exist_ok=True)
    row = {**row, "ts": time.time(), "session": os.environ.get("ONEROOF_SESSION", "")}
    with (d / f"{dt.date.today().isoformat()}.jsonl").open("a") as f:
        f.write(json.dumps(row, sort_keys=True) + "\n")


def load_profile(name: str) -> tuple[Path, dict]:
    d = APP_SUPPORT / "agents" / "hermes" / name
    d.mkdir(parents=True, exist_ok=True)
    p = d / "profile.json"
    if not p.exists():
        p.write_text(json.dumps(DEFAULT_PROFILE, indent=2) + "\n")
    prof = {**DEFAULT_PROFILE, **json.loads(p.read_text())}
    return d, prof


class Host:
    def __init__(self, profile_name: str, cwd: str):
        self.dir, self.prof = load_profile(profile_name)
        self.profile_name = profile_name
        self.cwd = cwd
        self.turn_calls: list[dict] = []
        self.last_text = ""
        self.roofd = os.environ.get("ONEROOF_ROOFD_BIN") if os.environ.get("ONEROOF_SESSION") else None
        self.metrics = self.dir / "metrics.jsonl"

    # --- cards ----------------------------------------------------------------------------------------------
    def approver(self, perm: acp.Permission) -> str:
        detail = perm.tool_call.get("rawInput") or perm.tool_call.get("content") or {}
        detail_text = detail if isinstance(detail, str) else json.dumps(detail, indent=2)
        why = self.last_text.strip().splitlines()[-1][:600] if self.last_text.strip() else ""
        title = f"Hermes wants to: {perm.title}"[:280]
        out(f"\n{BOLD}[{perm.card} card]{RESET} {perm.title}")
        t0 = time.monotonic()
        if self.roofd:
            out(f"{DIM}  waiting for you in One Roof's Inbox (Mac or phone): Allow once or Deny…{RESET}")
            with tempfile.NamedTemporaryFile("w", suffix=".txt", delete=False) as f:
                f.write(detail_text[:20000])
            try:
                r = subprocess.run([self.roofd, "ask", "--title", title, "--kind", perm.card, "--why", why or "Hermes needs this to carry on.",
                                    "--detail-file", f.name, "--source", "Hermes", "--timeout", "1800", "--json"],
                                   capture_output=True, text=True, timeout=1900)
                ans = json.loads(r.stdout.strip().splitlines()[-1]).get("answer", "deny") if r.stdout.strip() else "deny"
                if r.returncode == 5:
                    out(f"  {r.stderr.strip()}")
            except Exception as e:
                out(f"  could not reach One Roof ({e}); treated as Deny")
                ans = "deny"
            finally:
                os.unlink(f.name)
        else:
            out(f"{DIM}  (not inside One Roof: answer here){RESET}")
            try:
                ans = "allow_once" if input("  Allow once? [y/N] ").strip().lower() in ("y", "yes") else "deny"
            except EOFError:
                ans = "deny"
        ans = "allow_once" if ans == "allow_once" else "deny"
        ms = int((time.monotonic() - t0) * 1000)
        out(f"  → {'allowed once' if ans == 'allow_once' else 'denied'} {DIM}({ms / 1000:.1f} s){RESET}")
        receipt({"event": "permission", "agent": "hermes", "card": perm.card, "title": perm.title, "answer": ans, "wait_ms": ms})
        return ans

    # --- rendering ------------------------------------------------------------------------------------------
    def on_update(self, u: dict):
        k = u.get("sessionUpdate")
        if k == "agent_message_chunk":
            t = (u.get("content") or {}).get("text", "")
            self.last_text += t
            sys.stdout.write(t)
            sys.stdout.flush()
        elif k == "tool_call":
            out(f"\n{DIM}▸ {u.get('title', 'a tool')}{RESET}")
            receipt({"event": "tool_call", "agent": "hermes", "title": u.get("title"), "kind": u.get("kind")})
        elif k == "tool_call_update" and u.get("status") in ("completed", "failed"):
            mark = "✓" if u.get("status") == "completed" else "✕"
            out(f"{DIM}  {mark} {u.get('title') or ''}{RESET}")

    def on_call(self, row: dict):
        self.turn_calls.append(row)
        receipt({"event": "model_call", "agent": "hermes", "model": row.get("model"), "cost": row.get("cost"),
                 "status": row.get("status"), "ms": row.get("ms"), "refused": row.get("refused")})

    # --- run ------------------------------------------------------------------------------------------------
    def run(self) -> int:
        p = self.prof
        install = Path(p["install_dir"]).expanduser()
        try:
            toolsets = launch.hermes_toolsets(p.get("toolsets"))
            # Tests run a fake ACP agent in Hermes' place (tests/acp_host); never set in a real session.
            fake = os.environ.get("ONEROOF_ACP_TEST_AGENT")
            cmd = json.loads(fake) if fake else launch.hermes_command(install)
        except (ValueError, FileNotFoundError) as e:
            out(f"Hermes can't start: {e}\nEdit {self.dir / 'profile.json'}")
            return 2
        cfg = gateway.GatewayConfig(upstream=p["upstream"], key_file=p["key_file"], key_prefix=p.get("key_prefix", ""),
                                    cap_usd_day=float(p["cap_usd_day"]), allow_models=list(p.get("allow_models") or []),
                                    price_in=float(p.get("price_in") or 0), price_out=float(p.get("price_out") or 0))
        try:
            gw = gateway.Gateway(cfg, gateway.Ledger(self.dir / "ledger"), on_call=self.on_call).start()
        except (OSError, ValueError) as e:
            out(f"The gateway can't read the model key ({e}).\nPoint key_file in {self.dir / 'profile.json'} at your key file.")
            return 2
        home = self.dir / "home"
        launch.write_hermes_config(home, model=p["model"], base_url=gw.base_url, api_key=gw.token, toolsets=toolsets)
        bal = gw.balance()
        spent = gw.ledger.spent_today()
        out(f"{BOLD}Hermes{RESET} · profile {self.profile_name} · {p['model'].split('/')[-1]}")
        out(f"{DIM}tools: {', '.join(toolsets)} · no terminal (One Roof keeps Shell) · every consequence asks in the Inbox{RESET}")
        out(f"{DIM}cap ${cfg.cap_usd_day:.2f}/day · spent today ${spent:.4f} · provider balance "
            f"{'unknown (no balance API)' if bal is None else f'${bal:.2f}'}{RESET}")
        if bal is not None and bal <= 0:
            out(f"{BOLD}The provider account balance is empty: model calls will fail until it is topped up.{RESET}")
        osc7501("working", "Starting Hermes")
        out(f"{DIM}starting Hermes (the first start on a Mac installs its runtime: a few minutes)…{RESET}")
        t0 = time.monotonic()
        env = launch.hermes_env(home, gw.base_url, gw.token, runtime_dir=Path(p["runtime_dir"]).expanduser())
        logs = self.dir / "logs"
        logs.mkdir(exist_ok=True)
        stamp = dt.datetime.now().strftime("%Y%m%d-%H%M%S")
        logf = (logs / f"{stamp}.jsonl").open("a")

        def log(direction, m):
            logf.write(json.dumps({"t": round(time.monotonic() - t0, 3), "dir": direction, "msg": m}) + "\n")
            logf.flush()

        client = acp.AcpClient(cmd, env, cwd=str(install), approver=self.approver, on_update=self.on_update, log=log,
                               stderr_path=str(logs / f"{stamp}.stderr"))
        try:
            client.initialize()
            sid = client.new_session(self.cwd)["sessionId"]
        except acp.AcpError as e:
            out(f"Hermes did not start: {e} (log: {logs / (stamp + '.stderr')})")
            osc7501("error", "Hermes did not start")
            return 1
        start_ms = int((time.monotonic() - t0) * 1000)
        with self.metrics.open("a") as f:
            f.write(json.dumps({"ts": time.time(), "event": "start", "start_ms": start_ms}) + "\n")
        out(f"{DIM}ready in {start_ms / 1000:.1f} s · working folder {self.cwd} · type a request; /cost, /quit{RESET}\n")
        osc7501("idle")
        while True:
            try:
                line = input("› ").strip()
            except EOFError:
                break
            except KeyboardInterrupt:
                out("")
                continue
            if not line:
                continue
            if line in ("/quit", "/exit"):
                break
            if line == "/cost":
                rows = gw.ledger.rows()
                out(f"today: {len(rows)} model calls · ${gw.ledger.spent_today():.4f} of ${cfg.cap_usd_day:.2f}")
                continue
            self.turn_calls, self.last_text = [], ""
            osc7501("working", line[:200])
            t = time.monotonic()
            try:
                r = client.prompt(sid, line)
            except KeyboardInterrupt:
                client.cancel(sid)
                out("\n(cancelled)")
                osc7501("idle")
                continue
            except acp.AcpError as e:
                out(f"\nHermes stopped: {e}")
                osc7501("error", str(e)[:200])
                break
            secs = time.monotonic() - t
            cost = sum(float(c.get("cost") or 0) for c in self.turn_calls)
            toks = sum((c.get("prompt_tokens") or 0) + (c.get("completion_tokens") or 0) for c in self.turn_calls)
            refused = [c for c in self.turn_calls if c.get("refused")]
            out(f"\n{DIM}— {r.get('stopReason', 'done')} · {secs:.1f} s · {len(self.turn_calls)} model calls · {toks:,} tokens · "
                f"${cost:.4f} · today ${gw.ledger.spent_today():.4f} of ${cfg.cap_usd_day:.2f}{RESET}")
            if refused:
                out(f"{BOLD}One Roof refused {len(refused)} call(s): {refused[-1]['refused']}.{RESET}")
            with self.metrics.open("a") as f:
                f.write(json.dumps({"ts": time.time(), "event": "turn", "secs": round(secs, 2), "calls": len(self.turn_calls),
                                    "tokens": toks, "cost": round(cost, 6)}) + "\n")
            last = self.last_text.strip().splitlines()[-1] if self.last_text.strip() else "Hermes finished."
            osc7501("done", last)
        client.close()
        gw.stop()
        osc7501("clear")
        return 0


def main():
    ap = argparse.ArgumentParser(prog="roof hermes")
    ap.add_argument("--profile", default="default")
    ap.add_argument("--cwd", default=os.getcwd())
    a = ap.parse_args()
    shutil.get_terminal_size()
    sys.exit(Host(a.profile, a.cwd).run())


if __name__ == "__main__":
    main()

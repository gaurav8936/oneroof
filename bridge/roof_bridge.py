#!/usr/bin/python3
"""roof-bridge · LAB-2356 · One Roof on iPhone.

A small HTTP front for roofd's control socket, so the One Roof iPhone app can see the sessions running on this Mac,
start one, read its screen and answer it. The phone talks to this Mac directly (home Wi-Fi, or Tailscale later),
never through a server.

Every request needs `Authorization: Bearer <token>`; the token lives in ~/.config/oneroof/bridge-token (0600) and
reaches the phone by the pairing QR (bridge/pair.sh). Standard library only, so it runs on the system Python 3.9.

    /usr/bin/python3 roof_bridge.py [--port 3972]
"""
import argparse
import calendar
import base64
import hashlib
import hmac
import struct
import threading
import json
import os
import re
import secrets
import shlex
import sqlite3
import plistlib
import socket
import subprocess
import sys
import time
import uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

VERSION = "0.4.0"
HOME = os.path.expanduser("~")
PROJECTS = os.path.join(HOME, "Projects")
SUPPORT = os.path.join(HOME, "Library/Application Support/One Roof")
ROOFD_DIR = os.environ.get("ROOFD_DIR") or os.path.join(SUPPORT, "roofd")
STORE = os.environ.get("ROOF_STORE") or os.path.join(SUPPORT, "sessions.sqlite")
PHONE_SEATS = os.path.join(SUPPORT, "bridge", "phone-seats.json")
CONTROL = os.path.join(ROOFD_DIR, "roofd.sock")
TOKEN_PATH = os.path.join(HOME, ".config/oneroof/bridge-token")
ID_RE = re.compile(r"^[A-Za-z0-9_-]{1,40}$")

# Keys the phone can press: what a terminal sends for each.
KEYS = {
    "enter": "\r", "esc": "\x1b", "tab": "\t", "shift-tab": "\x1b[Z", "up": "\x1b[A", "down": "\x1b[B",
    "left": "\x1b[D", "right": "\x1b[C", "ctrl-c": "\x03", "backspace": "\x7f",
}
# The Mac's agents and seats (bridge 0.4.0, LAB-2514/2516): the same list, badges and launch as One Roof's own
# (OneRoofCore AgentAccounts.swift, Theme.swift, PermissionMode.swift, Stickers.swift; Board.swift for the groups).
KINDS = ["claude", "codex", "kimi", "gemini", "agy", "opencode", "goose"]
NAMES = {"claude": "Claude", "codex": "Codex", "kimi": "Kimi", "gemini": "Gemini", "agy": "Antigravity",
         "opencode": "OpenCode", "goose": "Goose", "shell": "Terminal"}
SINGLE = {"agy", "opencode", "goose"}   # one account only
MONO = {"codex": "CX", "kimi": "KM", "gemini": "GM", "agy": "AG", "opencode": "OC", "goose": "GS", "shell": ">_"}
MONO_N = {"claude": "C", "codex": "X", "gemini": "G", "kimi": "K"}
FILL = {"claude1": "#FF9F0A", "claude2": "#FFD60A", "codex": "#30D158", "kimi": "#BF5AF2", "gemini": "#0A84FF",
        "agy": "#FF375F", "opencode": "#00A6A6", "goose": "#D4A017", "shell": "#C7C7CC"}
ACCOUNT_ENV = {"claude": ("CLAUDE_CONFIG_DIR", ".claude-%d"), "codex": ("CODEX_HOME", ".codex-%d"),
               "gemini": ("GEMINI_CLI_HOME", ".gemini-home-%d"), "kimi": ("KIMI_CODE_HOME", ".kimi-code-%d")}
PERMISSION_ARGS = {
    ("claude", "manual"): ["--permission-mode", "manual"], ("claude", "plan"): ["--permission-mode", "plan"],
    ("claude", "auto"): ["--permission-mode", "auto"], ("claude", "full"): ["--dangerously-skip-permissions"],
    ("codex", "manual"): ["--ask-for-approval", "on-request"],
    ("codex", "plan"): ["--sandbox", "read-only", "--ask-for-approval", "on-request"],
    ("codex", "auto"): ["--approve-for-me"], ("codex", "full"): ["--dangerously-bypass-approvals-and-sandbox"],
    ("kimi", "plan"): ["--plan"], ("kimi", "auto"): ["--yolo"], ("kimi", "full"): ["--auto"],
    ("gemini", "manual"): ["--approval-mode", "default"], ("gemini", "plan"): ["--approval-mode", "plan"],
    ("gemini", "auto"): ["--approval-mode", "yolo"], ("gemini", "full"): ["--approval-mode", "yolo"],
    ("agy", "plan"): ["--mode", "plan"], ("agy", "auto"): ["--mode", "auto"], ("agy", "full"): ["--dangerously-skip-permissions"],
}
# Stickers: id → (label, bold chip fill). "next" and "dnu" are lifecycles, never shown as chips.
STICKERS = {
    "next": ("Next", "#E8590C"), "wip": ("WIP", "#1A6FE0"), "parked": ("Parked", "#5E6068"),
    "important": ("Important", "#DC3B3B"), "blocked": ("Blocked", "#8341C9"), "review": ("Review", "#0E8F87"),
    "idea": ("Idea", "#F5B800"), "bug": ("Bug", "#D12E7A"), "research": ("Research", "#4652D9"),
    "shipped": ("Shipped", "#1F9D55"), "dnu": ("Do not use", "#5E6068"),
}
CUSTOM_FILLS = ["#E8590C", "#1A6FE0", "#DC3B3B", "#8341C9", "#0E8F87", "#F5B800", "#D12E7A", "#4652D9", "#1F9D55"]
GROUP_RANK = {"pinned": -1, "needsYou": 0, "active": 1, "next": 4, "planned": 5, "exited": 6, "dnu": 7}
TIER_RANK = {"now": 0, "parked": 1, "shipped": 2}


def token():
    """The bridge token, made on first run."""
    if os.path.exists(TOKEN_PATH):
        with open(TOKEN_PATH) as f:
            t = f.read().strip()
        if t:
            return t
    os.makedirs(os.path.dirname(TOKEN_PATH), exist_ok=True)
    t = secrets.token_urlsafe(32)
    fd = os.open(TOKEN_PATH, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w") as f:
        f.write(t + "\n")
    return t


class RoofdError(Exception):
    pass


def roofd(method, params=None, timeout=8):
    """One request on roofd's control socket: a JSON line out, a JSON line back."""
    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    s.settimeout(timeout)
    try:
        s.connect(CONTROL)
    except OSError:
        s.close()
        raise RoofdError("roofd is not running on this Mac (open One Roof)")
    try:
        s.sendall(json.dumps({"method": method, "params": params or {}}).encode() + b"\n")
        buf = b""
        while not buf.endswith(b"\n"):
            chunk = s.recv(65536)
            if not chunk:
                break
            buf += chunk
    finally:
        s.close()
    try:
        reply = json.loads(buf.decode("utf-8", "replace"))
    except ValueError:
        raise RoofdError("bad reply from roofd")
    if isinstance(reply, dict) and reply.get("error"):
        raise RoofdError(reply["error"])
    return reply


def _out(argv):
    try:
        return subprocess.run(argv, capture_output=True, text=True, timeout=3).stdout.strip()
    except Exception:
        return ""


PORT = 3972   # set from --port in main()


def addresses():
    """This Mac's addresses for the phone, as pair.sh builds them (LAB-2503): name.local, Wi-Fi/Ethernet IPs and the
    Tailscale IP. The phone adds new ones to its pairing, so one paired before Tailscale learns the away-from-home route."""
    hosts = []
    local = _out(["scutil", "--get", "LocalHostName"])
    if local:
        hosts.append("%s.local:%d" % (local, PORT))
    for iface in ("en0", "en1"):
        ip = _out(["ipconfig", "getifaddr", iface])
        if ip:
            hosts.append("%s:%d" % (ip, PORT))
    for ts in ("/usr/local/bin/tailscale", "/opt/homebrew/bin/tailscale", "/Applications/Tailscale.app/Contents/MacOS/Tailscale"):
        if os.path.exists(ts):
            ip = _out([ts, "ip", "-4"]).splitlines()
            if ip and ip[0]:
                hosts.append("%s:%d" % (ip[0], PORT))
                break
    return hosts


def ink(fill):
    """White or near-black, whichever reads better on `fill`."""
    h = fill.lstrip("#")
    r, g, b = (int(h[i:i + 2], 16) / 255.0 for i in (0, 2, 4))
    lin = [c / 12.92 if c <= 0.03928 else ((c + 0.055) / 1.055) ** 2.4 for c in (r, g, b)]
    lum = 0.2126 * lin[0] + 0.7152 * lin[1] + 0.0722 * lin[2]
    return "#FFFFFF" if (1.05 / (lum + 0.05)) >= ((lum + 0.05) / (0.0107 + 0.05)) else "#1B1C20"


def sticker(tag):
    key = tag.strip().lower()
    for sid, (label, fill) in STICKERS.items():
        if key in (sid, label.lower()):
            return {"id": sid, "label": label, "fill": fill, "ink": ink(fill)}
    hsh = 0x811C9DC5
    for ch in key.encode():
        hsh = ((hsh ^ ch) * 0x01000193) & 0xFFFFFFFF
    fill = CUSTOM_FILLS[hsh % len(CUSTOM_FILLS)]
    return {"id": key, "label": tag.strip(), "fill": fill, "ink": ink(fill)}


_settings_cache = [0.0, {}]


def settings():
    """One Roof's settings (UserDefaults io.github.gaurav8936.oneroof, key `settings`: JSON in plist data)."""
    if time.time() - _settings_cache[0] < 10:
        return _settings_cache[1]
    out = {}
    try:
        raw = subprocess.run(["/usr/bin/defaults", "export", "io.github.gaurav8936.oneroof", "-"],
                             capture_output=True, timeout=4).stdout
        blob = plistlib.loads(raw).get("settings")
        if isinstance(blob, bytes):
            blob = blob.decode("utf-8", "replace")
        if isinstance(blob, str):
            out = json.loads(blob)
    except Exception:
        out = {}
    _settings_cache[:] = [time.time(), out]
    return out


def account_number(agent, account):
    if not account:
        return 1
    if agent == "claude":
        return 2 if "2" in account else 1
    m = re.search(r"(\d+)$", account)
    return int(m.group(1)) if m else 1


def badge(agent, number):
    """The row's seat square: monogram and fill (SeatMark)."""
    if agent is None or agent == "shell":
        return {"mono": ">_", "fill": FILL["shell"], "ink": "#1C1C1E"}
    if agent == "claude":
        fill = FILL["claude2"] if number == 2 else FILL["claude1"]
        mono = "C%d" % number
    else:
        fill = FILL.get(agent, "#8E8E93")
        mono = MONO.get(agent, agent[:2].upper()) if number == 1 else "%s%d" % (MONO_N.get(agent, agent[:1].upper()), number)
    return {"mono": mono, "fill": fill, "ink": "#1C1C1E"}


def seats():
    """The Mac's New session cards, in its order: each agent's accounts, then Terminal (AgentAccounts.effective)."""
    st = settings()
    removed = set(st.get("removedAccounts") or [])
    by_id = {}

    def add(agent, number, label=None):
        sid = "%s%d" % (NAMES[agent], number)
        by_id[sid] = {"id": sid, "agent": agent, "number": number, "label": label or sid}

    for k in KINDS:
        add(k, 1)
    if os.path.isdir(os.path.join(HOME, ".claude-2")) and "Claude2" not in removed:
        add("claude", 2)
    for a in st.get("accounts") or []:
        k, n = a.get("agent"), int(a.get("number") or 1)
        if k not in KINDS or (n > 1 and (k in SINGLE or "%s%d" % (NAMES[k], n) in removed)):
            continue
        add(k, n, a.get("label") or None)
    out = sorted(by_id.values(), key=lambda a: (KINDS.index(a["agent"]), a["number"]))
    modes = st.get("permissionModes") or {}
    for a in out:
        a["name"] = NAMES[a["agent"]]
        a["badge"] = badge(a["agent"], a["number"])
        a["permission"] = modes.get(a["agent"], "")
    out.append({"id": "Terminal", "agent": "shell", "number": 1, "label": "Terminal", "name": "Terminal",
                "badge": badge("shell", 1), "permission": ""})
    return out


def _phone_seats():
    try:
        with open(PHONE_SEATS) as f:
            return json.load(f)
    except (OSError, ValueError):
        return {}


def _remember_phone_seat(sid, seat):
    m = _phone_seats()
    m[sid] = seat
    os.makedirs(os.path.dirname(PHONE_SEATS), exist_ok=True)
    tmp = PHONE_SEATS + ".tmp"
    with open(tmp, "w") as f:
        json.dump(dict(list(m.items())[-200:]), f)
    os.replace(tmp, PHONE_SEATS)


def _iso(v):
    if not v:
        return None
    try:
        return calendar.timegm(time.strptime(v[:19], "%Y-%m-%dT%H:%M:%S"))
    except (ValueError, TypeError):
        return None


def store():
    """The Mac's saved sessions and their captions (read only)."""
    try:
        db = sqlite3.connect("file:%s?mode=ro" % STORE, uri=True, timeout=2)
    except sqlite3.Error:
        return [], {}
    try:
        rows = []
        for (blob,) in db.execute("select json from sessions"):
            try:
                rows.append(json.loads(blob))
            except ValueError:
                pass
        try:
            caps = {sid: text for sid, text in db.execute("select session_id, text from captions")}
        except sqlite3.Error:
            caps = {}
        return rows, caps
    except sqlite3.Error:
        return [], {}
    finally:
        db.close()


def short_place(cwd):
    c = (cwd or "").replace(HOME, "~", 1)
    if c in ("", "~/Projects", "~/Projects/"):
        return "workspace root"
    return c[len("~/Projects/"):] if c.startswith("~/Projects/") else c


def board():
    """The Mac's Sessions list (Board.merge + the V2 column's rules): one row per saved session that is not archived,
    plus every live roofd session the Mac has not saved (e.g. phone- ones)."""
    live = {s.get("id"): s for s in roofd("list").get("sessions", [])}
    saved, caps = store()
    now = time.time()
    phone_seats = _phone_seats()
    out, seen = [], set()

    def row(base, d, r):
        tags = [t for t in (d.get("tags") or []) if t.strip().lower() not in ("next", "dnu", "do not use")]
        tl = [t.strip().lower() for t in (d.get("tags") or [])]
        agent = d.get("agent") if d else (r or {}).get("agent")
        is_shell = agent in (None, "shell")
        lifecycle = d.get("lifecycle") or ""
        launched = _iso(d.get("launchedAt"))
        if r is not None and not r.get("exited"):
            st = r.get("status") or "unknown"
            group = "needsYou" if (st == "blocked" or (r.get("question") or "")) and not is_shell else "active"
        elif d and d.get("herdrAgent") and launched and not (lifecycle == "doNotUse" or now - launched < 10):
            group = "exited"
        elif d and lifecycle == "doNotUse":
            group = "dnu"
        elif d and not d.get("herdrAgent"):
            group = "next" if lifecycle == "next" else "planned"
        else:
            group = "exited" if r is None or r.get("exited") else "active"
        if lifecycle == "doNotUse" and group != "exited":
            group = "dnu"
        tier = "parked" if "parked" in tl else ("shipped" if "shipped" in tl else "now")
        pinned = bool(d.get("pinned"))
        account = d.get("account") if d else None
        if not account and r is not None:
            account = phone_seats.get(r.get("id"))
        number = account_number(agent, account)
        last = (r or {}).get("active") or launched or _iso(d.get("createdAt")) or 0
        old = group == "exited" and not pinned and now - (launched or last or 0) > 86400
        cap = caps.get(d.get("id")) if d else None
        if group == "exited":
            caption = "Exited"
        elif cap:
            caption = cap
        elif group == "needsYou":
            caption = "Needs you" + (" · " + r.get("question") if r and r.get("question") else "")
        elif group in ("planned", "next"):
            caption = (d.get("objective") or d.get("openingMessage") or ("Up next" if group == "next" else "Planned"))[:90]
        elif group == "dnu":
            caption = "Parked · do not use"
        elif is_shell:
            caption = base.get("cwd") or "Terminal"
        else:
            caption = (r or {}).get("title") or "no caption yet"
        seat_name = account or NAMES.get(agent or "shell", (agent or "").capitalize())
        cwd = base.get("cwd") or ""
        if d and not cwd:
            cwd = (d.get("repoPath") or "").replace(HOME, "~", 1)
        base.update({
            "name": base["label"], "uuid": d.get("id") if d else None, "group": "pinned" if pinned else group,
            "tier": tier, "tags": [sticker(t) for t in tags], "workstream": (d.get("workstream") or "") if d else "",
            "caption": caption, "badge": badge(agent, number), "seat": seat_name, "pinned": pinned, "old": old,
            "isShell": is_shell, "live": r is not None and not r.get("exited"), "place": short_place(cwd),
            "lastActive": last, "ticket": (d.get("ticket") or "") if d else "",
        })
        if group == "exited":
            base["exited"] = True
            base["status"] = "exited"
        return base

    for d in saved:
        rid = d.get("herdrAgent")
        r = live.get(rid) if rid else None
        if rid:
            seen.add(rid)
        if d.get("archived"):
            continue
        if r is not None:
            base = summary(r)
            base["label"] = d.get("name") or base["label"]
        else:
            base = {"id": rid or "store-" + (d.get("id") or "")[:8].lower(), "label": d.get("name") or "Session",
                    "title": "", "agent": d.get("agent") if d.get("agent") != "shell" else None, "status": "exited",
                    "question": "", "cwd": (d.get("repoPath") or "").replace(HOME, "~", 1), "active": None,
                    "created": _iso(d.get("createdAt")), "attached": False, "exited": True, "fromPhone": False}
        out.append(row(base, d, r))
    for rid, r in live.items():
        if rid in seen:
            continue
        base = summary(r)
        if base["fromPhone"]:
            base["label"] = re.sub(r" \(phone\)$", "", base["label"]) + " · iPhone"
        out.append(row(base, {}, r))

    def key(x):
        names = [t["id"] for t in x["tags"]]
        hot = 0 if ("wip" in names or "important" in names) and x["tier"] == "now" else 1
        return (GROUP_RANK.get(x["group"], 9), TIER_RANK.get(x["tier"], 9) if x["group"] in ("active", "pinned") else 0,
                hot, x["name"].lower())
    out.sort(key=key)
    return out


def summary(info):
    """What the phone needs from one session's info."""
    exited = info.get("exited")
    status = "exited" if exited else (info.get("status") or "unknown")
    cwd = info.get("work") or info.get("pwd") or info.get("cwd") or ""
    if cwd.startswith("file://"):
        cwd = urlparse(cwd).path
    return {
        "id": info.get("id"), "label": info.get("label") or info.get("title") or info.get("id"),
        "title": info.get("title") or "", "agent": info.get("agent"), "status": status,
        "question": info.get("question") or "", "cwd": cwd.replace(HOME, "~", 1) if cwd else "",
        "active": info.get("active"), "created": info.get("created"), "attached": bool(info.get("attached")),
        "exited": exited is not None, "fromPhone": str(info.get("id", "")).startswith("phone-"),
    }


def projects():
    """Folders under ~/Projects to start a session in: each domain and the git repos inside it."""
    out = [{"path": "~/Projects", "name": "Projects"}]
    try:
        domains = sorted(d for d in os.listdir(PROJECTS) if not d.startswith("."))
    except OSError:
        return out
    for d in domains:
        dp = os.path.join(PROJECTS, d)
        if not os.path.isdir(dp) or d.startswith("_archive"):
            continue
        out.append({"path": "~/Projects/" + d, "name": d})
        try:
            for r in sorted(os.listdir(dp)):
                rp = os.path.join(dp, r)
                if not r.startswith(".") and os.path.exists(os.path.join(rp, ".git")):
                    out.append({"path": "~/Projects/%s/%s" % (d, r), "name": "%s/%s" % (d, r)})
        except OSError:
            pass
    return out


def resolve_cwd(path):
    """A start folder from the phone: only inside ~/Projects."""
    p = os.path.realpath(os.path.expanduser(path or "~/Projects"))
    root = os.path.realpath(PROJECTS)
    if p != root and not p.startswith(root + os.sep):
        raise RoofdError("folder must be inside ~/Projects")
    if not os.path.isdir(p):
        raise RoofdError("no such folder")
    return p


def session_env():
    """A login-shell environment for a session (zsh -l -i adds the owner's PATH and setup)."""
    env = {k: v for k, v in os.environ.items() if k in ("HOME", "USER", "LOGNAME", "SHELL", "TMPDIR", "SSH_AUTH_SOCK")}
    env.setdefault("HOME", HOME)
    env.setdefault("SHELL", "/bin/zsh")
    env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
    env["TERM"] = "xterm-256color"
    env["COLORTERM"] = "truecolor"
    env["LANG"] = env.get("LANG") or "en_US.UTF-8"
    env["SSL_CERT_FILE"] = os.environ.get("SSL_CERT_FILE") or "/etc/ssl/cert.pem"
    return env


def seat_launch(seat_id):
    """agent kind, account number and the account env for a seat id ("Claude2", "Codex1", "Terminal")."""
    if not seat_id or seat_id == "Terminal":
        return "shell", 1
    for a in seats():
        if a["id"] == seat_id:
            return a["agent"], a["number"]
    raise RoofdError("unknown seat %s" % seat_id)


def create(body):
    seat_id = body.get("seat")
    if seat_id:
        agent, number = seat_launch(seat_id)
    else:   # iPhone 0.3.x: "claude" / "codex" / "shell"
        agent, number = (body.get("agent") or "claude"), 1
        if agent not in KINDS and agent != "shell":
            raise RoofdError("unknown agent")
        seat_id = "Terminal" if agent == "shell" else "%s1" % NAMES[agent]
    cwd = resolve_cwd(body.get("cwd"))
    sid = "phone-" + uuid.uuid4().hex[:8]
    label = (body.get("label") or "").strip()[:80] or "%s · %s (phone)" % (NAMES.get(agent, agent), os.path.basename(cwd))
    env = session_env()
    if agent == "shell":
        argv = ["/bin/zsh", "-l", "-i"]
    else:
        st = settings()
        conf = (st.get("agents") or {}).get(agent) or {}
        args = []
        if conf.get("model"):
            args += ["--model", conf["model"]]
        if conf.get("args"):
            try:
                args += shlex.split(conf["args"])
            except ValueError:
                pass
        args += PERMISSION_ARGS.get((agent, (st.get("permissionModes") or {}).get(agent, "")), [])
        cmd = " ".join([agent] + [shlex.quote(a) for a in args])
        argv = ["/bin/zsh", "-l", "-i", "-c", "%s; exec /bin/zsh -l -i" % cmd]
        if agent == "claude":
            env["CLAUDE_CODE_NO_FLICKER"] = "1"
        if number >= 2 and agent in ACCOUNT_ENV:
            var, folder = ACCOUNT_ENV[agent]
            env[var] = os.path.join(HOME, folder % number)
    params = {"id": sid, "label": label, "cwd": cwd, "env": env, "argv": argv, "cols": 72, "rows": 48, "kind": agent}
    prompt = (body.get("prompt") or "").strip()
    if prompt and agent != "shell":
        params["opening"] = prompt   # the holder types it once the agent is ready (OpeningGate)
    roofd("create", params, timeout=15)
    try:
        _remember_phone_seat(sid, seat_id)
    except OSError:
        pass
    info = summary(roofd("info", {"id": sid}))
    for b in board():
        if b["id"] == sid:
            return b
    return info


WS_GUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"


class WebSocket:
    """The server side of RFC 6455, just enough for one terminal stream (binary out, text in)."""

    def __init__(self, sock):
        self.sock = sock
        self.lock = threading.Lock()

    def send(self, payload, text=False):
        op = 0x1 if text else 0x2
        if isinstance(payload, str):
            payload = payload.encode()
        n = len(payload)
        if n < 126:
            head = struct.pack("!BB", 0x80 | op, n)
        elif n < 1 << 16:
            head = struct.pack("!BBH", 0x80 | op, 126, n)
        else:
            head = struct.pack("!BBQ", 0x80 | op, 127, n)
        with self.lock:
            self.sock.sendall(head + payload)

    def send_json(self, obj):
        self.send(json.dumps(obj), text=True)

    def close(self):
        try:
            with self.lock:
                self.sock.sendall(b"\x88\x00")
        except OSError:
            pass

    def _read(self, n):
        buf = b""
        while len(buf) < n:
            c = self.sock.recv(n - len(buf))
            if not c:
                raise EOFError
            buf += c
        return buf

    def recv(self):
        """The next text or binary message (a reassembled one), or None on close."""
        message, first_op = b"", None
        while True:
            b1, b2 = self._read(2)
            fin, op = b1 & 0x80, b1 & 0x0F
            n = b2 & 0x7F
            if n == 126:
                n = struct.unpack("!H", self._read(2))[0]
            elif n == 127:
                n = struct.unpack("!Q", self._read(8))[0]
            if n > 1 << 20:
                return None
            mask = self._read(4) if b2 & 0x80 else b"\0\0\0\0"
            data = bytes(c ^ mask[i % 4] for i, c in enumerate(self._read(n)))
            if op == 0x8:
                return None
            if op == 0x9:   # ping → pong
                with self.lock:
                    self.sock.sendall(struct.pack("!BB", 0x8A, len(data)) + data)
                continue
            if op == 0xA:
                continue
            if first_op is None:
                first_op = op
            message += data
            if fin:
                return message


def frame(kind, payload):
    return bytes([kind]) + struct.pack("!I", len(payload)) + payload


def terminal(ws, sid, cols, rows):
    """LAB-2405: attach to the session as a viewer (roofd's second-screen role) and pump bytes both ways.
    Holders older than the viewer role answer not_primary while the Mac shows the session: the app then falls back
    to the text view."""
    path = os.path.join(ROOFD_DIR, sid + ".sock")
    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    try:
        s.connect(path)
    except OSError:
        ws.send_json({"type": "error", "code": "no_session", "message": "session not running"})
        return
    hello = {"proto": 1, "cols": cols, "rows": rows, "role": "viewer", "redraw": True, "history": 2000}
    s.sendall(frame(1, json.dumps(hello).encode()))
    done = threading.Event()

    def from_session():
        buf = b""
        try:
            while not done.is_set():
                c = s.recv(256 * 1024)
                if not c:
                    break
                buf += c
                while len(buf) >= 5:
                    n = struct.unpack("!I", buf[1:5])[0]
                    if len(buf) < 5 + n:
                        break
                    kind, payload = buf[0], buf[5:5 + n]
                    buf = buf[5 + n:]
                    if kind in (0x82, 0x84):        # redraw, output: the terminal bytes
                        ws.send(payload)
                    elif kind == 0x81:              # welcome
                        info = json.loads(payload or b"{}")
                        ws.send_json({"type": "welcome", "viewer": info.get("primary") is False})
                    elif kind == 0x83:
                        ws.send_json({"type": "redrawn"})
                    elif kind == 0x85:
                        ws.send_json({"type": "exit"})
                        return
                    elif kind == 0x86:
                        err = json.loads(payload or b"{}")
                        ws.send_json({"type": "error", "code": err.get("code", "error"), "message": err.get("message", "")})
                        return
        except (OSError, ValueError):
            pass
        finally:
            done.set()
            try:
                s.shutdown(socket.SHUT_RDWR)
            except OSError:
                pass
            ws.close()

    t = threading.Thread(target=from_session, daemon=True)
    t.start()
    try:
        while not done.is_set():
            m = ws.recv()
            if m is None:
                break
            try:
                j = json.loads(m)
            except ValueError:
                continue
            if j.get("type") == "input" and j.get("data"):
                s.sendall(frame(2, base64.b64decode(j["data"])))
            elif j.get("type") == "resize":
                c, r = int(j.get("cols", 0)), int(j.get("rows", 0))
                if 0 < c < 1000 and 0 < r < 1000:
                    s.sendall(frame(3, struct.pack("!HH", c, r)))
    except (EOFError, OSError):
        pass
    finally:
        done.set()
        try:
            s.sendall(frame(5, b""))   # detach: the holder gives the Mac its size back
        except OSError:
            pass
        s.close()


class Handler(BaseHTTPRequestHandler):
    server_version = "roof-bridge/" + VERSION
    protocol_version = "HTTP/1.1"   # the WebSocket handshake (iOS wants a 1.1 101); replies carry Content-Length
    token = ""

    def log_message(self, fmt, *args):
        sys.stderr.write("%s %s %s\n" % (time.strftime("%Y-%m-%d %H:%M:%S"), self.address_string(), fmt % args))

    def reply(self, code, obj):
        data = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(data)

    def authorized(self):
        got = self.headers.get("Authorization", "")
        return got.startswith("Bearer ") and hmac.compare_digest(got[7:].strip(), self.token)

    def body(self):
        n = int(self.headers.get("Content-Length") or 0)
        if n > 1 << 20:
            raise RoofdError("request too large")
        raw = self.rfile.read(n) if n else b"{}"
        try:
            obj = json.loads(raw or b"{}")
        except ValueError:
            raise RoofdError("bad JSON")
        return obj if isinstance(obj, dict) else {}

    def route(self, method):
        url = urlparse(self.path)
        parts = [p for p in url.path.split("/") if p]
        if parts == ["health"]:
            return 200, {"ok": True, "name": "roof-bridge", "version": VERSION}
        if not self.authorized():
            return 401, {"error": "not paired: scan the pairing code on the Mac"}
        if parts[:1] != ["api"]:
            return 404, {"error": "not found"}
        parts = parts[1:]
        if method == "GET" and parts == ["hello"]:
            h = roofd("hello")
            return 200, {"name": socket.gethostname().replace(".local", ""), "bridge": VERSION,
                         "roofd": h.get("version"), "sessions": h.get("sessions"), "hosts": addresses()}
        if method == "GET" and parts == ["sessions"]:
            rows = board()
            if (parse_qs(url.query).get("older") or ["0"])[0] != "1":   # day-old exited rows: counted, not sent
                old = [r for r in rows if r.get("old")]
                rows = [r for r in rows if not r.get("old")]
                return 200, {"sessions": rows, "older": {"sessions": sum(1 for r in old if not r["isShell"]),
                                                         "terminals": sum(1 for r in old if r["isShell"])}}
            return 200, {"sessions": rows}
        if method == "GET" and parts == ["seats"]:
            return 200, {"seats": seats()}
        if method == "GET" and parts == ["projects"]:
            return 200, {"projects": projects()}
        if method == "POST" and parts == ["sessions"]:
            return 200, create(self.body())
        if len(parts) >= 2 and parts[0] == "sessions":
            sid = parts[1]
            if not ID_RE.match(sid):
                return 400, {"error": "bad id"}
            action = parts[2] if len(parts) > 2 else ""
            if method == "GET" and action == "":
                return 200, summary(roofd("info", {"id": sid}))
            if method == "GET" and action == "screen":
                q = parse_qs(url.query)
                lines = max(0, min(int((q.get("lines") or ["300"])[0]), 2000))
                text = roofd("read", {"id": sid, "lines": lines}).get("text", "")
                info = summary(roofd("info", {"id": sid}))
                return 200, {"text": text.rstrip("\n"), "session": info}
            if method == "POST" and action == "input":
                b = self.body()
                text = b.get("text") or ""
                key = b.get("key")
                if key:
                    if key not in KEYS:
                        return 400, {"error": "unknown key"}
                    text += KEYS[key]
                if not text and not b.get("submit"):
                    return 400, {"error": "nothing to send"}
                if text:
                    roofd("input", {"id": sid, "text": text})
                if b.get("submit"):
                    time.sleep(0.12)   # Enter on its own: a submit, not a newline inside a paste
                    roofd("input", {"id": sid, "text": "\r"})
                roofd("seen", {"id": sid})
                return 200, {"ok": True}
            if method == "POST" and action == "interrupt":
                roofd("signal", {"id": sid, "signal": 2})
                return 200, {"ok": True}
            if method == "POST" and action == "close":
                roofd("close", {"id": sid})
                return 200, {"ok": True}
        return 404, {"error": "not found"}

    def handle_any(self, method):
        try:
            code, obj = self.route(method)
        except RoofdError as e:
            code, obj = 502, {"error": str(e)}
        except Exception as e:  # never kill the server on one bad request
            code, obj = 500, {"error": "bridge error: %s" % e}
        self.reply(code, obj)

    def do_GET(self):
        if self.headers.get("Upgrade", "").lower() == "websocket":
            return self.upgrade()
        self.handle_any("GET")

    def upgrade(self):
        url = urlparse(self.path)
        parts = [p for p in url.path.split("/") if p]
        q = parse_qs(url.query)
        if not self.authorized():
            return self.reply(401, {"error": "not paired"})
        if len(parts) != 4 or parts[:2] != ["api", "sessions"] or parts[3] != "terminal" or not ID_RE.match(parts[2]):
            return self.reply(404, {"error": "not found"})
        key = self.headers.get("Sec-WebSocket-Key", "")
        accept = base64.b64encode(hashlib.sha1((key + WS_GUID).encode()).digest()).decode()
        self.send_response(101, "Switching Protocols")
        self.send_header("Upgrade", "websocket")
        self.send_header("Connection", "Upgrade")
        self.send_header("Sec-WebSocket-Accept", accept)
        self.end_headers()
        self.wfile.flush()
        cols = int((q.get("cols") or ["80"])[0])
        rows = int((q.get("rows") or ["24"])[0])
        self.log_message("terminal %s %dx%d", parts[2], cols, rows)
        terminal(WebSocket(self.connection), parts[2], cols, rows)
        self.close_connection = True

    def do_POST(self):
        self.handle_any("POST")


def main():
    ap = argparse.ArgumentParser(description="roof-bridge: One Roof sessions for the iPhone app")
    ap.add_argument("--port", type=int, default=int(os.environ.get("ROOF_BRIDGE_PORT", "3972")))
    ap.add_argument("--host", default=os.environ.get("ROOF_BRIDGE_HOST", "0.0.0.0"))
    ap.add_argument("--print-token", action="store_true")
    a = ap.parse_args()
    t = token()
    if a.print_token:
        print(t)
        return
    Handler.token = t
    global PORT
    PORT = a.port
    srv = ThreadingHTTPServer((a.host, a.port), Handler)
    srv.daemon_threads = True
    sys.stderr.write("roof-bridge %s on %s:%d (roofd %s)\n" % (VERSION, a.host, a.port, CONTROL))
    srv.serve_forever()


if __name__ == "__main__":
    main()

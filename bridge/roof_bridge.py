#!/usr/bin/python3
"""roof-bridge · LAB-2356 · One Roof on iPhone.

A small HTTP front for roofd's control socket, so the One Roof iPhone app can see the sessions running on this Mac,
start one, read its screen and answer it. The phone talks to this Mac directly (home Wi-Fi, or Tailscale later),
never through a server.

0.8.0 (LAB-2776/2777/2778): each iPhone has its own key, made at pairing (`roof-phone pair` shows a one-time code and
this Mac's public key); requests and the terminal stream are sealed end to end (roofkeys.py, CryptoKit through the
roof-seal co-process); `roof-phone devices` / `revoke` list and remove phones; every phone action goes to audit.log.
The older shared token (`Authorization: Bearer <token>`, ~/.config/oneroof/bridge-token, 0600) still works for one
release unless ROOF_BRIDGE_AUTH=keys. Standard library only, so it runs on the system Python 3.9.

    /usr/bin/python3 roof_bridge.py [--port 3972]
"""
import argparse
import fcntl
import termios
import calendar
import base64
import difflib
import hashlib
import hmac
import io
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
import urllib.request
from urllib.parse import parse_qs, parse_qsl, unquote, urlencode, urlparse

sys.path.insert(0, os.path.dirname(os.path.realpath(__file__)))
import standalone  # noqa: E402  (LAB-2749: the built-in backend, installed next to this file)
import procs  # noqa: E402  (LAB-2751/2773: processes on terminals)
import tabs  # noqa: E402  (LAB-2773: Terminal.app and iTerm2 tabs)
import tmuxsrc  # noqa: E402  (LAB-2751: tmux sessions)
import desk  # noqa: E402  (0.11.0, LAB-ONEROOF-IPAD v2: Home, Projects, the Inbox's loop items)
import machine  # noqa: E402  (0.12.0, LAB-ONEROOF-IPAD v3: Resources, every localhost server, Chrome's localhost tabs)
import runplace  # noqa: E402  (0.12.0, LAB-ONEROOF-IPAD v3: Loops, Trace, Ship)
import browse  # noqa: E402  (0.17.0, LAB-2891: the Viewer through this Mac)
import studio  # noqa: E402  (0.13.0, LAB-ONEROOF-IPAD v4: Intake, Factory, Agents, Evals, Train)
import sandbox  # noqa: E402  (0.14.0, LAB-ONEROOF-IPAD v5: Emulator, Trials, Learn)
import deskplus  # noqa: E402 · ONR-94
import runplus2  # noqa: E402 (0.21.0 · ONR-95)
import workplus  # noqa: E402  (0.21.0 · ONR-97)
import buildplus  # noqa: E402  (0.20.0 · ONR-IPHONE iPad parity: Tools, Experiments, Settings › Connectors)
import buildmore  # noqa: E402  (0.21.0 · ONR-96 QA › Run, Train › Router, Factory › Agent runs)
import macrequests  # noqa: E402  (0.23.0 · ONR-98 the iPad's Mac-only actions)
import buildparked  # noqa: E402  (0.22.0 · ONR-100 Architecture, Evals › Models, Intake › Examples + Preview, Emulator parts, Capabilities)
import parity  # noqa: E402  (0.15.0, LAB-ONEROOF-IPAD v6: every Settings pane, the Workbench map)
import sessionplus  # noqa: E402  (ONR-93 · iPad lane A: the open session's Agents, Shell n, Crew, Plan tabs and View)
import roofkeys  # noqa: E402  (LAB-2776: per-device keys, sealed frames, devices, audit)
import roofrelay  # noqa: E402  (LAB-2807: the relay link and alerts through it)
import artifacts  # noqa: E402  (LAB-2825: the files a session made, for the phone)

VERSION = "0.24.0"
MAC_SESSION = ("review", "rename", "sticker", "issue")   # 0.23.0 · ONR-98
PARKED = ("architecture", "models", "intake-examples", "intake-preview", "capabilities", "parts")   # ONR-100
HOME = os.path.expanduser("~")
PROJECTS = os.path.join(HOME, "Projects")
SUPPORT = os.path.join(HOME, "Library/Application Support/One Roof")
ROOFD_DIR = os.environ.get("ROOFD_DIR") or os.path.join(SUPPORT, "roofd")
STORE = os.environ.get("ROOF_STORE") or os.path.join(SUPPORT, "sessions.sqlite")
PHONE_SEATS = os.path.join(SUPPORT, "bridge", "phone-seats.json")
CONTROL = os.path.join(ROOFD_DIR, "roofd.sock")
TOKEN_PATH = os.path.join(HOME, ".config/oneroof/bridge-token")
HELPER_DIR = os.environ.get("ROOF_HELPER_DIR") or os.path.join(SUPPORT, "bridge")
KEY_PATH = os.path.join(HOME, ".config/oneroof/bridge-key")   # 0.8.0: the Mac's X25519 key pair (0600)
HERE = os.path.dirname(os.path.realpath(__file__))
TOKEN_AUTH = (os.environ.get("ROOF_BRIDGE_AUTH") or "").strip().lower() != "keys"   # keys = refuse the old token
BACKEND_MODE = (os.environ.get("ROOF_BACKEND") or "auto").strip().lower()   # auto | roofd | standalone
ID_RE = re.compile(r"^[A-Za-z0-9_.:~-]{1,120}$")   # 0.7.0: also tmux:<server>:<name> and tab:<app>:… ids

# Keys the phone can press: what a terminal sends for each.
KEYS = {
    "enter": "\r", "esc": "\x1b", "tab": "\t", "shift-tab": "\x1b[Z", "up": "\x1b[A", "down": "\x1b[B",
    "left": "\x1b[D", "right": "\x1b[C", "ctrl-c": "\x03", "backspace": "\x7f",
}
# The Mac's agents and seats (bridge 0.4.0, LAB-2514/2516): the same list, badges and launch as One Roof's own
# (OneRoofCore AgentAccounts.swift, Theme.swift, PermissionMode.swift, Stickers.swift; Board.swift for the groups).
KINDS = ["claude", "codex", "kimi", "gemini", "agy", "opencode", "goose"]
NAMES = {"claude": "Claude", "codex": "Codex", "kimi": "Kimi", "gemini": "Gemini", "agy": "Antigravity",
         "opencode": "OpenCode", "goose": "Goose", "hermes": "Hermes", "shell": "Terminal"}
SINGLE = {"agy", "opencode", "goose"}   # one account only
MONO = {"codex": "CX", "kimi": "KM", "gemini": "GM", "agy": "AG", "opencode": "OC", "goose": "GS", "hermes": "HM", "shell": ">_"}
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


_keys = []
_keys_ok = [0.0, False]


def keys():
    """LAB-2776: the keys-mode state (roofkeys.Keys), made on first use."""
    if not _keys:
        _keys.append(roofkeys.Keys(HELPER_DIR, KEY_PATH, roofkeys.find_seal(HERE)))
    return _keys[0]


def keys_on():
    """Can this Mac do keys mode (roof-seal answers, the Mac key loads)? Checked at most once a minute."""
    if time.time() - _keys_ok[0] > 60:
        _keys_ok[:] = [time.time(), keys().available()]
    return _keys_ok[1]


def auth_modes():
    """/api/hello and /health (0.8.0): ["token", "keys"] now; ["keys"] with ROOF_BRIDGE_AUTH=keys; ["token"] when
    roof-seal could not be built."""
    return (["token"] if TOKEN_AUTH else []) + (["keys"] if keys_on() else [])


# ─────────────────────────────── LAB-2807 · the relay (0.9.0) ───────────────────────────────
RELAY = None   # roofrelay.RelayLink while the helper keeps its relay connection (keys mode + a relay setting)


class _RelayServer:
    """What a Handler serving a relayed stream sees as its server (BaseHTTPRequestHandler barely uses it)."""
    server_name, server_port = "relay", 0


def serve_relayed(sock):
    """One relayed request or live view, through the same Handler as a direct one (client address "relay")."""
    Handler(sock, (roofrelay.RELAY_ADDR, 0), _RelayServer)


def relay_host():
    """The relay this helper offers phones (pairing link, /api/hello), or None (off, or no keys: relayed streams carry
    only the sealed protocol)."""
    base = roofrelay.setting()
    return roofrelay.advertised(base) if base and keys_on() else None


def start_relay():
    global RELAY
    base = roofrelay.setting()
    if not base:
        log("helper: relay off (ROOF_RELAY=off)")
        return None
    if not keys_on():
        log("helper: relay off (keys mode is off: %s)" % keys().reason)
        return None
    k = keys()
    RELAY = roofrelay.RelayLink(base, k.mac_pub(), lambda pub: k.seal.dh(k.mac_key()[0], pub), serve_relayed, VERSION, log)
    threading.Thread(target=RELAY.run, daemon=True).start()
    return RELAY


def relay_status():
    return RELAY.status() if RELAY else {"host": None, "connected": False, "error": None, "push": False}


class RoofdError(Exception):
    pass


class RoofdBackend:
    """One Roof's daemon: one request on roofd's control socket, a JSON line out, a JSON line back."""
    name = "roofd"

    def __init__(self):
        self._up = [0.0, False]

    def up(self):
        """roofd answers on its socket (cached 1 s: /health and every call ask)."""
        if time.time() - self._up[0] < 1.0:
            return self._up[1]
        s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        s.settimeout(0.5)
        try:
            s.connect(CONTROL)
            ok = True
        except OSError:
            ok = False
        finally:
            s.close()
        self._up[:] = [time.time(), ok]
        return ok

    def session_sock(self, sid):
        return os.path.join(ROOFD_DIR, sid + ".sock")

    def call(self, method, params=None, timeout=8):
        s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        s.settimeout(timeout)
        try:
            s.connect(CONTROL)
        except OSError:
            s.close()
            self._up[:] = [time.time(), False]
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


class StandaloneBackend:
    """LAB-2749: the bridge's own sessions (standalone.Engine) when One Roof is not installed, or for roof-phone."""
    name = "standalone"

    def __init__(self, engine):
        self.engine = engine

    def has(self, sid):
        return self.engine.has(sid)

    def session_sock(self, sid):
        return self.engine.session_sock(sid)

    def call(self, method, params=None, timeout=8):
        try:
            return self.engine.call(method, params or {})
        except standalone.StandaloneError as e:
            raise RoofdError(str(e))


class SourceBackend:
    """LAB-2751 / LAB-2773: tmux sessions and Terminal/iTerm2 tabs, behind roofd's methods (errors as RoofdError)."""

    def __init__(self, impl, errors):
        self.impl, self.errors = impl, errors
        self.name = impl.name

    def has(self, sid):
        return self.impl.has(sid)

    def session_sock(self, sid):
        return None

    def call(self, method, params=None, timeout=8):
        try:
            return self.impl.call(method, params or {})
        except self.errors as e:
            raise RoofdError(str(e))

    def open_viewer(self, sid):
        if not hasattr(self.impl, "open_viewer"):
            raise RoofdError("no_stream")
        try:
            return self.impl.open_viewer(sid)
        except self.errors as e:
            raise RoofdError(str(e))


ROOFD = RoofdBackend()
STANDALONE = None   # a StandaloneBackend once main() starts it (never with ROOF_BACKEND=roofd)
TMUX = None         # 0.7.0: SourceBackend(TmuxBackend) unless ROOF_TMUX=0
TABS = None         # 0.7.0: SourceBackend(TabsBackend) unless ROOF_TABS=0
PROCS = procs.Procs()
SOURCES = {"tmux:": "TMUX", "tab:": "TABS"}


def source_backends():
    return [b for b in (TMUX, TABS) if b is not None]


def start_sources():
    """tmux (when the tool is found) and Terminal/iTerm2 tabs: on unless ROOF_TMUX=0 / ROOF_TABS=0."""
    global TMUX, TABS
    if TMUX is None and os.environ.get("ROOF_TMUX", "1") != "0":
        servers = [x.strip() for x in (os.environ.get("ROOF_TMUX_SERVERS") or "default").split(",") if x.strip()]
        impl = tmuxsrc.TmuxBackend(servers, procs=PROCS, question_fn=_question_line)
        if impl.available():
            TMUX = SourceBackend(impl, tmuxsrc.TmuxError)
    if TABS is None and os.environ.get("ROOF_TABS", "1") != "0":
        apps = [x.strip() for x in (os.environ.get("ROOF_TAB_APPS") or "terminal,iterm").split(",") if x.strip()]
        TABS = SourceBackend(tabs.TabsBackend(procs=PROCS, question_fn=_question_line, apps=apps), tabs.TabsError)


def _question_line(text):
    """For the built-in backend's status: the question on screen when it shows a menu (LAB-2659's parser)."""
    q = parse_question(text)
    return (q["text"] or "Waiting for a choice") if q["choices"] else ""


def start_standalone():
    global STANDALONE
    if STANDALONE is None:
        eng = standalone.Engine(HELPER_DIR, VERSION, question_fn=_question_line, port=PORT,
                                default_cwd=PROJECTS if os.path.isdir(PROJECTS) else HOME)
        STANDALONE = StandaloneBackend(eng)
    return STANDALONE


def backend():
    """"standalone" when forced or roofd is absent; else "roofd" (sessions roof-phone made still answer from the
    built-in backend: they are merged into `list` and routed by id)."""
    if BACKEND_MODE == "standalone" or (STANDALONE is not None and BACKEND_MODE != "roofd" and not ROOFD.up()):
        return "standalone"
    return "roofd"


def _owner(method, params):
    sid = str((params or {}).get("id") or "")
    for prefix, name in SOURCES.items():   # 0.7.0: tmux:… and tab:… ids belong to their source, whatever the mode
        if sid.startswith(prefix):
            b = globals()[name]
            if b is None:
                raise RoofdError("%s sessions are off on this Mac" % prefix.rstrip(":"))
            return b
    if STANDALONE is None:
        return ROOFD
    if backend() == "standalone":
        return STANDALONE
    sid = (params or {}).get("id")
    if method != "create" and sid and STANDALONE.has(sid):
        return STANDALONE
    return ROOFD


def roofd(method, params=None, timeout=8):
    """roofd's control methods (hello, list, create, info, read, input, seen, signal, close), answered by the backend
    that owns the session: every caller below stays backend-blind."""
    owner = _owner(method, params)
    reply = owner.call(method, params or {}, timeout)
    if owner is STANDALONE and STANDALONE is not None and method in ("list", "info"):
        reply = enrich_builtin(reply)
    if method == "list":
        extra = []
        if owner is ROOFD and STANDALONE is not None:
            extra += enrich_builtin(STANDALONE.call("list")).get("sessions") or []
        for b in source_backends():   # 0.7.0: tmux sessions and terminal tabs join the one list
            try:
                extra += b.call("list").get("sessions") or []
            except RoofdError as e:
                log("list: %s: %s" % (b.name, e))
        if extra:
            reply = dict(reply, sessions=list(reply.get("sessions") or []) + extra)
    return reply


def enrich_builtin(reply):
    """LAB-2752: a built-in shell session where the user started an agent by hand: name the agent (from its process),
    when it started and its folder, so status, questions and the transcript extras work as for an agent session."""
    rows = reply.get("sessions") if isinstance(reply, dict) and "sessions" in reply else None
    for info in (rows if rows is not None else [reply]):
        if not isinstance(info, dict) or info.get("exited") or not info.get("pid"):
            continue
        if info.get("agent"):
            continue
        agent, apid, started = PROCS.agent_under(info["pid"])
        if not agent:
            continue
        info.update({"agent": agent, "kind": agent, "agentStarted": started, "agentDetected": True})
        cwd = PROCS.cwd_of(apid)
        if cwd:
            info["work"] = cwd
        if info.get("status") == "idle" and STANDALONE is not None:
            try:
                q = _question_line(STANDALONE.call("read", {"id": info["id"], "lines": 60}).get("text", ""))
            except RoofdError:
                q = ""
            if q:
                info["status"], info["question"] = "blocked", q
    return reply


def session_sock(sid):
    """The viewer socket of a session (roofd's holder, or the built-in backend's)."""
    return _owner("info", {"id": sid}).session_sock(sid)


def open_viewer(sid):
    """A connected viewer socket for the session: roofd's or the helper's socket file, or a tmux mirror (0.7.0).
    RoofdError("no_stream") for a source with no byte stream (Terminal/iTerm2 tabs)."""
    owner = _owner("info", {"id": sid})
    if isinstance(owner, SourceBackend):
        return owner.open_viewer(sid)
    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    try:
        s.connect(owner.session_sock(sid))
    except OSError:
        s.close()
        raise RoofdError("session not running")
    return s


def sources_available():
    """/api/hello (0.7.0): the session sources this Mac offers right now."""
    out = []
    if BACKEND_MODE != "standalone" and ROOFD.up():
        out.append("oneroof")
    if STANDALONE is not None:
        out.append("roof-phone")
    if TMUX is not None:
        out.append("tmux")
    if TABS is not None:
        try:
            TABS.impl._rows()   # cached 2 s; sets each app's state
        except Exception:
            pass
        out += TABS.impl.sources()
    return out


def permissions():
    """/api/hello (0.7.0): {"terminalTabs": ok | needs-permission | not-running | off | …}."""
    if TABS is None:
        return {"terminalTabs": "off"}
    return {"terminalTabs": TABS.impl.permission()}


def source_of(info):
    """T7 (LAB-2775): where a session comes from: oneroof | roof-phone | tmux | terminal | iterm."""
    if info.get("source"):
        return info["source"]
    if info.get("backend") == "standalone":
        return "roof-phone"
    sid = str(info.get("id") or "")
    if sid.startswith("tmux:"):
        return "tmux"
    if sid.startswith("tab:"):
        return sid.split(":")[1] if sid.count(":") >= 2 else "terminal"
    return "oneroof"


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


# Owner 12-14 (ONR-52): Gemini CLI is not used ("we are just using Antigravity"): the phone and iPad never offer it.
NOT_OFFERED = {"gemini"}


def seats():
    """The Mac's New session cards, in its order: each agent's accounts, then Terminal (AgentAccounts.effective)."""
    st = settings()
    removed = set(st.get("removedAccounts") or [])
    by_id = {}

    def add(agent, number, label=None):
        sid = "%s%d" % (NAMES[agent], number)
        by_id[sid] = {"id": sid, "agent": agent, "number": number, "label": label or sid}

    for k in KINDS:
        if k in NOT_OFFERED and not st.get("enableGeminiCLI"):
            continue
        add(k, 1)
    if os.path.isdir(os.path.join(HOME, ".claude-2")) and "Claude2" not in removed:
        add("claude", 2)
    for a in st.get("accounts") or []:
        k, n = a.get("agent"), int(a.get("number") or 1)
        if k not in KINDS or (k in NOT_OFFERED and not st.get("enableGeminiCLI")) or (n > 1 and (k in SINGLE or "%s%d" % (NAMES[k], n) in removed)):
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


def _phone_seat(v):
    """A phone-seats entry's seat id (always the bare string: a 0.4.0 bridge reads the same file and needs it)."""
    return v if isinstance(v, str) else None


def _remember_phone_seat(sid, seat, workstream=""):
    m = _phone_seats()
    m[sid] = seat
    if workstream:   # LAB-2665: its own "ws:<id>" key, which a 0.4.0 bridge never looks up
        m["ws:" + sid] = workstream
    os.makedirs(os.path.dirname(PHONE_SEATS), exist_ok=True)
    tmp = PHONE_SEATS + ".tmp"
    with open(tmp, "w") as f:
        json.dump(dict(list(m.items())[-400:]), f)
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


def is_loop_round(d):
    """ONR-69: a saved session that is a loop's round (tagged `loop:<id>`), kept out of the Sessions list, its older
    count and search, as on the Mac."""
    return any(str(t).strip().lower().startswith("loop:") for t in (d.get("tags") or []))


def window_index(rows):
    """Attach stable workspace IDs without dropping unsaved or orphaned sessions."""
    try:
        db = sqlite3.connect("file:%s?mode=ro" % STORE, uri=True, timeout=2)
        try:
            db.execute("BEGIN")
            windows = {wid.upper(): {"id": wid.upper(), "name": name, "older": 0}
                       for wid, name in db.execute("SELECT id,name FROM workspaces ORDER BY ord,name")}
            membership = {sid.upper(): wid.upper() for sid, wid in
                          db.execute("SELECT session_id,workspace_id FROM session_workspace")}
        finally:
            db.close()
    except sqlite3.Error:
        return None
    for row in rows:
        wid = membership.get((row.get("uuid") or "").upper())
        if wid in windows:
            row["windowId"] = wid
            if row.get("old") and not row["isShell"]:
                windows[wid]["older"] += 1
    return list(windows.values())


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
            account = _phone_seat(phone_seats.get(r.get("id")))
        number = account_number(agent, account)
        last = (r or {}).get("active") or launched or _iso(d.get("createdAt")) or 0
        started = launched or (r or {}).get("created") or base.get("created")
        # ONR-39 (owner 12-14): the phone mirrors what runs on this Mac now. Every exited row (not pinned) is counted, not
        # sent, in the main list; the Exited filter still lists them. Was: only exited rows over a day old.
        old = group == "exited" and not pinned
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
            "repo": (d or {}).get("lastRepo") or (d or {}).get("repoPath"),
            "tier": tier, "tags": [sticker(t) for t in tags], "workstream": (d.get("workstream") or "") if d else "",
            "caption": caption, "badge": badge(agent, number), "seat": seat_name, "pinned": pinned, "old": old,
            "isShell": is_shell, "live": r is not None and not r.get("exited"), "place": short_place(cwd),
            "lastActive": last, "ticket": (d.get("ticket") or "") if d else "",
            # 0.5.0: the real attention state (a pinned row hides it in `group`) and how long it has run
            "needsYou": group == "needsYou",
            "elapsed": int(max(0, (now if r is not None and not r.get("exited") else last or now) - started)) if started else None,
        })
        if not base["workstream"] and r is not None:   # LAB-2665: a phone-started session's project
            base["workstream"] = phone_seats.get("ws:%s" % r.get("id")) or ""
        if group == "exited":
            base["exited"] = True
            base["status"] = "exited"
        base["parentUuid"] = ((d.get("parentSessionId") or "") if d else "").upper() or None   # ONR-40
        # 0.20.0 · ONR-73 (iPad parity G-01): the Mac's review tree (option D): a reviewer row's REVIEWER tag; the
        # parent's review loop rides along so the reviewers' states can be read off its rounds below.
        base["reviewer"] = "review" in tl
        if base["parentUuid"]:
            if base["reviewer"] or d.get("fenceRole") == "companion":
                base["relationship"] = "companions"
                if "adversarial" in tl and " · " in (d.get("name") or ""):
                    base["roleTitle"] = d["name"].split(" · ", 1)[0]
            elif d.get("fenceRole") == "helper" or (d.get("name") or "").startswith("delegate-"):
                base["relationship"] = "helpers"
            elif not is_shell:
                base["relationship"] = "subagents"
        base["model"] = (d.get("model") or None) if d else None   # G-13: the row's model (open-weight, Hermes, Opus…)
        base["orchestration"] = d.get("orchestration") if d else None
        return base

    for d in saved:
        rid = d.get("herdrAgent")
        r = live.get(rid) if rid else None
        if rid:
            seen.add(rid)
        if d.get("archived"):
            continue
        if is_loop_round(d):   # ONR-69 review R2: a loop's round lives in Loops (the Mac's SessionScope.isLoop)
            continue
        if r is not None:
            base = summary(r)
            base["label"] = d.get("name") or base["label"]
        else:
            base = {"id": rid or "store-" + (d.get("id") or "")[:8].lower(), "label": d.get("name") or "Session",
                    "title": "", "agent": d.get("agent") if d.get("agent") != "shell" else None, "status": "exited",
                    "question": "", "cwd": (d.get("repoPath") or "").replace(HOME, "~", 1), "active": None,
                    "created": _iso(d.get("createdAt")), "attached": False, "exited": True, "fromPhone": False,
                    "source": "oneroof", "stream": False}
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
    # ONR-40: a session another one started (an adversarial review round) names its parent row, so the phone nests it.
    by_uuid = {(x.get("uuid") or "").upper(): x["id"] for x in out if x.get("uuid")}
    orch = {x["id"]: x.pop("orchestration", None) for x in out}
    for x in out:
        pu = x.pop("parentUuid", None)
        x["parent"] = by_uuid.get(pu) if pu else None
    for x in out:   # 0.20.0 · G-01: each reviewer's badge (ReviewHold.state) and the parent's hold (ReviewHold.showsBar)
        o = orch.get(x["parent"]) if x["parent"] else None
        if x.get("reviewer") and x.get("uuid"):
            x["review"] = reviewer_state(x["uuid"], o, now)
        mine = orch.get(x["id"])
        if mine and mine.get("adversarialReviewEnabled") and not x.get("exited"):   # an exited parent's phase is stale
            x["reviewLoop"] = {"phase": mine.get("reviewPhase") or "inactive", "round": mine.get("currentRound") or 0,
                               "maxRounds": mine.get("maxReviewRounds") or 0}
    return out


def _finding_count(body):
    """ReviewHold.findingCount: numbered items ("1." …) in a FINDINGS body; at least 1."""
    n = sum(1 for line in (body or "").split("\n") if re.match(r"\s*\d+\.", line))
    return max(1, n)


def reviewer_state(sid, o, now=None):
    """ReviewHold.state(of:in:): what a reviewer row's badge says: working (seconds), pass, findings (n), notAnswered, idle."""
    now = now or time.time()
    if not o:
        return {"state": "idle"}
    for r in reversed(o.get("rounds") or []):
        parts = r.get("reviewers") or [{"sessionId": r.get("reviewerSessionId"), "verdict": r.get("verdict"), "details": r.get("details")}]
        p = next((p for p in parts if (p.get("sessionId") or "").upper() == sid.upper()), None)
        if p is None:
            continue
        v = p.get("verdict")
        if v == "pending":
            if not o.get("adversarialReviewEnabled") or o.get("reviewPhase") != "reviewing":
                return {"state": "idle"}
            return {"state": "working", "seconds": int(max(0, now - (_iso(r.get("startedAt")) or now)))}
        if v == "pass":
            return {"state": "pass"}
        if v == "findings":
            return {"state": "findings", "count": _finding_count(p.get("details"))}
        return {"state": "notAnswered"}
    return {"state": "idle"}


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
        # 0.7.0 (LAB-2775): the badge, and whether a real byte stream exists (false: poll /screen; `live` on the board
        # row still means "open and openable")
        "source": source_of(info), "stream": bool(info.get("stream", True)) and exited is None,
    }


def projects():
    """Folders under ~/Projects to start a session in: each domain and the git repos inside it."""
    if not os.path.isdir(PROJECTS):   # LAB-2749: a Mac without the ~/Projects layout starts in the home folder
        return [{"path": "~", "name": "Home"}]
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
    """A start folder from the phone: only inside ~/Projects (inside the home folder when there is no ~/Projects)."""
    has_projects = os.path.isdir(PROJECTS)
    p = os.path.realpath(os.path.expanduser(path or ("~/Projects" if has_projects else "~")))
    root = os.path.realpath(PROJECTS if has_projects else HOME)
    if p != root and not p.startswith(root + os.sep):
        raise RoofdError("folder must be inside %s" % ("~/Projects" if has_projects else "your home folder"))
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
    prompt = (body.get("prompt") or "").strip()
    issue = (body.get("issue") or "").strip().upper()
    if issue:   # LAB-2665: start on a Linear issue; its title leads the prompt and names the session
        if not ISSUE_RE.match(issue):
            raise RoofdError("bad issue key")
        title = ""
        try:
            call = workplus.scoped(workplus.workspaces(HOME, LINEAR_KEY), body["workspace"], linear) if body.get("workspace") else linear
            title = (linear_issues([issue], call).get(issue) or {}).get("title") or ""
        except RoofdError:
            pass   # offline: the key alone still tells the agent what to work on
        prompt = ("Work on %s: %s" % (issue, title) if title else "Work on %s" % issue) + ("\n\n" + prompt if prompt else "")
        body = dict(body, label=body.get("label") or issue)
    workstream = (body.get("workstream") or "").strip()[:80]
    label = (body.get("label") or "").strip()[:80] or "%s · %s (phone)" % (NAMES.get(agent, agent), os.path.basename(cwd))
    env = session_env()
    if agent == "shell":
        argv = ["/bin/zsh", "-l", "-i"]
    else:
        st = settings()
        conf = (st.get("agents") or {}).get(agent) or {}
        args = []
        chosen = workplus.launch_model(body, agent, conf.get("model"))
        if chosen:
            args += ["--model", chosen]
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
    if prompt and agent != "shell":
        params["opening"] = prompt   # the holder types it once the agent is ready (OpeningGate)
    roofd("create", params, timeout=15)
    try:
        _remember_phone_seat(sid, seat_id, workstream)
    except OSError:
        pass
    info = summary(roofd("info", {"id": sid}))
    for b in board():
        if b["id"] == sid:
            return b
    return info


# ─────────────────────────────── 0.5.0 · shared helpers ───────────────────────────────
ISSUE_RE = re.compile(r"^[A-Z][A-Z0-9]{1,9}-\d{1,6}$")
HOST = "0.0.0.0"   # set from --host in main(); the preview listeners bind the same address


def log(msg):
    """One line to the bridge log (launchd sends stderr to bridge.log). Never a token, key or JWT."""
    try:
        sys.stderr.write("%s %s\n" % (time.strftime("%Y-%m-%d %H:%M:%S"), msg))
        sys.stderr.flush()
    except Exception:
        pass


def _run(argv, cwd=None, timeout=5, data=None, env=None):
    """(exit code, stdout bytes); -1 on a timeout or a missing tool, so no endpoint hangs on a slow child."""
    try:
        p = subprocess.run(argv, cwd=cwd, input=data, capture_output=True, timeout=timeout, env=env)
        return p.returncode, p.stdout
    except (OSError, subprocess.SubprocessError):
        return -1, b""


def _saved_for(sid, saved=None):
    """The Mac's saved session behind a board id (its roofd id, or the "store-xxxxxxxx" id of an old row)."""
    if saved is None:
        saved, _ = store()
    for d in saved:
        if d.get("herdrAgent") == sid or "store-" + (d.get("id") or "")[:8].lower() == sid:
            return d
    return None


def _live_info(sid):
    try:
        info = roofd("info", {"id": sid}, timeout=4)
        return info if isinstance(info, dict) and info.get("id") else None
    except RoofdError:
        return None


def _info_cwd(info):
    for k in ("work", "pwd", "cwd"):
        v = (info or {}).get(k) or ""
        if v.startswith("file://"):
            v = urlparse(v).path
        if v:
            return v
    return ""


def _row_for(sid):
    for b in board():
        if b["id"] == sid:
            return b
    return None


# ─────────────────────────────── LAB-2659 · one-tap approvals ───────────────────────────────
# A menu option: an optional cursor glyph, a number, ". " or ") ", the label. The cursor marks the live menu, so an
# agent's own numbered prose (a reply listing "1. … 2. …") never reads as a question.
OPTION_RE = re.compile(r"^\s*([❯›>▶▸➤→●]\s*)?(\d{1,2})[.)]\s+(.+?)\s*$")
YN_RE = re.compile(r"(\(y/n\)|\[y/n\]|\(yes/no\)|\[yes/no\])\s*:?\s*$", re.I)
SAFE_START = ("yes", "no", "approve", "allow", "reject", "deny", "proceed", "ok", "cancel")
UNSAFE_WORDS = ("don't ask", "dont ask", "do not ask", "always", "session", "future", "auto mode", "and allow",
                "all ", "tell ", "feedback", "type something", "chat about", "amend", "every")
FREE_TEXT = ("tell claude", "tell codex", "feedback", "type something", "chat about", "what to do differently")
FOOTER_RE = re.compile(r"(esc to cancel|enter to (select|confirm)|to navigate|↑/↓|choose|navigate|tab to amend)", re.I)
RULE_RE = re.compile(r"^[\s─━╌┄═\-]{8,}$")
# LAB-2778 · a question about a risky command: CleanCommand.isRisky on the phone (sudo, rm -rf, git push, git reset
# --hard, mkfs, dd if=) plus curl|sh, wget|sh, chmod -R 777, git clean -f, DROP TABLE/DATABASE, TRUNCATE TABLE and a
# fork bomb. Then every yes is unsafe (no Lock Screen Allow, Face ID in the app); a no / Esc stays safe.
RISKY_RE = re.compile(r"(^|[\s;&|(`\"'])(sudo\s|rm\s+-[a-z]*r[a-z]*f|rm\s+-[a-z]*f[a-z]*r|rm\s+(-[a-z]+\s+)*--recursive"
                      r"|git\s+push|git\s+reset\s+--hard|git\s+clean\s+-[a-z]*f|mkfs|dd\s+if="
                      r"|chmod\s+(-[a-z]+\s+)*-R\s+777|chmod\s+777\s+-R"
                      r"|(curl|wget)\b[^|\n]*\|\s*(sudo\s+)?(ba|z|da)?sh\b"
                      r"|drop\s+(table|database|schema)\b|truncate\s+table\b|:\(\)\s*\{)", re.I)
NEGATIVE_START = ("no", "reject", "deny", "cancel", "esc", "don't", "do not", "skip", "stop", "abort")


def is_risky(text):
    return bool(RISKY_RE.search(text or ""))


def mark_risky(q, context):
    """q from parse_question: when `context` (the screen above the menu, the question) names a risky command, set
    risky and mark every choice unsafe except a no / Esc."""
    q["risky"] = bool(q.get("risky")) or is_risky(context)
    if q["risky"]:
        for c in q.get("choices", []):
            low = c.get("label", "").lower().replace("’", "'")
            if not (low.startswith(NEGATIVE_START) or c.get("key") == "esc" and not c.get("text")):
                c["safe"] = False
    return q


def _clean_label(label):
    label = re.sub(r"\s+\((?:[a-z]|esc|enter|tab)\)\s*$", "", label.strip(), flags=re.I)   # Codex shortcut "(y)"
    return re.sub(r"^\[[ xX✓✔]\]\s+", "", label).strip()   # a multi-select box "[ ] "


def choice_safe(label):
    """True only for a plain yes / no / once: never 'don't ask again', 'always', a session-wide rule or a free reply."""
    low = label.lower().replace("’", "'")
    low = re.sub(r"\s*\(recommended\)", "", low)
    return low.startswith(SAFE_START) and not any(w in low for w in UNSAFE_WORDS)


def parse_question(text, agent=None):
    """The question on a session's screen and its choices: {text, choices: [{label, text, key?, safe}]}.
    `text`/`key` are what POST /api/sessions/<id>/input takes. Numbered menus (Claude Code, Codex, Kimi, Antigravity)
    answer with the digit; a (y/n) prompt with y or n and Enter. Nothing found: {text, choices: []}."""
    lines = [l.rstrip() for l in (text or "").replace("\r", "").split("\n")]
    while lines and not lines[-1].strip():
        lines.pop()
    tail = lines[-60:]
    # the last menu on screen: the last "1." whose 2., 3. … follow in order, with a cursor on one of them
    opts, start = [], None
    for i in range(len(tail) - 1, -1, -1):
        m = OPTION_RE.match(tail[i])
        if not m or m.group(2) != "1":
            continue
        found, want = [], 1
        for j in range(i, len(tail)):
            mm = OPTION_RE.match(tail[j])
            if mm and int(mm.group(2)) == want:
                found.append((j, bool(mm.group(1)), mm.group(3)))
                want += 1
        if len(found) >= 2 and any(c for _, c, _ in found) and len(tail) - found[-1][0] <= 25:
            opts, start = found, i
        break
    if opts:
        confirm = any(re.search(r"↵ confirm", l) for l in tail[opts[-1][0]:])
        choices = []
        for _, _, raw in opts:
            label = _clean_label(raw)
            c = {"label": label, "text": str(len(choices) + 1), "safe": choice_safe(label)}
            sc = re.search(r"\((esc|[a-z])\)\s*$", raw.strip(), re.I)
            if sc and sc.group(1).lower() == "esc":   # Codex: each choice has its own key, which acts at once
                c["text"], c["key"] = "", "esc"
            elif sc:
                c["text"] = sc.group(1).lower()
            elif confirm:
                c["key"] = "enter"   # Kimi: the digit moves the cursor, Enter confirms
            if any(w in label.lower() for w in FREE_TEXT):
                c["freeText"] = True
                c["safe"] = False
            choices.append(c)
        q = {"text": _question_text(tail[:start]), "choices": choices}
        return mark_risky(q, "\n".join(tail[max(0, start - 20):start]))
    for i, l in reversed(list(enumerate(tail[-6:]))):
        if YN_RE.search(l.strip()):
            q = YN_RE.sub("", l.strip()).strip()
            out = {"text": q, "choices": [{"label": "Yes", "text": "y", "key": "enter", "safe": True},
                                          {"label": "No", "text": "n", "key": "enter", "safe": True}]}
            here = len(tail) - 6 + i if len(tail) >= 6 else i
            return mark_risky(out, "\n".join(tail[max(0, here - 8):here + 1]))
    return {"text": "", "choices": []}


def _question_text(above):
    """The prompt above a menu: the nearest line ending in '?' (within a dozen lines), else the nearest text line."""
    near = []
    for l in reversed(above[-14:]):
        t = l.strip().strip("│").strip()
        if not t:
            continue   # Codex leaves blank lines inside its prompt
        if RULE_RE.match(t):
            if near:
                break
            continue
        near.append(t)
    for t in near:
        if t.endswith("?"):
            return re.sub(r"^[▶›>❯●]\s*", "", t)[:300]
    return re.sub(r"^[▶›>❯●]\s*", "", near[0])[:300] if near else ""


def card_question(card):
    """ONR-16 / ONR-20: a typed card from roofd's ask queue, in the same shape as a screen menu. Allow once or Deny only
    (never "always", never from a lock screen); the answer goes back through roofd askDone, not keystrokes."""
    kind = card.get("kind") or "Unknown"
    head = "%s card · %s" % (kind, card.get("title") or "")
    why = (card.get("why") or "").strip()
    detail = (card.get("detail") or "").strip()
    text = head + ("\n" + why if why else "") + ("\n\n" + detail[:1500] if detail else "")
    return {"text": text, "card": {"seq": card.get("seq"), "kind": kind, "source": card.get("source") or "",
                                   # 0.20.0 · ONR-73 (G-04): the card's parts, laid out on the iPad as on the Mac
                                   "title": card.get("title") or "", "why": why, "detail": detail[:4000]},
            "risky": kind in ("Shell", "Spend", "Account", "Unknown"),
            "choices": [{"label": "Allow once", "text": "1", "safe": kind in ("Files", "Send")},
                        {"label": "Deny", "text": "2", "safe": True}]}


def question(sid):
    info = _live_info(sid)
    if not info:
        raise RoofdError("session not running")
    if info.get("asks"):
        return card_question(info["asks"][0])
    text = roofd("read", {"id": sid, "lines": 60}).get("text", "")
    out = parse_question(text, info.get("agent"))
    if not out["text"]:
        out["text"] = info.get("question") or ""   # roofd's own reading of the question, when the screen has no menu
    return mark_risky(out, out["text"])


# ─────────────────────────────── LAB-2661 · diffs ───────────────────────────────
GIT_ENV = dict(os.environ, GIT_OPTIONAL_LOCKS="0", GIT_TERMINAL_PROMPT="0", LC_ALL="C")   # read only: never take index.lock
DIFF_CAP = 200 * 1024


def _git(repo, *args, timeout=5):
    code, out = _run(["/usr/bin/git", "-C", repo] + list(args), timeout=timeout, env=GIT_ENV)
    return code, out


def git_root(path):
    if not path or not os.path.isdir(path):
        return None
    code, out = _git(path, "rev-parse", "--show-toplevel", timeout=3)
    if code != 0:
        return None
    return out.decode("utf-8", "replace").strip() or None


def session_repo(sid):
    """The repo a session works in: its live folder, else the repo it last touched, else where it started."""
    info, d = _live_info(sid), _saved_for(sid) or {}
    dirs = [_info_cwd(info)] if info and not info.get("exited") else []
    dirs += [d.get("lastRepo") or "", d.get("repoPath") or "", _info_cwd(info) if info else ""]
    for x in dirs:
        r = git_root(os.path.expanduser(x)) if x else None
        if r:
            return r
    return None


def parse_porcelain_z(raw):
    """`git status --porcelain=v1 -z` → [(XY, path)]; a rename's old name (the next field) is skipped."""
    out, parts, i = [], raw.split("\0"), 0
    while i < len(parts):
        e = parts[i]
        i += 1
        if len(e) < 4:
            continue
        xy, path = e[:2], e[3:]
        if xy[0] in "RC":
            i += 1
        out.append((xy, path))
    return out


def parse_numstat_z(raw):
    """`git diff --numstat -z` → {path: (added, removed)}; binary files give (None, None)."""
    out, parts, i = {}, raw.split("\0"), 0
    while i < len(parts):
        e = parts[i]
        i += 1
        f = e.split("\t")
        if len(f) < 3:
            continue
        path = f[2]
        if path == "" and i + 1 < len(parts):   # rename: "a\tr\t\0old\0new\0"
            path = parts[i + 1]
            i += 2
        out[path] = (None if f[0] == "-" else int(f[0]), None if f[1] == "-" else int(f[1]))
    return out


def _is_binary(data):
    return b"\0" in data[:8192]


def changes(sid):
    repo = session_repo(sid)
    if not repo:
        return {"repo": None, "branch": None, "files": []}
    _, b = _git(repo, "rev-parse", "--abbrev-ref", "HEAD", timeout=3)
    code, st = _git(repo, "status", "--porcelain=v1", "-z", "--untracked-files=all", timeout=8)
    _, ns = _git(repo, "diff", "--numstat", "-z", "HEAD", timeout=8)
    stats = parse_numstat_z(ns.decode("utf-8", "replace"))
    files = []
    for xy, path in parse_porcelain_z(st.decode("utf-8", "replace"))[:500]:
        status = "??" if xy == "??" else (xy[0] if xy[0] != " " else xy[1])
        added, removed = stats.get(path, (0, 0))
        if xy == "??":
            added, removed = _count_lines(os.path.join(repo, path)), 0
        files.append({"path": path, "status": status, "added": added, "removed": removed})
    return {"repo": repo.replace(HOME, "~", 1), "branch": b.decode().strip() or None, "files": files,
            "ok": code == 0}


def _count_lines(full):
    try:
        if not os.path.isfile(full) or os.path.getsize(full) > 2 << 20:   # a FIFO or /dev/zero link would hang
            return None
        with open(full, "rb") as f:
            data = f.read((2 << 20) + 1)
        return None if _is_binary(data) else data.count(b"\n") + (0 if data.endswith(b"\n") or not data else 1)
    except OSError:
        return None


def safe_rel(repo, rel):
    """The full path of `rel` inside `repo`, or None when it would leave the repo (.., absolute, a symlink out)."""
    if not rel or rel.startswith("/") or "\0" in rel or rel.startswith("~"):
        return None
    root = os.path.realpath(repo)
    full = os.path.realpath(os.path.join(root, rel))
    return full if full.startswith(root + os.sep) else None


def file_diff(sid, rel):
    repo = session_repo(sid)
    if not repo:
        raise RoofdError("no git repo for this session")
    full = safe_rel(repo, rel)
    if not full:
        raise ValueError("path outside the repo")
    rel = os.path.relpath(full, os.path.realpath(repo))
    _, out = _git(repo, "diff", "--no-color", "--no-ext-diff", "HEAD", "--", rel, timeout=8)
    if not out.strip() and os.path.isfile(full):
        _, tracked = _git(repo, "ls-files", "--", rel, timeout=3)
        if not tracked.strip():   # untracked: the whole file as added
            try:
                with open(full, "rb") as f:
                    data = f.read(DIFF_CAP + 1)
            except OSError:
                data = b""
            if _is_binary(data):
                return {"path": rel, "diff": "", "binary": True, "truncated": False}
            body = data.decode("utf-8", "replace").split("\n")
            if body and body[-1] == "":
                body.pop()
            out = ("--- /dev/null\n+++ b/%s\n@@ -0,0 +1,%d @@\n" % (rel, len(body)) +
                   "".join("+" + l + "\n" for l in body)).encode()
    binary = out.startswith(b"Binary files") or b"\nBinary files " in out[:4096] or b"GIT binary patch" in out[:4096]
    truncated = len(out) > DIFF_CAP
    return {"path": rel, "diff": "" if binary else out[:DIFF_CAP].decode("utf-8", "replace"), "binary": binary,
            "truncated": truncated}


# ─────────────────────────────── LAB-2664 · search ───────────────────────────────
def _snippet(text, i, n):
    a, b = max(0, i - 40), min(len(text), i + n + 60)
    return ("…" if a else "") + " ".join(text[a:b].split()) + ("…" if b < len(text) else "")


def search(q):
    ql = (q or "").strip().lower()
    if not ql:
        return {"results": []}
    out, screens = [], 0
    for r in board():   # board order, old rows included
        hit = None
        fields = [("name", r.get("name") or ""), ("workstream", r.get("workstream") or ""),
                  ("tag", " ".join(t["label"] for t in r.get("tags") or [])), ("caption", r.get("caption") or "")]
        for where, val in fields:
            i = val.lower().find(ql)
            if i >= 0:
                hit = {"where": where, "snippet": _snippet(val, i, len(ql))}
                break
        if hit is None and r.get("live") and screens < 30:
            screens += 1
            try:
                text = roofd("read", {"id": r["id"], "lines": 200}, timeout=3).get("text", "")
            except RoofdError:
                text = ""
            i = text.lower().find(ql)
            if i >= 0:
                hit = {"where": "screen", "snippet": _snippet(text, i, len(ql))}
        if hit:
            out.append(dict(r, hit=hit))
            if len(out) >= 50:
                break
    return {"results": out}


# ─────────────────────────────── LAB-2665 · project context (Linear) ───────────────────────────────
LINEAR_KEY = os.path.join(HOME, ".config/linear-commit-hook/api-key")
LINEAR_URL = "https://api.linear.app/graphql"
_linear_cache = {}
_linear_lock = threading.Lock()
ISSUE_FIELDS = "identifier title url state{name type} project{name}"


def linear(query, variables=None, ttl=60, key_path=None):
    """One Linear GraphQL call (cached 60 s). The key stays on the Mac: the phone only ever gets the results."""
    key = workplus.linear_key(key_path or LINEAR_KEY)
    if not key:
        raise RoofdError("no Linear key on this Mac")
    ck = json.dumps([hashlib.sha256(key.encode()).hexdigest(), query, variables], sort_keys=True)
    with _linear_lock:
        hit = _linear_cache.get(ck)
        if hit and time.time() - hit[0] < ttl:
            return hit[1]
    req = urllib.request.Request(LINEAR_URL, data=json.dumps({"query": query, "variables": variables or {}}).encode(),
                                 headers={"Authorization": key, "Content-Type": "application/json",
                                          "User-Agent": "roof-bridge/" + VERSION})
    try:
        with urllib.request.urlopen(req, timeout=6) as r:
            data = json.loads(r.read().decode("utf-8", "replace"))
    except Exception as e:   # offline, DNS, 4xx: the caller answers without Linear
        raise RoofdError("Linear unreachable (%s)" % e.__class__.__name__)
    if not isinstance(data, dict) or (data.get("errors") and not data.get("data")):
        raise RoofdError("Linear error")
    out = data.get("data") or {}
    with _linear_lock:
        if len(_linear_cache) > 200:
            _linear_cache.clear()
        _linear_cache[ck] = (time.time(), out)
    return out


def _issue(n):
    if not n:
        return None
    proj = ((n.get("project") or {}).get("name") or "")
    return {"key": n.get("identifier"), "title": n.get("title") or "", "status": (n.get("state") or {}).get("name"),
            "project": proj.split(" · ", 1)[0], "url": n.get("url")}


def linear_issues(keys, call=None):
    """{KEY: issue} for issue keys, in one aliased query."""
    keys = [k for k in keys if ISSUE_RE.match(k)][:25]
    if not keys:
        return {}
    q = "query(%s){%s}" % (", ".join("$k%d: String!" % i for i in range(len(keys))),
                           " ".join("i%d: issue(id: $k%d){%s}" % (i, i, ISSUE_FIELDS) for i in range(len(keys))))
    data = (call or linear)(q, {"k%d" % i: k for i, k in enumerate(keys)})
    out = {}
    for i, k in enumerate(keys):
        it = _issue(data.get("i%d" % i))
        if it:
            out[k] = it
    return out


def context(sid):
    d = _saved_for(sid) or {}
    workstream = d.get("workstream") or ""
    if not workstream:
        workstream = _phone_seats().get("ws:" + sid) or ""
    keys = []
    for k in [d.get("ticket")] + [(t or {}).get("key") for t in d.get("moreTickets") or []] + list(d.get("reviewedTickets") or []):
        if k and k not in keys:
            keys.append(k)
    out = {"workstream": workstream, "objective": d.get("objective") or "", "team": d.get("ticketTeam") or "",
           "project": None, "tickets": [{"key": k, "title": "", "status": None, "url": None} for k in keys],
           "linear": os.path.exists(LINEAR_KEY)}
    try:
        found = linear_issues(keys)
        out["tickets"] = [dict(found.get(k) or t) for k, t in zip(keys, out["tickets"])]
        if workstream:
            ps = linear('query($n: String!){projects(first: 1, filter: {name: {startsWithIgnoreCase: $n}})'
                        '{nodes{name url status{name}}}}', {"n": workstream})
            nodes = (ps.get("projects") or {}).get("nodes") or []
            if nodes:
                out["project"] = {"code": nodes[0]["name"].split(" · ", 1)[0], "name": nodes[0]["name"],
                                  "url": nodes[0].get("url"), "status": (nodes[0].get("status") or {}).get("name")}
    except RoofdError:
        out["linear"] = False
    return out


# ─────────────────────────────── ONR-93 · the open session's own tabs (sessionplus.py) ───────────────────────────────
SESSION_TABS = ("agents", "tabs", "subagents", "crew", "plan", "view")


def _session_subagents(sid, d):
    agent, path, _ = find_transcript(sid)
    return sessionplus.subagents(agent or (d or {}).get("agent") or "", path)


def _session_crew(sid, saved, rows, d):
    row = next((r for r in rows if r["id"] == sid), None)
    lead = d or {"agent": (row or {}).get("agent") or "shell", "model": (row or {}).get("model")}
    helpers = sessionplus.delegated(saved, rows, sid)
    return sessionplus.crew(lead, sessionplus.load_roles(), len(helpers), helpers)


def _session_usage(sid):
    info = _live_info(sid)
    pid = (info or {}).get("pid")
    if not pid:   # session_roots reads the holder's pid from the list
        try:
            pid = next((s.get("pid") for s in roofd("list").get("sessions", []) if s.get("id") == sid), None)
        except RoofdError:
            pid = None
    if not pid:
        return None
    try:
        return sessionplus.usage(machine.parse_ps(machine.run(machine.PS_ARGS)), int(pid))
    except (TypeError, ValueError):
        return None


def session_tab(sid, action):
    """GET /api/sessions/<id>/{agents,tabs,subagents,crew,plan,view}: the Mac's session tabs, read-only (ONR-93)."""
    saved, _ = store()
    rows = board()
    d = sessionplus.find(saved, sid)
    row = next((r for r in rows if r["id"] == sid), None)
    empty_tree = {"root": sid, "focus": sid, "nodes": [], "events": [],
                  "stats": {"sessions": 0, "helpers": 0, "reviewerSessions": 0, "rounds": 0, "findingsRounds": 0, "passed": False}}
    if action == "agents":
        return sessionplus.agents(saved, rows, sid) or empty_tree
    if action == "subagents":
        page = _session_subagents(sid, d)
        if row and row.get("live"):
            root = (_live_info(sid) or {}).get("pid")
            if root and str(root).isdigit() and int(root) > 1:
                # Only executable names, never command arguments, paths or environment.
                procs = machine.parse_ps(machine.run(machine.PS_ARGS))
                if int(root) in procs:
                    page["processes"] = [{"pid": pid, "name": procs[pid]["name"], "elapsed": procs[pid]["etime"]}
                                         for pid in sorted(machine.descendants(procs, int(root)) - {int(root)})]
        return page
    if action == "crew":
        return _session_crew(sid, saved, rows, d)
    if action == "tabs":
        subs = len(_session_subagents(sid, d)["subagents"])
        try:
            n_changes = len(changes(sid)["files"])
        except Exception:   # noqa: BLE001 a count on a tab is a nicety; the strip still shows
            n_changes = 0
        try:
            offers = len(viewer_offers(sid)["offers"])
        except Exception:   # noqa: BLE001
            offers = 0
        return sessionplus.tabs(saved, rows, sid, subs, n_changes, offers)
    if action == "plan":
        try:
            ctx = context(sid)
        except Exception:   # noqa: BLE001 Linear down: the session's own keys still show
            ctx = None
        return sessionplus.plan(d, row, ctx, _session_usage(sid) if row and row.get("live") else None)
    # view (ONR-90): a finished session read-only; nothing starts or resumes
    return sessionplus.view(d, row, timeline(sid), _session_subagents(sid, d), _session_crew(sid, saved, rows, d),
                            sessionplus.agents(saved, rows, sid) or empty_tree)


def issues(project, q, call=None):
    call = call or linear
    project, q = (project or "").strip(), (q or "").strip()
    if ISSUE_RE.match(q.upper()):
        return {"issues": list(linear_issues([q.upper()], call).values())}
    f = {"state": {"type": {"nin": ["completed", "canceled", "duplicate"]}}}
    if project:
        f["project"] = {"name": {"startsWithIgnoreCase": project}}
    if q:
        f["title"] = {"containsIgnoreCase": q}
    data = call("query($f: IssueFilter){issues(first: 30, filter: $f, orderBy: updatedAt){nodes{%s}}}" % ISSUE_FIELDS,
                  {"f": f})
    return {"issues": [_issue(n) for n in (data.get("issues") or {}).get("nodes") or []]}


# ─────────────────────────────── LAB-2666 · dev-server preview ───────────────────────────────
PREVIEW_PORTS = range(3980, 4000)
PREVIEW_IDLE = 30 * 60
_previews = {}   # target port → {"port", "key", "sock", "last", "active"}
_preview_lock = threading.Lock()


def process_tree(root):
    """root and every descendant pid (ps -axo pid,ppid)."""
    _, out = _run(["/bin/ps", "-axo", "pid=,ppid="], timeout=3)
    kids = {}
    for line in out.decode().splitlines():
        f = line.split()
        if len(f) == 2 and f[0].isdigit() and f[1].isdigit():
            kids.setdefault(int(f[1]), []).append(int(f[0]))
    seen, todo = set(), [int(root)]
    while todo:
        p = todo.pop()
        if p not in seen:
            seen.add(p)
            todo.extend(kids.get(p, []))
    return seen


def parse_lsof_listen(raw):
    """`lsof -Fpcn` records → [{port, command, pid}] for sockets on loopback or every address."""
    out, pid, cmd = {}, None, ""
    for line in raw.splitlines():
        if not line:
            continue
        tag, val = line[0], line[1:]
        if tag == "p":
            pid = int(val) if val.isdigit() else None
        elif tag == "c":
            cmd = val
        elif tag == "n" and ":" in val:
            host, _, port = val.rpartition(":")
            if host in ("127.0.0.1", "[::1]", "*", "localhost", "0.0.0.0", "[::]") and port.isdigit():
                out.setdefault(int(port), {"port": int(port), "command": cmd, "pid": pid})
    return sorted(out.values(), key=lambda x: x["port"])


def ports(sid):
    info = _live_info(sid)
    if not info or not info.get("pid"):
        return []
    pids = process_tree(info["pid"])
    _, out = _run(["/usr/sbin/lsof", "-a", "-p", ",".join(str(p) for p in sorted(pids)), "-iTCP", "-sTCP:LISTEN",
                   "-P", "-n", "-Fpcn"], timeout=5)
    own = {PORT} | set(PREVIEW_PORTS) | set(BROWSE_PORTS)
    return [p for p in parse_lsof_listen(out.decode("utf-8", "replace")) if p["port"] not in own]


def preview_auth(path, cookie, key, name="orpk"):
    """("ok"|"redirect"|"deny", location). The first visit carries ?k=<key>: it trades it for an HttpOnly cookie and
    a redirect to the same URL without k, so the key leaves the address bar; later requests need the cookie."""
    url = urlparse(path)
    pairs = parse_qsl(url.query, keep_blank_values=True)
    ks = [v for k, v in pairs if k == "k"]
    if ks:
        if not hmac.compare_digest(ks[0].encode(), key.encode()):
            return "deny", None
        rest = [(k, v) for k, v in pairs if k != "k"]
        return "redirect", (url.path or "/") + ("?" + urlencode(rest) if rest else "")
    for part in (cookie or "").split(";"):   # one cookie per preview, so two previews don't lock each other out
        cname, _, val = part.strip().partition("=")
        if cname == name and hmac.compare_digest(val.encode(), key.encode()):
            return "ok", None
    return "deny", None


def _strip_cookie(cookie):
    keep = [p.strip() for p in (cookie or "").split(";") if p.strip() and not re.match(r"orpk\d*=", p.strip())]
    return "; ".join(keep)


def _splice(client, upstream, entry):
    def pump(src, dst):
        try:
            while True:
                data = src.recv(65536)
                if not data:
                    break
                entry["last"] = time.time()
                dst.sendall(data)
        except OSError:
            pass
        finally:
            try:
                dst.shutdown(socket.SHUT_WR)
            except OSError:
                pass
    t = threading.Thread(target=pump, args=(client, upstream), daemon=True)
    t.start()
    pump(upstream, client)
    for s in (client, upstream):
        try:
            s.close()
        except OSError:
            pass


def _preview_conn(conn, target, entry):
    """One browser connection: check the key, rewrite Host (dev servers check it), then splice raw bytes, so plain
    HTTP and a WebSocket upgrade (Vite/Next HMR) both pass. Plain requests go upstream with Connection: close, one
    request per connection, so every request is checked."""
    with _preview_lock:
        entry["active"] += 1
    try:
        conn.settimeout(30)
        buf = b""
        while b"\r\n\r\n" not in buf:
            c = conn.recv(65536)
            if not c:
                return
            buf += c
            if len(buf) > 65536:
                return
        head, rest = buf.split(b"\r\n\r\n", 1)
        lines = head.decode("latin-1").split("\r\n")
        try:
            method, path, ver = lines[0].split(" ", 2)
        except ValueError:
            return
        headers = []
        for l in lines[1:]:
            k, _, v = l.partition(":")
            headers.append((k.strip(), v.strip()))
        hget = {k.lower(): v for k, v in headers}
        cname = "orpk%d" % target
        verdict, loc = preview_auth(path, hget.get("cookie", ""), entry["key"], cname)
        if verdict == "redirect":
            conn.sendall(("HTTP/1.1 302 Found\r\nLocation: %s\r\nSet-Cookie: %s=%s; Path=/; HttpOnly; SameSite=Lax\r\n"
                          "Content-Length: 0\r\nConnection: close\r\n\r\n" % (loc, cname, entry["key"])).encode())
            return
        if verdict != "ok":
            conn.sendall(b"HTTP/1.1 403 Forbidden\r\nContent-Type: text/plain\r\nContent-Length: 39\r\n"
                         b"Connection: close\r\n\r\nOpen this preview from the iPhone app.\n")
            return
        upgrade = "upgrade" in hget.get("connection", "").lower()
        out = ["%s %s %s" % (method, path, ver)]
        for k, v in headers:
            kl = k.lower()
            if kl == "host":
                v = "localhost:%d" % target
            elif kl == "cookie":
                v = _strip_cookie(v)
                if not v:
                    continue
            elif kl in ("connection", "keep-alive", "proxy-connection") and not upgrade:
                continue
            elif kl == "origin":
                v = "http://localhost:%d" % target
            out.append("%s: %s" % (k, v))
        if not upgrade:
            out.append("Connection: close")
        up = socket.create_connection(("127.0.0.1", target), timeout=5)
        up.settimeout(None)
        conn.settimeout(None)
        up.sendall(("\r\n".join(out) + "\r\n\r\n").encode("latin-1") + rest)
        _splice(conn, up, entry)
    except OSError:
        pass
    finally:
        with _preview_lock:
            entry["active"] -= 1
            entry["last"] = time.time()
        try:
            conn.close()
        except OSError:
            pass


def _preview_serve(target, entry):
    s = entry["sock"]
    s.settimeout(30)
    while True:
        try:
            conn, _ = s.accept()
        except socket.timeout:
            if entry["active"] == 0 and time.time() - entry["last"] > PREVIEW_IDLE:
                break
            continue
        except OSError:
            break
        entry["last"] = time.time()
        threading.Thread(target=_preview_conn, args=(conn, target, entry), daemon=True).start()
    with _preview_lock:
        if _previews.get(target) is entry:
            del _previews[target]
    try:
        s.close()
    except OSError:
        pass
    log("preview %d closed (idle)" % target)


def preview(target, host):
    """Start (or reuse) the proxy for a localhost port; the URL the phone opens."""
    target = int(target)
    if not 0 < target < 65536 or target == PORT or target in PREVIEW_PORTS:
        raise ValueError("bad port")
    with _preview_lock:
        entry = _previews.get(target)
        if entry is None:
            s = None
            for p in PREVIEW_PORTS:
                s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
                try:
                    s.bind((HOST, p))
                    s.listen(32)
                    break
                except OSError:
                    s.close()
                    s = None
            if s is None:
                raise RoofdError("no free preview port (3980-3999)")
            entry = {"port": s.getsockname()[1], "key": secrets.token_urlsafe(24), "sock": s, "last": time.time(),
                     "active": 0}
            _previews[target] = entry
            threading.Thread(target=_preview_serve, args=(target, entry), daemon=True).start()
            log("preview %d on %d" % (target, entry["port"]))
        entry["last"] = time.time()
    h = (host or "").strip()
    if h.startswith("["):
        h = h[:h.index("]") + 1]
    else:
        h = h.rsplit(":", 1)[0] if h.count(":") == 1 else h
    return {"url": "http://%s:%d/?k=%s" % (h or "127.0.0.1", entry["port"], entry["key"]), "port": entry["port"],
            "target": target, "idleMinutes": PREVIEW_IDLE // 60}


# ─────────────────────────────── 0.17.0 · LAB-2891 · the Viewer through this Mac ───────────────────────────────
# One authenticated HTTP proxy (CONNECT for https and WebSockets, absolute-form for plain http). The iPad and iPhone
# Viewer point their web view at it, so a page keeps its real address and every request leaves from this Mac: a
# localhost app calling another localhost port works, and so does a host only this Mac's VPN reaches. Reached on the
# LAN or Tailscale only (never through the relay). The password is new every time the proxy starts; it stops after
# BROWSE_IDLE with nothing open.
BROWSE_PORTS = range(3940, 3950)
BROWSE_IDLE = 30 * 60
BROWSE_USER = "roof"
_browse = {}   # {"port", "key", "sock", "last", "active"} while the proxy runs
_browse_lock = threading.Lock()


def _browse_conn(conn, entry):
    with _browse_lock:
        entry["active"] += 1
    try:
        conn.settimeout(30)
        buf = b""
        while b"\r\n\r\n" not in buf:
            c = conn.recv(65536)
            if not c:
                return
            buf += c
            if len(buf) > 65536:
                return
        head, rest = buf.split(b"\r\n\r\n", 1)
        try:
            req = browse.parse_request(head)
        except browse.BadRequest as e:
            conn.sendall(browse.error_page("400 Bad Request", str(e)))
            return
        if not browse.auth_ok(req["headers"], BROWSE_USER, entry["key"]):
            conn.sendall(browse.DENY)
            return
        if req["port"] in (PORT, entry["port"]):   # the helper's own API and proxy are never reached through it
            conn.sendall(browse.error_page("403 Forbidden", "Not through the Viewer."))
            return
        try:
            up = socket.create_connection((browse.dial_host(req["host"]), req["port"]), timeout=8)
        except OSError as e:
            conn.sendall(browse.error_page("502 Bad Gateway", "This Mac could not reach %s:%d (%s)."
                                           % (req["host"], req["port"], e.strerror or e)))
            return
        up.settimeout(None)
        conn.settimeout(None)
        if req["tunnel"]:
            conn.sendall(b"HTTP/1.1 200 Connection Established\r\n\r\n")
            if rest:
                up.sendall(rest)
        else:
            up.sendall(browse.forward_head(req) + rest)
        _splice(conn, up, entry)
    except OSError:
        pass
    finally:
        with _browse_lock:
            entry["active"] -= 1
            entry["last"] = time.time()
        try:
            conn.close()
        except OSError:
            pass


def _browse_serve(entry):
    s = entry["sock"]
    s.settimeout(30)
    while True:
        try:
            conn, _ = s.accept()
        except socket.timeout:
            if entry["active"] == 0 and time.time() - entry["last"] > BROWSE_IDLE:
                break
            continue
        except OSError:
            break
        entry["last"] = time.time()
        threading.Thread(target=_browse_conn, args=(conn, entry), daemon=True).start()
    with _browse_lock:
        if _browse.get("sock") is s:
            _browse.clear()
    try:
        s.close()
    except OSError:
        pass
    log("browse proxy closed (idle)")


def browse_start(host):
    """Start (or reuse) the Viewer's proxy; what the app puts in its web view's proxy settings."""
    with _browse_lock:
        if not _browse:
            s = None
            for p in BROWSE_PORTS:
                s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
                try:
                    s.bind((HOST, p))
                    s.listen(64)
                    break
                except OSError:
                    s.close()
                    s = None
            if s is None:
                raise RoofdError("no free Viewer port (3940-3949)")
            _browse.update({"port": s.getsockname()[1], "key": secrets.token_urlsafe(24), "sock": s,
                            "last": time.time(), "active": 0})
            threading.Thread(target=_browse_serve, args=(_browse,), daemon=True).start()
            log("browse proxy on %d" % _browse["port"])
        _browse["last"] = time.time()
        entry = dict(_browse)
    h = (host or "").strip()
    if h.startswith("["):
        h = h[1:h.index("]")]
    else:
        h = h.rsplit(":", 1)[0] if h.count(":") == 1 else h
    return {"host": h or "127.0.0.1", "port": entry["port"], "user": BROWSE_USER, "password": entry["key"],
            "idleMinutes": BROWSE_IDLE // 60}


def viewer_offers(sid):
    """What the session's Viewer offers: its servers, then the addresses it printed (LAB-2890 on the iPad/iPhone)."""
    try:
        text = roofd("read", {"id": sid, "lines": 400}, timeout=4).get("text", "")
    except RoofdError:
        text = ""
    return {"offers": browse.offers(ports(sid), browse.extract(text))}


# ─────────────────────────────── 0.12.0 · LAB-ONEROOF-IPAD v3: the Mac (machine.py) ───────────────────────────────
def session_roots():
    """{root pid: (session id, name)} for every live roofd session, so a server or a process names its session."""
    names = {}
    try:
        names = {r.get("id"): (r.get("name") or r.get("label") or r.get("id")) for r in board()}
    except Exception:   # noqa: BLE001 the list is a nicety here; pids alone still work
        pass
    out = {}
    try:
        for s in roofd("list").get("sessions", []):
            if s.get("pid"):
                out[int(s["pid"])] = (s.get("id"), names.get(s.get("id")) or s.get("label") or s.get("id"))
    except RoofdError:
        pass
    return out


def localhost_servers(chrome=False):
    procs = machine.parse_ps(machine.run(machine.PS_ARGS))
    own = {PORT} | set(PREVIEW_PORTS) | set(BROWSE_PORTS)
    out = {"servers": machine.localhost(machine.run(machine.LSOF_ARGS, timeout=8), procs, session_roots(), own)}
    if chrome:
        out["chrome"] = machine.chrome_localhost()
    return out


def end_process(pid):
    procs = machine.parse_ps(machine.run(machine.PS_ARGS))
    why = machine.can_end(pid, procs.get(pid))
    if why:
        raise ValueError(why)
    os.kill(pid, 15)   # SIGTERM: the process may save and quit
    return {"ok": True, "pid": pid, "name": procs[pid]["name"]}


# ─────────────────────────────── LAB-2682 · image attach ───────────────────────────────
PASTES = os.path.join(HOME, "Library/Caches/OneRoof/pastes")   # where the Mac app keeps pasted images
ATTACH_MAX = 20 << 20
ATTACH_EXT = {"image/png": "png", "image/jpeg": "jpg", "image/jpg": "jpg", "image/heic": "heic", "image/heif": "heic",
              "image/gif": "gif"}


def attach_name(stamp, ext, exists):
    """phone-<YYYYMMDD-HHMMSS>-<n>.<ext>, the first n that is free (HEIC is stored as its PNG name too)."""
    n = 1
    while exists("phone-%s-%d.%s" % (stamp, n, ext)) or (ext == "heic" and exists("phone-%s-%d.png" % (stamp, n))):
        n += 1
    return "phone-%s-%d.%s" % (stamp, n, ext)


def attach_typed(path):
    """What gets typed into the session: the path (quoted only when it has a space) and one space, no Enter."""
    return (shlex.quote(path) if " " in path else path) + " "


def attach(sid, ctype, data, type_it):
    ext = ATTACH_EXT.get((ctype or "").split(";")[0].strip().lower())
    if not ext:
        raise ValueError("send image/png, image/jpeg, image/heic or image/gif")
    os.makedirs(PASTES, exist_ok=True)
    for _ in range(20):   # two uploads in the same second: the loser takes the next number
        name = attach_name(time.strftime("%Y%m%d-%H%M%S"), ext, lambda n: os.path.exists(os.path.join(PASTES, n)))
        path = os.path.join(PASTES, name)
        try:
            fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
            break
        except FileExistsError:
            continue
    else:
        raise RoofdError("could not pick a file name for the image")
    with os.fdopen(fd, "wb") as f:
        f.write(data)
    if ext == "heic":   # agents read PNG, not HEIC
        png = path[:-5] + ".png"
        code, _ = _run(["/usr/bin/sips", "-s", "format", "png", path, "--out", png], timeout=30)
        if code != 0 or not os.path.exists(png):
            os.unlink(path)
            raise RoofdError("could not convert HEIC to PNG")
        os.unlink(path)
        os.chmod(png, 0o600)
        path = png
    typed = False
    if type_it:
        roofd("input", {"id": sid, "text": attach_typed(path)})
        typed = True
    return {"path": path, "bytes": os.path.getsize(path), "typed": typed}


# ─────────────────────────────── LAB-2677 · conversation map ───────────────────────────────
# The agent's own transcript (Claude JSONL, Codex rollout JSONL) read into milestones (each prompt, plus landmarks:
# plan, commit, compact, question) holding steps (edits, commands, reads, replies …). Parsed once and then
# incrementally from the last byte offset as the file grows; the step detail re-reads only its own lines.
# ─────────────────────────────── LAB-2825/2826/2827 · Files ───────────────────────────────
OUTBOX = os.environ.get("ROOF_OUTBOX") or os.path.join(SUPPORT, "bridge", "shared.jsonl")   # roof-share writes here
def git_tracked(paths):
    """The subset of `paths` that git tracks (grouped by repo; one ls-files per repo). Read only."""
    out, by_repo = set(), {}
    for p in paths:
        r = git_root(os.path.dirname(p))
        if r:
            by_repo.setdefault(os.path.realpath(r), []).append(p)
    for repo, ps in by_repo.items():
        rels = [os.path.relpath(p, repo) for p in ps]
        code, raw = _git(repo, "ls-files", "-z", "--", *rels, timeout=5)
        if code == 0:
            out |= {os.path.join(repo, x) for x in raw.decode("utf-8", "replace").split("\0") if x}
    return out


FILES = artifacts.Index(OUTBOX, tracked=git_tracked)
FILES_DAYS = 3          # the inbox looks at sessions active in the last 3 days
FILES_SESSIONS = 30     # and at most this many of them
_spec_cache = {}        # sid → (made at, spec): the transcript, launch time and folder rarely change


def files_spec(sid, row=None):
    """{sid, name, transcript, launched, root, cwd} for one session (cached a minute)."""
    hit = _spec_cache.get(sid)
    if hit and time.time() - hit[0] < 60:
        return hit[1]
    agent, path, launched = find_transcript(sid)
    info, d = _live_info(sid), _saved_for(sid) or {}
    cwd = os.path.expanduser(_info_cwd(info) or d.get("repoPath") or (row or {}).get("cwd") or "")
    repo = session_repo(sid)
    root = repo or cwd
    launched = launched or (info or {}).get("created") or (row or {}).get("created")
    spec = {"sid": sid, "name": (row or {}).get("name") or d.get("name") or (info or {}).get("label") or sid,
            "transcript": path, "launched": launched, "root": os.path.realpath(root) if root else "", "git": bool(repo),
            "cwd": os.path.realpath(cwd) if cwd else ""}
    _spec_cache[sid] = (time.time(), spec)
    return spec


def _files_rows():
    now = time.time()
    rows = [r for r in board() if not str(r.get("id", "")).startswith("store-") and
            (r.get("live") or now - (r.get("lastActive") or 0) < FILES_DAYS * 86400)]
    rows.sort(key=lambda r: (not r.get("live"), -(r.get("lastActive") or 0)))
    return rows[:FILES_SESSIONS]


def _shares_by_owner(specs):
    owned, loose = {}, []
    for e in artifacts.read_outbox(OUTBOX):
        o = artifacts.share_owner(e, specs)
        (owned.setdefault(o, []) if o else loose).append(e)
    return owned, loose


def _tag(entries, spec):
    return [dict(e, sessionName=spec["name"]) for e in entries]


def session_files(sid):
    """GET /api/sessions/<id>/files: what this session made, newest first."""
    spec = files_spec(sid, _row_for(sid))
    owned, _ = _shares_by_owner([spec])
    return {"files": _tag(FILES.for_session(spec, owned.get(sid, [])), spec), "session": sid}


_all_files = {"at": 0.0, "out": None, "busy": False}
_all_cv = threading.Condition()
ALL_FILES_FRESH = 20     # seconds a result is served as is; older: served while a new scan runs behind it


def all_files():
    """GET /api/files: the last scan at once (a first scan of every session can take seconds, more than the phone
    waits), refreshed in the background when it is older than 20 s; the first call ever scans while it waits."""
    with _all_cv:
        out, at = _all_files["out"], _all_files["at"]
        if out is not None:
            if time.time() - at >= ALL_FILES_FRESH and not _all_files["busy"]:
                _all_files["busy"] = True
                threading.Thread(target=_rescan_files, daemon=True).start()
    if out is not None:
        return _with_new_shares(out, at)
    with _all_cv:
        if _all_files["busy"]:   # the first scan is running (the warm-up or another call): wait for it, not a second scan
            _all_cv.wait_for(lambda: not _all_files["busy"], timeout=60)
            if _all_files["out"] is not None:
                return _all_files["out"]
        _all_files["busy"] = True
    return _rescan_files()


def _with_new_shares(out, since):
    """The last scan plus files shared after it, so a roof-share shows on the phone at once (not after the rescan)."""
    new = [e for e in artifacts.read_outbox(OUTBOX) if (e.get("at") or 0) >= since - 1]
    if not new:
        return out
    specs = [s for _, s in _spec_cache.values()]
    owned, loose = {}, []
    for e in new:
        o = artifacts.share_owner(e, specs)
        (owned.setdefault(o, []) if o else loose).append(e)
    extra = [FILES.unowned(loose)]
    for sid, es in owned.items():
        spec = next(s for s in specs if s["sid"] == sid)
        extra.append([dict(r, sid=sid) for r in _tag(FILES.unowned(es), spec)])
    return dict(out, files=artifacts.merge([out["files"]] + extra))


def _start_files_scan():
    """The warm-up at start: one scan, unless one is already running."""
    with _all_cv:
        if _all_files["busy"]:
            return
        _all_files["busy"] = True
    _rescan_files()


def _rescan_files():
    """Runs only in the caller that set busy; clears it (and wakes waiters) when done."""
    try:
        out = _scan_all_files()
        with _all_cv:
            _all_files.update(at=time.time(), out=out)
        return out
    except Exception as e:
        log("files: %s" % e)
        raise
    finally:
        with _all_cv:
            _all_files["busy"] = False
            _all_cv.notify_all()


def _scan_all_files():
    specs = [files_spec(r["id"], r) for r in _files_rows()]
    owned, loose = _shares_by_owner(specs)
    lists = [_tag(FILES.for_session(s, owned.get(s["sid"], [])), s) for s in specs]
    lists.append(FILES.unowned(loose))
    return {"files": artifacts.merge(lists), "sessions": len(specs)}


def file_meta(fid):
    hit = FILES.resolve(fid)
    if not hit:
        raise KeyError(fid)
    real, st, sid = hit
    return artifacts.describe(real, st, "agent", sid)


def file_chunk(fid, offset, length, relayed=False):
    hit = FILES.resolve(fid)
    if not hit:
        raise KeyError(fid)
    real, st, _ = hit
    if relayed and st.st_size > artifacts.RELAY_FILE_MAX:
        raise artifacts_too_big(st.st_size)
    return artifacts.read_chunk(real, st, offset, length)


class artifacts_too_big(Exception):
    def __init__(self, size):
        super().__init__("%.0f MB is too large to send through the relay (25 MB max); open it at home or on Tailscale"
                         % (size / 1048576.0))


def file_thumb(fid, size):
    hit = FILES.resolve(fid)
    if not hit:
        raise KeyError(fid)
    png = artifacts.thumbnail(hit[0], hit[1], max(64, min(int(size or 240), 600)))
    return {"id": fid, "png": base64.b64encode(png).decode() if png else None}


SHARE_LATE = 600   # a share written while the helper was down still alerts if it is under 10 minutes old


def _share_mark():
    return OUTBOX + ".alerted"   # how many shares have been alerted (survives a helper restart)


def share_events(st, specs_fn=None, now=None):
    """[(entry, spec-or-None)] for shares written since the last beat. The count is kept on disk, so shares written
    while the helper was down alert on the first beat (if under 10 minutes old); with no count yet the first beat only
    seeds. The count moves only after the events are built (a failed board read retries next beat)."""
    shares = artifacts.read_outbox(OUTBOX)
    seen = st.get("shares")
    if seen is None:
        try:
            with open(_share_mark()) as f:
                seen = int(f.read().strip() or "0")
        except (OSError, ValueError):
            seen = len(shares)
    if len(shares) < seen:   # the outbox was cleared
        seen = 0
    now = now or time.time()
    new = [e for e in shares[seen:] if now - (e.get("at") or now) < SHARE_LATE]
    out = []
    if new:
        specs = (specs_fn or (lambda: [files_spec(r["id"], r) for r in _files_rows()]))()
        for e in new:
            o = artifacts.share_owner(e, specs)
            out.append((e, next((s for s in specs if s["sid"] == o), None)))
    if st.get("shares") != len(shares):
        try:
            with open(_share_mark(), "w") as f:
                f.write(str(len(shares)))
        except OSError:
            pass
    st["shares"] = len(shares)
    return out


def _file_alert(entry, spec):
    """The alert for one shared file: title = the file, body = the note or the session."""
    real = entry["path"]
    fid = artifacts.file_id(os.path.realpath(real))
    name = os.path.basename(real)
    body = entry.get("note") or ("From %s" % spec["name"] if spec else "Sent from your Mac")
    sid = spec["sid"] if spec else ""
    return {"aps": {"alert": {"title": "\U0001F4C4 %s" % name, "body": body[:180]}, "sound": "default",
                    "category": "FILE", "thread-id": "files"}, "sid": sid, "file": fid}


STEP_TEXT_CAP = 20 * 1024
TEST_RE = re.compile(r"\btests?\b|pytest|unittest|vitest|jest\b|xcodebuild[^\n]*\btest|go test|cargo test|npm (run )?test", re.I)
COMMIT_RE = re.compile(r"\bgit\b[^\n|;&]*\bcommit\b")
COMMIT_MSG_RE = re.compile(r"""-[a-zA-Z]*m\s+(?:"((?:[^"\\]|\\.)*)"|'([^']*)'|\$'([^']*)')""")
SKIP_PROMPT = ("<command-", "<local-command", "Caveat:", "<task-notification>", "<system-reminder>", "[Request interrupted",
               "<bash-input>", "<bash-stdout>", "<bash-stderr>", "<user-prompt-submit-hook>", "<environment_context",
               "<user_instructions", "# AGENTS.md", "<turn_aborted")


def _ts(v):
    """An ISO timestamp (…Z, with or without milliseconds) → epoch seconds."""
    if not v or not isinstance(v, str):
        return None
    try:
        base = calendar.timegm(time.strptime(v[:19], "%Y-%m-%dT%H:%M:%S"))
    except ValueError:
        return None
    m = re.match(r"\.(\d+)", v[19:])
    return base + (float("0." + m.group(1)) if m else 0.0)


def _first_line(text, n):
    for l in (text or "").split("\n"):
        l = re.sub(r"</?pasted_content[^>]*>", "", l).strip()
        if l and not re.match(r"^\[Image #\d+\]$", l):
            return l[:n - 1] + "…" if len(l) > n else l
    return ""


def _short(s, n):
    s = " ".join((s or "").split())
    return s[:n - 1] + "…" if len(s) > n else s


def _commit_title(cmd):
    m = COMMIT_MSG_RE.search(cmd)
    msg = next((g for g in m.groups() if g), "") if m else ""
    return _first_line(msg.replace("\\n", "\n"), 90) or "Commit"


def _command_kind(cmd):
    """(step kind, landmark or None, title) for a shell command."""
    if COMMIT_RE.search(cmd):
        return "commit", "commit", _commit_title(cmd)
    return ("test" if TEST_RE.search(cmd) else "command"), None, _first_line(cmd, 70) or "command"


def classify_tool(name, inp):
    """A Claude tool call → (step kind, landmark or None, title)."""
    inp = inp if isinstance(inp, dict) else {}
    if name in ("Edit", "Write", "MultiEdit", "NotebookEdit"):
        return "edit", None, os.path.basename(inp.get("file_path") or inp.get("notebook_path") or "") or name
    if name == "Bash":
        return _command_kind(inp.get("command") or "")
    if name in ("Read", "Grep", "Glob", "LS"):
        t = os.path.basename(inp.get("file_path") or "") if name == "Read" else (inp.get("pattern") or inp.get("path") or "")
        return "read", None, _short("%s %s" % (name, t) if name != "Read" else (t or "Read"), 70)
    if name in ("WebFetch", "WebSearch"):
        return "web", None, _short(inp.get("url") or inp.get("query") or name, 70)
    if name in ("Task", "Agent"):
        return "agent", None, _short(inp.get("description") or inp.get("subagent_type") or name, 70)
    if name == "TodoWrite":
        todos = inp.get("todos") or []
        now = next((t.get("activeForm") or t.get("content") for t in todos if t.get("status") == "in_progress"), "")
        return "plan", "plan", _short("Plan · %d steps%s" % (len(todos), " · " + now if now else ""), 90)
    if name == "ExitPlanMode":
        return "plan", "plan", _first_line(inp.get("plan") or "", 90) or "Plan ready"
    if name == "AskUserQuestion":
        qs = inp.get("questions") or [{}]
        return "question", "question", _short((qs[0] or {}).get("question") or "Question", 90)
    if name.startswith("mcp__"):
        bits = name.split("__")
        name = " · ".join(b for b in bits[1:] if b)
    return "tool", None, _short(name, 70)


def imported_input(body):
    """The tool input of an imported call: "input: {json}" or "key: value" lines (a value may run on)."""
    body = re.sub(r"\n?\[/external_agent_tool_call\]\s*$", "", body or "")
    if body.startswith("input: "):
        try:
            v = json.loads(body[7:])
            return v if isinstance(v, dict) else {}
        except ValueError:
            return {}
    out, key = {}, None
    for line in body.split("\n"):
        m = re.match(r"^([a-z_]+): (.*)$", line)
        if m:
            key = m.group(1)
            out[key] = m.group(2)
        elif key:
            out[key] += "\n" + line
    return out


class Timeline:
    """Milestones and steps for one transcript, fed line by line (feed(obj, offset)); refs keep each step's byte
    offsets so the detail call re-reads two lines, not the file."""

    def __init__(self, agent):
        self.agent = agent
        self.milestones, self.refs, self.pending = [], {}, {}
        self.started = self.last = None
        self.turns = self.nsteps = 0
        self.offset = self.size = 0
        self.ino = None
        self.items = False   # Codex: the item_completed format seen (newer CLI); the legacy events are then ignored

    def _at(self, at):
        if at:
            self.started = at if self.started is None else min(self.started, at)
            self.last = at if self.last is None else max(self.last, at)

    def milestone(self, kind, title, at, ref=None):
        m = {"id": "m%d" % len(self.milestones), "kind": kind, "title": title, "at": at, "seconds": 0, "steps": []}
        self.milestones.append(m)
        if kind == "prompt":
            self.turns += 1
        if ref is not None:
            self.refs[m["id"]] = ref
        return m

    def step(self, kind, title, at, ok, ref, landmark=None):
        if landmark:
            self.milestone(landmark, title, at)
        elif not self.milestones:
            self.milestone("start", "Session start", at)
        m = self.milestones[-1]
        s = {"id": "%ss%d" % (m["id"], len(m["steps"])), "kind": kind, "title": title, "at": at, "ok": ok}
        m["steps"].append(s)
        if at and m["at"]:
            m["seconds"] = int(max(m["seconds"], at - m["at"]))
        self.refs[s["id"]] = ref
        self.nsteps += 1
        return s

    # Claude Code JSONL
    def feed_claude(self, o, off):
        if o.get("isSidechain"):
            return
        t, at = o.get("type"), _ts(o.get("timestamp"))
        if t == "system" and o.get("subtype") == "compact_boundary":
            self._at(at)
            self.milestone("compact", "Conversation compacted", at)
            return
        if t not in ("user", "assistant"):
            return
        self._at(at)
        content = (o.get("message") or {}).get("content")
        if t == "user":
            blocks = [{"type": "text", "text": content}] if isinstance(content, str) else (content or [])
            texts = []
            for b in blocks:
                if not isinstance(b, dict):
                    continue
                if b.get("type") == "tool_result":
                    s = self.pending.pop(b.get("tool_use_id"), None)
                    if s is not None:
                        s["ok"] = not b.get("is_error")
                        self.refs[s["id"]] = self.refs[s["id"]][:3] + (off,)
                elif b.get("type") == "text":
                    texts.append(b.get("text") or "")
                elif b.get("type") == "image":
                    texts.append("[image]")
            origin = (o.get("origin") or {}).get("kind")
            text = "\n".join(texts).strip()
            if (text and not o.get("isMeta") and not o.get("isCompactSummary") and origin in (None, "human")
                    and not text.startswith(SKIP_PROMPT)):
                self.milestone("prompt", _first_line(text, 90) or "Prompt", at, ("c-prompt", off))
            return
        for i, b in enumerate(content or []):
            if not isinstance(b, dict):
                continue
            if b.get("type") == "tool_use":
                kind, landmark, title = classify_tool(b.get("name") or "", b.get("input"))
                s = self.step(kind, title, at, None, ("c-tool", off, b.get("id"), None), landmark)
                self.pending[b.get("id")] = s
            elif b.get("type") == "text" and (b.get("text") or "").strip():
                self.step("reply", _first_line(b["text"], 90), at, True, ("c-text", off, i))

    # Codex rollout JSONL
    def feed_codex(self, o, off):
        t, p, at = o.get("type"), o.get("payload") or {}, _ts(o.get("timestamp"))
        if t == "event_msg":
            pt = p.get("type")
            if pt == "item_completed":
                self.items = True
                self._codex_item(p.get("item") or {}, at, off)
            elif not self.items:
                self._codex_legacy(p, pt, at, off)
        elif t == "response_item" and not self.items:
            if p.get("type") == "function_call" and p.get("name") in ("shell", "exec_command", "local_shell"):
                self._at(at)
                try:
                    args = json.loads(p.get("arguments") or "{}")
                except ValueError:
                    args = {}
                cmd = args.get("command") or args.get("cmd") or ""
                cmd = cmd[-1] if isinstance(cmd, list) and cmd else cmd
                kind, landmark, title = _command_kind(str(cmd))
                s = self.step(kind, title, at, None, ("x-line", off), landmark)
                self.pending[p.get("call_id")] = s
            elif p.get("type") in ("function_call_output", "custom_tool_call_output"):
                s = self.pending.pop(p.get("call_id"), None)
                if s is not None:
                    out = p.get("output")
                    s["ok"] = not (isinstance(out, str) and '"exit_code":' in out and '"exit_code":0' not in out)
            elif p.get("type") == "custom_tool_call" and p.get("name") == "apply_patch":
                self._at(at)
                files = re.findall(r"\*\*\* (?:Update|Add|Delete) File: (.+)", p.get("input") or "")
                self.step("edit", os.path.basename(files[0].strip()) if files else "patch", at, True, ("x-line", off))
        elif t == "compacted" and not self.items:
            self._at(at)
            self.milestone("compact", "Conversation compacted", at)

    def _codex_item(self, it, at, off):
        ty = it.get("type")
        if ty in ("Reasoning", "FunctionCallOutput", None):
            return
        self._at(at)
        if ty == "UserMessage":
            text = "\n".join(c.get("text") or "" for c in it.get("content") or [] if isinstance(c, dict)).strip()
            if text and not text.startswith(SKIP_PROMPT):
                self.milestone("prompt", _first_line(text, 90) or "Prompt", at, ("x-line", off))
        elif ty == "AgentMessage":
            text = "\n".join(c.get("text") or "" for c in it.get("content") or [] if isinstance(c, dict)).strip()
            if text:
                self.step("reply", _first_line(text, 90), at, True, ("x-line", off))
        elif ty == "CommandExecution":
            cmd = it.get("command")
            cmd = cmd[-1] if isinstance(cmd, list) and cmd else str(cmd or "")
            kind, landmark, title = _command_kind(cmd)
            ok = None if it.get("status") not in ("completed", "failed", "declined") else it.get("exit_code") == 0
            self.step(kind, title, at, ok, ("x-line", off), landmark)
        elif ty in ("FileChange", "PatchApply"):
            ch = it.get("changes") or []
            paths = list(ch.keys()) if isinstance(ch, dict) else [c.get("path") for c in ch if isinstance(c, dict)]
            st = it.get("status")
            self.step("edit", os.path.basename(paths[0] or "") if paths else "patch", at,
                      None if st not in ("completed", "failed", "declined") else st == "completed", ("x-line", off))
        elif ty == "ImageView":
            self.step("read", os.path.basename(urlparse(it.get("path") or "").path) or "image", at, True, ("x-line", off))
        elif ty in ("Extension", "WebSearch"):
            kind = "web" if "web" in (it.get("kind") or ty).lower() else "tool"
            self.step(kind, _short(it.get("query") or it.get("kind") or ty, 70), at, True, ("x-line", off))
        elif ty == "McpToolCall":
            self.step("tool", _short("%s · %s" % (it.get("server") or "mcp", it.get("tool") or ""), 70), at,
                      it.get("status") != "failed", ("x-line", off))
        elif ty == "ContextCompaction":
            self.milestone("compact", "Conversation compacted", at)
        else:
            self.step("tool", ty, at, True, ("x-line", off))

    def _codex_legacy(self, p, pt, at, off):
        if pt == "user_message":
            text = (p.get("message") or "").strip()
            self._at(at)
            if text and not text.startswith(SKIP_PROMPT):
                self.milestone("prompt", _first_line(text, 90) or "Prompt", at, ("x-line", off))
        elif pt == "agent_message":
            text = (p.get("message") or "").strip()
            self._at(at)
            m = re.match(r"\[external_agent_tool_call: ([^\]]+)\]\n?(.*)", text, re.S)
            if m:   # a session imported from Claude Code
                kind, landmark, title = classify_tool(m.group(1).strip(), imported_input(m.group(2)))
                self.step(kind, title, at, True, ("x-line", off), landmark)
            elif text and not text.startswith("[external_agent_tool_result"):
                self.step("reply", _first_line(text, 90), at, True, ("x-line", off))
        elif pt == "exec_command_end":
            self._at(at)
            cmd = p.get("command")
            cmd = cmd[-1] if isinstance(cmd, list) and cmd else str(cmd or "")
            kind, landmark, title = _command_kind(cmd)
            self.step(kind, title, at, p.get("exit_code") == 0, ("x-line", off), landmark)
        elif pt == "patch_apply_end":
            self._at(at)
            ch = p.get("changes") or {}
            paths = list(ch.keys()) if isinstance(ch, dict) else []
            self.step("edit", os.path.basename(paths[0]) if paths else "patch", at, bool(p.get("success", True)),
                      ("x-line", off))

    def feed(self, o, off):
        if isinstance(o, dict):
            (self.feed_codex if self.agent == "codex" else self.feed_claude)(o, off)

    def read_from(self, f):
        """Parse the complete lines after self.offset (a half-written last line waits for the next call)."""
        f.seek(self.offset)
        off = self.offset
        for line in f:
            if not line.endswith(b"\n"):
                break
            try:
                o = json.loads(line)
            except ValueError:
                o = None
            if o is not None:
                try:
                    self.feed(o, off)
                except Exception:   # one odd line must not wedge the session's map (offset still moves on)
                    pass
            off += len(line)
        self.offset = off

    def view(self, since=None, launched=None):
        started = self.started or launched
        out = {"agent": self.agent, "started": started,
               "elapsed": int(max(0, (self.last or started or 0) - (started or 0))) if started else 0,
               "turns": self.turns, "steps": self.nsteps, "milestones": self.milestones,
               "last": self.milestones[-1]["steps"][-1]["id"] if self.milestones and self.milestones[-1]["steps"]
               else (self.milestones[-1]["id"] if self.milestones else None)}
        if since:
            out["since"] = since
            out["milestones"] = timeline_since(self.milestones, since)
        return out


def timeline_since(milestones, since):
    """Milestones after `since` ("m3" or "m3s12"): the one holding it with only its newer steps — plus any of its
    steps still waiting for a result, so a late ok/failed reaches the phone — marked partial; the rest whole."""
    m = re.match(r"^m(\d+)(?:s(\d+))?$", since or "")
    if not m:
        return milestones
    mi, si = int(m.group(1)), int(m.group(2)) if m.group(2) is not None else None
    out = []
    for i, ms in enumerate(milestones):
        if i < mi:
            continue
        if i == mi:
            # A bare "m5" was a milestone seen before any of its steps: all of its steps are new.
            start = -1 if si is None else si
            steps = [s for j, s in enumerate(ms["steps"]) if j > start or s["ok"] is None]
            out.append(dict(ms, steps=steps, partial=True))
        else:
            out.append(ms)
    return out


def parse_transcript(path, agent):
    """A whole transcript, from scratch (the tests use this; the endpoint goes through the cache)."""
    tl = Timeline(agent)
    with open(path, "rb") as f:
        tl.read_from(f)
    return tl


_tl_cache = {}   # path → Timeline
_tl_lock = threading.Lock()


def timeline_for(path, agent):
    """The cached parse, brought up to date: from the last offset when the file only grew, from scratch otherwise."""
    st = os.stat(path)
    with _tl_lock:
        tl = _tl_cache.get(path)
        if tl is None or tl.ino != st.st_ino or st.st_size < tl.offset or tl.agent != agent:
            tl = Timeline(agent)
            tl.ino = st.st_ino
        if st.st_size != tl.offset:
            with open(path, "rb") as f:
                tl.read_from(f)
        tl.size = st.st_size
        _tl_cache.pop(path, None)
        _tl_cache[path] = tl
        while len(_tl_cache) > 12:   # keep the newest dozen transcripts in memory
            _tl_cache.pop(next(iter(_tl_cache)))
        return tl


def _config_dirs(agent, number):
    """The agent's config folders, the session's own account first (CLAUDE_CONFIG_DIR / CODEX_HOME as create() sets)."""
    base = ".claude" if agent == "claude" else ".codex"
    first = os.path.join(HOME, base if number < 2 else ACCOUNT_ENV[agent][1] % number)
    try:
        others = sorted(os.path.join(HOME, n) for n in os.listdir(HOME) if n == base or n.startswith(base + "-"))
    except OSError:
        others = []
    return [first] + [d for d in others if d != first]


def _birth(p):
    st = os.stat(p)
    return getattr(st, "st_birthtime", st.st_mtime)


def find_transcript(sid):
    """(agent, transcript path or None, launched epoch). The Mac's own conversationPath first; else the agent's
    folders: Claude projects/<cwd as dashes>/*.jsonl, Codex sessions/Y/M/D/rollout-*.jsonl with the same cwd —
    the one created closest after the launch, since several sessions often share a folder."""
    d = _saved_for(sid) or {}
    info = _live_info(sid) if not d or not d.get("conversationPath") else None
    agent = d.get("agent") or (info or {}).get("agent") or ""
    # 0.7.0 (LAB-2752): a tmux pane, a terminal tab or a built-in shell knows when its agent process started
    launched = _iso(d.get("launchedAt")) or (info or {}).get("agentStarted") or (info or {}).get("created")
    loose = not d   # no One Roof record: also accept the newest transcript written since the agent started
    p = d.get("conversationPath") or ""
    if p and os.path.isfile(p):
        return agent, p, launched
    account = d.get("account") or _phone_seat(_phone_seats().get(sid)) or ""
    number = account_number(agent, account)
    if agent == "claude":
        dirs = _config_dirs("claude", number)
        if p:   # the file moved accounts (same id under another ~/.claude*)
            for c in dirs:
                for proj in _listdir(os.path.join(c, "projects")):
                    q = os.path.join(c, "projects", proj, os.path.basename(p))
                    if os.path.isfile(q):
                        return agent, q, launched
        cwd = os.path.realpath(os.path.expanduser(d.get("repoPath") or _info_cwd(info) or ""))
        if not cwd or not launched:
            return agent, None, launched
        name = re.sub(r"[^A-Za-z0-9]", "-", cwd)
        best = None
        for c in dirs:
            folder = os.path.join(c, "projects", name)
            for f in _listdir(folder):
                if f.endswith(".jsonl"):
                    q = os.path.join(folder, f)
                    try:
                        dt = _birth(q) - launched
                    except OSError:
                        continue
                    if -30 <= dt <= 900 and (best is None or dt < best[0]):
                        best = (dt, q)
        if best is None and loose:
            best = _newest_since([os.path.join(c, "projects", name) for c in dirs], launched,
                                 lambda f: f.endswith(".jsonl"))
        return agent, best[1] if best else None, launched
    if agent == "codex":
        cwd = os.path.realpath(os.path.expanduser(d.get("repoPath") or _info_cwd(info) or ""))
        if not cwd or not launched:
            return agent, None, launched
        best = lb = None
        for c in _config_dirs("codex", number):
            for day in (launched - 86400, launched, launched + 86400):
                folder = os.path.join(c, "sessions", time.strftime("%Y/%m/%d", time.localtime(day)))
                for f in _listdir(folder):
                    if not (f.startswith("rollout-") and f.endswith(".jsonl")):
                        continue
                    q = os.path.join(folder, f)
                    meta = _codex_meta(q)
                    if not meta or os.path.realpath(meta.get("cwd") or "") != cwd:
                        continue
                    dt = (_ts(meta.get("timestamp")) or 0) - launched
                    if -30 <= dt <= 900 and (best is None or dt < best[0]):
                        best = (dt, q)
                    elif loose and dt < -30:   # started earlier (a resume) but still being written: a candidate
                        try:
                            if os.path.getmtime(q) >= launched - 30 and (lb is None or os.path.getmtime(q) > lb[0]):
                                lb = (os.path.getmtime(q), q)
                        except OSError:
                            pass
        if best is None and loose and lb:
            best = lb
        return agent, best[1] if best else None, launched
    if agent in ("agy", "gemini"):   # ONR-38
        cwd = os.path.realpath(os.path.expanduser(d.get("repoPath") or _info_cwd(info) or ""))
        if not cwd or not launched:
            return agent, None, launched
        return agent, (_agy_record if agent == "agy" else _gemini_record)(cwd, launched, number, loose), launched
    return agent, None, launched


def _newest_since(folders, since, ok):
    """(mtime, path) of the newest file in folders written at or after since (minus 30 s), else None: the transcript
    an agent started by hand is writing (it may have been created long after the launch, or before it on a resume)."""
    best = None
    for folder in folders:
        for f in _listdir(folder):
            if not ok(f):
                continue
            q = os.path.join(folder, f)
            try:
                m = os.path.getmtime(q)
            except OSError:
                continue
            if m >= since - 30 and (best is None or m > best[0]):
                best = (m, q)
    return best


def _listdir(p):
    try:
        return os.listdir(p)
    except OSError:
        return []


def _codex_meta(path):
    try:
        with open(path, "rb") as f:
            o = json.loads(f.readline(1 << 20) or b"{}")
        return o.get("payload") if o.get("type") == "session_meta" else None
    except (OSError, ValueError):
        return None


# ── ONR-38 · Antigravity and Gemini CLI conversations (the phone's pull-down reading, the rail) ──────────────────────
# Antigravity keeps one SQLite file per conversation (~/.gemini/antigravity-cli/conversations/<id>.db), each step a
# protobuf: type 14 your prompt (19.2), 15 the agent's turn (20.1 reply, 20.7 tool calls: 1 id · 2 name · 3 args JSON),
# 132 a tool's result (5.4.1 the call id), 23 a compaction, 17 an error; metadata 1.1 = when (epoch s); status 3 done,
# 2 running. Gemini CLI writes ~/.gemini/tmp/<project>/chats/session-*.jsonl (messages, "$set" rewrites). Neither
# grows by appending lines the way Claude/Codex do, so each is parsed whole when it changes and refs carry their text.
AGY_DIR = os.path.join(HOME, ".gemini", "antigravity-cli")


def _pb_varint(b, i):
    r = sh = 0
    while True:
        c = b[i]
        i += 1
        r |= (c & 0x7F) << sh
        sh += 7
        if c < 0x80:
            return r, i


def _pb_fields(b):
    """One level of a protobuf message: [(field, value)] — ints for varints, bytes for everything length-delimited."""
    out, i = [], 0
    while i < len(b):
        k, i = _pb_varint(b, i)
        f, t = k >> 3, k & 7
        if t == 0:
            v, i = _pb_varint(b, i)
        elif t == 1:
            v, i = b[i:i + 8], i + 8
        elif t == 5:
            v, i = b[i:i + 4], i + 4
        elif t == 2:
            n, i = _pb_varint(b, i)
            v, i = b[i:i + n], i + n
        else:
            raise ValueError("wire type %d" % t)
        out.append((f, v))
    return out


def _pb_all(b, *path):
    """Every value at path (the last field may repeat)."""
    for f in path[:-1]:
        b = next((v for g, v in _pb_fields(b) if g == f and isinstance(v, bytes)), None)
        if b is None:
            return []
    return [v for g, v in _pb_fields(b) if g == path[-1]]


def _pb_str(b, *path):
    v = next(iter(_pb_all(b, *path)), b"")
    return v.decode("utf-8", "replace") if isinstance(v, bytes) else ""


def _pb_longest_text(b, skip=(), depth=0):
    """The longest readable string anywhere in a message (a tool's output, whatever tool it was), skipping fields."""
    best = ""
    try:
        fs = _pb_fields(b)
    except (ValueError, IndexError):
        return best
    for f, v in fs:
        if f in skip or not isinstance(v, bytes) or not v:
            continue
        try:
            t = v.decode("utf-8")
            if len(t) > len(best) and sum(c.isprintable() or c in "\n\t" for c in t[:400]) >= 0.95 * min(len(t), 400):
                best = t
        except UnicodeDecodeError:
            pass
        if depth < 6:
            sub = _pb_longest_text(v, (), depth + 1)
            if len(sub) > len(best):
                best = sub
    return best


def _agy_tool(name, a):
    """An Antigravity tool call → (step kind, landmark or None, title, detail text)."""
    a = a if isinstance(a, dict) else {}
    path = a.get("Path") or a.get("AbsolutePath") or a.get("TargetFile") or ""
    if name == "run_command":
        cmd = a.get("CommandLine") or ""
        return _command_kind(cmd) + ("$ " + cmd,)
    if name in ("edit_file", "replace_file_content", "multi_replace_file_content"):
        edits = a.get("Edits") or [{"Target": a.get("Target") or "", "Replacement": a.get("Replacement") or ""}]
        out = [path]
        for e in edits if isinstance(edits, list) else []:
            e = e if isinstance(e, dict) else {}
            out += list(difflib.unified_diff(str(e.get("Target") or e.get("TargetContent") or "").split("\n"),
                                             str(e.get("Replacement") or e.get("ReplacementContent") or "").split("\n"),
                                             "a/" + os.path.basename(path), "b/" + os.path.basename(path), lineterm="", n=2))
        return "edit", None, os.path.basename(path) or name, "\n".join(out)
    if name in ("write_file", "write_to_file"):
        body = str(a.get("Content") or a.get("CodeContent") or "")
        return "edit", None, os.path.basename(path) or name, "%s\n%s" % (path, "\n".join("+" + l for l in body.split("\n")))
    text = json.dumps(a, indent=1, ensure_ascii=False)
    if name in ("read_file", "view_file", "list_dir", "grep_search", "find_by_name", "view_file_outline"):
        return "read", None, _short(os.path.basename(path) or a.get("Query") or a.get("Pattern") or name, 70), text
    if name in ("search_web", "read_url_content") or name.endswith("navigate_page") or name.endswith("new_page"):
        return "web", None, _short(a.get("query") or a.get("Url") or a.get("url") or name, 70), text
    if name in ("invoke_subagent", "manage_subagents", "define_subagent"):
        return "agent", None, _short(a.get("Role") or a.get("TypeName") or a.get("Action") or name, 70), text
    if name == "update_steps":
        steps = a.get("steps") or []
        return "plan", None, "Plan · %d steps" % len(steps) if isinstance(steps, list) else "Plan", text
    if name == "ask_question":
        qs = a.get("questions") or [{}]
        q = qs[0] if isinstance(qs, list) and qs and isinstance(qs[0], dict) else {}
        return "question", "question", _short(q.get("question") or q.get("Question") or "Question", 90), text
    return "tool", None, _short(a.get("toolSummary") or name.replace("mcp_", "").replace("_", " "), 70), text


def _agy_open(path):
    """ONR-52: Antigravity keeps its files in WAL mode and leaves no -wal/-shm behind once a conversation is closed.
    macOS's SQLite (the helper's Python) cannot open such a file read-only ("unable to open database file": it would
    have to create the -shm), so every finished Antigravity conversation answered 500. With no -wal there is nothing
    pending: read the file as it is (immutable). A live conversation has its -wal and -shm: read-only as before."""
    if os.path.exists(path + "-wal"):
        return sqlite3.connect("file:%s?mode=ro" % path, uri=True, timeout=2)
    return sqlite3.connect("file:%s?mode=ro&immutable=1" % path, uri=True, timeout=2)


def build_agy_timeline(path):
    tl = Timeline("agy")
    db = _agy_open(path)
    try:
        rows = db.execute("select idx, step_type, status, metadata, step_payload from steps order by idx").fetchall()
    finally:
        db.close()
    calls = {}
    for idx, ty, status, meta, p in rows:
        try:
            at = next((v for v in _pb_all(meta or b"", 1, 1) if isinstance(v, int)), None)
            p = p or b""
            if ty == 14:
                text = (_pb_str(p, 19, 2) or _pb_str(p, 19, 3, 1)).strip()   # newer CLI: 19.2; older: 19.3.1
                tl._at(at)
                if text and not text.startswith(SKIP_PROMPT):
                    tl.milestone("prompt", _first_line(text, 90) or "Prompt", at, ("t", text))
            elif ty == 15:
                tl._at(at)
                reply = _pb_str(p, 20, 1).strip()
                if reply:
                    tl.step("reply", _first_line(reply, 90), at, True, ("t", reply))
                for c in _pb_all(p, 20, 7):
                    cid, name = _pb_str(c, 1), _pb_str(c, 2)
                    try:
                        args = json.loads(_pb_str(c, 3) or "{}")
                    except ValueError:
                        args = {}
                    kind, landmark, title, text = _agy_tool(name, args)
                    st = tl.step(kind, title, at, None, ("t", text), landmark)
                    if cid:
                        calls[cid] = (st, text)
            elif ty == 132:
                cid = _pb_str(p, 5, 4, 1)
                hit = calls.pop(cid, None)
                if hit:
                    st, text = hit
                    st["ok"] = None if status == 2 else status == 3
                    out = _pb_longest_text(p, skip=(5,))
                    if out:
                        tl.refs[st["id"]] = ("t", "%s\n\n── result%s ──\n%s" % (text, "" if st["ok"] is not False else " (error)",
                                                                              _cap(out)))
            elif ty == 23:
                tl._at(at)
                tl.milestone("compact", "Conversation compacted", at)
            elif ty == 17:
                err = _pb_str(p, 24, 3, 1).strip()
                if err:
                    tl.step("reply", "⚠ " + _first_line(err, 88), at, False, ("t", err))
        except (ValueError, IndexError, UnicodeDecodeError):   # one odd step must not wedge the map
            continue
    return tl


GEMINI_SKIP = SKIP_PROMPT + ("<session_context>", "This is the Gemini CLI.",
                             "<hook_context>")   # ONR-52: a SessionStart hook's text, stored as a user message



def _gemini_text(c):
    if isinstance(c, str):
        return c
    if isinstance(c, list):
        return "\n".join(x.get("text") or "" for x in c if isinstance(x, dict))
    return ""


def _gemini_tool(tc):
    name, a = tc.get("name") or "", tc.get("args") if isinstance(tc.get("args"), dict) else {}
    fp = a.get("file_path") or a.get("absolute_path") or a.get("path") or ""
    text = "$ " + (a.get("command") or "") if name == "run_shell_command" else json.dumps(a, indent=1, ensure_ascii=False)
    if name == "run_shell_command":
        kind, landmark, title = _command_kind(a.get("command") or "")
    elif name in ("replace", "write_file", "edit"):
        kind, landmark, title = "edit", None, os.path.basename(fp) or name
    elif name in ("read_file", "read_many_files", "glob", "search_file_content", "list_directory", "grep"):
        kind, landmark, title = "read", None, _short(os.path.basename(fp) or a.get("pattern") or name, 70)
    elif name in ("google_web_search", "web_fetch"):
        kind, landmark, title = "web", None, _short(a.get("query") or a.get("prompt") or name, 70)
    else:
        kind, landmark, title = "tool", None, _short(tc.get("displayName") or name, 70)
    res = tc.get("resultDisplay") if isinstance(tc.get("resultDisplay"), str) else ""
    if not res:
        for r in tc.get("result") or []:
            out = ((r or {}).get("functionResponse") or {}).get("response") or {}
            res += str(out.get("output") or out.get("error") or "")
    if res:
        text += "\n\n── result ──\n" + _cap(res)
    st = tc.get("status")
    ok = None if st in (None, "executing", "scheduled", "validating", "awaiting_approval") else st == "success"
    return kind, landmark, title, text, ok


def build_gemini_timeline(path):
    msgs = {}
    with open(path, "rb") as f:
        for line in f:
            try:
                o = json.loads(line)
            except ValueError:
                continue
            if not isinstance(o, dict):
                continue
            st = o.get("$set") if isinstance(o.get("$set"), dict) else None
            if st is not None and isinstance(st.get("messages"), list):
                msgs = {m.get("id") or str(i): m for i, m in enumerate(st["messages"]) if isinstance(m, dict)}
            elif o.get("type") in ("user", "gemini", "error") and o.get("id"):
                msgs[o["id"]] = o
    tl = Timeline("gemini")
    for m in msgs.values():
        at = _ts(m.get("timestamp"))
        tl._at(at)
        text = _gemini_text(m.get("content")).strip()
        if m.get("type") == "user":
            if text and not text.startswith(GEMINI_SKIP):
                tl.milestone("prompt", _first_line(text, 90) or "Prompt", at, ("t", text))
        elif m.get("type") == "error":
            if text:
                tl.step("reply", "⚠ " + _first_line(text, 88), at, False, ("t", text))
        else:
            if text:
                tl.step("reply", _first_line(text, 90), at, True, ("t", text))
            for tc in m.get("toolCalls") or []:
                if isinstance(tc, dict):
                    kind, landmark, title, detail, ok = _gemini_tool(tc)
                    tl.step(kind, title, at, ok, ("t", detail), landmark)
    return tl


def timeline_any(path, agent):
    """The parse for any agent: Claude/Codex grow line by line (timeline_for); Antigravity and Gemini are re-read
    whole when the file (or Antigravity's write-ahead log) changes."""
    if agent not in ("agy", "gemini"):
        return timeline_for(path, "codex" if agent == "codex" else "claude")
    sig = []
    for q in (path, path + "-wal"):
        try:
            st = os.stat(q)
            sig.append((st.st_mtime_ns, st.st_size, st.st_ino))
        except OSError:
            sig.append(None)
    with _tl_lock:
        tl = _tl_cache.get(path)
        if tl is not None and tl.agent == agent and getattr(tl, "sig", None) == sig:
            _tl_cache.pop(path, None)
            _tl_cache[path] = tl
            return tl
    tl = (build_agy_timeline if agent == "agy" else build_gemini_timeline)(path)
    tl.sig = sig
    with _tl_lock:
        _tl_cache.pop(path, None)
        _tl_cache[path] = tl
        while len(_tl_cache) > 12:
            _tl_cache.pop(next(iter(_tl_cache)))
    return tl


def _agy_record(cwd, launched, number=1, loose=False):
    """The Antigravity conversation a session started at `launched` in `cwd` is writing: the conversation file created
    closest after the launch whose workspace is cwd (or not known yet); else, for a resumed one, the folder's last
    conversation if it was written since the launch."""
    folder = os.path.join(AGY_DIR, "conversations")
    try:
        with open(os.path.join(AGY_DIR, "cache", "conversation_metadata.json")) as f:
            meta = (json.load(f) or {}).get("conversations") or {}
    except (OSError, ValueError):
        meta = {}

    def where(cid):
        uris = (((meta.get(cid) or {}).get("summary") or {}).get("WorkspaceURIs")) or []
        return [os.path.realpath(urlparse(u).path) for u in uris if isinstance(u, str)]

    best = None
    for f in _listdir(folder):
        if not f.endswith(".db"):
            continue
        q = os.path.join(folder, f)
        ws = where(f[:-3])
        if ws and cwd not in ws:
            continue
        try:
            dt = _birth(q) - launched
        except OSError:
            continue
        if -30 <= dt <= 900 and (best is None or dt < best[0]):
            best = (dt, q)
    if best:
        return best[1]
    try:
        with open(os.path.join(AGY_DIR, "cache", "last_conversations.json")) as f:
            cid = (json.load(f) or {}).get(cwd)
        q = os.path.join(folder, "%s.db" % cid)
        if cid and max(os.path.getmtime(q), os.path.getmtime(q + "-wal") if os.path.exists(q + "-wal") else 0) >= launched - 30:
            return q
    except (OSError, ValueError, AttributeError):
        pass
    return None


def _gemini_record(cwd, launched, number=1, loose=False):
    """The Gemini CLI chat file for a session: ~/.gemini/tmp/<project name or sha256(cwd)>/chats/session-*.jsonl,
    created closest after the launch (the account's GEMINI_CLI_HOME first)."""
    homes = [os.path.join(HOME, ACCOUNT_ENV["gemini"][1] % number) if number >= 2 else HOME, HOME]
    best = None
    for h in dict.fromkeys(homes):
        g = os.path.join(h, ".gemini")
        names = [hashlib.sha256(cwd.encode()).hexdigest()]
        try:
            with open(os.path.join(g, "projects.json")) as f:
                n = ((json.load(f) or {}).get("projects") or {}).get(cwd)
            if n:
                names.insert(0, n)
        except (OSError, ValueError, AttributeError):
            pass
        for n in names:
            folder = os.path.join(g, "tmp", n, "chats")
            for f in _listdir(folder):
                if not (f.startswith("session-") and f.endswith(".jsonl")):
                    continue
                q = os.path.join(folder, f)
                try:
                    dt = _birth(q) - launched
                except OSError:
                    continue
                if -30 <= dt <= 900 and (best is None or dt < best[0]):
                    best = (dt, q)
            if best is None and loose:
                nb = _newest_since([folder], launched, lambda f: f.startswith("session-") and f.endswith(".jsonl"))
                if nb:
                    best = (0, nb[1])
    return best[1] if best else None


def timeline(sid, since=None):
    agent, path, launched = find_transcript(sid)
    if not path:
        return {"agent": agent, "started": launched, "elapsed": 0, "turns": 0, "steps": 0, "milestones": [],
                "last": None}
    tl = timeline_any(path, agent)
    with _tl_lock:
        return json.loads(json.dumps(tl.view(since, launched)))   # a snapshot: the parse may grow under us


def _line_at(path, off):
    with open(path, "rb") as f:
        f.seek(off)
        return json.loads(f.readline())


def _cap(text):
    return text if len(text) <= STEP_TEXT_CAP else text[:STEP_TEXT_CAP] + "\n… (truncated)"


def _result_text(c):
    if isinstance(c, str):
        return c
    if isinstance(c, list):
        return "\n".join(b.get("text") or ("[image]" if b.get("type") == "image" else "") for b in c if isinstance(b, dict))
    return json.dumps(c) if c is not None else ""


def tool_input_text(name, inp):
    """A Claude tool call as text: the command, or the file and old→new as a unified diff."""
    inp = inp if isinstance(inp, dict) else {}
    if name == "Bash":
        return "$ " + (inp.get("command") or "")
    if name in ("Edit", "MultiEdit"):
        edits = inp.get("edits") or [{"old_string": inp.get("old_string") or "", "new_string": inp.get("new_string") or ""}]
        fp = inp.get("file_path") or ""
        out = [fp]
        for e in edits:
            out += list(difflib.unified_diff((e.get("old_string") or "").split("\n"), (e.get("new_string") or "").split("\n"),
                                             "a/" + os.path.basename(fp), "b/" + os.path.basename(fp), lineterm="", n=2))
        return "\n".join(out)
    if name == "Write":
        return "%s\n%s" % (inp.get("file_path") or "", "\n".join("+" + l for l in (inp.get("content") or "").split("\n")))
    return json.dumps(inp, indent=1, ensure_ascii=False)


def _ref_text(path, ref):
    """The full text behind a timeline ref: a prompt, a reply, a tool call with its result, a Codex item."""
    text = ""
    if ref and ref[0] == "t":   # ONR-38: the text itself
        return _cap(ref[1])
    if ref:
        o = _line_at(path, ref[1])
        if ref[0] == "c-prompt":
            c = (o.get("message") or {}).get("content")
            text = c if isinstance(c, str) else _result_text([b for b in c or [] if b.get("type") in ("text", "image")])
        elif ref[0] == "c-text":
            text = ((o.get("message") or {}).get("content") or [])[ref[2]].get("text") or ""
        elif ref[0] == "c-tool":
            b = next((b for b in (o.get("message") or {}).get("content") or [] if b.get("id") == ref[2]), {})
            text = tool_input_text(b.get("name") or "", b.get("input"))
            if len(ref) > 3 and ref[3] is not None:
                r = _line_at(path, ref[3])
                res = next((x for x in (r.get("message") or {}).get("content") or []
                            if isinstance(x, dict) and x.get("tool_use_id") == ref[2]), {})
                text += "\n\n── result%s ──\n%s" % (" (error)" if res.get("is_error") else "", _cap(_result_text(res.get("content"))))
        elif ref[0] == "x-line":
            p = o.get("payload") or {}
            it = p.get("item") or {}
            if it.get("type") == "CommandExecution":
                cmd = it.get("command")
                text = "$ %s\n\n── result (exit %s) ──\n%s" % (cmd[-1] if isinstance(cmd, list) and cmd else cmd,
                                                              it.get("exit_code"), _cap(it.get("aggregated_output") or ""))
            elif it.get("type") in ("UserMessage", "AgentMessage"):
                text = "\n".join(c.get("text") or "" for c in it.get("content") or [] if isinstance(c, dict))
            elif it:
                text = json.dumps(it, indent=1, ensure_ascii=False)
            elif p.get("type") in ("user_message", "agent_message"):
                text = p.get("message") or ""
            elif p.get("type") == "exec_command_end":
                text = "$ %s\n\n── result (exit %s) ──\n%s" % (p.get("command"), p.get("exit_code"),
                                                              _cap(p.get("aggregated_output") or p.get("stdout") or ""))
            else:
                text = json.dumps(p, indent=1, ensure_ascii=False)
    return _cap(text)


def step_detail(sid, step_id):
    agent, path, _ = find_transcript(sid)
    if not path:
        raise KeyError(step_id)
    tl = timeline_any(path, agent)
    with _tl_lock:
        ref = tl.refs.get(step_id)
        found = None
        m = re.match(r"^m(\d+)(?:s(\d+))?$", step_id)
        if m and int(m.group(1)) < len(tl.milestones):
            ms = tl.milestones[int(m.group(1))]
            found = ms if m.group(2) is None else (ms["steps"][int(m.group(2))] if int(m.group(2)) < len(ms["steps"]) else None)
        if found is None:
            raise KeyError(step_id)
        found = dict(found)
        found.pop("steps", None)
    found["text"] = _ref_text(path, ref)
    return found


# ── LAB-2684 / LAB-2685 · the conversation itself, around a milestone ─────────────────────────────────────────────
# The phone jumps from the rail to a turn and reads the real thing: your prompt and the agent's replies in full, its
# tool steps in order. compact=1 leaves tool text out (the phone shows one line and fetches a step when tapped).

def conversation(sid, mid, around=2, compact=True):
    agent, path, launched = find_transcript(sid)
    if not path:
        return {"agent": agent, "milestones": [], "total": 0}
    tl = timeline_any(path, agent)
    with _tl_lock:
        total = len(tl.milestones)
        m = re.match(r"^m(\d+)", mid or "")
        centre = int(m.group(1)) if m else total - 1
        lo, hi = max(0, centre - around), min(total, centre + around + 1)
        picked = [(i, dict(tl.milestones[i]), list(tl.milestones[i]["steps"])) for i in range(lo, hi)]
        refs = dict(tl.refs)
    out = []
    for i, ms, steps in picked:
        ms.pop("steps", None)
        ms["text"] = _ref_text(path, refs.get(ms["id"])) if refs.get(ms["id"]) else ms.get("title", "")
        items = []
        for st in steps:
            it = dict(st)
            if not compact or st["kind"] in ("reply", "question", "plan"):
                it["text"] = _ref_text(path, refs.get(st["id"])) if refs.get(st["id"]) else ""
            items.append(it)
        ms["items"] = items
        out.append(ms)
    return {"agent": agent, "milestones": out, "total": total, "first": lo, "last": hi - 1}


# ─────────────────────────────── LAB-2658 · push alerts sent by the Mac ───────────────────────────────
# No server: the bridge signs its own APNs token (ES256 via openssl) and posts with curl --http2. A watcher thread
# diffs the board every 2 s: a row entering needs-you, or Working going idle ("finished"), alerts every registered
# iPhone; the Live Activity gets the counts.
DEVICES = os.path.join(SUPPORT, "bridge", "devices.json")
APNS_ENV = os.path.join(HOME, ".config/oneroof/apns.env")
APNS_TOPIC_DEFAULT = "io.github.gaurav8936.oneroof.ios"
APNS_TEAM_DEFAULT = "NP93NS36XB"
TOKEN_RE = re.compile(r"^[0-9a-fA-F]{32,256}$")
_devices_lock = threading.Lock()
_jwt_cache = [0.0, "", ""]   # made at, key id, jwt
_jwt_lock = threading.Lock()   # several deliveries at the 50-minute mark make one new token, not several


def load_devices():
    try:
        with open(DEVICES) as f:
            d = json.load(f)
        return d if isinstance(d, dict) else {}
    except (OSError, ValueError):
        return {}


def save_devices(d):
    os.makedirs(os.path.dirname(DEVICES), exist_ok=True)
    tmp = DEVICES + ".tmp"
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w") as f:
        json.dump(d, f)
    os.replace(tmp, DEVICES)


def add_device(b, paired=None):
    """`paired`: the keys-mode device id that registered this push token (0.8.0), so a revoke stops its alerts too."""
    tok = (b.get("token") or "").strip()
    if not TOKEN_RE.match(tok):
        raise ValueError("bad device token")
    env = b.get("env") if b.get("env") in ("sandbox", "production") else "sandbox"
    la = (b.get("liveActivityToken") or "").strip()
    if la and not TOKEN_RE.match(la):
        raise ValueError("bad liveActivityToken")
    kinds = b.get("kinds") if isinstance(b.get("kinds"), dict) else {}
    with _devices_lock:
        d = load_devices()
        d[tok] = {"env": env, "name": (b.get("name") or "")[:60], "liveActivityToken": la or None,
                  "kinds": {"needsYou": kinds.get("needsYou", True) is not False, "finished": kinds.get("finished", True) is not False,
                            "file": kinds.get("file", True) is not False},   # 0.10.0: a file sent with roof-share
                  "added": int(time.time()), "paired": paired}
        save_devices(d)
        return len(d)


def remove_device(tok, live_activity_only=False):
    with _devices_lock:
        d = load_devices()
        if live_activity_only:   # `tok` is the activity's token; devices are keyed by the device token
            hit = [k for k, v in d.items() if v.get("liveActivityToken") == tok]
            for k in hit:
                d[k]["liveActivityToken"] = None
            if hit:
                save_devices(d)
            return bool(hit)
        if tok in d:
            del d[tok]
            save_devices(d)
            return True
        return False


def drop_push_for(paired):
    """LAB-2777: a revoked iPhone gets no more alerts (alert text can quote a question)."""
    with _devices_lock:
        d = load_devices()
        hit = [k for k, v in d.items() if paired and v.get("paired") == paired]
        for k in hit:
            del d[k]
        if hit:
            save_devices(d)
        return len(hit)


def apns_config():
    """(config, None) or (None, why push is off). apns.env: KEY=VALUE lines."""
    conf = {}
    try:
        with open(APNS_ENV) as f:
            for line in f:
                k, eq, v = line.strip().partition("=")
                if eq and not k.startswith("#"):
                    conf[k.strip()] = v.strip().strip('"').strip("'")
    except OSError:
        return None, "no ~/.config/oneroof/apns.env on this Mac"
    conf.setdefault("APNS_TEAM_ID", APNS_TEAM_DEFAULT)
    conf.setdefault("APNS_TOPIC", APNS_TOPIC_DEFAULT)
    if not conf.get("APNS_KEY_ID"):
        return None, "APNS_KEY_ID missing in apns.env"
    path = os.path.expanduser(conf.get("APNS_KEY_PATH") or "")
    if not path or not os.path.isfile(path):
        return None, "APNS_KEY_PATH missing or not a file"
    conf["APNS_KEY_PATH"] = path
    return conf, None


def b64url(data):
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


def der_to_raw(der, size=32):
    """An ECDSA signature in DER (SEQUENCE{INTEGER r, INTEGER s}, what openssl writes) → raw r||s, 64 bytes (JWS ES256)."""
    def length(i):
        n = der[i]
        if n < 0x80:
            return n, i + 1
        k = n & 0x7F
        return int.from_bytes(der[i + 1:i + 1 + k], "big"), i + 1 + k
    if not der or der[0] != 0x30:
        raise ValueError("not a DER sequence")
    _, i = length(1)
    out = b""
    for _ in range(2):
        if der[i] != 0x02:
            raise ValueError("not a DER integer")
        n, i = length(i + 1)
        v = der[i:i + n].lstrip(b"\0")
        if len(v) > size:
            raise ValueError("integer too long")
        out += v.rjust(size, b"\0")
        i += n
    return out


def apns_jwt(conf, now=None):
    """The provider token, made once per ~50 minutes (APNs refuses one older than an hour or renewed too often)."""
    with _jwt_lock:
        return _apns_jwt(conf, now)


def _apns_jwt(conf, now=None):
    now = now or time.time()
    if _jwt_cache[1] == conf["APNS_KEY_ID"] and now - _jwt_cache[0] < 50 * 60:
        return _jwt_cache[2]
    head = b64url(json.dumps({"alg": "ES256", "kid": conf["APNS_KEY_ID"]}, separators=(",", ":")).encode())
    claims = b64url(json.dumps({"iss": conf["APNS_TEAM_ID"], "iat": int(now)}, separators=(",", ":")).encode())
    signing = ("%s.%s" % (head, claims)).encode()
    code, der = _run(["/usr/bin/openssl", "dgst", "-sha256", "-sign", conf["APNS_KEY_PATH"]], data=signing, timeout=10)
    if code != 0 or not der:
        raise RoofdError("openssl could not sign the APNs token")
    jwt = "%s.%s.%s" % (head, claims, b64url(der_to_raw(der)))
    _jwt_cache[:] = [now, conf["APNS_KEY_ID"], jwt]
    return jwt


def _curl_quote(s):
    return '"%s"' % s.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n").replace("\r", "")


def apns_send(conf, token, env, push_type, payload, collapse=None, priority=10, topic=None):
    """(HTTP status, APNs reason). Everything secret (JWT, device token) goes in a curl config on stdin, never argv."""
    host = "api.push.apple.com" if env == "production" else "api.sandbox.push.apple.com"
    cfg = ["url = " + _curl_quote("https://%s/3/device/%s" % (host, token)),
           "header = " + _curl_quote("authorization: bearer " + apns_jwt(conf)),
           "header = " + _curl_quote("apns-topic: " + (topic or conf["APNS_TOPIC"])),
           "header = " + _curl_quote("apns-push-type: " + push_type),
           "header = " + _curl_quote("apns-priority: %d" % priority),
           "header = " + _curl_quote("content-type: application/json"),
           "data-binary = " + _curl_quote(json.dumps(payload, separators=(",", ":")))]
    if collapse:
        cfg.append("header = " + _curl_quote("apns-collapse-id: " + collapse[:64]))
    code, out = _run(["/usr/bin/curl", "--http2", "-s", "-o", "-", "-w", "%{http_code}", "--max-time", "15", "-K", "-"],
                     data=("\n".join(cfg) + "\n").encode(), timeout=20)
    out = out.decode("utf-8", "replace")
    status = int(out[-3:]) if out[-3:].isdigit() else 0
    reason = ""
    try:
        reason = json.loads(out[:-3] or "{}").get("reason", "")
    except ValueError:
        pass
    return status, reason


def relay_push_up():
    """LAB-2807: alerts can go through the relay (connected, keys mode, the relay holds an APNs key)."""
    return bool(RELAY and RELAY.connected.is_set() and RELAY.push_ok)


def push_status():
    """`via`: "mac" (this Mac signs with its own apns.env) or "relay" (sealed alerts through the relay, 0.9.0)."""
    conf, why = apns_config()
    via = "mac" if conf is not None else ("relay" if relay_push_up() else None)
    out = {"enabled": via is not None, "devices": len(load_devices()), "via": via}
    if via is None and why:
        out["reason"] = why if not RELAY else "%s, and the relay is not connected" % why
    return out


def relay_alert(kind, row, payload):
    """(category, plaintext to seal) for one alert: the phone's Notification Service Extension shows title and body
    and keeps sid / choices / risky for a tap, exactly as a local alert's payload."""
    aps = payload["aps"]
    category = aps.get("category") or ""
    pt = {"v": 2, "kind": kind, "title": aps["alert"]["title"], "body": aps["alert"]["body"], "sid": row["id"],
          "category": aps.get("category") or "", "mac": socket.gethostname().replace(".local", "")}
    if "choices" in payload:
        pt["choices"] = payload["choices"]
    if payload.get("risky"):
        pt["risky"] = True
    if payload.get("file"):   # 0.10.0: a shared file; a tap opens it
        pt["file"] = payload["file"]
    return category, pt


def _deliver_relay(jobs):
    """LAB-2807: [(token, env, kind, category, sealed, sid)] through the relay; dead tokens are dropped."""
    for tok, env, kind, category, sealed, sid in jobs:
        status, reason = RELAY.push(tok, env, kind, sealed, category) if RELAY else (0, "relay off")
        if kind == "file" and reason == "bad_kind":   # 0.10.0: a relay older than "file" alerts; the sealed text is the same
            status, reason = RELAY.push(tok, env, "finished", sealed, category)
        log("push via relay %d %s %s %s %s%s" % (status, kind, category or "-", sid, env, " " + reason if reason else ""))
        if status == 410 or reason in ("BadDeviceToken", "Unregistered", "DeviceTokenNotForTopic"):
            remove_device(tok)


def transitions(prev, rows):
    """(state, events) for one board scan. state: {id: (attention, status)}; events: [(kind, row)] with kind
    "needsYou" (a row entering needs-you) or "finished" (Working → idle/done/exited). prev None (the first scan
    after start) seeds the state silently. Terminals never alert."""
    cur, byid = {}, {}
    for r in rows:
        if r.get("isShell") or str(r.get("id", "")).startswith("store-"):
            continue
        st = "exited" if not r.get("live") else (r.get("status") or "unknown")
        cur[r["id"]] = ("needsYou" if r.get("needsYou") else "ok", st)
        byid[r["id"]] = r
    if prev is None:
        return cur, []
    events = []
    for sid, (att, st) in cur.items():
        p = prev.get(sid)
        if p is None:
            continue
        if att == "needsYou" and p[0] != "needsYou":
            events.append(("needsYou", byid[sid]))
        elif p[1] == "working" and st in ("idle", "done", "exited") and att != "needsYou":
            events.append(("finished", byid[sid]))
    return cur, events


def live_activity_step(state, rows, now):
    """(state, event or None, content-state) for the Live Activity: "update" when the counts or the top rows change,
    "end" once nothing needs you and nothing works for 60 s."""
    needs = [r for r in rows if r.get("needsYou") and r.get("live") and not r.get("isShell")]
    working = sum(1 for r in rows if r.get("live") and not r.get("isShell") and r.get("status") == "working")
    top = [{"id": r["id"], "name": r.get("name") or "", "seat": r.get("seat") or "", "caption": (r.get("caption") or "")[:120]}
           for r in needs[:2]]
    content = {"needs": len(needs), "working": working, "top": top}
    sig = (len(needs), working, tuple(t["id"] for t in top))
    state = dict(state or {})
    event = None
    if state.get("sig") is None:
        state["sig"] = sig   # first scan: seed
    elif sig != state["sig"]:
        state["sig"] = sig
        event = "update"
        state["ended"] = False
    if len(needs) == 0 and working == 0:
        if state.get("idleSince") is None:
            state["idleSince"] = now
        if now - state["idleSince"] >= 60 and not state.get("ended") and event is None:
            event, state["ended"] = "end", True
    else:
        state["idleSince"] = None
    return state, event, content


def _alert_payload(kind, row, choices=0, risky=False):
    """`risky` (LAB-2778): the QUESTION_RISKY category has Open and Deny only, so a yes is given in the app (Face ID)."""
    name = row.get("name") or "Session"
    if kind == "needsYou":
        body = row.get("caption") or ""
        body = re.sub(r"^Needs you( · )?", "", body)
        aps = {"alert": {"title": "%s needs you" % name, "body": body[:180]}, "sound": "default",
               "category": "QUESTION_RISKY" if risky else "QUESTION", "thread-id": row["id"]}
        out = {"aps": aps, "sid": row["id"], "choices": choices}
        if risky:
            out["risky"] = True
        return out
    return {"aps": {"alert": {"title": "%s finished" % name, "body": (row.get("caption") or "")[:180]},
                    "sound": "default", "thread-id": row["id"]}, "sid": row["id"]}


def _deliver(conf, jobs):
    """Send [(token, env, push_type, payload, collapse, priority, topic, kind, sid)] and drop dead tokens."""
    for tok, env, ptype, payload, collapse, prio, topic, kind, sid in jobs:
        try:
            status, reason = apns_send(conf, tok, env, ptype, payload, collapse, prio, topic)
        except RoofdError as e:
            log("push failed %s %s: %s" % (kind, sid, e))
            return
        log("push %d %s %s %s%s" % (status, kind, sid, env, " " + reason if reason else ""))
        if status == 410 or reason in ("BadDeviceToken", "Unregistered", "DeviceTokenNotForTopic"):
            remove_device(tok, live_activity_only=(ptype == "liveactivity"))


# ONR-52: focus in/out from the PHONE's terminal (it reports focus for programs that ask, e.g. Gemini CLI) is not the
# person typing: it never takes the size. (From the Mac a focus-in still counts: there it means the pane was clicked.)
PHONE_FOCUS = (b"\x1b[I", b"\x1b[O")
BATTERY_PREFIX = "roof-sb"   # ONR-52: ios/Tests/sim-battery.py names its throwaway sessions roof-sb<agent><hex>


def watch_once(st, now=None):
    """One watcher beat over st = {"prev", "la", "sent"}: (conf, jobs) to deliver; nothing while push is off or no
    iPhone is registered (the state then reseeds, so turning push on sends no burst of stale alerts)."""
    devices = load_devices()
    conf, _ = apns_config()
    via_relay = conf is None and relay_push_up()   # LAB-2807: no apns.env here: sealed alerts through the relay
    if not devices or (conf is None and not via_relay):
        st["prev"] = st["la"] = st["shares"] = None
        return conf, []
    rows = board()
    st["prev"], events = transitions(st.get("prev"), rows)
    now = now or time.time()
    sent, jobs = st.setdefault("sent", {}), []
    for kind, row in events:
        if row["id"].startswith(BATTERY_PREFIX):   # ONR-52: the simulator battery's throwaway sessions never alert
            continue
        if now - sent.get((kind, row["id"]), 0) < 30:   # a flapping status: one alert, not ten
            continue
        sent[(kind, row["id"])] = now
        n, risky = 0, False
        if kind == "needsYou":
            try:
                qn = question(row["id"])
                n, risky = len(qn["choices"]), bool(qn.get("risky"))
            except Exception:
                n, risky = 0, is_risky(row.get("caption") or "")
        payload = _alert_payload(kind, row, n, risky)
        collapse = "%s-%s" % (kind, row["id"])
        for tok, dv in devices.items():
            if not (dv.get("kinds") or {}).get(kind, True):
                continue
            if via_relay:   # sealed to that phone's key; a token-mode registration has no key, so no relayed alert
                category, pt = relay_alert(kind, row, payload)
                sealed = keys().seal_push(dv.get("paired"), pt) if dv.get("paired") else None
                if sealed:
                    jobs.append((tok, dv.get("env"), kind, category, sealed, row["id"]))
                continue
            jobs.append((tok, dv.get("env"), "alert", payload, collapse, 10, None, kind, row["id"]))
    for entry, spec in share_events(st):   # LAB-2827: a file sent with roof-share
        payload = _file_alert(entry, spec)
        for tok, dv in devices.items():
            if not (dv.get("kinds") or {}).get("file", True):
                continue
            if via_relay:
                category, pt = relay_alert("file", {"id": payload["sid"]}, payload)
                sealed = keys().seal_push(dv.get("paired"), pt) if dv.get("paired") else None
                if sealed:
                    jobs.append((tok, dv.get("env"), "file", category, sealed, payload["sid"]))
                continue
            jobs.append((tok, dv.get("env"), "alert", payload, "file-" + payload["file"], 10, None, "file", payload["sid"]))
    if via_relay:   # the Live Activity's content cannot be sealed (iOS renders it), so it needs this Mac's own key
        st["la"] = None
        if len(sent) > 500:
            st["sent"] = {k: v for k, v in sent.items() if now - v < 3600}
        return None, jobs
    st["la"], event, content = live_activity_step(st.get("la"), rows, now)
    if event:
        payload = {"aps": {"timestamp": int(now), "event": event, "content-state": content}}
        if event == "end":
            payload["aps"]["dismissal-date"] = int(now)
        for tok, dv in devices.items():
            if dv.get("liveActivityToken"):
                jobs.append((dv["liveActivityToken"], dv.get("env"), "liveactivity", payload, None,
                             10 if content["needs"] else 5, conf["APNS_TOPIC"] + ".push-type.liveactivity",
                             "activity-" + event, "-"))
    if len(sent) > 500:
        st["sent"] = {k: v for k, v in sent.items() if now - v < 3600}
    return conf, jobs


def watcher():
    """Every 2 s: diff the board, send alerts and Live Activity updates (LAB-2658)."""
    st = {"prev": None, "la": None, "sent": {}}
    while True:
        time.sleep(2)
        try:
            conf, jobs = watch_once(st)
            if jobs:
                target, args = (_deliver, (conf, jobs)) if conf is not None else (_deliver_relay, (jobs,))
                threading.Thread(target=target, args=args, daemon=True).start()
        except Exception as e:   # the watcher never dies; roofd down etc. just skips a beat
            if not isinstance(e, RoofdError):
                log("watcher: %s" % e)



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


class SealedWS:
    """LAB-2776: the same API as WebSocket for terminal(), every message sealed (roofkeys.Channel). Plaintext is one
    kind byte (1 = JSON control text, 2 = terminal bytes) and the payload; on the wire each is one binary message."""

    def __init__(self, ws, inbound, outbound):
        self.ws, self.inbound, self.outbound = ws, inbound, outbound
        self.typed = 0   # input messages, for the audit line when the live view closes (keystrokes are not logged)

    def send(self, payload, text=False):
        if isinstance(payload, str):
            payload = payload.encode()
        self.ws.send(self.outbound.seal_msg(1 if text else 2, payload))

    def send_json(self, obj):
        self.send(json.dumps(obj), text=True)

    def close(self):
        self.ws.close()

    def recv(self):
        m = self.ws.recv()
        if m is None:
            return None
        try:
            _kind, payload = self.inbound.open_msg(m)
        except roofkeys.KeysError:
            return None   # a forged, replayed or reordered frame ends the stream
        if payload[:20].startswith(b'{"type": "input"') or payload[:20].startswith(b'{"type":"input"'):
            self.typed += 1
        return payload


def frame(kind, payload):
    return bytes([kind]) + struct.pack("!I", len(payload)) + payload


SIZE_FRAME = 0x88   # LAB-2841: holder → viewer, {"cols", "rows", "yours"} (roofd 2.x next, standalone, tmux mirror)


def tty_size(pid):
    """(cols, rows) of the terminal a process runs on, read from its tty: a holder from before LAB-2841 does not
    report its size, but the session's program sits on the holder's pty, and the pty knows. None when unknown."""
    try:
        name = subprocess.run(["/bin/ps", "-o", "tty=", "-p", str(int(pid))], capture_output=True, text=True,
                              timeout=3).stdout.strip()
    except (OSError, ValueError, subprocess.SubprocessError):
        return None
    if not re.match(r"^tty[A-Za-z0-9]+$", name):
        return None
    try:
        fd = os.open("/dev/" + name, os.O_RDONLY | os.O_NOCTTY | os.O_NONBLOCK)
    except OSError:
        return None
    try:
        rows, cols = struct.unpack("HHHH", fcntl.ioctl(fd, termios.TIOCGWINSZ, b"\0" * 8))[:2]
    except OSError:
        return None
    finally:
        os.close(fd)
    return (cols, rows) if cols > 0 and rows > 0 else None


class Follow:
    """LAB-2841 (owner's option A): the terminal size follows whoever is typing.

    A phone that asks for it (`follow`) never resizes the session by looking at it: attaching, scrolling and the
    keyboard coming and going leave the Mac's size alone. The phone is told the session's size ({"type":"size"}) and
    fits it to its screen. Its first real keystroke (or paste) takes the size: the helper sends the phone's own size
    to the holder just before the bytes, and the phone keeps it while it types (its view changes go through then).
    The Mac takes it back on its next keypress, or when the phone leaves.

    mode, from the holder's welcome:
      holder   the holder knows the rule (welcome has `follow`): it says when the size changes and whose it is; a Mac
               keypress gives the Mac its size back there.
      emulate  an older roofd: the session's size comes from its tty; the phone takes it on typing, and keeps it until
               it leaves (an old holder can't tell the helper about the Mac's keys).
      legacy   a phone that didn't ask, or no way to know the session's size: the phone's size at once, as before.
    """

    def __init__(self, phone, to_holder, to_phone, follow=True, tty=None):
        self.phone = phone             # the phone's own fitted (cols, rows)
        self.to_holder, self.to_phone, self.tty = to_holder, to_phone, tty or tty_size
        self.mode = None if follow else "legacy"
        self.size = None               # the session's size, as last told to the phone
        self.yours = False             # the phone holds the size
        self.ready = threading.Event()
        self.taken = 0                 # times the phone took the size (for tests and the log)
        if not follow:
            self.ready.set()

    def hello(self, cols, rows):
        h = {"proto": 1, "role": "viewer", "redraw": True, "history": 2000}
        if self.mode == "legacy":
            h.update(cols=cols, rows=rows)
        else:
            h["follow"] = True   # no size: an older holder would take it at once (the bug)
        return h

    def welcome(self, info):
        if self.mode != "legacy":
            c, r = int(info.get("cols") or 0), int(info.get("rows") or 0)
            if info.get("follow") and 0 < c < 1000 and 0 < r < 1000:
                self.mode, self.size, self.yours = "holder", (c, r), bool(info.get("yours"))
            else:
                sz = self.tty(info["pid"]) if info.get("pid") else None
                if sz:
                    self.mode, self.size = "emulate", sz
                else:
                    self.mode = "legacy"
                    self._resize(self.phone)
            if self.size:
                self._tell()
        self.ready.set()

    def holder_size(self, info):
        """A SIZE frame: the session's size changed, or who holds it."""
        c, r = int(info.get("cols") or 0), int(info.get("rows") or 0)
        if self.mode == "holder" and 0 < c < 1000 and 0 < r < 1000:
            self.size, self.yours = (c, r), bool(info.get("yours"))
            self._tell()

    def resize(self, c, r):
        """The phone's view settled at c × r (keyboard, rotation, text size): applied only while it holds the size."""
        self._wait()
        self.phone = (c, r)
        if self.mode == "legacy" or self.yours:
            self._resize(self.phone)

    def input(self, data, scroll=False):
        """The phone's bytes. Typed bytes (not scroll) take the size first. ONR-52: not a reply the phone's terminal
        sent by itself to the program's query (SwiftTerm answers Antigravity's `ESC [ ? u` after every resize): that
        took the size back from the Mac each time, and the two screens fought over it."""
        self._wait()
        if not scroll and standalone.keypress(data) and bytes(data) not in PHONE_FOCUS:
            self.take()
        self.to_holder(frame(2, data))

    def take(self):
        """0.17.1 · ONR-29: the phone takes the size without typing (it opened a session far wider than its screen,
        whose text would be too small to read). Same as a keypress for the size; the Mac's next keypress gives it back."""
        self._wait()
        if self.mode in ("holder", "emulate") and not self.yours:
            self.yours = True
            self.taken += 1
            self._resize(self.phone)

    def _wait(self):
        if not self.ready.wait(5) and self.mode is None:
            self.mode = "legacy"

    def _resize(self, size):
        self.to_holder(frame(3, struct.pack("!HH", size[0], size[1])))
        if self.mode == "emulate":   # an older holder says nothing back: the helper knows the new size itself
            self.size = size
            self._tell()

    def _tell(self):
        self.to_phone({"type": "size", "cols": self.size[0], "rows": self.size[1], "yours": self.yours})


def terminal(ws, sid, cols, rows, follow=False):
    """LAB-2405: attach to the session as a viewer (roofd's second-screen role) and pump bytes both ways.
    Holders older than the viewer role answer not_primary while the Mac shows the session: the app then falls back
    to the text view. LAB-2841: with `follow` (iPhone 1.2+) the size follows whoever types (class Follow)."""
    try:
        s = open_viewer(sid)
    except RoofdError as e:
        if str(e) == "no_stream":   # 0.7.0: a Terminal/iTerm2 tab: the phone polls /screen instead
            ws.send_json({"type": "error", "code": "no_stream",
                          "message": "no live view for this tab: its text is read every second"})
        else:
            ws.send_json({"type": "error", "code": "no_session", "message": str(e) or "session not running"})
        ws.close()
        return
    slock, wlock = threading.Lock(), threading.Lock()   # both threads may send each way (LAB-2841)

    def to_holder(b):
        with slock:
            s.sendall(b)

    def to_phone(o):
        with wlock:
            ws.send_json(o)
    f = Follow((cols, rows), to_holder, to_phone, follow=follow)
    to_holder(frame(1, json.dumps(f.hello(cols, rows)).encode()))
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
                        with wlock:
                            ws.send(payload)
                    elif kind == 0x81:              # welcome
                        info = json.loads(payload or b"{}")
                        to_phone({"type": "welcome", "viewer": info.get("primary") is False})
                        f.welcome(info)             # the size goes to the phone before the redraw
                    elif kind == SIZE_FRAME:
                        f.holder_size(json.loads(payload or b"{}"))
                    elif kind == 0x83:
                        to_phone({"type": "redrawn"})
                    elif kind == 0x85:
                        to_phone({"type": "exit"})
                        return
                    elif kind == 0x86:
                        err = json.loads(payload or b"{}")
                        to_phone({"type": "error", "code": err.get("code", "error"), "message": err.get("message", "")})
                        return
        except (OSError, ValueError):
            pass
        finally:
            done.set()
            f.ready.set()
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
                f.input(base64.b64decode(j["data"]), scroll=bool(j.get("scroll")))
            elif j.get("type") == "resize":
                c, r = int(j.get("cols", 0)), int(j.get("rows", 0))
                if 0 < c < 1000 and 0 < r < 1000:
                    f.resize(c, r)
            elif j.get("type") == "take":    # 0.17.1 · ONR-29
                f.take()
    except (EOFError, OSError):
        pass
    finally:
        done.set()
        try:
            to_holder(frame(5, b""))   # detach: the holder gives the Mac its size back
        except OSError:
            pass
        s.close()


class Handler(BaseHTTPRequestHandler):
    server_version = "roof-bridge/" + VERSION
    protocol_version = "HTTP/1.1"   # the WebSocket handshake (iOS wants a 1.1 101); replies carry Content-Length
    token = ""
    device = None     # 0.8.0: the paired device behind a sealed request ({id, name, …}); None = token mode
    rsession = None   # its roofkeys.Session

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
        if self.device is not None:   # inside a sealed request: the session key is the proof
            return True
        got = self.headers.get("Authorization", "")
        return TOKEN_AUTH and got.startswith("Bearer ") and hmac.compare_digest(got[7:].strip(), self.token)

    def mac_action(self, method, parts):
        """0.23.0 · ONR-98 · actions only the One Roof app can take, handed to it through its request folder."""
        if parts == ["mac", "actions"]:
            # 0.23.1: GET /api/mac/requests/<op> exists · 0.23.2 (ONR-154): session.new passes the Crew on; the roles
            # are the Mac's companion roles (companions.json), for the iPhone's Edit crew screen.
            roles = [{"id": r["id"], "title": r.get("title") or r["id"], "about": r.get("about"), "trigger": r["trigger"]}
                     for r in sessionplus.load_roles()]
            return 200, dict(macrequests.app_status(SUPPORT), status=True, crewArgs=True, roles=roles)
        if len(parts) == 3 and parts[:2] == ["mac", "requests"]:   # 0.23.1 · R4: read only, never a Start
            return macrequests.status(SUPPORT, parts[2])
        b = self.body()
        if parts[0] == "sessions":
            sid, what = parts[1], parts[2]
            if what == "review":
                act = {"goOn": "review.goOn", "stop": "review.stop"}.get(str(b.get("action") or ""))
                if not act:
                    return 400, {"error": "action is goOn or stop"}
            else:
                act = "session." + what
            code, out = macrequests.ask(SUPPORT, act, macrequests.mac_row(sid, _saved_for), b)
            self.audit("mac-" + act, sid, summary=out.get("message") or out.get("error") or "")
            return code, out
        act = {"session": "session.new", "plan": "work.plan", "start": "work.start"}[parts[1]]
        if act == "work.start" and "check" in b:   # R5: an older iPad's "Check again" (check=true) only ever reads
            if b.get("check") is not True:
                return 400, {"error": "check must be true or absent"}
            return macrequests.status(SUPPORT, b.get("op") or "")
        code, out = macrequests.ask(SUPPORT, act, None, b, op=b.get("op") or None)   # review R2: one id per Start
        if act != "work.plan":
            self.audit("mac-" + act, out.get("session") or "", summary=out.get("message") or out.get("error") or "")
        return code, out

    def parked(self, method, what, q):
        """0.22.0 · ONR-100 · the BUILD tabs parked from 1.4.0 (buildparked.py)."""
        arg = lambda k: (q.get(k) or [""])[0] or None
        try:
            if method == "GET" and what == "architecture":
                plist = buildplus.projects(sandbox.project_roots(), parity.read_defaults())
                return 200, buildparked.architecture(plist, arg("project"))
            if method == "GET" and what == "models":
                st = settings()
                opts = workplus.options(HOME, SUPPORT, st, seats())
                return 200, buildparked.models_page(st, opts["seats"], opts["hosted"])
            if method == "GET" and what == "intake-examples":
                return 200, buildparked.intake_examples(studio.intake(SUPPORT, arg("system")))
            if method == "POST" and what == "intake-preview":
                b = self.body()
                _, s = studio._pick(SUPPORT, b.get("system") or None, studio._get)
                if not s:
                    return 400, {"error": "no system is running"}
                answer = buildparked.preview(s, str(b.get("channel") or "rest"), str(b.get("sender") or ""), str(b.get("text") or ""),
                                             studio._post)
                self.audit("intake-preview", summary="%s · %s" % (s["id"], str(b.get("channel") or "rest")))
                return 200, {"system": s["id"], "answer": answer}
            if method == "GET" and what == "capabilities":
                _, s = studio._pick(SUPPORT, arg("system"), studio._get)
                snap = buildparked.snapshot(s["url"], studio._get) if s else {"bodies": {}, "sampleCase": None}
                return 200, buildparked.capabilities(arg("place") or "", s and s["id"], snap,
                                                     buildparked.LAST_INTAKE.get(s["id"]) if s else None)
            if method == "GET" and what == "parts":
                plist = buildplus.projects(sandbox.project_roots(), parity.read_defaults())
                return 200, buildparked.emulator_parts(plist, arg("project"), sandbox.TRIALS_BINS)
        except ValueError as e:
            return 400, {"error": str(e)}
        return 404, {"error": "not found"}

    def audit(self, action, sid="", summary=""):
        """LAB-2778: one line in audit.log (who, what, when, from where). Never a key, a code or a token."""
        try:
            keys().audit(action, self.device, self.client_address[0], sid, summary)
        except OSError as e:
            log("audit: %s" % e)

    def reply_raw(self, code, ctype, data):
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(data)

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

    def raw_body(self, n):
        """Exactly n bytes of a raw (non-JSON) body, e.g. an image (LAB-2682)."""
        chunks, got = [], 0
        while got < n:
            c = self.rfile.read(min(1 << 20, n - got))
            if not c:
                raise RoofdError("body cut short")
            chunks.append(c)
            got += len(c)
        return b"".join(chunks)

    def route(self, method):
        url = urlparse(self.path)
        parts = [unquote(p) for p in url.path.split("/") if p]   # 0.7.0: ids may arrive as tmux%3A…
        if parts == ["health"]:
            return 200, {"ok": True, "name": "roof-bridge", "version": VERSION, "backend": backend(), "auth": auth_modes(),
                         "relay": relay_status()}
        if method == "POST" and parts == ["api", "pair"] and self.device is None:   # 0.8.0 pairing v2 (no auth: the code is the proof)
            did, name = keys().pair(self.body(), self.client_address[0])
            self.device = keys().device(did)
            self.audit("pair", summary="paired %s (%s)" % (name, did))
            self.device = None
            return 200, {"ok": True, "device": did, "name": socket.gethostname().replace(".local", "")}
        if method == "POST" and parts == ["api", "session-key"] and self.device is None:   # 0.8.0 the handshake
            return 200, keys().handshake(self.body(), self.client_address[0])
        if not self.authorized():
            return 401, {"error": "not paired: scan the pairing code on the Mac"}
        if parts[:1] != ["api"]:
            return 404, {"error": "not found"}
        parts = parts[1:]
        q = parse_qs(url.query)
        if method == "GET" and parts == ["hello"]:
            h = roofd("hello")
            be = backend()
            return 200, {"name": socket.gethostname().replace(".local", ""), "bridge": VERSION,
                         "roofd": h.get("version") if be == "roofd" else None,
                         "sessions": h.get("sessions"), "hosts": addresses(), "backend": be,
                         "linear": any(workplus.linear_key(p) for _, p in workplus.workspaces(HOME, LINEAR_KEY).values()),   # LAB-2749: /api/issues can answer
                         "sources": sources_available(), "permissions": permissions(),   # 0.7.0
                         "auth": auth_modes(), "keysNote": None if keys_on() else keys().reason,   # 0.8.0
                         "you": (self.device or {}).get("id"),
                         "relay": relay_host(), "relayUp": bool(RELAY and RELAY.connected.is_set())}   # 0.9.0
        if method == "GET" and parts == ["sessions"]:
            rows = board()
            windows = window_index(rows)
            if (parse_qs(url.query).get("older") or ["0"])[0] != "1":   # day-old exited rows: counted, not sent
                old = [r for r in rows if r.get("old")]
                rows = [r for r in rows if not r.get("old")]
                return 200, {"sessions": rows, "windows": windows, "older": {"sessions": sum(1 for r in old if not r["isShell"]),
                                                         "terminals": sum(1 for r in old if r["isShell"])}}
            return 200, {"sessions": rows, "windows": windows}
        if method == "GET" and parts == ["seats"]:
            return 200, workplus.options(HOME, SUPPORT, settings(), seats())  # 0.21.0 · ONR-97
        if method == "GET" and parts == ["projects"]:
            return 200, {"projects": projects()}
        if method == "POST" and parts == ["sessions"]:
            b = self.body()
            out = create(b)
            self.audit("create", out.get("id", "") if isinstance(out, dict) else "",
                       "%s · %s" % (b.get("seat") or b.get("agent") or "", b.get("label") or b.get("prompt") or ""))
            return 200, out
        # LAB-2777 paired devices (keys mode) and LAB-2778 the audit log
        if method == "GET" and parts == ["devices", "paired"]:
            me = (self.device or {}).get("id")
            return 200, {"devices": [{"id": d["id"], "name": d.get("name", ""), "added": d.get("added"),
                                      "lastSeen": d.get("lastSeen"), "lastAddr": d.get("lastAddr", ""),
                                      "current": d["id"] == me} for d in keys().list_devices()],
                         "you": me, "keys": keys_on()}
        if method == "POST" and parts == ["devices", "paired", "revoke"]:
            who = str(self.body().get("id") or "")
            d = keys().revoke(who) if who else None
            if d is None:
                return 404, {"error": "no such device"}
            drop_push_for(d["id"])
            self.audit("revoke", summary="revoked %s (%s)" % (d.get("name", ""), d["id"]))
            return 200, {"ok": True, "revoked": d["id"], "self": d["id"] == (self.device or {}).get("id")}
        if method == "GET" and parts == ["audit"]:
            limit = max(1, min(int((q.get("limit") or ["100"])[0]), 500))
            return 200, {"entries": keys().read_audit(limit)}
        # LAB-2658 push alerts
        if method == "POST" and parts == ["devices"]:
            n = add_device(self.body(), (self.device or {}).get("id"))
            return 200, {"ok": True, "devices": n}
        if method == "POST" and parts == ["devices", "remove"]:
            return 200, {"ok": remove_device((self.body().get("token") or "").strip())}
        if method == "GET" and parts == ["push"]:
            return 200, push_status()
        if method == "GET" and parts[:1] == ["files"]:   # LAB-2826: the Files inbox, one file, its bytes, its picture
            return self.files_route(parts[1:], q)
        if method == "GET" and parts == ["search"]:   # LAB-2664
            return 200, search((q.get("q") or [""])[0])
        # 0.12.0 · LAB-ONEROOF-IPAD v3: Resources and every localhost server (machine.py)
        if parts[:1] in (["loops"], ["trace"], ["ship"]):   # LAB-2871 Loops · LAB-2872 Trace · LAB-2873 Ship
            ledger = desk.ledger_path()
            root = os.path.dirname(ledger)
            try:
                # 0.21.0 · ONR-95 Trace, Loops and Ship (read-only)
                if method == "GET" and parts == ["loops", "runs"]:
                    return 200, runplus2.runs(ledger, STORE, (q.get("window") or ["today"])[0])
                if method == "GET" and len(parts) == 3 and parts[:2] == ["loops", "runs"]:
                    report = runplus2.report(ledger, parts[2])
                    return (200, report) if report else (404, {"error": "Run not found"})
                if method == "GET" and parts == ["trace", "spans"]:
                    return 200, runplus2.spans(SUPPORT, (q.get("trace") or [""])[0], search=(q.get("q") or [""])[0])
                if method == "GET" and parts == ["trace", "settings"]:
                    return 200, runplus2.settings(SUPPORT)
                if method == "GET" and parts == ["ship", "targets"]:
                    return 200, runplus2.targets()
                if method == "GET" and parts == ["ship", "package"]:
                    # ONR-237/232: never name it `projects`: that makes the module's projects() a local in route()
                    # and GET /api/projects (the phone's folder search) failed with UnboundLocalError since 0.23.0.
                    plist = buildplus.projects(sandbox.project_roots(), parity.read_defaults())
                    return 200, runplus2.package(plist, (q.get("project") or [""])[0])
                if method == "GET" and parts == ["loops"]:
                    return 200, runplace.loops(root, ledger)
                if method == "POST" and len(parts) == 3 and parts[1] == "outcomes":
                    b = self.body()
                    out = runplace.decide(ledger, parts[2], str(b.get("status") or ""), "iPad", b.get("reason"))
                    self.audit("loop-decide", summary="outcome %s → %s" % (out["id"], out["status"]))
                    return 200, out
                if method == "POST" and len(parts) == 3:
                    out = runplace.act(root, parts[1], parts[2])
                    self.audit("loop-" + parts[2], summary=parts[1])
                    return 200, out
                if method == "GET" and parts == ["trace", "history"]:
                    days = max(1, min(int((q.get("days") or ["30"])[0]), 90))
                    return 200, runplace.history(STORE, days, (q.get("q") or [""])[0], (q.get("kind") or [""])[0])
                if method == "GET" and parts == ["trace", "actions"]:
                    return 200, runplace.action_log(STORE)
                if method == "GET" and parts == ["trace", "cost"]:
                    return 200, runplus2.cost(ledger, SUPPORT)
                if method == "GET" and parts == ["ship"]:
                    return 200, runplus2.ship(SUPPORT)
            except ValueError as e:
                return 400, {"error": str(e)}
            return 404, {"error": "not found"}
        if method == "POST" and parts[:2] == ["studio", "cases"] and len(parts) == 4 and parts[3] == "decision":   # 0.16.0 · LAB-2884
            b = self.body()
            try:
                out = studio.decide(SUPPORT, parts[2], str(b.get("decision") or ""), (b.get("system") or None))
            except ValueError as e:
                return 400, {"error": str(e)}
            self.audit("case-decide", summary="%s → %s" % (parts[2], b.get("decision")))
            return 200, {"ok": True, "case": parts[2], "decision": b.get("decision"), "system": out}
        if method == "POST" and parts == ["trials", "run"]:   # 0.16.0 · LAB-2886: a mock run, started from the iPad
            b = self.body()
            try:
                out = sandbox.start_trial(b.get("project") or None, b.get("set") or None)
            except ValueError as e:
                return 400, {"error": str(e)}
            self.audit("trials-run", summary="%s · %s · mock" % (out["project"], out["set"]))
            return 200, out
        if parts == ["mac", "actions"] or (method == "GET" and len(parts) == 3 and parts[:2] == ["mac", "requests"]) or (method == "POST" and (parts in (["mac", "session"], ["work", "plan"], ["work", "start"])
                                                                  or (len(parts) == 3 and parts[0] == "sessions" and parts[2] in MAC_SESSION))):
            return self.mac_action(method, parts)   # 0.23.0 · ONR-98 (macrequests.py)
        if parts[:1] in (["studio"], ["emulator"]) and len(parts) == 2 and parts[1] in PARKED:   # 0.22.0 · ONR-100 (buildparked.py)
            return self.parked(method, parts[1], q)
        if method == "GET" and parts == ["studio", "router"]:   # 0.21.0 · ONR-96 Train › Router
            pid = (q.get("project") or [""])[0]
            roots = sandbox.project_roots()
            root = roots.get(pid) or next(iter(roots.values()), None)
            return 200, dict(buildmore.router(SUPPORT, root), projects=sorted(roots), projectId=pid or next(iter(roots), None))
        if method == "GET" and parts == ["studio", "design-runs"]:   # 0.21.0 · ONR-96 Factory › Agent runs
            return 200, buildmore.design_runs(SUPPORT)
        if method == "GET" and parts[:1] == ["studio"] and len(parts) == 2:   # 0.13.0 · LAB-2874 the BUILD places (studio.py)
            sid = (q.get("system") or [""])[0] or None
            place = parts[1]
            if place == "intake":
                return 200, studio.intake(SUPPORT, sid)
            if place == "factory":
                return 200, studio.factory(SUPPORT, os.path.join(HOME, "Library/Application Support/OneRoof/recipes"), sid)
            if place == "agents":
                days = max(1, min(int((q.get("days") or ["30"])[0]), 90))
                return 200, studio.agents(os.path.join(SUPPORT, "agents-records.json"), days)
            if place == "evals":
                return 200, studio.evals(os.path.join(SUPPORT, "evals"))
            if place == "train":
                return 200, studio.train(SUPPORT)
            return 404, {"error": "not found"}
        if method == "GET" and parts == ["usecases"]:  # 0.21.0 · ONR-97 Use Cases hub
            return 200, workplus.usecases(buildplus.projects(sandbox.project_roots(), parity.read_defaults()))
        if method == "GET" and parts == ["tools"]:   # 0.20.0 · ONR-IPHONE the Tools place (buildplus.py)
            plist = buildplus.projects(sandbox.project_roots(), parity.read_defaults())
            path = buildplus.project_path(plist, (q.get("project") or [""])[0])
            return 200, dict(buildplus.tools(SUPPORT, path), projects=plist,
                             projectId=next((p["id"] for p in plist if p["path"] == path), None))
        if method == "GET" and parts == ["experiments"]:   # 0.20.0 · the Experiments place
            plist = buildplus.projects(sandbox.project_roots(), parity.read_defaults())
            path = buildplus.project_path(plist, (q.get("project") or [""])[0])
            return 200, dict(buildplus.experiments(SUPPORT, path), projects=plist,
                             projectId=next((p["id"] for p in plist if p["path"] == path), None))
        if method == "GET" and parts[:1] == ["experiments"] and len(parts) == 2:
            out = buildplus.experiment_run(SUPPORT, parts[1])
            return (200, out) if out else (404, {"error": "no such run"})
        if method == "GET" and parts == ["qa"]:   # 0.21.0 · ONR-96 QA › Run (buildmore.py)
            f = {k: ((q.get(k) or [""])[0] or None) for k in ("project", "initiative", "plan", "area", "verdict")}
            return 200, buildmore.qa(SUPPORT, **f)
        if method == "GET" and parts == ["connectors"]:   # 0.20.0 · Settings › Connectors
            return 200, buildplus.connections(SUPPORT)
        if method == "GET" and parts == ["mac-settings"]:   # 0.15.0 · LAB-2876 every Settings pane (parity.py)
            return 200, parity.settings()
        if method == "GET" and parts == ["workbench"]:   # 0.15.0 · LAB-2876 the system map for the canvas
            roots = sandbox.project_roots()
            pid = (q.get("project") or [""])[0]
            if pid and pid not in roots:  # ONR-97 · use cases from the Mac’s project list
                roots.update({p["id"]: p["path"] for p in buildplus.projects(roots, parity.read_defaults())})
            root = roots.get(pid) or next(iter(roots.values()), None)
            if not root:
                return 404, {"error": "no system project on this Mac"}
            return 200, dict(parity.workbench(root), projects=sorted(roots), project=next(k for k, v in roots.items() if v == root))
        if method == "GET" and parts == ["emulator"]:   # 0.14.0 · LAB-2875 the SANDBOX places (sandbox.py)
            return 200, sandbox.emulator(SUPPORT)
        if method == "GET" and parts == ["trials"]:
            n = (q.get("n") or [""])[0]
            return 200, sandbox.trials(SUPPORT, (q.get("key") or [""])[0] or None, int(n) if n.isdigit() else None)
        if method == "GET" and parts == ["learn"]:
            return 200, sandbox.learn()
        if method == "GET" and parts == ["localhost"]:   # LAB-2863 / LAB-2864
            return 200, localhost_servers((q.get("chrome") or ["0"])[0] == "1")
        # 0.21.0 · ONR-95 Browser tabs
        if method == "GET" and parts == ["resources", "tabs"]:
            return 200, runplus2.browser_tabs()
        if method == "GET" and parts == ["resources"]:   # LAB-2872
            return 200, machine.resources(machine.parse_ps(machine.run(machine.PS_ARGS)), session_roots(), desk.mac_vitals())
        if method == "POST" and parts == ["resources", "end"]:   # LAB-2872: the iPad asks Face ID first
            try:
                pid = int(self.body().get("pid") or 0)
                out = end_process(pid)
            except ValueError as e:
                return 400, {"error": str(e)}
            self.audit("end-process", summary="%s (%d)" % (out["name"], pid))
            return 200, out
        # 0.11.0 · LAB-ONEROOF-IPAD v2: the iPad's desk (desk.py). Reads, except one audited write (an issue's state).
        # 0.21.0 · ONR-94 Inbox, Flashback and seat windows
        if method == "GET" and parts == ["inbox"]:
            return 200, deskplus.inbox(STORE, board())
        if method == "GET" and parts == ["usage"]:
            return 200, deskplus.usage(SUPPORT, HOME)
        if method == "GET" and parts == ["flashback"]:
            return 200, deskplus.flashback(SUPPORT, (q.get("date") or [""])[0])
        if method == "GET" and parts == ["home"]:   # LAB-2866
            waiting = []
            if os.path.exists(LINEAR_KEY):
                try:
                    waiting = issues("", "")["issues"]
                except RoofdError:
                    pass
            return 200, deskplus.home(board(), desk.ledger_path(), SUPPORT, HOME, waiting)
        if method == "GET" and parts == ["inbox", "loops"]:   # LAB-2869
            return 200, deskplus.loop_items(desk.ledger_path())
        if method == "GET" and parts == ["decided"]:   # LAB-2869
            days = max(1, min(int((q.get("days") or ["7"])[0]), 60))
            return 200, deskplus.decided(STORE, desk.ledger_path(), days)
        if parts[:1] == ["roadmap"] or (len(parts) == 3 and parts[0] == "issues"):   # LAB-2867
            spaces = workplus.workspaces(HOME, LINEAR_KEY)  # 0.21.0 · ONR-97
            wid = (q.get("workspace") or [""])[0]
            try:
                if method == "GET" and parts == ["roadmap"]:
                    return 200, workplus.roadmap(HOME, spaces, wid, linear,
                        lambda call: desk.roadmap(call, (q.get("team") or [""])[0] or None), RoofdError)
                call = workplus.scoped(spaces, wid or "primary", linear)
                if method == "GET" and len(parts) == 2:
                    p = desk.project_detail(call, parts[1])
                    return (200, p) if p else (404, {"error": "no such project"})
                if method == "GET" and parts[2] == "states":
                    return 200, desk.states_for(call, parts[1])
                if method == "POST" and parts[2] == "state":
                    want = str(self.body().get("state") or "")
                    out = desk.set_state(call, parts[1], want)
                    _linear_cache.clear()   # the roadmap shows the change at once
                    self.audit("issue-state", summary="%s · %s → %s" % (wid or "primary", parts[1], out["status"]))
                    return 200, out
            except ValueError as e:
                return 400, {"error": str(e)}
            return 404, {"error": "not found"}
        if method == "GET" and parts == ["issues"]:   # LAB-2665
            return 200, workplus.collect(workplus.workspaces(HOME, LINEAR_KEY), (q.get("workspace") or [""])[0],
                linear, lambda call: issues((q.get("project") or [""])[0], (q.get("q") or [""])[0], call),
                "issues", RoofdError)
        if method == "POST" and parts == ["browse"]:   # LAB-2891: the Viewer's proxy (LAN / Tailscale only)
            if self.relayed():
                return 409, {"error": "The Viewer needs this Mac on the same network or on Tailscale", "code": "relay"}
            self.audit("browse", summary="viewer proxy")
            return 200, browse_start(self.headers.get("Host", ""))
        if method == "POST" and parts == ["preview"]:   # LAB-2666
            port = self.body().get("port") or 0
            self.audit("preview", summary="port %s" % port)
            return 200, preview(port, self.headers.get("Host", ""))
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
                # ONR-16 / ONR-20: picking 1 (Allow once) or 2 (Deny) on a card answers it through roofd.
                asks = (_live_info(sid) or {}).get("asks") or []
                if asks and b.get("answer") and text.strip() in ("1", "2"):
                    seq = asks[0].get("seq")
                    roofd("askDone", {"id": sid, "seq": seq, "answer": "allow_once" if text.strip() == "1" else "deny", "by": "iphone"})
                    self.audit("answer", sid, "card %s: %s" % (seq, "allow once" if text.strip() == "1" else "deny"))
                    return 200, {"ok": True}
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
                self.audit("answer" if b.get("answer") else "input", sid,
                           ("[%s] " % key if key else "") + (b.get("text") or "") + (" ⏎" if b.get("submit") else ""))
                return 200, {"ok": True}
            if method == "POST" and action == "interrupt":
                roofd("signal", {"id": sid, "signal": 2})
                self.audit("interrupt", sid)
                return 200, {"ok": True}
            if method == "POST" and action == "close":
                roofd("close", {"id": sid})
                self.audit("close", sid)
                return 200, {"ok": True}
            if method == "GET" and action == "question":   # LAB-2659
                return 200, question(sid)
            if method == "GET" and action == "changes":   # LAB-2661
                if parts[3:] == ["file"]:
                    try:
                        return 200, file_diff(sid, (q.get("path") or [""])[0])
                    except ValueError as e:
                        return 400, {"error": str(e)}
                return 200, changes(sid)
            if method == "GET" and action == "files":   # LAB-2826
                return 200, session_files(sid)
            if method == "GET" and action == "context":   # LAB-2665
                return 200, context(sid)
            if method == "GET" and action == "ports":   # LAB-2666
                return 200, ports(sid)
            if method == "GET" and action == "viewer":   # LAB-2892: what this session's Viewer offers
                return 200, viewer_offers(sid)
            if method == "GET" and action in SESSION_TABS and len(parts) == 3:   # ONR-93 (sessionplus.py)
                return 200, session_tab(sid, action)
            if method == "GET" and action == "conversation":   # LAB-2684
                q = parse_qs(url.query)
                around = max(0, min(int((q.get("around") or ["2"])[0]), 10))
                return 200, conversation(sid, (q.get("m") or [""])[0], around, (q.get("compact") or ["1"])[0] != "0")
            if method == "GET" and action == "timeline":   # LAB-2677
                if len(parts) == 5 and parts[3] == "steps":
                    try:
                        return 200, step_detail(sid, parts[4])
                    except KeyError:
                        return 404, {"error": "no such step"}
                return 200, timeline(sid, (q.get("since") or [None])[0])
            if method == "POST" and action == "attach":   # LAB-2682
                n = int(self.headers.get("Content-Length") or 0)
                if n > ATTACH_MAX:
                    self.close_connection = True   # the body stays unread: do not reuse this connection
                    return 413, {"error": "image too large (20 MB max)"}
                if n <= 0:
                    return 400, {"error": "empty body"}
                data = self.raw_body(n)
                self.audit("image", sid, "%s, %d bytes" % (self.headers.get("Content-Type", ""), n))
                try:
                    return 200, attach(sid, self.headers.get("Content-Type", ""), data,
                                       (q.get("type") or ["0"])[0] == "1")
                except ValueError as e:
                    return 415, {"error": str(e)}
        return 404, {"error": "not found"}

    FILE_ID_RE = re.compile(r"^[0-9a-f]{20}$")

    def files_route(self, rest, q):
        """LAB-2826: GET /api/files · /api/files/<id> · /api/files/<id>/content?offset=&length= · /api/files/<id>/thumb.
        Only files the index listed are served; a file over 25 MB is refused through the relay."""
        if not rest:
            return 200, all_files()
        fid = rest[0]
        if not self.FILE_ID_RE.match(fid) or len(rest) > 2:
            return 400, {"error": "bad file id"}
        what = rest[1] if len(rest) > 1 else ""
        try:
            if what == "":
                return 200, file_meta(fid)
            if what == "content":
                off = int((q.get("offset") or ["0"])[0])
                out = file_chunk(fid, off, int((q.get("length") or [str(artifacts.CHUNK_DEFAULT)])[0]), self.relayed())
                if off == 0:
                    self.audit("file", "", "%s, %d bytes" % (os.path.basename(file_meta(fid)["path"]), out["size"]))
                return 200, out
            if what == "thumb":
                return 200, file_thumb(fid, (q.get("size") or ["240"])[0])
        except KeyError:
            return 404, {"error": "no such file (it moved, or the list is out of date)", "code": "gone"}
        except artifacts_too_big as e:
            return 413, {"error": str(e), "code": "relay_size"}
        return 404, {"error": "not found"}

    SLOW_SECONDS = 2.0   # LAB-2801: a reply slower than this is logged with its path and time

    def dispatch(self, method):
        try:
            return self.route(method)
        except roofkeys.KeysError as e:   # 0.8.0: refusals the phone acts on (code: session, revoked, replay, …)
            return e.status, {"error": str(e), "code": e.code}
        except RoofdError as e:
            return 502, {"error": str(e)}
        except ValueError as e:   # a bad field from the phone (device token, port, …)
            return 400, {"error": str(e)}
        except Exception as e:  # never kill the server on one bad request
            import traceback   # ONR-52: a 500 left no trace (the Antigravity reader failed unseen for a day)
            log("500 %s %s: %s" % (method, self.path.split("?")[0], "".join(traceback.format_exc().splitlines(True)[-4:]).strip()))
            return 500, {"error": "bridge error: %s" % e}

    def relayed(self):
        return self.client_address[0] == roofrelay.RELAY_ADDR

    def handle_any(self, method):
        started = time.monotonic()
        path = urlparse(self.path).path
        if self.relayed() and path not in roofrelay.RELAY_PATHS:   # LAB-2807: only the sealed protocol via the relay
            self.close_connection = True
            return self.reply(403, {"error": "only sealed requests come through the relay", "code": "relay"})
        if method == "POST" and path == "/api/s":
            code = 200
            try:
                body = self.sealed()
            except roofkeys.KeysError as e:
                code, obj, body = e.status, {"error": str(e), "code": e.code}, None
            except (RoofdError, roofkeys.SealError, ValueError) as e:
                self.close_connection = True
                code, obj, body = 502, {"error": str(e)}, None
        else:
            body = None
            code, obj = self.dispatch(method)
        took = time.monotonic() - started
        if took >= self.SLOW_SECONDS:
            self.log_message("SLOW %.1fs %s %s -> %s", took, method, path, code)
        try:
            if body is not None:
                self.reply_raw(200, "application/octet-stream", body)
            else:
                self.reply(code, obj)
        except (BrokenPipeError, ConnectionResetError):
            # LAB-2801: the phone gave up before the reply was ready (one line, not a traceback).
            self.log_message("GAVE UP %.1fs %s %s (the phone closed the connection first)", took, method, path)
            self.close_connection = True

    def handle(self):
        # LAB-2801: a phone that drops a kept-alive connection (app backgrounded, network switch) is normal, not an error.
        try:
            super().handle()
        except (ConnectionResetError, BrokenPipeError):
            pass

    def sealed(self):
        """LAB-2776: POST /api/s, `Authorization: Roof <sid>`: open the request, run the inner method + path through
        route() as if it came in plain, seal the answer. Only the session's keys can make or read either side."""
        k = keys()
        n = int(self.headers.get("Content-Length") or 0)
        if n > ATTACH_MAX + (64 << 10):
            self.close_connection = True
            raise roofkeys.KeysError(413, "size", "request too large")
        raw = self.raw_body(n) if n > 0 else b""   # read first: a refusal must not leave the body on a kept-alive connection
        s = k.session(self.headers.get("Authorization", ""))
        seq, head, inner = k.open_request(s, raw)
        k.touch(s.device, self.client_address[0])
        saved = (self.path, self.headers, self.rfile)
        hdrs = type(self.headers)()
        for name, value in self.headers.items():
            if name.lower() not in ("content-length", "content-type", "authorization"):
                hdrs[name] = value
        hdrs["Content-Length"] = str(len(inner))
        hdrs["Content-Type"] = head.get("t") or "application/json"
        self.path, self.headers, self.rfile = head["p"], hdrs, io.BytesIO(inner)
        self.device, self.rsession = k.device(s.device), s
        try:
            code, obj = self.dispatch(head["m"].upper())
        finally:
            self.path, self.headers, self.rfile = saved
            self.device = self.rsession = None
        return k.seal_response(s, seq, code, "application/json", json.dumps(obj).encode())

    def do_GET(self):
        if self.headers.get("Upgrade", "").lower() == "websocket":
            return self.upgrade()
        self.handle_any("GET")

    def upgrade(self):
        url = urlparse(self.path)
        parts = [unquote(p) for p in url.path.split("/") if p]   # 0.7.0: ids may arrive as tmux%3A…
        q = parse_qs(url.query)
        if parts == ["api", "s", "terminal"]:
            return self.sealed_terminal()
        if self.relayed():   # LAB-2807: the token live view never goes through the relay
            self.close_connection = True
            return self.reply(403, {"error": "only sealed requests come through the relay", "code": "relay"})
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
        follow = (q.get("follow") or ["0"])[0] == "1"   # LAB-2841: iPhone 1.2+ (the size follows whoever types)
        self.log_message("terminal %s %dx%d%s", parts[2], cols, rows, " follow" if follow else "")
        self.audit("attach", parts[2], "live view %dx%d" % (cols, rows))
        terminal(WebSocket(self.connection), parts[2], cols, rows, follow=follow)
        self.close_connection = True

    def accept_ws(self):
        key = self.headers.get("Sec-WebSocket-Key", "")
        accept = base64.b64encode(hashlib.sha1((key + WS_GUID).encode()).digest()).decode()
        self.send_response(101, "Switching Protocols")
        self.send_header("Upgrade", "websocket")
        self.send_header("Connection", "Upgrade")
        self.send_header("Sec-WebSocket-Accept", accept)
        self.end_headers()
        self.wfile.flush()

    def sealed_terminal(self):
        """LAB-2776: GET /api/s/terminal, `Authorization: Roof <sid>`, `X-Roof-Channel: <16 random bytes, b64url>`.
        The phone's first sealed message names the session: {"type":"open","id":…,"cols":…,"rows":…[,"follow":true]}; then the same
        stream as /api/sessions/<id>/terminal, every message sealed. A revoke closes the socket at once."""
        k = keys()
        try:
            s = k.session(self.headers.get("Authorization", ""))
            inbound, outbound = k.open_channel(s, self.headers.get("X-Roof-Channel", ""))
        except roofkeys.KeysError as e:
            self.close_connection = True
            return self.reply(e.status, {"error": str(e), "code": e.code})
        self.accept_ws()
        self.close_connection = True
        ws = SealedWS(WebSocket(self.connection), inbound, outbound)
        k.hold_socket(s.device, self.connection)
        try:
            first = ws.recv()
            try:
                o = json.loads(first or b"{}")
            except ValueError:
                o = {}
            sid = str(o.get("id") or "")
            if o.get("type") != "open" or not ID_RE.match(sid):
                ws.send_json({"type": "error", "code": "bad_open", "message": "first message must open a session"})
                ws.close()
                return
            cols = max(1, min(int(o.get("cols") or 80), 999))
            rows = max(1, min(int(o.get("rows") or 24), 999))
            dev = self.device = k.device(s.device)
            k.touch(s.device, self.client_address[0])
            follow = o.get("follow") is True   # LAB-2841: iPhone 1.2+ (the size follows whoever types)
            self.log_message("sealed terminal %s %dx%d%s", sid, cols, rows, " follow" if follow else "")
            self.audit("attach", sid, "live view %dx%d" % (cols, rows))
            self.device = None
            terminal(ws, sid, cols, rows, follow=follow)
            self.device = dev   # kept from the open: after a revoke the device is gone from the file
            self.audit("detach", sid, "live view closed, %d inputs typed" % ws.typed)
        except (EOFError, OSError, ValueError):
            pass
        finally:
            self.device = None
            k.drop_socket(s.device, self.connection)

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
    global PORT, HOST
    PORT, HOST = a.port, a.host
    start_sources()   # 0.7.0: tmux sessions and Terminal/iTerm2 tabs (LAB-2751, LAB-2773)
    if BACKEND_MODE != "roofd":   # LAB-2749: the built-in backend and roof-phone's control socket
        eng = start_standalone().engine
        if not eng.start_control():
            log("helper: another helper already answers on %s; roof-phone talks to that one" % eng.control_path)

        def stop(signum, _frame):   # launchd's SIGTERM: end the sessions and take the sockets down
            eng.shutdown()
            sys.exit(0)
        import signal as _signal
        _signal.signal(_signal.SIGTERM, stop)
    if keys_on():   # 0.8.0: a revoke from roof-phone (another process) closes that phone's streams within a second
        threading.Thread(target=keys().watch, daemon=True).start()
    else:
        log("helper: keys mode off (%s); token pairing only" % keys().reason)
    start_relay()   # LAB-2807: one outbound connection to the relay (phones away from home, alerts without apns.env)
    if os.environ.get("ROOF_PUSH", "on").strip().lower() != "off":   # 0.11.0: a test copy next to the real helper sends no alerts
        threading.Thread(target=watcher, daemon=True).start()   # LAB-2658: push alerts (idle until an iPhone registers)
    else:
        log("helper: push alerts off (ROOF_PUSH=off)")
    threading.Thread(target=lambda: (time.sleep(3), _start_files_scan()), daemon=True).start()   # LAB-2826: warm the Files list
    srv = ThreadingHTTPServer((a.host, a.port), Handler)
    srv.daemon_threads = True
    sys.stderr.write("roof-bridge %s on %s:%d (roofd %s, backend %s, mode %s, tmux %s, tabs %s, auth %s, relay %s)\n"
                     % (VERSION, a.host, a.port, CONTROL, backend(), BACKEND_MODE, "on" if TMUX else "off",
                        "on" if TABS else "off", "+".join(auth_modes()) or "none", relay_status()["host"] or "off"))
    srv.serve_forever()


if __name__ == "__main__":
    main()

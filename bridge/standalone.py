"""roof-bridge standalone backend · LAB-2749 (bridge 0.6.0).

The iPhone app needs sessions on this Mac. With One Roof installed, roofd holds them; without it, this module does:
one pty per session, a scrollback ring for the live terminal, a plain-text screen for `read`, and the same two
interfaces roofd offers, so roof_bridge.py and the `roof-phone` CLI need no second code path:

  * `Engine.call(method, params)`: roofd's control methods (hello, list, create, info, read, input, seen, signal,
    close), with the same JSON shapes (Holder.info() in app/roofd).
  * a control socket `<dir>/helper.sock` speaking roofd's control protocol (one JSON line out, one back), for
    `roof-phone`; and one viewer socket per session (`<dir>/s/<id>.sock`) speaking roofd's holder frames
    (Wire.swift: 1 hello, 2 input, 3 resize, 4 signal, 5 detach → 0x81 welcome, 0x82 redraw, 0x83 redrawn,
    0x84 output, 0x85 exit, 0x86 error).

Sessions live only while the helper runs (they are its children); `<dir>/standalone-sessions.json` records them for
a look from outside. Standard library only (system Python 3.9).
"""
import codecs
import fcntl
import hashlib
import json
import os
import pty
import re
import secrets
import signal
import socket
import struct
import termios
import threading
import time

RING_BYTES = 512 * 1024      # what a new viewer gets replayed
SCREEN_LINES = 2000          # what `read` can return
IDLE_AFTER = 3.0             # seconds without output: working → idle
EXITED_TTL = 3600            # an exited session stays listed this long (or until closed)
MAX_PAYLOAD = 1 << 20
ID_RE = re.compile(r"^[A-Za-z0-9_-]{1,40}$")
AGENTS = ("claude", "codex", "kimi", "gemini", "agy", "opencode", "goose")

# Frames (app/roofd/Sources/roofd/Wire.swift)
HELLO, INPUT, RESIZE, SIGNAL, DETACH = 1, 2, 3, 4, 5
WELCOME, REDRAW, REDRAWN, OUTPUT, EXIT, ERROR = 0x81, 0x82, 0x83, 0x84, 0x85, 0x86
SIZE = 0x88   # LAB-2841: to a `follow` viewer, {"cols", "rows", "yours"} whenever the size or its holder changes


class StandaloneError(Exception):
    pass


def frame(kind, payload=b""):
    if isinstance(payload, str):
        payload = payload.encode()
    return bytes([kind]) + struct.pack("!I", len(payload)) + payload


# ONR-42: `ESC [ ? flags u` is the kitty keyboard reply to a program's `ESC [ ? u` query (Antigravity asks on every
# resize); a real kitty keypress is `ESC [ code;mods u`, never with `?`.
REPLY_RE = re.compile(rb"^\x1b(?:[P\]].*|\[(?:[?>][0-9;]*c|[0-9]+;[0-9]+R|[0-9]*n|\??[0-9;]*\$y|[0-9;]*t|O|\?[0-9]+u))$", re.S)


def keypress(data):
    """LAB-2841: bytes a person typed, not a reply a terminal sends by itself (device attributes, cursor position,
    status, colour/OSC and DCS answers, mode reports, window size, focus out). A focus-in (ESC [ I) counts: the
    terminal pane was clicked. Same rule as roofd's Holder.isKeypress."""
    return bool(data) and not REPLY_RE.match(bytes(data))


def jframe(kind, obj):
    return frame(kind, json.dumps(obj).encode())


def read_frames(buf):
    """(frames, rest): complete (kind, payload) frames off the front of buf."""
    out = []
    while len(buf) >= 5:
        n = struct.unpack("!I", buf[1:5])[0]
        if n > MAX_PAYLOAD:
            raise ValueError("oversized frame")
        if len(buf) < 5 + n:
            break
        out.append((buf[0], buf[5:5 + n]))
        buf = buf[5 + n:]
    return out, buf


def default_dir(home=None):
    """Where the helper keeps its sockets and session list (ROOF_HELPER_DIR overrides)."""
    return os.environ.get("ROOF_HELPER_DIR") or os.path.join(
        home or os.path.expanduser("~"), "Library/Application Support/One Roof/bridge")


def short_dir(base):
    """A folder for sockets: <base> itself, or /tmp/roof-helper-<uid>-<hash of base> when socket paths under <base>
    would pass sun_path's 104 bytes (macOS). roof-phone and the helper agree on it from the same <base>."""
    if len(os.path.join(base, "s", "x" * 40 + ".sock")) <= 100:
        return base
    return "/tmp/roof-helper-%d-%s" % (os.getuid(), hashlib.sha1(base.encode()).hexdigest()[:8])


def helper_sock(base=None):
    return os.path.join(short_dir(base or default_dir()), "helper.sock")


def call(method, params=None, path=None, timeout=10):
    """One request on a helper (or roofd) control socket; raises StandaloneError on an error reply."""
    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    s.settimeout(timeout)
    try:
        s.connect(path or helper_sock())
    except OSError:
        s.close()
        raise StandaloneError("the roof-bridge helper is not running (start it: roof-phone serve, or bridge/install.sh)")
    try:
        s.sendall(json.dumps({"method": method, "params": params or {}}).encode() + b"\n")
        buf = b""
        while not buf.endswith(b"\n"):
            c = s.recv(65536)
            if not c:
                break
            buf += c
    finally:
        s.close()
    try:
        reply = json.loads(buf.decode("utf-8", "replace"))
    except ValueError:
        raise StandaloneError("bad reply from the helper")
    if isinstance(reply, dict) and reply.get("error"):
        raise StandaloneError(reply["error"])
    return reply


# ─────────────────────────────── a plain-text screen ───────────────────────────────
OSC_TITLE = re.compile(rb"\x1b\][012];([^\x07\x1b]*)(?:\x07|\x1b\\)")
ESC_SEQ = re.compile(rb"\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)"          # OSC … BEL / ST
                     rb"|\x1b[P^_][^\x1b]*\x1b\\"                     # DCS / PM / APC … ST
                     rb"|\x1b\[[0-?]*[ -/]*[@-~]"                     # CSI
                     rb"|\x1b[()*+][0-9A-Za-z]"                       # charset
                     rb"|\x1b[ -/]*[0-OQ-Z\\`-~]")                  # other two-byte escapes (not [ ] P ^ _)
NEWLINE_CSI = re.compile(rb"^\x1b\[[0-9;]*[HfEd]$")                  # cursor jumps: start a new line
CTRL = re.compile(r"[\x00-\x07\x0b-\x1f\x7f]")


class Screen:
    """Good-enough text of what the session printed: escapes stripped, \\r overwrites, \\b erases, last N lines."""

    def __init__(self, keep=SCREEN_LINES):
        self.keep = keep
        self.lines = []
        self.cur = ""
        self.cr = False
        self.pending = b""
        self.title = ""
        self.dec = codecs.getincrementaldecoder("utf-8")("replace")

    def feed(self, data):
        data = self.pending + data
        self.pending = b""
        esc = data.rfind(b"\x1b")
        if esc >= 0:   # an escape cut by the chunk boundary waits for the next chunk
            m = ESC_SEQ.match(data, esc)
            if not m and len(data) - esc < 4096:
                data, self.pending = data[:esc], data[esc:]
        for m in OSC_TITLE.finditer(data):
            self.title = m.group(1).decode("utf-8", "replace")[:200]
        data = ESC_SEQ.sub(lambda m: b"\n" if NEWLINE_CSI.match(m.group(0)) else b"", data)
        self._text(self.dec.decode(data))

    def _text(self, text):
        for part in re.split(r"(\r\n|\n|\r|\x08)", text):
            if part in ("\r\n", "\n"):
                self.lines.append(self.cur.rstrip())
                self.cur, self.cr = "", False
            elif part == "\r":
                self.cr = True
            elif part == "\x08":
                self.cur = self.cur[:-1]
            elif part:
                part = CTRL.sub("", part.replace("\t", "    "))
                if not part:
                    continue
                if self.cr:
                    self.cur, self.cr = "", False
                self.cur += part
        if len(self.lines) > self.keep * 2:
            del self.lines[:-self.keep]

    def read(self, n=300):
        rows = (self.lines + ([self.cur] if self.cur else []))
        rows = rows[-n:] if n > 0 else []
        return "\n".join(rows) + ("\n" if rows else "")


# ─────────────────────────────── one session ───────────────────────────────
class Client:
    """A viewer-socket connection (the phone through the bridge, or roof-phone in a terminal)."""

    def __init__(self, sock, role, cols, rows, follow=False):
        self.sock, self.role, self.cols, self.rows = sock, role, cols, rows
        self.lock = threading.Lock()
        self.alive = True
        self.at = time.time()
        self.follow = follow   # LAB-2841: counts for the size only once it types (then it holds it)
        self.told = None       # the last SIZE sent to it

    def send(self, data):
        if not self.alive:
            return
        try:
            with self.lock:
                self.sock.sendall(data)
        except OSError:
            self.alive = False
            try:
                self.sock.close()
            except OSError:
                pass


class Session:
    def __init__(self, engine, sid, argv, cwd, env, label, agent, cols, rows, opening=""):
        self.engine, self.id, self.argv, self.cwd, self.label, self.agent = engine, sid, argv, cwd, label, agent
        self.created = self.active = time.time()
        self.lock = threading.RLock()
        self.ring = bytearray()
        self.screen = Screen()
        self.clients = []
        self.exited = None
        self.code = self.signal = None
        self.cols, self.rows = cols, rows
        self.owner = None   # LAB-2841: the follow viewer holding the size (it typed last), else None
        self.closed = False
        self.sock_path = os.path.join(engine.sock_dir, sid + ".sock")
        pid, fd = pty.fork()
        if pid == 0:   # the child: only exec (we forked a threaded process)
            try:
                os.chdir(cwd)
                os.execvpe(argv[0], argv, env)
            except BaseException as e:
                try:
                    os.write(2, ("roof: cannot run %s: %s\r\n" % (argv[0], e)).encode())
                except BaseException:
                    pass
            os._exit(127)
        self.pid, self.fd = pid, fd
        self._winsize(cols, rows)
        self.listener = self._listen()
        threading.Thread(target=self._pump, name="sa-pump-" + sid, daemon=True).start()
        if opening:
            threading.Thread(target=self._type_opening, args=(opening,), daemon=True).start()

    # ── the pty ──
    def _winsize(self, cols, rows):
        try:
            fcntl.ioctl(self.fd, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, 0, 0))   # the kernel sends SIGWINCH
            self.cols, self.rows = cols, rows
        except OSError:
            pass

    def _pump(self):
        while True:
            try:
                data = os.read(self.fd, 65536)
            except OSError:   # EIO: the child side closed
                data = b""
            if not data:
                break
            with self.lock:
                self.active = time.time()
                self.ring += data
                if len(self.ring) > RING_BYTES:
                    cut = len(self.ring) - RING_BYTES
                    nl = self.ring.find(b"\n", cut, cut + 4096)   # start the replay on a fresh line
                    del self.ring[:(nl + 1) if nl >= 0 else cut]
                self.screen.feed(data)
                out = frame(OUTPUT, data)
                for c in list(self.clients):
                    c.send(out)
                self.clients = [c for c in self.clients if c.alive]
        code = sig = None
        try:
            _, status = os.waitpid(self.pid, 0)
            if os.WIFEXITED(status):
                code = os.WEXITSTATUS(status)
            elif os.WIFSIGNALED(status):
                sig = os.WTERMSIG(status)
        except OSError:
            pass
        try:
            os.close(self.fd)
        except OSError:
            pass
        with self.lock:
            self.exited, self.code, self.signal = time.time(), code, sig
            bye = jframe(EXIT, {"code": code, "signal": sig, "reason": "exited"})
            for c in self.clients:
                c.send(bye)
                try:
                    c.sock.shutdown(socket.SHUT_RDWR)
                except OSError:
                    pass
            self.clients = []
        self.engine._save()

    def _type_opening(self, text):
        """The phone's first prompt: typed once the agent has drawn and gone quiet (roofd's OpeningGate, simplified)."""
        start = time.time()
        while time.time() - start < 25 and self.exited is None:
            time.sleep(0.25)
            if len(self.ring) and time.time() - self.active > 1.5:
                break
        if self.exited is None:
            self.write(text.encode())
            time.sleep(0.15)
            self.write(b"\r")

    def write(self, data):
        if self.exited is not None:
            raise StandaloneError("session %s has exited" % self.id)
        view = memoryview(data)
        while view:
            try:
                n = os.write(self.fd, view)
            except InterruptedError:
                continue
            except OSError as e:
                raise StandaloneError("write failed: %s" % e)
            view = view[n:]

    def kill(self, sig):
        if self.exited is not None:
            return
        groups = []
        try:
            groups.append(os.tcgetpgrp(self.fd))   # the foreground job: what Ctrl-C reaches
        except OSError:
            pass
        groups.append(self.pid)                    # the session leader's group (pty.fork: setsid)
        for g in dict.fromkeys(groups):
            try:
                os.killpg(g, sig)
            except OSError:
                pass

    def close(self):
        self.closed = True
        self.kill(signal.SIGHUP)

        def reap():
            for _ in range(20):
                if self.exited is not None:
                    return
                time.sleep(0.1)
            self.kill(signal.SIGKILL)
        threading.Thread(target=reap, daemon=True).start()
        try:
            self.listener.close()
        except OSError:
            pass
        try:
            os.unlink(self.sock_path)
        except OSError:
            pass

    # ── state ──
    def status(self):
        if self.exited is not None:
            return "unknown", ""
        if time.time() - self.active < IDLE_AFTER:
            return "working", ""
        if self.agent and self.engine.question_fn:
            try:
                q = self.engine.question_fn(self.screen.read(60))
            except Exception:
                q = ""
            if q:
                return "blocked", q
        return "idle", ""

    def info(self):
        with self.lock:
            status, question = self.status()
            out = {
                "id": self.id, "label": self.label, "title": self.screen.title, "agent": self.agent,
                "kind": self.agent or "shell", "status": status, "ready": self.exited is None, "question": question,
                "cwd": self.cwd, "pid": self.pid, "attached": any(c.role != "viewer" for c in self.clients),
                "viewers": len(self.clients), "created": self.created, "active": self.active,
                "command": " ".join(self.argv), "argv": list(self.argv), "cols": self.cols, "rows": self.rows,
                "backend": "standalone", "sock": self.sock_path,
            }
            if self.exited is None:
                out["pgid"] = self.pid
            else:
                out.update({"exited": self.exited, "code": self.code, "signal": self.signal})
            return out

    # ── viewer socket ──
    def _listen(self):
        try:
            os.unlink(self.sock_path)
        except OSError:
            pass
        ls = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        ls.bind(self.sock_path)
        os.chmod(self.sock_path, 0o600)
        ls.listen(8)
        threading.Thread(target=self._accept, args=(ls,), daemon=True).start()
        return ls

    def _accept(self, ls):
        ls.settimeout(1.0)   # closing a listener does not wake accept() on macOS: poll a flag instead
        while not self.closed:
            try:
                c, _ = ls.accept()
            except socket.timeout:
                continue
            except OSError:
                return
            c.settimeout(None)
            threading.Thread(target=self._serve, args=(c,), daemon=True).start()

    def _apply_size(self):
        """Who sets the size. LAB-2841: a follow viewer (the phone) that typed last holds it; otherwise the newest
        terminal (roof-phone); an older phone (no follow) only when no terminal is attached, as before. A follow
        viewer that only watches never counts."""
        with self.lock:
            live = [c for c in self.clients if c.alive]
            if self.owner is not None and self.owner not in live:
                self.owner = None
            prim = [c for c in live if c.role != "viewer"]
            legacy = [c for c in live if c.role == "viewer" and not c.follow]
            pick = self.owner or max(prim or legacy, key=lambda c: c.at, default=None)
            if pick and (pick.cols, pick.rows) != (self.cols, self.rows) and self.exited is None:
                self._winsize(pick.cols, pick.rows)
            for c in live:
                if c.follow:
                    self._tell(c)

    def _tell(self, c):
        t = (self.cols, self.rows, c is self.owner)
        if t != c.told:
            c.told = t
            c.send(jframe(SIZE, {"cols": t[0], "rows": t[1], "yours": t[2]}))

    def _typed(self, client, data):
        """LAB-2841: a terminal's keys take the size back from the phone (not the replies the terminal sends by
        itself). The phone's typing takes it with a RESIZE: the helper sends one just before typed bytes, never for
        scrolling."""
        with self.lock:
            if client.role != "viewer" and self.owner is not None and keypress(data):
                self.owner = None
                client.at = time.time()
                self._apply_size()

    def _serve(self, sock):
        sock.settimeout(15)
        client, buf = None, b""
        try:
            while True:
                c = sock.recv(65536)
                if not c:
                    break
                buf += c
                frames, buf = read_frames(buf)
                for kind, payload in frames:
                    if client is None:
                        if kind != HELLO:
                            sock.sendall(jframe(ERROR, {"code": "hello_first", "message": "send hello first"}))
                            return
                        client = self._hello(sock, payload)
                        if client is None:
                            return
                        sock.settimeout(None)
                    elif kind == INPUT:
                        self._typed(client, payload)
                        try:
                            self.write(payload)
                        except StandaloneError:
                            pass
                    elif kind == RESIZE and len(payload) >= 4:
                        cols, rows = struct.unpack("!HH", payload[:4])
                        if 0 < cols < 1000 and 0 < rows < 1000:
                            client.cols, client.rows, client.at = cols, rows, time.time()
                            if client.follow:   # LAB-2841: a follow viewer resizes only when it types: it takes the size
                                self.owner = client
                            self._apply_size()
                    elif kind == SIGNAL:
                        try:
                            sig = int(json.loads(payload or b"{}").get("signal") or 2)
                        except (ValueError, AttributeError):
                            sig = payload[0] if payload else 2
                        self.kill(sig)
                    elif kind == DETACH:
                        return
        except (OSError, ValueError):
            pass
        finally:
            if client is not None:
                client.alive = False
                with self.lock:
                    self.clients = [x for x in self.clients if x is not client]
                self._apply_size()   # the phone left: the terminal's size again (and the reverse)
            try:
                sock.close()
            except OSError:
                pass

    def _hello(self, sock, payload):
        try:
            h = json.loads(payload or b"{}")
        except ValueError:
            h = {}
        role = "viewer" if h.get("role") == "viewer" else "primary"
        follow = role == "viewer" and h.get("follow") is True
        cols, rows = int(h.get("cols") or self.cols), int(h.get("rows") or self.rows)
        client = Client(sock, role, cols, rows, follow=follow)
        with self.lock:   # the replay and the registration in one step: nothing lost, nothing doubled
            client.send(jframe(WELCOME, {"proto": 1, "id": self.id, "pid": self.pid, "primary": role != "viewer",
                                         "backend": "standalone", "cols": self.cols, "rows": self.rows,
                                         "follow": follow, "yours": False}))
            if follow:
                client.told = (self.cols, self.rows, False)
            if h.get("redraw", True):
                data = bytes(self.ring)
                for i in range(0, len(data), MAX_PAYLOAD):
                    client.send(frame(REDRAW, data[i:i + MAX_PAYLOAD]))
            client.send(frame(REDRAWN))
            if self.exited is not None:
                client.send(jframe(EXIT, {"code": self.code, "signal": self.signal, "reason": "exited"}))
                return None
            self.clients.append(client)
        self._apply_size()
        return client if client.alive else None


# ─────────────────────────────── the engine ───────────────────────────────
class Engine:
    """The built-in backend: roofd's control methods over in-process sessions."""
    name = "standalone"

    def __init__(self, base, version="", question_fn=None, port=None, default_cwd=None):
        self.base, self.version, self.question_fn, self.port = base, version, question_fn, port
        self.default_cwd = default_cwd or os.path.expanduser("~")
        self.sessions = {}
        self.lock = threading.Lock()
        os.makedirs(base, exist_ok=True)
        short = short_dir(base)
        if short != base:
            os.makedirs(short, mode=0o700, exist_ok=True)
            os.chmod(short, 0o700)
        sd = os.path.join(short, "s")
        os.makedirs(sd, mode=0o700, exist_ok=True)
        os.chmod(sd, 0o700)
        self.short = short
        self.sock_dir = sd
        self.registry = os.path.join(base, "standalone-sessions.json")
        self.control = None
        self.control_path = helper_sock(base)
        self._save()   # sessions from an earlier run died with it

    # ── lookups ──
    def has(self, sid):
        return sid in self.sessions

    def session_sock(self, sid):
        return os.path.join(self.sock_dir, sid + ".sock")

    def _get(self, sid):
        s = self.sessions.get(sid or "")
        if s is None:
            raise StandaloneError("no session %s" % sid)
        return s

    def _prune(self):
        now = time.time()
        with self.lock:
            for sid, s in list(self.sessions.items()):
                if s.exited is not None and now - s.exited > EXITED_TTL:
                    self.sessions.pop(sid, None)
                    s.close()

    def _save(self):
        rows = [{"id": s.id, "label": s.label, "cwd": s.cwd, "command": " ".join(s.argv), "pid": s.pid,
                 "created": s.created, "exited": s.exited} for s in list(self.sessions.values())]
        tmp = self.registry + ".tmp"
        try:
            with open(tmp, "w") as f:
                json.dump({"pid": os.getpid(), "sessions": rows}, f, indent=1)
            os.replace(tmp, self.registry)
        except OSError:
            pass

    # ── roofd's methods ──
    def call(self, method, params=None, timeout=None):
        p = params or {}
        fn = getattr(self, "m_" + (method or ""), None)
        if fn is None:
            raise StandaloneError("unknown method %s" % method)
        return fn(p)

    def m_hello(self, p):
        return {"proto": 1, "version": self.version, "backend": "standalone", "pid": os.getpid(),
                "sessions": sum(1 for s in self.sessions.values() if s.exited is None), "port": self.port}

    def m_list(self, p):
        self._prune()
        return {"proto": 1, "version": self.version, "backend": "standalone",
                "sessions": [s.info() for s in sorted(self.sessions.values(), key=lambda s: s.created)]}

    def m_create(self, p):
        sid = p.get("id") or "term-" + secrets.token_hex(4)
        if not ID_RE.match(sid):
            raise StandaloneError("bad id")
        if sid in self.sessions:
            return self.sessions[sid].info()   # idempotent, like roofd
        cwd = os.path.realpath(os.path.expanduser(p.get("cwd") or self.default_cwd))
        if not os.path.isdir(cwd):
            raise StandaloneError("no such folder: %s" % cwd)
        env = dict(p.get("env") or os.environ)
        env = {str(k): str(v) for k, v in env.items()}
        env["TERM"] = "xterm-256color"
        env.setdefault("COLORTERM", "truecolor")
        env["ROOF_SESSION"] = sid
        env["ROOF_PHONE_SESSION"] = sid   # LAB-2774: the shell hook does not re-enter a helper session
        shell = env.get("SHELL") or "/bin/zsh"
        argv = p.get("argv")
        if argv:
            if not isinstance(argv, list) or not all(isinstance(a, str) for a in argv):
                raise StandaloneError("argv must be a list of strings")
        elif p.get("command"):
            argv = [shell, "-l", "-c", str(p["command"])]
        else:
            argv = [shell, "-l"]
        agent = p.get("kind") or p.get("agent")
        if agent == "shell":
            agent = None
        if agent is None:
            words = [os.path.basename(a) for a in argv[:1]] + re.findall(r"[A-Za-z]+", " ".join(argv[1:])[:200])
            agent = next((w for w in words if w in AGENTS), None)
        label = (p.get("label") or p.get("name") or "").strip()[:80] or \
            "%s · %s" % (agent.capitalize() if agent else "Terminal", os.path.basename(cwd) or cwd)
        cols, rows = int(p.get("cols") or 80), int(p.get("rows") or 24)
        with self.lock:
            s = Session(self, sid, argv, cwd, env, label, agent, max(1, min(cols, 999)), max(1, min(rows, 999)),
                        (p.get("opening") or "") if agent else "")
            self.sessions[sid] = s
        self._save()
        return s.info()

    def m_info(self, p):
        return self._get(p.get("id")).info()

    def m_read(self, p):
        s = self._get(p.get("id"))
        n = max(0, min(int(p.get("lines") or 300), SCREEN_LINES))
        with s.lock:
            return {"id": s.id, "text": s.screen.read(n)}

    def m_input(self, p):
        s = self._get(p.get("id"))
        if p.get("data"):   # base64 bytes (roof-phone), else text
            import base64
            s.write(base64.b64decode(p["data"]))
        else:
            s.write((p.get("text") or "").encode())
        return {"ok": True}

    def m_seen(self, p):
        self._get(p.get("id"))
        return {"ok": True}

    def m_signal(self, p):
        self._get(p.get("id")).kill(int(p.get("signal") or 2))
        return {"ok": True}

    def m_close(self, p):
        s = self._get(p.get("id"))
        with self.lock:
            self.sessions.pop(s.id, None)
        s.close()
        self._save()
        return {"ok": True}

    # ── the control socket (for roof-phone) ──
    def start_control(self):
        """Listen on <base>/helper.sock (0600). A live helper already there keeps it: we run without one."""
        path = self.control_path
        if os.path.exists(path):
            probe = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
            probe.settimeout(1)
            try:
                probe.connect(path)
                probe.close()
                return False
            except OSError:
                probe.close()
                try:
                    os.unlink(path)
                except OSError:
                    pass
        ls = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        ls.bind(path)
        os.chmod(path, 0o600)
        ls.listen(16)
        self.control = ls
        threading.Thread(target=self._control_loop, args=(ls,), name="sa-control", daemon=True).start()
        return True

    def _control_loop(self, ls):
        ls.settimeout(1.0)
        while self.control is ls:
            try:
                c, _ = ls.accept()
            except socket.timeout:
                continue
            except OSError:
                return
            threading.Thread(target=self._control_one, args=(c,), daemon=True).start()

    def _control_one(self, c):
        c.settimeout(10)
        try:
            buf = b""
            while b"\n" not in buf:
                chunk = c.recv(65536)
                if not chunk:
                    return
                buf += chunk
                if len(buf) > 4 << 20:
                    return
            try:
                req = json.loads(buf.split(b"\n", 1)[0].decode("utf-8", "replace"))
                reply = self.call(req.get("method"), req.get("params") or {})
            except (StandaloneError, ValueError, TypeError, OSError) as e:
                reply = {"error": str(e)}
            c.sendall(json.dumps(reply).encode() + b"\n")
        except OSError:
            pass
        finally:
            c.close()

    def shutdown(self):
        for s in list(self.sessions.values()):
            s.close()
        if self.control is not None:
            ls, self.control = self.control, None
            try:
                ls.close()
                os.unlink(self.control_path)
            except OSError:
                pass
        self.sessions.clear()
        self._save()
        for f in os.listdir(self.sock_dir) if os.path.isdir(self.sock_dir) else []:
            if f.endswith(".sock"):
                try:
                    os.unlink(os.path.join(self.sock_dir, f))
                except OSError:
                    pass
        for d in (self.sock_dir, self.short if self.short != self.base else None):
            try:
                if d:
                    os.rmdir(d)
            except OSError:
                pass

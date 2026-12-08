"""roof-bridge · tmux sessions as phone sessions (LAB-2751, bridge 0.7.0).

Every session of the user's tmux server(s) is listed next to One Roof's and roof-phone's, with the id
`tmux:<server>:<session name>` (`tmux:<server>:~<n>` when the name has characters a URL path would mangle; n is
tmux's session number). roofd's control methods map onto tmux commands:

  list / info   `list-panes -a -F …` (one call per server, cached 2 s); the session's active pane is the one read
  read          `capture-pane -p -J -S -<n>`
  input         `send-keys -l` for text, `send-keys -H` for control bytes (Enter, Esc, Ctrl-C, …)
  signal        Ctrl-C through send-keys (other signals go to the pane's foreground process group)
  close         detach only: the bridge's own viewers end; the user's tmux session is never killed

The live view is a second tmux client on a pty, `tmux attach-session -t $n -f ignore-size`. Nothing is ever written
to that client's pty: the phone's keystrokes go through send-keys into the pane, so they never reach tmux's own key
bindings (no prefix key, no detaching or killing from the phone). (`read-only` is not used: with a read-only client
attached, tmux refuses send-keys from the command line with "client is read-only".) ignore-size: while the user has a
normal client attached, the phone never resizes the real window; with no other client attached tmux sizes the window
to the phone's client until the user attaches again. It speaks roofd's viewer frames over a socketpair, so
roof_bridge.terminal() pumps it like any other session.
LAB-2841 (`follow` viewers, iPhone 1.2+): the mirror client takes the WINDOW's size (polled every second) and tells
the phone (SIZE frames), which fits it to its screen; the phone's own size is never applied, even when it types:
tmux's ignore-size keeps the window at the size of the user's own client, so a tmux session always keeps the Mac's
size (tmux's `window-size latest` only ever sees the user's real clients).
Standard library only.
"""
import fcntl
import hashlib
import json
import os
import pty
import re
import signal
import socket
import struct
import subprocess
import termios
import threading
import time

import procs as _procs
import standalone as sa

SAFE_NAME = re.compile(r"^[A-Za-z0-9_.-]{1,60}$")
SERVER_RE = re.compile(r"^[A-Za-z0-9_.-]{1,40}$")
CACHE_S = 2.0
IDLE_AFTER = 3.0
SEP = "\x1f"
FIELDS = ["session_id", "session_name", "session_created", "session_attached", "window_active", "pane_active",
          "pane_id", "pane_pid", "pane_tty", "pane_current_path", "pane_current_command", "pane_title",
          "window_width", "window_height", "window_activity"]
HOSTNAMES = ("", socket.gethostname(), socket.gethostname().split(".")[0])   # tmux's default pane title
FORMAT = SEP.join("#{%s}" % f for f in FIELDS)


class TmuxError(Exception):
    pass


def session_key(name, sid_num):
    """The URL-safe last part of the id: the session's name, or ~<n> for an awkward name."""
    return name if SAFE_NAME.match(name or "") else "~%s" % sid_num


def parse_panes(text):
    """One row per session (its active window's active pane) from list-panes -a -F FORMAT."""
    out = {}
    for line in (text or "").splitlines():
        parts = line.split(SEP)
        if len(parts) != len(FIELDS):
            continue
        r = dict(zip(FIELDS, parts))
        if r["window_active"] != "1" or r["pane_active"] != "1":
            continue
        out[r["session_id"]] = r
    return list(out.values())


def split_input(data):
    """Bytes → [("l", text) | ("H", ["0d", …])]: printable text goes literally, control bytes by hex."""
    out = []
    text = data.decode("utf-8", "replace") if isinstance(data, bytes) else data
    buf = ""
    for ch in text:
        o = ord(ch)
        if o < 0x20 or o == 0x7F:
            if buf:
                out.append(("l", buf))
                buf = ""
            if out and out[-1][0] == "H":
                out[-1][1].append("%02x" % o)
            else:
                out.append(("H", ["%02x" % o]))
        else:
            buf += ch
    if buf:
        out.append(("l", buf))
    return out


class TmuxBackend:
    name = "tmux"
    source = "tmux"

    def __init__(self, servers=None, runner=None, procs=None, question_fn=None, tmux=None):
        self.servers = [s for s in (servers or ["default"]) if SERVER_RE.match(s)]
        self.runner = runner or _procs.run
        self.procs = procs or _procs.Procs(self.runner)
        self.question_fn = question_fn
        self.tmux = tmux or _procs.which("tmux")
        self._cache = (0.0, {})
        self._seen = {}        # id → (screen hash, when it last changed)
        self._viewers = {}     # id → [Mirror]
        self.lock = threading.Lock()

    # ── plumbing ──
    def available(self):
        return bool(self.tmux)

    def argv(self, server, *args):
        base = [self.tmux or "tmux"]
        if server != "default":
            base += ["-L", server]
        return base + list(args)

    def _tmux(self, server, *args, timeout=4):
        code, out, err = self.runner(self.argv(server, *args), timeout)
        if code != 0:
            raise TmuxError((err or out or "tmux failed").strip()[:300])
        return out

    def has(self, sid):
        return (sid or "").startswith("tmux:")

    def _rows(self, fresh=False):
        with self.lock:
            if not fresh and time.time() - self._cache[0] < CACHE_S:
                return self._cache[1]
        rows = {}
        if self.tmux:
            for server in self.servers:
                try:
                    out = self._tmux(server, "list-panes", "-a", "-F", FORMAT, timeout=3)
                except TmuxError:   # no server running, or it went away: no sessions from it
                    continue
                for r in parse_panes(out):
                    num = r["session_id"].lstrip("$")
                    sid = "tmux:%s:%s" % (server, session_key(r["session_name"], num))
                    r["server"] = server
                    rows[sid] = r
        with self.lock:
            self._cache = (time.time(), rows)
        return rows

    def _row(self, sid):
        r = self._rows().get(sid) or self._rows(fresh=True).get(sid)
        if r is None:
            raise TmuxError("no tmux session %s" % sid)
        return r

    # ── state ──
    def _screen(self, r, n):
        out = self._tmux(r["server"], "capture-pane", "-p", "-J", "-t", r["pane_id"], "-S", "-%d" % max(1, n))
        lines = out.split("\n")
        while lines and not lines[-1].strip():
            lines.pop()
        return "\n".join(lines[-n:]) + ("\n" if lines else "")

    def info_for(self, sid, r):
        now = time.time()
        agent, apid, astart = self.procs.agent_on_tty(r["pane_tty"])
        if agent is None and r["pane_current_command"] in _procs.AGENTS:
            agent = r["pane_current_command"]
        try:
            act = float(r["window_activity"] or 0)
        except ValueError:
            act = 0.0
        status, question = ("working" if now - act < IDLE_AFTER else "idle"), ""
        if agent:   # an agent: watch its screen for change and for a menu
            try:
                text = self._screen(r, 60)
            except TmuxError:
                text = ""
            h = hashlib.sha1(text.encode("utf-8", "replace")).hexdigest()
            prev = self._seen.get(sid)
            if prev is None or prev[0] != h:
                self._seen[sid] = (h, now if prev is not None else act)
            act = max(act, self._seen[sid][1])
            status = "working" if now - act < IDLE_AFTER else "idle"
            if status == "idle" and self.question_fn:
                try:
                    question = self.question_fn(text) or ""
                except Exception:
                    question = ""
                if question:
                    status = "blocked"
        cwd = (self.procs.cwd_of(apid) if apid else "") or r["pane_current_path"]
        try:
            created = float(r["session_created"])
        except ValueError:
            created = None
        try:
            cols, rows = int(r["window_width"]), int(r["window_height"])
        except ValueError:
            cols, rows = 80, 24
        return {
            "id": sid, "label": r["session_name"], "title": "" if r["pane_title"] in HOSTNAMES else r["pane_title"],
            "agent": agent, "kind": agent or "shell", "status": status, "ready": True, "question": question,
            "cwd": cwd, "pid": int(r["pane_pid"] or 0) or None, "attached": int(r["session_attached"] or 0) > 0,
            "viewers": len(self._viewers.get(sid, [])), "created": created, "agentStarted": astart, "active": act or None,
            "command": r["pane_current_command"], "cols": cols, "rows": rows, "backend": "tmux", "source": "tmux",
            "stream": True, "server": r["server"], "tty": r["pane_tty"], "target": r["session_id"],
        }

    # ── roofd's methods ──
    def call(self, method, params=None, timeout=None):
        p = params or {}
        fn = getattr(self, "m_" + (method or ""), None)
        if fn is None:
            raise TmuxError("unknown method %s" % method)
        return fn(p)

    def m_list(self, p):
        rows = self._rows()
        return {"sessions": [self.info_for(sid, r) for sid, r in sorted(rows.items(), key=lambda x: x[1]["session_created"])]}

    def m_info(self, p):
        sid = p.get("id")
        return self.info_for(sid, self._row(sid))

    def m_read(self, p):
        sid = p.get("id")
        n = max(0, min(int(p.get("lines") or 300), 2000))
        return {"id": sid, "text": self._screen(self._row(sid), n) if n else ""}

    def send(self, r, data):
        if not data:
            return
        args = []
        for kind, v in split_input(data):
            if args:
                args.append(";")
            if kind == "l":
                args += ["send-keys", "-t", r["pane_id"], "-l", "--", v]
            else:
                args += ["send-keys", "-t", r["pane_id"], "-H"] + v
        self._tmux(r["server"], *args)

    def m_input(self, p):
        r = self._row(p.get("id"))
        if p.get("data"):
            import base64
            self.send(r, base64.b64decode(p["data"]))
        else:
            self.send(r, p.get("text") or "")
        return {"ok": True}

    def m_seen(self, p):
        self._row(p.get("id"))
        return {"ok": True}

    def m_signal(self, p):
        r = self._row(p.get("id"))
        sig = int(p.get("signal") or 2)
        if sig == 2:
            self.send(r, "\x03")
        else:
            pg = self.procs.foreground_pgid(r["pane_tty"])
            if pg:
                try:
                    os.killpg(pg, sig)
                except OSError as e:
                    raise TmuxError("signal failed: %s" % e)
        return {"ok": True}

    def m_close(self, p):
        """Detach only: end the bridge's own viewers of this session; the tmux session keeps running."""
        sid = p.get("id")
        self._row(sid)
        for m in list(self._viewers.get(sid, [])):
            m.stop()
        return {"ok": True, "detached": True}

    def m_create(self, p):
        raise TmuxError("start tmux sessions in tmux; the phone lists them here")

    def m_hello(self, p):
        return {"backend": "tmux", "sessions": len(self._rows())}

    # ── the live view ──
    def open_viewer(self, sid):
        """One end of a socketpair speaking roofd's viewer frames, backed by a read-only tmux client on a pty."""
        r = self._row(sid)
        a, b = socket.socketpair()
        m = Mirror(self, sid, r, b)
        self._viewers.setdefault(sid, []).append(m)
        threading.Thread(target=m.serve, name="tmux-view-" + sid, daemon=True).start()
        return a


class Mirror:
    """An ignore-size tmux client on a pty (never typed into), its bytes framed like a roofd holder's for one viewer."""

    def __init__(self, backend, sid, row, sock):
        self.backend, self.sid, self.row, self.sock = backend, sid, row, sock
        self.pid = self.fd = self.proc = None
        self.exited = None
        self.done = threading.Event()
        self.wlock = threading.Lock()
        self.follow = False
        self.size = None

    def _send(self, data):
        try:
            with self.wlock:
                self.sock.sendall(data)
        except OSError:
            self.done.set()

    def _spawn(self, cols, rows):
        argv = self.backend.argv(self.row["server"], "attach-session", "-t", self.row["session_id"],
                                 "-f", "ignore-size")
        env = {k: v for k, v in os.environ.items() if k not in ("TMUX", "TMUX_PANE")}
        env["TERM"] = "xterm-256color"
        # Not pty.fork(): this runs in a thread of a threaded server, and a forked child that runs Python before its
        # exec can deadlock (and hold a concurrent subprocess's pipes open). Popen forks and execs in C.
        master, slave = pty.openpty()
        self.fd = master
        self._winsize(cols, rows)
        try:
            self.proc = subprocess.Popen(argv, stdin=slave, stdout=slave, stderr=slave, env=env, close_fds=True,
                                         start_new_session=True)
        finally:
            os.close(slave)
        self.pid = self.proc.pid

    def _winsize(self, cols, rows):
        try:
            fcntl.ioctl(self.fd, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, 0, 0))
        except OSError:
            pass
        if self.pid:   # the pty is not the client's controlling terminal: tell it about the new size ourselves
            try:
                os.kill(self.pid, signal.SIGWINCH)
            except OSError:
                pass

    def _window(self):
        """The size a client needs to show the whole window: its (cols, rows) plus tmux's status lines; None if
        unknown. (Our client is the only one when the user has none attached: tmux then sizes the window to it, so the
        status lines must be added or the window would lose a row.)"""
        try:
            out = self.backend._tmux(self.row["server"], "display", "-p", "-t", self.row["session_id"],
                                     "#{window_width} #{window_height} #{status}")
            w, h, st = (out.strip().split() + ["", "", ""])[:3]
            c, n = int(w), int(h)
        except (TmuxError, ValueError, TypeError, KeyError):
            return None
        n += 0 if st == "off" else int(st) if st.isdigit() else 1
        return (c, n) if 0 < c < 1000 and 0 < n < 1000 else None

    def _track(self):
        """LAB-2841: follow the window's size (the user resizing their own tmux client) and tell the phone."""
        while not self.done.wait(1.0):
            sz = self._window()
            if sz and sz != self.size:
                self.size = sz
                self._winsize(*sz)
                self._send(sa.jframe(sa.SIZE, {"cols": sz[0], "rows": sz[1], "yours": False}))

    def _pump(self):
        while not self.done.is_set():
            try:
                data = os.read(self.fd, 65536)
            except OSError:
                data = b""
            if not data:
                break
            self._send(sa.frame(sa.OUTPUT, data))
        code = None
        try:
            code = self.proc.wait()
        except (OSError, subprocess.SubprocessError):
            pass
        self.exited = time.time()
        if not self.done.is_set():
            self._send(sa.jframe(sa.EXIT, {"code": code, "signal": None, "reason": "detached"}))
        self.done.set()
        try:
            self.sock.shutdown(socket.SHUT_RDWR)
        except OSError:
            pass

    def stop(self):
        """Detach our client (SIGTERM to it): the user's session is untouched."""
        self.done.set()
        if self.pid:
            pid = self.pid
            try:
                os.kill(pid, signal.SIGTERM)
            except OSError:
                pass

            def escalate():   # a client stuck writing does not see SIGTERM: SIGKILL after 2 s (our client only)
                time.sleep(2)
                if self.exited is None:
                    try:
                        os.kill(pid, signal.SIGKILL)
                    except OSError:
                        pass
            threading.Thread(target=escalate, daemon=True).start()
        try:
            self.sock.shutdown(socket.SHUT_RDWR)
        except OSError:
            pass

    def serve(self):
        buf, started = b"", False
        self.sock.settimeout(15)
        try:
            while not self.done.is_set():
                c = self.sock.recv(65536)
                if not c:
                    break
                frames, buf = sa.read_frames(buf + c)
                for kind, payload in frames:
                    if not started:
                        if kind != sa.HELLO:
                            self._send(sa.jframe(sa.ERROR, {"code": "hello_first", "message": "send hello first"}))
                            return
                        try:
                            h = json.loads(payload or b"{}")
                        except ValueError:
                            h = {}
                        cols = max(1, min(int(h.get("cols") or 80), 999))
                        rows = max(1, min(int(h.get("rows") or 24), 999))
                        welcome = {"proto": 1, "id": self.sid, "primary": False, "backend": "tmux"}
                        self.follow = h.get("follow") is True
                        if self.follow:   # LAB-2841: the window's size, never the phone's
                            cols, rows = self._window() or (cols, rows)
                            self.size = (cols, rows)
                            welcome.update(cols=cols, rows=rows, follow=True, yours=False)
                        self._send(sa.jframe(sa.WELCOME, welcome))
                        self._send(sa.frame(sa.REDRAWN))   # tmux draws the whole screen itself on attach
                        self._spawn(cols, rows)
                        threading.Thread(target=self._pump, daemon=True).start()
                        if self.follow:
                            threading.Thread(target=self._track, daemon=True).start()
                        self.sock.settimeout(None)
                        started = True
                    elif kind == sa.INPUT:
                        try:
                            self.backend.send(self.row, payload)
                        except TmuxError:
                            pass
                    elif kind == sa.RESIZE and len(payload) >= 4:
                        cols, rows = struct.unpack("!HH", payload[:4])
                        if 0 < cols < 1000 and 0 < rows < 1000 and not self.follow:
                            self._winsize(cols, rows)   # our client only (ignore-size): the real window keeps its size
                    elif kind == sa.SIGNAL:
                        try:
                            self.backend.send(self.row, "\x03")
                        except TmuxError:
                            pass
                    elif kind == sa.DETACH:
                        return
        except (OSError, ValueError):
            pass
        finally:
            self.stop()
            try:
                self.sock.close()
            except OSError:
                pass
            if self.fd is not None:
                try:
                    os.close(self.fd)
                except OSError:
                    pass
            lst = self.backend._viewers.get(self.sid, [])
            if self in lst:
                lst.remove(self)

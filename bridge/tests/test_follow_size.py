"""LAB-2841 · the terminal size follows whoever is typing (owner's option A, bridge 0.10.1, iPhone 1.2).

Reading, attaching, scrolling and the keyboard on the phone never resize the session; the phone's typing takes the
size; the Mac's next keypress (or the phone leaving) gives it back. Against the built-in holder (standalone.py), a
fake older roofd (no `follow` in its welcome: the helper reads the size from the tty and does the rule itself), an
old phone (no `follow`: today's behaviour), and a private tmux server (the window keeps its size).
    python3 -m unittest discover -s bridge/tests"""
import base64
import json
import os
import queue
import shutil
import socket
import struct
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from unittest import mock

HERE = os.path.dirname(os.path.abspath(__file__))
BRIDGE = os.path.dirname(HERE)
sys.path.insert(0, BRIDGE)
import procs  # noqa: E402
import standalone as sa  # noqa: E402
import tmuxsrc  # noqa: E402
import roof_bridge as rb  # noqa: E402


def wait(pred, timeout=5.0):
    end = time.time() + timeout
    while time.time() < end:
        v = pred()
        if v:
            return v
        time.sleep(0.03)
    return pred()


class PhoneWS:
    """The phone's end of the live view: messages go in through a queue; what the helper sends is kept."""

    def __init__(self):
        self.q = queue.Queue()
        self.sent = []
        self.closed = False

    def send_json(self, o):
        self.sent.append(o)

    def send(self, b, text=False):
        self.sent.append(bytes(b))

    def close(self):
        self.closed = True

    def recv(self):
        m = self.q.get()
        return None if m is None else json.dumps(m)

    # the phone's messages
    def type(self, data, scroll=False):
        m = {"type": "input", "data": base64.b64encode(data).decode()}
        if scroll:
            m["scroll"] = True
        self.q.put(m)

    def resize(self, c, r):
        self.q.put({"type": "resize", "cols": c, "rows": r})

    def take(self):
        self.q.put({"type": "take"})

    def leave(self):
        self.q.put(None)

    def sizes(self):
        return [(m["cols"], m["rows"], m["yours"]) for m in self.sent if isinstance(m, dict) and m.get("type") == "size"]


def run_terminal(ws, sid, cols, rows, follow):
    t = threading.Thread(target=rb.terminal, args=(ws, sid, cols, rows), kwargs={"follow": follow}, daemon=True)
    t.start()
    return t


class Terminal:
    """A Mac terminal on the built-in holder (what roof-phone is): the primary client."""

    def __init__(self, path, cols, rows):
        self.s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.s.connect(path)
        self.s.sendall(sa.jframe(sa.HELLO, {"proto": 1, "cols": cols, "rows": rows, "redraw": True}))

    def send(self, kind, payload=b""):
        self.s.sendall(sa.frame(kind, payload))

    def close(self):
        self.s.close()


class BuiltInHolder(unittest.TestCase):
    """The holder knows the rule (standalone.py, same rule as roofd's Holder)."""

    def setUp(self):
        self.dir = tempfile.mkdtemp(prefix="rfol-")
        self.saved = (rb.STANDALONE, rb.CONTROL, rb.BACKEND_MODE, rb.TMUX, rb.TABS)
        rb.CONTROL = os.path.join(self.dir, "no-roofd.sock")
        rb.ROOFD._up[:] = [0.0, False]
        rb.BACKEND_MODE = "auto"
        rb.TMUX = rb.TABS = None
        self.eng = sa.Engine(self.dir, rb.VERSION, default_cwd=self.dir)
        rb.STANDALONE = rb.StandaloneBackend(self.eng)
        self.sid = rb.roofd("create", {"argv": ["/bin/sh", "-c", "cat"], "cwd": self.dir, "cols": 100, "rows": 30,
                                       "env": {"PATH": "/usr/bin:/bin", "HOME": self.dir}})["id"]
        self.mac = Terminal(self.eng.session_sock(self.sid), 100, 30)
        wait(lambda: self.eng.call("info", {"id": self.sid})["attached"])

    def tearDown(self):
        self.mac.close()
        self.eng.shutdown()
        rb.STANDALONE, rb.CONTROL, rb.BACKEND_MODE, rb.TMUX, rb.TABS = self.saved
        rb.ROOFD._up[:] = [0.0, False]
        shutil.rmtree(self.dir, ignore_errors=True)

    def size(self):
        i = self.eng.call("info", {"id": self.sid})
        return (i["cols"], i["rows"])

    def test_attach_scroll_and_keyboard_do_not_resize(self):
        ws = PhoneWS()
        t = run_terminal(ws, self.sid, 40, 20, follow=True)
        self.assertTrue(wait(lambda: ws.sizes()))
        self.assertEqual(ws.sizes()[0], (100, 30, False), "the phone is told the Mac's size")
        ws.resize(40, 12)                       # the keyboard came up
        ws.type(b"\x1b[A", scroll=True)         # a drag on the alternate screen
        ws.resize(40, 20)                       # the keyboard went away
        time.sleep(0.4)
        self.assertEqual(self.size(), (100, 30))
        self.assertEqual(ws.sizes(), [(100, 30, False)])
        ws.leave()
        t.join(5)
        self.assertEqual(self.size(), (100, 30))

    def test_phone_typing_takes_the_size_mac_keypress_gives_it_back(self):
        ws = PhoneWS()
        t = run_terminal(ws, self.sid, 40, 20, follow=True)
        self.assertTrue(wait(lambda: ws.sizes()))
        ws.resize(40, 12)                       # keyboard up: kept for when it types
        ws.type(b"x")
        self.assertTrue(wait(lambda: self.size() == (40, 12)), self.size())
        self.assertTrue(wait(lambda: (40, 12, True) in ws.sizes()))
        ws.resize(40, 20)                       # while it holds the size, its view changes go through
        self.assertTrue(wait(lambda: self.size() == (40, 20)), self.size())
        self.mac.send(sa.INPUT, b"\x1b[?62;22c")   # the Mac terminal answering a query is not a keypress
        time.sleep(0.3)
        self.assertEqual(self.size(), (40, 20))
        self.mac.send(sa.INPUT, b"y")           # the Mac types: its size comes back
        self.assertTrue(wait(lambda: self.size() == (100, 30)), self.size())
        self.assertTrue(wait(lambda: ws.sizes()[-1] == (100, 30, False)), ws.sizes())
        ws.type(b"z")                           # the phone types again: takes it again
        self.assertTrue(wait(lambda: self.size() == (40, 20)), self.size())
        ws.leave()
        t.join(5)
        self.assertTrue(wait(lambda: self.size() == (100, 30)), "the phone left: the Mac's size")

    def test_terminal_replies_never_move_the_size(self):
        """ONR-42/52: Antigravity asks `ESC [ ? u` after every resize; both terminals answer by themselves. Neither
        answer may move the size, or the two screens fight over it (the owner's flashing, 12-14)."""
        ws = PhoneWS()
        t = run_terminal(ws, self.sid, 40, 20, follow=True)
        self.assertTrue(wait(lambda: ws.sizes()))
        ws.type(b"\x1b[?0u")                     # the phone's SwiftTerm answering: not typing
        time.sleep(0.4)
        self.assertEqual(self.size(), (100, 30))
        ws.type(b"\x1b[I")                        # the phone's terminal reporting focus (Gemini asks): not typing
        time.sleep(0.4)
        self.assertEqual(self.size(), (100, 30))
        ws.type(b"x")                             # the phone types: takes it
        self.assertTrue(wait(lambda: self.size() == (40, 20)), self.size())
        self.mac.send(sa.INPUT, b"\x1b[?0u")      # the Mac's terminal answering: not a keypress
        time.sleep(0.4)
        self.assertEqual(self.size(), (40, 20))
        ws.leave()
        t.join(5)

    def test_phone_takes_the_size_without_typing(self):
        """0.17.1 · ONR-29: a session much wider than the phone: the phone takes its size on open, no keypress."""
        ws = PhoneWS()
        t = run_terminal(ws, self.sid, 40, 20, follow=True)
        self.assertTrue(wait(lambda: ws.sizes()))
        ws.take()
        self.assertTrue(wait(lambda: self.size() == (40, 20)), self.size())
        self.assertTrue(wait(lambda: (40, 20, True) in ws.sizes()), ws.sizes())
        self.mac.send(sa.INPUT, b"y")           # the Mac types: its size comes back
        self.assertTrue(wait(lambda: self.size() == (100, 30)), self.size())
        ws.leave()
        t.join(5)
        self.assertTrue(wait(lambda: self.size() == (100, 30)))

    def test_old_phone_keeps_todays_behaviour(self):
        """iPhone 1.1 (no follow): its size counts while no terminal is attached, as before 0.10.1."""
        self.mac.close()
        wait(lambda: not self.eng.call("info", {"id": self.sid})["attached"])
        ws = PhoneWS()
        t = run_terminal(ws, self.sid, 40, 20, follow=False)
        self.assertTrue(wait(lambda: self.size() == (40, 20)), self.size())
        self.assertEqual(ws.sizes(), [], "an old phone gets no size messages")
        ws.leave()
        t.join(5)


class FakeOldHolder:
    """roofd before LAB-2841: welcome without cols/rows/follow; applies any viewer resize; says nothing back."""

    def __init__(self):
        self.a, self.b = socket.socketpair()
        self.frames = []
        threading.Thread(target=self.serve, daemon=True).start()

    def serve(self):
        buf = b""
        while True:
            try:
                c = self.b.recv(65536)
            except OSError:
                return
            if not c:
                return
            fr, buf = sa.read_frames(buf + c)
            for kind, payload in fr:
                self.frames.append((kind, payload))
                if kind == sa.HELLO:
                    self.b.sendall(sa.jframe(sa.WELCOME, {"proto": 1, "id": "s", "pid": 4242, "primary": False}))
                    self.b.sendall(sa.frame(sa.REDRAW, b"screen") + sa.frame(sa.REDRAWN))

    def kinds(self):
        return [k for k, _ in self.frames]

    def resizes(self):
        return [struct.unpack("!HH", p[:4]) for k, p in self.frames if k == sa.RESIZE]

    def hello(self):
        return json.loads(self.frames[0][1])


class OlderRoofd(unittest.TestCase):
    """A new helper with an older roofd: the helper does the rule (the size from the session's tty)."""

    def attach(self, follow, tty=(120, 40)):
        self.h = FakeOldHolder()
        ws = PhoneWS()
        with mock.patch.object(rb, "open_viewer", return_value=self.h.a), mock.patch.object(rb, "tty_size", return_value=tty):
            t = run_terminal(ws, "s", 40, 20, follow)
            wait(lambda: any(isinstance(m, dict) and m.get("type") == "redrawn" for m in ws.sent))
        return ws, t

    def test_emulated_attach_scroll_type_detach(self):
        ws, t = self.attach(True)
        self.assertNotIn("cols", self.h.hello(), "an older holder would take a size in the hello at once")
        self.assertTrue(self.h.hello()["follow"])
        self.assertEqual(ws.sizes(), [(120, 40, False)])
        welcome = [i for i, m in enumerate(ws.sent) if isinstance(m, dict) and m.get("type") == "welcome"][0]
        self.assertLess(welcome, ws.sent.index(b"screen"))
        self.assertLess(ws.sent.index({"type": "size", "cols": 120, "rows": 40, "yours": False}), ws.sent.index(b"screen"),
                        "the size reaches the phone before the redraw")
        ws.resize(40, 12)
        ws.type(b"\x1b[B", scroll=True)
        time.sleep(0.3)
        self.assertEqual(self.h.resizes(), [], "keyboard and scroll leave the size alone")
        self.assertEqual(self.h.kinds()[-1], sa.INPUT)
        ws.type(b"hi")
        self.assertTrue(wait(lambda: self.h.kinds().count(sa.INPUT) == 2))
        self.assertEqual(self.h.resizes(), [(40, 12)])
        self.assertEqual(self.h.kinds()[-2:], [sa.RESIZE, sa.INPUT], "the size goes just before the typed bytes")
        self.assertEqual(ws.sizes()[-1], (40, 12, True))
        ws.type(b"more")
        ws.resize(40, 20)
        self.assertTrue(wait(lambda: self.h.resizes() == [(40, 12), (40, 20)]), self.h.resizes())
        ws.leave()
        t.join(5)
        self.assertTrue(wait(lambda: self.h.kinds()[-1] == sa.DETACH))

    def test_old_phone_gets_todays_behaviour(self):
        ws, t = self.attach(False)
        self.assertEqual((self.h.hello()["cols"], self.h.hello()["rows"]), (40, 20))
        self.assertNotIn("follow", self.h.hello())
        ws.resize(40, 12)
        self.assertTrue(wait(lambda: self.h.resizes() == [(40, 12)]))
        self.assertEqual(ws.sizes(), [])
        ws.leave()
        t.join(5)

    def test_unknown_size_falls_back_to_the_phones(self):
        ws, t = self.attach(True, tty=None)
        self.assertTrue(wait(lambda: self.h.resizes() == [(40, 20)]), "no size to fit: the phone's own, as before")
        self.assertEqual(ws.sizes(), [], "no size message: the phone stays as it was")
        ws.leave()
        t.join(5)


class FollowInput(unittest.TestCase):
    """ONR-52 review: Follow.input decides alone whether the phone's bytes take the size; every byte is forwarded.
    Frames to the holder are recorded in order: kind 3 = resize (the phone's size), kind 2 = input."""

    def setUp(self):
        self.frames = []
        self.f = rb.Follow((40, 20), lambda b: self.frames.append((b[0], bytes(b[5:]))), lambda m: None)
        self.f.welcome({"follow": True, "cols": 100, "rows": 30, "yours": False})

    def test_terminal_replies_forward_without_taking(self):
        for b in (b"\x1b[?0u", b"\x1b[?31u", b"\x1b[I", b"\x1b[O"):
            self.frames.clear()
            self.f.input(b)
            self.assertFalse(self.f.yours, b)
            self.assertEqual(self.f.taken, 0, b)
            self.assertEqual([p for k, p in self.frames if k == 2], [b], "forwarded as is")
            self.assertNotIn(3, [k for k, p in self.frames], "no resize")

    def test_scroll_never_takes(self):
        self.f.input(b"\x1b[<64;10;5M", scroll=True)
        self.f.input(b"a", scroll=True)
        self.assertEqual(self.f.taken, 0)
        self.assertNotIn(3, [k for k, p in self.frames])

    def test_a_kitty_keypress_takes_the_size_before_it_is_forwarded(self):
        self.f.input(b"\x1b[97;5u")
        self.assertTrue(self.f.yours)
        self.assertEqual(self.f.taken, 1)
        self.assertEqual(self.frames, [(3, struct.pack("!HH", 40, 20)), (2, b"\x1b[97;5u")],
                         "the phone's size first, then the key")


class Rules(unittest.TestCase):
    def test_keypress_vs_terminal_replies(self):
        for b in (b"a", b"\r", b"\x03", b"\x1b[A", b"\x1b[I", b"\x1b[<64;10;5M", b"\x1b", b"\x1b[97;5u", b"\x1b[13u"):
            self.assertTrue(sa.keypress(b), b)
        for b in (b"\x1b[O", b"\x1b[?62;22c", b"\x1b[>1;10;0c", b"\x1b[12;40R", b"\x1b[0n", b"\x1b]11;rgb:0/0/0\x1b\\",
                  b"\x1bP1$r0m\x1b\\", b"\x1b[?1049;2$y", b"\x1b[8;24;80t", b"\x1b[?0u", b"\x1b[?31u", b""):
            self.assertFalse(sa.keypress(b), b)

    def test_tty_size_of_a_real_session(self):
        d = tempfile.mkdtemp(prefix="rtty-")
        eng = sa.Engine(d, "t", default_cwd=d)
        try:
            info = eng.call("create", {"argv": ["/bin/sh", "-c", "sleep 20"], "cwd": d, "cols": 77, "rows": 21,
                                       "env": {"PATH": "/usr/bin:/bin"}})
            self.assertTrue(wait(lambda: rb.tty_size(info["pid"]) == (77, 21)), rb.tty_size(info["pid"]))
            self.assertIsNone(rb.tty_size(999999))
        finally:
            eng.shutdown()
            shutil.rmtree(d, ignore_errors=True)


TMUX_BIN = procs.which("tmux")


@unittest.skipUnless(TMUX_BIN, "tmux is not installed")
class TmuxFollow(unittest.TestCase):
    """A private tmux server: a follow viewer mirrors the window's size and never changes it, typing or not."""

    def setUp(self):
        self.server = "roofphone-follow-%d" % os.getpid()
        self.env = {"PATH": "/usr/bin:/bin", "HOME": tempfile.gettempdir(), "TERM": "xterm-256color", "PS1": "$ "}
        subprocess.run([TMUX_BIN, "-L", self.server, "-f", "/dev/null", "new-session", "-d", "-s", "demo", "-x", "100",
                        "-y", "30", "/bin/sh"], env=self.env, check=True, timeout=10)
        sock = os.path.join(os.environ.get("TMUX_TMPDIR") or "/tmp", "tmux-%d" % os.getuid(), self.server)
        self.addCleanup(lambda: os.path.exists(sock) and os.unlink(sock))
        self.addCleanup(subprocess.run, [TMUX_BIN, "-L", self.server, "kill-server"], capture_output=True, timeout=10)
        self.b = tmuxsrc.TmuxBackend([self.server], tmux=TMUX_BIN)
        self.sid = "tmux:%s:demo" % self.server

    def window(self):
        return subprocess.run([TMUX_BIN, "-L", self.server, "display", "-p", "-t", "demo",
                               "#{window_width}x#{window_height}"], capture_output=True, text=True, timeout=10).stdout.strip()

    def test_mirror_takes_the_window_size(self):
        v = self.b.open_viewer(self.sid)
        v.settimeout(5)
        v.sendall(sa.jframe(sa.HELLO, {"proto": 1, "role": "viewer", "follow": True}))
        buf, got = b"", []
        end = time.time() + 5
        while time.time() < end and not any(k == sa.WELCOME for k, _ in got):
            fr, buf = sa.read_frames(buf + v.recv(65536))
            got += fr
        w = json.loads([p for k, p in got if k == sa.WELCOME][0])
        self.assertEqual((w["cols"], w["rows"], w["follow"]), (100, 31, True))   # the window plus its status line
        v.sendall(sa.frame(sa.RESIZE, struct.pack("!HH", 40, 12)) + sa.frame(sa.INPUT, b"echo typed\r"))
        time.sleep(0.5)
        self.assertEqual(self.window(), "100x30", "the phone's size never reaches a tmux window")
        v.sendall(sa.frame(sa.DETACH))
        v.close()


if __name__ == "__main__":
    unittest.main()

"""LAB-2749 / LAB-2750 · the built-in backend and roof-phone (no network, no roofd):
python3 -m unittest discover -s bridge/tests"""
import contextlib
import importlib.machinery
import io
import importlib.util
import json
import os
import shutil
import signal
import socket
import struct
import sys
import tempfile
import time
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
BRIDGE = os.path.dirname(HERE)
sys.path.insert(0, BRIDGE)
import standalone as sa  # noqa: E402
import roof_bridge as rb  # noqa: E402


def load_cli():
    loader = importlib.machinery.SourceFileLoader("roof_phone", os.path.join(BRIDGE, "roof-phone"))
    spec = importlib.util.spec_from_loader("roof_phone", loader)
    mod = importlib.util.module_from_spec(spec)
    loader.exec_module(mod)
    return mod


def wait(pred, timeout=5.0):
    end = time.time() + timeout
    while time.time() < end:
        v = pred()
        if v:
            return v
        time.sleep(0.05)
    return pred()


class Viewer:
    """A raw viewer-socket client (what roof_bridge.terminal and roof-phone speak)."""

    def __init__(self, path, role="viewer", cols=80, rows=24):
        self.s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.s.settimeout(5)
        self.s.connect(path)
        self.s.sendall(sa.jframe(sa.HELLO, {"proto": 1, "cols": cols, "rows": rows, "role": role, "redraw": True}))
        self.buf, self.frames = b"", []

    def pump(self, until, timeout=5.0):
        end = time.time() + timeout
        while time.time() < end and not until(self.frames):
            try:
                c = self.s.recv(65536)
            except socket.timeout:
                break
            if not c:
                break
            fr, self.buf = sa.read_frames(self.buf + c)
            self.frames += fr
        return self.frames

    def output(self):
        return b"".join(p for k, p in self.frames if k in (sa.REDRAW, sa.OUTPUT))

    def close(self):
        self.s.close()


class EngineTests(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.mkdtemp(prefix="rsa-")
        self.eng = sa.Engine(self.dir, "test", question_fn=rb._question_line, default_cwd=self.dir)

    def tearDown(self):
        self.eng.shutdown()
        shutil.rmtree(self.dir, ignore_errors=True)

    def make(self, cmd="echo hi; cat", **kw):
        p = dict(argv=["/bin/sh", "-c", cmd], cwd=self.dir, env={"PATH": "/usr/bin:/bin", "HOME": self.dir}, **kw)
        return self.eng.call("create", p)

    def text(self, sid, n=50):
        return self.eng.call("read", {"id": sid, "lines": n})["text"]

    def test_create_read_input_list_close(self):
        info = self.make(label="cat test")
        sid = info["id"]
        self.assertTrue(sid.startswith("term-"))
        self.assertEqual(info["label"], "cat test")
        self.assertEqual(info["backend"], "standalone")
        self.assertIn(info["status"], ("working", "idle"))
        self.assertNotIn("exited", info)
        self.assertTrue(wait(lambda: "hi" in self.text(sid)))
        self.eng.call("input", {"id": sid, "text": "ping-123\r"})
        self.assertTrue(wait(lambda: self.text(sid).count("ping-123") >= 2))   # the tty echo and cat's copy
        rows = self.eng.call("list")["sessions"]
        self.assertEqual([r["id"] for r in rows], [sid])
        s = rb.summary(rows[0])   # the phone's shape
        self.assertEqual((s["id"], s["exited"], s["fromPhone"]), (sid, False, False))
        self.assertEqual(self.eng.call("hello")["sessions"], 1)
        self.eng.call("close", {"id": sid})
        self.assertEqual(self.eng.call("list")["sessions"], [])
        with self.assertRaises(sa.StandaloneError):
            self.eng.call("info", {"id": sid})

    def test_exit_status_and_idempotent_create(self):
        info = self.make("echo bye; exit 3", id="phone-abc12345")
        again = self.eng.call("create", {"id": "phone-abc12345", "argv": ["/bin/sh"]})
        self.assertEqual(again["pid"], info["pid"])
        done = wait(lambda: self.eng.call("info", {"id": "phone-abc12345"}).get("exited"))
        self.assertTrue(done)
        i = self.eng.call("info", {"id": "phone-abc12345"})
        self.assertEqual(i["code"], 3)
        self.assertEqual(i["status"], "unknown")
        s = rb.summary(i)
        self.assertTrue(s["exited"] and s["fromPhone"])
        self.assertEqual(s["status"], "exited")
        with self.assertRaises(sa.StandaloneError):
            self.eng.call("input", {"id": "phone-abc12345", "text": "x"})

    def test_signal_interrupts(self):
        info = self.make("trap 'echo got-int; exit 7' INT; echo ready; while :; do sleep 0.1; done")
        sid = info["id"]
        self.assertTrue(wait(lambda: "ready" in self.text(sid)))
        self.eng.call("signal", {"id": sid, "signal": signal.SIGINT})
        self.assertTrue(wait(lambda: self.eng.call("info", {"id": sid}).get("exited")))
        self.assertIn("got-int", self.text(sid))
        self.assertEqual(self.eng.call("info", {"id": sid})["code"], 7)

    def test_idle_and_question(self):
        old = sa.IDLE_AFTER
        sa.IDLE_AFTER = 0.3
        try:
            sid = self.make("printf 'Run the tests?\\n> 1. Yes\\n  2. No\\n'; cat", kind="claude")["id"]
            st = wait(lambda: self.eng.call("info", {"id": sid})["status"] == "blocked")
            self.assertTrue(st)
            self.assertEqual(self.eng.call("info", {"id": sid})["question"], "Run the tests?")
            sid2 = self.make("echo plain; cat")["id"]   # a shell: never blocked
            self.assertTrue(wait(lambda: self.eng.call("info", {"id": sid2})["status"] == "idle"))
        finally:
            sa.IDLE_AFTER = old

    def test_stream_replay_live_resize_and_exit(self):
        sid = self.make("echo first-line; cat")["id"]
        self.assertTrue(wait(lambda: "first-line" in self.text(sid)))
        v = Viewer(self.eng.session_sock(sid), role="viewer", cols=50, rows=20)
        v.pump(lambda fr: any(k == sa.REDRAWN for k, _ in fr))
        kinds = [k for k, _ in v.frames]
        self.assertEqual(kinds[0], sa.WELCOME)
        self.assertEqual(json.loads(v.frames[0][1])["primary"], False)
        self.assertIn(b"first-line", v.output())   # the ring replayed
        self.assertEqual(self.eng.call("info", {"id": sid})["cols"], 50)   # no terminal attached: the phone's size
        t = Viewer(self.eng.session_sock(sid), role="primary", cols=100, rows=30)
        t.pump(lambda fr: any(k == sa.REDRAWN for k, _ in fr))
        self.assertTrue(wait(lambda: self.eng.call("info", {"id": sid})["cols"] == 100))
        self.assertTrue(self.eng.call("info", {"id": sid})["attached"])
        v.s.sendall(sa.frame(sa.RESIZE, struct.pack("!HH", 40, 10)))   # the phone resizing: the terminal wins
        time.sleep(0.2)
        self.assertEqual(self.eng.call("info", {"id": sid})["cols"], 100)
        t.s.sendall(sa.frame(sa.INPUT, b"live-bytes\r"))
        v.pump(lambda fr: b"live-bytes" in b"".join(p for k, p in fr if k == sa.OUTPUT))
        self.assertIn(b"live-bytes", b"".join(p for k, p in v.frames if k == sa.OUTPUT))   # fanned out to both
        t.s.sendall(sa.frame(sa.DETACH))
        t.close()
        self.assertTrue(wait(lambda: self.eng.call("info", {"id": sid})["cols"] == 40))   # the phone's size again
        self.eng.call("input", {"id": sid, "text": "\x04"})   # EOF: cat exits
        v.pump(lambda fr: any(k == sa.EXIT for k, _ in fr))
        ex = [json.loads(p) for k, p in v.frames if k == sa.EXIT]
        self.assertEqual(ex[0]["code"], 0)
        v.close()

    def test_control_socket(self):
        self.assertTrue(self.eng.start_control())
        path = sa.helper_sock(self.dir)
        self.assertEqual(oct(os.stat(path).st_mode & 0o777), "0o600")
        self.assertEqual(sa.call("hello", path=path)["backend"], "standalone")
        info = sa.call("create", {"argv": ["/bin/sh", "-c", "echo via-socket; cat"], "cwd": self.dir}, path=path)
        self.assertTrue(wait(lambda: "via-socket" in sa.call("read", {"id": info["id"]}, path=path)["text"]))
        with self.assertRaises(sa.StandaloneError):
            sa.call("info", {"id": "nope"}, path=path)
        other = sa.Engine(self.dir + "-2", "t2")   # a second helper on the same path does not steal it
        try:
            other.control_path = path
            self.assertFalse(other.start_control())
        finally:
            other.shutdown()
            shutil.rmtree(self.dir + "-2", ignore_errors=True)

    def test_registry_file(self):
        sid = self.make()["id"]
        with open(os.path.join(self.dir, "standalone-sessions.json")) as f:
            reg = json.load(f)
        self.assertEqual([r["id"] for r in reg["sessions"]], [sid])

    def test_command_string_and_agent_guess(self):
        info = self.eng.call("create", {"command": "echo from-command", "cwd": self.dir,
                                        "env": {"SHELL": "/bin/sh", "PATH": "/usr/bin:/bin"}})
        self.assertEqual(info["argv"], ["/bin/sh", "-l", "-c", "echo from-command"])
        self.assertTrue(wait(lambda: "from-command" in self.text(info["id"])))
        self.assertEqual(self.eng.call("create", {"argv": ["/bin/sh", "-c", "claude --x || cat"],
                                                  "cwd": self.dir})["agent"], "claude")
        with self.assertRaises(sa.StandaloneError):
            self.eng.call("create", {"argv": ["/bin/sh"], "cwd": os.path.join(self.dir, "missing")})


class ScreenTests(unittest.TestCase):
    def test_strips_escapes_and_overwrites(self):
        sc = sa.Screen()
        sc.feed(b"\x1b]0;my title\x07\x1b[1;32mgreen\x1b[0m text\r\n")
        sc.feed(b"progress 10%\rprogress 99%\r\nab\x08c\n")
        sc.feed(b"split \x1b[3")   # an escape cut by the chunk boundary
        sc.feed(b"1mred\x1b[0m\n")
        self.assertEqual(sc.title, "my title")
        self.assertEqual(sc.read(10), "green text\nprogress 99%\nac\nsplit red\n")
        self.assertEqual(sc.read(1), "split red\n")

    def test_utf8_split(self):
        sc = sa.Screen()
        b = "héllo ❯\n".encode()
        sc.feed(b[:2])
        sc.feed(b[2:])
        self.assertEqual(sc.read(5), "héllo ❯\n")


class BridgeRouting(unittest.TestCase):
    """roof_bridge.roofd() answers from the built-in backend when roofd is absent."""

    def setUp(self):
        self.dir = tempfile.mkdtemp(prefix="rsb-")
        self.saved = (rb.STANDALONE, rb.CONTROL, rb.BACKEND_MODE)
        rb.CONTROL = os.path.join(self.dir, "no-roofd.sock")
        rb.ROOFD._up[:] = [0.0, False]
        rb.STANDALONE = rb.StandaloneBackend(sa.Engine(self.dir, rb.VERSION, default_cwd=self.dir))

    def tearDown(self):
        rb.STANDALONE.engine.shutdown()
        rb.STANDALONE, rb.CONTROL, rb.BACKEND_MODE = self.saved
        rb.ROOFD._up[:] = [0.0, False]
        shutil.rmtree(self.dir, ignore_errors=True)

    def test_auto_falls_back(self):
        rb.BACKEND_MODE = "auto"
        self.assertEqual(rb.backend(), "standalone")
        self.assertEqual(rb.roofd("hello")["backend"], "standalone")
        info = rb.roofd("create", {"id": "phone-0000aaaa", "argv": ["/bin/sh", "-c", "echo routed; cat"],
                                   "cwd": self.dir, "kind": "shell"})
        self.assertEqual(rb.session_sock(info["id"]), rb.STANDALONE.session_sock(info["id"]))
        self.assertTrue(wait(lambda: "routed" in rb.roofd("read", {"id": "phone-0000aaaa"})["text"]))
        with self.assertRaises(rb.RoofdError):
            rb.roofd("info", {"id": "phone-ffffffff"})

    def test_roofd_present_merges_and_routes(self):
        """roofd up: its sessions plus roof-phone's in `list`; per-id calls go to the backend that owns the id."""
        import threading
        path = sa.helper_sock(self.dir + "-fake")   # a short socket path for the fake roofd
        os.makedirs(os.path.dirname(path), exist_ok=True)
        srv = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        srv.bind(path)
        srv.listen(8)
        seen = []

        def serve():
            while True:
                try:
                    c, _ = srv.accept()
                except OSError:
                    return
                raw = c.recv(65536)
                if not raw:   # the up() probe: connect and go
                    c.close()
                    continue
                req = json.loads(raw.split(b"\n")[0])
                seen.append(req["method"])
                reply = {"list": {"sessions": [{"id": "mac-1", "status": "idle"}]}, "hello": {"version": "9.9"}}
                c.sendall(json.dumps(reply.get(req["method"], {"id": "mac-1"})).encode() + b"\n")
                c.close()
        threading.Thread(target=serve, daemon=True).start()
        try:
            rb.CONTROL = path
            rb.ROOFD._up[:] = [0.0, False]
            rb.BACKEND_MODE = "auto"
            self.assertEqual(rb.backend(), "roofd")
            sid = rb.STANDALONE.call("create", {"argv": ["/bin/sh", "-c", "cat"], "cwd": self.dir})["id"]
            ids = [x["id"] for x in rb.roofd("list")["sessions"]]
            self.assertEqual(ids, ["mac-1", sid])
            self.assertEqual(rb.roofd("info", {"id": sid})["backend"], "standalone")
            self.assertEqual(rb.roofd("info", {"id": "mac-1"}), {"id": "mac-1"})
            self.assertEqual(rb.roofd("hello")["version"], "9.9")
            self.assertEqual(rb.session_sock("mac-1"), os.path.join(rb.ROOFD_DIR, "mac-1.sock"))
            self.assertEqual(seen.count("info"), 1)   # the standalone id never reached roofd
        finally:
            srv.close()
            shutil.rmtree(os.path.dirname(path), ignore_errors=True)
            shutil.rmtree(self.dir + "-fake", ignore_errors=True)

    def test_forced_roofd_mode(self):
        rb.BACKEND_MODE = "roofd"
        self.assertEqual(rb.backend(), "roofd")

    def test_resolve_cwd_without_projects(self):
        saved = (rb.PROJECTS, rb.HOME)
        try:
            rb.PROJECTS, rb.HOME = os.path.join(self.dir, "Projects"), self.dir
            self.assertEqual(rb.projects(), [{"path": "~", "name": "Home"}])
            self.assertEqual(rb.resolve_cwd(self.dir), os.path.realpath(self.dir))
            with self.assertRaises(rb.RoofdError):
                rb.resolve_cwd("/")
        finally:
            rb.PROJECTS, rb.HOME = saved


class CliTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.cli = load_cli()

    def test_parse_run(self):
        ns = self.cli.parse_args(["run", "--name", "N", "--cwd", "/tmp", "claude", "--resume", "-n"])
        self.assertEqual((ns.cmd, ns.name, ns.cwd, ns.command), ("run", "N", "/tmp", ["claude", "--resume", "-n"]))
        ns = self.cli.parse_args(["run", "--", "ls", "-la"])
        self.assertEqual(ns.command, ["ls", "-la"])
        self.assertEqual(self.cli.parse_args(["run"]).command, [])

    def test_parse_other(self):
        self.assertEqual(self.cli.parse_args(["attach"]).id, "")
        self.assertEqual(self.cli.parse_args(["attach", "term-1"]).id, "term-1")
        self.assertEqual(self.cli.parse_args(["ls"]).cmd, "ls")
        self.assertEqual(self.cli.parse_args(["status"]).cmd, "status")
        self.assertTrue(self.cli.parse_args(["uninstall", "--all"]).all)
        self.assertEqual(self.cli.parse_args(["pair", "--port", "3976", "--no-qr"]).port, 3976)
        with self.assertRaises(SystemExit), contextlib.redirect_stderr(io.StringIO()):
            self.cli.parse_args([])

    def test_run_params(self):
        env = {"SHELL": "/bin/zsh", "PATH": "/bin"}
        p = self.cli.run_params(self.cli.parse_args(["run", "claude"]), env=env, cwd="/w", size=(120, 40))
        self.assertEqual((p["argv"], p["cwd"], p["cols"], p["rows"], p["label"]), (["claude"], "/w", 120, 40, ""))
        p = self.cli.run_params(self.cli.parse_args(["run"]), env=env, cwd="/w")
        self.assertEqual(p["argv"], ["/bin/zsh", "-l"])
        p = self.cli.run_params(self.cli.parse_args(["run", "claude --resume"]), env=env, cwd="/w")
        self.assertEqual(p["argv"], ["/bin/zsh", "-l", "-c", "claude --resume"])

    def test_detach_filter(self):
        f = self.cli.DetachFilter()
        self.assertEqual(f.feed(b"ab"), (b"ab", False))
        self.assertEqual(f.feed(b"x\x1c"), (b"x", False))
        self.assertEqual(f.feed(b"d"), (b"", True))
        f = self.cli.DetachFilter()
        self.assertEqual(f.feed(b"\x1c\x1c"), (b"\x1c", False))
        self.assertEqual(f.feed(b"\x1cq"), (b"\x1cq", False))

    def test_pick_recent_and_pair_link(self):
        rows = [{"id": "a", "created": 1}, {"id": "b", "created": 3, "exited": 5}, {"id": "c", "created": 2}]
        self.assertEqual(self.cli.pick_recent(rows)["id"], "c")
        self.assertEqual(self.cli.pick_recent([{"id": "b", "created": 3, "exited": 5}])["id"], "b")
        self.assertIsNone(self.cli.pick_recent([]))
        link = self.cli.pair_link(["mac.local:3972", "10.0.0.2:3972"], "FAKE-token/1", "My Mac")
        self.assertEqual(link, "oneroof://pair?hosts=mac.local%3A3972%2C10.0.0.2%3A3972&token=FAKE-token%2F1&name=My%20Mac")

    def test_uninstall_plan(self):
        label, files, dirs = self.cli.uninstall_plan("/H")
        self.assertEqual(label, "io.github.gaurav8936.oneroof.bridge")
        self.assertIn("/H/.local/bin/roof-phone", files)
        self.assertNotIn("/H/.config/oneroof/bridge-token", files)
        self.assertEqual(dirs, [])
        _, files, dirs = self.cli.uninstall_plan("/H", all_=True)
        self.assertIn("/H/.config/oneroof/bridge-token", files)
        self.assertEqual(dirs, ["/H/Library/Application Support/One Roof/bridge"])


if __name__ == "__main__":
    unittest.main()

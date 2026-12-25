"""LAB-2751 / LAB-2773 / LAB-2774 / LAB-2775 / LAB-2752 · bridge 0.7.0, any terminal: tmux, Terminal.app and iTerm2
tabs, the shell hook, source badges and transcripts without One Roof. Fakes for tmux/osascript/ps; one real-tmux test
on a private socket (skipped without tmux). Never touches the user's own tmux server or terminal tabs.
    python3 -m unittest discover -s bridge/tests"""
import base64
import importlib.machinery
import importlib.util
import json
import os
import shutil
import socket
import subprocess
import sys
import tempfile
import time
import unittest
from unittest import mock

HERE = os.path.dirname(os.path.abspath(__file__))
BRIDGE = os.path.dirname(HERE)
sys.path.insert(0, BRIDGE)
import procs  # noqa: E402
import standalone as sa  # noqa: E402
import tabs  # noqa: E402
import tmuxsrc  # noqa: E402
import roof_bridge as rb  # noqa: E402


def wait(pred, timeout=5.0):
    end = time.time() + timeout
    while time.time() < end:
        v = pred()
        if v:
            return v
        time.sleep(0.05)
    return pred()


PS_OUT = """  101     1   101 Ss   ttys003    01:00:00 -zsh
  202   101   202 S+   ttys003       05:00 claude --resume
  203   202   202 S+   ttys003       04:59 /opt/homebrew/bin/node /x/mcp-server.js
  301     1   301 Ss   ttys004    00:10 /bin/zsh -l
  302   301   302 S+   ttys004    00:05 node /opt/homebrew/bin/codex
  401     1   401 Ss   ttys005    02-03:04:05 -bash
  402   401   402 S+   ttys005    00:01 tmux attach
"""


class FakeRunner:
    """Answers argv by the first matching rule; records every call."""

    def __init__(self, rules=None):
        self.rules = list(rules or [])
        self.calls = []

    def add(self, pred, reply):
        self.rules.insert(0, (pred, reply))

    def __call__(self, argv, timeout=None):
        self.calls.append(list(argv))
        for pred, reply in self.rules:
            if pred(argv):
                return reply(argv) if callable(reply) else reply
        return (1, "", "no rule")


def ps_rule(out=PS_OUT):
    return (lambda a: a[0] == "ps", (0, out, ""))


def lsof_rule(cwd="/Users/someone/Projects/app"):
    return (lambda a: a[0] == "lsof", (0, "p202\nfcwd\nn%s\n" % cwd, ""))


class ProcsTests(unittest.TestCase):
    def test_parsing(self):
        self.assertEqual(procs.parse_etime("05:00"), 300)
        self.assertEqual(procs.parse_etime("01:00:00"), 3600)
        self.assertEqual(procs.parse_etime("02-03:04:05"), ((2 * 24 + 3) * 60 + 4) * 60 + 5)
        self.assertIsNone(procs.parse_etime("?"))
        self.assertEqual(procs.proc_name("-zsh"), "zsh")
        self.assertEqual(procs.proc_name("claude --resume"), "claude")
        self.assertEqual(procs.proc_name("node /opt/homebrew/bin/codex"), "codex")
        self.assertEqual(procs.proc_name("node /x/mcp-server.js"), "node")
        self.assertEqual(procs.norm_tty("/dev/ttys003"), "s003")
        self.assertEqual(procs.norm_tty("ttys003"), "s003")
        self.assertEqual(procs.norm_tty("??"), "")

    def test_agent_shell_foreground_cwd(self):
        p = procs.Procs(FakeRunner([ps_rule(), lsof_rule()]))
        agent, pid, started = p.agent_on_tty("/dev/ttys003")
        self.assertEqual((agent, pid), ("claude", 202))
        self.assertAlmostEqual(started, time.time() - 300, delta=5)
        self.assertEqual(p.agent_on_tty("ttys004")[:2], ("codex", 302))
        self.assertEqual(p.agent_on_tty("ttys005")[0], None)
        self.assertEqual(p.shell_on_tty("ttys003")["pid"], 101)
        self.assertEqual(p.foreground_pgid("ttys003"), 202)
        self.assertEqual(p.agent_under(101)[:2], ("claude", 202))
        self.assertEqual(p.cwd_of(202), "/Users/someone/Projects/app")

    def test_cached(self):
        r = FakeRunner([ps_rule()])
        p = procs.Procs(r)
        p.on_tty("s003")
        p.on_tty("s004")
        self.assertEqual(sum(1 for c in r.calls if c[0] == "ps"), 1)


def tmux_line(**kw):
    row = {"session_id": "$1", "session_name": "work", "session_created": "1700000000", "session_attached": "1",
           "window_active": "1", "pane_active": "1", "pane_id": "%3", "pane_pid": "101", "pane_tty": "/dev/ttys003",
           "pane_current_path": "/Users/someone/Projects/app", "pane_current_command": "claude", "pane_title": "✳ Fix",
           "window_width": "120", "window_height": "40", "window_activity": "1700000000"}
    row.update(kw)
    return tmuxsrc.SEP.join(row[f] for f in tmuxsrc.FIELDS)


class TmuxTests(unittest.TestCase):
    def backend(self, screen="$ ", panes=None):
        lines = panes if panes is not None else [
            tmux_line(),
            tmux_line(pane_active="0", pane_id="%4"),   # not the active pane: skipped
            tmux_line(session_id="$2", session_name="odd name!", pane_id="%7", pane_tty="/dev/ttys009",
                      pane_current_command="zsh", session_attached="0"),
        ]
        r = FakeRunner([ps_rule(), lsof_rule()])
        r.add(lambda a: "list-panes" in a, (0, "\n".join(lines) + "\n", ""))
        r.add(lambda a: "capture-pane" in a, lambda a: (0, screen, ""))
        r.add(lambda a: "send-keys" in a or "attach-session" in a, (0, "", ""))
        b = tmuxsrc.TmuxBackend(["default", "roofphone-test", "bad/name"], runner=r, procs=procs.Procs(r),
                                question_fn=rb._question_line, tmux="/opt/homebrew/bin/tmux")
        return b, r

    def test_helpers(self):
        self.assertEqual(tmuxsrc.session_key("work", "1"), "work")
        self.assertEqual(tmuxsrc.session_key("odd name!", "2"), "~2")
        self.assertEqual(tmuxsrc.split_input(b"ls -la\r"), [("l", "ls -la"), ("H", ["0d"])])
        self.assertEqual(tmuxsrc.split_input("\x1b[A"), [("H", ["1b"]), ("l", "[A")])
        self.assertEqual(tmuxsrc.split_input("\x03\x03"), [("H", ["03", "03"])])
        self.assertEqual(len(tmuxsrc.parse_panes(tmux_line() + "\n" + tmux_line(window_active="0"))), 1)

    def test_list_and_info(self):
        b, r = self.backend()
        self.assertEqual(b.servers, ["default", "roofphone-test"])   # a bad server name is dropped
        rows = b.call("list")["sessions"]
        ids = sorted(x["id"] for x in rows)
        # both servers answer the same fake: four ids, none with a space
        self.assertEqual(ids, ["tmux:default:work", "tmux:default:~2", "tmux:roofphone-test:work",
                               "tmux:roofphone-test:~2"])
        self.assertTrue(all(rb.ID_RE.match(i) for i in ids))
        info = b.call("info", {"id": "tmux:default:work"})
        self.assertEqual((info["agent"], info["source"], info["stream"], info["backend"]), ("claude", "tmux", True, "tmux"))
        self.assertEqual(info["cwd"], "/Users/someone/Projects/app")
        self.assertEqual(info["title"], "✳ Fix")
        self.assertTrue(info["attached"])
        self.assertIsNotNone(info["agentStarted"])
        shell = b.call("info", {"id": "tmux:default:~2"})
        self.assertIsNone(shell["agent"])
        self.assertEqual(shell["status"], "idle")   # window_activity long ago
        self.assertIn(["/opt/homebrew/bin/tmux", "-L", "roofphone-test"], [c[:3] for c in r.calls])
        with self.assertRaises(tmuxsrc.TmuxError):
            b.call("info", {"id": "tmux:default:gone"})

    def test_blocked_and_read(self):
        menu = "Do you want to proceed?\n❯ 1. Yes\n  2. No, and tell Claude what to do differently\n\nEsc to cancel\n"
        b, r = self.backend(screen=menu)
        b.call("info", {"id": "tmux:default:work"})   # first look: the screen's age is the window's activity
        info = b.call("info", {"id": "tmux:default:work"})
        self.assertEqual(info["status"], "blocked")
        self.assertEqual(info["question"], "Do you want to proceed?")
        text = b.call("read", {"id": "tmux:default:work", "lines": 3})["text"]
        self.assertEqual(text, "  2. No, and tell Claude what to do differently\n\nEsc to cancel\n")
        cap = [c for c in r.calls if "capture-pane" in c][-1]
        self.assertEqual(cap[cap.index("-S") + 1], "-3")
        self.assertIn("-J", cap)

    def test_input_signal_close_create(self):
        b, r = self.backend()
        b.call("input", {"id": "tmux:default:work", "text": "1"})
        b.call("input", {"id": "tmux:default:work", "text": "\r"})
        b.call("input", {"id": "tmux:default:work", "data": base64.b64encode(b"hi\x1b").decode()})
        sends = [c for c in r.calls if "send-keys" in c]
        self.assertEqual(sends[0][1:], ["send-keys", "-t", "%3", "-l", "--", "1"])
        self.assertEqual(sends[1][1:], ["send-keys", "-t", "%3", "-H", "0d"])
        self.assertEqual(sends[2][1:], ["send-keys", "-t", "%3", "-l", "--", "hi", ";", "send-keys", "-t", "%3", "-H", "1b"])
        b.call("signal", {"id": "tmux:default:work", "signal": 2})
        self.assertEqual([c for c in r.calls if "send-keys" in c][-1][-2:], ["-H", "03"])
        n = len(r.calls)
        self.assertEqual(b.call("close", {"id": "tmux:default:work"}), {"ok": True, "detached": True})
        self.assertFalse(any("kill-session" in c or "kill-server" in c for c in r.calls[n:]))
        with self.assertRaises(tmuxsrc.TmuxError):
            b.call("create", {})


def term_list(*rows):
    return tabs.RS.join(tabs.US.join(r) for r in rows) + tabs.RS


class TabsTests(unittest.TestCase):
    def runner(self, terminal=True, iterm=False, list_reply=None, iterm_reply=None):
        r = FakeRunner([ps_rule(), lsof_rule()])
        r.add(lambda a: a[:2] == ["pgrep", "-x"], lambda a: (0, "123\n", "") if (a[2] == "Terminal" and terminal)
              or (a[2] == "iTerm2" and iterm) else (1, "", ""))
        r.add(lambda a: a[0] == "osascript" and a[2] == tabs.TERMINAL_LIST, list_reply or (0, term_list(
            ["7", "1", "/dev/ttys003", "", "login,-zsh,claude", "true", "Allow this?\n❯ 1. Yes\n  2. No\n"],
            ["7", "2", "/dev/ttys004", "build", "login,-zsh", "false", "$ make\n"],
            ["9", "1", "/dev/ttys005", "", "login,-bash,tmux", "true", "tmux screen"],   # mirrors tmux: skipped
        ) + "\n", ""))
        r.add(lambda a: a[0] == "osascript" and a[2] == tabs.ITERM_LIST, iterm_reply or (0, term_list(
            ["A1B2-C3", "codex", "/dev/ttys004", "true", "> codex\n"]), ""))
        r.add(lambda a: a[0] == "osascript" and a[2] in (tabs.TERMINAL_READ, tabs.ITERM_READ),
              (0, "line1\nline2\nline3\n\n", ""))
        r.add(lambda a: a[0] == "osascript" and a[2] in (tabs.TERMINAL_INPUT, tabs.ITERM_INPUT), (0, "ok\n", ""))
        return r

    def backend(self, **kw):
        r = self.runner(**kw)
        return tabs.TabsBackend(runner=r, procs=procs.Procs(r), question_fn=rb._question_line), r

    def test_scripts_are_isolated_and_parse(self):
        for s in (tabs.TERMINAL_LIST, tabs.TERMINAL_READ, tabs.TERMINAL_INPUT, tabs.ITERM_LIST, tabs.ITERM_READ,
                  tabs.ITERM_INPUT):
            self.assertTrue(s.startswith("on run argv") and s.rstrip().endswith("end run"))
        self.assertIn("is not running then return", tabs.TERMINAL_LIST)   # listing never launches the app
        self.assertIn("is not running then return", tabs.ITERM_LIST)
        self.assertIn("newline false", tabs.ITERM_INPUT)
        rows = tabs.parse_terminal(term_list(["7", "1", "/dev/ttys003", "t", "a,b", "true", "x\x1fy"]))
        self.assertEqual(rows[0]["processes"], ["a", "b"])
        self.assertEqual(rows[0]["text"], "x\x1fy")
        self.assertEqual(tabs.parse_iterm(term_list(["U-1", "n", "/dev/ttys001", "false", "t"]))[0]["session"], "U-1")

    def test_list_terminal(self):
        b, r = self.backend()
        rows = {x["id"]: x for x in b.call("list")["sessions"]}
        self.assertEqual(sorted(rows), ["tab:terminal:7:1", "tab:terminal:7:2"])
        a = rows["tab:terminal:7:1"]
        self.assertEqual((a["agent"], a["source"], a["stream"], a["status"]), ("claude", "terminal", False, "blocked"))
        self.assertEqual(a["question"], "Allow this?")
        self.assertEqual(a["cwd"], "/Users/someone/Projects/app")
        self.assertEqual(rows["tab:terminal:7:2"]["label"], "build")
        self.assertEqual(b.permission(), "ok")
        self.assertEqual(b.sources(), ["terminal"])
        self.assertFalse(any(c[0] == "osascript" and c[2] == tabs.ITERM_LIST for c in r.calls))   # iTerm not running
        self.assertTrue(all(rb.ID_RE.match(i) for i in rows))
        from urllib.parse import quote
        self.assertEqual([rb.unquote(x) for x in quote("/api/sessions/tab:terminal:7:1", safe="/").split("/")][-1],
                         "tab:terminal:7:1")

    def test_iterm(self):
        b, r = self.backend(terminal=False, iterm=True)
        rows = b.call("list")["sessions"]
        self.assertEqual([x["id"] for x in rows], ["tab:iterm:A1B2-C3"])
        self.assertEqual((rows[0]["source"], rows[0]["agent"], rows[0]["label"]), ("iterm", "codex", "codex"))
        b.call("input", {"id": "tab:iterm:A1B2-C3", "text": "yes\r"})
        call = [c for c in r.calls if c[0] == "osascript" and c[2] == tabs.ITERM_INPUT][-1]
        self.assertEqual(call[3:], ["A1B2-C3", "yes\r"])
        self.assertEqual(b.call("read", {"id": "tab:iterm:A1B2-C3", "lines": 2})["text"], "line2\nline3\n")

    def test_not_running_never_asks(self):
        b, r = self.backend(terminal=False, iterm=False)
        self.assertEqual(b.call("list")["sessions"], [])
        self.assertFalse(any(c[0] == "osascript" for c in r.calls))
        self.assertEqual(b.permission(), "not-running")

    def test_permission_denied(self):
        b, _ = self.backend(list_reply=(1, "", "execution error: Not authorized to send Apple events to Terminal. (-1743)"))
        self.assertEqual(b.call("list")["sessions"], [])
        self.assertEqual(b.permission(), "needs-permission")
        self.assertEqual(b.sources(), [])
        b2, _ = self.backend(list_reply=(-1, "", "timeout"))
        self.assertEqual(b2.call("list")["sessions"], [])
        self.assertEqual(b2.state["terminal"], "timeout")
        self.assertEqual(b2.permission(), "needs-permission")
        n = len([c for c in b2.runner.calls if c[0] == "osascript"])
        b2._cache = (0.0, {})
        b2.call("list")   # backed off: no second osascript within 30 s
        self.assertEqual(len([c for c in b2.runner.calls if c[0] == "osascript"]), n)

    def test_terminal_input_lines_and_ctrl_c(self):
        b, r = self.backend()
        sid = "tab:terminal:7:2"
        self.assertEqual(b.call("input", {"id": sid, "text": "make test"})["held"], True)
        self.assertFalse(any(c[0] == "osascript" and c[2] == tabs.TERMINAL_INPUT for c in r.calls))
        b.call("input", {"id": sid, "text": "\r"})
        sent = [c[3:] for c in r.calls if c[0] == "osascript" and c[2] == tabs.TERMINAL_INPUT]
        self.assertEqual(sent, [["7", "2", "make test"]])
        b.call("input", {"id": sid, "text": "ls"})   # held, then sent alone after 1 s
        self.assertTrue(wait(lambda: len([c for c in r.calls if c[0] == "osascript" and c[2] == tabs.TERMINAL_INPUT]) == 2, 3))
        with mock.patch.object(tabs.os, "killpg") as kp:
            b.call("input", {"id": "tab:terminal:7:1", "text": "\x03"})
            kp.assert_called_once_with(202, 2)
            b.call("signal", {"id": "tab:terminal:7:1", "signal": 2})
            self.assertEqual(kp.call_count, 2)
        n = len(r.calls)
        self.assertEqual(b.call("close", {"id": sid}), {"ok": True, "detached": True})
        self.assertFalse(any(c[0] == "osascript" and "close" in c[2] for c in r.calls[n:]))

    def test_read_history(self):
        b, r = self.backend()
        self.assertEqual(b.call("read", {"id": "tab:terminal:7:2", "lines": 300})["text"], "line1\nline2\nline3\n")
        self.assertEqual([c for c in r.calls if c[0] == "osascript" and c[2] == tabs.TERMINAL_READ][-1][3:],
                         ["7", "2", "history"])


class FakeWS:
    def __init__(self):
        self.sent = []
        self.closed = False

    def send_json(self, o):
        self.sent.append(o)

    def send(self, b, text=False):
        self.sent.append(b)

    def close(self):
        self.closed = True

    def recv(self):
        return None


class BridgeSources(unittest.TestCase):
    """The one list: roof-phone + tmux + tabs merged, routed by id prefix, badged, transcripts found."""

    def setUp(self):
        self.dir = tempfile.mkdtemp(prefix="rsrc-")
        self.saved = (rb.STANDALONE, rb.CONTROL, rb.BACKEND_MODE, rb.TMUX, rb.TABS, rb.HOME, rb.STORE)
        rb.CONTROL = os.path.join(self.dir, "no-roofd.sock")
        rb.STORE = os.path.join(self.dir, "none.sqlite")
        rb.ROOFD._up[:] = [0.0, False]
        rb.BACKEND_MODE = "auto"
        rb.STANDALONE = rb.StandaloneBackend(sa.Engine(self.dir, rb.VERSION, default_cwd=self.dir))
        self.tm, self.tr = TmuxTests().backend()
        rb.TMUX = rb.SourceBackend(self.tm, tmuxsrc.TmuxError)
        self.tb, self.br = TabsTests().backend()
        rb.TABS = rb.SourceBackend(self.tb, tabs.TabsError)

    def tearDown(self):
        rb.STANDALONE.engine.shutdown()
        rb.STANDALONE, rb.CONTROL, rb.BACKEND_MODE, rb.TMUX, rb.TABS, rb.HOME, rb.STORE = self.saved
        rb.ROOFD._up[:] = [0.0, False]
        shutil.rmtree(self.dir, ignore_errors=True)

    def test_one_list_routes_and_badges(self):
        sid = rb.roofd("create", {"argv": ["/bin/sh", "-c", "cat"], "cwd": self.dir, "kind": "shell"})["id"]
        rows = {r["id"]: r for r in rb.board()}
        self.assertEqual(rows[sid]["source"], "roof-phone")
        self.assertEqual(rows["tmux:default:work"]["source"], "tmux")
        self.assertEqual(rows["tab:terminal:7:1"]["source"], "terminal")
        self.assertTrue(rows["tmux:default:work"]["stream"])
        self.assertFalse(rows["tab:terminal:7:1"]["stream"])
        self.assertTrue(rows["tab:terminal:7:1"]["live"])   # still openable on the phone
        self.assertTrue(rows["tab:terminal:7:1"]["needsYou"])
        self.assertTrue(rows[sid]["stream"])
        self.assertEqual(rb.summary(rb.roofd("info", {"id": "tmux:default:work"}))["source"], "tmux")
        self.assertIs(rb._owner("info", {"id": "tab:terminal:7:1"}), rb.TABS)
        self.assertIs(rb._owner("info", {"id": sid}), rb.STANDALONE)
        self.assertEqual(rb.source_of({"id": "x"}), "oneroof")
        self.assertEqual(rb.source_of({"id": "tab:iterm:U"}), "iterm")
        rb.roofd("input", {"id": "tmux:default:work", "text": "y"})
        self.assertEqual([c for c in self.tr.calls if "send-keys" in c][-1][-1], "y")
        self.assertEqual(rb.roofd("close", {"id": "tab:terminal:7:2"}), {"ok": True, "detached": True})
        q = rb.question("tab:terminal:7:1")
        self.assertEqual((q["text"], q["choices"]), ("Allow this?", []))   # screen read via the tab; info's question
        rb.TMUX = None
        with self.assertRaises(rb.RoofdError):
            rb.roofd("info", {"id": "tmux:default:work"})

    def test_hello_sources_and_permissions(self):
        src = rb.sources_available()
        self.assertEqual(src, ["roof-phone", "tmux", "terminal"])
        self.assertEqual(rb.permissions(), {"terminalTabs": "ok"})
        self.tb.state["terminal"] = "needs-permission"
        self.tb._cache = (time.time(), {})
        self.assertEqual(rb.permissions(), {"terminalTabs": "needs-permission"})
        rb.TABS = None
        self.assertEqual(rb.permissions(), {"terminalTabs": "off"})

    def test_terminal_ws_no_stream(self):
        ws = FakeWS()
        rb.terminal(ws, "tab:terminal:7:1", 80, 24)
        self.assertEqual(ws.sent[0]["code"], "no_stream")
        self.assertEqual(ws.sent[0]["type"], "error")
        self.assertTrue(ws.closed)
        ws = FakeWS()
        rb.terminal(ws, "phone-deadbeef", 80, 24)
        self.assertEqual(ws.sent[0]["code"], "no_session")

    def test_transcript_by_agent_start(self):
        """T4: a claude in a tmux pane: its transcript is found by folder + the agent process's start (no One Roof)."""
        rb.HOME = self.dir
        folder = os.path.join(self.dir, ".claude", "projects", "-Users-someone-Projects-app")
        os.makedirs(folder)
        old = os.path.join(folder, "old.jsonl")
        new = os.path.join(folder, "new.jsonl")
        for p in (old, new):
            with open(p, "w") as f:
                f.write(json.dumps({"type": "user", "message": {"role": "user", "content": "hi"},
                                    "timestamp": "2026-12-05T10:00:00Z"}) + "\n")
        os.utime(old, (time.time() - 7200, time.time() - 7200))
        with mock.patch.object(rb.os.path, "realpath", side_effect=lambda p: p):
            agent, path, launched = rb.find_transcript("tmux:default:work")
        self.assertEqual(agent, "claude")
        self.assertEqual(path, new)   # created within the window after the agent started, or the newest since
        self.assertAlmostEqual(launched, time.time() - 300, delta=10)

    def test_builtin_shell_running_an_agent(self):
        """T4: a built-in shell session where `claude` was started by hand is named claude (from ps)."""
        bindir = os.path.join(self.dir, "bin")
        os.makedirs(bindir)
        os.symlink("/bin/sleep", os.path.join(bindir, "claude"))
        env = dict(os.environ, PATH=bindir + ":/usr/bin:/bin")
        sid = rb.roofd("create", {"argv": ["/bin/sh", "-c", "x=cla; y=ude; $x$y 30"], "cwd": self.dir,
                                  "env": env, "kind": "shell"})["id"]
        rb.PROCS._snap = (0.0, [])
        info = wait(lambda: (rb.PROCS.__setattr__("_snap", (0.0, [])) or rb.roofd("info", {"id": sid})).get("agent") and
                    rb.roofd("info", {"id": sid}), 5)
        self.assertTrue(info, "the agent process was not seen")
        self.assertEqual(info["agent"], "claude")
        self.assertTrue(info["agentDetected"])
        self.assertIsNotNone(info["agentStarted"])


def load_cli():
    loader = importlib.machinery.SourceFileLoader("roof_phone_src", os.path.join(BRIDGE, "roof-phone"))
    spec = importlib.util.spec_from_loader("roof_phone_src", loader)
    mod = importlib.util.module_from_spec(spec)
    loader.exec_module(mod)
    return mod


class ShellHookTests(unittest.TestCase):
    def test_snippet(self):
        cli = load_cli()
        s = cli.shell_init("zsh", "/Apps/One Roof/roof-phone")
        for guard in ("ROOF_PHONE_SESSION", "ONEROOF_SESSION", "TMUX", "STY", "SSH_CONNECTION", "ROOF_PHONE_OFF",
                      "-t 0", "*i*"):
            self.assertIn(guard, s)
        self.assertIn("'/Apps/One Roof/roof-phone' run --hook", s)
        self.assertIn("75|76", s)
        for sh in ("zsh", "bash"):
            if shutil.which(sh):
                p = subprocess.run([sh, "-n"], input=s, text=True, capture_output=True)
                self.assertEqual(p.returncode, 0, p.stderr)

    def test_snippet_is_inert_without_a_tty(self):
        """Sourced in a non-interactive, tty-less shell it does nothing (never runs the helper)."""
        cli = load_cli()
        s = cli.shell_init("bash", "/bin/false-roof-phone") + "\necho after\n"
        p = subprocess.run(["/bin/bash", "-c", s], text=True, capture_output=True, stdin=subprocess.DEVNULL)
        self.assertEqual(p.stdout.strip(), "after")

    def test_hook_without_helper_is_silent(self):
        cli = load_cli()
        d = tempfile.mkdtemp(prefix="rph-")
        try:
            with mock.patch.dict(os.environ, {"ROOF_HELPER_DIR": d}):
                ns = cli.parse_args(["run", "--hook"])
                self.assertTrue(ns.hook)
                self.assertEqual(cli.cmd_run_hook(ns), cli.HOOK_NO_HELPER)
            self.assertEqual(cli.parse_args(["shell-init", "bash"]).shell, "bash")
        finally:
            shutil.rmtree(d, ignore_errors=True)

    def test_helper_sessions_are_marked(self):
        d = tempfile.mkdtemp(prefix="rpm-")
        eng = sa.Engine(d, "t", default_cwd=d)
        try:
            sid = eng.call("create", {"argv": ["/bin/sh", "-c", "echo mark=$ROOF_PHONE_SESSION; cat"], "cwd": d})["id"]
            self.assertTrue(wait(lambda: ("mark=" + sid) in eng.call("read", {"id": sid})["text"]))
        finally:
            eng.shutdown()
            shutil.rmtree(d, ignore_errors=True)


TMUX_BIN = procs.which("tmux")


@unittest.skipUnless(TMUX_BIN, "tmux is not installed")
class RealTmuxTests(unittest.TestCase):
    """A private tmux server (-L roofphone-test-<pid>), killed afterwards: never the user's own."""

    def setUp(self):
        import faulthandler
        faulthandler.dump_traceback_later(40, exit=True)   # a hang shows its stack and fails instead of blocking
        self.addCleanup(faulthandler.cancel_dump_traceback_later)
        self.server = "roofphone-test-%d-%s" % (os.getpid(), self._testMethodName[5:12])
        self.env = {"PATH": "/usr/bin:/bin", "HOME": tempfile.gettempdir(), "TERM": "xterm-256color", "PS1": "$ "}
        subprocess.run([TMUX_BIN, "-L", self.server, "-f", "/dev/null", "new-session", "-d", "-s", "demo", "-x", "100",
                        "-y", "30", "/bin/sh"], env=self.env, check=True, timeout=10)
        sock = os.path.join(os.environ.get("TMUX_TMPDIR") or "/tmp", "tmux-%d" % os.getuid(), self.server)
        self.addCleanup(lambda: os.path.exists(sock) and os.unlink(sock))   # runs last: the socket file too
        self.addCleanup(subprocess.run, [TMUX_BIN, "-L", self.server, "kill-server"], capture_output=True, timeout=10)
        self.b = tmuxsrc.TmuxBackend([self.server], question_fn=rb._question_line, tmux=TMUX_BIN)
        self.sid = "tmux:%s:demo" % self.server

    def tmux(self, *a):
        return subprocess.run([TMUX_BIN, "-L", self.server] + list(a), capture_output=True, text=True, timeout=10).stdout

    def test_list_read_type_live_detach(self):
        self.assertEqual([x["id"] for x in self.b.call("list")["sessions"]], [self.sid])
        self.b.call("input", {"id": self.sid, "text": "echo hello-$((6*7))"})
        self.b.call("input", {"id": self.sid, "text": "\r"})
        self.assertTrue(wait(lambda: "hello-42" in self.b.call("read", {"id": self.sid, "lines": 20})["text"]))
        v = self.b.open_viewer(self.sid)
        v.settimeout(5)
        v.sendall(sa.jframe(sa.HELLO, {"proto": 1, "cols": 60, "rows": 20, "role": "viewer"}))
        buf, got = b"", []

        def pump(pred, t=5):
            nonlocal buf
            end = time.time() + t
            while time.time() < end and not pred():
                try:
                    c = v.recv(65536)
                except socket.timeout:
                    break
                if not c:
                    break
                fr, buf = sa.read_frames(buf + c)
                got.extend(fr)
            return pred()
        self.assertTrue(pump(lambda: any(k == sa.OUTPUT and b"hello-42" in p for k, p in got)))
        self.assertEqual(got[0][0], sa.WELCOME)
        self.assertEqual(self.tmux("display", "-p", "-t", "demo", "#{session_attached}").strip(), "1")
        v.sendall(sa.frame(sa.INPUT, b"echo via-stream\r"))
        self.assertTrue(pump(lambda: any(k == sa.OUTPUT and b"via-stream" in p for k, p in got)))
        v.sendall(sa.frame(sa.DETACH))
        v.close()
        self.assertTrue(wait(lambda: self.tmux("display", "-p", "-t", "demo", "#{session_attached}").strip() == "0"))
        self.b.call("close", {"id": self.sid})
        self.assertIn("demo", self.tmux("list-sessions", "-F", "#{session_name}"))   # close never kills the session

    def test_ignore_size_with_a_real_client(self):
        """With another (normal) client attached, the phone's mirror does not resize the window."""
        import fcntl, pty as _pty, struct as _st, termios as _t, threading
        fd, slave = _pty.openpty()   # Popen, not pty.fork: no Python runs between fork and exec in a threaded test
        fcntl.ioctl(fd, _t.TIOCSWINSZ, _st.pack("HHHH", 30, 100, 0, 0))
        proc = subprocess.Popen([TMUX_BIN, "-L", self.server, "attach", "-t", "demo"], stdin=slave, stdout=slave,
                                stderr=slave, env=dict(self.env), start_new_session=True)
        os.close(slave)
        pid = proc.pid

        def drain():   # read the real client's output, or it blocks writing and never sees SIGTERM
            while True:
                try:
                    if not os.read(fd, 65536):
                        return
                except OSError:
                    return
        threading.Thread(target=drain, daemon=True).start()
        try:
            self.assertTrue(wait(lambda: self.tmux("display", "-p", "-t", "demo", "#{session_attached}").strip() == "1"))
            before = self.tmux("display", "-p", "-t", "demo", "#{window_width}x#{window_height}").strip()
            v = self.b.open_viewer(self.sid)
            v.sendall(sa.jframe(sa.HELLO, {"proto": 1, "cols": 40, "rows": 12, "role": "viewer"}))
            self.assertTrue(wait(lambda: self.tmux("display", "-p", "-t", "demo", "#{session_attached}").strip() == "2"))
            time.sleep(0.3)
            self.assertEqual(self.tmux("display", "-p", "-t", "demo", "#{window_width}x#{window_height}").strip(), before)
            v.sendall(sa.frame(sa.DETACH))
            v.close()
        finally:
            try:
                proc.terminate()
                proc.wait(3)
            except (OSError, subprocess.TimeoutExpired):
                proc.kill()
                proc.wait()
            try:
                os.close(fd)
            except OSError:
                pass


if __name__ == "__main__":
    unittest.main()

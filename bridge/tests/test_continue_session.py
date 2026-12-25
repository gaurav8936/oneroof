"""ONR-202 · last call and continue: the command, its bounded chain, and the helper's session.continue action."""
import importlib.util
import json
import os
import sys
import tempfile
import threading
import time
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, ".."))
import macrequests  # noqa: E402

spec = importlib.util.spec_from_file_location("cont", os.path.join(HERE, "..", "continue_session.py"))
cont = importlib.util.module_from_spec(spec)
spec.loader.exec_module(cont)


class HelperArgs(unittest.TestCase):
    def test_continue_is_a_session_action_with_its_keys(self):
        self.assertIn("session.continue", macrequests.SESSION_ACTIONS)
        a = macrequests.clean_args("session.continue", {"prompt": "p", "chain": "2", "reviewer": "agy", "x": "dropped"})
        self.assertEqual(a, {"prompt": "p", "chain": "2", "reviewer": "agy"})

    def test_it_needs_a_session(self):
        code, body = macrequests.ask(tempfile.mkdtemp(), "session.continue", args={"prompt": "p"})
        self.assertEqual(code, 400)
        self.assertIn("needs a session", body["error"])


class Chain(unittest.TestCase):
    def test_the_opening_hands_on_a_smaller_count(self):
        o = cont.opening("/p/h.txt", 2)
        self.assertIn("/p/h.txt", o)
        self.assertIn("last-call-and-continue skill with --times 2", o)
        self.assertIn("only goes down", o)

    def test_the_last_session_ends_with_a_plain_last_call(self):
        o = cont.opening("/p/h.txt", 0)
        self.assertIn("plain last call", o)
        self.assertIn("Do NOT continue", o)
        self.assertNotIn("--times", o)

    def test_times_n_gives_the_new_session_n_minus_1(self):
        for n in range(1, cont.MAX_TIMES + 1):
            a = cont.parse(["--handoff-file", "x", "--times", str(n), "--from", "s"])
            self.assertEqual(cont.build_args(a, "/p/h.txt")["chain"], str(n - 1))

    def test_overrides_map_to_the_request(self):
        a = cont.parse(["--handoff-file", "x", "--from", "s", "--lead", "opencode", "--lead-model", "glm", "--seat", "S2",
                        "--reviewer", "agy", "--reviewer-model", "m", "--name", "Next", "--dry-run"])
        got = cont.build_args(a, "/p/h.txt")
        self.assertEqual({k: got[k] for k in ("agent", "model", "seat", "reviewer", "reviewerModel", "name", "dryRun")},
                         {"agent": "opencode", "model": "glm", "seat": "S2", "reviewer": "agy", "reviewerModel": "m",
                          "name": "Next", "dryRun": "on"})
        off = cont.build_args(cont.parse(["--handoff-file", "x", "--from", "s", "--no-review"]), "/p/h.txt")
        self.assertEqual(off["review"], "off")
        self.assertNotIn("reviewer", off)


class EndToEnd(unittest.TestCase):
    """A stand-in app: reads the request the command writes and answers it, as One Roof does."""

    def setUp(self):
        self.root = tempfile.mkdtemp()
        self.saved = cont.PROJECTS
        cont.PROJECTS = self.root

    def tearDown(self):
        cont.PROJECTS = self.saved

    def handoff(self, text="Leftover: ship ONR-202.\n"):
        p = os.path.join(self.root, "_common", "docs", "next-session-handoff", "x_NEXT-SESSION-opening-message.txt")
        os.makedirs(os.path.dirname(p), exist_ok=True)
        with open(p, "w") as f:
            f.write(text)
        return p

    def run_with_fake_app(self, argv, answer):
        support = tempfile.mkdtemp()
        d = os.path.join(support, "phone-requests")
        os.makedirs(d)
        with open(os.path.join(d, "app.json"), "w") as f:
            json.dump({"version": "test", "actions": ["session.continue"], "at": time.time(), "pid": os.getpid()}, f)
        seen = {}

        def app():
            end = time.time() + 10
            while time.time() < end:
                for n in os.listdir(d):
                    if n.endswith(".json") and n != "app.json" and not n.endswith(".result.json"):
                        with open(os.path.join(d, n)) as f:
                            req = json.load(f)
                        seen.update(req)
                        os.remove(os.path.join(d, n))
                        with open(os.path.join(d, req["id"] + ".result.json"), "w") as f:
                            json.dump(dict(answer, id=req["id"]), f)
                        return
                time.sleep(0.05)

        t = threading.Thread(target=app)
        t.start()
        old = cont.SUPPORT
        cont.SUPPORT = support
        try:
            code = cont.main(argv)
        finally:
            cont.SUPPORT = old
            t.join()
        return code, seen

    def test_continues_this_session_three_times(self):
        h = self.handoff()
        code, req = self.run_with_fake_app(["--handoff-file", h, "--times", "3", "--from", "roof-f289d4b9"],
                                           {"ok": True, "message": "Started", "session": "NEW"})
        self.assertEqual(code, 0)
        self.assertEqual(req["action"], "session.continue")
        self.assertEqual(req["session"], "roof-f289d4b9")
        self.assertEqual(req["args"]["chain"], "2")
        self.assertIn(os.path.realpath(h), req["args"]["prompt"])

    def test_an_app_refusal_exits_1(self):
        code, _ = self.run_with_fake_app(["--handoff-file", self.handoff(), "--from", "s"],
                                         {"ok": False, "message": "Codex is turned off in Settings."})
        self.assertEqual(code, 1)

    def test_bad_input_never_writes_a_request(self):
        good = self.handoff()
        empty = self.handoff("   \n")
        outside = os.path.join(tempfile.mkdtemp(), "h.txt")
        with open(outside, "w") as f:
            f.write("x")
        for argv in (["--handoff-file", good, "--from", "s", "--times", "0"],
                     ["--handoff-file", good, "--from", "s", "--times", str(cont.MAX_TIMES + 1)],
                     ["--handoff-file", good, "--from", "s", "--no-review", "--reviewer", "agy"],
                     ["--handoff-file", good, "--from", ""],
                     ["--handoff-file", empty, "--from", "s"],
                     ["--handoff-file", outside, "--from", "s"]):
            support = tempfile.mkdtemp()
            old = cont.SUPPORT
            cont.SUPPORT = support
            try:
                self.assertEqual(cont.main(argv), 2, argv)
            finally:
                cont.SUPPORT = old
            self.assertFalse(os.path.exists(os.path.join(support, "phone-requests")), argv)


if __name__ == "__main__":
    unittest.main()

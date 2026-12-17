"""ONR-111 · the schedule-session skill's command and the helper's session.schedule action."""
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

spec = importlib.util.spec_from_file_location("schedule", os.path.join(HERE, "..", "..", "skills", "schedule-session", "schedule.py"))
schedule = importlib.util.module_from_spec(spec)
spec.loader.exec_module(schedule)


class ParseTime(unittest.TestCase):
    def test_same_answers_as_the_app(self):
        ok = {"23:00": (23, 0), "2300": (23, 0), "11pm": (23, 0), "11:30 PM": (23, 30), "9am": (9, 0), "12am": (0, 0),
              "12pm": (12, 0), "0:05": (0, 5), " 7:15 p.m. ": (19, 15), "930": (9, 30)}
        for t, want in ok.items():
            self.assertEqual(schedule.parse_time(t), want, t)
        for t in ["", "tonight", "24:00", "13pm", "11:60", "2026-12-17 23:00", "1:2:3", "abc", "0am"]:
            self.assertIsNone(schedule.parse_time(t), t)


def load_with_env(env):
    """schedule.py loaded fresh under exactly these variables (review: the old test leaned on the ambient environment)."""
    saved = {k: os.environ.get(k) for k in ("ONEROOF_DATA", "ONEROOF_SUPPORT")}
    try:
        for k in saved:
            os.environ.pop(k, None)
        os.environ.update(env)
        sp = importlib.util.spec_from_file_location("schedule_env", os.path.join(HERE, "..", "..", "skills", "schedule-session", "schedule.py"))
        m = importlib.util.module_from_spec(sp)
        sp.loader.exec_module(m)
        return m.SUPPORT
    finally:
        for k, v in saved.items():
            os.environ.pop(k, None)
            if v is not None:
                os.environ[k] = v


class AppFolder(unittest.TestCase):
    def test_ignores_ONEROOF_DATA_and_uses_the_apps_own_folder(self):
        # On a One Roof Mac ONEROOF_DATA names the release data folder; the app reads requests in Application Support.
        self.assertEqual(load_with_env({"ONEROOF_DATA": "/tmp/release-data"}),
                         os.path.expanduser("~/Library/Application Support/One Roof"))

    def test_ONEROOF_SUPPORT_overrides(self):
        self.assertEqual(load_with_env({"ONEROOF_DATA": "/tmp/release-data", "ONEROOF_SUPPORT": "/tmp/app-folder"}), "/tmp/app-folder")


class HelperArgs(unittest.TestCase):
    def test_schedule_is_an_action_with_its_keys(self):
        self.assertIn("session.schedule", macrequests.OTHER_ACTIONS)
        a = macrequests.clean_args("session.schedule", {"at": "23:00", "prompt": "p", "issue": "ONR-110", "junk": "x"})
        self.assertEqual(a, {"at": "23:00", "prompt": "p", "issue": "ONR-110"})


class EndToEnd(unittest.TestCase):
    """A stand-in app: reads the request the command writes and answers it, as One Roof does."""

    def run_with_fake_app(self, argv, answer):
        support = tempfile.mkdtemp()
        d = os.path.join(support, "phone-requests")
        os.makedirs(d)
        with open(os.path.join(d, "app.json"), "w") as f:
            json.dump({"version": "test", "actions": ["session.schedule"], "at": time.time(), "pid": os.getpid()}, f)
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
        old = schedule.SUPPORT
        schedule.SUPPORT = support
        try:
            code = schedule.main(argv)
        finally:
            schedule.SUPPORT = old
            t.join()
        return code, seen

    def brief(self, text="Ship it.\n"):
        d = os.path.join(tempfile.mkdtemp(), "scratchpad", "scheduled")
        os.makedirs(d)
        p = os.path.join(d, "20261217-2300_release.md")
        with open(p, "w") as f:
            f.write(text)
        return p

    def test_schedules_with_claude_and_auto_review_and_writes_the_wake_script(self):
        b = self.brief()
        code, req = self.run_with_fake_app(["--at", "11pm", "--name", "Release", "--brief-file", b, "--issue", "ONR-110"],
                                           {"ok": True, "message": "Scheduled Release for 11:00 PM today on Claude."})
        self.assertEqual(code, 0)
        self.assertEqual(req["action"], "session.schedule")
        self.assertEqual(req["args"]["at"], "23:00")
        self.assertEqual(req["args"]["agent"], "claude")
        self.assertEqual(req["args"]["review"], "on")
        self.assertNotIn("reviewer", req["args"])
        self.assertIn(b, req["args"]["prompt"])
        self.assertIn("Ship it.", req["args"]["prompt"])
        wakes = [n for n in os.listdir(os.path.dirname(b)) if n.startswith("wake-")]
        self.assertEqual(len(wakes), 1)
        with open(os.path.join(os.path.dirname(b), wakes[0])) as f:
            self.assertIn("sudo pmset schedule wake", f.read())

    def test_reviewer_none_and_app_refusal_exit_1(self):
        b = self.brief()
        code, req = self.run_with_fake_app(["--at", "23:00", "--name", "R", "--brief-file", b, "--reviewer", "none", "--no-wake"],
                                           {"ok": False, "message": "Codex is turned off in Settings."})
        self.assertEqual(code, 1)
        self.assertEqual(req["args"]["review"], "off")
        self.assertFalse([n for n in os.listdir(os.path.dirname(b)) if n.startswith("wake-")])

    def test_bad_time_or_empty_brief_never_writes_a_request(self):
        self.assertEqual(schedule.main(["--at", "tonight", "--name", "R", "--brief-file", self.brief()]), 2)
        self.assertEqual(schedule.main(["--at", "23:00", "--name", "R", "--brief-file", self.brief("")]), 2)


if __name__ == "__main__":
    unittest.main()

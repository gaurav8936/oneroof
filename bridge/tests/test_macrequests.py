"""0.23.0 · ONR-98 · the helper's side of the app's request folder (stdlib unittest, as the rest of bridge/tests)."""
import json
import os
import sys
import tempfile
import threading
import time
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))
import macrequests as mr  # noqa: E402


def _app(support, actions=None, at=None, pid=None):
    d = mr.folder(support)
    os.makedirs(d, exist_ok=True)
    with open(os.path.join(d, "app.json"), "w") as f:
        json.dump({"version": "2.2.6", "actions": actions if actions is not None else list(mr.SESSION_ACTIONS + mr.OTHER_ACTIONS),
                   "at": time.time() if at is None else at, "pid": pid if pid is not None else os.getpid()}, f)


def _requests(support):
    return sorted(n for n in os.listdir(mr.folder(support)) if n.endswith(".json") and not n.endswith(".result.json") and n != "app.json")


class FakeApp:
    """A stand-in for the One Roof app: answers each request once (as PhoneRequestQueue does), counting actions."""

    def __init__(self, support, reply, delay=0.2):
        self.support, self.reply, self.delay, self.acted = support, reply, delay, []
        self.stop = threading.Event()
        self.t = threading.Thread(target=self.run, daemon=True)
        self.t.start()

    def run(self):
        d = mr.folder(self.support)
        while not self.stop.is_set():
            for n in os.listdir(d):
                if n.endswith(".json") and not n.endswith(".result.json") and n != "app.json":
                    rid = n[:-5]
                    if os.path.exists(os.path.join(d, rid + ".result.json")):
                        continue
                    with open(os.path.join(d, n)) as f:
                        req = json.load(f)
                    time.sleep(self.delay)
                    self.acted.append(req)
                    out = dict(self.reply(req), id=req["id"], done=time.time())
                    with open(os.path.join(d, rid + ".result.json"), "w") as f:
                        json.dump(out, f)
                    os.remove(os.path.join(d, n))
            time.sleep(0.03)

    def close(self):
        self.stop.set()
        self.t.join(2)


class MacRequestsTest(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.support = self._tmp.name
        self.apps = []

    def tearDown(self):
        for a in self.apps:
            a.close()
        self._tmp.cleanup()

    def fake(self, reply, delay=0.2):
        a = FakeApp(self.support, reply, delay)
        self.apps.append(a)
        return a

    def test_status_without_app_says_open_or_update(self):
        st = mr.app_status(self.support)
        self.assertFalse(st["reading"])
        self.assertEqual(st["actions"], [])
        self.assertIn("One Roof", st["note"])

    def test_status_stale_heartbeat_is_not_reading(self):
        _app(self.support, at=time.time() - 60)
        st = mr.app_status(self.support)
        self.assertFalse(st["reading"])
        self.assertEqual(st["actions"], [])

    def test_status_dead_pid_is_not_reading(self):
        _app(self.support, pid=999999)
        self.assertFalse(mr.app_status(self.support)["reading"])

    def test_ask_writes_nothing_when_app_not_reading(self):
        code, out = mr.ask(self.support, "review.stop", "s1", {}, wait=0.2)
        self.assertEqual(code, 409)
        self.assertFalse(out["ok"])
        d = mr.folder(self.support)
        self.assertTrue(not os.path.isdir(d) or os.listdir(d) == [])

    def test_ask_refuses_an_action_the_app_does_not_list(self):
        _app(self.support, actions=["review.stop"])
        code, out = mr.ask(self.support, "session.rename", "s1", {"name": "x"}, wait=0.2)
        self.assertEqual(code, 409)
        self.assertIn("update", out["error"])

    def test_ask_validates(self):
        _app(self.support)
        self.assertEqual(mr.ask(self.support, "rm.rf", "s1", {})[0], 400)
        self.assertEqual(mr.ask(self.support, "review.stop", None, {})[0], 400)
        self.assertEqual(mr.ask(self.support, "session.rename", "s1", {"name": "x" * 9000})[0], 400)
        self.assertEqual(mr.ask(self.support, "work.start", None, {"objective": "x"}, op="../../x")[0], 400)

    def test_ask_round_trip_with_only_the_actions_keys(self):
        _app(self.support)
        app = self.fake(lambda req: {"ok": True, "message": "Renamed to %s." % req["args"]["name"]})
        code, out = mr.ask(self.support, "session.rename", "abc", {"name": "New name", "evil": "x"}, wait=4)
        self.assertEqual(code, 200)
        self.assertEqual(out["message"], "Renamed to New name.")
        self.assertEqual(app.acted[0]["args"], {"name": "New name"})
        self.assertEqual(app.acted[0]["session"], "abc")
        self.assertEqual(os.listdir(mr.folder(self.support)), ["app.json"])   # request and result both gone

    def test_plan_returns_steps_and_fingerprint(self):
        _app(self.support)
        self.fake(lambda req: {"ok": True, "message": "2 steps", "steps": [{"id": "s1"}, {"id": "s2"}], "fingerprint": "abc123"})
        code, out = mr.ask(self.support, "work.plan", None, {"objective": "x", "budget": 5}, wait=4)
        self.assertEqual(code, 200)
        self.assertEqual(len(out["steps"]), 2)
        self.assertEqual(out["fingerprint"], "abc123")
        self.assertNotIn("session", out)

    def test_start_carries_the_previewed_fingerprint(self):
        _app(self.support)
        app = self.fake(lambda req: {"ok": True, "message": "Started"})
        code, _ = mr.ask(self.support, "work.start", None, {"objective": "x", "repo": "~/p", "fingerprint": "abc123", "op": "zz"},
                         wait=4, op="0123456789abcdef")
        self.assertEqual(code, 200)
        self.assertEqual(app.acted[0]["args"], {"objective": "x", "repo": "~/p", "fingerprint": "abc123"})
        self.assertEqual(app.acted[0]["id"], "0123456789abcdef")

    def test_session_new_passes_the_crew_on(self):
        """ONR-154 (0.23.2): the iPhone's Crew reaches the app; unknown keys still don't."""
        out = mr.clean_args("session.new", {"agent": "claude", "crew": "custom", "companions": "reviewer:codex,verifier:kimi",
                                            "helpers": "codex,kimi", "issue": "ONR-153", "evil": "x"})
        self.assertEqual(out["crew"], "custom")
        self.assertEqual(out["companions"], "reviewer:codex,verifier:kimi")
        self.assertEqual(out["helpers"], "codex,kimi")
        self.assertEqual(out["issue"], "ONR-153")
        self.assertNotIn("evil", out)
        seat = mr.clean_args("session.new", {"seat": "Claude2", "model": "claude-opus-5-5"})   # review R2
        self.assertEqual(seat, {"seat": "Claude2", "model": "claude-opus-5-5"})
        sched = mr.clean_args("session.schedule", {"crew": "team", "helpers": "codex"})
        self.assertEqual(sched, {"crew": "team", "helpers": "codex"})

    def test_booleans_become_on_off(self):
        _app(self.support)
        app = self.fake(lambda req: {"ok": True, "message": "", "session": "S"})
        code, out = mr.ask(self.support, "session.new", None, {"agent": "claude", "review": True, "two": False, "rounds": 3}, wait=4)
        self.assertEqual((code, out["session"]), (200, "S"))
        self.assertEqual(app.acted[0]["args"], {"agent": "claude", "review": "on", "two": "off", "rounds": "3"})

    def test_no_answer_is_202_queued(self):
        _app(self.support)
        code, out = mr.ask(self.support, "review.goOn", "s1", {}, wait=0.3)
        self.assertEqual(code, 202)
        self.assertTrue(out["queued"])
        self.assertEqual(_requests(self.support), [out["request"] + ".json"])

    def test_two_calls_without_op_are_two_requests(self):
        _app(self.support)
        mr.ask(self.support, "work.plan", None, {"objective": "x"}, wait=0)
        mr.ask(self.support, "work.plan", None, {"objective": "x"}, wait=0)
        self.assertEqual(len(_requests(self.support)), 2)

    def test_retries_of_one_start_act_once_and_replay_the_answer(self):
        """Review R2 (Codex #3): the Mac answers after the helper stopped waiting; the iPad retries twice."""
        _app(self.support)
        op = "op-0123456789"
        body = {"objective": "x", "fingerprint": "f1"}
        code1, out1 = mr.ask(self.support, "work.start", None, body, wait=0.2, op=op)   # app not answering yet
        self.assertEqual(code1, 202)
        code2, _ = mr.ask(self.support, "work.start", None, body, wait=0.1, op=op)     # retry while still waiting
        self.assertEqual(code2, 202)
        self.assertEqual(_requests(self.support), [op + ".json"])                     # never a second request
        app = self.fake(lambda req: {"ok": True, "message": "Started 2 steps"}, delay=0.05)
        code3, out3 = mr.ask(self.support, "work.start", None, body, wait=4, op=op)
        self.assertEqual((code3, out3["message"]), (200, "Started 2 steps"))
        code4, out4 = mr.ask(self.support, "work.start", None, body, wait=0.1, op=op)  # after the answer: replayed
        self.assertEqual((code4, out4["message"], out4.get("replayed")), (200, "Started 2 steps", True))
        self.assertEqual(len(app.acted), 1)                                            # exactly one objective
        self.assertTrue(os.path.exists(os.path.join(mr.folder(self.support), op + ".result.json")))

    def test_replay_works_with_the_app_closed(self):
        _app(self.support)
        self.fake(lambda req: {"ok": True, "message": "Started"}, delay=0.05)
        op = "op-abcdefgh"
        self.assertEqual(mr.ask(self.support, "work.start", None, {"objective": "x"}, wait=4, op=op)[0], 200)
        self.apps[0].close()
        _app(self.support, at=time.time() - 600)   # the app has stopped reading
        code, out = mr.ask(self.support, "work.start", None, {"objective": "x"}, wait=0.1, op=op)
        self.assertEqual((code, out.get("replayed")), (200, True))

    def test_op_with_a_trailing_newline_is_refused(self):
        """R3 (Antigravity #3): Python's $ matches before a final newline; the app's validId refuses it."""
        _app(self.support)
        self.assertEqual(mr.ask(self.support, "work.start", None, {"objective": "x"}, op="abcdefgh\n")[0], 400)
        self.assertEqual(_requests(self.support), [])

    def test_status_never_creates_a_request(self):
        """R3/R4 (Codex #6): a status check with no request and no answer (never sent, or swept) writes nothing."""
        _app(self.support)
        code, out = mr.status(self.support, "op-unknown1", wait=0.1)
        self.assertEqual((code, out.get("unknown")), (200, True))
        self.assertFalse(os.path.isdir(mr.folder(self.support)) and _requests(self.support))

    def test_status_waits_on_and_replays_the_same_operation(self):
        _app(self.support)
        op = "op-check-123"
        self.assertEqual(mr.ask(self.support, "work.start", None, {"objective": "x"}, wait=0.1, op=op)[0], 202)
        self.assertEqual(mr.status(self.support, op, wait=0.1)[0], 202)
        self.assertEqual(_requests(self.support), [op + ".json"])
        app = self.fake(lambda req: {"ok": True, "message": "Started"}, delay=0.02)
        code, out = mr.status(self.support, op, wait=4)
        self.assertEqual((code, out["message"]), (200, "Started"))
        self.assertEqual(len(app.acted), 1)
        os.remove(os.path.join(mr.folder(self.support), op + ".result.json"))   # swept a day later
        code, out = mr.status(self.support, op, wait=0.1)
        self.assertEqual((code, out.get("unknown")), (200, True))
        self.assertEqual(_requests(self.support), [])
        self.assertEqual(len(app.acted), 1)

    def test_status_when_the_mac_finishes_between_its_reads(self):
        """R4 (Codex #6): the app writes the result and removes the request between the status's two reads: the
        result comes back, nothing is published, no request file remains."""
        _app(self.support)
        d = mr.folder(self.support)
        op = "op-race-status"
        with open(os.path.join(d, op + ".json"), "w") as f:
            json.dump({"id": op, "action": "work.start", "args": {}, "created": time.time()}, f)
        seen = []

        def exists(path):
            seen.append(path)
            if len(seen) == 1:   # the first look at the result: absent; now the app finishes
                with open(os.path.join(d, op + ".result.json"), "w") as f:
                    json.dump({"id": op, "ok": True, "message": "Started", "done": time.time()}, f)
                os.remove(os.path.join(d, op + ".json"))
                return False
            return os.path.exists(path)
        published = []
        orig = mr._publish
        mr._publish = lambda *a: published.append(a)
        try:
            code, out = mr.status(self.support, op, wait=0.5, exists=exists)
        finally:
            mr._publish = orig
        self.assertEqual((code, out["message"], out.get("replayed")), (200, "Started", True))
        self.assertEqual(published, [])
        self.assertEqual(_requests(self.support), [])

    def test_start_no_longer_takes_check(self):
        """R4 (Codex #8): checking is its own read-only call; Start's signature has no check mode to misuse."""
        import inspect
        self.assertNotIn("check", inspect.signature(mr.ask).parameters)

    def test_concurrent_retries_of_one_op_write_one_request(self):
        """R3 (Codex #7): overlapping calls with one id: both get a valid response, exactly one request exists."""
        _app(self.support)
        op, results = "op-race-1234", []
        gate = threading.Barrier(8)

        def go():
            gate.wait()
            results.append(mr.ask(self.support, "work.start", None, {"objective": "x"}, wait=0.2, op=op))
        ts = [threading.Thread(target=go) for _ in range(8)]
        for t in ts:
            t.start()
        for t in ts:
            t.join(5)
        self.assertEqual(len(results), 8)
        self.assertTrue(all(code == 202 and out["request"] == op for code, out in results))
        self.assertEqual(_requests(self.support), [op + ".json"])
        self.assertFalse([n for n in os.listdir(mr.folder(self.support)) if n.endswith(".tmp")])

    def test_mac_row_prefers_the_saved_id(self):
        self.assertEqual(mr.mac_row("rt1", lambda sid: {"id": "UUID-1"}), "UUID-1")
        self.assertEqual(mr.mac_row("rt2", lambda sid: None), "rt2")


class LegacyCheckRouteTests(unittest.TestCase):
    """R5 (Codex #6): an iPad built before the status route posts {check: true, op} to /api/work/start. The helper
    must only read for it: absent, swept and pending operations, through both request formats, publish nothing."""

    def setUp(self):
        from types import SimpleNamespace
        from unittest.mock import patch
        import roof_bridge as rb
        self._tmp = tempfile.TemporaryDirectory()
        self.support = self._tmp.name
        _app(self.support)
        self.rb, self.payload = rb, {}
        self.patch = patch.object(rb, "SUPPORT", self.support)
        self.patch.start()
        self.req = SimpleNamespace(authorized=lambda: True, body=lambda: dict(self.payload), audit=lambda *a, **k: None)
        self.req.mac_action = lambda m, parts: rb.Handler.mac_action(self.req, m, parts)
        self.published = []
        self._wait, mr.WAIT = mr.WAIT, 0.2
        self._orig = mr._publish
        mr._publish = lambda *a: self.published.append(a)

    def tearDown(self):
        mr._publish = self._orig
        mr.WAIT = self._wait
        self.patch.stop()
        self._tmp.cleanup()

    def call(self, method, path, payload=None):
        self.payload = payload or {}
        self.req.path = path
        return self.rb.Handler.route(self.req, method)

    def test_absent_swept_and_pending_through_both_formats_publish_nothing(self):
        d = mr.folder(self.support)
        pending = "op-pending-01"
        with open(os.path.join(d, pending + ".json"), "w") as f:
            json.dump({"id": pending, "action": "work.start", "args": {}, "created": time.time()}, f)
        swept = "op-swept-0001"   # its answer was removed after a day: neither file exists
        for op, want in (("op-absent-001", "unknown"), (swept, "unknown"), (pending, "queued")):
            legacy = self.call("POST", "/api/work/start", {"check": True, "op": op, "objective": "x", "fingerprint": "f"})
            new = self.call("GET", "/api/mac/requests/" + op)
            for code, out in (legacy, new):
                self.assertIn(code, (200, 202))
                self.assertTrue(out.get(want), (op, out))
        self.assertEqual(self.published, [])
        self.assertEqual(sorted(_requests(self.support)), [pending + ".json"])

    def test_a_malformed_check_is_refused(self):
        code, _ = self.call("POST", "/api/work/start", {"check": "yes", "op": "op-absent-001", "objective": "x"})
        self.assertEqual(code, 400)
        self.assertEqual(self.published, [])


if __name__ == "__main__":
    unittest.main()

"""ONR-153 review R4 (Codex #3) · tools/crew-phone-live-test.py with the helper mocked: a start answered 202 is followed
by its own request id (never sent twice) and its session is tracked; a failure later still closes every session once.

    python3 -m unittest discover -s tools/tests
"""
import importlib.util
import json
import os
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("cplt", os.path.join(HERE, "..", "crew-phone-live-test.py"))
cplt = importlib.util.module_from_spec(spec)
spec.loader.exec_module(cplt)

V2 = "AAAA2222-0000-0000-0000-000000000002"


class FakeHelper:
    """The helper's HTTP API as the script sees it: V1 refused, V2 answered 202 then ready on its op, V3 blows up."""

    def __init__(self):
        self.calls = []
        self.ops = {}

    def __call__(self, method, path, body=None, tok=None):
        self.calls.append((method, path, body))
        if path == "/mac/actions":
            return 200, {"reading": True, "actions": ["session.new", "session.new.crew"], "crewArgs": True, "roles": [{}]}
        if path == "/seats":
            return 200, {"seats": [{"id": "Claude1", "agent": "claude", "number": 1}, {"id": "Claude2", "agent": "claude", "number": 2}]}
        if method == "POST" and path == "/mac/session":
            if body.get("seat") == "Claude99":
                return 200, {"ok": False, "message": "Claude99 is not a Claude seat on this Mac."}
            if body.get("crew") == "verified":
                self.ops[body["op"]] = V2
                return 202, {"ok": True, "queued": True, "request": body["op"]}
            raise RuntimeError("helper went away during V3")
        if method == "GET" and path.startswith("/mac/requests/"):
            op = path.rsplit("/", 1)[1]
            return 200, {"ok": True, "session": self.ops[op], "replayed": True}
        if path == "/sessions":
            return 200, {"sessions": [{"id": "row-v2", "uuid": V2}]}
        if method == "POST" and path.endswith("/close"):
            return 200, {"ok": True}
        raise AssertionError("unexpected call %s %s" % (method, path))


class CrewPhoneLiveTestTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.helper = FakeHelper()
        cplt.call = self.helper
        cplt.token = lambda: "tok"
        cplt.count_rows = lambda: 7
        cplt.row = lambda u: {"account": "Claude2", "model": "sonnet",
                              "orchestration": {"adversarialReviewEnabled": True, "crew": {
                                  "companions": [{"role": "reviewer", "agent": "codex"}, {"role": "verifier", "agent": "kimi"}],
                                  "subagents": {"mode": "off"}}}} if u == V2 else None
        cplt.time.sleep = lambda s: None
        cplt.STARTED.clear(); cplt.RESULTS.clear()
        sys.argv = ["x", "--out", self.tmp, "--folder", "/tmp/w"]

    def test_202_is_followed_by_its_op_and_closed_once_even_when_v3_fails(self):
        with self.assertRaises(RuntimeError):
            cplt.main()
        posts = [b for m, p, b in self.helper.calls if m == "POST" and p == "/mac/session" and b.get("crew") == "verified"]
        self.assertEqual(len(posts), 1, "the 202 start is never sent again")
        polls = [p for m, p, b in self.helper.calls if p.startswith("/mac/requests/")]
        self.assertEqual(polls, ["/mac/requests/" + posts[0]["op"]], "followed with the same request id")
        closes = [p for m, p, b in self.helper.calls if p.endswith("/close")]
        self.assertEqual(closes, ["/sessions/row-v2/close"], "the V2 session is closed exactly once")
        self.assertEqual(cplt.STARTED, [])
        checks = {r["check"]: r["pass"] for r in json.load(open(os.path.join(self.tmp, "results.json")))["checks"]}
        self.assertTrue(checks["V2 saved on the picked seat"])

    def test_failed_close_stays_unresolved_others_closed_once_and_the_run_fails(self):
        """Review R5 (Codex #4): abc's close answers 500, def's 200: abc is reported unresolved, def closed once."""
        cplt.STARTED[:] = ["abc", "def"]
        calls = []
        def helper(method, path, body=None, tok=None):
            calls.append(path)
            if path == "/sessions":
                return 200, {"sessions": [{"id": "r-abc", "uuid": "abc"}, {"id": "r-def", "uuid": "def"}]}
            if path == "/sessions/r-abc/close":
                return 500, {"error": "boom"}
            return 200, {"ok": True}
        cplt.call = helper
        self.assertEqual(cplt.close_all("tok"), ["abc"])
        self.assertEqual(calls.count("/sessions/r-abc/close"), 1)
        self.assertEqual(calls.count("/sessions/r-def/close"), 1)
        self.assertEqual(cplt.STARTED, ["abc"])

    def test_a_run_whose_close_fails_does_not_pass(self):
        orig = self.helper
        def failing_close(method, path, body=None, tok=None):
            if path.endswith("/close"):
                return 500, {"error": "boom"}
            if method == "POST" and path == "/mac/session" and body.get("crew") == "team":
                return 200, {"ok": False, "message": "no"}
            return orig(method, path, body, tok)
        cplt.call = failing_close
        self.assertEqual(cplt.main(), 1)
        checks = {r["check"]: r["pass"] for r in json.load(open(os.path.join(self.tmp, "results.json")))["checks"]}
        self.assertFalse(checks["every session this check started was closed"])

    def test_not_ready_never_passes_and_starts_nothing(self):
        orig = self.helper.__call__
        self.helper_calls = []
        def legacy(method, path, body=None, tok=None):
            if path == "/mac/actions":
                return 200, {"reading": True, "actions": ["session.new"], "crewArgs": None}
            return orig(method, path, body, tok)
        cplt.call = legacy
        self.assertEqual(cplt.main(), 2)
        self.assertEqual(cplt.STARTED, [])


if __name__ == "__main__":
    unittest.main()

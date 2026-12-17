"""Review R1/R2 (Codex #3/#4) · appstore-submit.py submits only a draft that holds exactly the target version, and
reports success only when App Store Connect moved it to review. No network: a fake API."""
import importlib.util
import os
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
_s = importlib.util.spec_from_file_location("appstore_submit", os.path.join(HERE, "..", "appstore-submit.py"))
sub = importlib.util.module_from_spec(_s)
_s.loader.exec_module(sub)


class FakeASC:
    def __init__(self, drafts, items, state_after="WAITING_FOR_REVIEW"):
        self.drafts, self.items, self.state_after, self.calls = drafts, items, state_after, []

    def __call__(self, method, path, body=None):
        self.calls.append((method, path))
        if method == "GET" and path.startswith("/v1/reviewSubmissions?"):
            return {"data": [{"id": d} for d in self.drafts]}
        if method == "GET" and "/items" in path:
            sid = path.split("/")[3]
            return {"data": [{"relationships": {"appStoreVersion": {"data": {"id": v}}}} for v in self.items.get(sid, [])]}
        if method == "POST" and path == "/v1/reviewSubmissions":
            self.drafts.append("new")
            return {"data": {"id": "new"}}
        if method == "POST" and path == "/v1/reviewSubmissionItems":
            sid = body["data"]["relationships"]["reviewSubmission"]["data"]["id"]
            self.items.setdefault(sid, []).append(body["data"]["relationships"]["appStoreVersion"]["data"]["id"])
            return {}
        if method == "GET" and path.startswith("/v1/appStoreVersions/"):
            return {"data": {"attributes": {"appStoreState": self.state_after}}}
        return {}

    def patched(self):
        return [p for m, p in self.calls if m == "PATCH"]


class SubmitTests(unittest.TestCase):
    def run_it(self, api):
        said = []
        return sub.submit_version(api, "V141", "1.4.1", say=said.append), said

    def test_unrelated_draft_is_never_submitted(self):
        api = FakeASC(["d1"], {"d1": ["OTHER"]})
        rc, said = self.run_it(api)
        self.assertEqual(rc, 1)
        self.assertEqual(api.patched(), [])
        self.assertIn("other items", said[0])

    def test_mixed_draft_is_never_submitted(self):
        api = FakeASC(["d1"], {"d1": ["V141", "OTHER"]})
        self.assertEqual(self.run_it(api)[0], 1)
        self.assertEqual(api.patched(), [])

    def test_empty_draft_gets_the_version_and_is_submitted(self):
        api = FakeASC(["d1"], {})
        rc, said = self.run_it(api)
        self.assertEqual(rc, 0)
        self.assertEqual(api.items["d1"], ["V141"])
        self.assertEqual(api.patched(), ["/v1/reviewSubmissions/d1"])
        self.assertTrue(said[-1].startswith("✓"))

    def test_no_draft_creates_one(self):
        api = FakeASC([], {})
        self.assertEqual(self.run_it(api)[0], 0)
        self.assertEqual(api.patched(), ["/v1/reviewSubmissions/new"])

    def test_unchanged_state_is_not_success(self):
        api = FakeASC(["d1"], {"d1": ["V141"]}, state_after="PREPARE_FOR_SUBMISSION")
        rc, said = self.run_it(api)
        self.assertEqual(rc, 1)
        self.assertFalse(any(s.startswith("✓") for s in said))


if __name__ == "__main__":
    unittest.main()

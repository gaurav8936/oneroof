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
    def __init__(self, drafts, items, state_after="WAITING_FOR_REVIEW", page2=None, endless=False):
        self.drafts, self.items, self.state_after, self.calls = drafts, items, state_after, []
        self.page2, self.endless = page2 or {}, endless

    def __call__(self, method, path, body=None):
        self.calls.append((method, path))
        if method == "GET" and path.startswith("/v1/reviewSubmissions?"):
            return {"data": [{"id": d} for d in self.drafts]}
        if method == "GET" and "/items" in path:
            sid = path.split("/")[3]
            row = lambda v: {"relationships": {"appStoreVersion": {"data": {"id": v}}}}
            if "cursor=2" in path:
                return {"data": [row(v) for v in self.page2.get(sid, [])]}
            out = {"data": [row(v) for v in self.items.get(sid, [])]}
            if sid in self.page2 or self.endless:
                out["links"] = {"next": sub.API + "/v1/reviewSubmissions/%s/items?cursor=%s" % (sid, "x" if self.endless else "2")}
            return out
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

    def test_an_unrelated_item_on_page_two_blocks_submission(self):
        """R3 (Codex #9): items on a second page count."""
        api = FakeASC(["d1"], {"d1": ["V141"]}, page2={"d1": ["OTHER"]})
        rc, _ = self.run_it(api)
        self.assertEqual(rc, 1)
        self.assertEqual(api.patched(), [])

    def test_pages_that_never_end_block_submission(self):
        api = FakeASC(["d1"], {"d1": ["V141"]}, endless=True)
        rc, said = self.run_it(api)
        self.assertEqual(rc, 1)
        self.assertEqual(api.patched(), [])
        self.assertIn("not submitting", said[-1])

    def test_unchanged_state_is_not_success(self):
        api = FakeASC(["d1"], {"d1": ["V141"]}, state_after="PREPARE_FOR_SUBMISSION")
        rc, said = self.run_it(api)
        self.assertEqual(rc, 1)
        self.assertFalse(any(s.startswith("✓") for s in said))

class ListingFields(unittest.TestCase):
    """ONR-232 · --listing reads ios/appstore/listing.md's sections within App Store limits."""

    def test_real_listing_parses_within_limits(self):
        fields, review = sub.listing_fields(os.path.join(HERE, "..", "appstore", "listing.md"))
        self.assertTrue(fields["description"].startswith("Coding agents"))
        self.assertNotIn("## ", fields["description"])
        self.assertLessEqual(len(fields["promotionalText"]), 170)
        self.assertLessEqual(len(fields["keywords"]), 100)
        self.assertTrue(review.startswith("One Roof is a remote"))
        self.assertTrue(review.rstrip().endswith("Sign-in: none required."))

    def test_over_limit_refuses(self):
        import tempfile
        with tempfile.NamedTemporaryFile("w", suffix=".md", delete=False) as f:
            f.write("## Promotional text [170]\n" + "x" * 171 + "\n## Description [4000]\nd\n## Keywords [100]\nk\n")
        with self.assertRaises(SystemExit):
            sub.listing_fields(f.name)
        os.unlink(f.name)


if __name__ == "__main__":
    unittest.main()

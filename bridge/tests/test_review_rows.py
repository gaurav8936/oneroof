"""ONR-73 (iPad parity G-01) · roof-bridge 0.20.0: a reviewer row's badge, as the Mac's ReviewHold.state says it."""
import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import roof_bridge as rb  # noqa: E402

SID = "573764C5-0148-44A9-8656-10E72CC69C9B"


def orch(verdict, phase="reviewing", enabled=True, details="", parts=True):
    r = {"round": 1, "reviewerAgent": "codex", "reviewerSessionId": SID, "verdict": verdict, "details": details,
         "startedAt": "2026-12-16T10:00:00Z", "summary": ""}
    if parts:
        r["reviewers"] = [{"agent": "codex", "sessionId": SID, "verdictPath": "", "verdict": verdict, "details": details, "summary": ""}]
    return {"adversarialReviewEnabled": enabled, "reviewPhase": phase, "rounds": [r]}


class ReviewerState(unittest.TestCase):
    def test_states(self):
        now = rb._iso("2026-12-16T10:02:05Z")
        self.assertEqual(rb.reviewer_state(SID, orch("pending"), now), {"state": "working", "seconds": 125})
        self.assertEqual(rb.reviewer_state(SID, orch("pending", phase="fixing"), now), {"state": "idle"})   # a stopped loop
        self.assertEqual(rb.reviewer_state(SID, orch("pass"), now), {"state": "pass"})
        self.assertEqual(rb.reviewer_state(SID.lower(), orch("findings", details="1. a\n2. b\nx"), now), {"state": "findings", "count": 2})
        self.assertEqual(rb.reviewer_state(SID, orch("findings", details="no list"), now)["count"], 1)
        self.assertEqual(rb.reviewer_state(SID, orch("error", parts=False), now), {"state": "notAnswered"})
        self.assertEqual(rb.reviewer_state("OTHER", orch("pass"), now), {"state": "idle"})
        self.assertEqual(rb.reviewer_state(SID, None, now), {"state": "idle"})


class BoardRows(unittest.TestCase):
    """Review R1 (agy #5): board() attaches reviewer, review, reviewLoop and model; an exited parent has no loop badge."""
    def test_board_attaches_review_fields(self):
        PU, RU = "AAAA0000-0000-0000-0000-000000000001", SID
        o = orch("findings", details="1. x")
        o["currentRound"], o["maxReviewRounds"] = 1, 3
        live_parent = {"id": PU, "name": "Parent", "agent": "claude", "herdrAgent": "roof-p1", "orchestration": o,
                       "model": "Opus", "launchedAt": "2026-12-16T09:00:00Z"}
        reviewer = {"id": RU, "name": "Review R1 · Codex", "agent": "codex", "tags": ["review"], "parentSessionId": PU,
                    "launchedAt": "2026-12-16T09:00:00Z"}
        gone = dict(live_parent, id="AAAA0000-0000-0000-0000-000000000002", herdrAgent="roof-gone", name="Gone")
        saved = [live_parent, reviewer, gone]
        live = {"roof-p1": {"id": "roof-p1", "status": "working", "agent": "claude", "created": 1}}
        orig = (rb.roofd, rb.store, rb._phone_seats)
        rb.roofd = lambda m, p=None, timeout=8: {"sessions": list(live.values())} if m == "list" else {}
        rb.store = lambda: (saved, {})
        rb._phone_seats = lambda: {}
        try:
            rows = {x["name"]: x for x in rb.board()}
        finally:
            rb.roofd, rb.store, rb._phone_seats = orig
        self.assertEqual(rows["Parent"]["reviewLoop"]["phase"], "reviewing")
        self.assertEqual(rows["Parent"]["model"], "Opus")
        self.assertNotIn("reviewLoop", rows["Gone"])   # exited: the stored phase is stale
        r = rows["Review R1 · Codex"]
        self.assertTrue(r["reviewer"])
        self.assertEqual(r["parent"], rows["Parent"]["id"])
        self.assertEqual(r["review"], {"state": "findings", "count": 1})
        self.assertNotIn("orchestration", r)


class TypedCard(unittest.TestCase):
    def test_card_parts(self):
        q = rb.card_question({"seq": 3, "kind": "Shell", "title": "Run make", "why": "build it", "detail": "make all", "source": "codex"})
        self.assertEqual(q["card"], {"seq": 3, "kind": "Shell", "source": "codex", "title": "Run make", "why": "build it", "detail": "make all"})
        self.assertTrue(q["risky"])
        self.assertEqual([c["label"] for c in q["choices"]], ["Allow once", "Deny"])


if __name__ == "__main__":
    unittest.main()

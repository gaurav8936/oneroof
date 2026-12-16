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


if __name__ == "__main__":
    unittest.main()

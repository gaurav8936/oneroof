"""ONR-69 review R2 · loop rounds (tagged loop:<id>) stay out of the phone's Sessions: list, older count and search."""
import os
import sys
import unittest
from unittest import mock

BRIDGE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, BRIDGE)
import roof_bridge as rb  # noqa: E402


def saved(name, tags, live=None, archived=False):
    return {"id": name.upper().replace(" ", "-"), "name": name, "tags": tags, "agent": "claude",
            "herdrAgent": live, "launchedAt": "2026-12-15T10:00:00Z", "createdAt": "2026-12-15T10:00:00Z",
            "repoPath": "/tmp", "archived": archived}


class LoopRoundsTests(unittest.TestCase):
    def test_is_loop_round(self):
        self.assertTrue(rb.is_loop_round({"tags": ["loop:morning-health"]}))
        self.assertTrue(rb.is_loop_round({"tags": [" Loop:nightly "]}))
        self.assertFalse(rb.is_loop_round({"tags": ["review", "adversarial"]}))
        self.assertFalse(rb.is_loop_round({}))

    def test_board_drops_loop_rounds_live_and_exited(self):
        rows = [saved("morning-health · round 1", ["loop:morning-health"], live="roof-aaaa1111"),
                saved("nightly · round 3", ["loop:nightly"]),                      # exited: would count as older
                saved("ONR: Bug fixes", [], live="roof-bbbb2222")]
        live = {"sessions": [{"id": "roof-aaaa1111", "agent": "claude", "status": "idle", "label": "morning-health · round 1"},
                             {"id": "roof-bbbb2222", "agent": "claude", "status": "idle", "label": "ONR: Bug fixes"}]}
        with mock.patch.object(rb, "roofd", lambda *a, **k: live), mock.patch.object(rb, "store", lambda: (rows, {})), \
                mock.patch.object(rb, "_phone_seats", lambda: {}):
            out = rb.board()
        labels = [r.get("label") for r in out]
        self.assertIn("ONR: Bug fixes", labels)
        self.assertFalse(any("round" in (l or "") for l in labels), labels)   # neither the live nor the exited round
        self.assertFalse(any(r.get("id") == "roof-aaaa1111" for r in out), "a loop round never comes back as an unsaved live row")


if __name__ == "__main__":
    unittest.main()

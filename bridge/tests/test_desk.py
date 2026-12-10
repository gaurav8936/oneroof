"""roof-bridge 0.11.0 · the iPad's desk (LAB-ONEROOF-IPAD v2): Home, loop items, Decided, Projects, an issue's state.
No network, no roofd: python3 -m unittest discover -s bridge/tests"""
import os
import sqlite3
import sys
import tempfile
import time
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))
import desk  # noqa: E402


def iso(ago):
    return time.strftime("%Y-%m-%dT%H:%M:%S", time.gmtime(time.time() - ago))


def make_ledger(path):
    c = sqlite3.connect(path)
    c.executescript("""
    CREATE TABLE runs(id TEXT PRIMARY KEY, loop TEXT NOT NULL, engine TEXT NOT NULL, mode TEXT NOT NULL DEFAULT 'live',
      started TEXT NOT NULL, ended TEXT, result TEXT, cost_usd REAL, summary TEXT, journal_ref TEXT);
    CREATE TABLE outcomes(id INTEGER PRIMARY KEY AUTOINCREMENT, run_id TEXT NOT NULL, loop TEXT NOT NULL, kind TEXT NOT NULL,
      link TEXT, title TEXT, status TEXT NOT NULL DEFAULT 'staged', decided_by TEXT, decided_at TEXT, created TEXT NOT NULL, detail TEXT);
    """)
    c.executemany("INSERT INTO runs(id, loop, engine, started, result, cost_usd, summary) VALUES (?,?,?,?,?,?,?)", [
        ("r1", "nightly-reflection", "ae", iso(3600), "fail", 0.10, "max_iterations reached"),
        ("r2", "nightly-reflection", "ae", iso(7200), "fail", 0.10, "again"),
        ("r3", "github-stats", "roofd", iso(5000), "ok", 0.0, "fine"),
        ("r4", "old-loop", "ae", iso(3 * 86400), "fail", 1.0, "too old to count"),
    ])
    c.executemany("INSERT INTO outcomes(run_id, loop, kind, title, status, decided_by, decided_at, created) VALUES (?,?,?,?,?,?,?,?)", [
        ("r3", "github-stats", "report", "Stats for Monday", "staged", None, None, iso(4000)),
        ("r1", "nightly-reflection", "proposal", "Add a gotcha", "approved", "owner", iso(2000), iso(9000)),
        ("r4", "old-loop", "issue", "Old", "rejected", "owner", iso(20 * 86400), iso(20 * 86400)),
    ])
    c.commit()
    c.close()


class Ledger(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.mkdtemp()
        self.path = os.path.join(self.dir, "ledger.sqlite")
        make_ledger(self.path)

    def test_runs_in_the_last_day(self):
        r = desk.loop_runs(self.path)
        self.assertEqual((r["total"], r["failed"], r["ok"]), (3, 2, 1))
        self.assertEqual([f["loop"] for f in r["failedLoops"]], ["nightly-reflection"])   # one line per loop
        self.assertAlmostEqual(r["spend"], 0.2)

    def test_staged_items_and_decided(self):
        self.assertEqual([i["title"] for i in desk.loop_items(self.path)["items"]], ["Stats for Monday"])
        d = desk.decided(self.path, days=7)["items"]
        self.assertEqual([(i["title"], i["status"]) for i in d], [("Add a gotcha", "approved")])   # 20 days ago: out

    def test_no_ledger(self):
        self.assertFalse(desk.loop_runs("/nope/ledger.sqlite")["ledger"])
        self.assertEqual(desk.loop_items(None)["items"], [])

    def test_home_lead_story_order(self):
        rows = [{"id": "a", "name": "Fix login", "needsYou": True, "status": "blocked"},
                {"id": "b", "name": "Docs", "status": "working"},
                {"id": "c", "name": "Shell", "isShell": True, "status": "idle"},
                {"id": "d", "name": "Done one", "exited": True}]
        h = desk.home(rows, self.path, vitals={"memoryFreePercent": 40, "swapUsedMB": 100, "swapTotalMB": 1000})
        self.assertEqual(h["lead"]["kind"], "needsYou")
        self.assertEqual([s["kind"] for s in h["stories"]], ["loopsFailed", "loopsDecide"])
        self.assertEqual(h["counts"], {"needsYou": 1, "working": 1, "live": 2, "terminals": 1, "finished": 1})

    def test_home_memory_and_quiet(self):
        h = desk.home([], None, vitals={"memoryFreePercent": 12, "swapUsedMB": 0, "swapTotalMB": 0})
        self.assertEqual(h["lead"]["kind"], "mac")
        q = desk.home([{"id": "b", "status": "working"}], None, vitals={"memoryFreePercent": 40})
        self.assertEqual(q["lead"]["kind"], "quiet")


class FakeLinear:
    def __init__(self, answers):
        self.answers, self.calls = answers, []

    def __call__(self, query, variables=None, ttl=60):
        self.calls.append((query, variables))
        for needle, out in self.answers:
            if needle in query:
                return out
        return {}


PROJ = {"id": "p1", "name": "LAB-ONEROOF-IPAD · One Roof for iPad", "url": "u", "status": {"name": "In Progress", "type": "started"},
        "health": "onTrack", "progress": 0.25, "targetDate": None, "updatedAt": "2026-12-08T07:00:00.000Z",
        "lead": {"name": "Gaurav"}, "teams": {"nodes": [{"key": "LAB", "name": "Labs"}]}}


class Projects(unittest.TestCase):
    def test_roadmap_groups_by_team(self):
        planned = dict(PROJ, id="p2", name="LAB-X · Later", status={"name": "Planned", "type": "planned"}, updatedAt="2026-12-09T00:00:00.000Z")
        other = dict(PROJ, id="p3", name="ZIB-Y · Z", teams={"nodes": [{"key": "ZIB", "name": "Zibajoon"}]})
        lin = FakeLinear([("teams(", {"teams": {"nodes": [{"key": "LAB", "name": "Labs"}, {"key": "ZIB", "name": "Zibajoon"}, {"key": "VEY", "name": "Veylan"}]},
                                      "projects": {"nodes": [planned, PROJ, other]}})])
        r = desk.roadmap(lin)
        self.assertEqual([t["key"] for t in r["teams"]], ["LAB", "ZIB"])   # a team with no open project is left out
        self.assertEqual([p["code"] for p in r["teams"][0]["projects"]], ["LAB-ONEROOF-IPAD", "LAB-X"])   # started first
        self.assertEqual(r["teams"][0]["projects"][0]["progress"], 25)
        self.assertEqual([t["key"] for t in desk.roadmap(lin, team="ZIB")["teams"]], ["ZIB"])

    def test_project_detail_groups_issues_by_milestone(self):
        p = dict(PROJ, projectMilestones={"nodes": [{"id": "m2", "name": "v2", "progress": 0, "sortOrder": 2},
                                                    {"id": "m1", "name": "v1", "progress": 100, "sortOrder": 1}]},
                 issues={"nodes": [{"identifier": "LAB-1", "title": "a", "state": {"name": "QA", "type": "started"}, "projectMilestone": {"id": "m1"},
                                    "labels": {"nodes": [{"name": "Claude"}]}},
                                   {"identifier": "LAB-2", "title": "b", "state": {"name": "Backlog", "type": "backlog"}, "projectMilestone": None}]})
        d = desk.project_detail(FakeLinear([("projects(first: 1", {"projects": {"nodes": [p]}})]), "LAB-ONEROOF-IPAD")
        self.assertEqual([m["name"] for m in d["milestones"]], ["v1", "v2", "No milestone"])
        self.assertEqual(d["milestones"][0]["issues"][0]["key"], "LAB-1")
        self.assertEqual(d["milestones"][0]["progress"], 100)
        self.assertIsNone(desk.project_detail(FakeLinear([]), "NOPE"))

    def test_set_state_by_name(self):
        lin = FakeLinear([("mutation", {"issueUpdate": {"success": True, "issue": {"identifier": "LAB-1", "state": {"name": "Done"}}}}),
                          ("issue(id: $k)", {"issue": {"id": "uuid", "identifier": "LAB-1",
                                                       "team": {"states": {"nodes": [{"id": "s1", "name": "QA", "type": "started"},
                                                                                     {"id": "s2", "name": "Done", "type": "completed"}]}}}})])
        out = desk.set_state(lin, "LAB-1", "done")
        self.assertEqual(out["status"], "Done")
        self.assertEqual(lin.calls[-1][1], {"id": "uuid", "s": "s2"})
        with self.assertRaises(ValueError):
            desk.set_state(lin, "LAB-1", "Shipped")   # no such state
        with self.assertRaises(ValueError):
            desk.set_state(lin, "not a key", "Done")


if __name__ == "__main__":
    unittest.main()

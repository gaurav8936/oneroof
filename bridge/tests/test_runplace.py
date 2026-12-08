"""roof-bridge 0.12.0 · the iPad's RUN places (LAB-ONEROOF-IPAD v3): Loops (list, run / pause / resume / stop, decide),
Trace (history, action log, cost). Temporary folders and databases only; the kit is a fake.
python3 -m unittest discover -s bridge/tests"""
import json
import os
import sqlite3
import sys
import tempfile
import time
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))
import runplace  # noqa: E402


def write_json(path, data):
    with open(path, "w") as f:
        json.dump(data, f)


def iso(ago, local=True):
    return time.strftime("%Y-%m-%dT%H:%M:%S", time.localtime(time.time() - ago) if local else time.gmtime(time.time() - ago))


class Loops(unittest.TestCase):
    def setUp(self):
        self.root = tempfile.mkdtemp()
        d = os.path.join(self.root, "nightly-bugs")
        os.makedirs(d)
        write_json(os.path.join(d, "loop.json"), {"id": "nightly-bugs", "title": "Nightly bugs", "kind": "fixer", "goal": "No bug left",
                                                  "trigger": {"cron": "0 3 * * *"}})
        write_json(os.path.join(d, "state.json"), {"state": "done", "lastRunAt": "2026-12-08T03:00:00Z"})
        self.ledger = os.path.join(self.root, "ledger.sqlite")
        c = sqlite3.connect(self.ledger)
        c.executescript("""CREATE TABLE runs(id TEXT PRIMARY KEY, loop TEXT, engine TEXT, mode TEXT DEFAULT 'live', started TEXT, ended TEXT,
            result TEXT, cost_usd REAL, summary TEXT, journal_ref TEXT);
            CREATE TABLE outcomes(id INTEGER PRIMARY KEY AUTOINCREMENT, run_id TEXT, loop TEXT, kind TEXT, link TEXT, title TEXT,
            status TEXT DEFAULT 'staged', decided_by TEXT, decided_at TEXT, created TEXT, detail TEXT);""")
        c.executemany("INSERT INTO runs(id, loop, engine, mode, started, result, cost_usd) VALUES (?,?,?,?,?,?,?)", [
            ("a", "docs-drift", "ae", "live", iso(3600), "fail", 0.5), ("b", "docs-drift", "ae", "live", iso(90000), "pass", 0.25),
            ("c", "docs-drift", "ae", "shadow", iso(3600), "dry", 0.0), ("d", "nightly-bugs", "roofd", "live", iso(7200), "pass", 1.0)])
        c.executemany("INSERT INTO outcomes(run_id, loop, kind, title, created) VALUES (?,?,?,?,?)", [
            ("a", "docs-drift", "report", "Two findings", iso(3600)), ("d", "nightly-bugs", "commit", "Fix LAB-1", iso(7200))])
        c.commit()
        c.close()
        self.kit_calls = []

    def fake_kit(self, args, timeout=20, background=False):
        self.kit_calls.append((args, background))
        return ""

    def test_list_merges_one_roof_and_kit_with_week(self):
        kit_list = [{"name": "docs-drift", "origin": "Built-in", "on": True, "mode": "live", "schedule": "0 6 * * *",
                     "scheduler": "launchd", "last": iso(3600), "result": "fail", "title": "Docs drift", "path": ""},
                    {"name": "nightly-bugs", "origin": "Mine", "on": True}]   # a kit row for a One Roof loop is skipped
        r = runplace.loops(self.root, self.ledger, kit_list=kit_list)
        self.assertEqual([x["name"] for x in r["loops"]], ["nightly-bugs", "docs-drift"])
        own, drift = r["loops"]
        self.assertEqual((own["family"], own["schedule"], own["canPause"], own["staged"]), ("Improve", "0 3 * * *", True, 1))
        self.assertEqual(len(drift["week"]), 7)
        self.assertEqual(drift["week"][-1], {"day": time.strftime("%Y-%m-%d"), "runs": 2, "failed": 1, "trial": 1})
        self.assertEqual(drift["failedThisWeek"], 1)

    def test_actions_on_a_one_roof_loop(self):
        def st():
            with open(os.path.join(self.root, "nightly-bugs", "state.json")) as f:
                return json.load(f)
        self.assertEqual(runplace.act(self.root, "nightly-bugs", "run", self.fake_kit)["state"], "waiting")
        self.assertTrue(st()["runRequested"])
        self.assertEqual(runplace.act(self.root, "nightly-bugs", "pause", self.fake_kit)["state"], "paused")
        self.assertEqual(runplace.act(self.root, "nightly-bugs", "resume", self.fake_kit)["state"], "waiting")
        self.assertEqual(runplace.act(self.root, "nightly-bugs", "stop", self.fake_kit)["state"], "stopped")
        self.assertFalse(st()["runRequested"])
        with open(os.path.join(self.root, "nightly-bugs", "rounds.jsonl")) as f:
            last = f.read().splitlines()[-1]
        self.assertEqual(json.loads(last)["kind"], "stop")
        with self.assertRaises(ValueError):
            runplace.act(self.root, "nightly-bugs", "pause", self.fake_kit)   # stopped
        self.assertEqual(self.kit_calls, [])

    def test_actions_on_a_kit_loop(self):
        runplace.act(self.root, "docs-drift", "run", self.fake_kit)
        runplace.act(self.root, "docs-drift", "off", self.fake_kit)
        self.assertEqual(self.kit_calls, [(["run", "docs-drift", "--scheduled"], True), (["off", "docs-drift"], False)])
        with self.assertRaises(ValueError):
            runplace.act(self.root, "docs-drift", "pause", self.fake_kit)
        with self.assertRaises(ValueError):
            runplace.act(self.root, "../etc", "run", self.fake_kit)

    def test_decide(self):
        ids = {r[1]: r[0] for r in sqlite3.connect(self.ledger).execute("SELECT id, kind FROM outcomes")}
        self.assertEqual(runplace.decide(self.ledger, ids["report"], "approved", reason="fine")["status"], "approved")
        row = sqlite3.connect(self.ledger).execute("SELECT status, decided_by, detail FROM outcomes WHERE id=?", (ids["report"],)).fetchone()
        self.assertEqual((row[0], row[1], json.loads(row[2])["reason"]), ("approved", "iPad", "fine"))
        with self.assertRaises(ValueError):
            runplace.decide(self.ledger, ids["report"], "rejected")   # already decided
        with self.assertRaises(ValueError):
            runplace.decide(self.ledger, ids["commit"], "approved")   # the Mac's gate first
        self.assertEqual(runplace.decide(self.ledger, ids["commit"], "rejected")["status"], "rejected")
        with self.assertRaises(ValueError):
            runplace.decide(self.ledger, ids["commit"], "merged")

    def test_cost(self):
        c = runplace.cost(self.ledger)
        self.assertEqual(c["total"], 1.75)
        self.assertEqual(c["byLoop"][0], {"loop": "nightly-bugs", "usd": 1.0, "runs": 1})


class Trace(unittest.TestCase):
    def setUp(self):
        self.store = os.path.join(tempfile.mkdtemp(), "sessions.sqlite")
        c = sqlite3.connect(self.store)
        now = time.time()
        c.executescript("""CREATE TABLE history_sessions(session_id TEXT PRIMARY KEY, name TEXT);
            CREATE TABLE feed(id TEXT PRIMARY KEY, at REAL, session_id TEXT, kind TEXT, text TEXT, chapter INT);
            CREATE TABLE history_events(id TEXT PRIMARY KEY, at REAL, session_id TEXT, kind TEXT, text TEXT);
            CREATE TABLE decisions(id TEXT PRIMARY KEY, session_id TEXT, kind TEXT, command TEXT, why TEXT, risk TEXT, asked_at REAL,
              answered_at REAL, answer TEXT, chosen TEXT, reply TEXT, agent TEXT, repo TEXT, session_name TEXT);
            CREATE TABLE decision_rules(id TEXT PRIMARY KEY, pattern TEXT, repo TEXT, created_at REAL);""")
        c.execute("INSERT INTO history_sessions VALUES ('s1', 'Checkout')")
        c.executemany("INSERT INTO feed VALUES (?,?,?,?,?,0)", [("f1", now - 60, "s1", "done", "Tests pass"),
                                                                 ("f2", now - 40 * 86400, "s1", "done", "too old")])
        c.execute("INSERT INTO history_events VALUES ('h1', ?, 's1', 'sessionStarted', 'Started')", (now - 120,))
        c.execute("INSERT INTO decisions VALUES ('d1','s1','bash','npm test','run the tests','low',?,?, 'yes', NULL, NULL,'claude','~/x','Checkout')",
                  (now - 30, now - 20))
        c.execute("INSERT INTO decision_rules VALUES ('r1', 'npm test', '~/x', ?)", (now - 999,))
        c.commit()
        c.close()

    def test_history(self):
        h = runplace.history(self.store, days=30)
        self.assertEqual([m["kind"] for m in h["moments"]], ["asked", "done", "sessionStarted"])
        self.assertEqual(h["moments"][1]["name"], "Checkout")
        self.assertEqual([m["text"] for m in runplace.history(self.store, q="Tests")["moments"]], ["Tests pass"])
        self.assertEqual(len(runplace.history(self.store, kind="done")["moments"]), 1)

    def test_action_log(self):
        a = runplace.action_log(self.store)
        self.assertEqual((a["decisions"][0]["command"], a["decisions"][0]["answer"]), ("npm test", "yes"))
        self.assertEqual(a["rules"][0]["pattern"], "npm test")
        self.assertFalse(runplace.action_log("/nope.sqlite")["store"])


if __name__ == "__main__":
    unittest.main()

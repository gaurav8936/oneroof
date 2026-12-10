"""roof-bridge 0.13.0 · the iPad's BUILD places (LAB-ONEROOF-IPAD v4): Intake, Factory, Agents, Evals, Train.
Temporary folders and databases only; systems are a fake `get`.
python3 -m unittest discover -s bridge/tests"""
import json
import os
import re
import sqlite3
import sys
import tempfile
import time
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))
import studio  # noqa: E402

SWIFT = os.path.join(os.path.dirname(os.path.dirname(HERE)), "app/Sources/OneRoofCore/AgentRecipe.swift")


def write_json(path, data):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        json.dump(data, f)


def fake_system(answers):
    """A `get` that answers like a system on localhost:8113 (paths in `answers`), nothing else up."""
    def get(url, timeout=2.5):
        if not url.startswith("http://localhost:8113"):
            return False, None
        path = url[len("http://localhost:8113"):]
        return (True, answers[path]) if path in answers else (False, None)
    return get


def down(url, timeout=2.5):
    return False, None


class Intake(unittest.TestCase):
    def test_no_system_up(self):
        out = studio.intake(tempfile.mkdtemp(), get=down)
        self.assertIsNone(out["system"])
        self.assertEqual(out["systems"][0]["id"], "acme-local")
        self.assertIn("docker compose up", out["note"])

    def test_contract_from_acme(self):
        get = fake_system({"/health": {"ok": True}, "/intake/use-cases": {"use_cases": [{"id": "uc1", "title": "Refund"}]},
                           "/intake/intents": {"intents": [{"id": "refund"}], "data_classes": ["pii"]}, "/control": {"mode": "auto"}})
        out = studio.intake(tempfile.mkdtemp(), get=get)
        self.assertEqual(out["system"], "acme-local")
        self.assertEqual(out["useCases"][0]["id"], "uc1")
        self.assertEqual(out["intents"], [{"id": "refund"}])
        self.assertEqual(out["dataClasses"], ["pii"])
        self.assertEqual(out["control"], {"mode": "auto"})
        self.assertEqual(out["failed"], [])

    def test_saved_systems_follow_acme(self):
        sup = tempfile.mkdtemp()
        write_json(os.path.join(sup, "studio-systems.json"), [{"id": "vm", "name": "Customer VM", "baseURL": "http://10.0.0.2:8113/"}])
        rows = studio.intake(sup, get=down)["systems"]
        self.assertEqual([r["id"] for r in rows], ["acme-local", "vm"])
        self.assertEqual(rows[1]["url"], "http://10.0.0.2:8113")


class Factory(unittest.TestCase):
    def test_built_ins_match_the_mac(self):
        with open(SWIFT) as f:
            swift_ids = re.findall(r'AgentRecipe\(id: "([^"]+)"', f.read())
        self.assertEqual([r["id"] for r in studio.BUILT_IN], swift_ids)

    def test_own_recipes_and_stats(self):
        sup, rec = tempfile.mkdtemp(), tempfile.mkdtemp()
        write_json(os.path.join(rec, "mine.json"), {"id": "mine", "name": "Mine", "pattern": "pipeline", "roles": [{"name": "planner", "agent": "claude"}]})
        write_json(os.path.join(rec, "clash.json"), {"id": "bug-sweep", "name": "X", "roles": []})
        write_json(os.path.join(rec, "junk.json"), ["no"])
        runs = os.path.join(sup, "factory-runs")
        write_json(os.path.join(runs, "a.json"), {"id": "a", "recipeId": "maker-checker", "status": "passed", "startedAt": "2026-12-01T10:00:00Z",
                                                  "dollars": 4.0, "task": {"title": "Fix X", "ticket": "LAB-1"}, "team": [{"role": "maker", "agent": "claude"}]})
        write_json(os.path.join(runs, "b.json"), {"id": "b", "recipeId": "maker-checker", "status": "failed", "startedAt": "2026-12-02T10:00:00Z", "dollars": 2.0})
        write_json(os.path.join(runs, "c.json"), {"id": "c", "recipeId": "maker-checker", "status": "running", "startedAt": "2026-12-03T10:00:00Z"})
        out = studio.factory(sup, rec, get=down)
        ids = [r["id"] for r in out["recipes"]]
        self.assertEqual(ids[-1], "mine")
        self.assertEqual(len(ids), 6)
        self.assertEqual(len(out["skipped"]), 2)
        mc = out["recipes"][0]
        self.assertEqual(mc["patternTitle"], "Maker → checker")
        self.assertEqual(mc["agents"], ["claude", "codex"])
        self.assertEqual(mc["stats"]["runs"], 3)
        self.assertEqual(mc["stats"]["finished"], 2)
        self.assertEqual(mc["stats"]["passRate"], 0.5)
        self.assertEqual(mc["stats"]["dollarsPerPass"], 6.0)
        self.assertEqual([r["id"] for r in out["runs"]], ["c", "b", "a"])
        self.assertEqual(out["runs"][2]["task"], "Fix X")
        self.assertEqual(out["runs"][2]["ticket"], "LAB-1")
        self.assertEqual([r["id"] for r in out["inFlight"]], ["c"])
        self.assertNotIn("cases", out)

    def test_cases_and_review_queue_when_up(self):
        get = fake_system({"/health": {"ok": True}, "/cases?limit=50": {"cases": [{"id": 1, "status": "done"}, {"id": 2, "status": "review"}]}})
        out = studio.factory(tempfile.mkdtemp(), tempfile.mkdtemp(), get=get)
        self.assertEqual(len(out["cases"]), 2)
        self.assertEqual([c["id"] for c in out["reviewQueue"]], [2])


class Decide(unittest.TestCase):
    def test_posts_the_macs_call(self):
        sent = []
        get = fake_system({"/health": {"ok": True}})
        out = studio.decide(tempfile.mkdtemp(), "case-1", "approve", get=get, post=lambda url, body: sent.append((url, body)) or {"state": "approved"})
        self.assertEqual(out, {"state": "approved"})
        self.assertEqual(sent[0][0], "http://localhost:8113/cases/case-1/decision")
        self.assertEqual(sent[0][1]["decision"], "approve")
        self.assertIn("iPad", sent[0][1]["reviewer"])

    def test_refuses(self):
        get = fake_system({"/health": {"ok": True}})
        with self.assertRaises(ValueError):
            studio.decide(tempfile.mkdtemp(), "case-1", "delete", get=get, post=lambda u, b: {})
        with self.assertRaises(ValueError):
            studio.decide(tempfile.mkdtemp(), "../x", "approve", get=get, post=lambda u, b: {})
        with self.assertRaises(ValueError):
            studio.decide(tempfile.mkdtemp(), "case-1", "approve", get=down, post=lambda u, b: {})

    def test_queue_lists_only_waiting(self):
        get = fake_system({"/health": {"ok": True}, "/cases?limit=50": {"cases": [
            {"id": "a", "state": "approved", "review_queue": "gc"}, {"id": "b", "state": "needs_review", "review_queue": "ap"}]}})
        out = studio.factory(tempfile.mkdtemp(), tempfile.mkdtemp(), get=get)
        self.assertEqual([c["id"] for c in out["reviewQueue"]], ["b"])


class Agents(unittest.TestCase):
    def rec(self, i, agent, model, kind, ago, finished=True, tokens=1000, minutes=10.0):
        end = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(time.time() - ago))
        return {"id": "%s:%d" % (agent, i), "agent": agent, "model": model, "kind": kind, "end": end, "start": end,
                "endedOnAnswer": finished, "tokens": {model: {"input": tokens, "output": 0}}, "activeMinutes": minutes, "ownerTurns": 2, "ask": "do it"}

    def test_matrix(self):
        recs = [self.rec(i, "claude", "opus", "fix", 3600, finished=i < 4) for i in range(5)]
        recs += [self.rec(10 + i, "codex", "gpt-5", "fix", 3600, tokens=500) for i in range(5)]
        recs += [self.rec(20, "claude", "opus", "write", 3600)]
        recs += [self.rec(30, "claude", "opus", "fix", 40 * 86400)]   # older than 30 days: left out
        f = os.path.join(tempfile.mkdtemp(), "agents-records.json")
        write_json(f, {"files": {}, "records": {r["id"]: r for r in recs}})
        out = studio.agents(f)
        self.assertEqual(out["records"], 11)
        self.assertEqual(out["columns"], ["claude · opus", "codex · gpt-5"])
        fix = next(r for r in out["rows"] if r["kind"] == "fix")
        self.assertEqual(fix["cells"]["claude · opus"]["finished"], 4)
        self.assertEqual(fix["best"], "codex · gpt-5")
        write = next(r for r in out["rows"] if r["kind"] == "write")
        self.assertIsNone(write["best"])   # one record is not enough
        self.assertEqual([r["kind"] for r in out["rows"]], ["fix", "write"])
        self.assertEqual(len(out["recent"]), 11)

    def test_no_cache(self):
        out = studio.agents("/nonexistent/agents-records.json")
        self.assertEqual(out["records"], 0)
        self.assertEqual(out["rows"], [])


class Evals(unittest.TestCase):
    def test_runs_scores_leaders_catalog(self):
        d = tempfile.mkdtemp()
        write_json(os.path.join(d, "catalog.json"), {"benchmarks": [{"folder": "gsm8k", "group": "Math"}, {"folder": "mmlu", "group": "Knowledge"},
                                                                   {"folder": "math", "group": "Math"}]})
        c = sqlite3.connect(os.path.join(d, "evals.db"))
        c.executescript("""CREATE TABLE runs (id TEXT PRIMARY KEY, task TEXT, task_version TEXT, model TEXT, status TEXT, started TEXT, finished TEXT,
              cost REAL, samples_total INTEGER, samples_done INTEGER, error TEXT, where_run TEXT, agent TEXT, set_name TEXT);
            CREATE TABLE scores (run_id TEXT, scorer TEXT, metric TEXT, value REAL, PRIMARY KEY (run_id, scorer, metric));""")
        c.executemany("INSERT INTO runs (id, task, model, status, started, cost) VALUES (?,?,?,?,?,?)",
                      [("r1", "gsm8k", "a", "done", "2026-11-01", 0.1), ("r2", "gsm8k", "b", "done", "2026-11-02", 0.2),
                       ("r3", "gsm8k", "a", "done", "2026-11-03", 0.1), ("r4", "gsm8k", "c", "failed", "2026-11-04", None)])
        c.executemany("INSERT INTO scores VALUES (?,?,?,?)", [("r1", "match", "accuracy", 0.5), ("r1", "match", "stderr", 0.1),
                                                             ("r2", "match", "accuracy", 0.7), ("r3", "match", "accuracy", 0.9)])
        c.commit()
        c.close()
        out = studio.evals(d)
        self.assertEqual(out["counts"], {"done": 3, "failed": 1})
        self.assertEqual(out["runs"][0]["id"], "r4")
        self.assertEqual(out["runs"][3]["scores"], [{"scorer": "match", "metric": "accuracy", "value": 0.5}])
        self.assertEqual(out["leaders"], [{"task": "gsm8k", "models": [{"model": "a", "value": 0.9}, {"model": "b", "value": 0.7}]}])
        self.assertEqual(out["catalog"]["count"], 3)
        self.assertEqual(out["catalog"]["groups"][0], {"name": "Math", "count": 2})

    def test_empty(self):
        out = studio.evals(tempfile.mkdtemp())
        self.assertEqual(out["runs"], [])
        self.assertIsNone(out["catalog"])


class Train(unittest.TestCase):
    def test_empty_says_how_to_start(self):
        out = studio.train(tempfile.mkdtemp())
        self.assertEqual(out["jobs"], [])
        self.assertIn("template", out["note"])

    def test_jobs_datasets_models(self):
        sup = tempfile.mkdtemp()
        write_json(os.path.join(sup, "studio-train/jobs.json"), [{"id": "j1", "startedAt": "2026-12-01"}, {"id": "j2", "startedAt": "2026-12-02"}])
        write_json(os.path.join(sup, "studio-train/datasets.json"), [{"name": "d", "createdAt": "2026-12-01"}])
        write_json(os.path.join(sup, "studio-registry.json"), [{"name": "m", "version": 2}, {"name": "m", "version": 1}])
        out = studio.train(sup)
        self.assertEqual([j["id"] for j in out["jobs"]], ["j2", "j1"])
        self.assertEqual([m["version"] for m in out["models"]], [1, 2])
        self.assertIsNone(out["note"])


if __name__ == "__main__":
    unittest.main()

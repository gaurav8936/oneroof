"""roof-bridge 0.14.0 · the iPad's SANDBOX places (LAB-ONEROOF-IPAD v5): Emulator, Trials, Learn.
Temporary folders only. python3 -m unittest discover -s bridge/tests"""
import json
import os
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))
import sandbox  # noqa: E402


def write_json(path, data):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        json.dump(data, f)


class Emulator(unittest.TestCase):
    def setUp(self):
        self.refs = tempfile.mkdtemp()
        root = os.path.join(self.refs, "acme-2015")
        write_json(os.path.join(root, "system.yaml"), {"id": "acme-2015", "name": "Acme 2015", "regulators": ["CPUC"], "read_only": True})
        write_json(os.path.join(root, "intake/use_cases.json"), {"use_cases": [{"id": "uc1", "title": "Dockets"}]})
        os.makedirs(os.path.join(root, "data/dockets"))
        for n in ("a", "b"):
            open(os.path.join(root, "data/dockets", n), "w").close()
        os.makedirs(os.path.join(root, "recipes"))
        open(os.path.join(root, "recipes/r.yaml"), "w").close()
        self.support = tempfile.mkdtemp()
        write_json(os.path.join(self.support, "emulator-state/acme-2015/state.json"), {
            "cases": [{"id": "c1", "created_at": 1, "state": "done", "run": {"mode": "emulator", "ms": 10}},
                      {"id": "c2", "created_at": 2, "state": "needs_review", "steps": [{"role": "matcher", "model": "m", "status": "ok", "ms": 5}],
                       "run": {"mode": "emulator", "ms": 20, "cost_usd": 0}}],
            "audit": [{"seq": 1, "kind": "intake"}, {"seq": 2, "kind": "case_run"}], "eval_runs": [1]})

    def test_project_and_saved_state(self):
        roots = sandbox.project_roots((self.refs,))
        out = sandbox.emulator(self.support, roots)
        p = out["projects"][0]
        self.assertEqual(p["name"], "Acme 2015")
        self.assertEqual(p["useCases"][0]["id"], "uc1")
        self.assertEqual(p["data"], {"dockets": 2})
        self.assertEqual(p["recipes"], 1)
        self.assertEqual([c["id"] for c in p["cases"]], ["c2", "c1"])   # newest first
        self.assertEqual(p["cases"][0]["steps"][0]["role"], "matcher")
        self.assertEqual([a["seq"] for a in p["audit"]], [2, 1])
        self.assertEqual(p["evalRuns"], 1)
        self.assertTrue(p["saved"])

    def test_yaml_system_file(self):
        root = os.path.join(self.refs, "plain")
        os.makedirs(root)
        with open(os.path.join(root, "system.yaml"), "w") as f:
            f.write("id: plain\nname: 'Plain one'\nregulators:\n  - X\n")
        p = sandbox.project(root)
        self.assertEqual(p["name"], "Plain one")

    def test_no_projects(self):
        self.assertIn("references", sandbox.emulator(self.support, {})["note"])


class Trials(unittest.TestCase):
    def setUp(self):
        self.support = tempfile.mkdtemp()
        base = os.path.join(self.support, "trial-runs")
        for n, at, failed in ((1, "2026-12-01T00:00:00Z", 2), (2, "2026-12-02T00:00:00Z", 0)):
            write_json(os.path.join(base, "acme-2015-aaaa", "%d.json" % n), {
                "number": n, "at": at, "passed": 3 - failed, "failed": failed, "total": 3, "mode": "mock", "project": {"name": "Acme 2015"},
                "scenarios": [{"code": "S-01", "id": "s1", "result": "pass", "expectations": [{"result": "pass"}]},
                              {"code": "F-01", "id": "f1", "result": "fail" if failed else "pass",
                               "expectations": [{"result": "fail", "text": "escalates"}] if failed else []}]})
        write_json(os.path.join(base, "old-bbbb", "1.json"), {"number": 1, "at": "2026-11-01T00:00:00Z", "project": {"name": "Old"}})
        open(os.path.join(base, "acme-2015-aaaa", "notes.txt"), "w").close()

    def test_newest_project_and_run(self):
        out = sandbox.trials(self.support)
        self.assertEqual([p["key"] for p in out["projects"]], ["acme-2015-aaaa", "old-bbbb"])
        self.assertEqual([r["number"] for r in out["projects"][0]["runs"]], [2, 1])
        self.assertEqual(out["run"]["number"], 2)
        self.assertEqual(len(out["run"]["scenarios"]), 2)
        self.assertTrue(out["run"]["scenarios"][1]["fault"])

    def test_one_run_with_failures(self):
        run = sandbox.trials(self.support, "acme-2015-aaaa", 1)["run"]
        self.assertEqual(run["failed"], 2)
        self.assertEqual(run["scenarios"][1]["failedExpectations"], ["escalates"])

    def test_none(self):
        self.assertIn("No trial", sandbox.trials(tempfile.mkdtemp())["note"])


class StartTrial(unittest.TestCase):
    def test_mock_run_in_background(self):
        calls = []
        exe = os.path.join(tempfile.mkdtemp(), "oneroof-trials")
        open(exe, "w").close()
        out = sandbox.start_trial(None, "smoke", roots={"acme-2015": "/refs/acme-2015"}, bins=(exe,), popen=lambda c, **k: calls.append(c))
        self.assertEqual(out["mode"], "mock")
        self.assertEqual(calls[0][:4], [exe, "run", "--project", "/refs/acme-2015"])
        self.assertIn("mock", calls[0])
        self.assertEqual(calls[0][-2:], ["--set", "smoke"])

    def test_refuses(self):
        with self.assertRaises(ValueError):
            sandbox.start_trial(None, None, roots={}, bins=(), popen=lambda c, **k: None)
        with self.assertRaises(ValueError):
            sandbox.start_trial(None, "a b;rm", roots={"x": "/x"}, bins=(__file__,), popen=lambda c, **k: None)
        with self.assertRaises(ValueError):
            sandbox.start_trial(None, None, roots={"x": "/x"}, bins=("/nonexistent",), popen=lambda c, **k: None)


class Learn(unittest.TestCase):
    def test_catalog(self):
        p = os.path.join(tempfile.mkdtemp(), "catalog.json")
        write_json(p, {"title": "AE", "counts": {"cards": 2}, "bands": [{"id": "context", "title": "Context", "tracks": ["foundations"], "start_here": ["a"]}],
                       "cards": [{"slug": "a", "name": "a", "kind": "Lesson", "track": "foundations", "status": "active", "est_seconds": 60},
                                 {"slug": "b", "name": "b", "kind": "Rule", "status": "retired"}]})
        out = sandbox.learn(p)
        self.assertEqual([c["slug"] for c in out["cards"]], ["a"])   # retired cards left out
        self.assertEqual(out["bands"][0]["tracks"], ["foundations"])
        self.assertEqual(out["bands"][0]["startHere"], ["a"])
        self.assertTrue(out["web"].startswith("https://"))

    def test_missing(self):
        self.assertEqual(sandbox.learn("/nonexistent.json")["cards"], [])


if __name__ == "__main__":
    unittest.main()

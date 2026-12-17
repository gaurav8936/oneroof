"""ONR-96 · roof-bridge 0.21.0 (buildmore.py): QA › Run, Train › Router, Factory › Agent runs."""
import json
import os
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))
import buildmore  # noqa: E402


def w(path, obj):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        f.write(obj if isinstance(obj, str) else json.dumps(obj))


class QATests(unittest.TestCase):
    def setUp(self):
        self.t = tempfile.mkdtemp()
        os.environ.pop("ONEROOF_QA_DIR", None)
        q = os.path.join(self.t, "qa")
        w(os.path.join(q, "plans/p1.json"), {"id": "p1", "title": "Plan one", "summary": "s", "project": "ONR-X",
                                              "initiative": "I1", "issues": ["ONR-1"], "context": [],
                                              "scenarios": [{"id": "a", "title": "A", "area": "resume", "steps": ["x"], "expected": "y"},
                                                            {"id": "b", "title": "B", "area": "keys", "steps": [], "expected": "z", "drivesUI": True}]})
        w(os.path.join(q, "plans/bad.json"), "{not json")
        w(os.path.join(q, "runs/r1/run.json"), {"id": "r1", "planId": "p1", "planTitle": "Plan one", "project": "ONR-X",
                                                 "initiative": "I1", "sessionId": "roof-1", "startedAt": "2026-12-16T10:00:00Z",
                                                 "scenarioCount": 2, "scenarios": [{"id": "a", "title": "A", "area": "resume", "steps": [], "expected": ""},
                                                                                   {"id": "b", "title": "B", "area": "keys", "steps": [], "expected": ""}]})
        w(os.path.join(q, "runs/r1/results.jsonl"),
          '{"scenario":"a","verdict":"pass","summary":"ok"}\n\nnot json\n{"scenario":"zz","verdict":"fail","summary":"typo"}\n'
          '{"scenario":"b","verdict":"maybe","summary":"bad verdict"}\n')
        w(os.path.join(q, "runs/r2/run.json"), {"id": "r2", "planId": "p1", "planTitle": "Plan one", "project": "OTHER",
                                                 "startedAt": "2026-12-16T12:00:00Z", "scenarioCount": 2})

    def test_a_retest_replaces_the_first_result(self):
        """Review R1 #7: QARun keeps the last line per scenario; counts and rows follow it."""
        w(os.path.join(self.t, "qa/runs/r3/run.json"), {"id": "r3", "planId": "p1", "startedAt": "2026-12-16T11:00:00Z",
                                                         "scenarioCount": 1, "scenarios": [{"id": "a", "title": "A", "area": "resume"}]})
        w(os.path.join(self.t, "qa/runs/r3/results.jsonl"),
          '{"scenario":"a","verdict":"fail","summary":"first"}\n{"scenario":"a","verdict":"pass","summary":"retest"}\n')
        run = next(r for r in buildmore.qa(self.t)["runs"] if r["id"] == "r3")
        self.assertEqual(len(run["results"]), 1)
        self.assertEqual(run["results"][0]["summary"], "retest")
        self.assertEqual((run["counts"]["pass"], run["counts"]["fail"], run["pending"]), (1, 0, 0))

    def test_plans_runs_counts(self):
        out = buildmore.qa(self.t)
        self.assertEqual([p["id"] for p in out["plans"]], ["p1"])
        self.assertEqual(out["plans"][0]["areas"], ["keys", "resume"])
        self.assertTrue(out["plans"][0]["scenarios"][1]["drivesUI"])
        self.assertEqual([r["id"] for r in out["runs"]], ["r2", "r1"])   # newest first
        r1 = out["runs"][1]
        self.assertEqual(r1["counts"]["pass"], 1)
        self.assertEqual(r1["counts"]["fail"], 0)            # the typo scenario never counts
        self.assertEqual([u["scenario"] for u in r1["unknown"]], ["zz"])
        self.assertEqual(r1["pending"], 1)
        self.assertFalse(r1["finished"])
        self.assertEqual(out["filters"]["projects"], ["ONR-X", "OTHER"])

    def test_old_run_without_snapshot_counts_any_result(self):
        w(os.path.join(self.t, "qa/runs/r2/results.jsonl"), '{"scenario":"zz","verdict":"fail","summary":"x"}\n')
        r2 = buildmore.qa(self.t)["runs"][0]
        self.assertEqual(r2["counts"]["fail"], 1)
        self.assertEqual(r2["unknown"], [])

    def test_filters(self):
        self.assertEqual([r["id"] for r in buildmore.qa(self.t, project="ONR-X")["runs"]], ["r1"])
        self.assertEqual([r["id"] for r in buildmore.qa(self.t, initiative="I1")["runs"]], ["r1"])
        r1 = buildmore.qa(self.t, project="ONR-X", area="keys")["runs"][0]
        self.assertEqual(r1["results"], [])
        r1 = buildmore.qa(self.t, project="ONR-X", verdict="pass")["runs"][0]
        self.assertEqual([x["scenario"] for x in r1["results"]], ["a"])
        self.assertEqual(r1["results"][0]["area"], "resume")

    def test_empty(self):
        out = buildmore.qa(tempfile.mkdtemp())
        self.assertEqual(out["runs"], [])
        self.assertIn("No QA plan", out["note"])


class RouterTests(unittest.TestCase):
    def test_no_router(self):
        t = tempfile.mkdtemp()
        out = buildmore.router(t, os.path.join(t, "proj"))
        self.assertIsNone(out["router"])
        self.assertIn("Train", out["note"])
        self.assertIsNone(buildmore.router(t, None)["router"])

    def test_router_read(self):
        t = tempfile.mkdtemp()
        proj = os.path.join(t, "proj")
        os.makedirs(proj)
        w(os.path.join(proj, "train/registry/router.json"), {"trainedAt": "2026-12-16", "sources": ["r1"], "thresholds": {"canaryN": 20},
            "steps": [{"step": "triage", "taskType": "classify", "incumbent": "m0",
                       "candidates": [{"model": "m1", "n": 30, "passes": 25, "invalid": 1, "lcb": 0.7, "meanCost": 0.01,
                                       "medianLatency": 1.2, "state": "canary"}, "junk"]}],
            "fitness": [{"step": "triage", "model": "m1", "from": "shadow", "to": "canary", "n": 30, "lcb": 0.7, "at": "x", "why": "y"}]})
        w(os.path.join(proj, "train/registry/router-exam.json"), [{"step": "triage", "rows": []}])
        out = buildmore.router(t, proj)
        self.assertEqual(out["router"]["steps"][0]["candidates"][0]["state"], "canary")
        self.assertEqual(len(out["router"]["steps"][0]["candidates"]), 1)
        self.assertEqual(out["router"]["fitness"][0]["to"], "canary")
        self.assertEqual(len(out["exams"]), 1)

    def test_read_only_project_uses_support_copy(self):
        t = tempfile.mkdtemp()
        proj = os.path.join(t, "ref")
        w(os.path.join(proj, "system.yaml"), "name: x\nread_only: true\n")
        self.assertEqual(buildmore.router_folder(proj, t), os.path.join(t, "studio-train/router/ref"))


class DesignRunTests(unittest.TestCase):
    def test_read_only_json_system_yaml_uses_support_copy(self):
        """Review R1 #5: references write system.yaml as JSON ("read_only": true,)."""
        t = tempfile.mkdtemp()
        proj = os.path.join(t, "acme")
        w(os.path.join(proj, "system.yaml"), '{\n  "name": "acme",\n  "read_only": true,\n  "x": 1\n}\n')
        self.assertEqual(buildmore.router_folder(proj, t), os.path.join(t, "studio-train/router/acme"))
        w(os.path.join(proj, "system.yaml"), '{"read_only": false}')
        self.assertEqual(buildmore.router_folder(proj, t), os.path.join(proj, "train/registry"))

    def test_runs(self):
        t = tempfile.mkdtemp()
        w(os.path.join(t, "agent-design-runs/run-1/run.json"), {"title": "Support bot", "state": "staged"})
        w(os.path.join(t, "agent-design-runs/run-1/escalations.json"), [])
        w(os.path.join(t, "agent-design-runs/run-1/adjudicator-decisions.json"), [])
        out = buildmore.design_runs(t)
        self.assertEqual(out["runs"][0]["title"], "Support bot")
        self.assertEqual(out["runs"][0]["escalations"], 1)
        self.assertEqual(out["runs"][0]["decisions"], 1)
        self.assertIn("No agent design run", buildmore.design_runs(tempfile.mkdtemp())["note"])


if __name__ == "__main__":
    unittest.main()

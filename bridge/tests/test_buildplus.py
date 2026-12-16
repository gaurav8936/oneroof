"""ONR-IPHONE · roof-bridge 0.20.0 (buildplus.py): the iPad's Tools, Experiments and Settings › Connectors."""
import json
import os
import re
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))
import buildplus  # noqa: E402

REPO = os.path.dirname(os.path.dirname(HERE))


class BuildPlusTests(unittest.TestCase):
    def test_built_in_ids_match_the_mac(self):
        runner = open(os.path.join(REPO, "app/Sources/OneRoofCore/Tools/ToolRunner.swift")).read()
        human = open(os.path.join(REPO, "app/Sources/OneRoofCore/Tools/HumanTools.swift")).read()
        mac = re.findall(r'ToolContract\(id: "(oneroof\.[a-z_]+)"', runner)
        self.assertEqual(sorted(mac), sorted(i for i, *_ in buildplus.BUILT_IN))
        self.assertEqual(sorted(re.findall(r'tool\("([a-z]+)", "', human)), sorted(u for u, *_ in buildplus.HUMAN))

    def test_services_match_the_mac(self):
        src = open(os.path.join(REPO, "app/Sources/OneRoofCore/Tools/Connections.swift")).read()
        line = re.search(r"case gmail, .*", src).group(0)
        raws = [m.group(2) or m.group(1) for m in re.finditer(r'(\w+)(?: = "([\w-]+)")?', line.replace("case ", "", 1))]
        self.assertEqual(sorted(raws), sorted(buildplus.SERVICES))

    def test_example_experiment_file_reads(self):
        f = buildplus.experiment_file(os.path.join(REPO, "app/Resources/evals/experiments/example.experiment.yaml"), "example")
        self.assertEqual(f["id"], "example-proposal-generate-html")
        self.assertEqual(f["taskType"], "generate-html")
        self.assertEqual(len(f["models"]), 3)
        self.assertEqual(f["maxUSD"], 0.25)

    def test_run_folder_and_starter_connectors(self):
        with tempfile.TemporaryDirectory() as d:
            run = os.path.join(d, "evals/experiments/x1")
            os.makedirs(run)
            json.dump({"id": "x1", "title": "X", "system": {"name": "s", "step": "st"}, "repeats": 2,
                       "models": [{"id": "a", "incumbent": True}, {"id": "b"}]}, open(os.path.join(run, "experiment.json"), "w"))
            open(os.path.join(run, "requests.jsonl"), "w").write('{"id":"r1"}\n{"id":"r2"}\n')
            json.dump({"cells": 8, "scored": 8, "incumbent": "a", "pareto_front": ["b"], "total_cost_usd": 0.1,
                       "models": {"b": {"pass_rate": 0.9}}, "per_request": {"r1": {"best": "b"}}}, open(os.path.join(run, "summary.json"), "w"))
            page = buildplus.experiments(d, None, [])
            self.assertEqual([r["id"] for r in page["runs"]], ["x1"])
            r = page["runs"][0]
            self.assertEqual((r["requests"], r["expected"]), (2, 8))
            self.assertTrue(next(m for m in r["models"] if m["model"] == "b")["onFront"])
            self.assertEqual(buildplus.experiment_run(d, "x1")["perRequest"][0]["best"], "b")
            self.assertIsNone(buildplus.experiment_run(d, "../x1"))
            c = buildplus.connections(d)
            self.assertTrue(c["starter"])
            self.assertIn("sqlite-example", [x["id"] for x in c["connections"]])
            t = buildplus.tools(d, None)
            self.assertEqual(t["groups"][0]["name"], "Built in")


if __name__ == "__main__":
    unittest.main()

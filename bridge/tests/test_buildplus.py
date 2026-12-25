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

    def test_real_contracts_and_conversations(self):
        """Review R1 (agy #1): oneroof:tools@1 keeps approval and cost nested; conversations are titled by `name`."""
        t = buildplus.tools(tempfile.mkdtemp(), os.path.join(REPO, "examples/proposal-desk"))
        mine = {x["id"]: x for g in t["groups"] if g["name"] == "This project" for x in g["tools"]}
        price = next(x for x in mine.values() if "price" in x["id"])
        self.assertEqual((price["approval"], price["cost"]), ("none", "free"))
        v = buildplus.tools(tempfile.mkdtemp(), os.path.join(REPO, "examples/vendor-renewals"))
        sides = {x["sideEffects"] for g in v["groups"] if g["name"] == "This project" for x in g["tools"]}
        self.assertIn("write", sides)
        self.assertIn("Renew by chat: choose → ask → confirm → register", [c["title"] for c in v["conversations"]])

    def test_projects_list(self):
        """Review R1 (agy #2): the reference, the bundled example desks, then your own projects."""
        with tempfile.TemporaryDirectory() as mine:
            plist = buildplus.projects({"acme-2015": os.path.join(REPO, "references/acme-2015")},
                                       {"studio.projects": json.dumps([{"name": "Mine", "path": mine}, {"name": "Gone", "path": "/nonexistent"}])},
                                       examples_dir=os.path.join(REPO, "examples"))
            ids = [p["id"] for p in plist]
            self.assertEqual(ids[0], "acme-2015")
            self.assertIn("proposal-desk", ids)
            self.assertIn("vendor-renewals", ids)
            self.assertEqual(plist[-1]["name"], "Mine")
            self.assertEqual(len(ids), len(set(ids)))
            self.assertEqual(buildplus.project_path(plist, "vendor-renewals"), os.path.join(REPO, "examples/vendor-renewals"))
            self.assertEqual(buildplus.project_path(plist, "nope"), plist[0]["path"])

    def test_project_experiments_follow_the_project(self):
        """Review R1 (codex #2): a project's experiment files show for that project only, beside the shared examples."""
        with tempfile.TemporaryDirectory() as d:
            a, b = os.path.join(d, "a"), os.path.join(d, "b")
            for root, eid in ((a, "only-a"), (b, "only-b")):
                os.makedirs(os.path.join(root, "experiments"))
                open(os.path.join(root, "experiments", eid + ".experiment.yaml"), "w").write("id: %s\ntitle: T\n" % eid)
            ex = [os.path.join(REPO, "examples/proposal-desk/experiments")]
            ida = [f["id"] for f in buildplus.experiments(d, a, ex)["files"]]
            idb = [f["id"] for f in buildplus.experiments(d, b, ex)["files"]]
            self.assertIn("only-a", ida); self.assertNotIn("only-b", ida)
            self.assertIn("only-b", idb); self.assertNotIn("only-a", idb)
            self.assertIn("proposal-desk-classify", ida)

    def test_run_key_is_the_folder(self):
        """Review R1 (agy #3): two runs of one experiment differ by folder, and the detail opens that exact folder."""
        with tempfile.TemporaryDirectory() as d:
            for folder, best in (("x1", "a"), ("x1-run2", "b")):
                run = os.path.join(d, "evals/experiments", folder)
                os.makedirs(run)
                json.dump({"id": "x1", "models": ["a", "b"]}, open(os.path.join(run, "experiment.json"), "w"))
                json.dump({"per_request": {"r1": {"best": best}}}, open(os.path.join(run, "summary.json"), "w"))
            keys = sorted(r["key"] for r in buildplus.experiments(d, None, [])["runs"])
            self.assertEqual(keys, ["x1", "x1-run2"])
            self.assertEqual(buildplus.experiment_run(d, "x1-run2")["perRequest"][0]["best"], "b")
            self.assertEqual(buildplus.experiment_run(d, "x1")["perRequest"][0]["best"], "a")

    def test_connector_registry_rules(self):
        """Review R1 (codex #3, #4): a malformed entry is skipped (never breaks Tools or Settings), an empty allow list is
        kept and allows no project, and connector tools show only where they may be used."""
        with tempfile.TemporaryDirectory() as d:
            ok = {"status": "ok", "detail": "fine"}
            json.dump({"connections": [
                {"service": "http", "title": "no id"},
                {"id": "any", "service": "http", "health": ok},
                {"id": "none", "service": "http", "allowed": [], "health": ok},
                {"id": "omitted", "service": "http", "health": ok},
                {"id": "byname", "service": "http", "allowed": ["proj-a"], "health": ok},
                {"id": "bypath", "service": "http", "allowed": [os.path.join(d, "proj-b")], "health": ok},
            ]}, open(os.path.join(d, "connections.yaml"), "w"))
            c = buildplus.connections(d)
            ids = [x["id"] for x in c["connections"]]
            self.assertEqual(ids, ["any", "none", "omitted", "byname", "bypath"])
            self.assertEqual(next(x for x in c["connections"] if x["id"] == "none")["allowed"], [])
            self.assertEqual(next(x for x in c["connections"] if x["id"] == "omitted")["allowed"], ["*"])

            def conn_tools(project):
                return sorted(x["id"] for g in buildplus.tools(d, project)["groups"] if g["name"] == "Connectors" for x in g["tools"])
            a, b = os.path.join(d, "proj-a"), os.path.join(d, "proj-b")
            os.makedirs(a); os.makedirs(b)
            self.assertEqual(conn_tools(a), ["connector.any", "connector.byname", "connector.omitted"])
            self.assertEqual(conn_tools(b), ["connector.any", "connector.bypath", "connector.omitted"])
            self.assertEqual(conn_tools(None), ["connector.any", "connector.omitted"])

    def test_settings_connectors_pane(self):
        """Review R1 (agy #4, codex #4): rows keyed by id with the title as written; a malformed entry never blanks it."""
        import parity
        with tempfile.TemporaryDirectory() as d:
            json.dump({"connections": [{"service": "github"}, {"id": "gh", "service": "github", "title": "GitHub"},
                                       {"id": "gh2", "service": "github", "title": "GitHub"}]}, open(os.path.join(d, "connections.yaml"), "w"))
            pane = next(p for p in parity.settings({}, linear_key="/nonexistent", support=d)["panes"] if p["name"] == "Connectors")
            self.assertEqual([i["key"] for i in pane["items"]], ["connector.gh", "connector.gh2"])
            self.assertEqual({i["label"] for i in pane["items"]}, {"GitHub"})


    def test_connector_records_r2(self):
        """Review R2 (codex #2, #3): non-string ids or services are skipped; a present non-list `allowed` allows nothing."""
        import parity
        with tempfile.TemporaryDirectory() as d:
            ok = {"status": "ok"}
            json.dump({"connections": [
                {"id": 7, "service": "http", "health": ok},
                {"id": "arr", "service": ["http"], "health": ok},
                {"id": "nul", "service": "http", "allowed": None, "health": ok},
                {"id": "str", "service": "http", "allowed": "foo", "health": ok},
                {"id": "obj", "service": "http", "allowed": {"a": 1}, "health": ok},
                {"id": "star", "service": "http", "allowed": ["*"], "health": ok},
                {"id": "omitted", "service": "http", "health": ok},
            ]}, open(os.path.join(d, "connections.yaml"), "w"))
            self.assertEqual([c["id"] for c in buildplus.connections(d)["connections"]], ["nul", "str", "obj", "star", "omitted"])
            other = os.path.join(d, "other"); os.makedirs(other)
            got = sorted(x["id"] for g in buildplus.tools(d, other)["groups"] if g["name"] == "Connectors" for x in g["tools"])
            self.assertEqual(got, ["connector.omitted", "connector.star"])
            pane = next(p for p in parity.settings({}, linear_key="/nonexistent", support=d)["panes"] if p["name"] == "Connectors")
            self.assertEqual(len(pane["items"]), 5)


if __name__ == "__main__":
    unittest.main()

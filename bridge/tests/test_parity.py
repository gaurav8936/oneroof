"""roof-bridge 0.15.0 · the iPad's full-parity pieces (LAB-ONEROOF-IPAD v6): every Settings pane, the Workbench map.
python3 -m unittest discover -s bridge/tests"""
import json
import os
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))
import parity  # noqa: E402

REPO = os.path.dirname(os.path.dirname(HERE))


class Settings(unittest.TestCase):
    def test_panes_and_secrets(self):
        blob = json.dumps({"lookName": "mintGarden", "notifyDone": True, "apiToken": "s3cret", "projectsPath": "/p",
                           "hostedConnections": [{"name": "x", "apiKey": "k"}], "somethingNew": 1}).encode()
        out = parity.settings({"settings": blob, "evals.howto.done": True}, linear_key="/nonexistent")
        panes = {p["name"]: {i["key"]: i["value"] for i in p["items"]} for p in out["panes"]}
        self.assertEqual([p["name"] for p in out["panes"]], parity.PANES)
        self.assertEqual(panes["Appearance"]["lookName"], "mintGarden")
        self.assertEqual(panes["Notifications"]["notifyDone"], True)
        self.assertEqual(panes["Foundations"]["projectsPath"], "/p")
        self.assertEqual(panes["General"]["somethingNew"], 1)            # an unknown key still shows
        self.assertNotIn("apiToken", json.dumps(out))                     # a secret key is left out
        self.assertEqual(panes["Seats & accounts"]["hostedConnections"][0]["apiKey"], "•••")
        self.assertEqual(panes["Linear"]["apiKeyOnThisMac"], False)
        self.assertEqual(panes["Evals"]["evals.howto.done"], True)
        self.assertTrue(out["read"])

    def test_no_domain(self):
        out = parity.settings({}, linear_key="/nonexistent", support="/nonexistent")
        self.assertFalse(out["read"])
        self.assertEqual(len(out["panes"]), 13)   # 0.20.0: + Connectors


class Workbench(unittest.TestCase):
    def test_reference_project(self):
        out = parity.workbench(os.path.join(REPO, "references/acme-2015"))
        self.assertTrue(out["readOnly"])
        ids = [r["id"] for r in out["recipes"]]
        self.assertIn("docket-change-to-action", ids)
        r = out["recipes"][ids.index("docket-change-to-action")]
        labels = [b["label"] for b in r["blocks"]]
        self.assertEqual(labels[0], "cutter")
        self.assertIn("review", labels)                                  # the gate is a person block
        block_ids = {b["id"] for b in r["blocks"]}
        for w in r["wires"]:
            self.assertIn(w["from"], block_ids)
            self.assertIn(w["to"], block_ids)
        self.assertTrue(any(x["recipe"] == "docket-change-to-action" for x in out["routes"]))
        self.assertEqual(out["intake"][0]["id"], "intake.schema")

    def test_bad_and_missing_files(self):
        root = tempfile.mkdtemp()
        os.makedirs(os.path.join(root, "recipes"))
        with open(os.path.join(root, "recipes/bad.yaml"), "w") as f:
            f.write("not: json")
        with open(os.path.join(root, "recipes/x.layout.json"), "w") as f:
            f.write("{}")
        self.assertEqual(parity.workbench(root)["recipes"], [])
        self.assertEqual(parity.workbench("/nonexistent")["recipes"], [])


class IPadParity(unittest.TestCase):
    """The release gate's check (ios/parity-check.py): every Mac place and Settings pane is on the iPad."""
    def test_parity(self):
        import subprocess
        p = subprocess.run([sys.executable, os.path.join(REPO, "ios/parity-check.py")], capture_output=True, text=True)
        self.assertEqual(p.returncode, 0, p.stdout[-600:])
        self.assertIn("PARITY", p.stdout)


if __name__ == "__main__":
    unittest.main()

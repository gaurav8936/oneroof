"""ONR-100 · roof-bridge 0.22.0 (buildparked.py): Agents › Architecture, Evals › Models, Intake › Examples and Preview,
Emulator › The system / dataset / endpoints, BUILD › Capabilities."""
import json
import os
import sys
import tempfile
import unittest

HERE = os.path.dirname(__file__)
sys.path.insert(0, os.path.join(HERE, ".."))
import buildparked as bp  # noqa: E402
import gen_buildparked  # noqa: E402

EXAMPLES = os.path.join(HERE, "..", "..", "examples")


def port(name, type_, values=None):
    p = {"name": name, "type": type_}
    if values:
        p["values"] = values
    return p


RECIPE = {
    "recipe": "r1", "name": "Plan and write", "budget": {"minutes": 2},
    "roles": {"planner": {"by": "model", "agent": "pl", "task_type": "plan", "does": "split"},
              "writer": {"by": "model", "agent": "wr", "model": "big"},
              "checks": {"by": "code", "command": ["python3", "c.py"], "timeout": 5}},
    "stages": [{"id": "plan", "role": "planner", "inputs": [port("request", "request")],
                "outputs": [port("parts", "scope"), port("result", "result", ["ok", "escalate"])]},
               {"id": "write", "role": "writer", "inputs": [port("parts", "scope")], "outputs": [port("text", "document")]},
               {"id": "check", "role": "checks", "inputs": [port("text", "document"), port("rubric", "fields")],
                "outputs": [port("verdict", "label")]}],
    "transitions": [{"from": "write", "to": "review", "when": {"output": "result", "equals": "escalate"}}],
    "gates": [{"id": "review", "asks": "the owner", "answers": ["approve", "reject"]}],
}


class ArchitectureTests(unittest.TestCase):
    def test_derive_matches_the_macs_rules(self):
        a = bp.derive(RECIPE, [{"id": "wr", "tools_context": ["the playbook"], "permissions": {"data_classes": ["public"]}}],
                      [{"id": "big", "cost_tier": "medium"}])
        ids = [r["id"] for r in a["roles"]]
        self.assertEqual(ids, ["orchestrator", "plan", "write", "check"])
        r = {x["id"]: x for x in a["roles"]}
        self.assertEqual([r[i]["kind"] for i in ids], ["orchestrator", "planner", "worker", "adjudicator"])
        self.assertEqual(r["write"]["fanOutOver"], "parts")             # a worker on the planner's scope runs once per part
        self.assertEqual(r["write"]["escalatesTo"], "review")          # the escalate transition
        self.assertEqual(r["plan"]["escalatesTo"], "review")           # else the first gate
        self.assertEqual(r["write"]["budget"], {"seconds": 60, "costUnits": 12, "retries": 1})   # medium tier: 3 × 4
        self.assertEqual(r["plan"]["budget"]["costUnits"], 4)          # unknown tier counts as low
        self.assertEqual(r["check"]["budget"], {"seconds": 5, "costUnits": 0, "retries": 1})
        self.assertEqual(r["check"]["tools"], ["python3", "c.py"])
        self.assertEqual(r["write"]["tools"], ["the playbook"])
        self.assertEqual(r["orchestrator"]["budget"]["seconds"], 120)
        self.assertEqual(r["orchestrator"]["budget"]["costUnits"], 16)
        self.assertEqual(a["problems"], ['check: input "rubric" is produced by no step'])
        self.assertEqual(r["plan"]["outputs"][1]["values"], ["ok", "escalate"])

    def test_problems_without_adjudicator_or_worker(self):
        rec = {"roles": {"p": {"task_type": "plan"}}, "stages": [{"id": "p", "role": "p"}]}
        self.assertEqual(bp.derive(rec)["problems"], ["no adjudicator: every quality call falls to a person", "no worker"])

    def test_levels_follow_the_wiring(self):
        lv = bp.levels(bp.derive(RECIPE))
        self.assertEqual(lv, [{"level": 1, "steps": ["plan"]}, {"level": 2, "steps": ["write"]}, {"level": 3, "steps": ["check"]}])

    @unittest.skipUnless(os.path.isdir(os.path.join(EXAMPLES, "proposal-desk")), "no examples in this checkout")
    def test_proposal_desk(self):
        plist = [{"id": n, "name": n, "path": os.path.join(EXAMPLES, n), "example": True, "readOnly": True}
                 for n in ("proposal-desk", "vendor-renewals")]
        out = bp.architecture(plist)
        self.assertEqual(out["project"], "proposal-desk")              # the Mac's fallback
        a = out["architecture"]
        self.assertEqual(a["recipeId"], "playbook-to-html")
        self.assertEqual(a["roles"][0]["kind"], "orchestrator")
        self.assertGreaterEqual(out["counts"]["adjudicator"], 1)
        self.assertTrue(out["agents"] and out["models"] and out["levels"])
        self.assertEqual(bp.architecture(plist, "vendor-renewals")["architecture"]["recipeId"], "contract-renewal")
        self.assertEqual({p["id"] for p in out["projects"]}, {"proposal-desk", "vendor-renewals"})

    def test_no_designable_project(self):
        t = tempfile.mkdtemp()
        out = bp.architecture([{"id": "x", "name": "x", "path": t}])
        self.assertIsNone(out["project"])
        self.assertIn("Proposal desk", out["note"])


class GeneratedDataTests(unittest.TestCase):
    @unittest.skipUnless(os.path.exists(gen_buildparked.SRC), "no app sources in this checkout")
    def test_json_matches_the_swift(self):
        with open(bp.DATA, encoding="utf-8") as f:
            self.assertEqual(json.load(f), gen_buildparked.build(), "run python3 bridge/gen_buildparked.py")

    def test_counts(self):
        d = bp._data()
        self.assertEqual(len(d["capabilities"]), 85)
        self.assertEqual({c["stage"] for c in d["capabilities"]}, set(bp.STAGES))
        self.assertTrue(all(c["evidence"] for c in d["capabilities"]))
        self.assertGreaterEqual(len(d["hosted"]), 20)


class ModelsTests(unittest.TestCase):
    def test_page(self):
        seats = [{"id": "Claude1", "agent": "claude", "label": "Claude1", "signedIn": True},
                 {"id": "Codex1", "agent": "codex", "label": "Codex1", "signedIn": False}]
        hosted = [{"provider": "fireworks", "hasKey": True}, {"provider": "together", "hasKey": False}]
        out = bp.models_page({}, seats, hosted)
        self.assertEqual([c["agent"] for c in out["closed"]], ["claude", "codex", "agy"])
        self.assertEqual(out["closed"][0]["accounts"][0]["signedIn"], True)
        self.assertEqual(len(bp.models_page({"enableGeminiCLI": True}, seats, hosted)["closed"]), 4)
        keys = {p["id"]: p["hasKey"] for p in out["providers"]}
        self.assertEqual(keys, {"openrouter": False, "together": False, "fireworks": True})
        fams = {f["name"]: f for f in out["families"]}
        self.assertEqual(out["families"][0]["name"], "GLM-5.3-Flash")
        self.assertTrue(fams["Kimi K2.7 Code"]["badge"].startswith("Kimi sub · $"))
        glm = fams["GLM-5.3-Flash"]["routes"]
        self.assertEqual([r["input"] for r in glm], sorted(r["input"] for r in glm))
        self.assertEqual(out["routes"], len(bp._data()["hosted"]))
        self.assertEqual(out["findings"][1]["title"], "Cost spreads across providers")
        self.assertIn("cheaper on input than", out["findings"][1]["body"])

    def test_new_verified_name_gets_a_card(self):
        d = {"hosted": [{"provider": "fireworks", "id": "x", "name": "New One", "input": 1.0, "output": 2.0, "verified": ""}],
             "families": [{"name": "Gone", "lab": "L", "note": "n", "subscription": None}]}
        f = bp.families(d)
        self.assertEqual([x["name"] for x in f], ["New One"])
        self.assertEqual(f[0]["badge"], "$1.00 / $2.00 per M")
        self.assertEqual(bp.fmt(0.05), "0.050")


class IntakeTests(unittest.TestCase):
    def contract(self, thr=0.85):
        uc = [{"id": "main", "title": "Main", "recipe": "r", "channels": ["rest"]},
              {"id": "held", "title": "Held", "channels": ["rest", "fax"]}]
        it = {"threshold": thr, "intents": [
            {"id": "review_doc", "use_case": "main", "keywords": ["please review", "review", "attached"],
             "examples": ["Please review the attached file.", "Can you review this?", "Look at my preview"]},
            {"id": "pay", "use_case": "held", "risk": "high", "restricted": True, "keywords": ["bank account"],
             "examples": ["Change the bank account."]}]}
        return bp.contract_from("Acme", uc, it)

    def test_scores_and_marks(self):
        c = self.contract()
        # three keywords: 1 − 0.4 × 0.55 × 0.45 = 0.901 ≥ 0.85 → recognised
        res = {r["example"]: r for r in bp.try_examples(c)}
        self.assertEqual(res["Please review the attached file."]["mark"], "✓")
        # "review" alone: 0.45 < 0.85, but the best guess is right → ≈
        self.assertEqual(res["Can you review this?"]["mark"], "≈")
        # "preview" is not the keyword "review" (a letter before it) → missed
        self.assertEqual(res["Look at my preview"]["mark"], "✕")
        self.assertEqual(res["Change the bank account."]["mark"], "≈")

    def test_problems(self):
        p = bp.problems(self.contract(thr=0.2))
        self.assertIn("intent pay needs at least 2 examples", p)
        self.assertIn("use case held: channels must be some of rest, upload, mailbox, webhook", p)
        self.assertIn("no out_of_scope intent: every system needs a real 'none of these'", p)
        self.assertIn("threshold must be between 0.3 and 0.99", p)
        self.assertEqual(self.contract()["intents"][1]["decision"], "person")   # restricted → person
        self.assertTrue(self.contract()["useCases"][1]["restricted"])            # no recipe → restricted

    def test_examples_page(self):
        snap = {"system": "acme-local", "systems": [], "useCases": [], "intents": [
            {"id": "a", "use_case": "u", "keywords": ["hello there"], "examples": ["hello there friend", "bye"]}], "threshold": 0.5}
        out = bp.intake_examples(snap)
        self.assertEqual(out["counts"], {"examples": 2, "recognised": 1, "guessed": 0, "missed": 1})
        self.assertIsNone(bp.intake_examples({"system": None, "note": "down"})["system"])

    def test_preview(self):
        sent = []
        s = {"id": "acme-local", "url": "http://x"}
        ans = bp.preview(s, "rest", "", "Please review", lambda u, b: sent.append((u, b)) or {"case_id": "c1", "reason": "r"})
        self.assertEqual(sent[0][0], "http://x/intake")
        self.assertEqual(sent[0][1]["sender"], "studio")
        self.assertEqual(ans["case_id"], "c1")
        self.assertEqual(bp.LAST_INTAKE["acme-local"]["case_id"], "c1")
        for ch, sender, text in (("fax", "", "x"), ("rest", "", "  "), ("mailbox", "nobody", "x")):
            with self.assertRaises(ValueError):
                bp.preview(s, ch, sender, text, lambda u, b: {})


class CapabilityTests(unittest.TestCase):
    def test_status_rules(self):
        snap = {"bodies": {"/health": {"ok": True}, "/intake/use-cases": {"use_cases": [{"channels": ["Mailbox"]}]},
                           "/control": {"llm_refinement": None}}, "sampleCase": {"id": "c9", "steps": [{"by": "Adjudicator"}]}}
        cap = lambda *ev: {"evidence": list(ev)}
        self.assertEqual(bp.status(cap({"kind": "endpoint", "path": "/health"}), snap, None)[0], "live")
        self.assertEqual(bp.status(cap({"kind": "endpoint", "path": "/audit"}, {"kind": "studio", "value": "X"}), snap, None),
                         ("studio", "One Roof: X"))
        self.assertEqual(bp.status(cap({"kind": "field", "path": "/control", "field": "llm_refinement"}), snap, None)[0], "unproven")
        self.assertEqual(bp.status(cap({"kind": "mentions", "path": "/intake/use-cases", "words": ["mailbox"]}), snap, None),
                         ("live", "/intake/use-cases mentions mailbox"))
        self.assertEqual(bp.status(cap({"kind": "caseMentions", "words": ["adjudicator"]}), snap, None),
                         ("live", "case c9 shows adjudicator"))
        self.assertEqual(bp.status(cap({"kind": "intake", "value": "input_safety.checks"}), snap, None),
                         ("unproven", "try a request in Intake to prove it"))
        self.assertEqual(bp.status(cap({"kind": "intake", "value": "input_safety.checks"}), snap,
                                   {"input_safety": {"checks": []}})[0], "live")
        self.assertEqual(bp.status(cap({"kind": "missing", "value": "LAB-1"}), snap, None), ("missing", "not in this system yet · LAB-1"))

    def test_place_counts(self):
        out = bp.capabilities("intake", None, {"bodies": {}, "sampleCase": None})
        self.assertEqual(out["counts"]["total"], 15)
        self.assertFalse(out["reachable"])
        self.assertEqual(out["counts"]["live"], 0)
        self.assertEqual(len(bp.capabilities("", None, {"bodies": {}})["capabilities"]), 85)
        with self.assertRaises(ValueError):
            bp.capabilities("nowhere", None, {})

    def test_snapshot_reads(self):
        seen = []

        def get(url):
            seen.append(url)
            if url.endswith("/cases?limit=50"):
                return True, {"cases": [{"id": "a", "steps": 0}, {"id": "b", "steps": 3}]}
            if url.endswith("/deploys"):
                return False, None
            return True, {"u": url}
        s = bp.snapshot("http://h", get)
        self.assertIn("/cases", s["bodies"])
        self.assertNotIn("/deploys", s["bodies"])
        self.assertIn("/audit", s["bodies"])                     # the query is dropped from the key
        self.assertEqual(s["sampleCase"], {"u": "http://h/cases/b"})
        self.assertEqual(len(seen), len(bp.READ_PATHS) + 1)


class EmulatorTests(unittest.TestCase):
    @unittest.skipUnless(os.path.isdir(os.path.join(EXAMPLES, "proposal-desk")), "no examples in this checkout")
    def test_parts(self):
        root = os.path.join(EXAMPLES, "proposal-desk")
        t = tempfile.mkdtemp()
        exe = os.path.join(t, "oneroof-trials")
        open(exe, "w").close()

        def run(cmd, **kw):
            self.assertEqual(cmd[1:4], ["check", "--project", root])
            with open(cmd[5], "w") as f:
                json.dump({"checks": ["X1"], "ok": False, "errors": 1, "warnings": 0, "coverage": ["a: 1 of 1"],
                           "problems": [{"id": "X3:x", "check": "X3", "severity": "error", "at": ["recipe:r"], "message": "bad"}]}, f)
        out = bp.emulator_parts([{"id": "pd", "name": "Proposal desk", "path": root}], None, [exe], run)
        self.assertEqual(out["project"], "pd")
        ck = out["system"]["checks"]
        self.assertTrue(ck["ran"])
        self.assertEqual(ck["problems"], [{"check": "X3", "severity": "error", "message": "bad", "at": ["recipe:r"]}])
        self.assertTrue(any(x["file"] == "system.yaml" and x["ok"] for x in out["system"]["layout"]))
        self.assertGreater(out["dataset"]["count"], 10)
        self.assertEqual(sum(out["dataset"]["byClass"].values()), out["dataset"]["count"])
        self.assertEqual(len(out["endpoints"]), len(bp.ENDPOINTS))
        modes = {r["mode"] for r in out["roles"]}
        self.assertIn("real code", modes)
        self.assertIn("recorded", modes)

    def test_no_checker(self):
        out = bp.cross_place("/nowhere", ["/no/such/bin"])
        self.assertFalse(out["ran"])
        self.assertIsNone(bp.emulator_parts([], None, [])["project"])


if __name__ == "__main__":
    unittest.main()

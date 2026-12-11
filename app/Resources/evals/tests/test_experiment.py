"""Offline tests for experiment.py (LAB-3006). No network, no keys: a fake model client and a fixed price list.

  python3 app/Resources/evals/tests/test_experiment.py        (standard library unittest; pytest also collects it)
"""
import csv
import json
import os
import sys
import tempfile
import unittest
from pathlib import Path

_TMP = tempfile.mkdtemp(prefix="oneroof-exp-test-")
os.environ["ONEROOF_EVALS_DIR"] = _TMP              # never the real eval data folder
os.environ["ONEROOF_EXPERIMENT_BACKOFF"] = "0"      # retries without sleeping
EVALS = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(EVALS))
sys.dont_write_bytecode = True
import experiment as X  # noqa: E402

EXAMPLE = EVALS / "experiments" / "example.experiment.yaml"
FIX = EVALS / "experiments" / "fixtures"
# The example experiment carries these 3 requests inline (no dataset files are bundled into the app).
_FIXTURE_REQUESTS = r'''
{"id": "req-001", "kind": "single-service", "segment": "small-business", "difficulty": "low", "text": "Hi, I run Maple Street Bakery. We need a landing page for our new catering service before the holidays. Budget is about $2,000. We'd like to launch in three weeks.", "context": {"intake": "customer: Maple Street Bakery\nservices: Landing page\nbudget_usd: 2000\ndeadline: 3 weeks\nreturning: no"}}
{"id": "req-002", "kind": "multi-service", "segment": "mid-size", "difficulty": "medium", "text": "This is Priya from Tideway Outfitters (we worked with you last year). We want a brand refresh and a new 5-page website, plus three months of social. Our budget is $15,000 and we'd like everything live by early spring.", "context": {"intake": "customer: Tideway Outfitters\nservices: Brand refresh; Website (5 pages); Monthly social x3\nbudget_usd: 15000\ndeadline: early spring\nreturning: yes"}}
{"id": "req-003", "kind": "missing-facts", "segment": "small-business", "difficulty": "medium", "text": "Hello, Copperline Fitness here. We're opening a second gym and want a campaign kit for the launch. Can you send a proposal?", "context": {"intake": "customer: Copperline Fitness\nservices: Campaign kit\nbudget_usd: (not given)\ndeadline: (not given)\nreturning: no"}}
'''
PRICES = {"source": "test", "checked": "2026-12-10T00:00:00Z", "live": True, "models": {
    "cheap/a": {"input": 0.1, "output": 0.4}, "mid/b": {"input": 1.0, "output": 4.0},
    "top/c": {"input": 3.0, "output": 15.0}, "judge/j": {"input": 0.1, "output": 0.3}}}

GOOD_HTML = """<!doctype html><html><head><title>P</title></head><body>
<h1>Proposal for Maple Street Bakery</h1>
<h2>Summary</h2><p>{words}</p>
<h2>Scope</h2><ul><li>Landing page</li></ul>
<h2>Timeline</h2><p>Two weeks.</p>
<h2>Pricing</h2><table><tr><td>Landing page</td><td>$1,900</td></tr><tr><td>Total</td><td>$1,900</td></tr></table>
<h2>Next steps</h2><p>Reply to accept.</p></body></html>""".format(words="plain words " * 70)


class FakeClient:
    """Answers by model: 'cheap/a' good HTML, 'mid/b' good HTML, 'top/c' bad HTML; counts calls; can fail."""

    def __init__(self, fail_after=None, fail_models=(), provider_cost=False, out_tokens=1000):
        self.calls, self.fail_after, self.fail_models = [], fail_after, set(fail_models)
        self.provider_cost, self.out_tokens = provider_cost, out_tokens

    def complete(self, spec, messages, max_tokens, temperature, timeout):
        self.calls.append((spec["id"], messages[-1]["content"][:40]))
        if self.fail_after is not None and len(self.calls) > self.fail_after:
            raise KeyboardInterrupt("simulated crash")
        if spec["id"] in self.fail_models:
            raise X.ModelError("HTTP 404: no such model", retryable=False)
        content = messages[-1]["content"]
        if content.startswith("You are grading"):
            text = "Fine.\nSCORE: 85\nVERDICT: PASS" if "I run Maple" in content else "Weak.\nSCORE: 40\nVERDICT: FAIL"
        elif content == X.TEST_PROMPT:
            text = "OK"
        elif spec["id"] == "top/c":
            text = "<html><body><h1>Proposal for [Client Name]</h1><h2>Summary</h2><p>TODO $99,999<div></body></html>"
        else:
            text = GOOD_HTML
        tin, tout = 1000, min(max_tokens, self.out_tokens if content != X.TEST_PROMPT else 2)
        pc = None
        if self.provider_cost:
            p = PRICES["models"][spec["price_id"]]
            pc = (tin * p["input"] + tout * p["output"]) / 1e6
        return {"text": text, "input_tokens": tin, "output_tokens": tout, "reasoning_tokens": 0, "provider_cost": pc,
                "finish_reason": "stop", "served_by": "fake"}


def write_experiment(d: Path, **over) -> Path:
    exp = {
        "id": "t", "system": {"name": "proposal-desk", "step": "assemble", "task_type": "generate-html"},
        "prompt": {"template": "Playbook:\n{{context.playbook}}\nPrices:\n{{context.price_list}}\nRequest: {{request.text}}"
                               "\nIntake: {{context.intake}}",
                   "context": {"playbook": {"file": str(FIX / "playbook.md")},
                               "price_list": {"file": str(FIX / "price_list.csv")}}},
        "requests": {"items": [json.loads(l) for l in _FIXTURE_REQUESTS.strip().splitlines()]},
        "models": ["cheap/a", "mid/b", "top/c"], "repeats": 1,
        "generation": {"max_tokens": 2000, "temperature": 0, "retries": 1},
        "budget": {"max_usd": 1.0, "expected_output_tokens": [500, 2000]},
        "scoring": {"checks": [{"name": "html_valid"},
                               {"name": "required_sections", "sections": ["Summary", "Scope", "Timeline", "Pricing", "Next steps"]},
                               {"name": "prices_from_list", "price_list": "context.price_list"},
                               {"name": "no_placeholders"},
                               {"name": "length_bounds", "unit": "words", "min": 50, "max": 2000}]},
    }
    for k, v in over.items():
        exp[k] = v
    p = d / "exp.json"
    p.write_text(json.dumps(exp))
    return p


class Base(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp(dir=_TMP))
        self.out = self.tmp / "run"


class TestSchema(Base):
    def test_example_yaml_is_valid(self):
        try:
            import yaml  # noqa: F401
        except ImportError:
            self.skipTest("PyYAML not installed in this python")
        exp = X.load_experiment(EXAMPLE)
        self.assertEqual(exp["system"]["task_type"], "generate-html")
        self.assertEqual(len(exp["_requests"]), 3)

    def test_missing_fields_and_bad_task_type(self):
        p = write_experiment(self.tmp, system={"name": "x", "task_type": "dance"})
        d = json.loads(p.read_text())
        del d["models"]
        p.write_text(json.dumps(d))
        with self.assertRaises(X.Usage) as e:
            X.load_experiment(p)
        msg = str(e.exception)
        self.assertIn("missing required field 'models'", msg)
        self.assertIn("'dance' is not one of", msg)

    def test_unknown_field_and_wrong_type(self):
        p = write_experiment(self.tmp, repeats="two", colour="blue")
        with self.assertRaises(X.Usage) as e:
            X.load_experiment(p)
        self.assertIn("repeats: must be an integer", str(e.exception))
        self.assertIn("colour: unknown field", str(e.exception))

    def test_unresolved_placeholder_and_missing_file(self):
        p = write_experiment(self.tmp, prompt={"template": "{{context.nothing}} {{request.nope}}"},
                             requests={"path": "missing.jsonl"})
        with self.assertRaises(X.Usage) as e:
            X.load_experiment(p)
        self.assertIn("requests.path: no file", str(e.exception))
        p = write_experiment(self.tmp, prompt={"template": "{{context.nothing}} {{request.nope}}"})
        with self.assertRaises(X.Usage) as e:
            X.load_experiment(p)
        self.assertIn("{{context.nothing}} has no value", str(e.exception))
        self.assertIn("{{request.nope}} is missing", str(e.exception))

    def test_unknown_check(self):
        p = write_experiment(self.tmp, scoring={"checks": [{"name": "vibes"}]})
        with self.assertRaises(X.Usage) as e:
            X.load_experiment(p)
        self.assertIn("vibes", str(e.exception))

    def test_request_context_overrides_and_renders(self):
        exp = X.load_experiment(write_experiment(self.tmp))
        msg = X.messages_for(exp, exp["_requests"][0])[-1]["content"]
        self.assertIn("customer: Maple Street Bakery", msg)
        self.assertIn("Harbourlight", msg)
        self.assertNotIn("{{", msg)


class TestPlan(Base):
    def test_cost_estimate(self):
        exp = X.load_experiment(write_experiment(self.tmp))
        pl = X.plan(exp, PRICES)
        self.assertEqual(pl["cells"], 9)
        tin = pl["input_tokens_per_request"]
        # high = every answer at max_tokens + one 20-token test call at 32 output tokens, per model
        exp_hi_a = sum(t * 0.1 + 2000 * 0.4 for t in tin) / 1e6 + (20 * 0.1 + 32 * 0.4) / 1e6
        row_a = next(r for r in pl["per_model"] if r["model"] == "cheap/a")
        self.assertAlmostEqual(row_a["high"], exp_hi_a, places=6)
        self.assertLess(row_a["low"], row_a["high"])
        self.assertEqual(pl["budget"], "fits")
        exp["budget"]["max_usd"] = 0.0001
        self.assertEqual(X.plan(exp, PRICES)["budget"], "exceeds")

    def test_unpriced_model_is_named(self):
        exp = X.load_experiment(write_experiment(self.tmp, models=["cheap/a", "nobody/x"]))
        pl = X.plan(exp, PRICES)
        self.assertEqual(pl["unpriced"], ["nobody/x"])
        with self.assertRaises(X.Usage):
            X.run(exp, self.out, FakeClient(), PRICES)


class TestRun(Base):
    def test_full_grid_and_cost_from_tokens(self):
        exp = X.load_experiment(write_experiment(self.tmp))
        c = FakeClient()
        rep = X.run(exp, self.out, c, PRICES)
        self.assertEqual(rep["cells_run"], 9)
        self.assertIsNone(rep["stopped"])
        rows = X.read_jsonl(self.out / "runs.jsonl")
        self.assertEqual(len(rows), 9)
        r = next(r for r in rows if r["model"] == "mid/b")
        self.assertAlmostEqual(r["cost_usd"], (1000 * 1.0 + 1000 * 4.0) / 1e6)
        self.assertEqual(r["cost_source"], "price × tokens")
        for k in ("output", "input_tokens", "output_tokens", "latency_s", "error", "retries"):
            self.assertIn(k, r)
        # one test call per model, before the batch
        self.assertEqual([m for m, _ in c.calls[:3]], ["cheap/a", "mid/b", "top/c"])
        self.assertEqual(len(X.read_jsonl(self.out / "preflight.jsonl")), 3)

    def test_provider_cost_is_preferred(self):
        exp = X.load_experiment(write_experiment(self.tmp, models=["cheap/a"]))
        X.run(exp, self.out, FakeClient(provider_cost=True), PRICES)
        r = X.read_jsonl(self.out / "runs.jsonl")[0]
        self.assertEqual(r["cost_source"], "provider")
        self.assertAlmostEqual(r["provider_cost_usd"], r["computed_cost_usd"])

    def test_resume_after_interruption(self):
        exp = X.load_experiment(write_experiment(self.tmp))
        with self.assertRaises(KeyboardInterrupt):
            X.run(exp, self.out, FakeClient(fail_after=3 + 4), PRICES)   # 3 test calls, 4 cells, then a crash
        self.assertEqual(len(X.read_jsonl(self.out / "runs.jsonl")), 4)
        c2 = FakeClient()
        rep = X.run(exp, self.out, c2, PRICES)
        self.assertEqual(rep["cells_already_done"], 4)
        self.assertEqual(rep["cells_run"], 5)
        self.assertEqual(len(c2.calls), 5)          # no repeated test calls, no repeated cells
        self.assertEqual(len(X.done_cells(X.read_jsonl(self.out / "runs.jsonl"))), 9)
        # a third run has nothing to do
        c3 = FakeClient()
        self.assertEqual(X.run(exp, self.out, c3, PRICES)["cells_run"], 0)
        self.assertEqual(c3.calls, [])

    def test_changed_prompt_reruns_cells(self):
        exp = X.load_experiment(write_experiment(self.tmp, models=["cheap/a"]))
        X.run(exp, self.out, FakeClient(), PRICES)
        exp["prompt"]["template"] += "\nBe brief."
        self.assertEqual(X.run(exp, self.out, FakeClient(), PRICES)["cells_run"], 3)

    def test_budget_stop(self):
        # mid/b: test call ≈ $0.001, each cell costs $0.005 and reserves ≈ $0.009 (prompt × 1.5 + 2000-token answer)
        exp = X.load_experiment(write_experiment(self.tmp, models=["mid/b"], budget={"max_usd": 0.014}))
        rep = X.run(exp, self.out, FakeClient(), PRICES)
        self.assertEqual(rep["stopped"], "budget")
        self.assertGreater(rep["cells_run"], 0)
        self.assertLess(rep["cells_run"], 3)
        self.assertLessEqual(rep["spent_total"], 0.014)
        # raising the cap finishes the rest, keeping what was done
        exp["budget"]["max_usd"] = 1.0
        rep2 = X.run(exp, self.out, FakeClient(), PRICES)
        self.assertEqual(rep2["cells_already_done"], rep["cells_run"])
        self.assertEqual(rep2["cells_done_total"], 3)

    def test_budget_never_crossed_in_parallel(self):
        exp = X.load_experiment(write_experiment(self.tmp, budget={"max_usd": 0.03}))
        rep = X.run(exp, self.out, FakeClient(), PRICES, parallel=4)
        self.assertEqual(rep["stopped"], "budget")
        self.assertLessEqual(X.spent_of(self.out), 0.03)

    def test_failed_test_call_skips_model(self):
        exp = X.load_experiment(write_experiment(self.tmp))
        rep = X.run(exp, self.out, FakeClient(fail_models={"top/c"}), PRICES)
        self.assertEqual(rep["models_failed_test_call"], ["top/c"])
        self.assertEqual(rep["cells_run"], 6)

    def test_dry_run_makes_no_calls(self):
        exp = X.load_experiment(write_experiment(self.tmp))
        c = FakeClient()
        rep = X.run(exp, self.out, c, PRICES, dry_run=True)
        self.assertEqual(c.calls, [])
        self.assertEqual(len(rep["would_run"]), 9)
        self.assertFalse((self.out / "runs.jsonl").exists())


class TestChecks(unittest.TestCase):
    ctx = {"price_list": (FIX / "price_list.csv").read_text(), "_request_text": "Budget is about $2,000."}

    def test_html_valid(self):
        self.assertTrue(X.check_html_valid(GOOD_HTML, {}, {})[0])
        self.assertTrue(X.check_html_valid("```html\n" + GOOD_HTML + "\n```", {}, {})[0])
        ok, why = X.check_html_valid("<html><body><div><span>x</div></body></html>", {}, {})
        self.assertFalse(ok)
        self.assertIn("<span>", why)
        self.assertFalse(X.check_html_valid("just text", {}, {})[0])
        self.assertFalse(X.check_html_valid("<div>x</div>", {}, {})[0])
        self.assertTrue(X.check_html_valid("<div>x</div>", {"require_document": False}, {})[0])

    def test_required_sections(self):
        cfg = {"sections": ["Summary", "Pricing", "Next steps"]}
        self.assertTrue(X.check_required_sections(GOOD_HTML, cfg, {})[0])
        ok, why = X.check_required_sections("<h2>Summary</h2><section id='pricing'></section>", cfg, {})
        self.assertFalse(ok)
        self.assertEqual(why, "missing: Next steps")
        self.assertTrue(X.check_required_sections("# Summary\n## Pricing\n## Next steps:", cfg, {})[0])

    def test_prices_from_list(self):
        cfg = {"price_list": "context.price_list"}
        self.assertTrue(X.check_prices_from_list(GOOD_HTML, cfg, self.ctx)[0])
        ok, why = X.check_prices_from_list("<p>Landing page $1,900. Rush fee $350.</p>", cfg, self.ctx)
        self.assertFalse(ok)
        self.assertIn("$350.00", why)
        # quantities, the discount, a total, and the customer's own budget are fine
        t = ("Brand refresh $4,800; Website $7,200; Social $1,200 x 3 = $3,600; Returning customer discount -$500; "
             "Total $15,100. Your budget of $2,000 noted.")
        self.assertTrue(X.check_prices_from_list(t, cfg, self.ctx)[0], X.check_prices_from_list(t, cfg, self.ctx)[1])
        self.assertFalse(X.check_prices_from_list("no prices here", cfg, self.ctx)[0])
        table = "<table><tr><th>Price (USD)</th></tr><tr><td>1,900</td></tr><tr><td>2026</td></tr></table>"
        ok, why = X.check_prices_from_list(table, cfg, self.ctx)
        self.assertFalse(ok)                                       # bare table numbers count: 2026 is not a price
        self.assertIn("$2,026.00", why)
        self.assertTrue(X.check_prices_from_list(table.replace("2026", "1,900"), cfg, self.ctx)[0])
        self.assertTrue(X.check_prices_from_list("no prices here", dict(cfg, min_prices=0), self.ctx)[0])

    def test_no_placeholders(self):
        self.assertTrue(X.check_no_placeholders(GOOD_HTML, {}, {})[0])
        for bad in ("Dear [Client Name],", "TODO: pricing", "Lorem ipsum dolor", "Hi {{name}}", "Price TBD"):
            self.assertFalse(X.check_no_placeholders(bad, {}, {})[0], bad)

    def test_length_bounds(self):
        self.assertTrue(X.check_length_bounds(GOOD_HTML, {"unit": "words", "min": 100, "max": 500}, {})[0])
        ok, why = X.check_length_bounds("<p>three short words</p>", {"unit": "words", "min": 10}, {})
        self.assertFalse(ok)
        self.assertIn("3 words", why)
        self.assertFalse(X.check_length_bounds("x" * 50, {"unit": "chars", "max": 10}, {})[0])

    def test_custom_check_and_crash(self):
        d = Path(tempfile.mkdtemp(dir=_TMP))
        (d / "mine.py").write_text("def has_bakery(out, cfg, ctx):\n    return 'Bakery' in out, 'looked'\n"
                                   "def boom(out, cfg, ctx):\n    raise RuntimeError('nope')\n")
        res = X.run_checks(GOOD_HTML, [{"name": "custom", "python": "mine.py:has_bakery", "label": "bakery"},
                                       {"name": "custom", "python": "mine.py:boom", "label": "boom"}], {}, d)
        self.assertTrue(res["bakery"]["pass"])
        self.assertFalse(res["boom"]["pass"])
        self.assertIn("crashed", res["boom"]["detail"])


class TestScoreSummaryExport(Base):
    def make_run(self, rubric=True, repeats=1):
        over = {"repeats": repeats}
        if rubric:
            over["scoring"] = dict(json.loads(write_experiment(self.tmp).read_text())["scoring"],
                                   rubric={"judge_model": "judge/j", "text": "Be good.", "pass_mark": 70})
        exp = X.load_experiment(write_experiment(self.tmp, **over))
        X.run(exp, self.out, FakeClient(), PRICES)
        return exp

    def test_score_checks_and_rubric(self):
        self.make_run()
        c = FakeClient()
        rep = X.score(self.out, c, PRICES)
        self.assertEqual(rep["cells_scored"], 9)
        rows = {r["cell"]: r for r in X.read_jsonl(self.out / "scores.jsonl")}
        self.assertEqual(len(rows), 9)
        good = rows["req-001|cheap/a|r1"]
        self.assertTrue(good["checks_pass"], good["checks"])
        self.assertEqual(good["rubric"]["score"], 85)
        self.assertTrue(good["pass"])
        self.assertFalse(rows["req-002|cheap/a|r1"]["pass"])      # judge says 40 (not the Maple request)
        bad = rows["req-001|top/c|r1"]
        self.assertFalse(bad["checks_pass"])
        self.assertFalse(bad["checks"]["no_placeholders"]["pass"])
        # rescoring reuses the judge's answers: only the code checks run again
        c2 = FakeClient()
        X.score(self.out, c2, PRICES)
        self.assertEqual(c2.calls, [])

    def test_pareto_front(self):
        pts = [{"model": "a", "cost": 1, "quality": 0.5}, {"model": "b", "cost": 2, "quality": 0.9},
               {"model": "c", "cost": 3, "quality": 0.8}, {"model": "d", "cost": 1, "quality": 0.4},
               {"model": "e", "cost": 5, "quality": 0.95}]
        self.assertEqual(X.pareto(pts), ["a", "b", "e"])

    def test_summary(self):
        self.make_run(rubric=False, repeats=2)
        X.score(self.out, FakeClient(), None)
        s = X.summarize(self.out)
        self.assertTrue((self.out / "summary.json").exists())
        a, c = s["models"]["cheap/a"], s["models"]["top/c"]
        self.assertEqual(a["cells"], 6)
        self.assertEqual(a["pass_rate"], 1.0)
        self.assertEqual(c["pass_rate"], 0.0)
        self.assertIsNotNone(a["p50_latency_s"])
        self.assertEqual(s["pareto_front"], ["cheap/a"])          # cheapest and best: dominates both others
        self.assertEqual(s["per_request"]["req-001"]["best"], "cheap/a")
        self.assertEqual(s["per_request"]["req-001"]["cheapest_passing"], "cheap/a")
        self.assertAlmostEqual(a["total_cost_usd"], 6 * (1000 * 0.1 + 1000 * 0.4) / 1e6)

    def test_export_format(self):
        self.make_run(repeats=2)
        X.score(self.out, FakeClient(), PRICES)
        rep = X.export(self.out, "both")
        self.assertEqual(rep["rows"], 9)                          # request × model, repeats folded in
        with open(self.out / "train.csv") as f:
            rows = list(csv.DictReader(f))
        self.assertEqual(list(rows[0].keys()), X.TRAIN_COLUMNS)
        r = next(r for r in rows if r["request_id"] == "req-001" and r["model"] == "cheap/a")
        self.assertEqual(r["kind"], "single-service")
        self.assertEqual(r["task_type"], "generate-html")
        self.assertEqual(r["repeats"], "2")
        self.assertEqual(r["pass"], "1")
        self.assertAlmostEqual(float(r["quality"]), 0.85)
        js = X.read_jsonl(self.out / "train.jsonl")
        self.assertEqual(len(js), 9)
        self.assertIsInstance(js[0]["request_chars"], int)

    def test_export_needs_scores(self):
        self.make_run(rubric=False)
        with self.assertRaises(X.Usage):
            X.export(self.out)


class TestCLI(Base):
    def test_mock_models_end_to_end(self):
        p = write_experiment(self.tmp, models=["mock/good", "mock/bad"])
        out = str(self.tmp / "cli")
        self.assertEqual(X.main(["run", str(p), "--out", out, "--quiet"]), 0)
        self.assertEqual(X.main(["score", out, "--quiet"]), 0)
        self.assertEqual(X.main(["summary", out]), 0)
        self.assertEqual(X.main(["export", out, "--for-train"]), 0)
        s = json.loads((Path(out) / "summary.json").read_text())
        self.assertEqual(s["models"]["mock/bad"]["pass_rate"], 0.0)
        self.assertEqual(s["total_cost_usd"], 0.0)

    def test_usage_errors_exit_2(self):
        self.assertEqual(X.main(["validate", str(self.tmp / "nope.yaml")]), 2)
        self.assertEqual(X.main(["export", str(self.tmp)]), 2)
        self.assertEqual(X.main(["nonsense"]), 2)


class LabelClient:
    """Classify answers by model: 'cheap/a' the right kind, 'mid/b' always 'renewal', 'top/c' chatty (invalid)."""

    def complete(self, spec, messages, max_tokens, temperature, timeout):
        content = messages[-1]["content"]
        if content == X.TEST_PROMPT:
            text = "OK"
        elif spec["id"] == "cheap/a":
            text = content.split("KIND=")[1].split()[0] + "."
        elif spec["id"] == "mid/b":
            text = "renewal"
        else:
            text = "I think this request is probably a renewal of some kind."
        return {"text": text, "input_tokens": 100, "output_tokens": 3, "reasoning_tokens": 0, "provider_cost": None,
                "finish_reason": "stop", "served_by": "fake"}


class TestValidity(Base):
    """LAB-3008: invalid outputs (call failed, or a validity check failed) are counted apart from valid fails."""

    def test_one_of_and_equals_field_split_invalid_from_fail(self):
        reqs = self.tmp / "reqs.jsonl"
        reqs.write_text("".join(json.dumps({"id": f"q{i}", "kind": k, "text": f"KIND={k} please"}) + "\n"
                                for i, k in enumerate(["renewal", "campaign", "campaign"])))
        p = write_experiment(self.tmp, system={"name": "proposal-desk", "step": "classify", "task_type": "classify"},
                             prompt={"template": "{{request.text}}"}, requests={"path": str(reqs)},
                             models=["cheap/a", "mid/b", {"id": "top/c", "incumbent": True}],
                             scoring={"checks": [{"name": "one_of", "labels": ["renewal", "campaign"]},
                                                 {"name": "equals_field", "field": "kind"}]})
        exp = X.load_experiment(p)
        X.run(exp, self.out, LabelClient(), PRICES)
        X.score(self.out, LabelClient(), None)
        rows = {r["cell"]: r for r in X.read_jsonl(self.out / "scores.jsonl")}
        self.assertTrue(rows["q1|cheap/a|r1"]["valid"] and rows["q1|cheap/a|r1"]["pass"], "'campaign.' is a label")
        self.assertTrue(rows["q1|mid/b|r1"]["valid"])
        self.assertFalse(rows["q1|mid/b|r1"]["pass"], "a valid wrong label is a fail")
        self.assertFalse(rows["q0|top/c|r1"]["valid"], "a sentence is not a label: invalid")
        s = X.summarize(self.out)
        self.assertEqual(s["incumbent"], "top/c")
        self.assertEqual((s["models"]["cheap/a"]["invalid"], s["models"]["cheap/a"]["fails"]), (0, 0))
        self.assertEqual((s["models"]["mid/b"]["invalid"], s["models"]["mid/b"]["fails"]), (0, 2))
        self.assertEqual((s["models"]["top/c"]["invalid"], s["models"]["top/c"]["fails"]), (3, 0))
        cell = next(c for c in s["matrix"] if c["request_id"] == "q0" and c["model"] == "top/c")
        self.assertEqual((cell["n"], cell["invalid"], cell["failed"], cell["pass_rate"]), (1, 1, 0, 0.0))
        self.assertEqual(len(s["matrix"]), 9, "3 requests × 3 models")
        self.assertEqual({r["model"]: r["invalid"] for r in X.export_rows(self.out) if r["request_id"] == "q2"},
                         {"cheap/a": 0, "mid/b": 0, "top/c": 1})


if __name__ == "__main__":
    unittest.main(verbosity=1)

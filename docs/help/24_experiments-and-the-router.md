# Experiments, the router and the model-router block

**Status:** LIVE (2.2.0) · **Date:** 2026-12-10

> **One line:** Experiments (SANDBOX, ⌃⌘M) runs one step of a system on every request × every model and shows which
> model is worth its cost; Train › Router learns a per-step router from those runs and examines it against baselines;
> the Factory's **Model router** block uses that router to pick the model at run time.

## Trials is now QA

The SANDBOX group is **Emulator · QA · Experiments · Learn**. QA is the place that was called Trials: the same place,
the same tabs, the same key (⌃⌘X) and the same data. Nothing moved and nothing is lost:

| Old | Still works | New name |
|---|---|---|
| View › Open Trials (⌃⌘X) | a shortcut you set on it carries over | View › Open QA |
| `roof trials …`, `roof scenarios …` | yes, the same command | `roof qa …` |
| A saved window on Trials, `place trials` in a self-test script | yes (the stored name is still `trials`) | `place qa` works too |
| The project's `trials/` folder, stored runs, the header badge | unchanged | the badge reads `QA 12/12 · 40 s ago` |

## Experiments

An **experiment** is a file (`<name>.experiment.yaml`) that names one step of a system (its step id and studio task
type), a request set (JSONL), a model set and the scoring. The runner is `roof experiment` (since 2.1.9); the place is
its window. Files are listed from the open project's `experiments/` folder, the examples shipped with One Roof (the
Proposal desk's `classify-request.experiment.yaml`) and your evals data folder.

1. **Open one.** The head says the system, the step, the task type, the models × repeats and the incumbent (the model
   the step uses today).
2. **Plan.** Reads live prices from OpenRouter and shows the grid (requests × models × repeats), the cost estimate per
   model and in total, the budget cap from the file, and whether the high estimate fits under it. No model is called.
3. **Run.** Starts the runner in the background (`roof experiment run … --parallel 4`) into
   `<evals data>/experiments/<id>/`, then scores and summarises. The bar counts cells as the runner writes them; the
   matrix fills in as it goes. The cap is hard: the runner stops before a cell that could cross it, and Run again
   resumes. Keys are the ones in **Settings › Evals** (an OpenRouter key covers every model in the example); with no key
   the runner stops and the place says which key to add.
4. **Results.**
   - **Totals per model:** pass rate, **invalid**, **fail**, mean and total cost, median latency, and ◆ when the model is
     on the frontier.
   - **The frontier:** pass rate against mean cost per call; the dashed line joins the models no other model beats on
     both.
   - **The matrix:** requests in rows, models in columns; each square is the pass rate over its repeats and the mean
     cost, with an outlined `N inv` when some outputs were invalid. Click a square for each repeat's verdict and why.
5. **Export for Train** writes `train.csv` / `train.jsonl` in the run folder; **Train the router** opens Train › Router.

**Invalid is not fail.** An output is *invalid* when the call failed or a validity check said it is not a usable answer
(for a label, anything that is not one of the labels: `one_of`; for HTML, `html_valid`). It *fails* when it was usable but
a quality check said no (`equals_field`, `required_sections` …). Any check can be marked `validity: true`. The pass rate
counts an invalid output as not passed, and the router counts it against the model.

Runs with only `mock/…` models are labelled **mock models**: they test the file, not the models, and the router never
learns from them.

## Train › Router

The router is per step. It is trained from the open project's scored experiment runs (its `system.yaml` id matches the
experiment's `system.name`) and written to `train/registry/router.json` (and its exam to `router-exam.json`); a read-only
project's go to One Roof's data folder.

**The rule**, in order: hard filters (the model's state is **eligible** or **canary**; validity: invalid outputs count
against it) → rank by the **Wilson lower bound** (95 %) of its pass rate (bounds within 0.05 share a rank) → cheaper →
faster. No model admitted: the **incumbent** (cold start).

**States.** Thresholds come from the project's `ship/package/policy.yaml` (v0 defaults otherwise):

| Move | When |
|---|---|
| shadow → canary | n ≥ 20 and LCB ≥ 0.60 |
| → eligible | n ≥ 50 and LCB ≥ 0.75 |
| → demoted | n ≥ 20 and LCB < 0.40 (from any state) |

A canary or eligible model keeps its state until it is promoted or demoted. Every move is a line in the **fitness
record** (when, which model, from → to, n, LCB, why), carried over each time you train again.

**The exam** holds out one request kind at a time: the router (and each baseline that learns) is trained on the other
kinds and judged on the held-out kind. Policies: the router, **always-cheapest**, **always-strongest**, the **fixed rule**
(the incumbent), and the **oracle** (per request, the best model, then the cheapest). Each row shows quality (pass rate,
invalid counted as fail), cost per request, **regret** (the oracle's quality minus the policy's) and the extra cost over
the oracle.

## The Model router block (Factory)

In the Factory designer (Build), the palette's **Patterns** has **Model router**: three blocks, the router, the model block
it picks for, and that block's check, with a send-back wire from a failed check to the router. In the recipe file the
router is one role:

```yaml
roles:
  pick_classifier_model:
    by: code
    kind: model_router
    routes: classifier                    # the model role it picks for
    router: train/registry/router.json    # the default
    step: request-classifier              # default: the routed role's agent
    fallback: claude-haiku-4-5            # default: the routed role's own model (the incumbent)
```

At run time it picks the model with the router's rule; with no router or no admitted model it **falls back to the
incumbent** and says so; when the run comes back to it after the check **failed**, it **escalates** to the strongest model
not yet tried, and when none is left the case goes to a person. **Every decision is logged** as the block's step: the
model, why, and every candidate with the reason it was or was not picked. On the emulator it shows in **Emulator › Run a
case** (the step's output) and in the work record; the routed model block then answers from its recordings as always.

## Try it

1. Open **Experiments** (⌃⌘M), pick *Proposal desk, request classifier*, press **Plan**, then **Run** (about 240 cells,
   under one cent with an OpenRouter key).
2. Read the totals, the frontier and the matrix; press **Train the router**.
3. In **Train › Router** press **Train the router**: the router, its exam and the fitness record.
4. In the **Factory**, switch to Build, open the palette's Patterns and drop **Model router**.

## Limits

- One router per step; request features (length, segment) are in the export but the v0 rule does not use them yet.
- Data-class rules on the block (a restricted input never goes to a hosted model) are not in v0.
- On the emulator the routed block's answer is its recording, whichever model was picked: the decision is real, the
  answer is recorded.


## Headless: train and ship the router (2.2.1)

```bash
roof experiment run   examples/proposal-desk/experiments/steps/plan.experiment.yaml --parallel 6
roof experiment score <run folder>
roof train router examples/proposal-desk <run folder> [<run folder>...]   # writes train/registry/router.json + router-exam.json
python3 examples/proposal-desk/tools/lab-evidence.py <run folder>...       # ship/evidence/experiment.json
roof ship package proposal-desk                                           # router/router.json + evidence/ in the package
```

The package's router is JSON (`oneroof-router/0`), never a pickle; a runtime applies the same rule as Train (decision
`docs/decisions/20261211_01_router-json-and-evidence-in-the-package.md`). The Proposal desk's four step experiments
(plan, write-section, compose, critique) each freeze the earlier steps' outputs from one reference run, so a model is
judged on its own step; `json_object` is the validity check (invalid apart from fail).

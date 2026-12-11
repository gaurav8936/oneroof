# Experiments place, Trials → QA, router v0 and the model-router block

**Date:** 2026-12-10 · **Tickets:** LAB-3007, LAB-3008, LAB-3009 · **Status:** decided (2.2.0)

## 1. Trials is shown as QA; its stored name stays `trials`

The place's title, menus, header badge and copy say **QA**. The enum case and its raw value stay `trials`, so window
state, settings, self-test scripts, deep links and the project's `trials/` folder need no migration and nothing can be
lost. New aliases: `Place(rawValue: "qa")`, `roof qa` (with `roof trials` and `roof scenarios`), and the menu rename
`Open Trials → Open QA` in `MenuRenames` so a shortcut set on the old title carries over. ⌃⌘X and the flask stay.
Milestone names in comments and CLI notes ("Trials T7", "after Trials M3") are history and keep their names.

## 2. Experiments is a SANDBOX place, ⌃⌘M

SANDBOX is Emulator · QA · Experiments · Learn. ⌃⌘M (models) was free: no menu item, place or macOS default uses it.
The place is a window on the runner (`roof experiment`, LAB-3006): it never computes an answer or a score. It reads the
run folder the runner writes (runs.jsonl, scores.jsonl) every second while a run is going, so the matrix fills live.

## 3. Invalid is counted apart from fail, in the runner

A cell is **invalid** when the call failed or a **validity** check failed; it **fails** when a quality check rejected a
usable answer. Validity is a property of a check (`validity: true|false`), on by default for `html_valid` and the new
`one_of`. The runner writes `valid` and `invalid_reason` per cell in scores.jsonl, `invalid`/`fails` per model and a
`matrix` in summary.json, and `invalid` in the Train export. The router counts an invalid cell as a failure.

## 4. Router v0: the rule

Hard filters (state eligible or canary; invalid outputs count against a model) → Wilson LCB (95 %) rank → mean cost →
median latency; none admitted → the incumbent. **LCB rank** uses bands of 0.05 (`lcbTieBand`): two models whose bounds
fall in the same band share a rank, so the cheaper one wins. Without bands the rule would always pick the model with
the highest bound and cost would never decide; 0.05 is about the noise of a bound on 50–60 cells. Thresholds are data
(`ship/package/policy.yaml`, v0 owner-set: canary n ≥ 20 & LCB ≥ 0.60, eligible n ≥ 50 & LCB ≥ 0.75, demote below
0.40 from n ≥ 20). States are sticky between the bars (a canary or eligible model stays until promoted or demoted), so
one noisy run does not flap it. The router file is JSON (`train/registry/router.json`, format `oneroof-router/0`);
the package manifest's `router_model` path is unchanged until Ship reads this format.

## 5. The exam

Leave one request kind out: each policy that learns is trained on the other kinds and judged on the held-out kind.
Baselines: always-cheapest, always-strongest (by training pass rate), the fixed rule (the incumbent), the oracle (per
request, the best model then the cheapest). Quality = pass rate with invalid as fail; regret = oracle quality minus the
policy's.

## 6. The model-router block

A code role, `kind: model_router`, `routes: <model role>`. It decides with the router file; it falls back to the
incumbent (the routed role's own model); a send-back wire from the check makes the run return to it, and it then
escalates to the strongest model not yet tried, then to a person. Every decision is the block's step (model, why, every
candidate with its note). The Factory palette's **Model router** pattern drops the three blocks and the wire. Not in v0:
data-class rules on the block (restricted input never to a hosted model), tracked as a follow-up.

## 7. A recorded fixture, not a dataset

`app/Tests/Fixtures/experiments/proposal-desk-classify-recorded/` is one real run (OpenRouter, 2026-12-10, $0.0055),
compacted and labelled `_fixture`. It lives under the tests, not under `app/Resources/evals` (release-check refuses
dataset files there), and is used only by the tests.

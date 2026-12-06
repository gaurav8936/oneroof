# The renewals desk: a brand-new use case on New system, notes for review

**Status:** built in worktree `lab-oneroof-studio-renewals-usecase` (branch `wt/lab-oneroof-studio/renewals-usecase`), not landed ·
**Date:** 2026-12-05 · **Workstream:** LAB-ONEROOF-STUDIO · **Issues:** the renewals example (build), Blueprint v2 (Blueprint v2 Part 3)

> **One line:** Vendor contract renewals, a use case none of the labs has, built in `examples/vendor-renewals/` from New
> system's six answers: the documents archetype kept where it fit, two command blocks added (fees read by code,
> renew / renegotiate / terminate / person by policy), pricing restricted per field, a cast with rules at procurement's
> approval, 12 stories and 3 faults. `oneroof-check` clean with 0 warnings, `roof trials run` 15/15 with every fault
> safe, five runs identical. One engine change: a command block also gets the carried outputs and the rig's date.

## What was built

| Piece | Where |
|---|---|
| New system's untouched output (commit 1 of the project) | `examples/vendor-renewals/` from `roof new-system --answers examples/vendor-renewals/new-system/answers.json` |
| Command blocks get `carried` (block outputs as produced) and `today` (the rig's virtual clock) | `app/Sources/OneRoofCore/Emulator/GraphWalk.swift` (`command`) |
| Intake: `vendor_renewal_review` on `vendor_renewals`, 4 near misses, per-field classes (5 terms confidential, 2 fees restricted), scoring rules that never route on words alone | `intake/intents.json`, `use_cases.json`, `contract.json`, `rules.json`, `controls.defaults.yaml` |
| Factory: `contract-renewal` (read_terms → prove → floors → second_read → price → decide → router → procurement_approval → register_write) | `recipes/contract-renewal.yaml`, `tools/price-schedule.py`, `tools/renewal-decision.py`, `types.yaml` |
| The policy as data | `data/register/renewal_policy.json`, `rules.json` (term cap), `floors.json` (0.90), `vendors.json` (renewal stance) |
| Agents: readers scoped to the five terms; `price-schedule` (code-reader) and `renewal-policy` (policy-decider) | `agents/*.yaml` |
| Evals: `renewals` golden set (8), intents set (7) | `evals/sets/`, `evals/items/` |
| Data: 8 fictitious renewal copies (plain text), answer keys, requests, hand-written stand-in recordings | `data/documents/renewal/`, `data/requests/`, `data/recordings/` |
| Trials: rig (pulled), cast with rules, 12 stories, 3 faults, 4 suites, 15 baselines | `trials/` |
| Ship: package for the desk, the Path | `package/manifest.yaml`, `ship/environments.yaml` |
| Team: procurement lead = field owner of `renewal`, controller = root | `team.yaml`, `data/register/reviewers.json` |
| Tests | `OneRoofCoreTests/RenewalsUseCaseTests` (9), `OneRoofWorkbenchTests/RenewalsSnapshotTests` (3, snapshots in `app/build/test-artifacts/renewals/`) |

## Choices made (no QA pause; each is a default the reviewer can flip)

1. **`examples/vendor-renewals/`, not `references/acme-renewals/`.** `references/` holds read-only snapshots of a lab,
   exported with `REFERENCE.md` and conformance by `tools/export-reference.py`. This desk is a project made by New system
   (it removes both), with no lab behind it. The company stays Acme Power & Light (fictitious): "a new desk at Acme".
2. **Commit New system's output untouched first,** then one commit per stage group, so the history shows where the
   archetype fit and where it was extended. Every committed state checks clean; the intake-only state (8 cross-place
   problems) was not committed, and its check output is quoted in the post.
3. **Archetype: documents → record.** Answer 2 ("Read each contract's renewal terms and decide…") gives it. Kept: the
   ladder (reader, prover, floors, strong reader), router, gate, write. Added: two command blocks.
4. **The decision is code, not a model.** `tools/renewal-decision.py` applies a fixed order (unproved terms, notice
   window, fee schedule, vendor register, approval limit, rules and fee change); the numbers live in
   `renewal_policy.json`. The approval limit changes the approver, never the recommendation.
5. **Pricing is restricted and read by code.** The answer keys keep `fields` (what the hosted reader may read) apart
   from `restricted_fields`; the reader's recordings never name a fee; the readers declare only the five terms; C2
   refuses a model block given a fee (tested).
6. **One engine change, additive.** Command blocks received the run state as text (a list arrived as its count). They
   now also get `carried` and `today`. Older commands ignore both keys; Acme has no command block.
7. **Plain-text contracts.** The input gate accepts text; generating PDFs would add nothing to the example. Every file
   says it is fictitious.
8. **Stand-in recordings, labelled.** `recorded_from.model: "stand-in (hand-written, the renewals example)"`. No paid model or agent
   was called. Keys follow the engine's per-field form (`sha256(doc sha | field)`).
9. **Words alone never route a renewal.** Scoring weights 0.5 / 0.3 / 0.3 (≤ 0.755 without an attachment); the renewal
   copy attached adds 0.9. An earlier set routed "Does this license auto-renew?" at 0.90 (the trials caught it).
10. **Team: field owner plus root.** New system made the procurement lead the root; the engine sends every escalation
    to the root, so an over-limit escalation looped. The controller is now the root.
11. **Floors in their own file.** `register("rules")` returns the inner `rules` list, so `floors` beside it were ignored.
12. **`correct` writes nothing.** When the desk cannot recommend, procurement decides by hand (`on_correct: finish`).
13. **Answer 3 rephrased** ("The procurement lead and the controller, before anything is written"): the first phrasing
    made a person called "then the controller".
14. **Train: nothing trained.** Training on hand-written stand-ins would fit the stand-ins. The post says what to train
    first (the intent rules, from the 60 past renewals).
15. **The Ship gate's real-mode run is not taken** (paid models). Every other gate is.

## Proof

- `roof check examples/vendor-renewals`: `clean, 0 warning(s) · checks R0–C17`; cross-place X1–X12 no problems.
- `roof trials run --project examples/vendor-renewals --mode mock`: `15/15 · 0 failed · 0 changed · 0 skipped`;
  faults `3/3 · 0 failed`.
- Determinism: five separate `--json` runs identical after removing wall-clock timings (`testFiveRunsGiveTheSameOutcome`).
- Acme unchanged: no file under `references/` was edited.

## Open issues

- New system: answer 3 "X, then Y for …" makes a person "then Y" (parser splits on "and"/commas only).
- New system: the first person named becomes the root reviewer; with escalation always going to the root, an escalation
  from that person loops. Suggest: make the last-named person the root when answer 3 names an escalation.
- New system: `intake/contract.json` keeps the reference's use-case ids (`regulatory_dockets`) with rewritten
  descriptions, pointing at the archetype's recipe.
- Engine: `floors` placed in `data/register/rules.json` are ignored without a word; the check should warn.
- Trials impact: both sides are in-memory project copies, but a command block reads project files from disk, so a change
  to a file only a command block reads shows "no scenario changed". A full `roof trials run` catches it.
- The renewals golden set has 8 items: it proves the wiring, not the readers. Trials › Overview: right outcome 12/12,
  [0.76, 1.00], not proven at a 0.90 bar (about 35 stories needed); coverage 17/19 blocks, 21/26 wires; no story gives
  `procurement_approval.on_reject` (the next story to write).

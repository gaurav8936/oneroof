# Scenarios H0 + spike S2: working notes

**Status:** H0 built in worktree `lab-oneroof-studio-scenarios-h0` (not landed) · **Date:** 2026-12-04 ·
**Workstream:** LAB-ONEROOF-STUDIO · S2 = LAB-2538, H0a–H0d = LAB-2540–LAB-2543

> **One line:** All-mock runs of the Acme 2015 samples are deterministic once ids, timestamps and milliseconds are
> dropped. Two things the audit surfaced were fixed: a mislabelled strong-reader step, and sample cases now carry their
> sample id. One gap is reported for H1: r05 has no fast-reader recording.

## S2 · Determinism audit (LAB-2538)

**Method.** `ScenarioDeterminismTests`: the 12 samples × 10 runs, every run on a fresh `EmulatorEngine(project:,
stateDir: nil)` (120 engines). Each sample's 10 normalised outcomes are compared byte for byte. The raw intake answer,
case and trace of run 1 are diffed against runs 2–10, leaf by leaf, to list every field that moved. Across processes,
`ONEROOF_SCENARIO_DUMP=<dir>` wrote each outcome, plus the raw case with the volatile keys stripped. Two separate
`swift test` processes, each with its own Swift hash seed, were then compared with `diff -r`.

**Result.** All 120 runs gave byte-identical normalised outcomes. The two processes gave identical normalised outcomes
**and** identical raw cases once the volatile keys were stripped, so no dictionary-order leak exists today. 12 × 10 ran
in 3.3–4.1 s.

**Every non-deterministic field, and what was done:**

| Field | Why it moves | Done |
|---|---|---|
| `intake.case_id`, `case.id`, `case.intake.case_id`, `trace.case_id` | `newId` hashes `project.id`, `startedAt` (a `Date()`), `seq` and the case count, so ids differ per engine | dropped in `NormalisedOutcome` (kept as is: ids must stay unique across engines) |
| `case.created_at`, `case.run.at` | `Date().timeIntervalSince1970` | dropped |
| `intake.ms`, `case.intake.ms`, `case.run.ms`, `case.steps[].ms`, `trace.steps[].ms` | wall time (intake trace steps are a fixed 0; case steps are measured) | dropped |
| not read by the runner: `work[].id`, `work[].created_at`, `audit[].ts`, `eval_runs[].id/created_at` | same `newId` / `Date()` | outside the outcome |
| later: `decisions[].at` (H1, people answer), slot `recorded_from.date` (H7, real answers) | `Date()` | H1/H7 must drop them too |

**Kept in the normalised outcome:** decision, intents (sorted), use case, recipe, the intake's reason, state, end
(person / refusal / finish), review (queue, reviewer id, escalated), the ordered steps as (block, result, mode,
decided_by), the warrant's citation count, a sha256 of the warrant text, and dollars rounded to a micro-dollar. Wires
and rounds join in H1 (gap 1).

**Code read for order hazards (none live):** `frames`, `queues` and `candidates` are written as JSON objects (order-free).
Every place that joins a dictionary into text sorts it first (framer summary, router summary, `facts.reasoning`,
owners). The main queue tie-break is by key. `DocumentFlow.findRef` sorts the documents. Keep it that way: any new
`dict.map { … }.joined` in a step summary or warrant would show up as a changed `warrant_hash` or reason.

### Things the audit surfaced (not randomness)

1. **Warrant-writer recordings answer only by request id.** Their content keys (`Recordings.key(facts)`) never match
   the emulator's facts, so a case answers only through `input_ref: {request: rNN}`. `POST /emulator/seed` tags its
   cases with the sample id, but a bare `POST /intake` does not. Without the tag, r01 and r02 fall back to the template
   (`decided_by: template (no recording)`). That run is deterministic but is not what the reference recorded. **Fixed
   for scenarios:** `EmulatorEngine.tagRequest` (new, internal) tags the case as the seed does, and `EmulatorTarget`
   calls it for sample requests. An inline request about the same docket still gets the template, so X5 (recording
   coverage, H3) should report it.
2. **The strong reader mislabelled a miss.** When it had no recording for any flagged field, its step said
   `mode: no recording` but `decided_by: model`, which claims a model decided (r04, field review). R5 caught it.
   **Fixed:** a one-token label change in `CaseRun.reader`, so `decided_by` is now `no recording` when the mode is.
   The walk itself is unchanged.
3. **r05 has no fast-reader recording** for `inv-copperleaf-0001` (0 of 25 lines). The reader's `on_missing: escalate`
   sends it to `ap`, escalated, and says so. The lab's golden case (`conformance/cases.json`) has the extractor `ok`.
   The outcome level passes (route, ap). The path level (H1) will show the difference: record it, or expect the
   escalation.
4. **Refused and person decisions still name a recipe** (r07, r08, r09 → `document-to-record`), exactly as the lab's
   `expected` does. The generated scenarios expect it too.

## H0 · what was built

- `app/Sources/OneRoofCore/Scenarios/`: `Scenario.swift` (the model), `ScenarioCodec.swift` (the YAML subset,
  `extends`, unknown keys kept at every level, problems per file), `ScenarioTarget.swift` (`EmulatorTarget`, a fresh
  engine with `stateDir: nil`), `ScenarioRunner.swift` (parallel, outcome level, one-line results), `Normalise.swift`
  (`ScenarioEvidence`, `NormalisedOutcome`), `SystemRules.swift` (R3, R5, R6).
- `references/acme-2015/scenarios/r01-…yaml` to `r12-…yaml`: generated by `tools/reference_scenarios.py` from each
  sample's `expected`. The same script adds them to `data/MANIFEST.yaml` (total 1,812,960 bytes, under the 10 MB
  budget). `tools/export-reference.py` calls it, so a fresh export keeps the suite.
- Tests: `ScenarioCodecTests` (5), `ScenarioRunnerTests` (6), `SystemRuleTests` (7), `ScenarioDeterminismTests` (1).

### Decisions taken (recorded, not asked)

- **File names** are `scenarios/<id>.yaml` with ids like `r10-payment-refused`. This follows § 22.5.1 and the § 22.17
  proof line. The issue's "r01…r12.yaml" is read as that set.
- **`extends`:** the child's top-level keys replace the parent's. Under `expect`, each level the child writes (outcome,
  path, budget) replaces that level whole, and the levels it leaves out are inherited. Otherwise
  `r01-matcher-times-out` would inherit r01's `after_people: approved`, which its `people: []` contradicts.
- **Not checkable yet:** `path`, `budget`, `after_people`, `people` and unknown expectation keys are listed per run in
  `notCheckable`. They are never counted as a pass. A scenario with `faults:` is **skipped** ("faults run from H1"),
  because running it without its faults would prove nothing.
- **Generated expectations:** decision, intents, and recipe (null allowed), with `ends` only where the decision implies
  it (refuse → refusal, person → person). No `reason_contains`: the lab's reason wording is not the contract. `safe_on`
  is all three targets for intake refusals, and the emulator only for everything else. `modes` is left out (every mode).
- Run modes other than `mock` are skipped ("only all-mock runs exist yet").

## Open

- H1: wires (gap 1), `decide()` continuing (gap 2), people + cast, faults, path/budget levels, R1 R2 R4, and dropping
  `decisions[].at`.
- H2: baselines will hold `NormalisedOutcome.json` (pretty, sorted keys) as the `.baseline/<id>.json` format.
- The X5 report for warrant-writer content keys (finding 1) and the r05 recording gap (finding 3).
- `SystemProjectChecks.allFiles` skips hidden files, so `scenarios/.baseline/` (H2) will not need manifest entries.
  The 12 scenario files do.

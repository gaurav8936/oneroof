# Scenarios (the system test): Linear-ready issues

**Team:** LAB · **Project:** LAB-ONEROOF-STUDIO (milestone "V2 · H · Scenarios"), or its own project
`LAB-ONEROOF-SCENARIOS` if the owner prefers. **Design:** `design-section.md` § 22 (to land as § 22 of
`design/handoffs/20261204_redesign_v2/design-reference-v2.md`). Commits: `<KEY> · [lab-oneroof-studio] subject`.
IDs below (SCN-…) are local placeholders. Replace them with LAB keys when filed. "Depends on" lists other SCN ids or F
phases.

## Decisions (file first; each is a one-paragraph record with the recommendation)

| ID | Title | Type | Done when | Depends on |
|---|---|---|---|---|
| SCN-D1 | Name the place: **Scenarios** (copy: "the system test"), under the line Emulator · Scenarios · Learn | Decision | owner picks; D45 recorded in the design reference; `Place` case name fixed | — |
| SCN-D2 | Running cadence: X1–X10 + impacted scenarios all-mock on every save; mixed/real on demand; real required at Ship | Decision | D46 recorded; `suite.yaml` `on_save` default set | — |
| SCN-D3 | Scripted people: shared `scenarios/cast.yaml` (people from `data/register/reviewers.json`) + inline overrides | Decision | D47 recorded; cast schema agreed | — |
| SCN-D4 | Real mode: N = 3, outcome and rules 3/3, path by majority, disagreement = *unsteady* (blocks Ship) | Decision | D53 recorded | — |
| SCN-D5 | Check-ID collision: canvas checks C1–C12 vs test categories C1–C8; scenarios use R/X. Rename one family? | Decision | owner picks; the losing family renamed in docs and code comments | — |

## Spikes

| ID | Title | Type | Done when | Depends on |
|---|---|---|---|---|
| SCN-S1 | Emulator `CaseRun` walks `transitions` via `TransitionEngine` (gap 1) | Spike | a note + prototype: every Acme case records `{from, to, when}` per hop; `EmulatorConformanceTests` and `EmulatorScenarioTests` still green; cost of the change estimated | — |
| SCN-S2 | Determinism audit of mock mode | Spike | 12 samples × 10 runs on fresh engines give identical normalised outcomes; every non-deterministic field (`created_at`, `ms`, `Date()` in ids) listed and either normalised or fixed | — |
| SCN-S3 | `oneroof-scenarios` on Linux | Spike | list of Apple-only imports on the runner's path (`Security` in `Emulator/Slots.swift`, `CryptoKit` in `SystemProjectChecks.swift`, …) and a go/no-go for a Linux build; darwin agent stays the default | SCN-H2a |

## H0 · Scenario core

| ID | Title | Type | Done when | Depends on |
|---|---|---|---|---|
| SCN-H0a | `OneRoofCore/Scenarios`: `Scenario`, `Expectation` (outcome level), `ScenarioCodec` (ProjectYAML subset, `extends`) | Deliverable | `ScenarioCodecTests`: the three § 22.5.2 examples parse and round-trip; unknown keys open in YAML view, never dropped | SCN-D1 |
| SCN-H0b | `EmulatorTarget` + `ScenarioRunner` on a fresh `EmulatorEngine(project:, stateDir: nil)` per scenario, parallel | Deliverable | the user's emulator state file is unchanged after a suite run; 12 scenarios run in parallel without shared `seen`/cases | SCN-H0a |
| SCN-H0c | Generate the Acme 2015 suite: `references/acme-2015/scenarios/r01…r12.yaml` from `data/requests/*.json` `expected`; manifest updated | Deliverable | 12 files; `data/MANIFEST.yaml` lists them (C8 manifest check green); reference stays under 10 MB | SCN-H0a |
| SCN-H0d | System rules R3, R5, R6 + `NormalisedOutcome` | Deliverable | `SystemRuleTests` pass/fail per rule; 12/12 pass all-mock in < 5 s; r10 flipped to `route` fails with a one-line reason | SCN-H0b, SCN-S2 |

## H1 · Path, budget, people, faults

| ID | Title | Type | Done when | Depends on |
|---|---|---|---|---|
| SCN-H1a | `CaseRun` records transitions (gap 1), from SCN-S1 | Deliverable | trace has a `transition` per hop; r01 shows `checker → router when escalate` | SCN-S1, F0 |
| SCN-H1b | `decide()` continues the recipe after a gate answer via `TransitionEngine.answer` (gap 2) | Deliverable | approving r01 runs any post-gate stages; reject ends per `on_reject`; existing endpoint tests green | SCN-H1a |
| SCN-H1c | Path level (`passes`, `wires`, `avoids`, `steps`, `rounds_max`) and budget level | Deliverable | r01 scenario (§ 22.5.2) passes all three levels; each assertion has a failing test | SCN-H1a |
| SCN-H1d | Scripted people + `scenarios/cast.yaml` (people must exist in the register) | Deliverable | r01 with `approve` ends `approved`; an unknown reviewer is an X10 problem | SCN-H1b, SCN-D3 |
| SCN-H1e | Rules R1, R2, R4 | Deliverable | a test project wiring warrant-writer straight to a write fails R2; a hosted slot on a confidential role fails R1 even if the slot guard is bypassed | SCN-H1c |
| SCN-H1f | Faults: `FaultPlan` + run-only `Slot.Kind.fault` (timeout, error, malformed, empty, missing_recording, slow, register_miss, write_fails) | Deliverable | `r01-matcher-times-out` ends with `regaff`, escalated; `FaultTests` one per kind; fault slots never appear in saved emulator state | SCN-H1c |

## H2 · CLI, baselines, CI

| ID | Title | Type | Done when | Depends on |
|---|---|---|---|---|
| SCN-H2a | SwiftPM executable `oneroof-scenarios` (OneRoofCore only) + `roof scenarios run/check/impact/accept/draft/estimate` | Deliverable | `swift run oneroof-scenarios run --project references/acme-2015 --mode mock` exits 0; exit codes 0/1/2/3 tested | SCN-H0d |
| SCN-H2b | Output: `--json`, `--junit`, `--verdict` (Factory `Verdict` format) | Deliverable | `Verdict.parse` reads the file; JUnit opens in Woodpecker's test view | SCN-H2a |
| SCN-H2c | Baselines: `scenarios/.baseline/<id>.json`, *changed* result, `accept --note` | Deliverable | editing one recording → that scenario *changed*, exit 1; `accept` → green, baseline diff in git | SCN-H2a, SCN-H1c |
| SCN-H2d | Woodpecker `test-mac` step runs the Acme suite; `suite.py` C4 reads its JSON | Task | a PR shows the suite in test-mac; C4 on the suite page says "Acme 2015 scenarios 12/12" | SCN-H2b |

## H3 · Cross-place checks and file contracts

| ID | Title | Type | Done when | Depends on |
|---|---|---|---|---|
| SCN-H3a | `CrossPlaceCheck` X1, X2, X5, X6, X7, X8, X10 over project files (+ `SystemProjectChecks.checkAll`) | Deliverable | `CrossPlaceCheckTests` pass/fail per check; reference clean; `roof scenarios check` < 50 ms | F2, SCN-H2a |
| SCN-H3b | X3 models pinned (gap 4): add `models:` pins to `package/manifest.yaml` (or `version` in `models.yaml`) in the reference | Deliverable | X3 green on the reference; unpinning a model turns it red with "pin current" | SCN-H3a |
| SCN-H3c | X9 schemas: `OneRoofCore/Resources/schemas/*.schema.json` for every exchanged file (incl. scenario, suite, cast) | Deliverable | every reference file validates; a malformed `intents.json` fails with file and path | SCN-H3a |
| SCN-H3d | X4 agent type matches its wire | Deliverable | swapping an Interpreter into the matcher slot is red | F5, SCN-H3a |

## H4 · The place (Check mode)

| ID | Title | Type | Done when | Depends on |
|---|---|---|---|---|
| SCN-H4a | `Place.scenarios` on the rail (under the line, between Emulator and Learn) + `ScenariosPage` Suite / Rules / Static / History tabs | Deliverable | C7 renders it in daylight and midnight; the stage question shows | SCN-H2c, SCN-D1 |
| SCN-H4b | Item view: last runs, `OutcomeDiffView`, Accept with note | Deliverable | a changed scenario shows the first divergence in one line; Accept writes the baseline | SCN-H4a |
| SCN-H4c | Header chip `Scenarios n/m · t ago` (green / amber / red / stale) | Deliverable | chip updates after a run; a click opens the first scenario that needs attention | SCN-H4a |
| SCN-H4d | Replay on the system map (ReplayOverlay = RehearseOverlay fed a `ScenarioRun`) + **Open in Build** | Deliverable | a forced failure lights the expected path ghosted, the actual solid, the divergent block red; Open in Build lands on that block in its place | F4, F7, SCN-H4b |

## H5 · Authoring on the canvas, coverage, drafts

| ID | Title | Type | Done when | Depends on |
|---|---|---|---|---|
| SCN-H5a | `ScenarioWorkbench`: drag request, must-pass / must-not-reach pins, drop person on gate, drop fault, budget frame; Graph ⇄ YAML | Deliverable | a scenario built only by dragging saves YAML equal to the hand-written r01; keyboard path for every gesture (D44) | F1, F7, SCN-H4a |
| SCN-H5b | Coverage overlay + holes strip | Deliverable | Acme shows untested intents, wires, gate answers and output values; counts match the last mock run | SCN-H5a |
| SCN-H5c | Draft a scenario on a hole; from intake examples; from New system Q6 | Deliverable | drafting on a hole yields a passing ghost scenario; *Create project* writes `scenarios/` with Q6 drafts | F5, F8, SCN-H5b |
| SCN-H5d | Rehearse reads scenarios (chips = scenarios touching the recipe) + "Make this a scenario" | Task | Factory → Rehearse chips equal the scenario list for docket-change-to-action | F4, SCN-H4a |

## H6 · Impact and on-save

| ID | Title | Type | Done when | Depends on |
|---|---|---|---|---|
| SCN-H6a | `Impact` from codecs (file → blocks → scenarios via baseline paths) | Deliverable | `ImpactTests`: guard edit → only docket scenarios; `models.yaml` edit → all | F0, SCN-H2c |
| SCN-H6b | `ScenarioStore` on-save runs (debounce 1 s, cancel on next save) + run-bar line in every Build place | Deliverable | editing the guard updates the chip in < 2 s; Intake's contract-board run bar = suite filtered to outcome | F3, SCN-H6a, SCN-D2 |

## H7 · Mixed and real

| ID | Title | Type | Done when | Depends on |
|---|---|---|---|---|
| SCN-H7a | Cassette sink (`EmulatorEngine.recordingSink`), never writing `data/recordings/` (gap 6) | Deliverable | a mixed run leaves `data/recordings/` byte-identical; replaying its cassette gives an identical outcome | SCN-H2a |
| SCN-H7b | Plug-in acceptance: a slot is accepted only if the role's conformance fixtures pass (gap 5) | Deliverable | a command slot that answers wrong on one fixture is refused with the fixture named | — |
| SCN-H7c | Real mode: N-run, *unsteady*, `ExamRunner.wilson` for path agreement | Deliverable | `NRunTests` with a fake slot that flips once in 3 → unsteady | SCN-H7a, SCN-D4 |
| SCN-H7d | Suite budgets: pre-run estimate (cost tier × baseline model steps), hard stop, exit 3 | Deliverable | over-budget run stops, rest skipped with reason; estimate shown before Run real | SCN-H7c |
| SCN-H7e | Failed real case → scenario, redacted by the input gate's PII detector; refused if its data class may not sit in the project | Deliverable | a case with an IBAN becomes a scenario with it masked; a restricted case is refused with the reason | SCN-H7a |

## H8 · Ship, smoke, Factory

| ID | Title | Type | Done when | Depends on |
|---|---|---|---|---|
| SCN-H8a | Ship: Scenarios gate block in the package composer; `PromotionGate.decide(…, scenarios:)`; manifest `scenarios:`; `PackageChecks` "Scenarios that must pass" | Deliverable | a package with one failing real scenario cannot promote; mock results show *rehearsed* and do not open the gate | F6, SCN-H7c |
| SCN-H8b | `ConnectedTarget` (SystemClient) + post-deploy smoke (`safe_on` only) + `install.smoke` as scenario ids | Deliverable | staging smoke runs r11 / r10 / r03 green; a non-`safe_on` scenario is skipped with reason; red smoke marks the deploy unhealthy | SCN-H8a |
| SCN-H8c | Contract check of the runtime's answers against X9 schemas during smoke | Deliverable | a target returning a renamed field fails smoke with "different contract than the emulator" | SCN-H3c, SCN-H8b |
| SCN-H8d | Ninth recipe type *Fix until scenarios pass* (builder crew; checker = `roof scenarios run --verdict`) | Deliverable | on a seeded bug the crew turns the suite green in mock within 3 rounds; the owner gate shows the diff and baselines to accept | F3, SCN-H2b |
| SCN-H8e | Canary: smoke on the canary slice, outcomes compared with the old version | Deliverable | a changed outcome on canary shows as a baseline-style diff and holds the cut-over | SCN-H8b |

## Tasks (housekeeping)

| ID | Title | Type | Done when | Depends on |
|---|---|---|---|---|
| SCN-T1 | Land § 22 in `design-reference-v2.md` (+ Appendix A palette row, § 3 vocabulary, § 20 canvas page "V2 · 08 Scenarios") | Task | design reference updated; decisions D45–D60 listed in § 17 | SCN-D1…D4 |
| SCN-T2 | Fix example data that disagrees with the files: screen 02-5 sample chips and F4's proof ("sample 03 … guard overruling"); GO 166 docket is **r01**, r03 is the obligation lookup | Task | 02-5 chips match r01–r12 `expected`; F4 proof names r01 | — |
| SCN-T3 | Fill the empty `intent-refiner.jsonl` and `judge.jsonl` recordings, or mark those roles `on_missing` explicitly in the reference | Task | X5 green on the reference with `llm_refinement` on | SCN-H3a |
| SCN-T4 | Draw the Scenarios screens on the design canvas: Check (suite), item with diff, Build (authoring on the map), coverage, replay | Task | five screens on the V2 canvas, linked in Play | SCN-T1 |

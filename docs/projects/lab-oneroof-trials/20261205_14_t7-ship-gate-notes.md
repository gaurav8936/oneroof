# Trials T7 mixed and real mode, and the Ship gate: notes for review

**Status:** rebased onto live e28b6481 (T2h + T0m, T3, T4), built in worktree `lab-oneroof-trials-t7-ship-gate` (branch `wt/lab-oneroof-trials/t7-ship-gate`), not landed · **Date:** 2026-12-05 · **Workstream:** LAB-ONEROOF-TRIALS (T7: LAB-2729 to LAB-2733; old H7/H8: LAB-2568, LAB-2569, LAB-2570, LAB-2571, LAB-2572, LAB-2573, LAB-2576)

> **One line:** Trials can now run in mixed and real mode. Real answers go to a per-run cassette and never into
> `data/recordings/`, and a run replays from its cassette with identical outcomes. Real mode runs each scenario 3 times,
> and all 3 runs must agree on every expectation, probe and invariant, or the scenario is *unsteady*. A slot is used
> only after its role's conformance fixtures pass. A budget gets an estimate before the run and a hard stop during it
> (exit 3). `trials/.realpass.json` keeps each scenario's last real pass, and the T4 planner picks the Ship-gate
> scenarios that cross a change since then. The package composer has a third gate: Promote is held until the
> Ship-gate set has passed in real mode. Skipped counts as not passed, and mock results show as "rehearsed" and never
> open the gate. No paid model was called: real mode was proved with stand-in slots (the CPU matcher v2, command
> slots, and labelled stand-in slots).

## What was built

| Piece | Where |
|---|---|
| Cassette sink and replay: `TrialCassette` (one per scenario run), `CassetteBook` (one file per stored run, beside it in the run store) | `app/Sources/OneRoofCore/Trials/Cassette.swift` (new) |
| Engine hooks: the run's cassette (record or replay), a labelled `stand-in` slot kind, `costPerCallUSD` and `pin` on a slot, slot costs added to the case's dollars, `record: true` ignored while a cassette is attached, a test-only `SlotRunner.stub` | `Emulator/EmulatorEngine.swift`, `Emulator/Slots.swift` |
| Mixed and real mode: `RealSlotPlan` (`trials/slots.yaml`, or `--slots FILE`, or `--slots stand-in`), `RoleFixtures` + `SlotAcceptance` (plug-in acceptance), `RealSetup`, `RealAgreement` (N runs, signature, unsteady), `RealEstimate`, `RealModeRunner` (budget meter) | `Trials/RealMode.swift` (new) |
| `ScenarioResult.unsteady`; the runner takes a `RealSetup`; real mode skips a scenario whose model role answered from a recording; path step `mode: mock` holds as `real` in mixed and real mode; slots go into the rule context (I1, I5); every invariant on at the Ship gate | `Trials/ScenarioRunner.swift`, `PathAndPeople.swift`; `RunStore.swift` and `ScenarioReport.swift` store and count unsteady (`real_runs` per scenario) |
| Last real pass and crossing-change selection on T4's planner | `Trials/RealPass.swift` (new) |
| Ship gate: `ShipGateSet` (T3's set that holds Promote), `TrialsGate` (rows, reasons, cached for views), `PromotionGate.decide(…, trials:)` | `Trials/ShipGate.swift` (new) |
| Package composer: third gate `trialsGate`, `allGatesPass`, block `gate.trials`, Promote held, promotions record the trials line | `BuildPlaces/PackageComposer.swift`; inspector `ShipGateTrialsInspector` in `OneRoofWorkbench/BuildPlaces/TrainShipBuild.swift`; app callers in `OneRoof/UI/V2/V2Studio.swift` and `V2StudioPlaces.swift` |
| Efficacy real points (cost against right outcome from the newest stored real and mixed runs; cost a case from real runs; Overview cost tile) | `Trials/Efficacy.swift`, `EfficacyOverviewTiles.swift`, `OneRoofWorkbench/Trials/EfficacyPage.swift`, `TrialsCheckT5.swift` |
| Failed real case → redacted ghost scenario (`PIIRedactor`, `RealCaseDraft`) | `Trials/RealCaseDraft.swift` (new) |
| CLI: `run --mode mixed|real [--ship-gate] [--slots] [--runs]`, `estimate`, `replay N`, `ship-gate`, `draft --from-real N:ID [--confirm]` | `Trials/RealModeCLI.swift` (new); `TrialsCLI.swift` dispatch lines only |
| Ninth recipe type "Fix until the trials pass" (checker `roof trials run --mode mock --verdict trials.verdict`, 3 rounds) | `Graph/RecipeTypes.swift` |
| Acme: matcher conformance fixtures (24 recorded pairs, 8 per label, bar 0.70), listed in the manifest | `references/acme-2015/conformance/roles/matcher.json`, `data/MANIFEST.yaml` |
| Tests | `Tests/OneRoofCoreTests/TrialsRealModeTests.swift` (MixedModeTests 3, NRunTests 4, RealBudgetTests 3, RealPassTests 2, ShipGateTests 5, RealCaseRedactionTests 3, FixUntilTrialsPassTests 1), `TrialsAcmeM3Tests.swift` 3, `Tests/OneRoofWorkbenchTests/TrialsT7ViewTests.swift` 2; updated F6 (both targets), FactoryBuild, TrialsCLI, Fault, ScenarioRunner, Suites tests |

## Proof

- **Mixed mode** (`MixedModeTests`): a mixed run with a local matcher (a command slot, `record: true` set on purpose) on the 13 stories: the matcher steps run `real`, every other model step stays mock, and baselines are not compared. The cassettes are written beside the stored run, never in the project. The matcher script is then deleted and the run replays from its cassettes: **every outcome identical** (normalised outcome compared byte for byte), and the `data/recordings/` hash is unchanged before, after and after the replay. A hosted slot is refused before anything runs ("no paid calls").
- **N runs** (`NRunTests`): a stub slot that answers *equivalent* on run 2 and *material* on runs 1 and 3 makes r01 **unsteady** ("run 2 of 3 disagrees with run 1: …"); runs 1 and 3 have the same signature and run 2 differs. Unsteady is stored (`real_runs`, counted as failed) and read back. A steady slot passes with one signature. A model role with no real slot makes the scenario skipped with the role named.
- **Plug-in acceptance**: with no fixtures the slot is refused ("no conformance fixtures for matcher …"); a matcher that answers *unrelated* gets "0 of 3 fixtures agree" and nothing runs; a right one gets "3 of 3 fixtures agree".
- **Budget** (`RealBudgetTests`): an estimate over `--budget-usd 0.001` starts nothing and exits 3 (`estimate` and `run`); a clock that jumps 5 s a reading with `--budget-seconds 8` stops the run after the first scenario, skips the rest "over budget: the suite stopped", exit 3. The estimate equals what the run spent (r01 × 3; and on Acme's whole set, $0.22008 estimated = $0.22008 spent).
- **Last real pass** (`RealPassTests`): after a stand-in real pass of all 15, nothing is selected. A setting on `recipes/obligation-lookup.yaml` selects exactly the stories whose last real pass ran that recipe (the hand walk: r03 and r12, "passes obligation-lookup/lookup, which changed since its last real pass"); r01 is carried ("1 file(s) changed since, none on its path"). A scenario with no real pass is "never passed in real: always selected"; one whose latest real run failed is selected.
- **Ship gate** (`ShipGateTests`):
  - one failing real scenario (r01 with a matcher that calls every pair equivalent, 3 of 3) → row *failed*, `PromotionGate.decide(…, trials:)` refuses with "Trials: S-01 r01-go166-rule-change: failed", the composer's `blocked(.staging)` says it, `promote` throws, the gate block is red;
  - **mocks never open it**: an all-mock pass of every scenario, stored → every row *rehearsed*, headline "Rehearsed only: mocks never open the gate";
  - **skipped counts as not passed**: r01 skipped in real (no warrant-writer slot) and r02 skipped for budget both hold Promote with the reason;
  - **a passing stand-in real run opens it**: `run --mode real --ship-gate --slots stand-in` runs all 15 × 3, exit 0, the gate opens (labelled stand-in), the composer's trials gate is lit; after the lookup-recipe fix only the crossing stories re-run (the header says "2 of 16"), and the gate opens again.
- **Redaction** (`RealCaseRedactionTests`): r09's "IBAN DE89 3704 0044 0532 0130 00" becomes `[redacted:iban_like]` (the sender's address `[redacted:email]`); the draft is a ghost with `traces.source.kind: real_failure`; it is written only with `confirmed: true`; a restricted case (r10, restricted finance) is refused and nothing is written; r09 is refused as confidential when the project holds public and synthetic only.
- **Ninth recipe type** (`FixUntilTrialsPassTests`): the type's finish line is `roof trials run --mode mock --verdict trials.verdict`; a seeded red set (intake threshold 0.80, r03 breaks) turns green in round 2 of 3. The fixer there is a scripted stand-in (no agent was started).
- **Snapshots** (light and dark, `app/build/test-artifacts/trials/`, gitignored): `trials-t7-ship-gate-held-{light,dark}.png` (failed, skipped, stale and carried rows), `trials-t7-ship-gate-open-{light,dark}.png`, `trials-t7-efficacy-real-{light,dark}.png` (all-mock, mixed and real points).

## The documented "real" run (TR-44)

`TrialsAcmeM3Tests.testAcmeM3StandInRealShipGateRun`, on a copy of Acme (the reference is read-only), artifact `app/build/test-artifacts/trials/t7-acme-real-run.txt`:

- **Set:** `trials/suites.yaml` set ship-gate (T3: Regression), 15 stories × 3 runs, including the two multi-request `thread-…` stories; every invariant on, X1–X12 clean.
- **Slots:** matcher = **CPU matcher v2** (F6's classic model, trained here: 493 pairs, held-out agreement 88% [73–95%], n = 34, 8.8 s), played through its `predict.py` command slot. Every other model role (fast reader, strong reader, warrant writer, judge, refiner) = a labelled stand-in slot that answers from the recordings.
- **Plug-in acceptance at Acme's bar: matcher v2 was REFUSED** (14 of 24 fixtures agree, bar 0.70). The fixtures are balanced, 8 per label, and v2 is weak on *material* and *unrelated* (F6 already saw material recall 4/7). For the documented run the bar was lowered to 0.50 **on the copy only**; Acme's file keeps 0.70.
- **Cost (stand-in figures, not prices):** estimate $0.22008, spent **$0.22008**, budget $5.00 (T3's `defaults.budget.real`). 972 real answers: 864 from matcher v2, 108 from stand-in slots. 96.2 s wall (python starts once per pair).
- **Result: 13 of 15 passed, 2 failed, 0 unsteady, 0 skipped; the gate stays held.** Both thread stories pass (thread-r01 with v2 in the loop, 82 matcher calls a run; thread-r09 with no model call).
  - r01: "step guard result ok, expected escalate": with v2's labels the guard no longer escalates, so r01's path probe breaks (3 of 3 runs agree).
  - wait-r01: "took 8.695 s, expected at most 2.000 s": the story's time budget, broken by the python matcher's wall time.
  Both are real findings about v2 in the loop, not expectation edits. Every scenario was steady (one signature per scenario over its 3 runs).
- Real hosted runs stay with the owner: `ONEROOF_TRIALS_ALLOW_HOSTED=1`, a `trials/slots.yaml` with hosted slots that each carry `costPerCallUSD`, then `roof trials estimate --mode real --ship-gate` and `roof trials run --mode real --ship-gate`.

## Final counts

- **Rebased onto e28b6481** (Trials T2h + T0m: 16 stories, two multi-request `thread-…` stories in Regression, every story written with probes incl. `to_person`, `refused`, `follow_up`). Conflicts: `ScenarioRunner.checkLevels` (kept T0m's follow-up check and T7's real-mode path check) and `data/MANIFEST.yaml` (took the regenerated file and re-added the matcher fixtures entry; `tools/reference_scenarios.py` keeps entries it does not write).
- **Under the shared lock, after the rebase:** the package (app target included) builds; `swift test --filter` T7 tests + `Trials|Scenario|Suites|Hold|SignedAccept|MultiRequest|Efficacy|Coverage|Impact|F6|FactoryBuild` = **261 tests, 0 failures** once the redaction fixture was moved to the probe form (r09's `to_person … recipe`, r10's `refused … intents`); the re-run of the touched groups is 11 of 11 green.
- **Before this rebase** the full package was **2,212 tests, 0 failures, 3 skipped** (the three print-only smoke tests).
- **`bash tests/run.sh`:** 86 passed, 0 failed.
- **Acme all-mock:** `oneroof-trials run --project references/acme-2015` → **16/16 · 0 failed · 0 changed** · 0 skipped, 1.44 s.
- **`oneroof-check references/acme-2015`:** `clean, 0 warning(s) · checks R0–C17`.
- **T1 open:** Trials place from a stored run, median **265.6 ms** (max 266.3), under 300 ms; Overview from a stored run 229.8 ms.
- **New tests: 26** (Core 24: MixedModeTests 3, NRunTests 4, RealBudgetTests 3, RealPassTests 2, ShipGateTests 5, RealCaseRedactionTests 3, FixUntilTrialsPassTests 1, TrialsAcmeM3Tests 3; Workbench 2: TrialsT7ViewTests). Updated: F6BuildPlacesTests, F6BuildViewTests, FactoryBuildTests (nine types), TrialsCLITests, FaultTests, ScenarioRunnerTests, SuitesTests.

## Choices made (recorded, not asked)

1. **Where cassettes live:** beside the stored run (`<trial-runs>/<project>/cassettes/<run>.json`), one file per run, one cassette per scenario and run index. Never in the project, never in git (D52). While a cassette is attached, a slot's `record: true` is ignored.
2. **Replay** compares normalised outcomes byte for byte (sorted-key JSON of `NormalisedOutcome`) and calls nothing: a replayed slot answers only from the cassette; a missing entry is a slot error, never a live call.
3. **Mixed mode** plugs in the plan's `mixed:` roles (default: every role in the plan); the rest answer from recordings. Mixed and real never compare with mock baselines (their step modes differ by design, Q5).
4. **Real mode** requires every model role to answer through a slot: a step answered from a recording makes the scenario *skipped* with the roles named, which holds Promote.
5. **Agreement signature:** every expectation (by id and position, path ones included), every probe status and every invariant, without messages (real wording may differ). Any difference between the 3 runs is unsteady; a mix of skipped and ran is unsteady too.
6. **Path step `mode: mock`** (an all-mock expectation) holds in mixed and real mode when the step answered `real`; `decided_by: recording` holds as `model`. The path is the same, only who answered differs.
7. **Plug-in acceptance:** fixtures in `conformance/roles/<role>.json` (`agree_at_least`, `required` keys, cases with `argmax` or `fields`). No fixtures → refused. A labelled stand-in slot needs none (its answers are the recordings). Acme's matcher fixtures are 8 recorded pairs per label with the recorded teacher's top label, bar 0.70 (F6's held-out bar).
8. **Stand-in slots** are a new slot kind, `stand-in`, labelled everywhere (cassette `stand_in`, CLI "stand-in costs, not prices", gate tag "stand-in slots", Efficacy "(stand-in)"). `--slots stand-in` gives one for every recorded role, at stand-in costs per call: matcher $0.00002, fast reader $0.0008, strong reader $0.006, warrant writer $0.004, judge $0.002, refiner $0.0005. These are not quoted prices.
9. **Hosted slots are never called** unless `ONEROOF_TRIALS_ALLOW_HOSTED=1`; even then a hosted slot without `costPerCallUSD` cannot be estimated, so nothing runs. This lane never set it.
10. **Estimate** = one free dry pass with every planned slot swapped for a stand-in (the recorded path), so it counts exactly the calls the run makes on that path, × runs × each slot's cost. An estimate over the budget starts nothing (exit 3); during the run the meter stops between scenarios (exit 3, the rest skipped), and 3 wins over 1 as before.
11. **Budget source:** `--budget-usd/--budget-seconds`, else `suites.yaml` `budget.real` / `defaults.budget.real` (Acme: $5, 1,800 s).
12. **`trials/.realpass.json`:** each scenario's last real pass (time, run, runs, stand-in, dollars, signature, the normalised outcome it passed with) and latest real result; file hashes kept once per project state. Ignored as changes: the file itself, mock baselines, `emulator-state/`, `package/promotions.json` and `package/packages/` (records Ship writes, not parts of the system). Not written in a read-only project (a reference); the CLI says so.
13. **Crossing selection** uses T4's `ProjectDiff.wholeFiles` → `ImpactPlanner.walk` → `ImpactPlanner.select` on the path of the last real pass, grouped by project state. Whole files, not field diffs: the old contents are not kept, so a change selects every part of its file (coarser, never quieter). A failed, unsteady or skipped latest result is always selected.
14. **Gate rows:** passed (on the project as it is now), carried (last pass stands), stale, failed, unsteady, skipped, rehearsed (mock only), not run. Only passed and carried open. Cross-place errors (X1–X12) always hold. A project with no trials is not held.
15. **The Ship-gate set** comes from T3's `TrialSuites` (the set that holds `promote`, else `ship-gate`); with no suites file, every story in `trials/scenarios/`.
16. **`run --ship-gate`** runs only the crossing stories, 3× each, with every invariant on; `run --set ship-gate` (T3) runs every member.
17. **Cost a case on Efficacy** is the **mean** over stories (many cases call no model, so a median reads $0). Real and mixed points come from the newest stored run in each mode; a mode with none stays a hollow "not run yet" point.
18. **Failed real case → scenario:** the case's data class is its use case's class in the controls; it must be in `system.yaml` `data_classes`. Redaction uses the input gate's own PII patterns plus the IBAN written in groups of four (the gate's one-token IBAN pattern misses it). The input gate itself is unchanged, so Acme's baselines stay byte-identical. Written only on `--confirm` / `confirmed: true` (provisional decision 1).
19. **Ninth recipe type** added to `RecipeTypes.all` (nine now); its budget is 3 rounds.
20. **Multi-request stories (T0m):** a follow-up goes through the same engine, so its real answers land in the same cassette and replay the same way; real mode also looks at the follow-ups' steps for model roles answered from recordings; the agreement signature already covers `follow_up`, `to_person` and `refused` (they compile to expectations and probes). A failed thread story drafts only its failed first request: the follow-ups and `follow_up` probes are not copied (said in the draft's header).
21. **F6 tests**: the composer's "Ready to promote" now needs the Ship-gate trials too, so the F6 fixtures record a stand-in real pass; the F6 view fixture also pins docket recipe v2 in the rig and in r01's probe, as a team would with that bump (the gate caught both: X11 and r01's `routed_to … @1`).

## Open issues

- **Matcher v2 does not clear Acme's conformance bar** (14/24 at 0.70) and, plugged in, breaks r01's guard step and wait-r01's time budget. Owner decision: keep the bar (v2 is not ready) or retrain; and whether a story's `seconds_max` should apply in real mode at all.
- **No hosted real run was made** (house rule). The hosted path stops at the guard; the owner's run needs `ONEROOF_TRIALS_ALLOW_HOSTED=1` and priced slots.
- **The ninth type's loop with a real fixer agent** was not run (it would start a paid agent); the checker and the 3-round shape are proved with a scripted fixer.
- **Selection is by whole files** since the last real pass (old contents are not stored). Storing the passing project's files, or using git at the pass's commit, would allow field-level diffs.
- **Post-gate stage costs** (stages that run after a person answers) are in the cassette but not added to the case's `run.cost_usd`; the meter (cassette sum) is right, the per-case dollars can be low for such stories.
- **Overview cost tile** shows real cost only once the Efficacy tab has loaded the store (kept off the Overview's 300 ms path).
- **T6 (faults)** is not on live yet; faults stay skipped in real mode (D59), as before.
- **The app was not launched** (house rule); the app target builds and the views are covered by snapshot tests.


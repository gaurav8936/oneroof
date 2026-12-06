# V2 F6 · Evals, Train and Ship Build (+ LAB-2689): notes for review

**Status:** built in worktree `lab-oneroof-studio-v2-f6-evals-train-ship` (branch `wt/lab-oneroof-studio/v2-f6-evals-train-ship`, rebased on Trials T0 2336d85a, not landed) ·
**Date:** 2026-12-04 · **Workstream:** LAB-ONEROOF-STUDIO · **Issues:** LAB-2524, LAB-2624–LAB-2627, LAB-2651, LAB-2689

> **One line:** Evals, Train, Ship and the Emulator now have Check | Build. Build is, in order: a golden set builder whose
> bars are drawn with their intervals and re-score as you drag them (D39); an exam-run workbench (sets × versions ×
> triggers); a training pipeline that trains the classic matcher on this Mac's CPU and plugs v2 into the emulator
> (D40); a package composer whose two gates open only on real-mode exams (D41 / D18), with "What changed" from F9's
> GraphDiff; and the system map, where a double-click opens the Factory Designer.

## What was built

| Area | Where |
|---|---|
| Golden set core: bars, `BarVerdict` (D39), `Measure` (Wilson, bootstrap ECE), metrics palette, sources, synthetic cap, judge grader, freeze | `app/Sources/OneRoofCore/BuildPlaces/GoldenSetDesign.swift` |
| Classic matcher: 9 pair features, softmax regression, the Python predictor for the command slot, the dataset from the recordings, the split by docket | `BuildPlaces/ClassicMatcher.swift` |
| Training pipeline: compute zones, method ladder, C17 refusals, the canvas, files, `PipelineRunner` | `BuildPlaces/TrainingPipeline.swift` |
| Package composer: pinned parts, two gates, targets, promotions, snapshots, What changed | `BuildPlaces/PackageComposer.swift` |
| Exam-run plan (LAB-2651): sets × versions × triggers, `due`, `run`, files | `BuildPlaces/ExamRunPlan.swift` |
| Shared shell: place header, palette, toolbar (Tidy, Fit, Graph \| File), run bar, inspector, notes | `app/Sources/OneRoofWorkbench/BuildPlaces/BuildPlaceShell.swift` |
| Golden set builder view (bars panel, source / bar / judge inspectors) and exam-runs view | `OneRoofWorkbench/BuildPlaces/EvalsBuild.swift` |
| Training pipeline view and package composer view | `OneRoofWorkbench/BuildPlaces/TrainShipBuild.swift` |
| App host: `BuildPlacesCenter` (mode per place, ⌘1 / ⌘2, models on the open project and its emulator), `BuildPlacePage` | `app/Sources/OneRoof/UI/V2/V2BuildPlaces.swift` |
| Additive edits to shared files | `WorkbenchCanvas.swift` (+4: a wire's `chip`, a frame's `title`), `V2StudioPlaces.swift` (Train / Ship branch and switch), `V2Emulator.swift` (Build branch and switch), `EvalsV2.swift` (`EvalsPlace` Build branch and switch strip) |
| Tests | `Tests/OneRoofCoreTests/F6BuildPlacesTests.swift` (18), `Tests/OneRoofWorkbenchTests/F6BuildViewTests.swift` (9) |

## Choices made (no QA pause; each is a default the reviewer can flip)

1. **Structure through the file, not by hand.** Each build canvas is drawn from the place's own file, as F7 does for the
   system map. You add sources, bars, datasets and triggers from the palette (click) and set them in the inspector. A
   hand delete or rewire on the canvas is refused (`editor.structureLock`). Moving blocks is free.
2. **Palette rows are clicked, not dragged.** F1's drag inserts a recipe block into the editor; these palettes add to
   the place's design instead.
3. **D39 everywhere a bar is judged.** The verdict is passes / not proven yet / fails / no data. ≥ bars are judged on
   the lower bound and ≤ bars on the upper bound. The same rule applies in Ship's exam gate, not only in Evals.
4. **ECE gets a bootstrap interval** (400 resamples, seeded), since it is not a proportion. The other metrics use F2's
   Wilson `Rate`. A run's k and n are re-read, never its stated interval.
5. **Bars and the canvas.** A passing bar is lit, a bar that is not proven waits (amber), a failing bar is red. The
   bar → exam wire carries "not proven" or "fails". Dragging the dashed line, the inspector slider and VoiceOver's
   adjust action all call the same `setBar`. A change of verdict is announced.
6. **Sources.** Without a `sources:` key, sources come from the items: kind `real` → sample requests, `synthetic`,
   adversarial (ExamRunner's rule). Failed real cases are counted from the record: decisions a person corrected or
   rejected. A benchmark source names a catalog id (`EvalSources.table`) with its licence. It counts as built, not real.
7. **Synthetic cap 80 %.** Going over it is a run-bar problem and blocks freezing. Real and synthetic are reported in
   separate rows from the run's per-item `ok`. Each item counts in exactly one row.
8. **Freeze** writes `evals/frozen/<set>.v<N>.yaml`: sources, bars with their verdicts, the judge, and the items'
   sha256. It is refused on the reference, over the cap, with no items or with no bar. **A bar that is not proven
   does not block a freeze.** The set is the test; the verdicts are recorded in the file.
9. **Judge grader.** Its pairs come from `evals/judges/<id>.jsonl` (`{item, judge, person}`). It shows agreement with
   n, and Cohen's kappa. Its agreement is a bar (≥ 0.80 by default). Acme has no judge pairs (the judge was off in the
   lab), so it shows "n = 0", never a number.
10. **Compute zones** come from `train/zones.yaml`, else from F2's defaults: This Mac (local, CPU, up to confidential),
    Hosted GPU (public / synthetic), Inside the customer (everything). The zone is drawn as a zone frame round the
    method, coloured by the strictest class it holds.
11. **C17 on the canvas is C17 itself.** The pipeline turns into one job per dataset and runs
    `C17TrainingComputeInsideTheDataBoundary`. Dropping a restricted dataset into a hosted zone, or moving the method
    to a hosted zone while restricted (or confidential) data feeds it, is refused with C17's message. The pipeline
    saves `train/pipelines/<id>.yaml` plus the job it implies, `train/jobs/<id>.yaml`, so the project check sees the
    same arrangement (tested).
12. **The ladder.** Classic ($0, CPU) → fine-tune (LoRA, $3.10, GPU) → preference / RL ($18, needs 300 verdicts) →
    distil ($2.40). "Next method up" marks the rung failed. It moves the method into the first GPU zone the data
    allows, and raises the budget frame to the rung's cost. Dollar figures are placeholder rates for display only.
    Nothing is billed.
13. **Real training, on this Mac.** This was the honest option that is cheap enough to run here.
    - **Teacher and data.** The teacher labels are the lab's recorded cross-encoder answers, `matcher-pairs-acme-2015`
      = `data/recordings/matcher.jsonl`. This is the distillation that `datasets.yaml` describes. The 527 pairs were
      rebuilt by aligning the project's 12 dockets.
    - **Model.** A 3-class softmax regression over 9 exact features (token, trigram and number overlap, length ratio,
      modal and negation change, same opening).
    - **Split.** By docket, with NERC held out as `held_out_kinds` says. 493 pairs train and 34 held-out pairs on the
      3 NERC dockets are the exam.
    - **Result.** Held-out agreement with the teacher is **0.882 [0.734, 0.953]**, and the bar is **0.70 on the lower
      bound**: it passes. The run trains and examines in about 9 s. Material recall on the held-out pairs is only
      4 / 7 (0.57 [0.25, 0.84]), shown in the registry record. It is a first rung, not a replacement for the
      cross-encoder.
14. **Registry.** It is project-local, `train/registry.json`, so Ship can pin from it. The first time, the classic model
    the recipe already names (`ed-minilm-l6-3way@int8-23MB`) becomes v1, so the trained one is **matcher v2**, with
    parent `matcher:v1`.
15. **Plug into the emulator** uses the existing slot contract. The pipeline writes `predict.py` (standard-library
    Python 3, the same features and softmax; a test keeps Swift and Python equal to 1e-4) next to `weights.json`. It
    then `PUT`s a `command` slot for `matcher`. A docket case afterwards runs with the matcher step `mode: real`,
    `decided_by: model`. GPU rungs are not started (One Roof starts jobs on this Mac only, F2's rule); the run bar says
    so.
16. **The package's parts:**
    - the contract: 6 intake files, `contract.json`'s version or a content hash;
    - recipes, by their `version`;
    - models: the manifest's pins plus the registry's newest version per name;
    - agents that use a model;
    - images.
    An agent named like a model reads "matcher agent" in What changed.
17. **Gate one, the exam bar, counts real-mode results only.** Every set the manifest names needs a run with
    `mode: real` whose every bar clears on its interval. Emulator runs give `PromotionGate.emulatorReason` (D18), so a
    mock never promotes.
18. **Gate two, the package check:** `PackageChecks`, then C14's project half, then every model a recipe or agent names
    pinned in `models:` (H3), then all 6 contract files present.
19. **Targets.** The emulator always takes a package. Staging needs both gates. The customer VM stays a dimmed target
    with an "after staging" chip until staging has been promoted. Promotions are recorded in `package/promotions.json`.
    The deploy itself is F11 (Woodpecker → Kargo).
20. **What changed** compares with the newest `package/packages/<version>.json` snapshot ("Save package" writes one).
    Recipes are compared with `GraphDiff(from:to:)` through `RecipeCodec`, and the summary shows under the version
    line.
21. **The exam-run plan** is `evals/runs.yaml`, with results in `evals/exam-runs.json`.
    - The default plan holds every set (its newest frozen version, else the working set), the registry's newest
      versions, the package version, and four triggers: every package, every new model version, daily at 02:00, and
      by hand. "New verdicts (every 50)" is in the palette.
    - A package trigger takes package versions only, and a model trigger takes models only.
    - A schedule fires once a day.
    - Runs go to the emulator and are labelled mock.
22. **LAB-2689.** The Emulator place's Build mode shows `SystemMapView(model: FactoryBuildCenter.shared.systemMap())`.
    `BuildPlacesCenter.mapModel()` sets `FactoryBuildCenter.shared.showFactory` to open the Factory place, so a
    double-click goes through `host(_:)` → `openFromMap` → Designer at the block. The app target has no tests, so
    that path is covered by the app build. The workbench side (a host's `onOpenRecipe` takes the double-click, no
    split) is tested.
23. **Check | Build switch placement.**
    - Train, Ship and the Emulator: the switch sits in the `StudioHeaderBar` `leading:` slot (F3's pattern).
    - Evals: its own page has no such slot, so a thin strip with the switch sits over the Evals page.
    - All four: modes are kept in `UserDefaults` (`place.mode.<place>`), with hidden ⌘1 / ⌘2 buttons.
24. **Example data.** On the read-only reference the inspectors carry an EXAMPLE DATA tag. The golden set snapshot
    uses the screen's example numbers. The person's own project measures on its emulator, and the tag goes away.
25. **Two canvas hooks** (additive, 4 lines): a wire may carry `properties.chip` ("77%", "pass", "fail → next method
    up", "v1 → v2", "after staging"), and a frame may carry `properties.title` ("PINNED PARTS", "COMPUTE · THIS MAC ·
    LOCAL"). Neither key exists in recipe files.

## Proof

- **D39 re-scoring:** `testABarPassesOnlyWhenTheWholeIntervalClearsIt` and `testDraggingABarRescoresTheSet` use the
  screen's example: recall and false route pass; citations 0.97 [0.94, 0.99] against 0.95 is "not proven yet", with
  the run bar's sentence. Dragging to 0.93 proves it; 0.95 on recall fails. The canvas version is
  `testDraggingABarReScoresOnTheCanvasAndAnnouncesIt`.
- **Judge with n:** `testTheJudgeGraderShowsAgreementWithN` gives "agrees with people 0.905 [0.779, 0.962] · n = 42",
  which is not proven against 0.80. **Benchmark source:** `testSourcesShareAndTheSyntheticCap`.
- **Acme on a copy:** `testAcmeDocketsLoadMeasureAndFreezeOnACopy` covers measure on the emulator, real and synthetic
  apart, freeze to v1, and the next version v2. The reference is never written.
- **C17:** `testARestrictedDatasetInAHostedZoneIsRefused` gives "C17 refuses: training job … takes restricted data
  into hostedGPU (hosted), which may hold public, synthetic only". `testTheSavedPipelineIsSeenByTheProjectC17Check`
  and `testTheRestrictedDatasetIsRefusedInTheHelpLine` cover the project check and the canvas.
- **A pipeline trains the classic matcher on CPU and plugs v2 into the emulator:**
  `testAPipelineTrainsTheClassicMatcherOnCPUAndPlugsV2IntoTheEmulator` and
  `testThePipelineRunsOnCPUPlugsIntoTheEmulatorAndSnapshots`. The numbers are in
  `app/build/test-artifacts/f6/f6-pipeline-run.txt`.
- **A package passes both gates:** `testAPackagePassesBothGatesInRealModeOnly` and
  `testAPackagePassesBothGatesAndPromotesAndMocksNeverDo`. The real-mode exam is a **stand-in**: the document a
  connected runtime's `/evals/runs/<id>` returns in real mode, recorded with counts large enough for every interval
  to clear. No paid model was called anywhere. The same numbers labelled `emulator (mock)` are refused, and a 12-item
  real run is "not proven yet".
- **What changed:** `testWhatChangedListsVersionsAndUsesGraphDiffForRecipes` shows docket recipe v1 → v2 with a GraphDiff summary (the `version` setting),
  "1 setting changed", matcher v1 → v2, and the rest "same".
- **Exam runs:** `testExamRunTriggersPickTheRightCellsAndRunsAreKept` and
  `testExamRunsWorkbenchRunsByHandAndSnapshots`.
- **LAB-2689:** `testTheEmulatorBuildModeShowsTheSystemMapAndADoubleClickGoesToTheHost`.

## Final check (after rebasing on Trials T0, 2336d85a)

- **Full package with the app target** (`app/Vendor` linked to the main checkout's GhosttyKit and RoofVT,
  `--manifest-cache none`): **Build complete**.
- **`swift test`: 1,937 tests, 0 failures, 3 skipped** (the existing env-gated skips). F6 adds 27 (F6BuildPlacesTests
  18, F6BuildViewTests 9).
- **`roof trials run --project references/acme-2015 --mode mock`: 13/13, 0 failed, 0 changed.**
- **`oneroof-check references/acme-2015`:** clean, 1 warning (the known LAB-2646 X5), exit 0. No reference file was
  edited.

## After rebasing on F5 Intake and Agents Build (7c7da95a)

- **Conflict in `V2StudioPlaces.swift`:** both places' Check | Build branches are kept. Intake and Agents use F5's
  `PlaceModeSwitch`; Train and Ship use F6's `BuildPlaceModeSwitch`.
- **Name clashes with F5's `OneRoofWorkbench/Build/BuildShell.swift`:** F6's types are renamed `BuildPlaceHeader`,
  `BuildPlaceRunBar`, `BuildPlacePalette` and `BuildPlaceNote`. F6's shell and F5's shell stay separate; merging them
  is a later tidy-up.
- **Checks:** the full package with the app target builds. The filtered suites (F6Build, IntakeAgentsBuild,
  CanvasCheck, CrossPlace, Trials, Workbench, FactoryBuild, Emulator, SystemMap) pass: **287 tests, 0 failures**.
  Trials are 13/13 with 0 changed, and `oneroof-check` is clean with 1 warning (LAB-2646).

## Snapshots (gitignored, `app/build/test-artifacts/f6/`, light and dark)

| Snapshot | Shows | Compared by eye with |
|---|---|---|
| `f6-evals-golden-set-*` | the screen's example | 04-1 |
| `f6-evals-judge-*` | the judge grader selected | 04-1 |
| `f6-evals-exam-runs-*` | the exam-run plan | LAB-2651 (no screen) |
| `f6-train-pipeline-*` | a real run on an Acme copy | 05-1 |
| `f6-train-zones-light` | the compute zone inspector | 05-1 |
| `f6-ship-composer-*` | ready to promote, What changed since 0.4.0 | 06-1 |
| `f6-ship-composer-mock-*` | "Exam must run in real mode" | 06-1 |
| `f6-emulator-build-map-*` | the system map under the Emulator Build header | LAB-2689 |

Same layout, wording and colours as the screens. The differences:

- the rail is not drawn (the snapshots are the workbench module);
- pickers are drawn as text;
- the pipeline's plug-in block folds under the registry (Tidy's fold of 5);
- chips sit at wire midpoints, so "not proven" sits near the false-route bar on 04-1's layout (shared F1 chip
  placement);
- the Ship palette's "Download install.sh" is "Save package" (see open issues).

## Open issues

- **Acme's `adversarial_held: 1.0` can never pass under D39.** No finite sample has a lower bound of 1.0, so Acme's
  package can never open the exam gate as written. The tests lower it to 0.99 on a copy. The owner should pick: a bar
  below 1.0, or "every item" as a separate rule for 100 % bars. Acme's three docket intervals are also wide (n = 12
  items).
- **No real-mode exam exists on this Mac.** The emulator labels every exam `emulator (mock)` even when a slot is
  plugged in. A plugged matcher makes the matcher real, but the docket recipe's language models stay mocks.
  Real-mode evidence needs a connected runtime (F11 / staging). Until then Ship's gate on a project always says
  "mock".
- **"Download install.sh"** is not wired in the composer (`GET /package/bundle` exists for the emulator). The run bar
  offers "Save package" (snapshot) and "Promote to staging" (recorded; the deploy is F11).
- **Train's Compare and Registry tabs** are not Build tabs yet; Check keeps them.
- **The pipeline runs only the classic rung here.** GPU rungs are refused with the reason. Weights and the predictor
  live in the project (`train/models/<name>-v<N>/`); the package does not bundle them yet.
- **The informational help line uses the warning colour** (the shell has one message colour).
- **`MatcherDataset` reads the engine's recordings without the engine's lock** (the lock is private). It runs only
  while the pipeline trains.
- **Lane A rename:** done before this was reported (rebased on T0). F6 touches no Trials file; the scenario check is
  `roof trials run`.
- **Not landed.**

# One Roof Trials T4: impact before save — notes for review

**Status:** built in worktree `lab-oneroof-trials-t4-impact` (branch `wt/lab-oneroof-trials/t4-impact`), not landed · **Date:** 2026-12-05 · **Workstream:** LAB-ONEROOF-TRIALS (T4a: LAB-2566 · T4b: LAB-2718 · T4c: LAB-2719, old H6b LAB-2567 · T4d: LAB-2720)

> **One line:** a change is now measured before it is saved. The planner diffs the project (saved and unsaved) into
> changed parts, walks the rig from them, picks the scenarios whose last passing path crosses the walk, re-runs them
> all-mock on both sides and calls each one better, worse, changed or same. The Impact page shows this in full, a
> panel above every Build place's run bar shows it in one line, and the sweep re-runs the set at neighbouring values
> of a setting. On Acme, lowering the intake threshold from 0.85 to 0.80 shows r03's near miss as **worse** before
> save, and the result matches a hand run. A preview of 4 scenarios takes about 0.8 s.

## What was built

| Piece | Where |
|---|---|
| `ProjectDiff`, `ImpactPart`, `ImpactSnapshot` (saved side, pending overlay, the last commit), `JSONFieldDiff` | `app/Sources/OneRoofCore/Trials/ImpactDiff.swift` (new) |
| `ImpactPlanner` (walk, select, re-run, classify), `ImpactPath`/`ImpactPaths` (last passing path, from stored runs or a fresh run), `ImpactRow`, `ImpactNet` (the honest reading), `ImpactTravel` (graph model), `ImpactPreview` | `Trials/ImpactPlanner.swift` (new) |
| `ImpactSweep` (values, control keys, Regression set, one stored run per value, the table) | `Trials/ImpactSweep.swift` (new) |
| `roof trials impact` (`--set`, `--changed`, `--base`, `--fresh`, `--json`; `--sweep KEY=a..b [--steps N] [--no-store]`) | `Trials/ImpactCLI.swift` (new); `TrialsCLI.swift`: 1 dispatch line, 3 usage lines, `run --changed`'s note |
| Impact page: change card, how far it reaches, net effect, travel graph with ± badges, before / after table, sweep, Revert / Try / Save and accept | `app/Sources/OneRoofWorkbench/Trials/ImpactPage.swift`, `ImpactPageModel.swift` (new) |
| `ImpactPanelModel`, `ImpactPanelStrip`, `ImpactPanelHost` and what each place has pending (Factory, Intake, Agents) | `OneRoofWorkbench/Trials/ImpactPanel.swift` (new) |
| Panel in the run bars: Factory (`WorkbenchView` `RunBarView`), Intake, Agents, Evals (golden set and exam runs), Train, Ship | 1 call each in `WorkbenchView.swift`, `IntakeBuildViews.swift`, `AgentBuilderViews.swift`, `EvalsBuild.swift`, `TrainShipBuild.swift` |
| Trials place: Impact tab built; the Overview banner's "See the impact" opens it | `TrialsPlaceModel.swift` (`impactPageModel`, `openImpact`), `TrialsPlaceView.swift`, `TrialsOverviewPage.swift` |
| App: "See the impact →" opens the Trials place on Impact | `OneRoof/UI/V2/V2Trials.swift` (`TrialsCenter.init`), `AppDelegate.swift` (1 line) |
| Tests | `Tests/OneRoofCoreTests/ImpactPlannerTests.swift` (11), `Tests/OneRoofWorkbenchTests/ImpactViewTests.swift` (5); `TrialsCLITests` and `TrialsPlaceViewTests` updated |

## Proof

- **A guard change selects only the docket scenarios** (`testAGuardChangeSelectsOnlyTheDocketScenarios`). A new
  setting on the docket recipe's guard role (`max_moved_ratio`) gives one part, `docket-change-to-action/guard`. The
  walk reaches the mapper and everything after it, but not the matcher upstream. 4 scenarios are selected (r01,
  r02, the deputy wait story and the matcher-timeout fault), each "passes docket-change-to-action/…". All 4 stay the
  same, and the reading says so.
- **A `models.yaml` change selects all 14** (`testAModelsFileChangeSelectsEveryScenario`).
- **The threshold story** (`testTheThresholdChangeShowsTheR03NearMissAsWorseBeforeSave`). `intent_threshold` goes
  0.85 → 0.80 as a pending edit, and nothing is written. The change starts at the recogniser, which every path
  crosses, so 14 of 14 are re-run.
  - **r03 is worse:** `intents_present` breaks once `reg_change_assess` (0.82) counts.
  - The other 13 stay the same, and the verdicts are **equal to a hand run** of all scenarios before and after on a
    copy with the value written into the file.
  - The net effect is 14 → 13 right, and the reading is "Can't tell: 14 → 13 right of 14 is inside the noise at
    this size … A direction, not a proof".
  - The travel graph runs: change → recogniser → where cases end → S-03 (worse), plus "13 scenarios · same outcome".
- **A per-run `controls:` override matches the edit** (`testAPerRunControlOverrideIsTheSameAsTheEdit`).
- **Paths come from the last passing stored run** (`testPathsComeFromTheLastPassingStoredRun`). r01's path holds the
  recogniser, the guard and the review gate. r11 ends at "refused".
- **Budget, ≤ 10 scenarios in ≤ 2 s** (`testAPreviewOfTenOrFewerScenariosTakesTwoSecondsOrLess`, 5 tries each, debug
  build, under the shared build lock; `app/build/test-artifacts/trials/t4-impact-preview.txt`):
  - guard change, paths from stored runs: 4 re-run, **median 0.805 s**, max 0.811 s (diff + walk 0.014, paths 0.008,
    before 0.394, after 0.382);
  - no stored run, paths from a fresh run of the saved project: **median 0.827 s**, max 0.837 s;
  - Factory panel, docket approve → finish: 4 re-run in **0.910 s** from the edit to the line (with the 1 s debounce
    excluded; `t4-panel-factory.txt`). The line reads "3 scenarios change: 0 better, 1 worse, 2 changed".
- **The sweep** (`testTheSweepOverTheThresholdGivesTheRightTable`, `t4-sweep-threshold.txt`). `intent_threshold`
  0.70..0.95 gives 6 values, 6 columns and 6 stored runs (trigger `sweep intent_threshold=v`), in 3.3 s including
  storing. Every column equals a hand run on a copy with that value written into the file (pass count, worse and
  better sets):

  ```
  intent_threshold  right   vs 0.85
  0.7               13/14   −1 (r03)
  0.75              13/14   −1
  0.8               13/14   −1
  0.85              14/14   current
  0.9               14/14   same
  0.95              14/14   same
  ```
- **CLI** (`testTheImpactCommand`):
  - `--set intake.threshold=0.80` exits 1 with r03 worse, and `--json` holds the rows and the reading;
  - `--set FILE:key.path=V` works on any file;
  - `--changed recipes/obligation-lookup.yaml` reaches r03;
  - `--sweep … --no-store` prints the table and the caveat;
  - bad keys and options exit 2. Outside git with nothing set, it says "no change".
- **Snapshots** (light and dark, `app/build/test-artifacts/trials/`, gitignored):
  - `trials-11-impact-{light,dark}.png`: the page for the threshold change handed over by Intake, with the sweep run.
    It matches the handoff's 11_impact layout: change card, reach, net, actions on the left; travel graph, table and
    sweep on the right.
  - `trials-t4-factory-panel-{light,dark}.png`: the Factory Designer with an unsaved docket edit (approve → finish).
    `trials-t4-factory-runbar-{light,dark}.png` is a close-up of the panel over the run bar.
- **Full package, Acme, oneroof-check:** see § Final counts.

## Final counts

- **Full package** (`app/Vendor` linked to the main checkout's GhosttyKit and RoofVT, `--manifest-cache none`, under
  the shared build lock, rebased on T5 `2903c620`): it builds clean with the app target, and `swift test` gives
  **2,157 tests, 0 failures, 3 skipped** (the same three print-only smoke tests).
- **New tests:** 16 (`ImpactPlannerTests` 11, `ImpactViewTests` 5). Updated: `TrialsCLITests` (the not-yet case for
  `impact` is removed; `run --changed`'s note), `TrialsPlaceViewTests` (Impact is a built tab).
- **Acme:** `oneroof-trials run --project references/acme-2015` → 14/14 · 0 failed · **0 changed** · 0 skipped,
  0.46 s.
- **`oneroof-check references/acme-2015`:** `clean, 0 warning(s)`; X1–X12 report no problems.
- `oneroof-trials impact --project references/acme-2015` → "no change: the project matches the last commit". With
  `--set intake.threshold=0.80`, it shows 1 worse (S-03) and 13 same and exits 1. Nothing is written.

## Rebase

- **T5 (`2903c620`) landed while this was being built,** and this work is rebased onto it. There were conflicts in
  `TrialsPlaceModel` (the tab's `didSet`, the stored properties, `comes`), `TrialsPlaceView` (the tab switch) and
  `TrialsPlaceViewTests` (the built tabs). They were resolved by keeping both sides.
- **T3 (lane B) is not on live**: it is still uncommitted in its worktree. So `Crossing` has not been switched to the
  planner yet; the open issue above says how to do it.

## Choices made (recorded, not asked)

1. **"Saved and unsaved".** The *before* side is the saved project on disk. The panel in a place with unsaved edits
   compares against that. `.head` compares against the last commit instead, which also counts saved-but-uncommitted
   changes. `roof trials impact` with no options uses `.head` (inside git), so it "previews the current unsaved
   diff". Evals, Train and Ship save as they go, so their panels use `.head`, scoped to their own folder (`evals/`,
   `train/`, `package/`).
2. **Files are compared parsed, not by bytes.** Formatting alone is never a change. Arrays of objects are compared by
   `id`, `who` or `name`, so an intent's dial reads `intents[reg_change_assess].threshold`.
3. **Mapping contract fields to steps:**
   - `intent_threshold` and intents/rules → the recogniser;
   - `restricted_threshold` → the recogniser and allowed?;
   - `llm_refinement` → refinement;
   - kill switch, use-case switches and data classes → allowed?;
   - `use_cases` → the decision and the recipe that use case routes to;
   - a `note` → nothing;
   - any other key (budgets, approval limits, allowed models, anything new) → **every scenario**. Unknown is never
     "nothing" (lane B's rule).
4. **Recipe parts come from F9's `GraphDiff`:**
   - a changed block starts at itself;
   - an added or removed block starts at itself and the blocks feeding it;
   - a wire change starts at its upstream block;
   - an input port type change also walks **upstream, inside its own recipe only**. Walking out through
     `intake.decision` would select every routed story, and the intake's output type (a case) did not change;
   - recipe settings → every block of that recipe;
   - name, lead, notes and pattern frames → nothing; zone frames → their members.
5. **Agents:** the parts are the blocks the agent plays (the rig's `plays`, else roles that name the agent). A
   `ports` change walks upstream too. Notes, status, tools_context and exam → nothing.
   **Package:** a model's pin → the slots on that model; the Ship gate's `evals` bars, install steps and labels →
   nothing; anything else → every scenario.
   **Cast:** one part per person who changed → the gates they play; the cast's defaults → every gate.
6. **Selection rules:**
   - a scenario's own file or baseline → that scenario;
   - a changed sample → every scenario that sends it;
   - **never passed → always selected**, but only when the change reaches something (a quiet change selects
     nothing);
   - an "everything" file → all;
   - otherwise the scenario's path crosses a seed or a walked block, or it ran a use case whose routing changed.
7. **Paths and "before":**
   - Paths come from the newest passing run per scenario in the stored runs (at most 40 read; only the outcome is
     decoded, about 5 ms a run).
   - With no stored run, the saved project is run once and that run is used for both the paths and "before" (said in
     the output).
   - **"Before" is a fresh run of the saved side, not the last stored result.** A stored run can be from an older
     project state, and comparing with it would blame this change for earlier ones. All-mock is deterministic, so on
     an unchanged project the two are the same.
8. **Classes:**
   - better = fail → pass; worse = pass → fail;
   - changed = passing on both sides with a different normalised outcome;
   - **fail → fail = same**, even if it fails differently, because it was not passing before;
   - "passing" means `pass` or `changed` against the baseline (probes and invariants held).
9. **The honest reading (D80):**
   - no scenario moved → "No scenario changed …";
   - the same score with movement → "The same score hides a different system: …";
   - the Wilson 95% intervals of right-before and right-after overlap → "Can't tell: … A direction, not a proof:
     prove it in Evals.";
   - otherwise "Better" or "Worse", outside the noise.

   People touched counts outcomes ending with a person. Cost is the average dollars over all scenarios; scenarios not
   re-run are counted as their last run left them.
10. **Travel graph:**
    - four columns: the change (up to 3 parts) → the changed blocks the re-run scenarios pass (up to 4) → where the
      re-run cases end (a recipe, a person, refused), with a **± badge** = after − before → each scenario that moved
      (up to 6) and one "N scenarios · same outcome" node;
    - drawn in a SwiftUI `Canvas`, not the workbench canvas, because it is a fixed four-column picture;
    - red / green / amber wires for worse / better / changed; dashed for "same".
11. **Per-run `controls:` override.** It is applied through the scenario's own `controls:` (`PUT /control`, which
    merges and does not refuse a lower value). **The scenario's own `controls:` wins on the same key**, because it is
    the story's premise. It is also added to the diff as a contract part ("(this run only)"), so selection is right.
12. **Sweep:**
    - `KEY=a..b` gives 6 values by default (`--steps N`); `a..b/step` and `a,b,c` also work;
    - keys are numeric controls (`intake.threshold`, `intake.intent_threshold` and `intent_threshold` all mean the
      same; dotted keys reach inside, e.g. `approval_limits.invoice_usd`);
    - the set is `suites.yaml`'s `regression` set when T3's file names one, else every scenario (said in the line);
    - each value is a stored run (trigger `sweep KEY=v`, set `sweep`); the current value is the reference and is
      stored only when it is one of the asked values;
    - the page sweeps six neighbours around the changed value (step 0.04 under 1);
    - the CLI exits 1 when a column breaks a scenario the current value passes.
13. **Impact page actions:**
    - **Revert** asks the place to discard its edit. It is only available when a place handed over the change (the
      page never rewrites saved files).
    - **Try X instead** uses the sweep's best value when that beats the change; before a sweep it offers halfway back.
      It is previewed but not saved.
    - **Save and accept n differences** writes the previewed files (`ProjectEdits`) and writes a baseline for each
      *changed* or *better* scenario, signed with `signer` (a team id).
    - **Worse holds Save:** fix it, or "Accept new behaviour" on the Runs page.
    - Until T3f lands, signing is a hook (`onSaveAndAccept`), and the default writes `by: signer ?? "roof trials
      impact (unsigned until T3f)"`. The reference project is read-only, so Save is refused there with the reason.
14. **Panel:**
    - it waits 1 s after the last edit and a newer edit cancels a running preview (a generation counter that the
      planner polls between steps);
    - a save (dirty → clean) clears it;
    - it lives in the run bar's host view (`ImpactPanelHost`, `@State`), so **no place model gained a property**;
    - each place hands over its pending files through small read-only extensions in `ImpactPanel.swift`;
    - the panel hands its change to the Impact page (`ImpactHandOffs`); "See the impact →" opens the Trials place on
      Impact through `TrialsCenter`, which is created at launch.
15. **`run --changed`** still runs every selected scenario. Only its note changed: it now points to
    `roof trials impact --changed`. Running only what crosses is T3c's (lane B's) job.

## Open issues

- **T3 (lane B) is not on live yet,** so the hold has not been switched over. When T3 lands: rebase, then make
  `Crossing.select(_ change: TrialChange, …)` call `ProjectDiff.wholeFiles(change.files, project:)` (or a real diff
  when the place gives contents), then `ImpactPlanner.walk` and `ImpactPlanner.select`, keeping its
  `[ScenarioID: String]` result. Also switch the default `saveAndAccept` to T3f's signed acceptance through
  `onSaveAndAccept`.
- The **panel snapshots** render the Factory Designer at 1500 pt high, because the palette does not scroll in a
  snapshot. The 960 pt render clipped the run bar; the close-up covers it.
- **Intake's panel** does not narrow to the edited intent: a threshold change reaches every story, which is
  correct. The per-intent dial (`intents[x].threshold`) is diffed, but whether the emulator reads a per-intent
  threshold was not checked; the planner reports the dial as reaching the recogniser either way.
- **Sweep keys** are controls only. Other numeric settings (an agent's confidence floor) are not sweepable yet, and
  the CLI lists the sweepable keys.
- **The app was not launched** (house rule). The app target builds, and the page and panel are covered by snapshot
  tests.

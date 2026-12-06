# Trials T3 suites, the header badge, the Save-as-live hold and signed acceptance: notes for review

**Status:** built in worktree `lab-oneroof-trials-t3-suites-hold` (branch `wt/lab-oneroof-trials/t3-suites-hold`), not landed · **Date:** 2026-12-05 · **Workstream:** LAB-ONEROOF-TRIALS, milestone M2 (T3a: LAB-2711 · T3b: LAB-2712 · T3d: LAB-2713 · T3e: LAB-2714 · T3f: LAB-2715)

> **One line:** `trials/suites.yaml` now holds the trial sets. Acme's four sets (Smoke, Regression, Faults, Ship gate)
> are written by the generator, and `roof trials run --set <name>` runs one of them. Trials › Suites shows them as
> columns of cards you can drag, with the trigger → set → hold graph drawn from the same file. Every place's header shows
> `Trials n/m · t ago`. In every Build place, Save as live is held when a must-pass scenario crossing the change fails.
> A passing re-run releases the hold, or a signed acceptance does: the signer must be a `team.yaml` id, and the
> acceptance rewrites the probe and appends `accepted:` to the scenario file. Save draft is never held, and a *changed*
> result offers "Save and accept n differences" instead of holding.

## What was built

| Piece | Where |
|---|---|
| `TrialSuites`, `TrialSet`, `TrialSelector`: `defaults` (budget per mode, `real_runs`, `accept.signatures`, `parallel`) and named sets (`select` by ids, tags, codes, folders, sets, minus `exclude`; `mode`, `trigger`, `at`, `parallel`, `holds`, `runs`, `also`). Members, unknown names, move / remove / add set, writer (fresh file in a fixed key order; an existing file through `ProjectEdits`, so formatting is kept) | `app/Sources/OneRoofCore/Trials/Suites.swift` (new) |
| The flat T0d form (`budget`, `real`, `on_save`, `ship`, `smoke`) still reads as `defaults` plus a `smoke` set. `roof trials migrate` wraps it into `defaults:` as it moves the file (the deferral in the T0 README), and `roof trials suites --upgrade` does the same in place | `Suites.swift`, `TrialsMigration.swift` (+5 lines) |
| Schema `suite` gains `suites`, `defaults`, `sets` (the flat keys still validate). X10 flags a set naming a scenario, code or set that is not there | `Resources/schemas/suite.schema.json`, `CrossPlaceChecks.swift` (+10 lines in X10) |
| Acme's `trials/suites.yaml`, generated (`SUITES` in the generator); manifest entry added | `tools/reference_scenarios.py`, `references/acme-2015/trials/suites.yaml`, `data/MANIFEST.yaml` |
| CLI: `run --set NAME`, `suites [--json] [--upgrade]`, `hold --changed PATH… [--dry-run]`, `accept --behaviour ID… --by TEAM_ID`, `accepted [--json]`; `accept` now requires `--by` | `Trials/SuitesCLI.swift` (new); `TrialsCLI.swift` (dispatch, usage, option names, the signer check in `accept`); `TrialsRunsCLI.swift` (1 line: the stored set name) |
| `Crossing`: since T4 landed, a thin adapter: changed files → `ProjectDiff.wholeFiles` → `ImpactPlanner.walk` → `ImpactPlanner.select` against `ImpactPaths.stored`, returning `[id: reason]` | `Trials/Crossing.swift` (new) |
| Impact's Save and accept, signed: `SignedAccept.saveAndAcceptImpact` behind T4's `onSaveAndAccept` hook (set where the place makes the Impact page), and a SIGN AS picker on the Impact page | `SignedAccept.swift`, `TrialsPlaceModel.openImpact`, `ImpactPageModel.swift` (+2: `signers`), `ImpactPage.swift` (+12) |
| `TrialHold` and `HoldVerdict`: select the crossing must-pass scenarios, run them all-mock on a scratch copy with the change laid over it, store the run, and decide clear, changed or held. Also `acceptAndRecheck` (signed new behaviour, verified on the change) and `acceptDifferences`. `SaveDrafts`: `.oneroof/drafts/<path>` | `Trials/TrialHold.swift` (new) |
| `RunStore.store(…, stamps:)`: a Save-as-live check stores the stamps of the state it ran on | `RunStore.swift` (+3 lines) |
| `Signers` (`team.yaml` people, role cards, and an optional `signers:` list) and `SignedAccept`: accept the differences (signed baseline), accept new behaviour (broken probes and `expect:` entries rewritten to what the run did, `accepted:` appended, re-run, put back if it still fails), history and the "accepted without a fix" counter | `Trials/SignedAccept.swift` (new) |
| `TrialBadge` and `TrialBadgeReader`: the badge read from the newest stored run, plus a cheap staleness check | `Trials/TrialBadge.swift` (new) |
| `IntakeBoard.pendingChanges()`, `AgentBuilder.pendingChanges()`: the bytes a save would write, without writing them | `Build/IntakeBoard.swift` (+7), `Build/AgentBuilder.swift` (`save` split into `pending()` + write) |
| `SaveAsLiveModel`, `SaveAsLiveBar`, `SaveAsLiveButtons`: one model per place, the hold bar (failing list, SIGN AS a team id, note, Re-run / Accept new behaviour and save; or Save and accept n differences / Save as live without accepting) | `OneRoofWorkbench/Trials/SaveAsLive.swift` (new) |
| Factory: `WorkbenchModel.saveAsLive` (one stored property), `attachSaveAsLive`, `openSavedDraft`; the run bar shows Save draft + Save as live (⌘S), with the bar above it | `WorkbenchModel.swift` (+2), `FactoryDesigner.swift`, `WorkbenchView.swift` (+5) |
| Intake and Agents (F5): `saveAsLive`, `attachSaveAsLive`, `saveFromRunBar` (button and ⌘S) | `Build/IntakeBuildModel.swift`, `Build/IntakeBuildViews.swift`, `Build/AgentBuilderViews.swift` |
| Evals and Train (F6): their auto-save goes through the hold | `BuildPlaces/EvalsBuild.swift`, `BuildPlaces/TrainShipBuild.swift` |
| Suites page and model (columns, drag and drop, context menu Move / Copy / Take out, + Suite, graph, inspector, run bar with Run <set>) | `OneRoofWorkbench/Trials/SuitesPage.swift`, `SuitesPageModel.swift` (new) |
| Badge view and the polling model | `OneRoofWorkbench/Trials/TrialsBadgeView.swift` (new) |
| Place: the Suites tab is built; `runAll(…, set:)`; Failure replayed signs with a team id (SIGN AS picker) and shows the scenario's acceptance history; the run-bar line no longer says "arrive in T3" | `TrialsPlaceModel.swift`, `TrialsPlaceView.swift`, `FailureReplayPage.swift` |
| App: the badge sits inside `RunningOnPicker`, so it appears in every place that shows Running on (6 headers). `TrialsBadgeCenter` keeps one model per project, and its link opens Trials › Runs at that run. Save as live is attached in Factory (`FactoryBuildCenter.attach`), Intake, Agents, Evals and Train | `OneRoof/UI/V2/V2Trials.swift`, `V2StudioFrame.swift` (+1), `V2FactoryBuild.swift`, `V2IntakeAgentsBuild.swift`, `V2BuildPlaces.swift` |
| Tests | `SuitesTests` (12), `SignedAcceptTests` (6), `HoldTests` (7), `TrialsT3SnapshotTests` (2); `ScenarioBaselineTests` and `TrialsLayoutTests` updated (accept is signed; the migrated suite file is wrapped) |

## Proof

- **Acme's four sets** (`testAcmesFourSetsLoadWithTheirMembers`): Smoke = the 12 samples (tag `sample`), Regression =
  the 13 stories in `trials/scenarios/`, Faults = `r01-matcher-times-out`, Ship gate = Regression in real mode with 3
  runs. Smoke and Regression hold Save as live; Faults only colours the badge; the Ship gate holds Promote.
- **Writer = generator** byte for byte (`testTheSwiftWriterAndTheGeneratorAgreeByteForByte`). Saving an unchanged file
  writes nothing.
- **X9 / X10** (`testX9Validates…`): the reference is clean. An unknown id, code or set in a selector is flagged as
  "the trial set smoke names the scenario r99-no-such-story, which is not there". A bad trigger is an X9 error.
- **`run --set`**: `--set smoke` runs 12 of 14 and stores the run under the set name `smoke`. `--set faults` runs 1.
  `--set ship-gate` exits 2 with "not yet" (real mode is T7). An unknown set lists the four names. `--set` and `--only`
  together are refused.
- **Crossing, checked against a hand walk:**
  - An edit to `recipes/obligation-lookup.yaml` crosses exactly r03 and r12, the plan's T3 proof. Acme has no variants
    of them yet.
  - An intake edit crosses all 14 stories.
  - Quiet files (`evals/`, `*.layout.json`, `suites.yaml`, `README.md`) cross nothing.
  - `models.yaml` crosses everything.
  - A named block narrows the walk: `guard` selects only stories that pass the guard, and a block that no story passes
    selects nothing.
  - With no stored run, every story counts as "never passed" and is selected.
- **The hold, in the Factory** (`HoldTests`, an Acme copy with one stored run of everything):
  - *Held.* Retargeting `interpreter>router` to `review` makes r01 and the deputy story fail ("review.queue regaff,
    expected gc-reg"). The verdict is held, with sets Smoke and Regression, and r03 is not crossed. The recipe file is
    byte-for-byte unchanged and the edit is kept. The check is stored as a run with trigger `Save as live · Factory ·
    recipes/docket-change-to-action.yaml` and set `hold · Regression, Smoke`.
  - *Save draft goes through.* It writes `.oneroof/drafts/recipes/docket-change-to-action.yaml`, and the live file is
    untouched. A Designer opened again offers the draft back as an unsaved edit.
  - *A passing re-run releases.* Undo the break, add a harmless edit (retries), and Re-run: the verdict clears and the
    file is saved.
  - *A signed acceptance releases.* The edit makes `router>review` also take `escalate`, so r01's wire probe breaks.
    Signing as "Jane Smith" is refused ("is not an id in team.yaml") and nothing is written. Signing as
    `rev-acme-gc-reg` with a note rewrites the probe, appends `accepted: {by, at, note, run, was, now}`, re-runs on the
    change, releases the hold and saves the recipe.
  - *Changed offers save-and-accept.* With r03's baseline dollar figure altered and a harmless obligation-lookup edit,
    the verdict is `changed`. It is not held, and nothing is written until the person picks. "Save and accept 1
    difference" writes r03's baseline (`accepted_by: rev-acme-gc-reg`, the note) and saves.
  - No `suites.yaml` means nothing holds, and the save says so. The read-only reference gets no Save as live.
- **Signed acceptance** (`SignedAcceptTests`):
  - Refusals:
    - a name, or no `--by`, is refused with exit 2;
    - `owner` is refused in Acme, because its `team.yaml` has no such id;
    - a person id, a role-card id and a `signers:` id all sign;
    - when `accept.signatures: 2`, one signer is refused, and two distinct ids pass.
  - On an `expect:` entry: r11 with its expected decision flipped. `accept --behaviour` changes only that one line,
    appends `accepted:` (by, at, note, run, was), r11 passes again, and X9 and X10 stay clean.
  - On a probe: r01's `asks` queue changed to regaff. Only that probe line changes back, and the header comment is
    kept. `accepted` lists it: "accepted without a fix: 1".
  - Never accepted: a passing scenario ("did not fail"), and a broken invariant ("broke invariant I3 … fixed, never
    accepted").
  - Accept the differences: writes a signed baseline. History counts it, and Acme's unsigned H2 baselines are not
    counted.
- **Badge** (`testTheHeaderBadgeInEachStateFromStoredRuns`, real stored runs of an Acme copy):
  - green `Trials 14/14 · 40 s ago`;
  - amber `Trials 13/14 · 1 changed`;
  - red `Trials 0/1 · 1 failed`, from a Save-as-live check run;
  - grey `Trials 0/1 · stale` after `intake/controls.defaults.yaml` changed; putting the value back is not stale (the
    content matches the run's stamps).
- **Badge cost:**
  - The idle read is **1.58 ms** (mean of 50, debug build, 200 files). One read every 2 s is **0.079% of a core**, under
    TR-24's 0.1%.
  - Red appears **0.19 s** after the breaking run is stored, plus at most one 2 s poll, so within ≤ 2 s.
  - The figures are in `app/build/test-artifacts/trials/t3-badge-idle.txt`.
- **Suites page** (`testTheSuitesPageLightAndDark`):
  - With a Regression run where r03 broke (the T1 threshold failure), the cards show r03 as fail and Regression scores
    12/13.
  - The graph's edges equal the file's: four trigger → set edges, and set → hold edges with "must pass" on Save as live
    and Promote.
  - Dragging r11 from Smoke to Faults writes `exclude: [r11]` in Smoke and `ids: [r11]` in Faults. The columns follow,
    and the message names the saved file.

**Snapshots** (in `app/build/test-artifacts/trials/`, gitignored):
- `t3-suites-light.png`, `t3-suites-dark.png`, `t3-suites-in-place-light.png`;
- `t3-badge-{green,amber,red,grey}-{light,dark}.png`;
- `t3-hold-bar-held-{light,dark}.png`.

They were checked by eye against handoff 05_suites. The columns, cards with fail pills, "… n more", "drop scenarios
here", the X1–X12 and invariants rows on the Ship gate, the graph and the inspector all match. The values are Acme's
real ones, not the handoff's example data.

## Choices made (recorded, not asked)

1. **File form.** JSON inside `.yaml` (D69), like `rig.yaml` and `team.yaml`.
   - Sets are a list, because they are the page's columns, in order.
   - A set's key is `id`. `--set` accepts the id or the title, ignoring case.
   - `scenarios: [ids]` is accepted as a shorthand for `select.ids`.
2. **Selectors:** `ids`, `tags`, `codes`, `folders` (`scenarios`, `faults`), `sets` (no loops), and `exclude`.
   - Dragging a card into a set names it by id, unless the selector already takes it.
   - Dragging a card out drops its id. If a tag or folder brought it in, the card is added to `exclude` instead.
3. **Triggers:**
   - `every_save`, `touched_save`, `nightly` (with `at`, default 02:00), `before_ship` and `manual`.
   - The handoff's "on save" is split into every save and a touched part saved, as § 5.5's table does.
4. **Must-pass** means a set that holds `save_as_live` or `promote`. Only `save_as_live` sets take part in the
   Save-as-live hold.
5. **Acme's defaults:**
   - Mock budget 60 s. A budget makes the CLI run stories one at a time; Acme takes about 0.4 s.
   - Real mode: $5 and 1800 s, which are placeholders for T7.
   - `real_runs: 3`, `accept.signatures: 1`, `parallel: null` (cores minus 1).
   - `parallel` is recorded but the runner does not cap concurrency yet (it uses `concurrentPerform`). This is an open
     issue.
6. **"Crossing the change"** was built first as an interim walk of its own, then switched to T4's planner once T4
   landed (coordinator's instruction). The interim design is kept below for the record:
   - What a change reaches is worked out per file kind (the table at the top of that file). An unknown file reaches
     every story, never nothing.
   - That reach is compared with each story's last passing path in the stored runs: its recipe, its blocks, and whether
     it reached a person. The newest 40 runs are read, without evidence.
   - A story that never passed is always selected.
   - **Now (after T4):** `Crossing.select` is `ProjectDiff.wholeFiles` → `ImpactPlanner.walk` → `ImpactPlanner.select`.
     The reasons are T4's ("passes obligation-lookup/lookup, which changed", "never passed: always selected"). The
     obligation-lookup → r03 + r12 proof still holds. The interim per-block narrowing was dropped: T4's part-level
     diff covers it on the Impact page. Under T4's whole-file diff, an intake controls edit reaches every story.
7. **The hold runs the crossing must-pass stories, all-mock, on a scratch copy of the project with the change laid over
   it**, so a check never writes a live file.
   - The run is stored against the real project, with stamps for the changed state: the change's hashes, and the change
     counted as unsaved.
   - Because the stamps match, the badge does not turn grey after a passing save.
8. **When there is no hold:**
   - No `suites.yaml`, or one that does not read, means nothing holds. The place says so, and X9 or X10 flags the file.
   - This choice keeps a typo from blocking every save. It is a deliberate softness; flip it if the owner prefers.
9. **Changed (Q6):** nothing is saved until the person picks one of two buttons:
   - "Save and accept n differences", signed;
   - "Save as live without accepting".

   Neither is held.
10. **Save draft** writes `.oneroof/drafts/<path>`, a dot folder that the loader, checks, stamps and manifest skip.
    - Save as live removes the draft.
    - The Factory reopens a saved draft as an unsaved edit, as one undo step.
    - Intake and Agents write drafts but do not reopen them yet. This is an open issue.
11. **Accept new behaviour** rewrites each broken probe to what the run did:
    - `routed_to`: intents and recipe, keeping `@version` when the recipe is the same;
    - `asks`: gate, queue, reviewer, escalated, `after_people`;
    - `within`: raised to the actual value, rounded up;
    - `never`: drops the blocks it reached;
    - `expect_path`: keeps the passes in order, the wires that fired and the steps' actual values; drops steps that did
      not run; raises `rounds_max`;
    - `writes`: the actual count;
    - `expect:` entries are handled the same way (outcome, review, path, budget).

    Safeguards:
    - A broken invariant is refused.
    - The re-run must pass, or the file is put back and the refusal names what is left. For example, a change to who
      answers is a story input, not an expectation, so it is refused, which is correct.
    - The `accepted:` entry is `{by, at, note, run, was, now}`. `now` is an extra beyond D89's list, to make the PR diff
      readable.
12. **Signers:**
    - Valid signers are `team.yaml` people ids, role-card ids, and an optional top-level `signers: [{id, says}]` for
      people who sign but review nothing (`owner`).
    - Acme's `team.yaml` was **not** changed, so the plan's `--by owner` works only once a `signers:` entry is added.
      The tests sign with `rev-acme-gc-reg` and `escalation`.
    - Two signatures are given as `--by a,b` or `--by a --by b`, and must be distinct.
13. **The "accepted without a fix" counter** counts `accepted:` entries plus baselines whose `accepted_by` is a signer
    id. The old `roof trials accept` default signer is not counted.
    - It is shown on the Suites page inspector, in `roof trials accepted`, and as "ACCEPTED BEFORE" in Failure replayed.
14. **`accept` requires `--by`** (D89). This is a deliberate behaviour change:
    - three existing accept tests now pass `--by rev-acme-gc-reg`;
    - the app's Failure replayed signs with the picked id.
15. **Badge:**
    - It reads only. It polls every 2 s per open project, re-reads the run file only when a new run number appears, and
      checks staleness with `lstat` on a cached file list. The list is rebuilt only when a folder's date moves.
    - Red means the newest run had a failure, including a held Save-as-live check.
    - Grey means files changed since then. The on-save runner (T3c) does not exist yet, so on-save is treated as off.
    - It sits inside `RunningOnPicker`, so "every place" is one edit.
16. **F6:**
    - Evals (`evals/runs.yaml`) and Train (`train/…`) auto-save through the hold. Those files are not read by a trial
      run, so the hold lets them through at once; the hook keeps them covered if that changes.
    - Ship has no Save as live: its Promote is T7's gate.
17. **Suites page details:**
    - Six cards show per column, then "… n more", which expands.
    - Drag and drop uses `draggable` / `dropDestination`; the context menu offers Move, Copy and Take out.
    - "Run <set>" runs the set's members, stored under the set's id. It is off for a real-mode set.
    - The column chip reads "touched parts" for `touched_save`, as in the handoff.

## Open issues

- **T3c's on-save runner** (`TrialStore`: debounced runs on save, LAB-2567) was not in this lane's scope. Until it
  lands, the badge treats on-save as off, so it goes grey after edits; the hold runs its own checks.
- **`parallel`** in `suites.yaml` is not yet a cap on `ScenarioRunner`.
- **Intake and Agents drafts** are written but not reopened.
- **`--by owner` on Acme** needs a `signers:` entry in `team.yaml`, and through it the export's `reference_team`. That
  is left for the owner, because it changes the public reference's team file.
- **Part-level diff for the hold:** the hold uses T4's whole-file diff, because a place hands over whole files. It
  could use `ProjectDiff(before:after:)` on the scratch copy for a finer selection; that is a small follow-up.
- **Impact's signer default** is the Failure replayed signer, else none. With none, Save and accept is refused until a
  team id is picked in SIGN AS.
- **Real-mode sets** (the Ship gate) print "not yet" (T7).
- **Lane overlap:** shared files were edited additively.
  - `TrialsCLI.swift`: dispatch, usage, option names, and the `--by` block in `accept`.
  - `CrossPlaceChecks.swift`: X10 only.
  - `RunStore.swift`: one parameter.
  - `TrialsPlaceModel` / `TrialsPlaceView`: the Suites tab.
  - `WorkbenchModel.swift`: one property.

  Expect trivial conflicts with lanes A and C at most.
- **The app was not launched** (house rule). The app target builds, and the pages are covered by workbench tests and
  snapshots.

## Final counts

These counts are from after the rebase onto live `35805510` (T4 impact), which sits on `2903c620` (T5) and
`aeb66921` (T2b–T2d, T0i).

- **Conflicts**, each resolved by keeping both sides:
  - `TrialsPlaceModel`, `TrialsPlaceView`, `TrialsPlaceViewTests`: Rig, Cast, Suites, Efficacy, Coverage and Impact
    are all built; only Scenarios (T2) and Faults (T6) say "comes".
  - `TrialsCLI`: `suites`, `hold`, `accepted` and `impact` are all dispatched.
  - `WorkbenchView`: T4's `ImpactPanelHost`, then the hold bar, then the run bar.
- **The generator** leaves the reference unchanged.
- **The coordinator's set:** Suites, SignedAccept, Hold, TrialsT3, ScenarioBaseline, TrialsLayout, TrialsPlace,
  Efficacy, Coverage, Trial*, Scenario*, FactoryBuild, IntakeAgentsBuild, ImpactPlanner and ImpactView: **216 tests,
  0 failures** (after one assertion on T4's reason text was relaxed).
- **T1 open budget:** the place still opens in a median 263.6 ms, inside the 300 ms budget. The Suites model is made
  only when its tab opens.
- **Badge idle cost:** 0.074% of a core.
- **`bash tests/run.sh`:** 86 passed, 0 failed.
- **Acme:** `oneroof-trials run` gives 14/14, 0 changed. `check` is X1–X12 clean with 0 warnings, and `oneroof-check`
  reports 0 problems. `impact --changed recipes/obligation-lookup.yaml` gives 2 of 14 (r03, r12).
- **Full `swift test`:** **2,185 tests, 0 failures, 3 skipped**.

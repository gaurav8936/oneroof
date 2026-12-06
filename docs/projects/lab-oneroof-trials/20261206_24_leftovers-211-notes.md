# One Roof 2.1.1 lane B: Trials and Studio leftovers, notes for review

**Status:** built in worktree `lab-oneroof-studio-leftovers-211` (branch `wt/lab-oneroof-studio/leftovers-211`), not landed · **Date:** 2026-12-06 · **Workstream:** LAB-ONEROOF-STUDIO / LAB-ONEROOF-TRIALS (LAB-2562 · LAB-2753 · LAB-2574 · LAB-2575 · LAB-2577 · LAB-2668 · LAB-2591 · LAB-2672)

> **One line:** Trials › Scenarios is built: a scenario workbench where Acme's r01 can be rebuilt by drops alone (its
> YAML equals the hand-written file). Deploy smoke runs on a connected target, checks the runtime's contract against
> the emulator, and compares a canary with the old version. The Trials runner ships in the app bundle. There is a
> generic snapshot undo service, and Parts has "Bump all users" with a diff preview. The Cast page can import approval
> limits from Intake.

## What was built

| Item | Where |
|---|---|
| LAB-2591 · `SnapshotUndo<Value>`: the canvas's snapshot undo made generic. Named steps on one UndoManager; an edit that changes nothing or throws registers nothing; depth counted for Edit-menu undo; `reset` | `OneRoofCore/Graph/SnapshotUndo.swift`, `SnapshotUndoTests` (2) |
| LAB-2668 · `oneroof-trials` and `oneroof-scenarios` are built and copied into `Contents/MacOS` (`app/scripts/bundle.sh`). `package-app.sh` needs both. `release-check.sh --app` fails a bundle without them. `roof trials` uses the installed runner before falling back to SwiftPM | `app/scripts/bundle.sh`, `tools/package-app.sh`, `tools/release-check.sh`, `bin/roof`, `TrialsPackagingTests` (4) |
| LAB-2562 · `ScenarioWorkbench` (core): palette, drop targets, bands (stops, wires, probe chips, answer chips), the Given / When / Then strip, the probe inspector (field rows, `writes` matchers, last six results, live YAML), header fields, the keyboard path, Graph \| YAML, run and save. `ScenarioWorkbenchPage` and its model draw it; the Scenarios tab is built | `OneRoofCore/Trials/ScenarioWorkbench.swift`, `OneRoofWorkbench/Trials/ScenarioWorkbenchPage.swift`, `TrialsPlaceModel.swift` (+15), `TrialsPlaceView.swift` (+2), `ScenarioWorkbenchTests` (4), `ScenarioWorkbenchPageTests` (2), `TrialsPlaceViewTests` (tab list updated) |
| LAB-2574 / 2575 / 2577 · `ConnectedTarget` (SystemClient), `RecordingTarget`, `RuntimeContract` (X9's `SchemaValidator` on a schema made from the emulator's answer), `DeploySmoke.ids / run / canary`, `DeploySmokeReport` (healthy · unhealthy · unproven, summary, JSON), `CanaryReport` (`Baselines.diff`, holds the cut-over). The runner takes `makeTarget` and `targetKind`; the emulator stays the default | `OneRoofCore/Trials/DeploySmoke.swift`, `ScenarioRunner.swift` (+16/−8, inside `run(_:)` and two properties), `ScenarioTarget.swift` (+7), `DeploySmokeTests` (5) |
| LAB-2672 · `PartsBump.plan` (each recipe's diff, nothing written; hand-edited copies skipped with the reason) and `PartsBump.Session` (one undo step per recipe over the files; refused if a file changed since the preview). The Parts palette has a "Bump all users" button with a preview, Bump and Cancel; the open recipe is bumped on the canvas as one step | `OneRoofCore/Graph/PartsBump.swift`, `WorkbenchVersions.swift`, `WorkbenchVersionsViews.swift`, `PartsBumpTests` (3), `PartsBumpViewTests` (1) |
| LAB-2753 · Import from Intake approvals: `CastApprovals.limits` and `importLimit`; the Cast page lists each limit and offers a field picker | `OneRoofCore/Trials/CastApprovals.swift`, `CastPageModel.swift`, `CastPage.swift`, `CastApprovalsTests` (3), `CastImportViewTests` (1) |

## Choices made (recorded, not asked)

1. **F0 was mostly built already.** `GraphEditor` has had snapshot undo with named actions since F1, and
   `GraphEditUndoTests` already runs 100 random edits to identity. The Graph \| YAML toggle shares that stack. What
   was missing was the same pattern for documents that are not a graph, so `SnapshotUndo` is that pattern made
   generic. The scenario workbench and Bump all users both use it. The Cast page keeps its own small stack, because
   changing it is not needed for this batch.
2. **"Built only by dragging" = drops plus inspector fields; no YAML is typed.** Each drop fills what it can see:
   - the sample gives the traces and tags;
   - a person's first cast rule gives their answer;
   - `routed_to` on Intake gives the intents and `recipe@version`;
   - `writes` on a stand-in gives the system, `count: 1`, and `after`, which is the gate branch that leads to the write;
   - `expect_path` on the band gives every block in order;
   - `expect_path` on a wire pins it, with the recipe's own `when`.

   The inspector types the rest (queue, escalated, step modes, the budget numbers, matchers). The test compares the
   saved file with r01 by value (`ProjectYAML.parse`). The header comment differs, and key order inside flow maps is
   the codec's.
3. **Bands are read from the recipe, not from the rig canvas.** Expected path = request → Intake (its three trace steps)
   → the recipe's stages → its gates → its write systems. Probes hang from their stop (routed_to on Intake, asks on the
   gate, writes on the system). A probe with no stop on the path (within, expect path, or never on a block off the
   path) hangs from the band. Cast answers are data blocks under their gate.
4. **Keyboard path (D44):** `Key.palette(i)`, `.target(i)` (or next / previous), then `.place` performs a drop.
   `.selectProbe`, `.moveUp`, `.moveDown` and `.delete` handle probes, and `.undo` / `.redo` the stack. Inspector
   fields are text fields. The test builds r01 again with keys only, moves a misplaced probe down three times, and gets
   the same YAML.
5. **The workbench saves through `ScenarioCodec.yaml` with the file's comment header kept.** A reference refuses. The
   text must read back as the same story, or nothing is written. Comments in the body are not kept. The Rig's
   `DocFile` edits keep them, but a full rewrite does not, so this is a known limit.
6. **Snapshot mode wraps the path band in rows of five,** because ImageRenderer draws no scroll view. The app scrolls
   the band sideways.
7. **Deploy smoke ids:** `deploy_smoke: [ids]` in `trials/suites.yaml`, else the scenario ids in
   `package/manifest.yaml` `install.smoke`, else the Smoke set's members (tagged `sample`). Acme declares neither, so
   it uses the twelve samples. On staging only r08, r10 and r11 run (`safe_on` includes staging); the other nine are
   skipped with "not safe on the staging". `install.smoke` is still prose in Acme. Changing it to ids is a
   reference-data change and belongs to the generator.
8. **r03 is skipped on staging, not green.** The design's list is r11 / r10 / r03, but Acme marks r03
   `safe_on: [emulator]`, which the generator writes. The test runs exactly that list: r11 and r10 pass, and r03 is
   the "non-safe_on scenario skipped with reason". Making r03 staging-safe is a reference change in
   `tools/reference_scenarios.py`, and it is left to the owner.
9. **A connected target** takes no faults (D59) and has no virtual clock (a story whose people wait fails there with
   the reason). It also has no stand-ins, so `writes` probes are "not checkable" there. A story with no `safe_on`
   never runs on a connected target.
10. **Contract check (H8c):** each story also runs on the emulator, call for call (`POST /intake`, `GET /cases/{id}`).
    The emulator's answer becomes a schema of keys and types: every non-null key is required, and for lists, only
    what all items share is required. The target's answer must validate with X9's `SchemaValidator`. Extra keys on the
    target are allowed. The finding reads "staging speaks a different contract than the emulator: POST /intake (top):
    use_case is required". No schema file was added to `Resources/schemas`: X9 is lane A's area, and a schema learned
    from the emulator cannot drift from it.
11. **Health:** any failed row makes the deploy *unhealthy*, and the summary offers One-step rollback. Nothing run
    (everything skipped) is *unproven*, never healthy.
12. **Canary:** the same list runs on the canary and on the old version. A row's diff is `Baselines.diff(old, canary)`.
    The cut-over is held when the canary is not healthy or when any outcome changed. In the test, the probes still hold
    while the canary rewords its refusals, so the diff shows `reason: … → … (v1.5)` and the cut-over is held.
13. **No live target.** The tests' "staging" is a second in-process Acme engine behind `SystemClient.transport`. Which
    deploy finished, and its URL, come from the caller. The live Kargo / Argo read is LAB-2803 (owner).
14. **Bump all users** plans from disk and writes nothing until Bump. A use whose copy was edited by hand is skipped
    with the reason (bumping it would lose the edit). The recipe open in the workbench is not bumped from disk: it is
    bumped on the canvas as one undo step and saved with the canvas, so unsaved edits are never overwritten. Other
    recipes are one undo step each, on the bump session's stack.
15. **Import from Intake approvals uses data the project declares:** `approval_limits` in
    `intake/controls.defaults.yaml` (the customer's ceiling; controls only tighten) and on `team.yaml` role cards. A
    person's limit is their card's, lowered to Intake's. The 5 Dec notes (choice 9) said there was nothing to import.
    That was true of recorded approvals, but approval limits are declared, and they are what a field owner approves
    by. Nothing declares which case field a limit is compared with, so the owner picks it. The import gives two rules
    (`<= max` approve, `> max` escalate), marked `imported: approval_limits`, above the person's own rules. Importing
    again replaces them. A limit Intake declares that no card carries is refused.
16. **LAB-2753's other three items were already built** in the 5 Dec follow-ups:
    - Run all honours Pause and ask me (`runAllFromOverview`);
    - reminders and the deputy are editable (`CastTimeouts`);
    - the answers-after picker.

    They were checked here: `TrialsFollowupsViewTests` and `CastPageTests` are green.

## Proof

- **New and touched tests (filtered runs, `-j 2`, under the shared build lock):**
  - `SnapshotUndoTests` 2;
  - `TrialsPackagingTests` 4;
  - `ScenarioWorkbenchTests` 4;
  - `ScenarioWorkbenchPageTests` 2;
  - `TrialsPlaceViewTests/testTheShellHasTenTabs…` 1;
  - `DeploySmokeTests` 5;
  - `PartsBumpTests` 3;
  - `PartsBumpViewTests` 1;
  - `WorkbenchVersionsTests` 5;
  - `CastApprovalsTests` 3;
  - `CastImportViewTests` 1;
  - `CastPageTests` 12;
  - `TrialsFollowupsViewTests` 4.

  All pass. The wide filtered run is under Final counts.
- **r01 by drops:** the saved file parses equal to `references/acme-2015/trials/scenarios/r01-go166-rule-change.yaml`.
  It runs `pass` with 6 of 6 probes held. The keyboard-only build gives the same YAML.
- **Snapshots:** `app/build/test-artifacts/trials/trials-2-scenario-workbench-{light,dark}.png` (gitignored). r01 on
  the workbench: the strip, the expected path with the probes under Intake, review and the tracker, the cast answer
  under review, pinned wires in the selected colour, the loose probes on the band, and the writes inspector.
- **Deploy smoke:**
  - staging: `[r11, r10, r03]` → pass, pass, skipped ("not safe on the staging"); healthy, "staging 1.4.0: healthy ·
    deploy smoke 2/2 · 1 skipped";
  - the default list: r08, r10 and r11 pass, 9 skipped;
  - the payment request routed to a person: r10 fails, and the deploy is unhealthy;
  - `use_case` renamed: fails with a different contract;
  - the canary rewording its refusals: changed, and the cut-over is held.

## Not done, and why

- **The Woodpecker `trials` step's first green run and its JUnit view** need a push, which is the owner's call. The
  step is present in `.woodpecker/test-mac.yaml` and checked by `TrialsPackagingTests`. The bundle change was not run
  through a real `package-app.sh` (a release was running on this Mac, and the rule is not to touch it).
  `release-check.sh --app` was tested on a stand-in bundle.
- **`oneroof-check references/builder-trials` is not clean, and it was not clean at the base commit either.** It reports
  8 problems: X8 on `spec_gate` (approve has no path) and X9 on `recipes/build-and-check.yaml` (stage ports written as
  strings) and `trials/rig.yaml` (`places.model_slots` required). This branch does not touch those files, the schemas
  or the cross-place checks (`git diff 7dc7515f -- references examples app/Sources/OneRoofCore/Resources
  app/Sources/OneRoofCore/Trials/CrossPlace*` is empty). It is lane A's area (X8/X9).
- The live Kargo / Argo read for deploy smoke stays with the owner (LAB-2803).

## Final counts

- **Wide filtered Swift run.** These areas share the runner, workbench, cast and parts code, so they could be hit by
  the runner and workbench changes. They ran with `-j 2` under the shared build lock, in one run, with this filter:

  `Scenario|Trials|Cast|Fault|Rig|Impact|Real|Ship|Hold|OnSave|Coverage|Efficacy|Parts|Workbench|Undo|Emulator|Baseline|Probe|Suite|CrossPlace|Polish|FinalFollowups|Rehears|DeploySmoke|Studio|F9`

  Result: **714 tests, 0 failures, 2 skipped**, exit 0. No full unfiltered suite was run (lane rule).
- **Acme all-mock:** `oneroof-trials run --project references/acme-2015 --mode mock` gave **45/45 · 0 failed · 0
  changed · 0 skipped**, exit 0. The run was stored under a scratch `ONEROOF_TRIAL_RUNS_DIR`.
- **`oneroof-check`:**
  - `references/acme-2015`: exit 0, clean;
  - `examples/vendor-renewals`: exit 0, clean;
  - `references/builder-trials`: exit 1, 8 problems (X8/X9). These are not from this branch; see "Not done".
- **`bash tests/run.sh`:** **86 passed, 0 failed**.

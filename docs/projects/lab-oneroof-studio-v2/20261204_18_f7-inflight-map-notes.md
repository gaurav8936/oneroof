# V2 F7 In flight overlay + emulator system map: notes for review

**Status:** built in worktree `lab-oneroof-studio-v2-f7-inflight-map`, rebased on F3 (675a6ad1), hand-off to F3 done (not landed) · **Date:** 2026-12-04 · **Workstream:** LAB-ONEROOF-STUDIO (F7: LAB-2525, LAB-2628, LAB-2629)

> **One line:** In flight is now an overlay on the workbench canvas. Live cases sit on their blocks as tokens, read
> from the emulator's case store or from Factory builder runs. Stage tiles show the count and median time in each
> stage. A budget arc sits by each run. A gate is answered inline and the case goes on (through the emulator's
> `decide()`, or the Factory's `answerGate`). Polling is cheap: one small fingerprint read per poll. The system map shows
> the whole system as one locked graph, with intake ids that match F4a's trace. Its settings are editable and are
> written to the file that owns them. It has a data-boundary overlay and opens a recipe in a split view on double-click.

## What was built

| Piece | Where |
|---|---|
| Core model: `InFlightCase`, `InFlightSnapshot`, `InFlightTile(s)`, `InFlightSource` with `RuntimeCaseSource` (emulator or `SystemClient`) and `FactoryRunSource` | `app/Sources/OneRoofCore/Graph/InFlight.swift` (new) |
| System map graph (intake `intake.<step>`, `<recipe>/<block>`, `recipe:<id>` collapsed), its layout, zones written to sidecars, `ZoneBoundary` | `app/Sources/OneRoofCore/Graph/SystemMap.swift` (new) |
| Structure lock: `GraphEditor.structureLock` + `GraphLockedError` | `GraphEditor.swift` (+18 lines, additive) |
| Overlay model + the hook (`startInFlight(source:systemMap:poll:)`, `stopInFlight()`, `isInFlight`) | `OneRoofWorkbench/Overlays/InFlightOverlayModel.swift` (new) |
| Overlay views: tiles header, help line, budget arcs, inline gate answers, boundary wires and chips, inspector, run bar | `OneRoofWorkbench/Overlays/InFlightOverlayViews.swift` (new) |
| System map model and shell (header, endpoint inspector, run bar, split) | `OneRoofWorkbench/SystemMapModel.swift`, `SystemMapView.swift` (new) |
| Tests | `Tests/OneRoofCoreTests/InFlightTests.swift` (10), `Tests/OneRoofWorkbenchTests/InFlightOverlayTests.swift` (6), `SystemMapOverlayTests.swift` (6) |

## The hooks (additive, the F4 pattern; lane A should keep them when it rebases)

- **`WorkbenchModel`:** three stored properties:
  - `inFlight: InFlightOverlayModel?`
  - `boundaryFlows: [ZoneBoundary.Flow]`
  - `onOpenBlock: ((BlockID) -> Void)?`
- **`WorkbenchCanvas`:** two lines:
  - `BoundaryWiresLayer` after `RehearseWiresLayer`;
  - `InFlightCanvasLayer` after `RehearseChipsLayer`.
- **`WorkbenchView`:**
  - `InFlightHeader` under `RehearseHeader`;
  - `InFlightHelpLine` in the help line's place;
  - `InFlightInspector` / `InFlightRunBar` after the Rehearse branch.
- **`BlockView`:** one `TapGesture(count: 2)` that calls `model.onOpenBlock`.
- Every view draws nothing while its overlay is off. Rehearse wins if both are somehow set. `startInFlight` turns Rehearse off.
- **F3 host:** the Factory "In flight" tab calls
  `model.startInFlight(source: FactoryRunSource(runs: { app.factory.runs }, recipes: { app.recipesV2 }, answerGate: { app.answerGate(runId: $0, gate: $1, answer: $2) }))`.
  It calls `stopInFlight()` when the tab is left.
- **System map host:** the Emulator place shows `SystemMapView(model: SystemMapModel(project:engine:))`. While F3's Factory
  host is not on live, a double-click opens the recipe in a split view inside the map. A host that sets
  `SystemMapModel.onOpenRecipe` gets a `SystemMapOpenRequest {recipe, block, definition}` instead, and the map opens
  nothing itself.

## Hand-off to F3 (after rebasing on 675a6ad1)

- **Rebase conflict in `WorkbenchView`:** both sides were kept. F3's type strip now also hides while In flight is on.
  F3's `InspectorView(…, interactive:)` is kept in the designing branch.
- **The In flight tab is on.** `FactoryBuildTab.inFlight.available` is now true, and `FactoryBuildViewTests` was updated.
  `FactoryBuildCenter.select(.inFlight)` calls `startInFlight(source:)`:
  - a builder recipe (`kind: builder`) gets a `FactoryRunSource` over `FactoryCenter.shared.runs`, answered through
    `FactoryBuildCenter.answerGate`, which the place page sets to `AppModel.answerGate`;
  - a system recipe gets a `RuntimeCaseSource` on the open project's in-process emulator (`EmulatorHub`), answered
    through `decide()`.
  - Leaving the tab calls `stopInFlight()`. Rehearse stops In flight first, and `stopInFlight` leaves Rehearse's states
    and tokens alone.
  - The Designer content shows on the In flight tab too.
- **The map hands double-clicks to the Factory.** `FactoryBuildCenter.host(_:)` sets `SystemMapModel.onOpenRecipe` to
  `openFromMap(_:)`. That opens the recipe in the Designer at the block, switches to Build › Designer, and calls
  `showFactory` (set by whichever window hosts the map).
  - `FactoryBuildCenter.systemMap()` builds the open project's map on its emulator with the host attached, ready for the
    Emulator place.
  - **Not done:** no app place shows the map yet. The Emulator place's Build mode should show
    `SystemMapView(model: FactoryBuildCenter.shared.systemMap()!)` and set `showFactory`.
  - The app target has no test target, so the host code is covered by the full app build. The workbench side is
    covered by `testTheFactoryDesignerHostsInFlightAndRehearseInTurn`.
- **After the rebase:** the filtered suites (InFlight, SystemMap, Workbench, FactoryBuild, Rehearse, Scenario,
  GraphEditUndo, CanvasEditing) are 171 tests, 0 failures. The full package with the app target is **1,871 tests,
  0 failures, 3 skipped**. Acme is 13/13 with 0 changed, and `oneroof-check` exits 0.

## Proof

- **A builder recipe's spec gate is approved from the canvas, and the token moves on**
  (`InFlightOverlayTests.testASpecGateIsApprovedFromTheCanvasAndTheTokenMovesOn`).
  - The run is driven by the real `FactoryRunnerV2` to `spec_gate` (triage said `large`). It shows `LAB-2424` on
    `spec_gate` with state `wait`. A second run shows `LAB-2453 · r2` on build.
  - The tiles are triage, spec gate, build, check and finish line. The answers are Approve / Change… / Cancel.
  - `answer(c, "approve")` is the function the inline card, the inspector and the run bar all call. After it, both runs
    are on build (`LAB-2453 · r2 +1`), the gate is clear, and VoiceOver hears "…approve at spec_gate. now at build".
- **Tokens move as emulator cases progress.**
  - A scripted case store behind the endpoint contract: the token walks cutter → shortlist → … → router, block by block,
    with one fingerprint change per step. It then waits at `review`, and Approve takes it off the canvas.
  - The real emulator driven by a script (intake r01 → run → answer): the token goes `cutter` (queued) → `review`
    (waits) → gone. The case is `approved`, through `decide()` and `continueAfterGate`, and the decision carries the
    overlay's reviewer.
  - On the map the same cases sit at `docket-change-to-action/review` and at `intake.person`. Collapsing a recipe moves
    its token onto `recipe:<id>`.
- **A restricted zone shows every flow out of it.**
  - Core: matcher and guard are put in a restricted zone and the refinement block in a confidential one. The flows are
    exactly the wires from the zone to outside it. `matcher>guard` is excluded, and restricted flows sort first.
  - Map: two document-to-record blocks are set restricted on the map. `boundaryFlows` is the exact set, and the run bar
    turns red: "N flows leave a restricted zone".
- **A mock / real toggle round-trips to the slot file.** Command `["/bin/cat"]` on the matcher:
  - it is written to `state.json` (`slots.matcher.kind = command`);
  - a fresh emulator and a fresh map read it back, and the map draws PLUG-IN;
  - Real with a missing file is refused ("no file at …"); with a real file it becomes `local-file`;
  - Mock removes the slot from the file, and All mocks is true again.
- **The structure is read-only.**
  - Delete block and delete wire are refused, and there is no palette.
  - Moving a block still works. A move that would take a block into or out of a frame keeps the membership; the frame
    stretches.
  - The recipe checks do not run on the map.
- **Intake ids are the trace ids** (`testIntakeBlockIdsAreTheTraceIdsSoRehearseAndReplayLightIntake`). Every
  `block_id` in r01's `/emulator/trace` maps to a block on the map, through `SystemMap.mapId(traceBlock:recipe:)`.
- **Full package** (`app/Vendor` linked to the main checkout, `--manifest-cache none`): build clean. `swift test`:
  **1,844 tests, 0 failures, 3 skipped**. That is F4's 1,822 plus 22 new; the 3 skipped are the same print-only smoke tests.
- **`oneroof-scenarios run --project references/acme-2015`:** 13/13, 0 failed, 0 changed, exit 0.
- **`oneroof-check references/acme-2015`:** exit 0.

## Idle CPU (measured, `f7-idle-cpu.txt`)

- **Test setup:** a 3 s idle window with intervals shortened to 0.05 s / 0.25 s. It made 14–15 polls and read the
  snapshot once, at the start.
  - Process CPU was 0.016 s, which is **0.5 % of one core**, test harness included.
- **One fingerprint read** (`GET /audit?limit=1` on the emulator) costs about **41 µs**.
- **At the defaults** (1 s while things move, 5 s after three unchanged polls), that is about **0.0008 % of a core**.
- Polling stops when the overlay is turned off (`stopInFlight`, and on a rebuild of the map).

## Snapshots (`app/build/test-artifacts/workbench/`, gitignored), light and dark

- `f7-inflight-1-spec-gate-{light,dark}.png`: build-and-check with LAB-2424 waiting at the spec gate (inline card, tiles,
  inspector, run bar) and LAB-2453 in round 2.
- `f7-inflight-2-approved-{light,dark}.png`: after Approve, both runs on build.
- `f7-inflight-3-emulator-docket-{light,dark}.png`: the docket recipe with an emulator case at review and one queued.
- `f7-map-1-tokens-boundary-{light,dark}.png`: the system map with tokens, the interpreter in a restricted zone (its
  flows drawn and chipped), and the matcher's endpoint inspector.
- `f7-map-2-collapsed-{light,dark}.png`: two recipes collapsed.
- `f7-map-3-split-{light,dark}.png`: a double-click on the matcher opens the docket recipe beside the map.

## Choices made (recorded, not asked)

1. **Polling, not a subscription.** The emulator has no change feed. The cheapest exact change signal is the newest
   audit entry, because it is appended on every intake, run, decision and slot change, and a reset empties it. The
   Factory source uses a string over each run's status, gate, span counts, round and dollars. A runtime without an
   audit endpoint falls back to the case summaries.
2. **Polls run on the main actor.** Both in-process sources are synchronous and fast (about 41 µs). A connected runtime
   through `SystemClient` would block while it waits; see open issues.
3. **Where a case sits.**
   - Routed and not yet run: the recipe's first stage, noted "queued".
   - Waiting: `path.at`, its gate.
   - `needs_review` with no gate: `review`.
   - `running`: its last step's `block_id`.
   - `with_person`: `intake.person`.
   - Terminal states (refused, finished, committed, failed, approved, corrected, rejected) are off the canvas.
   - Escalated with a new `path.at`: waits again.
   - A Factory run sits at its gate, else its open span, else (in review) the lead's stage.
4. **Tokens.**
   - Emulator ids show as `C-1A2B`; runs show their ticket.
   - `· r2` is added from round 2 on.
   - Several cases at one block read `<oldest> +N`.
   - A gate someone must answer gets state `wait`. Other blocks keep their normal look (no dimming, unlike Rehearse).
5. **Budget arc.**
   - The larger of dollars ÷ budget and minutes ÷ budget, using the budget frame's `per_case_usd`, else `dollars`, and
     `minutes`. It turns amber past 80 % and red past 100 %.
   - Minutes run from the start, so a wait at a gate counts. That matches the Factory engine, which measures
     `state.minutes` from `startedAt`.
6. **Answers.**
   - The emulator takes only `approve | correct | reject | escalate`. A gate's declared answers outside that set fall back
     to approve and reject. Other answers are refused with a message, never mapped silently.
   - A Factory gate shows its own answers (approve, change, cancel). Change… carries the inspector's note when there is one.
   - The reviewer defaults to `owner`; the host sets it.
7. **Stage tiles:** every block except data and end blocks, in reading order, up to 8. The median comes from finished
   stays: emulator step `ms`, the wait at a gate (first decision − run), and Factory spans and gate spans.
8. **Last 30 days.**
   - Factory: cases, send-back rate, median from approve to done, and dollars a case.
   - Emulator: cases, the share with rounds > 1, and dollars a case. There is no approve → QA for emulator cases.
9. **System map ids.**
   - Intake blocks are exactly F4a's `traceStep` ids: `intake.schema`, `.input_gate`, `.intent_scoring`, `.refinement`,
     `.allowed`, `.decision`. There are also two outcomes, `intake.refused` and `intake.person`.
   - Recipe blocks are `<recipe>/<block>`; a collapsed recipe is `recipe:<id>`.
   - `SystemMap.mapId(traceBlock:recipe:)` maps a trace to the map, so Rehearse and Replay can light intake with
     `RehearseOverlayModel.load(_:)` once a host feeds them map ids.
10. **Layout.** Intake is a column on the left. Each recipe is laid out by its own Tidy and stacked to the right inside
    its frame. One Tidy over the whole map interleaved the recipes' frames.
11. **Structure lock.** The lock sits at the editor, the one place every edit passes through, so the YAML view, ⌘K and
    every drop are covered.
    - A move that only changes frame membership is kept as a move; the frame stretches.
    - Map positions are not saved; every open lays the map out again.
12. **Where settings are written.**
    - The slot goes to the emulator's slot store, `PUT /emulator/slots/<agent id>` (the emulator keys model roles by
      agent id), which is saved in the emulator's `state.json`.
    - The intake refinement block's slot is `refinement`, the role name intake asks for.
    - Real is a local model file (`local-file`); Command is an executable.
    - A zone goes to the owner's layout sidecar `canvas_frames` (the F1 convention, `zone:<class>`): for a recipe block,
      `recipes/<name>.layout.json`, so the recipe's own canvas shows the same zone; for an intake block,
      `intake/contract.layout.json`.
    - A recipe's declared `data_class` is drawn as a derived zone and is changed only in the recipe file.
    - A read-only reference (Acme) refuses zone writes.
13. **Data boundary.** A flow is flagged when it starts in a zone of confidential or stricter and ends somewhere less
    strict, where no zone counts as public. Restricted flows are drawn red, confidential ones amber. The task's proof is
    the restricted case, and `ZoneBoundary.flows(g, floor: .restricted)` gives only those.
14. **Inline answer cards** appear on recipe canvases. On the system map they are off (`inlineAnswers = false`): at map
    scale they covered the graph, so the map answers from the inspector (shown while something waits and nothing is
    selected) and from the run bar.
15. **Names.** `ZoneBoundary`, because `DataBoundary` already exists in `StudioTrain.swift` (training data classes). No
    emoji in the UI (the app's rule 9). "Triggers" from D63 are not editable yet; see open issues.

## Open issues

- **Fixtures do not run before Real is accepted.** § 11.8 says Real is accepted only if all conformance fixtures pass.
  Today Real is accepted once the emulator's own slot checks pass (file exists, hosted refused for sensitive roles). The
  inspector shows the fixture count when `conformance/<agent>.json` exists. Running them waits on the fixture runner
  (H7 / F4 open issue).
- **Triggers (D63) are not on the map yet.** These are use-case on/off and channels. The emulator's `PUT /control`
  could carry the use-case switch; it needs a decision on whether the map may change the customer's controls.
- **A connected runtime polls on the main actor.** For staging or a customer VM, move `RuntimeCaseSource(client:)` reads
  off the main actor (the source would need to be `Sendable`).
- **Gate waits count against a run's minutes,** as the engine does. Whether time with a person should be excluded is a
  product question.
- **The split view is tight at 1500 pt** because the embedded workbench keeps its fixed palette (232) and inspector (300).
  F3's Factory host (via `onOpenRecipe`) is the better place for it.
- **Inline cards can sit over condition chips** on dense recipe canvases at fit zoom. Chip and card placement that avoids
  blocks is shared F1/F3 territory (same as F4's open issue).
- **The toolbar has no In flight toggle.** F3's Factory "In flight" tab is the switch (F4 found the toolbar already
  crowded).
- **Not landed.** Lane A (F3) edits `WorkbenchView` and `WorkbenchModel`. The F7 hooks are a few additive lines each,
  but a rebase there must keep them.

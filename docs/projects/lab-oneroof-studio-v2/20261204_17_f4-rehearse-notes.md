# V2 F4 Rehearse overlay + `roof scenarios rehearse`: notes for review

**Status:** built in worktree `lab-oneroof-studio-v2-f4-rehearse` (not landed) · **Date:** 2026-12-04 · **Workstream:** LAB-ONEROOF-STUDIO (F4: LAB-2522, LAB-2616, LAB-2617 · SCN-H5d: LAB-2565)

> **One line:** Rehearse is now an overlay on the workbench canvas. Its sample chips are the scenarios that touch the
> recipe. Step ◀ ▶ or Run all lights the actual hops block by block, and the fired wire glows with its condition chip
> and the value that fired it. The expectation is ghosted dashed under the actual path, and the divergent block turns
> red. Ghosts and error problems refuse, with every reason shown. "Make this a scenario" drafts a ghost scenario.
> `roof scenarios rehearse` prints the same step model, from the same core function.

## What was built

| Piece | Where |
|---|---|
| Core step model (`Rehearsal`, `RehearsalStep`, `RehearsalHop`, expectation, divergence, summary) and THE core function `RehearseSession.open(projectRoot:recipe:graph:ghosts:)` → `session.rehearse(id)` | `app/Sources/OneRoofCore/Scenarios/Rehearsal.swift` (new) |
| "Make this a scenario" (H5d): `Rehearse.draft`, `session.draft`, `session.write` | `Scenarios/RehearseDraft.swift` (new) |
| CLI `oneroof-scenarios rehearse` (= `roof scenarios rehearse`) | `Scenarios/RehearseCLI.swift` (new); one `case` line plus the usage text in `ScenariosCLI.swift` |
| Suite skips ghost scenarios | 2 lines in `ScenarioRunner.run` |
| Overlay model, plus the hook (`startRehearse`, `stopRehearse`, `isRehearsing`, `rehearseAgain`, `rehearseIsStale`, `rehearseProjectRoot`) | `app/Sources/OneRoofWorkbench/Overlays/RehearseOverlayModel.swift` (new) |
| Overlay views: chips header, lit-wire layer, chip and mark layer, summary card, inspector, run bar, toolbar toggle (⌘R) | `Overlays/RehearseOverlayViews.swift` (new) |
| Tests | `Tests/OneRoofCoreTests/RehearseTests.swift` (10), `Tests/OneRoofWorkbenchTests/RehearseOverlayTests.swift` (8) |

## The hook for F3 (lane A)

All of these changes are additive:

- **`WorkbenchModel`:** one stored property, `public var rehearse: RehearseOverlayModel?`.
- **`WorkbenchCanvas`:** two lines, `RehearseWiresLayer` after `WiresLayer` and `RehearseChipsLayer` after `chips`.
- **`WorkbenchView`:**
  - `RehearseHeader` under the toolbar.
  - `RehearseSummaryCard` in place of the help line while rehearsing.
  - `RehearseInspector` / `RehearseRunBar` in place of `InspectorView` / `RunBarView` while `model.rehearse != nil`.
  - `RehearseToolbarButton` after `VersionsToolbarItems`.

Every one of these views draws nothing while designing. A host place (Factory Build mode) calls
`model.startRehearse(project: <project root>, pick: <scenario or sample id>)` and later `model.stopRehearse()`. With
no `project`, the hook uses the folder of the definition URL. The Rehearse tab can simply call `startRehearse` when it
is selected.

## Proof

- **All 13 Acme scenarios rehearse and match** (`testAllThirteenAcmeScenariosRehearseAndMatch`).
  - Each scenario runs on the recipe it touches. r10 and r11 touch none (they are refused at intake) and rehearse on the
    docket recipe as a single request step.
  - Every recipe step is a block on the canvas. Every hop is a canvas wire, or the path's end.
- **r01 lights the guard's escalate path by its condition.**
  - The guard step's result is `escalate`. Its hop is `guard>mapper`, chip `result ∈ ok · escalate`, value
    `escalate`.
  - The checker's hop also fires on `escalate`.
  - The case waits at `review` with gc-reg, then the cast's approve fires `review.on_approve`, which lights `finish`.
  - The overlay test checks the states step by step: lit, dim, wait, and the token `01` on the current block.
- **`r01-matcher-times-out` shows the fault.**
  - The matcher's tag is `fault`, with fault `timeout` and result `escalate`. Its hop is `matcher>review`.
  - The guard never runs. The case waits with regaff and nobody answers.
  - On the canvas: a `FAULT · TIMEOUT` mark, `summary.faults = 1`, and a "Worth reading" card.
- **The CLI JSON equals the overlay's step model for all 13**
  (`testCLIJSONEqualsTheOverlaysStepModelForAllThirteen`).
  - The test decodes `--json` and checks it equal to the overlay's `rehearsal`. It also checks the two are byte-equal
    after canonical encoding.
  - Both comparisons use `withoutTimings`: measured `ms` values are set to 0, as the H1 determinism audit already
    treats them.
- **Divergence.**
  - A variant of r01 that must avoid the guard diverges at step 5 (`guard`), and the guard turns red once the cursor
    reaches it.
  - A variant expecting the matcher to escalate diverges at `matcher` with the message "matcher answered ok, expected
    escalate".
- **Refusals.**
  - A ghost block gives "ghost block verifier slot: fill the slot or delete it before rehearsing (D33)". Nothing runs and
    no states are written.
  - A transition to a missing stage (an R0 error) refuses, and the CLI exits 4.
- **Draft.**
  - The H0 codec round-trips the draft.
  - The suite skips it ("ghost: …"). With `ghost: true` removed, it passes. This holds for r01 and for the fault
    variant (its faults and `people: []` are carried over).
  - Writing into the read-only reference is refused. In a writable copy, the draft is written and `run` stays exit 0
    with the ghost skipped. The next draft takes `-rehearsed-2`.
- **Snapshots** go to `app/build/test-artifacts/workbench/` (gitignored), in light and dark. The three moments asked
  for, plus a fourth:
  - `rehearse-1-r01-start-{light,dark}.png`
  - `rehearse-2-r01-guard-escalates-{light,dark}.png`
  - `rehearse-3-matcher-times-out-end-{light,dark}.png`
  - `rehearse-4-divergence-{light,dark}.png` (extra: the red guard)
- **Full package** (`app/Vendor` linked to the main checkout, `--manifest-cache none`):
  - `swift build --build-tests` is clean.
  - `swift test`: **1,822 tests, 0 failures, 3 skipped** (the same three print-only smoke tests).
- **`oneroof-scenarios run --project references/acme-2015`:** 13/13, 0 changed, exit 0.
- **`oneroof-check references/acme-2015`:** exit 0.

## Choices made (recorded, not asked)

1. **One core function.** `RehearseSession.rehearse` runs the scenario once through `ScenarioRunner` (mock mode) on a
   fresh in-process emulator (D51). Stepping walks back and forth over that recorded run.
   - § 16's `/emulator/run?sample=03&step=n` never existed. An all-mock run is deterministic, so replaying the record
     is the same as calling the emulator per step, and the person's emulator state is never touched.
   - Mixed and real Rehearse would call the engine again, and are left to H7.
2. **Which scenarios touch a recipe:**
   - the recipe the scenario's outcome expects; else
   - the recipe its accepted baseline ran (`extends` replaces the parent's whole outcome, so `r01-matcher-times-out`
     names no recipe of its own).

   `recipe: null` touches none. Ghost scenarios are chips too, drawn dashed with "· ghost".
3. **Chip text.**
   - The label is the sample id for a sample's own scenario (`extends == nil`), else the scenario id.
   - The outcome comes from the expectation: `refused`, `person`, `finished`, `review` (a route that ends escalated, as
     in the design's sample 03) or `routed`.
   - The design's "03" chip is not used: per LAB-2579 the GO 166 docket is r01.
4. **Steps.**
   - Step 1 is always one `request` step summarising the intake (decision, reason). The five intake steps are kept as
     detail in `intake` and are not stepped through on a recipe canvas.
   - Then one step per case step (its `block_id`).
   - Then a `waits` step at the gate (`path.at`), then one `person` step per answer (the scenario's people, else the
     cast).
   - Then any steps after the gate.
5. **Hops attach to steps.**
   - A hop goes on the step it followed, by `after_step`.
   - A gate-answer hop goes on its answer step, matched by gate and answer.
   - A hop with no id is named `<from>><to>`. `on_graph` says whether the canvas has that wire.
6. **Tags.**
   - `real`, `mock` and `plug-in` come from the trace mode.
   - `fault` is set when the scenario puts a fault on that block or role.
   - `missing` means no recording.
   - `person` and `waits` are for gate steps.
   - Canvas marks are drawn for every tag except real. The inspector badges every step.
7. **The chip value.** A condition that already says its value (`result = ok`, `approve`) stays short. Otherwise it reads
   `result ∈ ok · escalate → escalate`. The value comes from the run state (`<from>.<output>`), else from the step's
   result.
8. **Expected path (the ghost).** The scenario's `expect.path` comes first:
   - passes and step blocks that are on this canvas;
   - wires by id, or by from and to;
   - both ends of every expected wire.

   Without a path, the baseline's steps and wires are used. `expected.source` says which (`scenario`, `baseline` or
   `none`).
9. **Divergence: the earliest of these:**
   - an avoided block that was reached;
   - a named step whose result, mode or `decided_by` differs;
   - an expected wire that did not fire (at its `from` block);
   - for a baseline, the first step that differs.

   If none of these explains the failure (an outcome or a rule finding), the divergence is the block where the run
   ended. It appears only when the scenario did not pass. The message is the reason plus the first finding that failed.
10. **Refusals (D33).**
    - Every ghost on the graph and in the layout, then every error from `CanvasChecks.run` at `place: .rehearse`.
    - C10's repeat of a ghost is dropped.
    - The overlay passes the canvas graph, so unsaved ghosts refuse. The run itself uses the saved files.
    - If the canvas changes while rehearsing, the header offers "Changed · rehearse again".
11. **Ghost scenario marking (H5d).** The draft is marked three ways:
    - `ghost: true` at the top level (kept by the codec as an unknown key);
    - `traces.source: {kind: rehearsal, ref: "<recipe>#<scenario>"}`;
    - a comment header.

    The id is `<scenario>-rehearsed[-n]`, with tags `[draft, rehearsal]`. The expectations are what actually happened:
    outcome with `after_people`, path (passes, fired wire ids, the mode and result of each non-real step), and budget
    (`usd_max`, `model_steps_max`, `hosted_calls`). Faults, controls, request and modes are copied. The people are
    exactly who answered (`[]` if nobody did). `ScenarioRunner` skips a ghost; Rehearse still rehearses it (and says
    "ghost").
12. **Writing a draft.** It is refused for read-only projects, either through `SystemProject.readOnly` or
    `system.yaml` `read_only: true` (Acme is a committed reference). The overlay then keeps the YAML in the inspector
    to copy.
13. **CLI exit codes:** 0 matched · 1 diverged · 2 usage · **4 refused** (new; nothing ran).
    - `--json` prints to stdout; `--out FILE` also writes to a file.
    - `--all` gives a list. `--list` gives the chips.
    - `--draft [--write]` drafts from one sample.
    - `--sample` takes a scenario id or a sample id.
14. **Keyboard.** ⌘R toggles Rehearse; ⌥⌘← and ⌥⌘→ step. Plain arrows stay the canvas's nudge. Each step is announced
    to VoiceOver.
15. **Run all** rehearses every chip synchronously, about 40 ms each on Acme, and marks each chip ✓ or ✕.
16. **Replay hook.** `RehearseOverlayModel.load(_:)` shows any `Rehearsal`. It is § 22.12's "ReplayOverlay =
    RehearseOverlay fed a run", and the divergence test uses it.

## Open issues

- **The toolbar is crowded** at 1500 pt: "YAML" wraps once the Rehearse toggle is added. F3 owns the toolbar. Move the
  toggle into the Factory's Rehearse tab, or shorten it.
- **A short wire puts its lit chip over the next block:** `guard>mapper`, chip `result ∈ ok · escalate → escalate`.
  It needs chip placement that avoids blocks, which is F1/F3 territory.
- **Intake steps have no canvas block** on a recipe canvas. The Intake place's Rehearse (F5 item 40) should map
  `intake.*` block ids once F7 fixes the system map ids.
- **Only mock mode exists.** Mixed and real Rehearse (calling plug-in slots per step, cost per step) wait on H7.
- **`--draft` drafts outcome, path and budget at full strictness.** The header asks the author to loosen them; there is
  no automatic loosening.
- **The Scenarios Check place's "Replay"** (H4) can reuse `load(_:)` on the system map once F7 exists.
- **`bin/roof`'s comment** does not list `rehearse`. It forwards every command anyway; lane B owns that file.

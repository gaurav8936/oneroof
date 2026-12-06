# V2 F3 · Factory Build: notes for review

**Status:** built in worktree `lab-oneroof-studio-v2-f3-factory` (branch `wt/lab-oneroof-studio/v2-f3-factory`, not landed) ·
**Date:** 2026-12-04 · **Workstream:** LAB-ONEROOF-STUDIO · **Issues:** LAB-2521, LAB-2607–LAB-2612, LAB-2670

> **One line:** the Factory has Check | Build (⌘1 / ⌘2); Build is a Library of the project's recipes drawn small and a
> Designer that edits a recipe file on the workbench with an inspector for blocks, wires, review queues, frames and
> the recipe's settings, starts new recipes from eight types or empty, and saves through the codec and the sidecars
> so untouched parts keep every byte.

## What was built

| Area | Where |
|---|---|
| Check \| Build, ⌘1 / ⌘2 (§ 4.2) | `OneRoof/UI/V2/V2FactoryBuild.swift` (`FactoryBuildCenter`, `FactoryBuildPage`, `PlaceModeShortcuts`); `V2StudioPlaces.swift` (`StudioPlacePage` branches), `V2StudioFrame.swift` (`StudioHeaderBar.leading`), `KeymapV2.checkMode/buildMode` |
| Library (LAB-2607, screen 02-1) | `OneRoofWorkbench/FactoryLibraryView.swift` (`FactoryLibraryModel`, `FactoryLibraryView`, `MiniGraph`, `CostBar`, `FactoryBuildHeader`, `ModeSwitch`); core `FactoryLibrary`, `LibraryCard`, `SharedPartsSource` / `EnginePartSharing` in `OneRoofCore/Graph/FactoryDesign.swift` |
| Designer + block inspector (LAB-2608, 02-2) | `OneRoofWorkbench/FactoryDesigner.swift` (`DesignerInspector`, `BlockInspector`); core `BlockEvidence` |
| Wire inspector (LAB-2609, 02-3) | `WireInspector` (output · test · value chips, Otherwise, says, type check, goes to, live text); core `WireReading`, `GraphEditor.setCondition / addOtherwise / setSays / retarget` |
| Empty recipe + 8 types (LAB-2610, 02-4, 00-3) | core `OneRoofCore/Graph/RecipeTypes.swift` (`RecipeTypes.all`, `.empty`, `.readiness`, `CostMix`); `TypeStrip`, `SlotInspector`, `RecipeSettingsInspector`, `RecipeTypesGallery` |
| Badges, async lane (LAB-2611) | `GraphEditor.setRetries / setTimeout / makeAsyncLane / setChunk`; badge on `BlockFace`; lane label; `FrameInspector` chunk dial |
| Review-queue slots (LAB-2612) | `ReviewQueueInspector`; `GraphEditor.setGateWho / setGateShows / setGateAnswers / setAnswerTarget / setSLA`; `WireSource.gateTimeout` drawn dotted amber with a "timeout · 24h" chip |
| Save path (LAB-2670) | `RecipeCodec` (membership, ghosts, SLA wire, modelled keys), `CanvasSidecars` (`ghost_wires`, group lanes), `WorkbenchModel.designer / newRecipe / save`, `FrameCollapse`, `TidyLayout.Options.d61`, `D61` |
| Tests | `OneRoofCoreTests/FactoryBuildTests` (14), `OneRoofWorkbenchTests/FactoryBuildViewTests` (8, with snapshots) |

## Choices made (no QA pause; each is a default the reviewer can flip)

1. **Build tabs:** Library and Designer work; Rehearse and In flight show greyed with "arrives with F4". "Cases" is not a
   Build tab (it stays in Check). The mode is remembered in `UserDefaults` (`factory.mode`).
2. **⌘1 / ⌘2 are hidden view shortcuts** (as F1 did for ⌘K), declared in `KeymapV2`. While the Factory shows they win
   over View › Group by ⌘1 / ⌘2, because the key window answers before the menu; elsewhere Group by is unchanged.
3. **Keeping the selection across modes:** the open recipe (and its selection, zoom, undo) lives in `FactoryBuildCenter`,
   so Build → Check → Build returns to it; switching to Check with a recipe open lands on Check › Recipes. Check has no
   per-block evidence page to jump to, so the block itself is not deep-linked (open issue).
4. **Library cards** come from `recipes/*.yaml` of the open project (system crews) and the person's builder recipes
   (`RecipesV2.load()`, kind builder). Status: `status` key if present, else draft when a check error or a ghost,
   live for a clean system recipe that rehearses on the emulator, unproven for a builder crew (no record yet).
   "Uses" = the use cases (and their intent counts) that route to the recipe in Intake. The cost line stands in for
   "18 % of cost is language model" until a run record gives real cost.
5. **Shared-parts strip:** lane C's parts library is not on live, so the strip uses the `SharedPartsSource` hook with
   `EnginePartSharing` (an engine part named by more than one system crew: on Acme, `reviewer-router` used by 2
   recipes). Lane C plugs its `parts/<id>.yaml` source in by passing another `SharedPartsSource`.
6. **Thumbnails are the workbench canvas itself** (`MiniGraph`), laid out 2.6× larger and shrunk, so blocks keep their
   labels (the canvas draws bars only below 30 %); no checks run on thumbnails.
7. **Block evidence** is read from files only: the agent file (serving, data classes, exam, `emulator.mock`), the model
   registry, `train/datasets.yaml` history (matcher: F1 0.47 / 0.857 / 0.885 / 0.71), and the recording count
   ("mock · 527 recorded" on Acme). "Plays it" is a menu of code, the registry's models and a person; it sets the role's
   `by` and `model`, and the shape follows.
8. **Wire picker tests:** always, is one of, is not, ≥, ≤, is present, is absent, verdict is, rounds left, no rounds
   left, budget left, gate answer is. Picking an output starts as "is one of" every declared value; chips toggle;
   emptying the set is refused ("keep one, or choose always"). Values are exactly the block's declared values; nothing
   is typed as prose.
9. **Otherwise** lists, for the values this wire does not take, where each goes along the block's other wires; a value
   with no path is red ("C9 refuses …") with one button, "Record …, not sent on", which adds a wire to `end` with
   says "recorded, not sent on" (the same shape as C9's fix). C9 itself is F2's check, unchanged; the run bar shows its
   error and its fix.
10. **Live text** is the wire as the file writes it (JSON, D69), not YAML.
11. **Types are written as format-3 files and read back through the codec**, so a new recipe from a type is the file
    the canvas saves. System types use Acme's engine parts (ports and values from `EngineParts`) and Acme's review
    queue (`asks: the owning reviewer`, 72h, remind); builder types name claude / codex / kimi and declare their ports.
    Builder budgets are $4 so they fit Acme's customer daily cap (C13); the inspector changes them. The two-answers type
    is a system crew (haiku and kimi-k3 read, sonnet judges, code proves); its verifier takes the verdict as well as the
    fields so the PASS wire type-checks.
12. **Empty recipe:** three ghost slots `reader` (language model), `field_check` (code; not `check`, which C4 reads as
    a checker that must write a verdict) and `write` (code with `writes: outbox`), a finish line `record_schema_check`,
    a budget frame (4 min, $0.03, 1 round). There is **no request block**: the codec has no file form for a data block
    (sources say `intake`). "Fill it with" in the slot inspector turns a slot into a code / small / language model /
    person block that keeps its ports, wires and place, and adds its role (so R0 stays clean). A filled write is a code
    block, not the black write shape (no file form for `write` either). Readiness ("3 open slots · no stages yet ·
    nothing writes the result · no block checks a model's output") is separate from the checks and turns the run bar
    amber; Save draft is allowed, Rehearse is off.
13. **Badges in the file:** stage keys `retries` (number) and `timeout` ("30s"), now modelled by the codec. The badge
    reads "↻ 2 · ⏱ 30s" (gap analysis row 15's glyphs; ↻ is not in app rule § 9's list: the V2 packet wins on look, as
    in F1). The runtime does not act on them yet (F4a executor).
14. **Async lane = a group with `async: {chunk, overlap, unit}`** in `groups:`; the codec reads such a group as a lane
    frame (label "ASYNC · 8 PAGES · 1 OVERLAP"), so it round-trips in the recipe file and is not a canvas-only frame.
    "Run in an async lane" works on one block or a selection.
15. **Review queue:** Who writes `who` (a role card or person from `team.yaml`), keeping `asks`; Shows = `shows`;
    Answers: each answer row picks its target (`on_<answer>`), a new answer is wired to `end` at once, a removed one takes
    its wire. SLA = `timeout.after`; `timeout.then` is `remind` (no wire) or a block, drawn as a `.gateTimeout` wire
    (dotted amber, chip "timeout · 24h"). Deleting that wire writes `then: remind`. Applied to gates; person stages keep
    the block inspector.
16. **Frame membership (LAB-2670):** whole-recipe frames that hold every stage write nothing (Acme files unchanged);
    holding fewer, the file gains `pattern_stages: [...]` or `budget.stages: [...]` (stages and gates, file order).
    `RecipeV2` ignores both keys; the codec strips `stages` from the budget's values.
17. **Ghosts and their wires are never written to the recipe file**; their wires go to `layout.json` as `ghost_wires`
    and come back on open (also carried through a YAML replace).
18. **Save** writes the recipe only when its bytes change (`codec.file(preserving: original)`), then `layout.json`
    (`CanvasSidecars`, no zoom or collapsed), `notes.json` (removed when empty) and `.oneroof/view.json` (zoom, scroll,
    collapsed, selection). `RecipeCodec.save` (the old sidecar shape) is no longer on the Designer's path; it is left
    for its other callers.
19. **The reference opens read-only:** Save is disabled with the reason ("copy it to a new project"), and a forced save
    is refused with that message; DESIGNING's "Copy to a new project…" is the way out.
20. **D61:** the Designer lays out with `foldAt = ceil(layers / 2)` (two rows; longer recipes scroll sideways). Groups
    (pattern groups, async lanes) start collapsed when a recipe has more than 10 blocks and nobody has chosen;
    collapse is a view change (not an undo step), kept per person in `view.json`. A collapsed frame draws as one block
    "▸ name · n blocks · collapsed" with the members' wires drawn to it; clicking it selects the frame. A collapsed frame
    cannot be dragged (open issue). The F1 preview keeps Tidy's default fold of 5.
21. **Notes (D64)** are edited in the block inspector (a text editor) and saved with the recipe; they do not go on the
    undo stack but do make the recipe "not saved".
22. **Run bar:** errors in dark red with the first problem's message and up to two of its graph fixes as buttons
    (screen 02-3's "Insert a verifier"); readiness amber; otherwise "saved to recipes/x.yaml · layout in .layout.json",
    undo steps, Rehearse (off until F4) and Save / Save draft (⌘S).
23. **Palette unchanged** (Who plays a role, Engine parts). Appendix A's Patterns, Models and Data-and-ends sections are
    not added; patterns arrive as types instead (open issue).

## Proof

- **Eight types:** `testANewRecipeFromEachTypeIsDesignedCheckedAndSavedWithACleanDiff`: each type has 0 errors under
  Acme's context and under no project, parses as `RecipeV2`, is saved, gets a retry badge (the diff is that key and at
  most a comma), reopens with the same blocks and wires, saves the same bytes again, and `layout.json` has no zoom.
  `testANewRecipeFromEachTypeSavesAndReopensClean` does the same through the Designer's `newRecipe` and `save`.
- **C9 refuses a missing "otherwise":** `testC9RefusesAMissingOtherwiseAndTheOtherwiseFixesIt`,
  `testTheResultOutputNeedsEveryValueToo`, `testTheWireInspectorsOtherwiseAndC9` (guard → mapper on `material,
  inserted, deleted` leaves `moved, reworded` with no path; C9 errors; "otherwise" clears it).
- **Editing the Acme docket keeps untouched bytes:** `testEditingTheAcmeDocketChangesOnlyWhatWasEdited` (a move leaves
  the file byte-identical; a says edit changes one line; a retry badge adds its key) and
  `testEditingTheDocketInBuildAndSavingKeepsUntouchedBytesAndWritesTheSidecars` (Designer edit + note + save on a copy
  of the reference: only those lines change; layout.json without zoom; notes.json; view.json with zoom; reopen restores).
- Round trips: frame membership, review-queue slots + SLA wire, retries / timeout / async lane, empty recipe with
  ghost wires, fill to a clean recipe, collapse kept per person, read-only refusal.
- **Full package** with the app target (`app/Vendor` symlinked to the main checkout's GhosttyKit and RoofVT,
  `--manifest-cache none`): **Build complete**. **`swift test`: 1,762 tests, 0 failures, 3 skipped** (the existing
  env-gated skips). F3 adds 22 (FactoryBuildTests 14, FactoryBuildViewTests 8).
- **Acme unchanged:** `oneroof-check references/acme-2015`: clean, 0 warnings, all three recipes "Ready · 0 problems";
  `oneroof-scenarios run --project references/acme-2015 --mode mock`: 12/12, 0 failed, 0 changed. No reference file
  was edited.

## Snapshots (gitignored, `app/build/test-artifacts/factory/`, light and dark)

`f3-library-*` (02-1), `f3-designer-*` (02-2, matcher selected with evidence), `f3-wire-*` (02-3, guard → mapper with
the C9 refusal and its otherwise), `f3-empty-recipe-*` (02-4), `f3-review-queue-*` (Who / Shows / Answers / SLA with the
timeout wire and badges), `f3-async-lane-*`, `f3-recipe-types-*` (00-3). Compared by eye with `screens-v2`: same
layout and wording; differences are the docket's own graph (Acme's real 11 blocks, so chips crowd where the screen's
drawing is idealised), no request block, no rail (the snapshots are the workbench module; the app adds the rail), and
the header's pickers stand in as text.

## Open issues

- Rehearse and In flight tabs (F4); `retries`, `timeout` and async lanes are in the file but not run by the executor (F4a).
- Retrieval block settings (plan row, not in this lane's scope) are not built.
- Palette: Patterns, Models and Data-and-ends sections (Appendix A); dropping a pattern frame.
- Request and write blocks have no file form, so the empty recipe has no request block and a filled write is code.
- Check has no per-block page to open from a Build selection; a collapsed frame cannot be dragged.
- Builder recipes from the recipes folder open read-only in the Library (edit in Check › Recipes).
- Undo in the main window goes through the Designer's hidden ⌘Z buttons, not the Edit menu's window undo manager (the
  F1 preview window has the bridge; the main window's delegate is not ours).
- Lane C: pass a `SharedPartsSource` for parts; its `BlockSearch.swift` move does not touch F3 (F3 does not use
  `BlockSearch`). Lane B: no shared files touched (no Emulator/ or Scenarios change).

## After rebasing onto lane C (F9, 2a2ee2f), lane B (F4a, 936dbb1) and F4 Rehearse (36925da5)

- **Rebase:** one conflict in `RecipeCodec` (group keys: `async` plus lane C's `part` / `part_prefix`, both kept) and one
  in `WorkbenchView` (F4's `RehearseHeader` / `RehearseInspector` and F3's `TypeStrip` / designer inspector, both kept;
  the type strip hides while rehearsing).
- **Shared parts (LAB-2674 follow-up):** the strip now reads lane C's parts library (`ProjectPartsSharing`: every
  `parts/<id>.yaml`, the recipes that link it and the versions they pin) on its own line, "Shared parts · …", with the
  engine parts on a second line, "Engine parts · …" (`CombinedSharing`, the Library's default). Acme has no saved
  parts, so its line says how to make one.
- **⇧⌘K → Designer (LAB-2674):** `FactoryBuildCenter.attach` sets `versions.openHit` on every Designer model; a hit in
  another recipe opens it with `WorkbenchModel.designer(hit:)`, the block selected and shown.
- **Rehearse tab:** enabled; choosing it calls `startRehearse(project:)` on the open recipe, leaving it calls
  `stopRehearse()`, and the overlay's own "Back to designing" moves the tab back. ⌘R toggles it from the Build page.
  In the Designer the toolbar's Rehearse toggle and zoom % are hidden (Rehearse lives in the tab bar), so the toolbar
  fits ("YAML" no longer wraps). The Designer run bar's Rehearse button starts it once the readiness list is empty.
  In flight stays greyed (§ 12.2 not built).
- **Proof after the rebase:** full package with the app target builds; `swift test` **1,848 tests, 0 failures, 3
  skipped** (F3 now adds 26: FactoryBuildTests 15, FactoryBuildViewTests 11); `oneroof-check` clean; `oneroof-scenarios
  run --mode mock` **13/13, 0 changed**. New snapshot `f3-rehearse-tab-{light,dark}.png`.

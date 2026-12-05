# V2 F3+ · F3 leftovers: notes for review

**Status:** built in worktree `lab-oneroof-studio-v2-f3-leftovers` (branch `wt/lab-oneroof-studio/v2-f3-leftovers`, not landed) ·
**Date:** 2026-12-05 · **Workstream:** LAB-ONEROOF-STUDIO · **Issues:** LAB-2683 (and LAB-2673, LAB-2687)

> **One line:** request and write blocks now have a file form in format 3 (`requests:` and `writes:`, additive). They
> round-trip byte for byte, type their ports, pass the validator and the schema (X9), run through the transition
> engine and are checked by C5. Acme is unchanged. The Designer also gains retrieval settings, the Appendix A palette
> sections, builder recipes from the recipes folder, draggable collapsed frames and Edit-menu undo through the window.

## 1. Request and write blocks get a file form (the headline item)

```json
"requests": [{"id": "request", "from": "intake"}],
"writes": [{"id": "tracker_task", "system": "compliance-tracker",
            "inputs": [{"name": "warrant", "type": "warrant"}],
            "fields": {"owner": "queue.owner", "title": "warrant.title"},
            "key": "{case.id}:tracker", "after": "review.approve"}]
```

| Piece | Where |
|---|---|
| Reader, writer, validator, engine | `RecipeV2.swift`: `RecipeRequestV2`, `RecipeWriteField`, `RecipeWriteV2`, `RecipeV2.requests` / `.writes`, `requestSources`, `endBlockProblems`, `TransitionEngine.go` (a write is a pass-through) |
| Ports and types | `PortTypes.swift`: `EndBlockPorts` (default ports, `isDefault`, C5's `verifierTypes`) |
| Canvas codec | `RecipeCodec.swift`: `requests[]` → data blocks (tab shape, part `data`), `writes[]` → write blocks (black, part `write`); `requestOrder`, `writeOrder` |
| Schema (X9) | `Resources/schemas/recipe.schema.json`: `$defs.request`, `$defs.write`, `$defs.portList`; `properties.requests` / `.writes` |
| Exporter | `tools/export-reference.py`: `request_block`, `write_block`, `with_ends`, `REQUEST_SOURCES` (for Trials T0j; Acme's recipes are not changed) |
| Checks | C5 already treats part-`write` blocks as writes, so it now fires on file-backed write blocks. C10 counts a request block as where the request enters. `GraphFacts.entries` ignores request feeds. X8 (`CrossPlaceFacts.Recipe.blockNames`, one additive line in `Trials/`) counts request and write ids as blocks, so a gate answer into a write is a path. |
| Editing | `Graph/EndBlocks.swift`: `setWriteSystem` / `setWriteKey` / `setWriteAfter` / `setWriteField` / `setRequestFrom`, `writeEvents`, `impliedAfter`; `FactoryDesigner.swift`: `WriteInspector`, `RequestInspector` |
| Empty recipe and slots | `RecipeTypes.empty` now has a real `request` block (from intake) and a write-kind `write` slot. `fillSlot(_, as: .write)` makes the black write block (system `records`, key `{case.id}:<id>`, no role). The slot inspector offers "Write · to a system, through the outbox" first. |

## Choices made (no QA pause; each is a default the reviewer can flip)

1. **Two new top-level lists, not new stage kinds.** `requests` sits after `sources`, `writes` after `gates` (the
   codec's key order, which the exporter's `with_ends` also follows). A file without them reads and writes exactly as
   before. No format bump: format 3 readers before this change would only see unknown top-level keys. The F2 loader
   keeps unknown keys, and the old codec listed them in the YAML banner.
2. **Wires are ordinary transitions and gate answers.** For example `{from: request, to: reader}`,
   `on_approve: tracker_task` and `{from: tracker_task, to: finish}`. A write must have an outgoing transition
   (validator: "leads nowhere"), and so must a request. Nothing may go *into* a request.
3. **`after` is a declaration, not a wire.** It names `<gate>.<answer>` or a stage. The validator checks that it
   exists. The inspector shows the event the incoming gate-answer wire implies when `after` is unset
   (`impliedAfter`). Trials' stand-ins record it with each write.
4. **Default ports, omitted when unchanged.** A request gives `request` (type request). A write takes `record` and
   gives `result` with values `[ok]`. The minimal entries are `{id, from}` and `{id, system, key}`. A failed write is
   the outbox's to retry, not a wire, matching "failed is never wired" for steps. A file may declare more `outputs`
   to wire an error path (Trials F-04).
5. **`key` is a template string** (`{case.id}:tracker`). Its grammar is Trials' to define. Here it is only required
   to be non-blank (validator, schema, editor).
6. **`fields` is a map, written with sorted keys.** It reads either a map or a list of `{name, from}`. JSON objects
   lose order in `JSONValue`, so a new file writes keys sorted, and the exporter's `write_block` sorts too. An existing
   file keeps its own order until that block is edited.
7. **Request sources** = `systemSources` + `schedule`, `webhook`, `email`, `upload`. The schema enum and the
   exporter's list are tested to match.
8. **Request and write ids** may use `-` (palette `freshId` uses dashes) as well as letters, digits and `_`.
9. **Every data block on a recipe canvas is a request.** There is still no file form for a data *store* (a register
   read by a step), so the Designer's Data-and-ends offers Request and Schedule but no Register (open issue).
10. **The engine passes through a write.** `TransitionEngine.go` records `<write>.result = ok`, appends the write to
    `completed` and follows its transitions. The emulator's `GraphWalk` (lane A's file) is untouched: with a request
    feeding the first stage it falls back to `TransitionEngine.start`, which still finds the first stage.
11. **Acme gets no writes here** (T0j adds them with the stand-ins). `reference_recipes()` is unchanged.
    `--recipes-only` into a copy is byte-identical.

## 2. Retrieval block settings

`RetrievalSettings` (`Graph/EndBlocks.swift`) is stored on the stage as `retrieval: {method, k, index}`. It is a
modelled stage key (`stageOrder`), so it does not trigger the YAML banner.

- **Which blocks:** an engine part of type `shortlist` (`bm25-shortlist`), or a step named shortlist, retriev… or
  search.
- **Defaults:** absent means BM25, top 5, which is what Acme's shortlist does. Untouched files keep their bytes.
- **Inspector box (`RetrievalBox`):** method chips (BM25, Vector, Hybrid), a k dial (1–50) and an index field.
- **Refusals:** vector and hybrid without an index ("needs an index of embeddings"), and k out of range.
- **Not done:** drag-an-index-into-the-slot is a text field for now, and the runtime does not read the setting yet.

## 3. Palette sections

`BlockTemplate.designerPalette(models:)` gives the Designer Appendix A's five sections:

1. **Patterns:** maker → checker, escalation ladder, two answers → judge, fan-out → merge.
2. **Who plays a role:** code, small, language model, builder agent, person, gate.
3. **Engine parts.**
4. **Models:** the project registry's non-code entries, each with "pinned <version>". A Models block brings its role,
   so R0 stays clean.
5. **Data and ends:** request, schedule, write, finish line.

How it behaves:

- **Who uses it:** the F1 preview keeps `recipePalette`, which existing tests index. `WorkbenchModel.palette` is now
  `var`, and empty sections are hidden.
- **Pattern drops:** a pattern (`Graph/PalettePatterns.swift`, `GraphEditor.addPattern`) drops its blocks, their roles
  (`independent_of` kept), its internal wires (maker → checker's send-back included) and a pattern frame (a
  `groups.<id>` entry) as one undo step. Ids are made unique with `_2` and so on.
- **Builder crews:** model players become agents.
- **Search:** patterns come from the palette only, not from the one-block ⌘K search.

## 4. Builder recipes open in the Designer

A Library card for a builder crew calls `WorkbenchModel.designer(builder:folder:)`:

- **Your own recipe:** its file in the recipes folder (found by id, `RecipesV2.fileURL`) opens editable. It saves
  through the codec, so an unedited save keeps every byte.
- **A built-in:** opens read-only, with the reason on Save: "save a copy in Check › Recipes". This uses a new
  `readOnlyReason` and `DesignerError.readOnlyBecause`.

## 5. Collapsed frames drag

Dragging a collapsed frame's block moves every member, ghosts included, by the drag offset in one undo step
(`WorkbenchModel.moveCollapsedFrame`). The frame keeps its members. Frames the members move out of, such as the
budget, follow the usual membership rules.

## 6. Edit › Undo in the main window

`WindowUndoRouter` (`WorkbenchModel.swift`) is installed in front of the window's delegate by a zero-size
`WindowUndoAttachment` in the Designer's run bar.

- **What it answers:** `windowWillReturnUndoManager` returns the shown workbench's stack. Every other delegate
  message is forwarded unchanged (`forwardingTarget`).
- **Text fields:** while an `NSText` (field editor or text view) has the keyboard, the window's own stack answers. The
  editor's stack, which manages its own groups, never takes a text edit.
- **Hidden buttons removed:** the Designer's hidden ⌘Z / ⇧⌘Z buttons are gone. The other build places (Intake, Agent
  builder) keep theirs: they are not in this item.

## 7. Small issues

- **LAB-2673:** `RecipeGroupV2.extra` keeps a group's other keys (`part`, `part_prefix`, `async`, `budget`). As a
  result, `RecipesV2.save` keeps part links, and a second save writes the same bytes.
- **LAB-2687, chips:** `CanvasScene.chipPoint` places a condition chip at the curve's middle when that clears every
  block. Otherwise it tries points along the curve, then just above or below it. It is used by the canvas chips and
  by Rehearse's lit chips.
- **LAB-2687, help:** `bin/roof help` already lists `rehearse` in the trials line. A `tests/run.sh` check now holds it
  there.
- **Not done:** LAB-2687's other two items (intake steps as canvas blocks, looser draft expectations) are outside
  this lane.

## Proof

- **Tests:**
  - `OneRoofCoreTests/F3LeftoversTests` (14): byte-identical round trip and stable canonical form, typed and shaped
    blocks, the validator's new rules, the engine (approve writes once, reject writes nothing), the schema, C5 firing
    and its fix clearing it, the empty recipe's write slot, write edits (one undo step each), adding a write to a copy
    of the docket, retrieval, the palette, patterns, LAB-2673 and LAB-2687.
  - `OneRoofWorkbenchTests/F3LeftoversViewTests` (7): Designer open, draw and save with the same bytes, the write
    drawn black and the request tab in both themes, filling the write slot, palette and pattern drop, builder recipes,
    collapsed-frame drag, the window undo router, and snapshots.
- **Full suite:** see the final section.
- **Acme:** `roof trials run --project references/acme-2015 --mode mock` gives **13/13 · 0 failed · 0 changed · 0
  skipped** (this branch is based on live before T0e–T0h, which made live 14/14). `oneroof-check references/acme-2015`
  is clean except the known X5 warning (LAB-2646). No reference file was edited.
- **Exporter helpers, end to end:** the docket recipe, plus `with_ends(request_block(), write_block(...))`, a
  `request>cutter` transition, `on_approve: tracker_task` and `tracker_task>finish`, was copied into a project copy.
  `oneroof-check` gives "Ready · 0 problems" for all three recipes and 0 cross-place problems.
  `tools/export-reference.py --recipes-only` into a copy of the reference is byte-identical (`diff -r` empty).

## Snapshots (gitignored, `app/build/test-artifacts/factory/`, light and dark)

| File | Shows |
|---|---|
| `f3plus-write-block-*` | request → reader → verifier → review → **black write** → finish; write inspector (system, key, after, fields) |
| `f3plus-request-block-*` | the request block (tab) and its inspector |
| `f3plus-c5-write-*` | reader wired straight to the write: C5's error on the canvas and in the write inspector |
| `f3plus-retrieval-*` | the docket's shortlist with Hybrid · top 8 · index provisions; the Appendix A palette |
| `f3plus-pattern-*` | two answers → judge dropped into an empty recipe as a pattern frame |

## Open issues

- **No file form for a data store** (a register a step reads), so Data-and-ends has no Register block.
- **The idempotency key's grammar** and the writes' runtime belong to Trials T0i: stand-ins record `system`, `fields`,
  `key` and `after`. The engine here only passes through a write.
- **F8's `system.yaml` `writes`** could now become a write block in New system's recipes (follow-up; F8 is unchanged).
- **Retrieval:** the index slot is a text field, not a drop target, and the runtime does not read the setting yet.
- **The window undo router** is unit-tested on a real `NSWindow`. The app's main window was not launched (lane rule),
  so the owner's QA should check Edit › Undo in the Factory once.
- **`fields` order:** a new file writes `fields` keys sorted. A hand-ordered map keeps its order only until that block
  is edited.
- **Moving a write block** into the budget frame makes it join the frame, as for any block. The budget's `stages`
  list then names only stages and gates.

## Full package and suite

- **Build:** `swift build` with the app target (`app/Vendor` symlinked to the main checkout's GhosttyKit and RoofVT,
  `--manifest-cache none`, under the shared swift-build lock): **Build complete**.
- **`swift test`:** **2,011 tests, 0 failures, 3 skipped** (the existing env-gated skips). This lane adds 22:
  F3LeftoversTests 15 and F3LeftoversViewTests 7. FactoryBuildTests' empty-recipe test now expects the
  `request>reader` transition.
- **`tests/run.sh`:** 86 passed, 0 failed (1 new: `roof help` lists trials rehearse).
- **Acme:** `roof trials run --project references/acme-2015 --mode mock` gives 13/13, 0 failed, 0 changed, and
  `--recipes-only` export into a copy is byte-identical.
- **Landing note:** live has since gained Trials T0e–T0h (Acme 14/14). The rebase touches `Trials/CrossPlaceFacts.swift`
  by one additive line.

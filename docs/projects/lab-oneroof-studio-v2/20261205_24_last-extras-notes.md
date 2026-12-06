# V2 last extras (lane A): per-project port types, and the batch 4 and V2 leftovers extras, notes for review

**Status:** built in worktree `lab-oneroof-studio-last-extras` (branch `wt/lab-oneroof-studio/last-extras`), rebased on live
4e6aca5b (V2 leftovers), not landed · **Date:** 2026-12-05 · **Workstream:** LAB-ONEROOF-STUDIO · **Issues:** LAB-2798, LAB-2799

> **One line:** Port types belong to the project that declares them. Two projects open at once can give the same name
> different widenings, and each one resolves its own. The Designer has a "Draw this repo" button. Port types can be
> edited and deleted, and a delete is refused while the type is in use. Presentation follows the current block on large
> graphs. `read_by` names that are not stages are kept and shown as problems. The contract board checks a class raise
> against its recipes (C2) and fixes X1 in one click. Intents and agents can give a class per field, and C2 checks each one.

## What was built

| Issue | Item | Where |
|---|---|---|
| LAB-2798 | `ProjectPortTypes.shared` (process-wide) removed. New `PortTypeScope` (a task-local value): `PortType.isRegistered` and `feeds` read the scope of the current call. `CheckContext.portTypes` is loaded from `types.yaml`. `CanvasChecks.run` / `runProject` (so R0, C1–C17, X1–X12 and `T:` checks) run inside it. So do the loader's `checkRecipes` / `checkAgents`, and each workbench's edits (`fail`), port glow, snapping and the wire type check. Project port types gain `widens_to` | `Graph/ProjectTypes.swift`, `Graph/PortTypes.swift`, `Checks/CanvasCheck.swift`, `Checks/CheckContextModels.swift`, `SystemProjectChecks.swift`, `WorkbenchModel.swift` (`portTypes`), `BlockView.swift`, `WorkbenchView.swift`, `FactoryDesigner.swift`, `F9Batch4/AgentTypeEditor.swift` |
| LAB-2799 | "Draw this repo" in the Designer (the recipe's settings, nothing selected). It shows a proposal card (log, verdict, what would change), "Apply as one undo step", then Compare against the recipe as it was | `LastExtras/DrawRepoPanel.swift` (new), `Graph/DrawRepo.swift` (`ImportsOnlyDrafter`, `repoRoot(near:)`), `WorkbenchModel.swift` (+3 stored properties), `FactoryDesigner.swift` (+1 line) |
| LAB-2799 | Port types can be edited (what it carries, its widenings, its id) and deleted in the type editor. A delete, or a rename, of a type in use is refused, and every use is named. "Save port types" writes `types.yaml` without needing an agent-type draft | `ProjectTypes.uses(ofPortType:project:)`, `AgentTypeEditor.swift` |
| LAB-2799 | Presentation follows the current block (it scrolls and zooms to it and to the blocks whose wires led there). This is on by default when the whole graph fits only below 60 %, and the header has a Follow toggle | `F9Batch4/PresentationViews.swift`, `WorkbenchModel.reveal(_:maxZoom:)`, `fitZoom` |
| LAB-2799 | A `read_by` name that matches no block is kept. The codec stores it on the store block (`_read_by_missing`), never in the file under that name, and writes it back into `read_by`. R0 reports it ("store X is read by Y, which is not a stage") on the store block, and the store inspector names it | `Graph/RecipeCodec.swift`, `Checks/ChecksC1toC12.swift` (R0 points store problems at the store), `FactoryDesigner.swift` (`StoreInspector`) |
| LAB-2799 | Raising a lane's data class on the contract board is checked against the recipes the lane routes to (C2), on the board. A raise that adds a C2 error is refused in C2's words and changes nothing | `Build/IntakeBoard.swift` (`setDataClass`, `routedRecipes`, `laneC2Problems`), `IntakeBuildViews.swift` (the hint line) |
| LAB-2799 | X1: a new lane routed to an existing recipe gets the one-click fix "Add <lane> to <recipe>'s use cases". It is listed first in X1's fixes everywhere and appears as a button in the lane's inspector on the board. A recipe may serve several use cases (`use_cases`). X1 accepts any of them, and C2 uses the strictest of their classes | `Trials/CrossPlaceChecks.swift` (`X1….addUseCase`), `Trials/CrossPlaceFacts.swift` (`useCases`, `serves`), `Checks/GraphFacts.swift` (`dataClass`), `IntakeBoard.recipeUseCaseFix`, `IntakeBuildModel.applyRecipeFix`, `IntakeBuildViews.swift` (`LaneInspector`) |
| LAB-2799 | Per-field data classes: a `fields:` block on intents (`intents.json`, `contract.json`) and agents (`agents/*.yaml`). C2 checks each field where one is declared. The loader refuses an unknown class, and the schemas list the key | `Checks/CheckContextModels.swift` (`DataFields`, `AgentFileRecord.fields`, `Intent.fields`, `IntakeModel.fieldClasses`), `ChecksC1toC12.swift` (C2 `fieldProblems`), `SystemProjectChecks.swift`, `schemas/agent.schema.json`, `schemas/intents.schema.json` |
| LAB-2799 | Judge archetype: still not offered. Lane C's `testNoJudgeArchetypeWhileTheJudgeHasNoRecordings` holds it, and it stays as written | — |
| Tests | `Tests/OneRoofCoreTests/LastExtrasTests.swift` (6), `Tests/OneRoofWorkbenchTests/LastExtrasViewTests.swift` (5); two lane C asserts updated for the board's C2 check (below) | |

## Choices made (no QA pause; each is a default the reviewer can flip)

1. **A task-local scope instead of global state (LAB-2798).** `PortTypeScope.current` is `@TaskLocal`, and `run { }` sets it
   for one call. That is how R0 and every `feeds` caller see the right project's types without threading a parameter
   through about 40 call sites. Outside a scope only the built-ins count, so a project's types never leak to another.
   `ProjectTypes.load` is now pure: it registers nothing.
2. **Widenings are declared per project type (`widens_to`)**, beside the built-in `verified → citations`. A widening must
   name another known port type (built-in or the project's), never itself.
3. **What "the canvas" means for LAB-2798.** Port glow while dragging, snapping, the editor's refusal and the wire
   inspector's "Type check passes / fails" all read the workbench's own scope (`model.portTypes`). The scope is set
   when the Designer opens the project (`CheckContext.load`) and again by `useProjectTypes`.
4. **No new R0 wire-type rule.** No standard check compares a declared output type with its input in a file, and adding
   one was out of scope (it could change Acme). The proof is therefore R0's "is a port type" rule plus the canvas's
   wiring, run in two projects interleaved in one process.
5. **Draw this repo calls no agent.** The button uses `ImportsOnlyDrafter`: the proposal is what the importers read, with
   ghosts kept. A paid builder crew is still run from Library › Templates…, with its own budget. Tests use
   `ScriptedDrafter`. The folder defaults to the project's repository (the nearest `.git` upward), and Choose… picks
   another. The button sits in the recipe's settings, never in the toolbar (lane B owns the toolbar). The scan runs on
   the main thread, limited to 2,000 files as before.
6. **Apply = `editor.replace` + Compare.** It is one undo step ("Draw this repo"), and Compare opens against "before Draw
   this repo". One ⌘Z gives the old recipe back.
7. **Port-type edits are staged like additions** and written by "Save port types" (or by saving an agent type). The
   in-use check reads the project's types (agent-type ports, other types' widenings), the form's unsaved ports, and
   every declared port (`{name, type}`) in `recipes/` and `agents/`. A rename of a type in use is refused just like a
   delete. Renaming references across files is left to a person.
8. **Follow threshold is 60 %**, the zoom below which wire chips hide. The view pads the current block and its
   predecessors by 80 pt and zooms at most to 100 %. The opening and closing cards show the whole graph.
9. **Unknown `read_by` names stay in the graph as a store-block property**, which the codec strips on encode and merges
   back into `read_by`. Bytes round-trip, and the YAML banner's "kept when the file is saved" is now true.
10. **The board refuses a class raise that adds a C2 error**, consistent with how it refuses C3/C16 errors (lane C's
    choice 10 refuses a lower approval limit for the same reason). Each routed recipe is checked at the stricter of
    its own class and the lane's. That way a recipe whose `use_case` is another lane is still checked for the data the
    lane sends it. This flips two lane C assertions: on Acme, `regulatory_dockets → confidential` is now refused (the
    matcher agent may see public data only), and so is `document_processing → restricted` (hosted readers). Both tests
    now assert the refusal.
11. **X1's new fix adds `use_cases: [...]` to the recipe**, through `ProjectFixes.apply` (in place: other keys, order and
    bytes kept). The recipe's `use_case` is untouched, so the lane it already served keeps matching. On the board the
    fix is applied at once, because it edits the Factory's file, not the board's staged intake files. A read-only
    example refuses it.
12. **Per-field file form (minimal):** `"fields": {"<name>": "<class>" | null}`. On an intent, it says the request
    carries these fields at these classes. On an agent, it says the agent is given these fields (a class here is the
    agent's own declaration). C2 per field covers a model block whose agent declares the field. Its class is the
    stricter of the agent's own and the strictest that any routed intent reaching this recipe gives it. An intent
    reaches a recipe when it names the recipe, when its use case names it, or (when neither names one) when the
    recipe's `use_case` is the intent's. A field problem is reported only when it is stricter than the recipe's class,
    because one no stricter is already covered by the per-recipe check. Nothing changes for a project without
    `fields:` (Acme: identical output).

## Proof

- **Tests:** `LastExtrasTests` (6) and `LastExtrasViewTests` (5) cover the following:
  - LAB-2798: two projects declare `summary` with different widenings and each resolves its own. R0, wiring,
    `canWire`, the loader and two Designers open at once are run interleaved, with a plain copy that knows nothing.
  - The port-type use finder.
  - Draw this repo: the core runs with the imports-only drafter, and the Designer runs with the scripted drafter
    (FAIL then PASS, one undo step, Compare open).
  - Port types: edit, delete, and refused delete or rename.
  - Presentation follow.
  - `read_by` names kept and shown.
  - X1's one-click fix (the file keeps its other bytes; C2 takes the strictest class).
  - The board: a C2-refused raise and the X1 button.
  - C2 per field (two field problems on Acme's interpreter, and nothing on the other recipes).
- **Full package and suite:** see "Full package and suite" below.
- **Acme:** `oneroof-trials run --project references/acme-2015 --mode mock` gives **45/45 · 0 failed · 0 changed · 0 skipped**.
- **`oneroof-check references/acme-2015`:** `clean, 0 warning(s) · checks R0–C17`.

### Snapshots (gitignored, `app/build/test-artifacts/last-extras/`, light and dark)

| File | Shows |
|---|---|
| `lastx-draw-repo-proposal-*` | the recipe's settings with the Draw this repo box after a run: PASS after 2 rounds, the crew's log, what would change, Apply / Dismiss |
| `lastx-draw-repo-applied-*` | the Designer after Apply: the proposal on the canvas, Compare open against "before Draw this repo" |
| `lastx-port-delete-refused-*` | the type editor: summary and memo with Edit / Delete and their uses; the refusal naming agent type summariser |
| `lastx-port-edit-*` | editing summary: what it carries, "also feeds document" |
| `lastx-presentation-follow-*` | presentation following step 6 on the docket at a small viewport, Follow ✓ |
| `lastx-board-x1-fix-*` | the rate_cases lane's inspector: the X1 note and "Add rate_cases to docket-change-to-action's use cases" |
| `lastx-board-c2-refused-*` | the board after the refused raise of regulatory_dockets, with C2's words under the board |

Text artifacts: `lastx-c2-per-field.txt`, `lastx-draw-repo-designer.txt`, `lastx-draw-repo-imports-only.txt`.

## Open issues

- **No wire-type rule in R0** (choice 4). If declared output → input types should be checked in files, that is a new
  check, and Acme should be measured first.
- **Draw this repo scans on the main thread** (up to 2,000 files). A large repository can pause the Designer for a
  moment. Moving the scan off the main actor needs a Sendable drafter.
- **Per-field classes, what remains:**
  - Fields are not traced along wires. A field reaches a block because its agent declares it, not because a port
    carries it.
  - The canvas draws no per-field zones.
  - The board and the agent builder do not edit `fields:` yet (hand-edit the files).
  - The data boundary map is the place for per-wire zones.
- **Port-type rename does not rewrite references.** Renaming is refused while a type is in use.
- **The type editor's dark theme** has low-contrast headings ("Edit …", "Preview", "Your types", the row title).
  These come from batch 4 and are visible in `lastx-port-delete-refused-dark`. Not changed here.
- **The board's X1 button writes the recipe at once** (choice 11). Board undo does not undo it.
- **The app was not launched** (lane rule). The Choose… folder picker (`NSOpenPanel`) is covered by the build only.
- **Not landed.** Linear and Slack were left to the coordinating session.

## Full package and suite

Rebased onto live 4e6aca5b (V2 leftovers) before the runs; the rebase had no conflicts.

- **Build:** `swift build --build-tests` with the app target, under the shared swift-build lock. It used `app/Vendor`
  symlinked to the main checkout's GhosttyKit and RoofVT, and `--manifest-cache none`. Result: **Build complete**.
- **`swift test` (full):** **2,409 tests, 3 skipped** (the existing env-gated skips). The only failure in that run was
  the presentation test at a 900 pt viewport, where the docket still fits at 65 % and does not follow. The test now
  uses 720 × 440, and the header's buttons stay on one line. After that fix, `LastExtras` + `F9Batch4ViewTests` ran
  **15 tests, 0 failures**.
- This lane adds 11 tests: LastExtrasTests 6 and LastExtrasViewTests 5. It updates 2 lane C assertions (choice 10).
- **Acme:** 45/45 · 0 failed · 0 changed · 0 skipped (mock).
- **`oneroof-check references/acme-2015`:** clean, 0 warnings.

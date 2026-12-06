# V2 F1 · Canvas, part 1: notes for review

**Status:** built in worktree `lab-oneroof-studio-v2-f1-canvas` (branch `wt/lab-oneroof-studio/v2-f1-canvas`, not landed) ·
**Date:** 2026-12-04 · **Workstream:** LAB-ONEROOF-STUDIO · **Issues:** LAB-2592 CanvasHost, LAB-2593 BlockView,
LAB-2594 wires layer + hit testing, LAB-2595 port wiring, LAB-2596 palette drops, LAB-2598 Tidy layout,
LAB-2600 accessibility basics, LAB-2602 perf gate

> **One line:** the workbench draws Acme 2015's docket recipe with the V2 shape language, pans, zooms, wires typed ports,
> takes palette drops on the canvas and on wires, tidies deterministically, and sends every edit through one undo
> stack. It is reachable only from a gated developer menu item; the Factory's Build mode takes it over at F3.

## What was built

| File | What |
|---|---|
| `app/Sources/OneRoofCore/Graph/CanvasGeometry.swift` | Block sizes by kind, port anchors (inputs left, outputs right; mirrored in a return row), wire cubics from port normals, route hints (forward / down / rev / up / back), a detour under the row for a wire that would cross a block, `WireIndex` (64 pt uniform grid over 20 segments a wire), `CanvasScene` (everything the canvas draws, built once per edit), culling, nearest compatible input |
| `app/Sources/OneRoofCore/Graph/TidyLayout.swift` | `GraphOrder.topological` (reading order) and `TidyLayout`: cycle breaking, longest-path layers, 4 barycenter sweeps, serpentine fold every `foldAt` layers (default 5), components stacked, frames round their members with nesting padding, `.all` / `.unplaced` scope |
| `app/Sources/OneRoofCore/Graph/GraphEditor.swift` | `GraphEditor`: every edit (move, nudge, add, remove, connect, remove wire, insert into wire, tidy) with type checks and one `UndoManager` (snapshot undo, named actions, undo depth); `BlockTemplate` and the recipe palette; `GraphSpeech` (VoiceOver sentences); `BlockKind.spoken` / `.glyph`; `Condition.chip` |
| `app/Sources/OneRoofCore/Graph/ShapeTokens.swift` | Shape-language colours as `ThemeTokens` (light from § 5.1, dark derived), state rings, wire, port, badge, frame and run-bar colours |
| `app/Sources/OneRoofWorkbench/` (new library target) | `WorkbenchModel` (`@Observable`), `WorkbenchView` (palette 232 · toolbar + canvas + help line · inspector 300 · run bar), `WorkbenchCanvas` (grid Canvas, one wires + frames Canvas, block views culled with LOD, chips, frame labels, live wire Canvas), `CanvasHost` (scroll pan, ⌘-scroll and pinch zoom through an `NSEvent` local monitor), `BlockView` / `BlockFace` / `BlockShape` / `PortView`, `BlockTemplateDrag` (`Transferable`, `CodableRepresentation`), `WorkbenchPreview.acmeDocket` |
| `app/Sources/OneRoof/UI/Workbench/WorkbenchPreviewWindow.swift` | The gated debug entry (below) |
| `app/Resources/Info.plist` | Exported UTType `io.github.gaurav8936.oneroof.block-template` for palette drags |
| Tests | `TidyLayoutTests` (7), `WireHitTests` (5), `GraphEditUndoTests` (5), `CanvasPerfTests` (1), `CanvasFixtures` in OneRoofCoreTests; `WorkbenchSnapshotTests` (6) in the new `OneRoofWorkbenchTests` |

## How to see it (developers only)

`ONEROOF_DEV_WORKBENCH=1` in the environment, or `defaults write io.github.gaurav8936.oneroof dev.workbenchPreview -bool YES`,
adds **Window › Workbench Preview (F1)**. It loads `references/acme-2015/recipes/docket-change-to-action.yaml` from the
app bundle (or `ONEROOF_REFERENCE_DIR`) through `RecipeCodec`, places it with Tidy and fits it. Nothing is saved.
Without the flag there is no menu item and no code path runs.

## Perf numbers (debug build, machine under load, swap ~92 %)

Synthetic graph: 200 blocks, 300 wires (10 send-backs, every fifth conditional), 12 frames; 6,000 indexed segments.

| Measure | Number | Relaxed budget |
|---|---|---|
| Tidy layout, median of 5 | 7.7 ms | 1,000 ms |
| Scene build (all wire curves + anchors + frames + spatial index), median of 10 | 31 ms | 250 ms |
| Wire hit-test, average of 10,000 random probes | 1.8 µs | 1 ms |
| Move commit (editor + undo registration) + scene rebuild, median / max of 60 | 34 ms / 63 ms | 250 ms |
| 60 undos | 4 ms total | — |
| Full offscreen render of the 200-block canvas at 100 % (ImageRenderer, 1600 × 1000), median of 5 | 337 ms (336–378) | 5,000 ms |

Reading: hit-testing and layout are far inside § 16. A scene rebuild happens once per committed edit, not per frame:
during a drag only the dragged block's offset and the wires Canvas change. The full offscreen render is an upper bound
that rebuilds 200 views and their accessibility from nothing, not a frame time; the 60 fps on M1 proof needs an
on-screen signpost measurement in the running app (part 2, owner machine idle). Numbers are written to
`app/build/test-artifacts/canvas/canvas-perf.json` and `app/build/test-artifacts/workbench/render-perf.json` on every
run. A release build should be several times faster on the model numbers; it was not built here (memory).

## Snapshots

`app/build/test-artifacts/workbench/` (gitignored, regenerated by `swift test --filter OneRoofWorkbenchTests`):
`docket-canvas-{25,100,200}-{light,dark}.png`, `workbench-{light,dark}.png` (1440 × 900, `guard → mapper` wire selected),
`shape-language-{light,dark}.png` (9 kinds, the ghost, 5 states, MOCK / REAL badges, token pills),
`synthetic-200-fit-light.png`. Light is Daylight, dark is Midnight; Graphite is not rendered yet.

## Deviations

1. **A library target, `OneRoofWorkbench`, not `Sources/OneRoof/UI/Workbench/`** (§ 16 says `OneRoofApp/Workbench/`; app
   rule § 3 says new views go in `Sources/OneRoof/UI/`). The test target cannot import the app executable without the
   Ghostty build, and CI builds without it; as a library the workbench builds and is snapshot-tested in CI. The cost:
   it cannot use the app's internal helpers, so it repeats two of them internally (`RGB.color`, a `wbFont` for `.ui`)
   and does not use `RoofButton`, `StudioCard` or `V2SearchPalette`. Only the gated preview window lives in the app.
2. **Pure canvas logic is in OneRoofCore** (geometry, Tidy, wire index, editor, undo, speech, tokens), so the tests in
   the brief run without SwiftUI. Points are `CanvasPoint` / `CanvasRect` (Double), not `CGPoint`.
3. **Undo is owned by the editor** (`UndoManager` per workbench, `groupsByEvent = false`, one group per edit), not the
   window's. The run bar has Undo / Redo buttons with ⌘Z / ⇧⌘Z; wiring the app's Edit menu to this manager is part 2.
4. **Tidy has no dummy nodes and no Brandes–Köpf**: layers are rows of a fixed column grid, so blocks never overlap.
   A wire that would run through a block dips under the row instead (the docket's `checker → router` skip). Separate
   components (a gate nothing reaches, the finish line) are laid out below the recipe. Fold is serpentine every
   `foldAt` layers (5 as § 16 says; the gap analysis suggests about 10, it is an option).
5. **Port placement:** all of a block's typed ports are spread down its edge (the screens draw one dot a side). A block
   in a return row faces backwards (inputs right, outputs left), derived from geometry, not stored.
6. **Glyphs** `{} ◆ ✦ ◇ ▤ ⇥ ▶` are from design § 5.1; app rule § 9's glyph list is older. The V2 packet wins on look.
7. **Frames are drawn, not editable:** frame rectangles come from Tidy (or the sidecar); dragging a block does not yet
   change membership or warn on drag-out. The budget frame is drawn outside the pattern frame when both hold the same
   blocks.
8. **Accessibility:** identifiers = F0 ids for blocks, wires and frames; labels and In/Out custom content; sort
   priority follows topological order (blocks, then wires, then frames); culled blocks stay as proxies; rotors Steps and
   Gates; actions (select, move, delete). Focus, key presses and drop targets are applied only when interactive
   (ImageRenderer cannot draw their platform views). Not yet: Problems rotor, announcements (need F2 checks), the
   XCUITest reading-order walk (needs an app launch).
9. **`condition chips` are views; the condition text uses `Condition.chip`.** `checker → router`'s `equals: true`
   reads `escalate = true` (F0 keeps the boolean).

## What remains for F1 part 2

- ⌘K add-a-block (reuse `V2SearchPalette`), `⌥→` / `⌥↓` keyboard wiring, release on empty canvas → filtered palette.
- Drops on slots and Finder URL drops (`.onnx` / `.gguf`); frames membership by drag, drag-out warning, zone frames.
- Marquee and multi-select; zoom to selection; Graph | YAML toggle with the single undo stack (`allowsUndo = false`).
- Edit menu Undo / Redo bound to the workbench's manager; action names in the menu.
- Accessibility: Problems and Wires rotors, announcements, XCUITest reading order = topological order, Accessibility
  Inspector audit; Graphite theme snapshots and contrast tests for the shape tokens.
- Perf: on-screen `os_signpost` frame times for pan and drag at 200 / 300 on an idle M1, a release-build run of
  `CanvasPerfTests`, and the numbers fed to `StudioPerf`.
- Fine-grained observation (per-block observable state) if the on-screen numbers need it.

---

# Part 2: notes for review

**Status:** built in worktree `lab-oneroof-studio-v2-f1-canvas-p2` (branch `wt/lab-oneroof-studio/v2-f1-canvas-p2`, not
landed) · **Date:** 2026-12-04 · **Issues:** LAB-2519 (remainder), LAB-2597, LAB-2599, LAB-2600, LAB-2601, LAB-2602,
LAB-2590, LAB-2652

> **One line:** the workbench now adds blocks from the keyboard (⌘K, ⌥→ / ⌥↓, a filtered palette when a wire is
> released on empty canvas), takes drops on slots and Finder model files, keeps frame membership by drag (with the
> pattern warning) and draws zone frames, selects with a marquee and ⇧-click, zooms to the selection, toggles Graph |
> YAML on one undo stack bound to the Edit menu, reads in topological order with Wires and Problems rotors and
> announcements, writes the layout / view-state / notes sidecars, shows a minimap over 30 blocks and bars below 30 %.

## What was built

| File | What |
|---|---|
| `OneRoofCore/Graph/CanvasEditing.swift` (new) | `moveBlocks` (frames follow members; a block whose centre leaves a frame leaves it, one that lands in a frame joins it; a frame whose members all move moves with them), `FrameMembership` (changes, fitted rects, the warning sentence), `add(_:at:wiredFrom:)` and `add(_:after:)` (add + wire = ONE undo step), `connectBlocks`, `fill(slot:with:)`, `plugIn(file:on:at:relativeTo:)`, `addFrame` / `removeFrame` (zone, lane), `replace(with:)` (the YAML edit), `DataClass`, `CanvasNavigation` (neighbour, marquee hit, bounds, fit), `CanvasDetail` (LOD), `MinimapGeometry`, `BlockSearch` (⌘K), `CanvasProblem` + `CanvasProblemSource` / `NoProblems` / `FixedProblems` |
| `OneRoofCore/Graph/CanvasSidecars.swift` (new) | `CommittedLayout` + `CanvasSidecars` (layout.json, notes.json), `CanvasViewState` / `ProjectViewState` / `ViewStateStore` (`.oneroof/view.json`) |
| `OneRoofCore/Graph/Graph.swift` | one additive line: `FrameKind.zone` |
| `OneRoofCore/Graph/GraphEditor.swift` | undo depth counted in `restore()` (so Edit-menu undo keeps the run bar right); `move` / `nudge` route through `moveBlocks` and return the membership changes |
| `OneRoofCore/Graph/ShapeTokens.swift` | zone colours per data class, marquee, minimap and problem-dot tokens |
| `OneRoofWorkbench/WorkbenchModel.swift` | multi-select (`.blocks`), marquee, ⌘K state and commit, ⌥ wiring, slot / wire / canvas / Finder drops, frame messages, zones, Graph | YAML (draft, base, apply, errors, banner), problems + `announce`, `selectNextProblem`, zoom to selection, minimap pan, view state, `saveSidecars`, `WorkbenchModel.open(recipe:)`, `WorkbenchUndoBridge` |
| `OneRoofWorkbench/WorkbenchPart2Views.swift` (new) | `CanvasDrops`, `MinimapView`, `BlockSearchPanel`, `YAMLView` + `YAMLTextView` (NSTextView, `allowsUndo = false`), `WorkbenchShortcuts`, the Wires and Problems rotors |
| `OneRoofWorkbench/WorkbenchCanvas.swift`, `BlockView.swift`, `WorkbenchView.swift` | marquee gesture and layer, bars at < 30 %, zone frames, red chips always, `A11yTail` (wires and frames after the blocks), blocks in reading order, ⇧-click, multi-drag, release-on-empty, PLUG-IN badge and note dot, toolbar Frame ▾ / Selection / Graph | YAML, run bar problem count, inspector for many blocks, zones, notes, problems |
| `OneRoof/UI/Workbench/WorkbenchPreviewWindow.swift` | the window's delegate is a `WorkbenchUndoBridge`, so Edit › Undo / Redo act on the canvas ("Undo Move guard") |
| Tests | `CanvasEditingTests` (14), `CanvasSidecarsTests` (4), `LayoutSpikeTests` (1) in OneRoofCoreTests; `WorkbenchPart2Tests` (14) in OneRoofWorkbenchTests |

## Choices made (no QA pause; each is a default the reviewer can flip)

1. **⌘K is a workbench panel, not `V2SearchPalette`.** The library cannot import the app (deviation 1 of part 1), and
   `V2SearchPalette` is bound to `AppModel` and `PaletteItem`. `BlockSearchPanel` copies its look (field, rows, ↑↓ ↩
   esc, footer). Matching is a subsequence score with a bonus at word starts (`BlockSearch.score`).
2. **Window shortcuts are hidden key-equivalent buttons** (`WorkbenchShortcuts`): the key window is asked before the
   main menu, so ⌘K adds a block in the workbench instead of opening the app's Search. ⌘K, ⌘', ⌥⌘0, ⌘A and ⌥→ / ⌥↓
   exist only in Graph mode, so the YAML text view keeps ⌥-arrow word moves.
3. **⌥→ / ⌥↓** wire the selected block to the nearest block to the right (score dx + 2|dy|) or below (dy + 2|dx|)
   through the first output → input pair that type-checks and is not already wired, then **select the target**, so
   repeated presses wire down a recipe.
4. **⌘K places:** with a block selected, after it (one column right, moved down until it overlaps nothing), wired
   when a port fits, unwired otherwise; with a wire selected, inserted into it (filtered to blocks that fit both
   ends); with a ghost selected, filling the slot; with nothing selected, in the middle of the view.
5. **Release on empty canvas** (more than 24 pt from the port, not over a block) opens the search filtered to blocks
   with an input the port feeds; the choice lands at the release point, wired, as one undo step.
6. **Slots are ghosts.** A palette drop (or ⌘K) on a ghost replaces it: same place, frames and wires; refused with a
   message when a wire into or out of the slot finds no port of its type. SwiftUI's drop gives no template during
   the drag, so compatible slots are **not highlighted while dragging** (open issue).
7. **Finder model files:** `.onnx` → small trained model, `.gguf` → language model. Dropped on a model block (small,
   LM, agent) it becomes that block's local-file plug-in: `tag = .plugIn` (PLUG-IN badge), `properties.model_file`
   (relative to the project when inside it), the role's `model` = the file's stem. Elsewhere it adds a new model
   block. Other files and non-model blocks are refused with a message. No fixtures run and no progress ring yet (F4).
8. **Frame membership by drag:** decided by the block's centre against the frame as drawn before the move. Frames
   then refit round their members (Tidy's padding), so `layout.frames` is always fitted; a frame left empty keeps its
   last rectangle. A palette drop inside frames joins them. Leaving a **pattern** frame is the warning (amber line
   under the canvas, announced, ⌘Z restores); leaving a budget, lane or zone is a plain message. Not a confirm dialog:
   undo is one keystroke.
9. **Zones:** `FrameKind.zone` with `properties.class` ∈ public / synthetic / confidential / restricted, made from the
   selection (Frame ▾ menu). Drawn with a dash-dot edge and a tint per class; ids `zone:<class>`, `-2` … Zones and
   lanes are **canvas frames**: the recipe format has no place for them yet (F0a / F11), so they live in the layout
   sidecar under `canvas_frames` and are merged back on open; the YAML replace carries them over.
10. **Multi-select:** `WorkbenchSelection.blocks(Set)`; ⇧-click toggles; marquee = drag on empty canvas (pan stays on
    two-finger scroll), ⇧ adds; dragging any selected block moves them all as one undo step; arrows, Delete and Frame ▾
    act on all. ⌘A selects every block.
11. **Zoom to selection** is ⌥⌘0 and a toolbar button, up to 150 %; ⌘' (next problem) uses it only when the problem is
    off screen.
12. **Graph | YAML:** the YAML view shows `codec.file(from: graph, preserving: original)`. Edits apply on ⌘↩, the Apply
    button, or switching back to Graph; one apply = one undo step named "Edit YAML" (`GraphEditor.replace`): stable ids
    keep their positions, new blocks are placed by Tidy (unplaced scope), frames refit, the change animates
    (Reduce Motion honoured). The text view has `allowsUndo = false`; ⌘Z in YAML first drops an unapplied edit, then
    undoes the shared stack, and the text follows the graph. A file that does not read changes nothing, keeps the YAML
    view open and shows the error; unmodelled keys show the § 13.3 rule 4 banner. The recipe files are JSON (D69), so
    the "YAML" view shows JSON today.
13. **Edit menu:** `WorkbenchUndoBridge` is the window's delegate and returns the editor's `UndoManager`, so the app's
    existing `undo:` / `redo:` items reach the canvas and NSWindow titles them ("Undo Move guard"). No menu code
    changed.
14. **Problems:** `CanvasProblemSource` until F2 (`NoProblems` by default: nothing is invented). Problems ring blocks
    red, turn wires red with a chip, show as minimap dots, colour the run bar (dark red errors, amber warnings), are
    cycled by ⌘' or a click on the count, and **new ones are announced**. Names are `CanvasProblem` so F2's `Problem`
    does not clash.
15. **Accessibility order.** The hosted tree walk showed that **sort priority does not order the exposed tree**: part
    1 read wires, then frames, then blocks. Fixed by view order: blocks are one `ForEach` in topological order
    (shown views and off-screen proxies interleaved), then `A11yTail` exposes wires and frames; the wires Canvas and
    frame labels are hidden in place. Rotors: Steps, Gates, **Wires**, **Problems**. Announcements go through
    `NSAccessibility.post(.announcementRequested)` and are kept in `model.announcements` for tests.
16. **Reading-order test without an app launch:** `testAccessibilityTreeReadingOrderIsTopological` hosts the canvas in
    an offscreen borderless window, sets `AXEnhancedUserInterface` on the test process's NSApplication (SwiftUI
    builds its tree only when an assistive client appears) and walks `accessibilityChildren` by selector: 22 of 22
    ids in the expected order. It skips (does not fail) if a macOS exposes no tree that way.
17. **Sidecars (D67, LAB-2590):** `<name>.layout.json` = version, positions, frames, ghosts, `canvas_frames`, sorted
    keys, final newline, **no zoom or collapsed**. `.oneroof/view.json` = per definition path: zoom, scroll (graph
    point at the view's top-left), collapsed, selection; the folder gets its own `.gitignore` of `*`, so it is ignored
    whatever the repo's ignore file says. `<name>.notes.json` (D64) = note per block id, removed when empty; notes
    show as a dot on the block and in the inspector (editing notes in the UI is not built). `RecipeCodec.save` still
    writes the old sidecar shape (with zoom); F3's save should call `CanvasSidecars` (open issue, F0a's file).
18. **Minimap** over 30 blocks (`> 30`), 184 × 120 bottom right: blocks as bars in their kind's colour, frames, zones,
    the viewport box, problem dots; click or drag centres the view there. **LOD:** ≥ 50 % full; 30–50 % label only
    (no sub-line, no ports); < 30 % bars and frames only, drawn in the wires Canvas (no block views; accessibility
    proxies stay; a click on a bar selects it); chips hide below 60 % except red ones.
19. **Fold (D61) unchanged:** Tidy still folds every 5 layers. D61's "two rows up to about 10 blocks, then frames
    collapse" needs collapsible frames (not built), so it is left for F3 with the decision recorded here.
20. **Graphite:** one Graphite snapshot of the whole workbench was added; contrast tests for shape tokens are still
    open.

## Spike LAB-2599: elk-swift vs Tidy (research only, no dependency added)

Harness: `elk-spike/Package.swift.txt` + `elk-spike/main.swift.txt` (beside this file; built in the scratchpad against
elk-swift 1.0.2, ELK Layered, direction RIGHT, ports FIXED_ORDER inputs WEST / outputs EAST, splines, node spacing
44, layer spacing 56). `LayoutSpikeTests` exports the 11 fixtures and Tidy's numbers to
`app/build/test-artifacts/canvas/spike/`. Crossings = pairs of straight port-to-port segments that properly cross
(Tidy's anchors as drawn, including return-row flips; ELK's port positions). Area = the blocks' bounding box.

| Fixture | Blocks / wires | Crossings Tidy | Crossings ELK | Area Tidy (k pt², w × h) | Area ELK (k pt², w × h) | ELK ms |
|---|---|---|---|---|---|---|
| docket-change-to-action | 11 / 9 | 1 | 0 | 435 (1022 × 426) | 276 (1616 × 170) | 5 |
| document-to-record | 8 / 6 | 0 | 0 | 305 (1022 × 298) | 164 (1002 × 163) | 2 |
| obligation-lookup | 5 / 2 | 0 | 0 | 107 (358 × 298) | 80 (358 × 223) | 1 |
| two-answers-judge | 5 / 5 | 0 | 0 | 129 (798 × 162) | 127 (794 × 160) | 1 |
| maker-checker | 4 / 4 | 0 | 0 | 46 (798 × 58) | 65 (378 × 172) | 1 |
| plan-build-test | 6 / 6 | 0 | 1 | 182 (1024 × 178) | 129 (804 × 160) | 1 |
| fan-out-merge | 6 / 7 | 0 | 0 | 214 (806 × 266) | 211 (804 × 262) | 1 |
| fix-until-pass | 3 / 3 | 0 | 0 | 34 (582 × 58) | 59 (368 × 160) | 1 |
| synthetic-30 | 30 / 45 | 20 | 43 | 682 (1024 × 666) | 1340 (2507 × 534) | 26 |
| synthetic-60 | 60 / 90 | 25 | 48 | 1436 (1024 × 1402) | 5151 (6793 × 758) | 36 |
| synthetic-200 | 200 / 300 | 44 | 76 | 4934 (1024 × 4818) | 39624 (30083 × 1317) | 130 |

Tidy takes 0.1–9 ms on the same fixtures (debug). **Recommendation: reject elk-swift; keep Tidy.** ELK wins on the
docket (0 crossings to 1, a lower box) and is equal on the small recipe types; Tidy wins on every larger graph
(half the crossings, a fraction of the area) because it folds and ELK draws one long row (ELK has no serpentine fold;
wrapping options were not tried). ELK would also add ~400 EPL-2.0 files against the no-new-dependencies rule. One
idea worth taking from ELK: the docket's one crossing is the `checker → router` skip; a barycenter tweak for skip
edges in the first band could remove it (open issue, small).

## Perf (LAB-2602): release build, machine under load (swap ~95 %)

`swift test -c release -Xswiftc -enable-testing` (inside the shared lock), synthetic 200 blocks / 300 wires / 12
frames / 6,000 indexed segments. Debug numbers from the same day for comparison.

| Measure | Release | Debug | Relaxed budget |
|---|---|---|---|
| Tidy layout, median of 5 | 1.8 ms | 7.4 ms | 1,000 ms |
| Scene build, median of 10 | 6.0 ms | 36 ms | 250 ms |
| Wire hit-test, average of 10,000 | 0.12 µs | 2.2 µs | 1 ms |
| Move commit (now frame-aware) + scene rebuild, median / max of 60 | 6.3 / 9.0 ms | 32 / 69 ms | 250 ms |
| 60 undos | 0.16 ms | 0.53 ms | — |
| Offscreen render of the 200-block canvas at 100 %, median of 5 (min–max) | 299 ms (281–719) | 382 ms (361–405) | 5,000 ms |

Reading: the model side is now well inside one 16 ms frame in release, including the frame-membership refit on every
move. The offscreen render is dominated by SwiftUI building 200 views and their accessibility from nothing (it is an
upper bound, not a frame time); at < 30 % no block views are built at all. The 60 fps proof still needs an on-screen
`os_signpost` run on an idle M1 (not done: no app launch in this lane).

## Proof

- Full package with the app target: `swift build --manifest-cache none` with `app/Vendor` symlinked to the main
  checkout's GhosttyKit and RoofVT: **Build complete** (269 s).
- `swift test` (OneRoofCore + OneRoofWorkbench, debug): **1,617 tests, 0 failures**, 3 skipped (existing env-gated
  skips). Part 2 adds 33 tests (CanvasEditing 14, CanvasSidecars 4, LayoutSpike 1, WorkbenchPart2 14).
- Part 1's 25 % docket snapshot now draws bars (LOD), so its "not blank" threshold is 3 colours there (was 8).
- Snapshots (gitignored, `app/build/test-artifacts/workbench/`): `part2-workbench-{light,dark,graphite}.png` (multi
  select, marquee, restricted zone, PLUG-IN, note dot, two problems, red run bar), `part2-search-{light,dark}.png`,
  `part2-yaml-{light,dark}.png`, `part2-lod-bars-25-{light,dark}.png` (minimap with viewport and a problem dot),
  `part2-lod-labels-40-{light,dark}.png`.

## Open issues (left after part 2)

- Compatible slots are not highlighted during a palette drag (SwiftUI's drop gives no payload until the drop).
- The recipe codec rebuilds the whole-recipe pattern / budget frames as "all stages" on load, so a block dragged out
  of them returns on reopen; only `groups:` membership reaches the file. Needs F0a (format v3) to store it.
- `RecipeCodec.save` writes the old sidecar shape (zoom inside); F3's save should use `CanvasSidecars` + `ViewStateStore`.
- Notes are read, written and shown, not editable in the UI.
- D61 two-row fold with collapsing frames; the docket's one crossing (skip edge); Graphite contrast tests.
- On-screen frame times (signposts) on an idle M1 and the numbers fed to `StudioPerf`.
- An Accessibility Inspector audit in the running app.

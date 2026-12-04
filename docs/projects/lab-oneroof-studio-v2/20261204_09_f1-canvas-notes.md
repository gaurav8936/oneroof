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

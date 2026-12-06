# Building the V2 node canvas in SwiftUI (macOS 14+ / 15)

**Date:** 2026-12-04 · **For:** One Roof studio V2 (`design-reference-v2.md` § 15–16) · **Target:** 200 blocks, 300 wires
at 60 fps on an M1; checks under 50 ms; every drag has a keyboard path; VoiceOver reads the graph.

The app's constraints, from `app/Package.swift`:

- `macOS(.v14)`, swift-tools 6.0, **Swift 5 language mode**.
- **No SwiftPM dependencies** other than the vendored Ghostty binaries. Third-party code is listed in
  `THIRD-PARTY-NOTICES.md`.
- The app uses AppKit freely.

---

## 1. Verdict

**Build our own editor, thin and on our own data model, and borrow ideas (MIT) from SwiftFlow and AudioKit Flow.**
Write the layered layout ourselves first; keep `elk-swift` as a measured fallback if frames, ports and layout get hard.

Why not adopt a library:

- **Our model is the product.** Typed ports, conditions from declared outputs, frames with rules, ghosts, tokens,
  checks, YAML round trip and the shape language are the product. Every library ships its own `Node`/`Edge` model, and
  we would spend the integration time mapping and fighting it.
- **Accessibility needs a view per block.** The best-known library (AudioKit Flow) draws everything in one `Canvas`
  ("faster than using a View for each Node"). A single `Canvas` has no per-node accessibility, focus or native drag,
  and D44 needs all three.
- **The view-based libraries are too young to depend on.** SwiftFlow (16 stars, v0.3.1) and NodeKit (7 stars, 1.0.0)
  are new, and SwiftFlow needs Swift 6.1 and iOS 17. They are worth reading, not worth depending on.
- **It is not big.** The canvas core is roughly 2,500–3,500 lines of Swift. That is less than `RecipeV2.swift` plus
  the emulator.

---

## 2. Open-source options, live-checked 2026-12-04

Checked with the GitHub API (`gh api repos/<repo>`, `releases/latest`, `tags`) and the repos' pages.

### Node editors

| Project | Link | Licence | Latest release / tag (date) | Last push | Stars | Rendering | Fit for V2 |
|---|---|---|---|---|---|---|---|
| **AudioKit Flow** | <https://github.com/AudioKit/Flow> | MIT | tag 1.0.4 (commit 2024-02-25) | 2024-04-24 | 399 | **one `Canvas`**, manual layout and hit-testing; macOS 12 / iOS 15 | Good reference for wire drawing, gesture state and text caching. **Adopt: no** (no per-node a11y, no frames or typed-port rules, inactive since April 2024). |
| **SwiftFlow** (ReactFlow-like) | <https://github.com/aaurelions/SwiftFlow> | MIT | v0.3.1 (2026-10-20) | 2026-10-20 | 16 | **view per node**; macOS 13 / iOS 17; Swift 6.1 | Closest in shape: handles, `isValidConnection`, minimap, undo on macOS, tree / force / grid layout, VoiceOver config. **Adopt: no** (young, 17 commits; its model replaces ours). **Read its minimap, selection-box and undo code.** |
| **NodeKit** | <https://github.com/itspolly/NodeKit> | MIT | 1.0.0 (2026-05-24) | 2026-05-24 | 7 | SwiftUI, iOS / macOS / visionOS | Too new and small to judge. **Adopt: no.** |
| **EasyNodeEditor** | <https://github.com/yukiny0811/easy-node-editor> | MIT | v0.3.0 (2022-11-22) | 2024-05-11 | 65 | SwiftUI, property-wrapper nodes | Alpha, inactive. **No.** |
| **Pegboard** (WWDC22 student) | <https://github.com/JustinFincher/WWDC2022-SwiftUINodeEditor> | **none declared** | — | 2022-04-25 | 255 | SwiftUI | No licence, so it can't be reused. **No.** |
| **Stitch** | <https://github.com/StitchDesign/Stitch> | **GPL-3.0** | 1.7.4 (2025-06-08) | 2025-10-31 | 409 | SwiftUI app (a prototyping VPL) | An app, not a library, and GPL is incompatible with One Roof's MIT. **Read for UX only; never copy code.** |
| Grape | <https://github.com/li3zhen1/Grape> | MIT | 1.1.0 (2025-01-17) | 2025-05-19 | 411 | SwiftUI force-directed graphs | Force-directed is the wrong layout for directed recipes (rows must read left to right). **No.** |
| SwiftNodes | <https://github.com/codeface-io/SwiftNodes> | MIT | 0.7.0 (2023-02-07) | 2026-07-21 | 33 | data structure only (SCC, condensation, transitive reduction) | We need about three of its algorithms; write them ourselves. **No.** |

### Layout engines

| Project | Link | Licence | Latest (date) | Last push | Notes |
|---|---|---|---|---|---|
| **elk-swift** | <https://github.com/lukilabs/elk-swift> | **EPL-2.0** | tag 1.0.2 (2026-04-20) | 2026-04-20 | Pure-Swift port of ELK **Layered**: compound graphs, ports, edge labels, clusters; macOS 12+. 12 stars. EPL-2.0 is weak copyleft at file level: it can ship inside an MIT app if its files stay EPL, carry the notice, and the source of those files is offered. **The best fallback** for frames-as-clusters and port-aware routing. |
| **dagre-swift** | <https://github.com/lukilabs/dagre-swift> | MIT | tag 0.1.0 | 2026-02-09 | 23 stars. Swift port of dagre (network simplex ranking, barycenter ordering). Young. Possible base for our own layered layout. |
| elkjs (reference) | <https://github.com/kieler/elkjs> | EPL-2.0 (API: NOASSERTION) | 0.12.2 (2026-11-25) | 2026-12-04 | JS. Runnable through JavaScriptCore if ever needed; not recommended (a JS runtime in the canvas path). |
| dagre (reference) | <https://github.com/dagrejs/dagre> | MIT | v2.0.0 (2025-11-23) | 2026-11-24 | The JS algorithm we would port from. |
| tuist/GraphViz | <https://github.com/tuist/GraphViz> | MIT | 0.4.2 (2024-10-21) | 2024-10-21 | Wrapper; needs the Graphviz C library. **No** (native dependency; layout we can't animate). |
| SwiftDocOrg/GraphViz | <https://github.com/SwiftDocOrg/GraphViz> | MIT | tag 0.4.1 | 2021-05-03 | **Archived.** No. |
| OGDF / adaptagrams (libavoid) | ogdf.net / github.com/mjwybrow/adaptagrams | GPL / LGPL | — | — | Licences don't fit. No. |

### Apple documentation (APIs relied on below)

| API | Page |
|---|---|
| `Canvas`, `GraphicsContext` | <https://developer.apple.com/documentation/swiftui/canvas> |
| Drag and drop with `Transferable` | <https://developer.apple.com/documentation/swiftui/adopting-drag-and-drop-using-swiftui> |
| `draggable(_:)` | <https://developer.apple.com/documentation/swiftui/view/draggable(_:)> |
| `dropDestination(for:action:isTargeted:)` | <https://developer.apple.com/documentation/swiftui/view/dropdestination(for:action:istargeted:)> |
| `accessibilityChildren(children:)` | <https://developer.apple.com/documentation/swiftui/view/accessibilitychildren(children:)> |
| `accessibilityRotor` | <https://developer.apple.com/documentation/swiftui/view/accessibilityrotor(_:entries:)> |
| `AXCustomContent` / `accessibilityCustomContent` | <https://developer.apple.com/documentation/accessibility/axcustomcontent> |
| `AccessibilityNotification.Announcement` | <https://developer.apple.com/documentation/accessibility/accessibilitynotification/announcement> |
| `@Observable` (Observation) | <https://developer.apple.com/documentation/observation> |
| `MagnifyGesture` | <https://developer.apple.com/documentation/swiftui/magnifygesture> |

The researcher's note to carry forward: `Transferable`'s `FileRepresentation` has known problems on macOS 13–14. Use
`CodableRepresentation` for blocks, and `URL` for Finder drops.

---

## 3. Architecture of the canvas

```
WorkbenchView (generic over WorkbenchModel)
├─ PaletteView                    .draggable(BlockTemplate)
├─ CanvasHost (NSViewRepresentable shell: scroll-wheel pan, pinch zoom, key events)
│   └─ ZStack, one transform T = scale · translate, applied to every layer
│       ├─ GridAndWiresLayer      one Canvas: dot grid, frames' fills, all wires, chips' leader lines
│       ├─ FrameLabelsLayer       views (frames need focus, labels, drag handles)
│       ├─ BlocksLayer            ForEach(visibleBlocks) { BlockView }   ← one view per block, culled
│       ├─ ChipsLayer             condition chips as small views (clickable, accessible)
│       ├─ LiveWireLayer          one Canvas for the wire being dragged + highlighted target ports
│       └─ OverlayLayer           Rehearse tokens, In-flight tokens, problem badges
├─ InspectorView
└─ RunBarView
```

### 3.1 `Canvas` vs view per node: use both

| Layer | Drawn as | Why |
|---|---|---|
| Grid, wires, frame fills | **one `Canvas`** | 300 cubic Béziers in a single `GraphicsContext` pass cost well under a millisecond. A view per wire would cost 300 layout nodes for nothing. |
| Blocks, ports, chips, frame labels | **views** | focus, keyboard, accessibility, hover, context menus, native drag, and per-block invalidation. |

The wires `Canvas` reads only `positions` and `wires`. Moving one block invalidates the wires `Canvas` and one
`BlockView`, never all 200.

### 3.2 State and invalidation (the 60 fps rule)

- Make the model `@Observable` (macOS 14; it works in Swift 5 mode with the 5.9+ compiler), with **fine-grained
  storage**:
  - `blocks: [BlockID: BlockState]`, where each `BlockState` is its own `@Observable` class, so a `BlockView` only
    tracks its own block;
  - `positions` is a separate observable dictionary;
  - `selection`, `problems` and `tokens` are separate properties.
- **During a drag, never write to the graph.** Keep `dragOffset` in `@GestureState` or a tiny observable. Commit the
  position once on `.onEnded`; that commit is also the moment the drag registers undo.
- **No `GeometryReader` per block.** Block sizes come from the kind (124–170 × 58 pt), so layout is arithmetic.
- **No shadows or blur on blocks** (expensive offscreen passes). Use the 3 pt rings V2 already specifies, and draw the
  "lit" glow once in the wires `Canvas` behind the block.
- **Cache text measurement** (Flow's `TextCache` idea) for chip widths.
- **Cull:** instantiate `BlockView`s only for blocks whose rect intersects the viewport plus a 200 pt margin.
  Off-screen blocks stay in the accessibility tree through `accessibilityChildren` on the host (§ 3.7), so culling
  never hides them from VoiceOver.
- **Level of detail:**
  - below 50 % zoom, blocks render label only (no sub-line, no ports);
  - below 30 %, frames and coloured bars only;
  - chips hide below 60 %, except red ones.
- Measure before tuning:
  - add an `os_signpost` interval around each edit → check → render;
  - add a `CanvasPerfTests` XCTest `measure` that builds a synthetic graph (200 blocks, 300 wires, 12 frames) and moves
    a block 60 times;
  - log the numbers to the existing `StudioPerf` file (V2Studio.swift), so the release perf gate can read them.

### 3.3 Zoom and pan

- **One transform.** `T = translate(pan) · scale(zoom)`, clamped 0.25–2.0. The `Canvas` layers use
  `ctx.concatenate(T)`; the view layers use `.scaleEffect(zoom, anchor: .topLeading).offset(pan)` on the shared ZStack.
  Every hit-test and drop converts screen → graph with `T⁻¹`.
- **Trackpad and mouse.** SwiftUI on macOS 14 has no scroll-wheel modifier for arbitrary views. Use a small
  `NSViewRepresentable` (`CanvasHost`) that overrides:
  - `scrollWheel(with:)` for two-finger pan, and ⌘-scroll for zoom around the cursor;
  - `magnify(with:)` for pinch.

  The app already handles NSEvents this way for terminals. `MagnifyGesture` works as a fallback;
  `SubagentTraceView.swift` uses the older `MagnificationGesture`.
- **Fit / 100 % / zoom to selection** animate `T` with `withAnimation(.snappy)`. Honour Reduce Motion: no animation.

### 3.4 Drag and drop

| Drag | Mechanism | Detail |
|---|---|---|
| Palette → canvas (new block) | `Transferable` `BlockTemplate` (Codable; custom `UTType` `com.oneroof.block-template` declared as exported in Info.plist) with `.draggable`; the canvas has `.dropDestination(for: BlockTemplate.self) { items, location in … }` | `location` is in the drop view's space → `T⁻¹` → graph point; snap to the 8 pt grid; register undo. |
| Palette → wire (insert) | same drop; on drop, find the nearest wire within 12 pt (§ 3.5) | Split the wire into two, keeping the condition on the upstream half; run checks (a type mismatch refuses the insert with a chip). |
| Palette → slot (fill) | each slot view has its own `.dropDestination(…, isTargeted:)` | Highlight compatible slots during the drag (the model knows the dragged template's kind). |
| Finder → slot (plug-in model file) | `.dropDestination(for: URL.self)` | `.onnx` / `.gguf` → local-file plug-in slot; fixtures run, with a progress ring on the block. |
| Move blocks on the canvas | `DragGesture(minimumDistance: 2)` on `BlockView`, **not** Transferable | Transferable drags have a drag image and no live updates; moves must be live and multi-select. |
| Port → port (wire) | `DragGesture` from a `PortView`; a live Bézier in `LiveWireLayer` | While dragging: compatible input ports (same `PortType` or a declared widening) grow to 24 pt and glow; incompatible ones dim; snap radius 20 pt; release on a compatible port → `Wire`; release on empty canvas → open the palette filtered to blocks with a compatible input, already wired (Blender / Unreal style). |
| Lanes (contract board) | the same block move, plus a lane membership test on drop | The app's `BoardView` lane drop (legacy `onDrop(of: [.text])`) shows the lane hit logic; port it to the move gesture. |

Replace the legacy `onDrag { NSItemProvider(...) }` pattern with `Transferable` only in new workbench code. Leave the
sessions and board code alone.

### 3.5 Hit-testing

- **Blocks, ports, chips:** they are views, so SwiftUI hit-tests them. Give ports
  `.contentShape(Circle().inset(by: -7))` (10 pt drawn, 24 pt target), as § 16 asks.
- **Wires** (drawn in `Canvas`, so not hit-testable by SwiftUI):
  - on every layout change, flatten each cubic into 16–24 line segments;
  - index the segments in a **uniform grid spatial hash** (64 pt cells);
  - a click or hover queries the cell and its eight neighbours and takes the nearest segment within `6 pt / zoom`.

  For 300 wires that is about 6,000 segments. Rebuilding takes under 1 ms, and queries are O(1).
- **Marquee selection:** test block rects against the marquee rect. Wires are selected when both ends are selected.
- **Frames:** a click inside a frame's empty area selects the frame; a click on its label drags it with its members.

### 3.6 Wires: drawing and routing

- Draw each wire as a cubic with control points from V2's four routing hints (forward, down, rev, up):
  - forward: `c1 = p0 + (dx·0.5, 0)`, `c2 = p1 − (dx·0.5, 0)`;
  - send-back (`rev`): dips under the row, with `dip` as in the canvas's `Graph` component.
- Draw the arrowhead and the "FAIL · round n of m" chip at the curve's midpoint (t = 0.5), with the chip as a view.
- Lit, selected and error states are stroke styles. Dashed for send-back and ghost: `StrokeStyle(dash: [5, 4])`.
- At 200 blocks, wires will cross. Layout (§ 4) minimises crossings. Edge bundling and orthogonal routing (libavoid)
  are **not** needed at this scale.

### 3.7 Accessibility

D44 says "VoiceOver reads a recipe as Step 4 of 9, matcher, small trained model, mock. In: pairs from shortlist. Out:
changes to guard."

**Blocks.** Each `BlockView` gets:

```swift
.accessibilityElement(children: .ignore)
.accessibilityLabel("Step \(i) of \(n), \(label), \(kindName)\(mock ? ", mock" : "")")
.accessibilityValue(problemSummary)                       // "1 problem: no exam"
.accessibilityCustomContent("In", inputsSentence)         // AXCustomContent: VO reads on demand (VO-⌘-/)
.accessibilityCustomContent("Out", outputsSentence)
.accessibilitySortPriority(Double(n - topoIndex))         // reading order = topological order, not screen order
.accessibilityAction(named: "Wire to next") { … }         // ⌥→ equivalent
.accessibilityAction(named: "Open inspector") { … }
.accessibilityIdentifier(block.id)                        // also the Harness hook
```

**Wires.** Wires live in a `Canvas`, so give the canvas host
`.accessibilityChildren { ForEach(wires) { Color.clear.accessibilityLabel("Wire from guard to mapper, when kind is
material, inserted or deleted") } }`. This also keeps culled blocks reachable: the host's children list every block in
topological order.

**Rotors.** `.accessibilityRotor("Problems")`, `("Steps")`, `("Gates")`, `("Wires")` on the canvas, so VoiceOver users
jump between problems the same way `⌘'` does.

**Announcements.** `AccessibilityNotification.Announcement("New problem: C5, a language model's value reaches a
write").post()` when a check fails after an edit. Throttle to one per edit.

**The rest:**

- **Never colour alone:** already in V2 (shape + glyph + ring + badge).
- **Full Keyboard Access:** every block is focusable (`.focusable()` + `@FocusState`). Arrows move the selection along
  wires, not by geometry: → goes to the next block, ↓ to the send-back target.
- **Reduce Motion:** the Rehearse path lights instantly.
- **Test:** add an XCUITest per workbench that walks the graph with the accessibility tree and asserts the reading
  order equals the topological order. The same test is the Harness's smoke.

### 3.8 Undo

The app has **no `UndoManager` use today**. Design it once in `OneRoofCore/Graph`:

- **Snapshot undo.** A `Graph` plus `Layout` for 200 blocks is a few tens of KB as a value type. Register the previous
  snapshot on each committed edit through `@Environment(\.undoManager)`, which is the window's `NSUndoManager`. This is
  simpler and safer than inverse operations. The Run bar's "14 steps of undo" reads `undoManager.levelsOfUndo` or keeps
  its own counter.
- **Coalescing:**
  - a drag registers once (on end);
  - a dial scrub registers once (on release);
  - typing in an inspector field registers on commit or blur;
  - use `beginUndoGrouping()` / `endUndoGrouping()` for "Tidy layout" and "Fix all".
- **Name every action.** `setActionName("Wire guard → mapper")` shows in the Edit menu, and becomes the history list
  later (extension E2).
- **One stack across Graph and YAML** (§ 13.3 rule 5):
  - turn off the text view's own undo (`NSTextView.allowsUndo = false` in the YAML view's `NSViewRepresentable`);
  - re-parse the YAML on a 400 ms pause;
  - register the parsed graph as one graph-level undo step.

  This avoids two competing undo stacks.
- **Undo never crosses files.** One `UndoManager` per open file: give each workbench tab its own manager, not the
  window's.

### 3.9 Checks off the main actor

§ 16 asks for a 30 ms debounce and checks off the main actor.

- Make `Graph` and `CheckContext` `Sendable` values. Run checks in a `Task.detached(priority: .userInitiated)` and
  publish `problems` on the main actor.
- Cancel the previous task on a new edit.
- At 200 blocks the checks are graph walks of O(V + E). Budget 5 ms; § 8 promises 50 ms.

---

## 4. Auto-layout ("Tidy", `⌘⇧L`)

V2 § 16 asks for "layered layout: longest path, two-row fold at 5 blocks, frames as clusters". Write a **deterministic
Sugiyama-style layout** in `OneRoofCore/Graph/TidyLayout.swift`:

1. **Break cycles.** Send-back wires are already marked (`isSendBack`). Reverse them for ranking; draw them as `rev`.
   Any other cycle is a check failure (C6) anyway.
2. **Assign layers.** Use longest path first: simple, deterministic and fine for recipes. Upgrade to network simplex
   (dagre's method, about 300 lines to port from dagre MIT) if layouts get too wide.
3. **Add dummy nodes** for wires spanning more than one layer, so they route around blocks.
4. **Order within layers.** Barycenter heuristic, 4–8 up/down sweeps, with ties broken by **stable block ID**. This
   makes the layout deterministic, which the Harness needs for screenshots.
5. **Assign coordinates.** A simple priority method or Brandes–Köpf. Make frames clusters: lay out each frame's members
   as a compound node, recursively, then place the frame's rectangle with 16 pt padding.
6. **Fold.** If a row is wider than the viewport, or has more than N blocks (V2: 5; recommendation: about 10, see
   gap-analysis § 4 Q1), fold the tail into a return row drawn right to left, and mark those wires `rev`.
7. **Positions in the sidecar win.** Tidy moves only blocks without a position, unless the user asks for "Tidy all".

**Size:** about 600–900 lines with tests. **Fallback:** if compound frames with ports produce poor results, run a spike
with **elk-swift** (EPL-2.0, ports and clusters native). Decide by comparing crossings and area on the 8 recipe types
and Acme 2015's 3 recipes. Record the licence in `THIRD-PARTY-NOTICES.md` if adopted.

**`TidyLayoutTests`:**

- same input → byte-identical positions;
- no block overlaps;
- every frame contains its members;
- crossings ≤ a recorded baseline per fixture.

---

## 5. What to reuse from the existing app

| Existing | Where | Reuse for |
|---|---|---|
| `RiverCanvas` (one `Canvas`, many marks, hover without a view per dot) | `UI/HomeFrontPageView.swift:394` | the pattern for `GridAndWiresLayer` |
| `Canvas` charts | `UI/Evals/EvalsRealHistory.swift:270` | the Evals bars-with-intervals strip under the golden set graph |
| `FlowRow: Layout` | `UI/V2/V2StudioPlaces.swift:570` | palette chips, type picker row, sample chips strip |
| `StageChain` | `UI/V2/V2RecipeEditor.swift` | Library card fallback, VoiceOver "ordered list" view, and the YAML-only banner view |
| `RoleChip`, `RoleLegend` | `UI/V2/V2StudioFrame.swift:443, 485` | seed of the shape-language legend (code / small / model / person colours already defined) |
| `StudioHeaderBar`, `DesigningPicker`, `RunningOnPicker`, `StudioTabSpec` | `UI/V2/V2StudioFrame.swift` | `HeaderV2`: add the Check / Build segmented control |
| `CapMap`, `CapabilityTag` | `UI/V2/V2StudioFrame.swift:311, 334` | Check mode stays; the capability overlay (E12) reuses the tags |
| `WorkInFlightBoard` | `UI/V2/V2StudioPlaces.swift:511` | the stage tiles above the In-flight overlay |
| `BoardView` lane drops | `UI/BoardView.swift:155–218` | lane membership logic for the Contract board |
| `V2SearchPalette` (`⌘K`, grouped results, ↑↓ ↩) | `UI/V2/V2SearchPalette.swift` | the `⌘K` add-a-block palette: same interaction, block templates as items |
| `StudioPerf` | `UI/V2/V2Studio.swift:64` | where canvas timings go for the perf gate |
| Theme tokens `t.*`, `.ui(size, weight, mono:)`, `RoofButton`, `StudioCard` | app-wide | all workbench chrome |
| `RecipeV2.problems`, `SystemProjectChecks.check*`, `PackageChecks`, `PromotionGate`, `StudioMetrics` (Wilson, ECE) | OneRoofCore | rewrap as `CanvasCheck`s (C1–C12) so the loader, CI and canvas share them, as § 15 asks |
| `TransitionEngine` | `OneRoofCore/RecipeV2.swift:447` | the emulator's graph executor for Rehearse (today system cases run in stage order in `Emulator/CaseRun.swift`) |
| `ProjectYAML`, `RecipeYAML` | OneRoofCore | readers only; a comment-preserving writer must be added, or keep JSON (gap-analysis § 0.1) |
| Emulator trace (`/emulator/trace/{case}`) | `Emulator/EmulatorServer.swift`, `CaseRun.swift` | Rehearse mapping: add `block_id` per step |
| `Slots.swift` (local-file / hosted / command) | `Emulator/Slots.swift` | drop-a-model-on-the-slot; the custom gate check as `command` |

**Not present, to add:** `UndoManager` wiring, `@Observable` models, `Transferable` types, an exported `UTType`, a
spatial index, layered layout, and a scroll-wheel / magnify host view for a free canvas.

---

## 6. Suggested build order for the canvas (F1 detail)

| Step | What | Proof |
|---|---|---|
| 1 | `Graph` model + `Layout` + snapshot undo, in OneRoofCore | unit tests; undo and redo round-trip 100 random edits |
| 2 | `CanvasHost` transform, pan and zoom, grid in a `Canvas` | 60 fps pan on an empty 4,000 × 3,000 canvas |
| 3 | `BlockView` (9 kinds, 5 states, 2 badges) + culling + LOD | snapshot tests light / dark at 25 / 100 / 200 % |
| 4 | Wires layer + spatial index + wire selection | `WireHitTests`; 300 wires redraw under 2 ms (signpost) |
| 5 | Port wiring gesture with type matching | `KeyboardWiringTests` + a UI test dragging port → port |
| 6 | Palette `Transferable` drops (canvas, wire, slot, Finder URL) | UI tests for each drop target |
| 7 | Frames (budget / pattern / lane / zone) + membership | frame tests; drag-out warning |
| 8 | Tidy layout | `TidyLayoutTests` (deterministic, no overlap) |
| 9 | Accessibility pass (labels, custom content, rotors, announcements, identifiers) | XCUITest reading-order test; Accessibility Inspector audit clean |
| 10 | Perf gate: 200 / 300 synthetic graph | `CanvasPerfTests` within budget on M1; numbers in the perf report |

import SwiftUI
import AppKit
import Observation
import OneRoofCore

// LAB-2592 · V2 F1 · The workbench's state (design reference V2 § 16 `WorkbenchModel`): the graph editor (every edit,
// one UndoManager), the computed scene, the selection, the view transform (screen = graph × zoom + pan), and the
// transient drag state, which never touches the graph until the gesture ends (research § 3.2).
// Part 2 adds: multi-select and the marquee, ⌘K block search, ⌥→ / ⌥↓ wiring, slot and Finder drops, frame
// membership messages, zones and lanes, the Graph | YAML toggle on the same undo stack, problems (fed by a protocol
// until F2), announcements, notes, and the layout / view-state sidecars.

public enum WorkbenchSelection: Equatable, Sendable {
    case none, block(BlockID), blocks(Set<BlockID>), wire(WireID), frame(FrameID)
    var block: BlockID? { if case .block(let b) = self { return b }; return nil }
    var wire: WireID? { if case .wire(let w) = self { return w }; return nil }
    /// Every selected block (one or many).
    public var blockIds: Set<BlockID> {
        switch self {
        case .block(let b): return [b]
        case .blocks(let s): return s
        default: return []
        }
    }
    /// One block → `.block`, several → `.blocks`, none → `.none`.
    public static func of(_ ids: Set<BlockID>) -> WorkbenchSelection {
        ids.isEmpty ? .none : ids.count == 1 ? .block(ids.first!) : .blocks(ids)
    }
}

public enum WorkbenchViewMode: String, Sendable { case graph, yaml }

/// A wire being dragged from an output port.
struct LiveWire: Equatable {
    var from: PortRef
    var type: PortType
    var start: CanvasPoint
    var normal: CanvasPoint
    var end: CanvasPoint
    var target: PortRef?
}

/// The ⌘K block search: where the chosen block goes, and what it must fit.
public struct BlockSearchState: Equatable {
    public enum Place: Equatable {
        /// After the selected block (wired), or in view when nothing is selected.
        case after(BlockID?)
        /// Into the selected wire.
        case wire(WireID)
        /// At the end of a wire released on empty canvas, wired from its port.
        case release(PortRef, GraphPoint)
        /// Into an empty slot (a ghost).
        case slot(BlockID)
    }
    public var place: Place
    public var filter: BlockSearch.Filter
    public var query = ""
    public var index = 0
}

@Observable
public final class WorkbenchModel: CanvasProblemsSource {
    @ObservationIgnored public let editor: GraphEditor
    public private(set) var graph: Graph
    public private(set) var layout: GraphLayout
    public private(set) var scene: CanvasScene
    public private(set) var speech: GraphSpeech
    /// Cached reading-order blocks (recomputed only when scene or speech changes, never per pan/zoom frame; LAB-3129).
    public private(set) var readingOrderBlocks: [CanvasScene.PlacedBlock] = []
    public private(set) var undoSteps = 0

    public var selection: WorkbenchSelection = .none
    /// State overlays per block (§ 5.2). Checks (F2) and Rehearse (F4) write these; selection is drawn on top.
    public var states: [BlockID: BlockState] = [:]
    /// Token pills per block (§ 5.2: a sample number in Rehearse, a case id in In flight).
    public var tokens: [BlockID: String] = [:]
    /// LAB-2756 · A heat level (0–3) per block: a lit block's ring and tint follow `ThemeTokens.heat` (Coverage).
    public var heat: [BlockID: Int] = [:]
    /// V2 F4: the Rehearse overlay while it is on, nil while designing (`Overlays/RehearseOverlayModel.swift`:
    /// `startRehearse(project:)`, `stopRehearse()`).
    public var rehearse: RehearseOverlayModel?
    /// Trials T3e: Save draft / Save as live with the hold (set for a recipe of a system project; nil keeps one Save).
    public var saveAsLive: SaveAsLiveModel?
    /// V2 F7: the In flight overlay while it is on (`Overlays/InFlightOverlayModel.swift`: `startInFlight(source:)`,
    /// `stopInFlight()`); the system map's data-boundary flows (drawn red); a double-click on a block (the system map
    /// opens the owning workbench).
    public var inFlight: InFlightOverlayModel?
    public var boundaryFlows: [ZoneBoundary.Flow] = []
    @ObservationIgnored public var onOpenBlock: ((BlockID) -> Void)?
    /// V2 F9 batch 1 (LAB-2649): a finished Factory run replayed through the Rehearse overlay (`Overlays/RunReplay.swift`).
    public var runReplay: RunReplayModel?
    /// V2 F9 batch 4 (LAB-2656): presentation mode, a read-only annotated walk through the graph.
    public var presenting: PresentationModel?
    /// LAB-2799: the Designer's "Draw this repo" run (`LastExtras/DrawRepoPanel.swift`), the folder picked for it, and
    /// the drafter (no agent by default; tests set a scripted one).
    public var drawn: DrawRepoRun?
    public var drawRepoPick: String?
    @ObservationIgnored public var drawRepoDrafter: DrawRepoDrafter = ImportsOnlyDrafter()
    /// LAB-2802 (polish): Draw this repo's scan while it runs off the main thread (files looked at so far), and the
    /// token its Cancel button sets. Nil when no scan runs.
    public var drawRepoScan: DrawRepoScan?
    /// LAB-2802 (polish): per-field zones drawn over the canvas (`Polish/FieldZones.swift`).
    public var showsFieldZones = false
    /// V2 F9 batch 1 (LAB-2633, LAB-2650): a drag ended; a build place whose file decides membership (a person into a
    /// role card, a file into a class zone) takes it and returns true, and the move itself is not made.
    @ObservationIgnored public var onBlocksDropped: (([BlockID: GraphPoint]) -> Bool)?
    /// V2 F9 batch 2 (LAB-2635): Delete on a build place whose file decides structure (a rollback wire that can't be
    /// deleted, a secret block, a zone); it takes the selection and returns true, and the editor does nothing.
    @ObservationIgnored public var onDeleteSelection: ((WorkbenchSelection) -> Bool)?
    /// V2 F9 batch 3 (LAB-2638): the capability overlay (each block lit with the blueprint capabilities it exercises,
    /// the legend in the canvas's corner) and the run bar's projected dollars a case and p50 (`Overlays/CapabilityOverlayViews.swift`).
    public var showsCapabilities = false
    /// The legend's coverage when a host sets the whole project's (the system map); nil = this canvas's own blocks.
    public var capabilityLegend: CapabilityCoverage?
    /// Builds `capabilityLegend` the first time the overlay is switched on (the system map's project pass reads files).
    @ObservationIgnored public var legendProvider: (() -> CapabilityCoverage)?
    public var projection: CostProjection?
    public var zoom: Double = 1
    public var pan: CGSize = .zero
    public var viewport: CGSize = CGSize(width: 900, height: 600)

    /// A block move in progress: graph-space offset per block.
    var dragOffset: [BlockID: CGSize] = [:]
    var liveWire: LiveWire?
    /// The marquee being dragged, in graph points.
    var marquee: CanvasRect?
    /// The last refusal or warning (a type mismatch, a block that does not fit, leaving a pattern), under the canvas.
    public var message: String?
    /// True when `message` is a warning (leaving a pattern frame) rather than a refusal.
    public var messageIsWarning = false

    // ⌘K
    public var search: BlockSearchState?

    // Graph | YAML (§ 13.3)
    public var viewMode: WorkbenchViewMode = .graph
    /// The text in the YAML view; applied to the graph by `applyYAML()` (⌘↩, or switching back to Graph).
    public var yamlDraft = ""
    /// The text last generated from the graph: the draft is "edited" while it differs.
    public private(set) var yamlBase = ""
    public var yamlError: String?
    @ObservationIgnored public var codec: GraphCodec = RecipeCodec()
    /// The file as read, so a save keeps what the graph does not change.
    @ObservationIgnored public var original: Data?
    /// Where the definition lives; nil for a preview that saves nothing.
    @ObservationIgnored public var definitionURL: URL?

    // Problems (F2): the canvas checks' problems (sorted, errors first), what the run bar, the badges and the Problems
    // rotor read (`CanvasProblemsSource`). Recomputed off the main actor 30 ms after each edit (WorkbenchChecks.swift).
    public internal(set) var problems: [CanvasProblem] = []
    /// The checks this workbench runs (`CanvasChecks.standard`; a test or preview may set `[FixedProblems(…)]`).
    @ObservationIgnored public var checks: [any CanvasCheck] = CanvasChecks.standard { didSet { checkNow(announce: false) } }
    /// What the checks read besides the graph (the project's registry, team, controls …).
    @ObservationIgnored public internal(set) var checkContext = CheckContext()
    /// LAB-2798: the port types this workbench's project declares (its own scope; edits and wire checks run in it).
    public var portTypes: PortTypeScope { checkContext.portTypes }
    @ObservationIgnored var checkTask: Task<Void, Never>?
    @ObservationIgnored var checkGeneration = 0
    /// Everything announced to VoiceOver, newest last (kept for tests and the help line; 20 at most).
    public private(set) var announcements: [String] = []

    /// Notes per block (D64, `*.notes.json`).
    public var notes: [BlockID: String] = [:] { didSet { if notes != oldValue { notesEdited = true } } }

    // V2 F3 · the Factory's Designer (FactoryDesigner.swift).
    /// The Designer: an editable inspector, the type strip, Save in the run bar. False for the F1 preview.
    public var designer = false
    /// The reference project opens read-only: Save is refused with the reason.
    public var readOnly = false
    /// Why it is read-only, when not the reference's reason (a built-in builder recipe, LAB-2683).
    public var readOnlyReason: String?
    /// Frames drawn collapsed (D61). Per person (`.oneroof/view.json`), never an undo step.
    public var collapsed: Set<FrameID> = [] { didSet { if collapsed != oldValue { rebuildScene() } } }
    /// How Tidy lays this graph out (the Designer folds by D61).
    @ObservationIgnored public var tidyOptions = TidyLayout.Options()
    /// The project the definition belongs to (evidence, registry, team); nil for a preview.
    @ObservationIgnored public var projectPath: String?
    /// The editor revision last saved (a fresh file is unsaved).
    public internal(set) var savedRevision = 0
    /// Notes changed since the last save (they live in a sidecar, not on the undo stack).
    public internal(set) var notesEdited = false

    /// V2 F9: Compare with… / History, Parts, ⇧⌘K project search (`WorkbenchVersions.swift`).
    @ObservationIgnored public let versions = WorkbenchVersions()

    public var title: String
    public var kindTag: String
    public var version: String
    public var savedTo: String
    /// The palette's sections; the Designer sets Appendix A's (`BlockTemplate.designerPalette`, LAB-2683).
    public var palette: [(section: String, items: [BlockTemplate])]

    public static let minZoom = 0.25, maxZoom = 2.0

    public init(graph: Graph, layout: GraphLayout = GraphLayout(), title: String = "untitled", kindTag: String = "SYSTEM CREW",
                version: String = "draft", savedTo: String = "not saved", palette: [(section: String, items: [BlockTemplate])] = BlockTemplate.recipePalette,
                undoManager: UndoManager? = nil) {
        // Blocks with no position are placed before the editor starts, so opening a file is not an undo step.
        var placed = layout.unplaced(in: graph).isEmpty ? layout : TidyLayout().layout(graph, existing: layout, scope: .unplaced)
        if graph.frames.contains(where: { placed.frames[$0.id] == nil }) { placed.frames = FrameMembership.fitted(graph, placed) }
        editor = GraphEditor(graph: graph, layout: placed, undoManager: undoManager)
        self.graph = graph; self.layout = placed
        let builtScene = CanvasScene.build(graph, placed)
        let builtSpeech = GraphSpeech(graph)
        scene = builtScene
        speech = builtSpeech
        readingOrderBlocks = Self.sortReadingOrder(builtScene.blocks, speech: builtSpeech)
        self.title = title; self.kindTag = kindTag; self.version = version; self.savedTo = savedTo; self.palette = palette
        editor.onChange = { [weak self] in self?.refresh() }
        problems = CanvasChecks.run(graph, checkContext, checks: checks)
    }

    /// The editor's undo stack: the window hands it to the Edit menu (`WorkbenchUndoBridge`).
    public var undoManager: UndoManager { editor.undoManager }

    private static func sortReadingOrder(_ blocks: [CanvasScene.PlacedBlock], speech: GraphSpeech) -> [CanvasScene.PlacedBlock] {
        blocks.sorted { a, b in
            let ia = speech.index(a.block.id) ?? Int.max, ib = speech.index(b.block.id) ?? Int.max
            return ia != ib ? ia < ib : a.block.id < b.block.id
        }
    }

    /// The scene from the graph as drawn: collapsed frames stand in for their members (D61).
    func rebuildScene() {
        let (g, l) = FrameCollapse.display(graph, layout, collapsed: collapsed)
        scene = CanvasScene.build(g, l)
        readingOrderBlocks = Self.sortReadingOrder(scene.blocks, speech: speech)
    }

    func refresh() {
        graph = editor.graph; layout = editor.layout
        speech = GraphSpeech(graph)
        rebuildScene()
        undoSteps = editor.undoDepth
        let live = Set((graph.blocks + graph.ghosts + layout.ghosts).map(\.id))
        switch selection {
        case .block(let b) where !live.contains(b): selection = .none
        case .blocks(let s): selection = .of(s.intersection(live))
        case .wire(let w) where graph.wire(w) == nil: selection = .none
        case .frame(let f) where graph.frame(f) == nil: selection = .none
        default: break
        }
        if viewMode == .yaml {
            // An undo or redo while the YAML view shows: the text follows the graph.
            let text = currentYAML()
            if yamlDraft == yamlBase { yamlDraft = text }
            yamlBase = text
        }
        scheduleChecks()
    }

    // MARK: Problems and announcements

    /// Publishes the checks' problems; a new one is announced (§ 14).
    func publish(_ next: [CanvasProblem], announce: Bool) {
        let old = Set(problems.map(\.id))
        problems = next
        guard announce else { return }
        let fresh = next.filter { !old.contains($0.id) }
        if let first = fresh.first {
            self.announce(fresh.count == 1 ? "New problem: \(first.message)" : "\(fresh.count) new problems. First: \(first.message)")
        }
    }

    /// Says `s` through VoiceOver (§ 14: "problems are announced when they appear") and keeps it for tests.
    public func announce(_ s: String) {
        announcements.append(s)
        if announcements.count > 20 { announcements.removeFirst(announcements.count - 20) }
        WorkbenchA11y.post(s)
    }

    /// Blocks a problem points at (drawn with the error ring).
    var problemBlocks: Set<BlockID> { Set(problems.filter { $0.severity == .error }.flatMap(\.blocks)) }
    var problemWires: Set<WireID> { Set(problems.flatMap(\.wires)) }

    /// ⌘' and a click on the run bar's count: select the next problem's block (or wire) and say it.
    public func selectNextProblem() {
        guard !problems.isEmpty else { announce("No problems."); return }
        let current = problems.firstIndex { p in
            switch selection {
            case .block(let b): return p.blocks.first == b
            case .wire(let w): return p.blocks.isEmpty && p.wires.first == w
            default: return false
            }
        }
        let next = problems[((current ?? -1) + 1) % problems.count]
        if let b = next.blocks.first { selection = .block(b) } else if let w = next.wires.first { selection = .wire(w) }
        zoomToSelection(onlyIfHidden: true)
        announce("Problem \(next.check): \(next.message)")
    }

    // MARK: Transform

    func toGraph(_ p: CGPoint) -> CanvasPoint { CanvasPoint((p.x - pan.width) / zoom, (p.y - pan.height) / zoom) }
    func toScreen(_ p: CanvasPoint) -> CGPoint { CGPoint(x: p.x * zoom + pan.width, y: p.y * zoom + pan.height) }

    /// The visible part of the graph, in graph points.
    public var visibleRect: CanvasRect {
        CanvasRect(x: -pan.width / zoom, y: -pan.height / zoom, width: viewport.width / zoom, height: viewport.height / zoom)
    }

    public var detail: CanvasDetail { CanvasDetail.level(zoom) }
    public var showsMinimap: Bool { MinimapGeometry.shows(blockCount: graph.blocks.count + graph.ghosts.count) }
    public var minimap: MinimapGeometry { MinimapGeometry(bounds: scene.bounds, viewport: visibleRect) }

    public func pan(by d: CGSize) { pan.width += d.width; pan.height += d.height }

    /// Zoom by `factor` keeping the graph point under `anchor` (screen) still.
    public func zoom(by factor: Double, around anchor: CGPoint) {
        let g = toGraph(anchor)
        zoom = min(Self.maxZoom, max(Self.minZoom, zoom * factor))
        pan = CGSize(width: anchor.x - g.x * zoom, height: anchor.y - g.y * zoom)
    }

    private func show(_ r: CanvasRect, maxZoom: Double) {
        let f = CanvasNavigation.fit(r, viewport: (Double(viewport.width), Double(viewport.height)), minZoom: Self.minZoom, maxZoom: maxZoom)
        zoom = f.zoom; pan = CGSize(width: f.panX, height: f.panY)
    }

    /// LAB-2799: shows `r` (zoomed to fit it, up to `maxZoom`); presentation mode follows its current block with it.
    public func reveal(_ r: CanvasRect, maxZoom: Double) { show(r, maxZoom: maxZoom) }

    /// The zoom `fit()` would give for the whole graph at this viewport.
    public var fitZoom: Double {
        let b = scene.bounds
        guard b.width > 0, b.height > 0 else { return 1 }
        return CanvasNavigation.fit(b, viewport: (Double(viewport.width), Double(viewport.height)), minZoom: Self.minZoom, maxZoom: 1.0).zoom
    }

    /// Fit the whole graph in the viewport (never above 100 %: blocks are drawn at 1× and scaled, so a fit above
    /// 100 % made a small recipe look big and soft; ⌘= zooms in on purpose).
    public func fit() {
        // LAB-2687: while rehearsing, the intake lane left of the recipe is part of the picture.
        let b = rehearse?.intakeLane?.bounds.map { scene.bounds.union($0) } ?? scene.bounds
        guard b.width > 0, b.height > 0 else { zoom = 1; pan = CGSize(width: 32, height: 32); return }
        show(b, maxZoom: 1.0)
    }

    /// The steps ⌘= and ⌘− (and the toolbar's + and −) move through.
    public static let zoomSteps: [Double] = [0.25, 0.33, 0.5, 0.67, 0.8, 1.0, 1.25, 1.5, 2.0]

    /// One step in (or out), keeping the centre of the view still.
    public func zoomIn() { step(Self.zoomSteps.first { $0 > zoom + 0.001 } ?? Self.maxZoom) }
    public func zoomOut() { step(Self.zoomSteps.last { $0 < zoom - 0.001 } ?? Self.minZoom) }
    /// Jump to an explicit magnification (e.g. from the editable % field), keeping viewport centre stationary.
    public func setZoom(_ value: Double) {
        let clamped = min(Self.maxZoom, max(Self.minZoom, value))
        step(clamped)
    }
    private func step(_ z: Double) {
        let c = CGPoint(x: viewport.width / 2, y: viewport.height / 2)
        zoom(by: z / max(0.01, zoom), around: c)
    }

    /// 100 %, centred in the viewport when it fits (LAB-3129: never jumps to top-left on wide monitors).
    public func actualSize() {
        let b = scene.bounds
        zoom = 1
        guard b.width > 0, b.height > 0, viewport.width > 1, viewport.height > 1 else {
            pan = CGSize(width: 32 - b.x, height: 32 - b.y)
            return
        }
        let cx = (Double(viewport.width) - b.width) / 2
        let cy = (Double(viewport.height) - b.height) / 2
        pan = CGSize(
            width: (b.width <= Double(viewport.width) - 48 ? cx : 32) - b.x,
            height: (b.height <= Double(viewport.height) - 48 ? cy : 32) - b.y
        )
    }

    /// The selection's box: its blocks, a wire's two ends, or a frame.
    public var selectionRect: CanvasRect? {
        switch selection {
        case .block, .blocks: return CanvasNavigation.bounds(of: selection.blockIds, in: scene)
        case .wire(let w):
            guard let g = graph.wire(w) else { return nil }
            return CanvasNavigation.bounds(of: [g.from.block, g.to.block], in: scene)
        case .frame(let f): return scene.frames[f]
        case .none: return nil
        }
    }

    /// Zoom to selection (⌥⌘0): the selection fills the view, up to 150 %. With `onlyIfHidden`, only when part of it
    /// is outside the view.
    public func zoomToSelection(onlyIfHidden: Bool = false) {
        guard let r = selectionRect else { return }
        if onlyIfHidden && visibleRect.contains(r) { return }
        show(r, maxZoom: 1.5)
    }

    /// The minimap was clicked at `p` (map points): centre the view there.
    public func minimapPan(to p: CGPoint) {
        let m = minimap.pan(centringOn: CanvasPoint(p.x, p.y), zoom: zoom, viewport: (Double(viewport.width), Double(viewport.height)))
        pan = CGSize(width: m.x, height: m.y)
    }

    // MARK: State

    func state(of id: BlockID) -> BlockState {
        if selection.blockIds.contains(id) { return .selected }
        if problemBlocks.contains(id) { return .error }
        return states[id] ?? .normal
    }

    // MARK: Selection

    /// A click on a block: selects it, or with ⇧ adds it to (or takes it out of) the selection.
    public func click(block id: BlockID, extend: Bool) {
        // A collapsed frame's block selects the frame (D61).
        if let f = FrameCollapse.frame(ofProxy: id) { selection = .frame(f); return }
        guard extend else { selection = .block(id); return }
        var s = selection.blockIds
        if s.contains(id) { s.remove(id) } else { s.insert(id) }
        selection = .of(s)
    }

    /// The marquee ended: select what it touches (⇧ adds to the selection).
    public func select(in rect: CanvasRect, extend: Bool) {
        let hit = Set(CanvasNavigation.blocks(in: rect, scene: scene))
        selection = .of(extend ? selection.blockIds.union(hit) : hit)
        if !hit.isEmpty { announce("\(selection.blockIds.count) block\(selection.blockIds.count == 1 ? "" : "s") selected") }
    }

    public func selectAll() { selection = .of(Set(graph.blocks.map(\.id))) }

    // MARK: Edits (all through the editor)

    /// A drag of `id` ended: move it, or every selected block when it is one of several.
    func commitMove(_ id: BlockID) {
        if let f = FrameCollapse.frame(ofProxy: id) {
            let d = dragOffset[id] ?? .zero
            dragOffset = [:]
            moveCollapsedFrame(f, dx: d.width, dy: d.height)
            return
        }
        let ids = selection.blockIds.contains(id) ? selection.blockIds : [id]
        var moves: [BlockID: GraphPoint] = [:]
        for b in ids { if let d = dragOffset[b], let p = layout.positions[b], abs(d.width) > 0.5 || abs(d.height) > 0.5 { moves[b] = GraphPoint(x: p.x + d.width, y: p.y + d.height) } }
        dragOffset = [:]
        guard !moves.isEmpty else { return }
        if let take = onBlocksDropped, take(moves) { return }   // V2 F9 batch 1
        let name = moves.count == 1 ? "Move \(graph.block(moves.keys.first!)?.label ?? moves.keys.first!)" : "Move \(moves.count) blocks"
        report(editor.moveBlocks(moves, name: name))
    }

    /// A frame dragged by its body moves as one: every member by the same offset, one undo step.
    public func moveFrame(_ f: FrameID, dx: Double, dy: Double) { moveCollapsedFrame(f, dx: dx, dy: dy) }

    /// LAB-2683 · D61: a collapsed frame moves as one: every member (ghosts too) by the same offset, one undo step;
    /// the frame goes with them and keeps its members.
    public func moveCollapsedFrame(_ f: FrameID, dx: Double, dy: Double) {
        guard let frame = graph.frame(f), abs(dx) > 0.5 || abs(dy) > 0.5 else { return }
        var moves: [BlockID: GraphPoint] = [:]
        for m in frame.members { if let p = layout.positions[m] { moves[m] = GraphPoint(x: p.x + dx, y: p.y + dy) } }
        guard !moves.isEmpty else { return }
        report(editor.moveBlocks(moves, name: "Move \(f.hasPrefix("group:") ? String(f.dropFirst(6)) : f)"))
        announce("Moved the collapsed frame \(f)")
    }

    /// Say what frames a move changed; leaving a pattern frame is a warning (§ 7).
    func report(_ changes: [FrameMembership.Change]) {
        guard let s = FrameMembership.sentence(changes, in: graph) else { return }
        message = s
        messageIsWarning = changes.contains(where: \.isWarning)
        announce(s)
    }

    /// Arrows move the selection 8 pt, ⇧ arrows 40 pt (§ 14).
    public func nudgeSelection(dx: Double, dy: Double) {
        let ids = selection.blockIds.sorted()
        guard !ids.isEmpty else { return }
        report(editor.nudge(ids, dx: dx, dy: dy))
    }

    public func deleteSelection() {
        if let take = onDeleteSelection, take(selection) { return }   // V2 F9 batch 2
        switch selection {
        case .block, .blocks: editor.remove(selection.blockIds)
        case .wire(let w): try? editor.removeWire(w)
        case .frame(let f): fail { try editor.removeFrame(f) }
        default: break
        }
        selection = .none
    }

    @discardableResult
    func fail<T>(_ body: () throws -> T) -> T? {
        do { let r = try portTypes.run(body); message = nil; messageIsWarning = false; return r }
        catch {
            let s = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            message = s; messageIsWarning = false
            announce(s)
            return nil
        }
    }

    public func connect(_ from: PortRef, _ to: PortRef) {
        if let id = fail({ try editor.connect(from, to) }) {
            selection = .wire(id)
            if let w = graph.wire(id) { announce(speech.wire(w)) }
        }
    }

    /// ⌥→ / ⌥↓ (§ 14): wire the selected block to the next block to the right or below, then select that block so
    /// the next press carries on down the recipe.
    public func wireToNeighbour(_ d: CanvasDirection) {
        guard let s = selection.block else { message = "Select one block, then ⌥→ or ⌥↓ wires it to the next one."; return }
        guard let n = CanvasNavigation.neighbour(of: s, d, in: scene) else {
            let text = "No block \(d == .right ? "to the right of" : "below") \(graph.block(s)?.label ?? s)."
            message = text; messageIsWarning = false; announce(text)
            return
        }
        if let id = fail({ try editor.connectBlocks(s, n) }) {
            selection = .block(n)
            if let w = graph.wire(id) { announce(speech.wire(w)) }
        }
    }

    /// A palette block dropped at a screen point: on a slot (a ghost) it fills it, on a wire (within 12 pt) it is
    /// inserted, otherwise added (and joins any frame it lands in).
    @discardableResult
    public func drop(_ t: BlockTemplate, atScreen p: CGPoint) -> Bool {
        let g = toGraph(p)
        if let pattern = t.pattern { return addPattern(pattern, at: GraphPoint(x: g.x - 75, y: g.y - CanvasMetrics.blockHeight / 2)) }
        let at = GraphPoint(x: g.x - CanvasMetrics.blockWidth(t.kind) / 2, y: g.y - CanvasMetrics.blockHeight / 2)
        let id: BlockID? = fail {
            if let slot = scene.blocks.first(where: { $0.isGhost && $0.rect.contains(g) }) {
                return try editor.fill(slot: slot.block.id, with: t)
            }
            if let w = scene.index.hit(g, tolerance: CanvasMetrics.wireDropTolerance / zoom) {
                return try editor.insert(t, into: w, at: at)
            }
            return try editor.add(t, at: at, wiredFrom: nil)
        }
        if let id { selection = .block(id); announce("Added \(graph.block(id)?.label ?? id)") }
        return id != nil
    }

    /// Model files from Finder (`.onnx`, `.gguf`): onto a model block it becomes that block's local-file plug-in,
    /// elsewhere a new model block. Other files are refused with a message.
    @discardableResult
    public func dropFiles(_ urls: [URL], atScreen p: CGPoint) -> Bool {
        guard let url = urls.first else { return false }
        let g = toGraph(p)
        let target = scene.blocks.first { !$0.isGhost && $0.rect.contains(g) }?.block.id
        let root = definitionURL.map(ViewStateStore.project(for:))
        let at = GraphPoint(x: g.x - 75, y: g.y - CanvasMetrics.blockHeight / 2)
        guard let id = fail({ try editor.plugIn(file: url, on: target, at: at, relativeTo: root) }) else { return false }
        selection = .block(id)
        announce("\(url.lastPathComponent) plugged into \(graph.block(id)?.label ?? id)")
        return true
    }

    /// Clicking a palette item: add it after the selected block, wired when a port fits (one undo step), else in view.
    public func addFromPalette(_ t: BlockTemplate) {
        if let pattern = t.pattern {
            let v = visibleRect, b = scene.bounds
            let at = v.contains(CanvasPoint(b.x, b.maxY + 48)) ? GraphPoint(x: b.x, y: b.maxY + 48) : GraphPoint(x: v.mid.x - 200, y: v.mid.y - 29)
            addPattern(pattern, at: at)
            return
        }
        if let s = selection.block, graph.block(s) != nil {
            if let id = fail({ try editor.add(t, after: s) }) { selection = .block(id); announceAdded(id) }
        } else if let s = selection.block, scene.placed(s)?.isGhost == true {
            if let id = fail({ try editor.fill(slot: s, with: t) }) { selection = .block(id); announceAdded(id) }
        } else {
            let v = visibleRect, b = scene.bounds
            let at = v.contains(CanvasPoint(b.x, b.maxY + 48)) ? GraphPoint(x: b.x, y: b.maxY + 48) : GraphPoint(x: v.mid.x - 75, y: v.mid.y - 29)
            if let id = fail({ try editor.add(t, at: at, wiredFrom: nil) }) { selection = .block(id); announceAdded(id) }
        }
    }

    /// LAB-2683 · Palette › Patterns: the pattern's blocks in a pattern frame (one undo step); the frame is selected.
    @discardableResult
    public func addPattern(_ id: String, at p: GraphPoint) -> Bool {
        guard let f = fail({ try editor.addPattern(id, at: p) }) else { return false }
        selection = .frame(f)
        announce("Added \(PalettePatterns.named(id)?.title ?? id): \(graph.frame(f)?.members.count ?? 0) blocks in a pattern frame")
        return true
    }

    private func announceAdded(_ id: BlockID) {
        guard let b = graph.block(id) else { return }
        let into = graph.wires.first { $0.to.block == id }.flatMap { graph.block($0.from.block)?.label }
        announce("Added \(b.label)" + (into.map { ", wired from \($0)" } ?? ""))
    }

    // MARK: ⌘K

    /// Opens the block search for the current selection: after a block, into a wire, or into a slot (§ 14).
    public func openSearch() {
        switch selection {
        case .wire(let w):
            guard let g = graph.wire(w) else { return }
            let o = graph.block(g.from.block)?.ports.output(g.from.port)?.type ?? .untyped
            let i = graph.block(g.to.block)?.ports.input(g.to.port)?.type ?? .untyped
            search = BlockSearchState(place: .wire(w), filter: .fits(from: o, to: i))
        case .block(let b) where scene.placed(b)?.isGhost == true:
            search = BlockSearchState(place: .slot(b), filter: .none)
        case .block(let b):
            search = BlockSearchState(place: .after(b), filter: .none)
        default:
            search = BlockSearchState(place: .after(nil), filter: .none)
        }
    }

    /// A wire released on empty canvas: the search opens filtered to blocks that take what the port gives
    /// (research § 3.4, Blender / Unreal style); the chosen block lands at the release point, already wired.
    func openSearch(releasing from: PortRef, type: PortType, at g: CanvasPoint) {
        search = BlockSearchState(place: .release(from, GraphPoint(x: g.x, y: g.y - CanvasMetrics.blockHeight / 2)), filter: .takes(type))
        announce("Wire released. Choose a block that takes \(type).")
    }

    public var searchResults: [BlockTemplate] {
        guard let s = search else { return [] }
        // Patterns are several blocks: they drop from the palette, not from the one-block search (LAB-2683).
        return BlockSearch.results(s.query, in: palette, filter: s.filter).filter { $0.pattern == nil }
    }

    public func moveSearch(_ d: Int) {
        guard var s = search else { return }
        s.index = max(0, min(searchResults.count - 1, s.index + d))
        search = s
    }

    /// ↩ in the search: add the highlighted block where the search was opened for. Returns the new block's id.
    @discardableResult
    public func commitSearch(_ chosen: BlockTemplate? = nil) -> BlockID? {
        guard let s = search else { return nil }
        let results = searchResults
        guard let t = chosen ?? (results.indices.contains(s.index) ? results[s.index] : nil) else { return nil }
        search = nil
        let id: BlockID? = fail {
            switch s.place {
            case .after(let b?): return try editor.add(t, after: b)
            case .after(nil):
                let v = visibleRect
                return try editor.add(t, at: GraphPoint(x: v.mid.x - CanvasMetrics.blockWidth(t.kind) / 2, y: v.mid.y - CanvasMetrics.blockHeight / 2), wiredFrom: nil)
            case .wire(let w):
                let m = scene.curves[w]?.midpoint ?? visibleRect.mid
                return try editor.insert(t, into: w, at: GraphPoint(x: m.x - CanvasMetrics.blockWidth(t.kind) / 2, y: m.y - CanvasMetrics.blockHeight / 2))
            case .release(let from, let p): return try editor.add(t, at: p, wiredFrom: from)
            case .slot(let g): return try editor.fill(slot: g, with: t)
            }
        }
        if let id { selection = .block(id); announceAdded(id) }
        return id
    }

    public func cancelSearch() { search = nil }

    // MARK: Frames

    /// Put the selected blocks in a zone with a data class, or a lane (one undo step).
    public func frameSelection(_ kind: FrameKind, dataClass: DataClass? = nil) {
        let ids = selection.blockIds.sorted()
        if let f = fail({ try editor.addFrame(kind, around: ids, dataClass: dataClass) }) {
            selection = .frame(f)
            announce(kind == .zone ? "\(dataClass?.rawValue.capitalized ?? "Data") zone round \(ids.count) blocks" : "Lane round \(ids.count) blocks")
        }
    }

    // MARK: Graph | YAML (§ 13.3)

    /// The definition file the graph writes now.
    public func currentYAML() -> String {
        (try? codec.file(from: graph, preserving: original)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    public var yamlEdited: Bool { viewMode == .yaml && yamlDraft != yamlBase }

    /// ⌘⇧Y. Leaving the YAML view applies its edit first; a parse error keeps the YAML view open with the error.
    public func toggleViewMode() {
        switch viewMode {
        case .graph:
            yamlBase = currentYAML(); yamlDraft = yamlBase; yamlError = nil
            viewMode = .yaml
        case .yaml:
            guard applyYAML() else { return }
            withAnimation(WBMotion.snappy) { viewMode = .graph }
        }
    }

    /// Parse the YAML view's text and, if it reads, make it the graph in one undo step (blocks keep their places by
    /// stable id; new ones are placed by Tidy). Returns false, with `yamlError` set, when it does not read.
    @discardableResult
    public func applyYAML() -> Bool {
        guard yamlDraft != yamlBase else { yamlError = nil; return true }
        do {
            let data = Data(yamlDraft.utf8)
            let g = try codec.graph(from: data)
            yamlError = nil
            let before = graph
            withAnimation(WBMotion.snappy) { editor.replace(with: g) }
            original = data
            yamlBase = currentYAML(); yamlDraft = yamlBase
            let added = Set(graph.blocks.map(\.id)).subtracting(before.blocks.map(\.id)).count
            let removed = Set(before.blocks.map(\.id)).subtracting(graph.blocks.map(\.id)).count
            announce("YAML applied: \(added) block\(added == 1 ? "" : "s") added, \(removed) removed")
            return true
        } catch {
            yamlError = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            announce("The YAML does not read: \(yamlError!)")
            return false
        }
    }

    /// The banner of § 13.3 rule 4: keys the canvas cannot draw, kept on save.
    public var unmodelledBanner: String? {
        graph.unmodelled.isEmpty ? nil : "The canvas does not draw \(graph.unmodelled.count) key\(graph.unmodelled.count == 1 ? "" : "s") (\(graph.unmodelled.prefix(4).joined(separator: ", "))\(graph.unmodelled.count > 4 ? ", …" : "")). They are kept when the file is saved."
    }

    // MARK: Undo

    public func tidy() { editor.tidy(.all, options: tidyOptions) }
    /// ⌘Z: in the YAML view an unapplied edit is dropped first (the text view keeps no undo of its own); then the
    /// graph's stack, the same one the canvas uses.
    public func undo() {
        if yamlEdited { yamlDraft = yamlBase; yamlError = nil; return }
        editor.undo()
    }
    public func redo() { editor.redo() }
    public var canUndo: Bool { undoSteps > 0 || yamlEdited }
    public var canRedo: Bool { _ = graph; return editor.undoManager.canRedo }

    // MARK: Sidecars (D64, D67)

    /// The view as one person left it.
    public var viewState: CanvasViewState {
        var sel: [String]
        switch selection {
        case .block, .blocks: sel = selection.blockIds.sorted()
        case .wire(let w): sel = [w]
        case .frame(let f): sel = [f]
        case .none: sel = []
        }
        return CanvasViewState(zoom: zoom, scrollX: -pan.width / zoom, scrollY: -pan.height / zoom, collapsed: collapsed.union(layout.collapsed).sorted(), selection: sel)
    }

    public func apply(_ v: CanvasViewState) {
        collapsed = Set(v.collapsed).intersection(graph.frames.map(\.id))
        zoom = min(Self.maxZoom, max(Self.minZoom, v.zoom))
        pan = CGSize(width: -v.scrollX * zoom, height: -v.scrollY * zoom)
        let ids = Set(v.selection)
        let blocks = ids.filter { id in scene.placed(id) != nil }
        if !blocks.isEmpty { selection = .of(blocks) }
        else if let w = v.selection.first, graph.wire(w) != nil { selection = .wire(w) }
        else if let f = v.selection.first, graph.frame(f) != nil { selection = .frame(f) }
    }

    /// Writes `<name>.layout.json`, `<name>.notes.json` and this person's `.oneroof/view.json` for the definition.
    public func saveSidecars() throws {
        guard let url = definitionURL else { return }
        try CanvasSidecars.writeLayout(graph, layout, definition: url)
        try CanvasSidecars.writeNotes(notes, definition: url)
        try ViewStateStore.write(viewState, for: url)
    }

    /// Opens a recipe with its sidecars: the layout (Tidy places the rest), zones and lanes, notes, and the view state.
    public static func open(recipe url: URL, kindTag: String = "SYSTEM CREW") throws -> WorkbenchModel {
        let data = try Data(contentsOf: url)
        let codec = RecipeCodec()
        var g = try codec.graph(from: data)
        let side = try CanvasSidecars.readLayout(definition: url)
        g.ghosts = side.layout.ghosts
        g = CanvasSidecars.merging(side.canvasFrames, into: g)
        g = CanvasSidecars.merging(ghostWires: CanvasSidecars.readGhostWires(definition: url), into: g)
        let name = g.settings["recipe"]?.string ?? url.deletingPathExtension().lastPathComponent
        let m = WorkbenchModel(graph: g, layout: side.layout, title: name, kindTag: kindTag, version: WorkbenchPreview.versionText(g), savedTo: url.lastPathComponent)
        m.codec = codec; m.original = data; m.definitionURL = url
        m.notes = (try? CanvasSidecars.readNotes(definition: url)) ?? [:]
        m.notesEdited = false
        m.projectPath = ViewStateStore.project(for: url).path
        if let v = ViewStateStore.state(for: url) { m.apply(v) }
        return m
    }

    /// "2 of 9 blocks are models" (the line under the canvas).
    var modelsLine: String {
        let n = graph.blocks.count
        let models = graph.blocks.filter { [.small, .lm, .agent].contains($0.kind) }.count
        return "\(models) of \(n) blocks are models"
    }
}

/// Hands the workbench's undo stack to its window, so the app's Edit menu Undo / Redo (which send `undo:` / `redo:`
/// down the responder chain to the window) work on the canvas and show its action names ("Undo Move matcher").
public final class WorkbenchUndoBridge: NSObject, NSWindowDelegate {
    public let model: WorkbenchModel
    public init(model: WorkbenchModel) { self.model = model }
    public func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? { model.undoManager }
}

/// LAB-2683 · The main window's Edit › Undo / Redo reach the Designer through the window's undo manager. The main
/// window's delegate is the app's, so this router stands in front of it: it answers `windowWillReturnUndoManager`
/// with the shown workbench's stack and forwards every other delegate message to the app's delegate unchanged. While a
/// text field or text view has the keyboard, the window's own stack answers (typing keeps its own undo, and the
/// editor's stack, which opens its own groups, never takes a text edit).
public final class WindowUndoRouter: NSObject, NSWindowDelegate {
    private static var key = 0
    public private(set) weak var original: NSWindowDelegate?
    /// The workbench the window shows now (cleared when its view leaves the window).
    public weak var model: WorkbenchModel?

    init(original: NSWindowDelegate?) { self.original = original }

    /// The router on `window`, installed in front of its delegate on first use (kept alive by the window).
    @discardableResult
    public static func install(on window: NSWindow) -> WindowUndoRouter {
        if let r = window.delegate as? WindowUndoRouter { return r }
        let r = WindowUndoRouter(original: window.delegate)
        objc_setAssociatedObject(window, &key, r, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        window.delegate = r
        return r
    }

    /// The undo manager the window uses now: the workbench's, unless text has the keyboard or none is shown.
    public func undoManager(for window: NSWindow) -> UndoManager? {
        if let m = model, !(window.firstResponder is NSText) { return m.undoManager }
        return original?.windowWillReturnUndoManager?(window)
    }

    public func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? { undoManager(for: window) }

    public override func responds(to s: Selector!) -> Bool { super.responds(to: s) || (original?.responds(to: s) ?? false) }
    public override func forwardingTarget(for s: Selector!) -> Any? {
        if let o = original, o.responds(to: s) { return o }
        return super.forwardingTarget(for: s)
    }
}

/// Puts a workbench's stack on the window that shows it (`WindowUndoRouter`), and takes it off when it leaves.
struct WindowUndoAttachment: NSViewRepresentable {
    let model: WorkbenchModel
    final class Probe: NSView {
        weak var model: WorkbenchModel?
        weak var router: WindowUndoRouter?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let w = window { router = WindowUndoRouter.install(on: w); router?.model = model }
            else if let r = router, r.model === model { r.model = nil }
        }
    }
    func makeNSView(context: Context) -> Probe { let p = Probe(); p.model = model; return p }
    func updateNSView(_ v: Probe, context: Context) {
        guard v.model !== model else { return }
        v.model = model
        v.router?.model = model
    }
    static func dismantleNSView(_ v: Probe, coordinator: ()) { if let r = v.router, r.model === v.model { r.model = nil } }
}

/// The debug entry's graph: Acme 2015's docket recipe, loaded through `RecipeCodec` (F1 part 1; the Factory's Build
/// mode wires the workbench in at F3).
public enum WorkbenchPreview {
    public static let recipe = "recipes/docket-change-to-action.yaml"

    static func versionText(_ g: Graph) -> String {
        g.settings["version"].map { v -> String in
            if let d = v.double { return "v\(Int(d))" }
            return v.string ?? "draft"
        } ?? "draft"
    }

    public static func acmeDocket(reference: String) throws -> WorkbenchModel {
        let url = URL(fileURLWithPath: reference).appendingPathComponent(recipe)
        let data = try Data(contentsOf: url)
        let (g, l) = try RecipeCodec().load(url)
        let name = g.settings["recipe"]?.string ?? "docket-change-to-action"
        let m = WorkbenchModel(graph: g, layout: l, title: name, kindTag: "SYSTEM CREW", version: "\(versionText(g)) · preview",
                               savedTo: "preview · nothing is saved")
        m.original = data
        m.useChecks(CheckContext.load(project: reference))
        return m
    }
}

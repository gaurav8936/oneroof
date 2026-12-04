import SwiftUI
import Observation
import OneRoofCore

// LAB-2592 · V2 F1 · The workbench's state (design reference V2 § 16 `WorkbenchModel`): the graph editor (every edit,
// one UndoManager), the computed scene, the selection, the view transform (screen = graph × zoom + pan), and the
// transient drag state, which never touches the graph until the gesture ends (research § 3.2).

public enum WorkbenchSelection: Equatable, Sendable {
    case none, block(BlockID), wire(WireID), frame(FrameID)
    var block: BlockID? { if case .block(let b) = self { return b }; return nil }
    var wire: WireID? { if case .wire(let w) = self { return w }; return nil }
}

/// A wire being dragged from an output port.
struct LiveWire: Equatable {
    var from: PortRef
    var type: PortType
    var start: CanvasPoint
    var normal: CanvasPoint
    var end: CanvasPoint
    var target: PortRef?
}

@Observable
public final class WorkbenchModel {
    @ObservationIgnored public let editor: GraphEditor
    public private(set) var graph: Graph
    public private(set) var layout: GraphLayout
    public private(set) var scene: CanvasScene
    public private(set) var speech: GraphSpeech
    public private(set) var undoSteps = 0

    public var selection: WorkbenchSelection = .none
    /// State overlays per block (§ 5.2). Checks (F2) and Rehearse (F4) write these; selection is drawn on top.
    public var states: [BlockID: BlockState] = [:]
    /// Token pills per block (§ 5.2: a sample number in Rehearse, a case id in In flight).
    public var tokens: [BlockID: String] = [:]
    public var zoom: Double = 1
    public var pan: CGSize = .zero
    public var viewport: CGSize = CGSize(width: 900, height: 600)

    /// A block move in progress: graph-space offset per block.
    var dragOffset: [BlockID: CGSize] = [:]
    var liveWire: LiveWire?
    /// The last refusal (a type mismatch, a block that does not fit a wire), shown under the canvas.
    public var message: String?

    public var title: String
    public var kindTag: String
    public var version: String
    public var savedTo: String
    public let palette: [(section: String, items: [BlockTemplate])]

    public static let minZoom = 0.25, maxZoom = 2.0

    public init(graph: Graph, layout: GraphLayout = GraphLayout(), title: String = "untitled", kindTag: String = "SYSTEM CREW",
                version: String = "draft", savedTo: String = "not saved", palette: [(section: String, items: [BlockTemplate])] = BlockTemplate.recipePalette,
                undoManager: UndoManager? = nil) {
        // Blocks with no position are placed before the editor starts, so opening a file is not an undo step.
        let placed = layout.unplaced(in: graph).isEmpty ? layout : TidyLayout().layout(graph, existing: layout, scope: .unplaced)
        editor = GraphEditor(graph: graph, layout: placed, undoManager: undoManager)
        self.graph = graph; self.layout = placed
        scene = CanvasScene.build(graph, placed)
        speech = GraphSpeech(graph)
        self.title = title; self.kindTag = kindTag; self.version = version; self.savedTo = savedTo; self.palette = palette
        editor.onChange = { [weak self] in self?.refresh() }
    }

    func refresh() {
        graph = editor.graph; layout = editor.layout
        scene = CanvasScene.build(graph, layout)
        speech = GraphSpeech(graph)
        undoSteps = editor.undoDepth
        if let b = selection.block, graph.block(b) == nil, !graph.ghosts.contains(where: { $0.id == b }) { selection = .none }
        if let w = selection.wire, graph.wire(w) == nil { selection = .none }
    }

    // MARK: Transform

    func toGraph(_ p: CGPoint) -> CanvasPoint { CanvasPoint((p.x - pan.width) / zoom, (p.y - pan.height) / zoom) }
    func toScreen(_ p: CanvasPoint) -> CGPoint { CGPoint(x: p.x * zoom + pan.width, y: p.y * zoom + pan.height) }

    public func pan(by d: CGSize) { pan.width += d.width; pan.height += d.height }

    /// Zoom by `factor` keeping the graph point under `anchor` (screen) still.
    public func zoom(by factor: Double, around anchor: CGPoint) {
        let g = toGraph(anchor)
        zoom = min(Self.maxZoom, max(Self.minZoom, zoom * factor))
        pan = CGSize(width: anchor.x - g.x * zoom, height: anchor.y - g.y * zoom)
    }

    /// Fit the whole graph in the viewport (never above 125 %, so a small recipe stays readable).
    public func fit() {
        let b = scene.bounds
        guard b.width > 0, b.height > 0 else { zoom = 1; pan = CGSize(width: 32, height: 32); return }
        let vw = Double(viewport.width), vh = Double(viewport.height)
        let z = min(1.25, max(Self.minZoom, min((vw - 64) / b.width, (vh - 64) / b.height)))
        zoom = z
        pan = CGSize(width: (vw - b.width * z) / 2 - b.x * z, height: (vh - b.height * z) / 2 - b.y * z)
    }

    /// 100 %, keeping the graph's top-left corner in view.
    public func actualSize() {
        let b = scene.bounds
        zoom = 1
        pan = CGSize(width: 32 - b.x, height: 32 - b.y)
    }

    // MARK: State

    func state(of id: BlockID) -> BlockState {
        if selection == .block(id) { return .selected }
        return states[id] ?? .normal
    }

    // MARK: Edits (all through the editor)

    func commitMove(_ id: BlockID) {
        guard let d = dragOffset[id], let p = layout.positions[id] else { dragOffset[id] = nil; return }
        dragOffset[id] = nil
        guard abs(d.width) > 0.5 || abs(d.height) > 0.5 else { return }
        editor.move([id: GraphPoint(x: p.x + d.width, y: p.y + d.height)], name: "Move \(graph.block(id)?.label ?? id)")
    }

    /// Arrows move the selection 8 pt, ⇧ arrows 40 pt (§ 14).
    public func nudgeSelection(dx: Double, dy: Double) {
        guard let b = selection.block else { return }
        editor.nudge([b], dx: dx, dy: dy)
    }

    public func deleteSelection() {
        switch selection {
        case .block(let b): editor.remove([b])
        case .wire(let w): try? editor.removeWire(w)
        default: break
        }
        selection = .none
    }

    public func connect(_ from: PortRef, _ to: PortRef) {
        do { let id = try editor.connect(from, to); selection = .wire(id); message = nil }
        catch { message = (error as? LocalizedError)?.errorDescription ?? "\(error)" }
    }

    /// A palette block dropped at a screen point: on a wire (within 12 pt) it is inserted, otherwise added.
    @discardableResult
    public func drop(_ t: BlockTemplate, atScreen p: CGPoint) -> Bool {
        let g = toGraph(p)
        let at = GraphPoint(x: g.x - CanvasMetrics.blockWidth(t.kind) / 2, y: g.y - CanvasMetrics.blockHeight / 2)
        do {
            if let w = scene.index.hit(g, tolerance: CanvasMetrics.wireDropTolerance / zoom) {
                selection = .block(try editor.insert(t, into: w, at: at))
            } else {
                selection = .block(try editor.add(t, at: at))
            }
            message = nil
            return true
        } catch {
            message = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            return false
        }
    }

    /// Clicking a palette item (the keyboard path until ⌘K lands): add it after the selected block, wired when a port
    /// fits, else under the graph.
    public func addFromPalette(_ t: BlockTemplate) {
        if let s = selection.block, let r = scene.placed(s)?.rect {
            let at = GraphPoint(x: r.maxX + 56, y: r.y)
            guard let id = try? editor.add(t, at: at), let src = graph.block(s), let dst = graph.block(id) else { return }
            if let o = src.ports.outputs.first(where: { o in dst.ports.inputs.contains { o.type.feeds($0.type) } }),
               let i = dst.ports.inputs.first(where: { o.type.feeds($0.type) }) {
                _ = try? editor.connect(PortRef(s, o.name), PortRef(id, i.name))
            }
            selection = .block(id)
        } else {
            let b = scene.bounds
            if let id = try? editor.add(t, at: GraphPoint(x: b.x, y: b.maxY + 48)) { selection = .block(id) }
        }
    }

    public func tidy() { editor.tidy(.all) }
    public func undo() { editor.undo() }
    public func redo() { editor.redo() }
    public var canUndo: Bool { undoSteps > 0 }
    public var canRedo: Bool { _ = graph; return editor.undoManager.canRedo }

    /// "2 of 9 blocks are models" (the line under the canvas).
    var modelsLine: String {
        let n = graph.blocks.count
        let models = graph.blocks.filter { [.small, .lm, .agent].contains($0.kind) }.count
        return "\(models) of \(n) blocks are models"
    }
}

/// The debug entry's graph: Acme 2015's docket recipe, loaded through `RecipeCodec` (F1 part 1; the Factory's Build
/// mode wires the workbench in at F3).
public enum WorkbenchPreview {
    public static let recipe = "recipes/docket-change-to-action.yaml"

    public static func acmeDocket(reference: String) throws -> WorkbenchModel {
        let url = URL(fileURLWithPath: reference).appendingPathComponent(recipe)
        let (g, l) = try RecipeCodec().load(url)
        let name = g.settings["recipe"]?.string ?? "docket-change-to-action"
        let version = g.settings["version"].map { v -> String in
            if let d = v.double { return "v\(Int(d))" }
            return v.string ?? "draft"
        } ?? "draft"
        return WorkbenchModel(graph: g, layout: l, title: name, kindTag: "SYSTEM CREW", version: "\(version) · preview",
                              savedTo: "preview · nothing is saved")
    }
}

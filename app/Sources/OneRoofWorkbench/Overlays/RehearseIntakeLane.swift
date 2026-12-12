import SwiftUI
import OneRoofCore

// LAB-2687 · V2 F4 leftover · The intake's own steps as blocks on the recipe canvas while rehearsing. A recipe's canvas
// has no intake (the intake belongs to the system, not the recipe), so Rehearse used to show step 1 ("request") only
// in the step list. Now its detail steps (schema, input gate, intent scoring, allowed?, decision) are drawn as a row
// of blocks ending left of the recipe, with a wire into the block the run entered (the request block when the recipe
// has one). They are an overlay: never part of the graph, never saved, gone when Rehearse stops. Their ids are the
// runtime's (`intake.input_gate` …), the same ids Trials' failure replay and F7's system map use.

public struct RehearseIntakeLane: Equatable, Sendable {
    public enum Tone: String, Sendable { case lit, current, stopped }

    public struct Item: Equatable, Sendable, Identifiable {
        /// The runtime's block id (`intake.input_gate`).
        public var id: String
        public var label: String
        /// What the step answered ("pass", "route", "refuse …").
        public var sub: String
        public var rect: CanvasRect
        public var tone: Tone
        /// The step's mode (real, mock …), for the tooltip.
        public var mode: String
    }

    public var items: [Item]
    /// The wire from the last intake step into the recipe (nil when the intake stopped the request).
    public var wire: (from: CanvasPoint, to: CanvasPoint)?
    /// Where the wire lands: the request block, else the first recipe block the run entered.
    public var entry: BlockID?

    public static func == (a: RehearseIntakeLane, b: RehearseIntakeLane) -> Bool {
        a.items == b.items && a.entry == b.entry && a.wire?.from == b.wire?.from && a.wire?.to == b.wire?.to
    }

    public static let width = 132.0, gap = 34.0, margin = 70.0

    /// Everything the lane covers (for Fit while rehearsing).
    public var bounds: CanvasRect? {
        guard let f = items.first else { return nil }
        return items.dropFirst().reduce(f.rect) { $0.union($1.rect) }
    }

    /// The lane for a rehearsal at `cursor` on `scene`: one block per intake detail step (the request step alone when
    /// the run recorded no detail), laid out left of everything on the canvas, level with the entry block.
    public static func layout(_ r: Rehearsal, cursor: Int, scene: CanvasScene, graph: Graph) -> RehearseIntakeLane {
        let steps: [RehearsalStep] = r.intake.isEmpty ? r.steps.filter { $0.phase == .intake } : r.intake
        guard !steps.isEmpty, !scene.blocks.isEmpty else { return RehearseIntakeLane(items: [], wire: nil, entry: nil) }
        let request = graph.blocks.first { $0.typeRef?.part == .data }?.id
        let firstRecipe = r.steps.first { $0.phase == .recipe && scene.placed($0.block) != nil }?.block
        let entry = request ?? firstRecipe ?? scene.blocks.first { !$0.isGhost }?.block.id
        let anchor = entry.flatMap(scene.placed)?.rect ?? scene.bounds
        let h = CanvasMetrics.blockHeight
        let n = Double(steps.count)
        let x0 = scene.bounds.minX - margin - n * width - (n - 1) * gap
        let stopped = !r.reachesRecipe
        var items: [Item] = []
        for (i, s) in steps.enumerated() {
            let rect = CanvasRect(x: x0 + Double(i) * (width + gap), y: anchor.minY + (anchor.height - h) / 2, width: width, height: h)
            let stops = stopped && i == steps.count - 1
            items.append(Item(id: s.block, label: s.name, sub: Self.sub(s), rect: rect,
                              tone: stops ? .stopped : cursor == 0 ? .current : .lit, mode: s.mode))
        }
        var wire: (CanvasPoint, CanvasPoint)?
        if !stopped, let last = items.last, let e = entry.flatMap(scene.placed) {
            wire = (CanvasPoint(last.rect.maxX, last.rect.mid.y), CanvasPoint(e.rect.minX, e.rect.mid.y))
        }
        return RehearseIntakeLane(items: items, wire: wire, entry: entry)
    }

    static func sub(_ s: RehearsalStep) -> String {
        if let r = s.result, !r.isEmpty { return r }
        return s.output.isEmpty ? s.mode : String(s.output.prefix(24))
    }
}

public extension RehearseOverlayModel {
    /// LAB-2687: the intake lane for the current rehearsal on the workbench's canvas (empty while nothing is rehearsed).
    var intakeLane: RehearseIntakeLane? {
        guard let r = rehearsal, let wb = workbench, !isRefused else { return nil }
        let lane = RehearseIntakeLane.layout(r, cursor: cursor, scene: wb.scene, graph: wb.graph)
        return lane.items.isEmpty ? nil : lane
    }
}

/// Draws the intake lane: each step as a code block (lit green, the current one ringed), the wire into the recipe.
struct RehearseIntakeLayer: View {
    @Bindable var model: WorkbenchModel
    @Environment(\.wbTheme) private var t

    var body: some View {
        if let lane = model.rehearse?.intakeLane, model.detail > .bars {
            let lit = t.ring(.lit)!
            ZStack(alignment: .topLeading) {
                Canvas { ctx, _ in
                    ctx.concatenate(CGAffineTransform(translationX: model.pan.width, y: model.pan.height).scaledBy(x: model.zoom, y: model.zoom))
                    for (a, b) in zip(lane.items, lane.items.dropFirst()) {
                        var p = Path()
                        p.move(to: CGPoint(x: a.rect.maxX, y: a.rect.mid.y)); p.addLine(to: CGPoint(x: b.rect.minX, y: b.rect.mid.y))
                        ctx.stroke(p, with: .color(lit.color), style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
                    }
                    if let w = lane.wire {
                        var p = Path()
                        let mid = (w.from.x + w.to.x) / 2
                        p.move(to: w.from.cg)
                        p.addCurve(to: w.to.cg, control1: CGPoint(x: mid, y: w.from.y), control2: CGPoint(x: mid, y: w.to.y))
                        ctx.stroke(p, with: .color(lit.opacity(0.25).color), style: StrokeStyle(lineWidth: 9, lineCap: .round))
                        ctx.stroke(p, with: .color(lit.color), style: StrokeStyle(lineWidth: 2.6, lineCap: .round, dash: [7, 5]))
                    }
                }
                .allowsHitTesting(false)
                ForEach(lane.items) { item in
                    let block = Block(id: item.id, kind: .code, typeRef: nil, label: item.label, sub: item.sub)
                    let state: BlockState = item.tone == .stopped ? .error : .lit
                    BlockFace(block: block, ghost: false, state: state, zoom: model.zoom)
                        .frame(width: item.rect.width, height: item.rect.height)
                        .overlay {
                            if item.tone == .current {
                                RoundedRectangle(cornerRadius: 12).stroke(lit.color, lineWidth: 3).padding(-5)
                            }
                        }
                        .overlay(alignment: .topLeading) {
                            Text("INTAKE").wbFont(9, .bold).foregroundStyle(t.text2.color).offset(x: 2, y: -15)
                        }
                        .scaleEffect(model.zoom, anchor: .topLeading)
                        .crispZoom(model.zoom, size: CGSize(width: item.rect.width, height: item.rect.height))
                        .frame(width: item.rect.width * model.zoom, height: item.rect.height * model.zoom, alignment: .topLeading)
                        .offset(x: item.rect.x * model.zoom + model.pan.width, y: item.rect.y * model.zoom + model.pan.height)
                        .help("\(item.id) · \(item.mode)")
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Intake step \(item.label), \(item.sub)")
                        .accessibilityIdentifier(item.id)
                }
            }
            .allowsHitTesting(false)
        }
    }
}

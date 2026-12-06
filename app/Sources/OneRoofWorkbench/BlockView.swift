import SwiftUI
import AppKit
import OneRoofCore

// LAB-2593 · V2 F1 · BlockView and PortView (design reference V2 § 5): the shape says who plays the role (9 kinds plus
// the dashed ghost), the colour backs it up, the glyph backs up the colour; a 3 pt ring (plus a glow for lit) carries
// the state, and MOCK / token badges sit on the corners. Never colour alone (§ 14).

/// The outline for each kind (§ 5.1).
struct BlockShape: Shape {
    var kind: BlockKind
    var ghost = false

    func path(in r: CGRect) -> Path {
        if ghost { return RoundedRectangle(cornerRadius: 8).path(in: r) }
        switch kind {
        case .code: return RoundedRectangle(cornerRadius: 3).path(in: r)
        case .small: return RoundedRectangle(cornerRadius: 10).path(in: r)
        case .lm, .agent: return Capsule().path(in: r)
        case .person:
            return UnevenRoundedRectangle(topLeadingRadius: 3, bottomLeadingRadius: 3, bottomTrailingRadius: r.height / 2,
                                          topTrailingRadius: r.height / 2).path(in: r)
        case .write: return RoundedRectangle(cornerRadius: 5).path(in: r)
        case .gate:
            let i = min(16, r.width / 6)
            var p = Path()
            p.move(to: CGPoint(x: r.minX + i, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX - i, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.midY)); p.addLine(to: CGPoint(x: r.maxX - i, y: r.maxY))
            p.addLine(to: CGPoint(x: r.minX + i, y: r.maxY)); p.addLine(to: CGPoint(x: r.minX, y: r.midY)); p.closeSubpath()
            return p
        case .finish:
            let i = min(18, r.width / 6)
            var p = Path()
            p.move(to: CGPoint(x: r.minX, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX - i, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.midY)); p.addLine(to: CGPoint(x: r.maxX - i, y: r.maxY))
            p.addLine(to: CGPoint(x: r.minX, y: r.maxY)); p.closeSubpath()
            return p
        case .data:
            // A tab on top (§ 5.1): the left 40 % of the top edge stands 6 pt higher, one outline.
            let t = 6.0, tab = r.width * 0.4
            var p = Path()
            p.move(to: CGPoint(x: r.minX, y: r.maxY)); p.addLine(to: CGPoint(x: r.minX, y: r.minY + 3))
            p.addQuadCurve(to: CGPoint(x: r.minX + 3, y: r.minY), control: CGPoint(x: r.minX, y: r.minY))
            p.addLine(to: CGPoint(x: r.minX + tab, y: r.minY)); p.addLine(to: CGPoint(x: r.minX + tab + t, y: r.minY + t))
            p.addLine(to: CGPoint(x: r.maxX - 3, y: r.minY + t))
            p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY + t + 3), control: CGPoint(x: r.maxX, y: r.minY + t))
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY)); p.closeSubpath()
            return p
        }
    }
}

/// What a block shows: the block, its state, and the zoom (level of detail, research § 3.2).
struct BlockFace: View {
    let block: Block
    let ghost: Bool
    let state: BlockState
    let zoom: Double
    var token: String? = nil
    /// A note is kept for this block (D64): a small dot top left.
    var noted = false
    /// LAB-2756 · Coverage heat (0–3): a lit block's ring and a light tint take the heat gradient.
    var heat: Int? = nil
    @Environment(\.wbTheme) private var t

    var body: some View {
        let c = t.block(block.kind, ghost: ghost)
        let shape = BlockShape(kind: block.kind, ghost: ghost)
        let leading: CGFloat = block.kind == .gate ? 18 : 12
        ZStack(alignment: .topLeading) {
            shape.fill(c.fill.color)
            if state == .lit, let h = heat { shape.fill(t.heat(h).color.opacity(0.10 + 0.05 * Double(h))) }
            if ghost {
                shape.stroke(c.border.color, style: StrokeStyle(lineWidth: 1.2, dash: [5, 4]))
            } else {
                shape.stroke(c.border.color, lineWidth: block.kind == .write ? 0 : 1.2)
            }
            if zoom >= 0.3 {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(ghost ? "+" : block.kind.glyph).wbFont(11, .semibold, mono: block.kind == .code)
                        Text(block.label).wbFont(12.5, .semibold).lineLimit(1).truncationMode(.tail)
                    }
                    .foregroundStyle(c.ink.color)
                    if zoom >= 0.5, let sub = block.sub ?? fallbackSub {
                        Text(sub).wbFont(11).lineLimit(1).truncationMode(.tail).foregroundStyle(c.sub.color)
                    }
                }
                .padding(.leading, leading).padding(.trailing, block.kind == .finish || block.kind == .gate ? 20 : 12)
                .padding(.top, block.kind == .data ? 15 : 11)
            }
        }
        .overlay { ring(shape) }
        .overlay(alignment: .bottomTrailing) { if block.tag == .mock && zoom >= 0.3 { badge("MOCK").offset(x: -10, y: 7) } }
        .overlay(alignment: .bottomTrailing) { if block.tag == .real && zoom >= 0.3 { badge("REAL").offset(x: -10, y: 7) } }
        .overlay(alignment: .bottomTrailing) { if block.tag == .plugIn && zoom >= 0.3 { badge("PLUG-IN").offset(x: -10, y: 7) } }
        .overlay(alignment: .topLeading) {
            if noted && zoom >= 0.3 { Circle().fill(t.accent.color).frame(width: 7, height: 7).offset(x: 4, y: 4).accessibilityHidden(true) }
        }
        .overlay(alignment: .topTrailing) { if let token, zoom >= 0.3 { tokenPill(token).offset(x: 6, y: -8) } }
        // V2 F3 (LAB-2611): the retry and timeout badges (gap analysis row 15: "↻ n", "⏱ 30s"), bottom left.
        .overlay(alignment: .bottomLeading) { if zoom >= 0.3, let s = Self.badges(block) { badge(s).offset(x: 10, y: 7) } }
        .opacity(state == .dim ? 0.4 : 1)
    }

    /// "↻ 2 · ⏱ 30s" from the block's `retries` and `timeout`, or nil.
    static func badges(_ b: Block) -> String? {
        var parts: [String] = []
        if let n = b.properties["retries"]?.double, n > 0 { parts.append("↻ \(Int(n))") }
        if let s = b.properties["timeout"]?.string, b.kind != .gate { parts.append("⏱ \(s)") }
        if b.kind == .gate, let a = b.properties["timeout"]?["after"]?.string { parts.append("SLA \(a)") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var fallbackSub: String? {
        guard let tr = block.typeRef else { return nil }
        switch tr.part {
        case .gate: return "waits for a named person"
        case .finish: return block.properties["check"]?.string
        case .end: return "the case ends"
        default: return tr.name == block.label ? nil : tr.name
        }
    }

    @ViewBuilder private func ring(_ shape: BlockShape) -> some View {
        if let r = (state == .lit ? heat.map { t.heat($0) } : nil) ?? t.ring(state) {
            if state == .lit { shape.stroke(r.color.opacity(0.28), lineWidth: 8) }
            shape.stroke(r.color, lineWidth: 3)
        }
    }

    private func badge(_ s: String) -> some View {
        Text(s).wbFont(9, .bold, mono: true).foregroundStyle(t.mockInk.color)
            .padding(.horizontal, 4).padding(.vertical, 1)
            .background(t.mockFill.color, in: RoundedRectangle(cornerRadius: 3))
            .overlay(RoundedRectangle(cornerRadius: 3).stroke(t.mockInk.color, style: StrokeStyle(lineWidth: 0.8, dash: [2, 2])))
    }

    private func tokenPill(_ s: String) -> some View {
        Text(s).wbFont(10, .bold).foregroundStyle(Color.white)
            .frame(minWidth: 18, minHeight: 18).padding(.horizontal, s.count > 2 ? 4 : 0)
            .background(t.tokenFill.color, in: Capsule())
    }
}

/// A typed port: a 10 pt dot with a 24 pt target while a wire is being dragged (§ 16).
struct PortView: View {
    let port: OneRoofCore.Port
    let highlighted: Bool
    let dimmed: Bool
    /// LAB-2671: a check's warning on this port (amber glyph, the message in the tooltip).
    var warning: String? = nil
    @Environment(\.wbTheme) private var t

    var body: some View {
        let warn = warning != nil && !highlighted
        let d = highlighted ? 16.0 : warn ? CanvasMetrics.portDiameter + 3 : CanvasMetrics.portDiameter
        let fill = highlighted ? t.wireLive : warn ? t.portWarning : t.portFill
        let edge = highlighted ? t.wireLive : warn ? t.portWarning : t.portEdge
        Circle()
            .fill(fill.color)
            .overlay(Circle().stroke(edge.color, lineWidth: warn ? 2 : 1.2))
            .overlay { if warn { Circle().stroke(t.portWarning.opacity(0.35).color, lineWidth: 3).frame(width: d + 6, height: d + 6) } }
            .frame(width: d, height: d)
            .opacity(dimmed ? 0.3 : 1)
            .frame(width: CanvasMetrics.portDragTarget, height: CanvasMetrics.portDragTarget)
            .contentShape(Circle())
            .help("\(port.name) · \(port.type.rawValue)" + (warning.map { "\nwarning: \($0)" } ?? ""))
    }
}

/// One block on the canvas with its ports, gestures and accessibility. Positioned by the caller.
struct BlockView: View {
    let placed: CanvasScene.PlacedBlock
    @Bindable var model: WorkbenchModel
    var interactive = true

    var body: some View {
        let b = placed.block
        let state = model.state(of: b.id)
        return accessible(interactions(face(state)), state)
    }

    private func face(_ state: BlockState) -> some View {
        let b = placed.block
        return BlockFace(block: b, ghost: placed.isGhost, state: state, zoom: model.zoom, token: model.tokens[b.id], noted: model.notes[b.id] != nil, heat: model.heat[b.id])
            .frame(width: placed.rect.width, height: placed.rect.height)
            .contentShape(BlockShape(kind: b.kind, ghost: placed.isGhost))
            .overlay(alignment: .topLeading) { ports }
            .overlay(alignment: .bottomLeading) { if model.showsCapabilities { CapabilityBlockChip(model: model, block: b.id) } }   // V2 F9 batch 3 (LAB-2638)
            .overlay(alignment: .topLeading) { if model.showsFieldZones { FieldZoneChips(model: model, block: b.id) } }   // LAB-2802 (polish)
    }

    @ViewBuilder private var ports: some View {
        if model.detail == .full {
            ZStack(alignment: .topLeading) {
                ForEach(placed.block.ports.inputs, id: \.name) { p in
                    if let a = placed.inputs[p.name] { port(p, a, input: true) }
                }
                ForEach(placed.block.ports.outputs, id: \.name) { p in
                    if let a = placed.outputs[p.name] { port(p, a, input: false) }
                }
            }
        }
    }

    private func interactions<V: View>(_ v: V) -> some View {
        let id = placed.block.id
        return v
            .gesture(interactive ? moveGesture(id) : nil)
            .simultaneousGesture(TapGesture().onEnded { if interactive { model.click(block: id, extend: NSEvent.modifierFlags.contains(.shift)) } })
            .simultaneousGesture(TapGesture(count: 2).onEnded { if interactive { model.onOpenBlock?(id) } })   // V2 F7
    }

    private func accessible<V: View>(_ v: V, _ state: BlockState) -> some View {
        let b = placed.block
        let label = model.speech.label(b, ghost: placed.isGhost)
        let ins = model.speech.inputs(b), outs = model.speech.outputs(b)
        let traits: AccessibilityTraits = state == .selected ? [.isButton, .isSelected] : .isButton
        let priority = WorkbenchA11y.priority(model.speech.index(b.id), count: model.speech.order.count)
        let problem: String? = model.problems.first { $0.blocks.contains(b.id) }?.message
        let note: String? = model.notes[b.id]
        return v
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityValue(stateWords(state))
            .accessibilityCustomContent("In", ins)
            .accessibilityCustomContent("Out", outs)
            .modifier(ExtraContent(problem: problem, note: note))
            .accessibilityAddTraits(traits)
            .accessibilityIdentifier(b.id)
            .accessibilitySortPriority(priority)
            .accessibilityAction { model.selection = .block(b.id) }
            .accessibilityAction(named: "Move right") { model.selection = .block(b.id); model.nudgeSelection(dx: 8, dy: 0) }
            .accessibilityAction(named: "Move down") { model.selection = .block(b.id); model.nudgeSelection(dx: 0, dy: 8) }
            .accessibilityAction(named: "Delete") { model.selection = .block(b.id); model.deleteSelection() }
    }

    private func stateWords(_ s: BlockState) -> String {
        switch s {
        case .normal: return ""
        case .selected: return "selected"
        case .error: return model.problems.first { $0.blocks.contains(placed.block.id) }.map { "problem: \($0.message)" } ?? "a check fails here"
        case .lit: return "the sample passed through"
        case .wait: return "waiting on a person"
        case .dim: return "not on the current path"
        }
    }

    private func moveGesture(_ id: BlockID) -> some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .named(WorkbenchCanvas.space))
            .onChanged { v in
                let d = CGSize(width: v.translation.width / model.zoom, height: v.translation.height / model.zoom)
                // LAB-2683: a collapsed frame's block drags the whole frame (its members move when the drag ends).
                if let f = FrameCollapse.frame(ofProxy: id) {
                    if model.selection != .frame(f) { model.selection = .frame(f) }
                    model.dragOffset = [id: d]
                    return
                }
                // Dragging one of several selected blocks moves them all; any other block is selected alone.
                if !model.selection.blockIds.contains(id) { model.selection = .block(id) }
                for b in model.selection.blockIds { model.dragOffset[b] = d }
            }
            .onEnded { _ in model.commitMove(id) }
    }

    @ViewBuilder private func port(_ p: OneRoofCore.Port, _ a: PortAnchor, input: Bool) -> some View {
        let live = model.liveWire
        let compatible = input && live.map { $0.from.block != placed.block.id && model.portTypes.feeds($0.type, p.type) } ?? false
        let target = live?.target == PortRef(placed.block.id, p.name)
        PortView(port: p, highlighted: compatible && (target || live != nil), dimmed: live != nil && input && !compatible,
                 warning: model.portWarning(placed.block.id, p.name)?.message)
            .position(x: a.point.x - placed.rect.x, y: a.point.y - placed.rect.y)
            .gesture(input || !interactive ? nil : wireGesture(p, a))
            .accessibilityHidden(true)
    }

    /// Port-to-port wiring (§ 14): a live curve follows the pointer; compatible inputs grow and glow; release on one
    /// within the snap radius makes the wire through the editor (which type-checks again).
    private func wireGesture(_ p: OneRoofCore.Port, _ a: PortAnchor) -> some Gesture {
        let from = PortRef(placed.block.id, p.name)
        return DragGesture(minimumDistance: 1, coordinateSpace: .named(WorkbenchCanvas.space))
            .onChanged { v in
                let g = model.toGraph(v.location)
                let target = model.portTypes.run { model.scene.nearestInput(to: g, from: from, in: model.graph, radius: CanvasMetrics.portSnap / model.zoom) }
                model.liveWire = LiveWire(from: from, type: p.type, start: a.point, normal: a.normal, end: g, target: target)
            }
            .onEnded { _ in
                defer { model.liveWire = nil }
                guard let lw = model.liveWire else { return }
                if let t = lw.target { model.connect(lw.from, t); return }
                // Released on empty canvas (not on a block, not back near the port): the palette, filtered (§ 14).
                let onBlock = model.scene.blocks.contains { $0.rect.contains(lw.end) }
                if !onBlock && lw.end.distance(to: lw.start) > 24 { model.openSearch(releasing: lw.from, type: lw.type, at: lw.end) }
            }
    }
}

/// A problem and a note as custom content (only when there is one), split out to keep the type checker quick.
struct ExtraContent: ViewModifier {
    let problem: String?
    let note: String?
    func body(content: Content) -> some View {
        switch (problem, note) {
        case let (p?, n?): content.accessibilityCustomContent(Text("Problem"), Text(p), importance: .high).accessibilityCustomContent(Text("Note"), Text(n))
        case let (p?, nil): content.accessibilityCustomContent(Text("Problem"), Text(p), importance: .high)
        case let (nil, n?): content.accessibilityCustomContent(Text("Note"), Text(n))
        case (nil, nil): content
        }
    }
}

enum WorkbenchA11y {
    /// Reading order = topological order (§ 14): higher priority is read first, and blocks come before wires.
    static func priority(_ index: Int?, count: Int) -> Double { 10_000 + Double(count - (index ?? count)) }

    /// The order VoiceOver should meet the canvas's elements in: blocks in topological order, then wires in graph
    /// order, then frames (the reading-order test compares the hosted accessibility tree with this).
    static func expectedOrder(_ m: WorkbenchModel) -> [String] {
        let shown = Set(m.scene.blocks.map(\.block.id))
        return m.speech.order.filter { shown.contains($0) } + m.scene.wireOrder + m.graph.frames.filter { m.scene.frames[$0.id] != nil }.map(\.id)
    }

    /// The scene's blocks in reading order (topological, ghosts after).
    static func blocksInReadingOrder(_ m: WorkbenchModel) -> [CanvasScene.PlacedBlock] {
        m.scene.blocks.sorted { a, b in
            let ia = m.speech.index(a.block.id) ?? Int.max, ib = m.speech.index(b.block.id) ?? Int.max
            return ia != ib ? ia < ib : a.block.id < b.block.id
        }
    }

    /// An announcement (§ 14), when the app is running; tests read `WorkbenchModel.announcements` instead.
    static func post(_ s: String) {
        guard let app = NSApp else { return }
        let target: Any = app.keyWindow ?? app.mainWindow ?? app
        NSAccessibility.post(element: target, notification: .announcementRequested,
                             userInfo: [.announcement: s, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }
}

import SwiftUI
import AppKit
import OneRoofCore

// LAB-2592 / LAB-2594 / LAB-2596 · V2 F1 · The canvas (research § 3): one transform for every layer
// (screen = graph × zoom + pan); the dot grid, frames and every wire in ONE `Canvas`; blocks, chips and frame labels
// as views (focus, accessibility, drag), culled to the viewport with level of detail; wire hit-testing through the
// scene's spatial index; palette drops onto the canvas or onto a wire.

struct WorkbenchCanvas: View {
    static let space = "workbench.canvas"
    @Bindable var model: WorkbenchModel
    /// False for snapshots: no gestures, no event catcher, nothing culled away from the picture.
    var interactive = true
    @Environment(\.wbTheme) private var t

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                GridLayer(zoom: model.zoom, pan: model.pan, dot: t.canvasDot)
                WiresLayer(model: model, interactive: interactive)
                RehearseWiresLayer(model: model)   // V2 F4: lit path + ghosted expectation (draws nothing while designing)
                BoundaryWiresLayer(model: model)   // V2 F7: flows out of a restricted zone (nothing when there are none)
                if model.detail > .bars { framesLabels }
                blocks(viewport: geo.size)
                chips
                RehearseChipsLayer(model: model)   // V2 F4: fired wires' condition chips, rehearsed blocks' marks
                RehearseIntakeLayer(model: model)  // LAB-2687: the intake's steps as blocks left of the recipe while rehearsing
                InFlightCanvasLayer(model: model, interactive: interactive)   // V2 F7: budget arcs, inline gate answers, boundary chips
                LiveWireLayer(model: model)
                MarqueeLayer(model: model)
                if model.showsMinimap {
                    MinimapView(model: model, interactive: interactive)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                        .padding(12)
                }
                if model.search != nil {
                    BlockSearchPanel(model: model, interactive: interactive)
                        .frame(maxWidth: .infinity, alignment: .top)
                        .padding(.top, 24)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            .background(t.canvas.color)
            .clipped()
            .contentShape(Rectangle())
            .coordinateSpace(name: Self.space)
            .modifier(CanvasDrops(model: model, enabled: interactive))
            .onAppear { model.viewport = geo.size }
            .onChange(of: geo.size) { _, s in model.viewport = s }
        }
        .modifier(CanvasKeys(model: model, enabled: interactive))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Canvas, \(model.title)")
        .accessibilityIdentifier("workbench.canvas")
        .accessibilityRotor("Steps") {
            ForEach(model.speech.order, id: \.self) { id in AccessibilityRotorEntry(Text(model.graph.block(id)?.label ?? id), id: id) }
        }
        .accessibilityRotor("Gates") {
            ForEach(model.graph.blocks.filter { $0.kind == .gate }, id: \.id) { b in AccessibilityRotorEntry(Text(b.label), id: b.id) }
        }
        .accessibilityRotor("Wires") {
            ForEach(WorkbenchA11y.wireRotor(model), id: \.id) { e in AccessibilityRotorEntry(Text(e.label), id: e.id) }
        }
        .accessibilityRotor("Problems") {
            ForEach(WorkbenchA11y.problemRotor(model), id: \.problem) { e in AccessibilityRotorEntry(Text(e.label), id: e.target) }
        }
    }

    // MARK: Blocks (culled; off-screen blocks stay in the accessibility tree as proxies)

    @ViewBuilder private func blocks(viewport: CGSize) -> some View {
        let vp = CanvasRect(x: -model.pan.width / model.zoom, y: -model.pan.height / model.zoom,
                            width: viewport.width / model.zoom, height: viewport.height / model.zoom)
        // Below 30 % blocks are coloured bars drawn in the wires Canvas (research § 3.2); none are views.
        let shown = model.detail == .bars ? [] : interactive ? model.scene.visible(in: vp) : model.scene.blocks
        let shownIds = Set(shown.map(\.block.id))
        // One list in reading (topological) order: the accessibility tree follows view order, not sort priority
        // (the hosted reading-order test showed it), so the order of this ForEach is the order VoiceOver reads.
        ForEach(WorkbenchA11y.blocksInReadingOrder(model), id: \.block.id) { p in
            if shownIds.contains(p.block.id) {
                let d = model.dragOffset[p.block.id] ?? .zero
                BlockView(placed: p, model: model, interactive: interactive)
                    .scaleEffect(model.zoom, anchor: .topLeading)
                    .crispZoom(model.zoom, size: CGSize(width: p.rect.width, height: p.rect.height))
                    .frame(width: p.rect.width * model.zoom, height: p.rect.height * model.zoom, alignment: .topLeading)
                    .offset(x: (p.rect.x + d.width) * model.zoom + model.pan.width, y: (p.rect.y + d.height) * model.zoom + model.pan.height)
            } else {
                Color.clear.frame(width: 1, height: 1)
                    .accessibilityElement()
                    .accessibilityLabel(model.speech.label(p.block, ghost: p.isGhost))
                    .accessibilityIdentifier(p.block.id)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { model.selection = .block(p.block.id) }
                    .accessibilitySortPriority(WorkbenchA11y.priority(model.speech.index(p.block.id), count: model.speech.order.count))
            }
        }
        // Wires, then frames, after every block (§ 14 reading order).
        A11yTail(model: model)
    }

    // MARK: Condition chips (§ 6.1), hidden below 60 %

    private var chips: some View {
        ForEach(model.scene.wireOrder, id: \.self) { id in
            if let w = model.graph.wire(id), let c = model.scene.curves[id], let text = chipText(w),
               model.detail > .bars, CanvasDetail.showsChip(zoom: model.zoom, red: w.isSendBack || model.problemWires.contains(id)) {
                let sel = model.selection == .wire(id)
                let back = w.isSendBack || model.problemWires.contains(id)
                Text(text)
                    .wbFont(11, .semibold)
                    .foregroundStyle((sel ? t.wireLive : back ? t.wireSendBack : t.text).color)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(t.canvas.color, in: Capsule())
                    .overlay(Capsule().stroke((sel ? t.wireLive : back ? t.wireSendBack : t.separatorStrong).color, lineWidth: sel ? 1.5 : 1))
                    .fixedSize()
                    .position(model.toScreen(model.scene.chipPoint(id, text: text) ?? c.midpoint))   // LAB-2687: clear of blocks
                    .onTapGesture { if interactive { model.selection = .wire(id) } }
                    .accessibilityHidden(true)
            }
        }
    }

    private func chipText(_ w: GraphWire) -> String? {
        // V2 F6: a build place's wire may name its own chip ("77%", "pass", "fail → next method up", "v1 → v2").
        if let c = w.properties["chip"]?.string { return c }
        // V2 F3: the review queue's timeout wire names its SLA.
        if w.source == .gateTimeout { return w.says.map { $0.replacingOccurrences(of: "no answer within ", with: "timeout · ") } ?? "timeout" }
        if w.isSendBack { return (w.when?.chip).map { "\($0) · send back" } ?? "send back" }
        // A red wire also carries a chip (§ 14: never colour alone).
        if model.problemWires.contains(w.id) { return w.when?.chip ?? "problem" }
        return w.when?.chip
    }

    // MARK: Frame labels (§ 7)

    private var framesLabels: some View {
        ForEach(model.graph.frames, id: \.id) { f in
            if let r = model.scene.frames[f.id] {
                let tl = model.toScreen(CanvasPoint(r.x, r.y)), br = model.toScreen(CanvasPoint(r.maxX, r.maxY))
                let budget = f.kind == .budget
                FrameLabel(frame: f, selected: model.selection == .frame(f.id), room: budget ? nil : Double(br.x - tl.x) - 24)
                    .fixedSize()
                    // The budget's label sits top right, the others top left (§ 7).
                    .frame(width: budget ? max(1, br.x - 12) : nil, alignment: .trailing)
                    .offset(x: budget ? 0 : tl.x + 12, y: tl.y - 10)
                    .onTapGesture { if interactive { model.selection = .frame(f.id) } }
                    .accessibilityHidden(true)   // read from A11yTail, after the blocks and wires
            }
        }
    }
}

struct FrameLabel: View {
    let frame: GraphFrame
    let selected: Bool
    /// LAB-2788 · the frame's width on screen less its margins: a title wider than that uses the frame's `short` title,
    /// (kept whole), else is cut with "…" when it has none, so a wide canvas at fit zoom keeps its labels in bounds. nil = never shortened.
    var room: Double? = nil
    @Environment(\.wbTheme) private var t

    /// About how wide a 10-pt bold label is (SF Pro caps average ≈ 6.6 pt a character, plus the padding).
    static func estimatedWidth(_ s: String) -> Double { Double(s.count) * 6.6 + 14 }

    /// The label that fits `room`: the title, else the frame's short title (kept whole: it is already the fewest words
    /// that say it), else a title with no short form cut with "…" (never under four characters).
    static func fitted(_ f: GraphFrame, room: Double?) -> String {
        let full = text(f)
        guard let room, estimatedWidth(full) > room else { return full }
        if let short = f.properties["short"]?.string { return short }
        let short = full
        let n = max(4, Int((room - 14) / 6.6) - 1)
        return short.count > n ? String(short.prefix(n)).trimmingCharacters(in: CharacterSet(charactersIn: " ·")) + "…" : short
    }

    static func text(_ f: GraphFrame) -> String {
        // V2 F6: a build place's lane or zone may carry its own title ("PINNED PARTS", "COMPUTE · THIS MAC · LOCAL").
        if let title = f.properties["title"]?.string { return title }
        switch f.kind {
        case .budget:
            var parts = ["BUDGET"]
            if let m = f.budget?.minutes { parts.append(m < 1 ? "\(Int(m * 60)) S" : "\(m.formatted()) MIN") }
            if let d = f.budget?.perCaseDollars { parts.append("$\(String(format: "%.2f", d)) A CASE") }
            if let d = f.budget?.dollars { parts.append("$\(d.formatted())") }
            if let r = f.budget?.rounds { parts.append("\(r) ROUND\(r == 1 ? "" : "S")") }
            return parts.joined(separator: " · ")
        case .pattern: return "PATTERN · \((f.pattern ?? f.id).uppercased())"
        case .lane:
            // V2 F3: an async lane shows its chunk dial ("ASYNC · 8 PAGES · 1 OVERLAP").
            if let a = f.properties["async"] {
                let chunk = a["chunk"]?.double.map { Int($0) } ?? 1, overlap = a["overlap"]?.double.map { Int($0) } ?? 0
                return "ASYNC · \(chunk) \((a["unit"]?.string ?? "items").uppercased()) · \(overlap) OVERLAP"
            }
            return "LANE · \(f.id.replacingOccurrences(of: "lane:", with: "").replacingOccurrences(of: "group:", with: "").uppercased())"
        case .zone: return "ZONE · \((f.dataClass?.rawValue ?? "data").uppercased())"
        }
    }

    var body: some View {
        let budget = frame.kind == .budget
        let zone = frame.kind == .zone ? t.zone(frame.dataClass) : nil
        Text(Self.fitted(frame, room: room))
            .wbFont(10, .bold)
            .foregroundStyle(budget ? t.canvas.color : zone?.ink.color ?? t.text2.color)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(budget ? t.frameBudget.color : t.canvas.color, in: RoundedRectangle(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(selected ? t.wireLive.color : budget ? Color.clear : zone?.edge.color ?? t.framePattern.color, lineWidth: selected ? 2 : 1))
    }
}

// MARK: - Layers drawn in one Canvas each

/// The dot grid, in screen space (sharp at every zoom; uses rect batching instead of per-dot ellipses, LAB-3129).
struct GridLayer: View {
    let zoom: Double
    let pan: CGSize
    let dot: RGB
    var body: some View {
        Canvas { ctx, size in
            var step = 16 * zoom
            while step < 14 { step *= 2 }
            let x0 = pan.width.truncatingRemainder(dividingBy: step), y0 = pan.height.truncatingRemainder(dividingBy: step)
            let startX = x0 < 0 ? x0 + step : x0
            let startY = y0 < 0 ? y0 + step : y0
            let cols = max(0, Int((size.width - startX) / step) + 1)
            let rows = max(0, Int((size.height - startY) / step) + 1)
            var rects: [CGRect] = []
            rects.reserveCapacity(cols * rows)
            var y = startY
            while y < size.height {
                var x = startX
                while x < size.width {
                    rects.append(CGRect(x: x - 0.75, y: y - 0.75, width: 1.5, height: 1.5))
                    x += step
                }
                y += step
            }
            var p = Path()
            p.addRects(rects)
            ctx.fill(p, with: .color(dot.color))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Frames' outlines and every wire, in one pass (research § 3.1). Clicks hit-test the wire index; drops land here.
struct WiresLayer: View {
    @Bindable var model: WorkbenchModel
    var interactive: Bool
    @Environment(\.wbTheme) private var t
    @State private var marqueeStart: CanvasPoint?
    /// The frame a drag started on (it moves with its members); nil while the drag draws the marquee.
    @State private var draggedFrame: FrameID?

    var body: some View {
        Canvas { ctx, _ in
            ctx.concatenate(CGAffineTransform(translationX: model.pan.width, y: model.pan.height).scaledBy(x: model.zoom, y: model.zoom))
            drawFrames(&ctx)
            if model.detail == .bars { drawBars(&ctx) } else { drawWires(&ctx) }
        }
        .contentShape(Rectangle())
        .gesture(interactive ? marqueeGesture : nil)
        .simultaneousGesture(interactive ? SpatialTapGesture(coordinateSpace: .named(WorkbenchCanvas.space)).onEnded { v in
            let g = model.toGraph(v.location)
            let shift = NSEvent.modifierFlags.contains(.shift)
            if model.detail == .bars, let b = model.scene.blocks.last(where: { $0.rect.contains(g) }) { model.click(block: b.block.id, extend: shift) }
            else if let w = model.scene.index.hit(g, tolerance: CanvasMetrics.wireHitTolerance / model.zoom) { model.selection = .wire(w) }
            else if let f = frameHit(g) { model.selection = .frame(f) }
            else if !shift { model.selection = .none }
        } : nil)
        .accessibilityHidden(true)   // its wires are read from A11yTail, after the blocks
    }

    /// A drag on empty canvas draws the marquee (⇧ adds to the selection); two-finger scroll pans instead.
    /// A drag that starts inside a frame moves the frame with every block in it (⌥ draws the marquee there instead).
    private var marqueeGesture: some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named(WorkbenchCanvas.space))
            .onChanged { v in
                if marqueeStart == nil, draggedFrame == nil, !NSEvent.modifierFlags.contains(.option),
                   let f = frameHit(model.toGraph(v.startLocation)) {
                    draggedFrame = f
                    model.selection = .frame(f)
                }
                if let f = draggedFrame, let frame = model.graph.frame(f) {
                    let d = CGSize(width: v.translation.width / model.zoom, height: v.translation.height / model.zoom)
                    for m in frame.members { model.dragOffset[m] = d }
                    return
                }
                let a = marqueeStart ?? model.toGraph(v.startLocation)
                marqueeStart = a
                let b = model.toGraph(v.location)
                model.marquee = CanvasRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
            }
            .onEnded { v in
                if let f = draggedFrame {
                    draggedFrame = nil
                    model.dragOffset = [:]
                    model.moveFrame(f, dx: v.translation.width / model.zoom, dy: v.translation.height / model.zoom)
                    return
                }
                if let r = model.marquee { model.select(in: r, extend: NSEvent.modifierFlags.contains(.shift)) }
                model.marquee = nil; marqueeStart = nil
            }
    }

    private func frameHit(_ g: CanvasPoint) -> FrameID? {
        // The smallest frame under the pointer (a pattern inside a budget).
        model.graph.frames.compactMap { f in model.scene.frames[f.id].map { (f.id, $0) } }
            .filter { $0.1.contains(g) }
            .min { $0.1.width * $0.1.height < $1.1.width * $1.1.height }?.0
    }

    private func drawFrames(_ ctx: inout GraphicsContext) {
        for f in model.graph.frames {
            guard let r = model.scene.frames[f.id] else { continue }
            // A frame being dragged (all its members carry the same offset) is drawn where it will land.
            let d = f.members.first.flatMap { m in model.dragOffset[m].flatMap { o in f.members.allSatisfy { model.dragOffset[$0] == o } ? o : nil } } ?? .zero
            let path = Path(roundedRect: CGRect(x: r.x + d.width, y: r.y + d.height, width: r.width, height: r.height), cornerRadius: 12)
            let sel = model.selection == .frame(f.id)
            switch f.kind {
            case .budget:
                ctx.stroke(path, with: .color((sel ? t.wireLive : t.frameBudget).color), lineWidth: sel ? 2.5 : 1.5)
            case .pattern:
                ctx.fill(path, with: .color(t.framePatternFill.color))
                ctx.stroke(path, with: .color((sel ? t.wireLive : t.framePattern).color), style: StrokeStyle(lineWidth: sel ? 2 : 1.2, dash: [5, 4]))
            case .lane:
                ctx.fill(path, with: .color(t.frameLane.color.opacity(0.25)))
                ctx.stroke(path, with: .color((sel ? t.wireLive : t.frameLane).color), lineWidth: 1)
            case .zone:
                let z = t.zone(f.dataClass)
                ctx.fill(path, with: .color(z.fill.color))
                ctx.stroke(path, with: .color((sel ? t.wireLive : z.edge).color), style: StrokeStyle(lineWidth: sel ? 2.5 : 1.5, dash: [10, 3, 2, 3]))
            }
        }
    }

    /// Below 30 %: each block is a bar in its kind's colour (selection and problems ring it), frames stay; wires and
    /// labels go (research § 3.2).
    private func drawBars(_ ctx: inout GraphicsContext) {
        let problems = model.problemBlocks
        for p in model.scene.blocks {
            let r = CGRect(x: p.rect.x, y: p.rect.y + 14, width: p.rect.width, height: p.rect.height - 28)
            let c = t.block(p.block.kind, ghost: p.isGhost)
            let path = Path(roundedRect: r, cornerRadius: 6)
            ctx.fill(path, with: .color((p.isGhost ? c.fill : c.border).color))
            let state = model.state(of: p.block.id)
            if let ring = (state == .lit ? model.heat[p.block.id].map { t.heat($0) } : nil) ?? t.ring(state) ?? (problems.contains(p.block.id) ? t.ring(.error) : nil) {
                ctx.stroke(Path(roundedRect: r.insetBy(dx: -4, dy: -4), cornerRadius: 9), with: .color(ring.color), lineWidth: 6)
            } else if p.isGhost {
                ctx.stroke(path, with: .color(c.border.color), style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
            }
        }
    }

    /// The curve with any block being dragged moved along (the graph is not touched until the drag ends).
    private func curve(_ w: GraphWire) -> WireCurve? {
        guard var c = model.scene.curves[w.id] else { return nil }
        if let d = model.dragOffset[w.from.block] { c.p0 = c.p0 + CanvasPoint(d.width, d.height); c.c1 = c.c1 + CanvasPoint(d.width, d.height) }
        if let d = model.dragOffset[w.to.block] { c.p1 = c.p1 + CanvasPoint(d.width, d.height); c.c2 = c.c2 + CanvasPoint(d.width, d.height) }
        return c
    }

    private func drawWires(_ ctx: inout GraphicsContext) {
        let ghosts = Set(model.graph.ghosts.map(\.id) + model.layout.ghosts.map(\.id))
        let bad = model.problemWires
        for id in model.scene.wireOrder {
            guard let w = model.graph.wire(id), let c = curve(w) else { continue }
            var p = Path()
            p.move(to: c.p0.cg); p.addCurve(to: c.p1.cg, control1: c.c1.cg, control2: c.c2.cg)
            let sel = model.selection == .wire(id)
            let ghost = ghosts.contains(w.from.block) || ghosts.contains(w.to.block)
            let timeout = w.source == .gateTimeout
            let colour: RGB = sel ? t.wireLive : (w.isSendBack || bad.contains(id)) ? t.wireSendBack : ghost ? t.wireGhost : timeout ? t.mockInk : t.wireForward
            let width = sel ? 2.5 : bad.contains(id) ? 2.2 : 1.8
            let dash: [CGFloat] = (w.isSendBack || ghost) ? [5, 4] : timeout ? [2, 3] : []
            ctx.stroke(p, with: .color(colour.color), style: StrokeStyle(lineWidth: width, lineCap: .round, dash: dash))
            arrow(&ctx, c, colour)
        }
    }

    private func arrow(_ ctx: inout GraphicsContext, _ c: WireCurve, _ colour: RGB) {
        var d = c.tangent(at: 0.98)
        let len = (d.x * d.x + d.y * d.y).squareRoot()
        guard len > 0.001 else { return }
        d = d * (1 / len)
        let n = CanvasPoint(-d.y, d.x)
        let tip = c.p1, base = tip - d * 9
        var p = Path()
        p.move(to: tip.cg); p.addLine(to: (base + n * 4.5).cg); p.addLine(to: (base - n * 4.5).cg); p.closeSubpath()
        ctx.fill(p, with: .color(colour.color))
    }
}

/// The wires and frames as accessibility elements, placed after the blocks in view order so VoiceOver reads blocks
/// (topological), then wires (graph order, with conditions), then frames. Activating one selects it.
struct A11yTail: View {
    @Bindable var model: WorkbenchModel
    var body: some View {
        Color.clear.frame(width: 1, height: 1)
            .allowsHitTesting(false)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Wires and frames")
            .accessibilityChildren {
                ForEach(model.scene.wireOrder, id: \.self) { id in
                    if let w = model.graph.wire(id) {
                        Color.clear
                            .accessibilityLabel(model.speech.wire(w))
                            .accessibilityIdentifier(id)
                            .accessibilityAddTraits(model.selection == .wire(id) ? [.isButton, .isSelected] : .isButton)
                            .accessibilityAction { model.selection = .wire(id) }
                    }
                }
                ForEach(model.graph.frames.filter { model.scene.frames[$0.id] != nil }, id: \.id) { f in
                    Color.clear
                        .accessibilityLabel("Frame, \(FrameLabel.text(f).lowercased()), \(f.members.count) blocks")
                        .accessibilityIdentifier(f.id)
                        .accessibilityAddTraits(model.selection == .frame(f.id) ? [.isButton, .isSelected] : .isButton)
                        .accessibilityAction { model.selection = .frame(f.id) }
                }
            }
            .accessibilitySortPriority(2)
    }
}

/// The marquee rectangle, in its own Canvas so nothing else redraws while it grows.
struct MarqueeLayer: View {
    @Bindable var model: WorkbenchModel
    @Environment(\.wbTheme) private var t
    var body: some View {
        Canvas { ctx, _ in
            guard let r = model.marquee else { return }
            let a = model.toScreen(CanvasPoint(r.x, r.y))
            let rect = CGRect(x: a.x, y: a.y, width: r.width * model.zoom, height: r.height * model.zoom)
            ctx.fill(Path(rect), with: .color(t.marqueeFill.color))
            ctx.stroke(Path(rect), with: .color(t.marqueeEdge.color), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The wire being dragged from a port, in its own Canvas so the rest never redraws for it.
struct LiveWireLayer: View {
    @Bindable var model: WorkbenchModel
    @Environment(\.wbTheme) private var t
    var body: some View {
        Canvas { ctx, _ in
            guard let lw = model.liveWire else { return }
            ctx.concatenate(CGAffineTransform(translationX: model.pan.width, y: model.pan.height).scaledBy(x: model.zoom, y: model.zoom))
            let end = lw.target.flatMap { model.scene.placed($0.block)?.inputs[$0.port] }
            let b = end ?? PortAnchor(point: lw.end, normal: CanvasPoint(-lw.normal.x, 0), type: .untyped)
            let c = WireCurve.between(PortAnchor(point: lw.start, normal: lw.normal, type: lw.type), b, sendBack: false)
            var p = Path()
            p.move(to: c.p0.cg); p.addCurve(to: c.p1.cg, control1: c.c1.cg, control2: c.c2.cg)
            ctx.stroke(p, with: .color(t.wireLive.color), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: end == nil ? [4, 3] : []))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - CanvasHost: trackpad and mouse

/// The canvas plus an AppKit catcher for two-finger pan, ⌘-scroll zoom and pinch (research § 3.3: SwiftUI on macOS 14
/// has no scroll-wheel modifier for an arbitrary view).
public struct CanvasHost: View {
    @Bindable var model: WorkbenchModel
    public var id: String?
    public init(model: WorkbenchModel, id: String? = nil) { self.model = model; self.id = id }
    public var body: some View {
        WorkbenchCanvas(model: model)
            .background(ScrollZoomCatcher(
                id: id,
                onScroll: { delta, at, zoomKey in
                    if zoomKey {
                        let clamped = max(-35.0, min(35.0, Double(delta.height)))
                        model.zoom(by: Foundation.exp(clamped * 0.008), around: at)
                    } else {
                        model.pan(by: delta)
                    }
                },
                onMagnify: { m, at in model.zoom(by: 1 + m, around: at) }))
    }
}

public struct ScrollZoomCatcher: NSViewRepresentable {
    public var id: String?
    public var shouldConsumeScroll: ((CGSize, Bool) -> Bool)?
    public var onScroll: (CGSize, CGPoint, Bool) -> Void
    public var onMagnify: (Double, CGPoint) -> Void

    public init(
        id: String? = nil,
        shouldConsumeScroll: ((CGSize, Bool) -> Bool)? = nil,
        onScroll: @escaping (CGSize, CGPoint, Bool) -> Void,
        onMagnify: @escaping (Double, CGPoint) -> Void
    ) {
        self.id = id
        self.shouldConsumeScroll = shouldConsumeScroll
        self.onScroll = onScroll
        self.onMagnify = onMagnify
    }

    public func makeNSView(context: Context) -> CatcherView {
        let v = CatcherView()
        v.identifier = id.map { NSUserInterfaceItemIdentifier($0) }
        v.shouldConsumeScroll = shouldConsumeScroll
        v.onScroll = onScroll
        v.onMagnify = onMagnify
        return v
    }
    public func updateNSView(_ v: CatcherView, context: Context) {
        v.identifier = id.map { NSUserInterfaceItemIdentifier($0) }
        v.shouldConsumeScroll = shouldConsumeScroll
        v.onScroll = onScroll
        v.onMagnify = onMagnify
    }

    public final class CatcherView: NSView {
        public var shouldConsumeScroll: ((CGSize, Bool) -> Bool)?
        public var onScroll: ((CGSize, CGPoint, Bool) -> Void)?
        public var onMagnify: ((Double, CGPoint) -> Void)?
        private var monitor: Any?
        public override var isFlipped: Bool { true }
        /// Clicks pass through to the SwiftUI layers; only scroll and magnify events are taken, by a local monitor.
        public override func hitTest(_ point: NSPoint) -> NSView? { nil }

        public override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let m = monitor { NSEvent.removeMonitor(m); monitor = nil }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .magnify]) { [weak self] e in
                guard let self, e.window === self.window, !self.isHiddenOrHasHiddenAncestor else { return e }
                let p = self.convert(e.locationInWindow, from: nil)
                guard self.bounds.contains(p) else { return e }
                switch e.type {
                case .scrollWheel:
                    let k = e.hasPreciseScrollingDeltas ? 1.0 : 10.0
                    let delta = CGSize(width: e.scrollingDeltaX * k, height: e.scrollingDeltaY * k)
                    // LAB-3129: physical mouse wheels (raw or smooth-scroll without trackpad gesture phases) zoom
                    // directly around the pointer; trackpad two-finger swipes pan, and ⌘/⌥-scroll or pinch zooms.
                    let isMouseWheel = !e.hasPreciseScrollingDeltas || (e.phase.isEmpty && e.momentumPhase.isEmpty)
                    let zoomKey = isMouseWheel || e.modifierFlags.contains(.command) || e.modifierFlags.contains(.option)
                    if let check = self.shouldConsumeScroll, !check(delta, zoomKey) { return e }
                    self.onScroll?(delta, p, zoomKey)
                case .magnify:
                    self.onMagnify?(e.magnification, p)
                default: return e
                }
                return nil
            }
        }

        deinit { if let m = monitor { NSEvent.removeMonitor(m) } }
    }
}

/// Keyboard on the canvas (§ 14): arrows move the selection 8 pt, ⇧ arrows 40 pt; ⌥→ / ⌥↓ wire to the next block;
/// Delete removes; Esc clears. (⌘K, ⌘⇧Y, ⌘', ⌥⌘0 and ⌘A are window shortcuts in `WorkbenchShortcuts`.) Only
/// when interactive: focus is backed by a platform view, which ImageRenderer cannot draw.
struct CanvasKeys: ViewModifier {
    @Bindable var model: WorkbenchModel
    var enabled: Bool
    @FocusState private var focused: Bool
    func body(content: Content) -> some View {
        if !enabled { content } else {
            content
                .focusable()
                .focusEffectDisabled()
                .focused($focused)
                .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .delete, .deleteForward, .escape]) { press in
                    guard model.search == nil else { return .ignored }
                    let step = press.modifiers.contains(.shift) ? 40.0 : 8.0
                    // ⌥→ / ⌥↓ wire the selected block to the next one (§ 14).
                    if press.modifiers.contains(.option) {
                        switch press.key {
                        case .rightArrow: model.wireToNeighbour(.right); return .handled
                        case .downArrow: model.wireToNeighbour(.down); return .handled
                        default: return .ignored
                        }
                    }
                    switch press.key {
                    case .leftArrow: model.nudgeSelection(dx: -step, dy: 0)
                    case .rightArrow: model.nudgeSelection(dx: step, dy: 0)
                    case .upArrow: model.nudgeSelection(dx: 0, dy: -step)
                    case .downArrow: model.nudgeSelection(dx: 0, dy: step)
                    case .delete, .deleteForward: model.deleteSelection()
                    case .escape: model.selection = .none
                    default: return .ignored
                    }
                    return .handled
                }
                .simultaneousGesture(TapGesture().onEnded { focused = true })
        }
    }
}


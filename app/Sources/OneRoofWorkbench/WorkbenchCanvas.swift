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
                framesLabels
                blocks(viewport: geo.size)
                if model.zoom >= 0.6 { chips }
                LiveWireLayer(model: model)
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            .background(t.canvas.color)
            .clipped()
            .coordinateSpace(name: Self.space)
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
    }

    // MARK: Blocks (culled; off-screen blocks stay in the accessibility tree as proxies)

    @ViewBuilder private func blocks(viewport: CGSize) -> some View {
        let vp = CanvasRect(x: -model.pan.width / model.zoom, y: -model.pan.height / model.zoom,
                            width: viewport.width / model.zoom, height: viewport.height / model.zoom)
        let shown = interactive ? model.scene.visible(in: vp) : model.scene.blocks
        let shownIds = Set(shown.map(\.block.id))
        ForEach(shown, id: \.block.id) { p in
            let d = model.dragOffset[p.block.id] ?? .zero
            BlockView(placed: p, model: model, interactive: interactive)
                .scaleEffect(model.zoom, anchor: .topLeading)
                .frame(width: p.rect.width * model.zoom, height: p.rect.height * model.zoom, alignment: .topLeading)
                .offset(x: (p.rect.x + d.width) * model.zoom + model.pan.width, y: (p.rect.y + d.height) * model.zoom + model.pan.height)
        }
        ForEach(model.scene.blocks.filter { !shownIds.contains($0.block.id) }, id: \.block.id) { p in
            Color.clear.frame(width: 1, height: 1)
                .accessibilityElement()
                .accessibilityLabel(model.speech.label(p.block, ghost: p.isGhost))
                .accessibilityIdentifier(p.block.id)
                .accessibilitySortPriority(WorkbenchA11y.priority(model.speech.index(p.block.id), count: model.speech.order.count))
        }
    }

    // MARK: Condition chips (§ 6.1), hidden below 60 %

    private var chips: some View {
        ForEach(model.scene.wireOrder, id: \.self) { id in
            if let w = model.graph.wire(id), let c = model.scene.curves[id], let text = chipText(w) {
                let sel = model.selection == .wire(id)
                let back = w.isSendBack
                Text(text)
                    .wbFont(11, .semibold)
                    .foregroundStyle((sel ? t.wireLive : back ? t.wireSendBack : t.text).color)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(t.canvas.color, in: Capsule())
                    .overlay(Capsule().stroke((sel ? t.wireLive : back ? t.wireSendBack : t.separatorStrong).color, lineWidth: sel ? 1.5 : 1))
                    .fixedSize()
                    .position(model.toScreen(c.midpoint))
                    .onTapGesture { if interactive { model.selection = .wire(id) } }
                    .accessibilityHidden(true)
            }
        }
    }

    private func chipText(_ w: GraphWire) -> String? {
        if w.isSendBack { return (w.when?.chip).map { "\($0) · send back" } ?? "send back" }
        return w.when?.chip
    }

    // MARK: Frame labels (§ 7)

    private var framesLabels: some View {
        ForEach(model.graph.frames, id: \.id) { f in
            if let r = model.scene.frames[f.id] {
                let tl = model.toScreen(CanvasPoint(r.x, r.y)), br = model.toScreen(CanvasPoint(r.maxX, r.maxY))
                let budget = f.kind == .budget
                FrameLabel(frame: f, selected: model.selection == .frame(f.id))
                    .fixedSize()
                    // The budget's label sits top right, the others top left (§ 7).
                    .frame(width: budget ? max(1, br.x - 12) : nil, alignment: .trailing)
                    .offset(x: budget ? 0 : tl.x + 12, y: tl.y - 10)
                    .onTapGesture { if interactive { model.selection = .frame(f.id) } }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Frame, \(FrameLabel.text(f).lowercased()), \(f.members.count) blocks")
                    .accessibilityIdentifier(f.id)
                    .accessibilitySortPriority(1)
            }
        }
    }
}

struct FrameLabel: View {
    let frame: GraphFrame
    let selected: Bool
    @Environment(\.wbTheme) private var t

    static func text(_ f: GraphFrame) -> String {
        switch f.kind {
        case .budget:
            var parts = ["BUDGET"]
            if let m = f.budget?.minutes { parts.append(m < 1 ? "\(Int(m * 60)) S" : "\(m.formatted()) MIN") }
            if let d = f.budget?.perCaseDollars { parts.append("$\(String(format: "%.2f", d)) A CASE") }
            if let d = f.budget?.dollars { parts.append("$\(d.formatted())") }
            if let r = f.budget?.rounds { parts.append("\(r) ROUND\(r == 1 ? "" : "S")") }
            return parts.joined(separator: " · ")
        case .pattern: return "PATTERN · \((f.pattern ?? f.id).uppercased())"
        case .lane: return "LANE · \(f.id.uppercased())"
        }
    }

    var body: some View {
        let budget = frame.kind == .budget
        Text(Self.text(frame))
            .wbFont(10, .bold)
            .foregroundStyle(budget ? t.canvas.color : t.text2.color)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(budget ? t.frameBudget.color : t.canvas.color, in: RoundedRectangle(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(selected ? t.wireLive.color : budget ? Color.clear : t.framePattern.color, lineWidth: selected ? 2 : 1))
    }
}

// MARK: - Layers drawn in one Canvas each

/// The dot grid, in screen space (sharp at every zoom).
struct GridLayer: View {
    let zoom: Double
    let pan: CGSize
    let dot: RGB
    var body: some View {
        Canvas { ctx, size in
            var step = 16 * zoom
            while step < 10 { step *= 2 }
            let x0 = pan.width.truncatingRemainder(dividingBy: step), y0 = pan.height.truncatingRemainder(dividingBy: step)
            var p = Path()
            var y = y0 < 0 ? y0 + step : y0
            while y < size.height {
                var x = x0 < 0 ? x0 + step : x0
                while x < size.width { p.addEllipse(in: CGRect(x: x - 0.75, y: y - 0.75, width: 1.5, height: 1.5)); x += step }
                y += step
            }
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

    var body: some View {
        Canvas { ctx, _ in
            ctx.concatenate(CGAffineTransform(translationX: model.pan.width, y: model.pan.height).scaledBy(x: model.zoom, y: model.zoom))
            drawFrames(&ctx)
            drawWires(&ctx)
        }
        .contentShape(Rectangle())
        .gesture(interactive ? SpatialTapGesture(coordinateSpace: .named(WorkbenchCanvas.space)).onEnded { v in
            let g = model.toGraph(v.location)
            if let w = model.scene.index.hit(g, tolerance: CanvasMetrics.wireHitTolerance / model.zoom) { model.selection = .wire(w) }
            else if let f = frameHit(g) { model.selection = .frame(f) }
            else { model.selection = .none }
        } : nil)
        .modifier(PaletteDrop(model: model, enabled: interactive))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Wires")
        .accessibilityChildren {
            ForEach(model.scene.wireOrder, id: \.self) { id in
                if let w = model.graph.wire(id) {
                    Color.clear
                        .accessibilityLabel(model.speech.wire(w))
                        .accessibilityIdentifier(id)
                        .accessibilityAddTraits(model.selection == .wire(id) ? [.isButton, .isSelected] : .isButton)
                }
            }
        }
        .accessibilitySortPriority(2)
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
            let path = Path(roundedRect: CGRect(x: r.x, y: r.y, width: r.width, height: r.height), cornerRadius: 12)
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
        let ghosts = Set(model.graph.ghosts.map(\.id))
        for id in model.scene.wireOrder {
            guard let w = model.graph.wire(id), let c = curve(w) else { continue }
            var p = Path()
            p.move(to: c.p0.cg); p.addCurve(to: c.p1.cg, control1: c.c1.cg, control2: c.c2.cg)
            let sel = model.selection == .wire(id)
            let ghost = ghosts.contains(w.from.block) || ghosts.contains(w.to.block)
            let colour: RGB = sel ? t.wireLive : w.isSendBack ? t.wireSendBack : ghost ? t.wireGhost : t.wireForward
            let width = sel ? 2.5 : 1.8
            let dash: [CGFloat] = (w.isSendBack || ghost) ? [5, 4] : []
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
    public init(model: WorkbenchModel) { self.model = model }
    public var body: some View {
        WorkbenchCanvas(model: model)
            .background(ScrollZoomCatcher(
                onScroll: { delta, at, zoomKey in
                    if zoomKey { model.zoom(by: Foundation.exp(Double(delta.height) * 0.01), around: at) } else { model.pan(by: delta) }
                },
                onMagnify: { m, at in model.zoom(by: 1 + m, around: at) }))
    }
}

struct ScrollZoomCatcher: NSViewRepresentable {
    var onScroll: (CGSize, CGPoint, Bool) -> Void
    var onMagnify: (Double, CGPoint) -> Void

    func makeNSView(context: Context) -> CatcherView {
        let v = CatcherView(); v.onScroll = onScroll; v.onMagnify = onMagnify; return v
    }
    func updateNSView(_ v: CatcherView, context: Context) { v.onScroll = onScroll; v.onMagnify = onMagnify }

    final class CatcherView: NSView {
        var onScroll: ((CGSize, CGPoint, Bool) -> Void)?
        var onMagnify: ((Double, CGPoint) -> Void)?
        private var monitor: Any?
        override var isFlipped: Bool { true }
        /// Clicks pass through to the SwiftUI layers; only scroll and magnify events are taken, by a local monitor.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let m = monitor { NSEvent.removeMonitor(m); monitor = nil }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .magnify]) { [weak self] e in
                guard let self, e.window === self.window else { return e }
                let p = self.convert(e.locationInWindow, from: nil)
                guard self.bounds.contains(p) else { return e }
                switch e.type {
                case .scrollWheel:
                    let k = e.hasPreciseScrollingDeltas ? 1.0 : 10.0
                    self.onScroll?(CGSize(width: e.scrollingDeltaX * k, height: e.scrollingDeltaY * k), p, e.modifierFlags.contains(.command))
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

/// Keyboard on the canvas (§ 14): arrows move the selection 8 pt, ⇧ arrows 40 pt; Delete removes; Esc clears. Only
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
                    let step = press.modifiers.contains(.shift) ? 40.0 : 8.0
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

/// Palette drops (§ 16): on a wire within 12 pt the block is inserted, elsewhere added. Only when interactive.
struct PaletteDrop: ViewModifier {
    @Bindable var model: WorkbenchModel
    var enabled: Bool
    func body(content: Content) -> some View {
        if !enabled { content } else {
            content.dropDestination(for: BlockTemplateDrag.self) { items, location in
                guard let first = items.first else { return false }
                return model.drop(first.template, atScreen: location)
            }
        }
    }
}

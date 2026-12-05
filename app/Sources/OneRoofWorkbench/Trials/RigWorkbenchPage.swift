import SwiftUI
import OneRoofCore

// LAB-2706 · LAB-2707 · LAB-2708 · Trials T2b–T2d · the Rig tab (design 08_trials § 5.2, handoff screen 02_rig): the
// palette (the system by place, around the system, probes, faults, scenarios), the rig file's header (Pull in from the
// project, Tidy layout, Graph | YAML), the canvas (lanes, place / probe / fault blocks with PASS and FAIL tags, contract
// wires, every X problem drawn on the blocks and wires it names), the inspector (the contract inspector on a wire, a
// block's facts, the invariants panel, the cross-place checks) and the run bar. Colours come from theme tokens only
// (`ThemeTokens.rig(_:)`); glyphs are SF Symbols.

struct RigWorkbenchPage: View {
    @Bindable var trials: TrialsPlaceModel
    var snapshot = false
    @Environment(\.wbTheme) private var t

    var body: some View {
        Group {
            if let rig = trials.rig, rig.board != nil {
                RigWorkbenchBody(rig: rig, trials: trials, snapshot: snapshot)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text("RIG").wbFont(11, .bold).foregroundStyle(t.text2.color)
                    Text(trials.rig?.message ?? trials.message ?? "Reading the rig…").wbFont(13).foregroundStyle(t.text2.color)
                }
                .padding(32).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .onAppear { trials.openRig() }
            }
        }
    }
}

struct RigWorkbenchBody: View {
    @Bindable var rig: RigWorkbenchModel
    let trials: TrialsPlaceModel
    var snapshot: Bool
    @Environment(\.wbTheme) private var t

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                RigPalette(board: rig.board!, scrolls: !snapshot).frame(width: 236).frame(minHeight: 0, maxHeight: .infinity, alignment: .top).clipped()
                Divider()
                VStack(alignment: .leading, spacing: 12) {
                    header
                    if rig.showsYAML {
                        Scrolling(enabled: !snapshot) {
                            Text(rig.yaml).wbFont(11.5, mono: true).foregroundStyle(t.text.color).textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading).padding(14)
                        }
                        .background(t.canvas.color, in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(t.separator.color, lineWidth: 1))
                    } else {
                        intro
                        RigCanvas(model: rig, interactive: !snapshot)
                            .background(t.canvas.color, in: RoundedRectangle(cornerRadius: 12))
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(t.separator.color, lineWidth: 1))
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        footnote
                    }
                }
                .padding(.horizontal, 18).padding(.vertical, 14)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                Divider()
                RigInspector(rig: rig, scrolls: !snapshot).frame(width: 312).frame(minHeight: 0, maxHeight: .infinity, alignment: .top).clipped()
            }
            runBar
        }
    }

    private var header: some View {
        let b = rig.board!
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text(Rig.file).wbFont(15, .semibold, mono: true).foregroundStyle(t.text.color)
                Text("RIG").wbFont(10, .bold).foregroundStyle(t.canvas.color)
                    .padding(.horizontal, 6).padding(.vertical, 2).background(t.text.color, in: RoundedRectangle(cornerRadius: 4))
                Text(b.countLine).wbFont(12.5).foregroundStyle(t.text2.color).lineLimit(1)
                if !b.rigOnDisk { TrialsPill(text: "not pulled in yet", kind: .amber) }
                Spacer(minLength: 0)
            }
            HStack(spacing: 8) {
                TrialsButton(title: "Pull in from the project", interactive: !snapshot) { rig.pullIn() }
                    .accessibilityIdentifier("rig.pull")
                TrialsButton(title: "Tidy layout", interactive: !snapshot) { rig.tidy() }
                    .accessibilityIdentifier("rig.tidy")
                segment
                Spacer(minLength: 0)
                if let m = rig.message { Text(m).wbFont(11.5).foregroundStyle(t.text2.color).lineLimit(1).accessibilityIdentifier("rig.message") }
            }
        }
    }

    private var segment: some View {
        HStack(spacing: 0) {
            ForEach(["Graph", "YAML"], id: \.self) { s in
                let on = (s == "YAML") == rig.showsYAML
                let label = Text(s).wbFont(12, .semibold).foregroundStyle((on ? t.canvas : t.text).color)
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(on ? t.text.color : .clear, in: RoundedRectangle(cornerRadius: 6))
                if snapshot { label } else {
                    Button { rig.showsYAML = s == "YAML" } label: { label }.buttonStyle(.plain)
                        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
                        .accessibilityIdentifier("rig.view.\(s.lowercased())")
                }
            }
        }
        .padding(2)
        .background(t.control.color, in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(t.separator.color, lineWidth: 1))
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Stitch the system once.").wbFont(13, .semibold).foregroundStyle(t.text.color)
            Text("Each place is the map's own part at its current version; cast sits on the gates, stand-ins on the writes, probes where you want proof. Every scenario runs on this rig. Drag a block to move it: positions go to \(RigBoard.layoutFile).")
                .wbFont(12.5).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(t.canvas.color, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(t.separator.color, lineWidth: 1))
    }

    private var footnote: some View {
        let refused = rig.board!.wires.filter { rig.severity(wire: $0.id) == .error }
        let text = "Wires between places are contracts: the rig checks what is sent and accepted, the data classes and the version pins on each one before anything runs. Click a wire for its contract."
            + (refused.isEmpty ? "" : " The red wire\(refused.count == 1 ? " is" : "s are") refused: " + refused.prefix(2).map { w in rig.problems(wire: w.id).first.map { "\($0.check) \($0.message)" } ?? w.id }.joined(separator: "; ") + ".")
        return Text(text).wbFont(12).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
    }

    private var runBar: some View {
        let b = rig.board!
        let errors = b.errors, warnings = b.problems.count - errors
        return HStack(spacing: 12) {
            Text(errors > 0 ? "● \(errors) problem\(errors == 1 ? "" : "s")" : warnings > 0 ? "● \(warnings) warning\(warnings == 1 ? "" : "s")" : "● ready")
                .wbFont(12.5, .semibold).foregroundStyle(t.runBarInk.color)
            Text(rig.problemLine).wbFont(12).foregroundStyle(t.runBarInk.color.opacity(0.9)).lineLimit(1)
                .accessibilityIdentifier("rig.problemLine")
            Spacer()
            let n = trials.project.map { ScenarioCodec.load($0).scenarios.count } ?? 0
            let label = Text("Run all · \(n)").wbFont(12.5, .semibold).foregroundStyle(t.text.color)
                .padding(.horizontal, 10).padding(.vertical, 5).background(t.canvas.color, in: RoundedRectangle(cornerRadius: 7))
            if snapshot { label } else {
                Button { trials.runAll() } label: { label }.buttonStyle(.plain).disabled(trials.isRunning)
                    .accessibilityIdentifier("rig.runAll")
            }
        }
        .padding(.horizontal, 16).frame(height: 44)
        .background((errors > 0 ? t.runBarProblems : warnings > 0 ? t.runBarWarnings : t.runBarReady).color)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Rig run bar")
    }
}

// MARK: - The canvas

/// Lanes, wires, blocks and their attachments, scaled to fit. Drag a block to move it (and what is pinned to it);
/// click a block or a wire's chip to inspect it.
struct RigCanvas: View {
    @Bindable var model: RigWorkbenchModel
    var interactive = true
    @Environment(\.wbTheme) private var t
    @State private var dragStart: [String: GraphPoint]?
    @State private var dropTargeted = false

    static let margin = 28.0

    var body: some View {
        GeometryReader { geo in
            let b = model.board!
            let lanes = b.laneRects(model.layout)
            let origin = model.origin
            let ext = model.extent
            let w = ext.width + origin.x, h = ext.height + origin.y
            let fit = max(0.3, min(1.0, geo.size.width / w, geo.size.height / h))
            let scale = model.scale(fit: fit)
            let board = ZStack(alignment: .topLeading) {
                dots(w, h)
                ForEach(lanes, id: \.lane) { l in lane(l.lane, l.rect, origin) }
                wiresLayer(b, origin).frame(width: w, height: h)
                ForEach(b.blocks.filter { $0.lane == nil }) { a in connector(a, b, origin) }.frame(width: w, height: h)
                ForEach(b.wires) { wr in chip(wr, b, origin) }
                ForEach(b.blocks) { blk in placed(blk, b, origin, scale) }
            }
            .frame(width: w, height: h, alignment: .topLeading)
            .contentShape(Rectangle())
            // LAB-2758: a click on the background selects the wire under it (any wire, label or not), else clears;
            // a palette item dropped here writes the rig or a scenario (RigDrops).
            .onTapGesture(coordinateSpace: .local) { loc in if interactive { model.click(at: loc, origin: origin) } }
            .dropDestination(for: String.self) { items, loc in
                guard interactive, let item = items.first else { return false }
                return model.drop(item, at: loc)
            } isTargeted: { dropTargeted = $0 }
            .scaleEffect(scale, anchor: .topLeading)
            .frame(width: w * scale, height: h * scale, alignment: .topLeading)
            Group {
                if model.zoom != nil && interactive {
                    ScrollView([.horizontal, .vertical]) { board }
                } else {
                    board.frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
                }
            }
            .overlay(alignment: .topTrailing) { zoomBar(fit) }
            .overlay { if dropTargeted { RoundedRectangle(cornerRadius: 12).stroke(t.accent.color, lineWidth: 2).allowsHitTesting(false) } }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Rig canvas")
    }

    /// LAB-2758 · − · Fit · + (the zoom; at a fixed zoom the canvas scrolls both ways).
    private func zoomBar(_ fit: Double) -> some View {
        HStack(spacing: 2) {
            zoomButton("−", "Zoom out") { model.zoomOut(from: fit) }
            Button { model.zoomToFit() } label: {
                Text(model.zoomLabel(fit: fit)).wbFont(11, .semibold, mono: true).foregroundStyle(t.text.color).padding(.horizontal, 6)
            }
            .buttonStyle(.plain).disabled(!interactive)
            .accessibilityLabel("Fit the rig in the view").accessibilityIdentifier("rig.zoom.fit")
            zoomButton("+", "Zoom in") { model.zoomIn(from: fit) }
        }
        .padding(3)
        .background(t.window.color, in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(t.separator.color, lineWidth: 1))
        .padding(8)
    }

    private func zoomButton(_ s: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(s).wbFont(13, .semibold).foregroundStyle(t.text.color).frame(width: 22, height: 20) }
            .buttonStyle(.plain).disabled(!interactive)
            .accessibilityLabel(label).accessibilityIdentifier(label == "Zoom in" ? "rig.zoom.in" : "rig.zoom.out")
    }

    private func dots(_ w: Double, _ h: Double) -> some View {
        Canvas { ctx, size in
            let c = t.canvasDot.color
            var y = 10.0
            while y < size.height {
                var x = 10.0
                while x < size.width { ctx.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 1.6, height: 1.6)), with: .color(c)); x += 20 }
                y += 20
            }
        }
        .frame(width: w, height: h)
    }

    private func lane(_ lane: RigLane, _ r: GraphRect, _ o: CGPoint) -> some View {
        ZStack(alignment: .top) {
            RoundedRectangle(cornerRadius: 12).fill(t.rigLaneFill.color)
            RoundedRectangle(cornerRadius: 12).stroke(t.rigLaneEdge.color, lineWidth: 1)
            Text(lane.title).wbFont(10, .bold).foregroundStyle(t.rigLaneTitle.color)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(t.canvas.color, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(t.rigLaneEdge.color, lineWidth: 1))
                .offset(y: -10)
        }
        .frame(width: r.width, height: r.height)
        .offset(x: r.x + o.x, y: r.y + o.y)
        .accessibilityLabel("\(lane.title) lane")
    }

    // MARK: Wires

    /// The two ends of a wire: the facing edges of its blocks.
    static func ends(_ a: CGRect, _ b: CGRect) -> (CGPoint, CGPoint, vertical: Bool) { RigWorkbenchModel.ends(a, b) }

    func rect(_ id: String, _ b: RigBoard, _ o: CGPoint) -> CGRect {
        let p = model.position(id), s = b.size(of: id)
        return CGRect(x: p.x + o.x, y: p.y + o.y, width: s.width, height: s.height)
    }

    static func curve(_ p: CGPoint, _ q: CGPoint, vertical: Bool) -> Path {
        var path = Path()
        path.move(to: p)
        if vertical {
            let dy = (q.y - p.y) / 2
            path.addCurve(to: q, control1: CGPoint(x: p.x, y: p.y + dy), control2: CGPoint(x: q.x, y: q.y - dy))
        } else {
            let dx = (q.x - p.x) / 2
            path.addCurve(to: q, control1: CGPoint(x: p.x + dx, y: p.y), control2: CGPoint(x: q.x - dx, y: q.y))
        }
        return path
    }

    func midpoint(_ w: RigWire, _ b: RigBoard, _ o: CGPoint) -> CGPoint {
        let (p, q, _) = Self.ends(rect(w.from, b, o), rect(w.to, b, o))
        return CGPoint(x: (p.x + q.x) / 2, y: (p.y + q.y) / 2)
    }

    private func wireColor(_ w: RigWire) -> RGB {
        switch model.severity(wire: w.id) {
        case .error?: return t.rigWireError
        case .warning?: return t.rigWireWarning
        case nil: return model.selection == .wire(w.id) ? t.rigWireSelected : t.rigWire
        }
    }

    private func wiresLayer(_ b: RigBoard, _ o: CGPoint) -> some View {
        Canvas { ctx, _ in
            for w in b.wires {
                let (p, q, v) = Self.ends(rect(w.from, b, o), rect(w.to, b, o))
                let path = Self.curve(p, q, vertical: v)
                let sev = model.severity(wire: w.id)
                let width: CGFloat = sev != nil || model.selection == .wire(w.id) ? 2.6 : (w.isContract ? 1.8 : 1.3)
                ctx.stroke(path, with: .color(wireColor(w).color), style: StrokeStyle(lineWidth: width, dash: w.dashed && sev == nil ? [5, 4] : []))
                // The arrowhead.
                let back = v ? CGPoint(x: q.x, y: q.y - 8 * (q.y > p.y ? 1 : -1)) : CGPoint(x: q.x - 8 * (q.x > p.x ? 1 : -1), y: q.y)
                var head = Path()
                if v {
                    head.move(to: q); head.addLine(to: CGPoint(x: back.x - 4.5, y: back.y)); head.addLine(to: CGPoint(x: back.x + 4.5, y: back.y)); head.closeSubpath()
                } else {
                    head.move(to: q); head.addLine(to: CGPoint(x: back.x, y: back.y - 4.5)); head.addLine(to: CGPoint(x: back.x, y: back.y + 4.5)); head.closeSubpath()
                }
                ctx.fill(head, with: .color(wireColor(w).color))
                // Ports: a dot at each end.
                for e in [p, q] {
                    let r = CGRect(x: e.x - 3.5, y: e.y - 3.5, width: 7, height: 7)
                    ctx.fill(Path(ellipseIn: r), with: .color(t.portFill.color))
                    ctx.stroke(Path(ellipseIn: r), with: .color(t.portEdge.color), lineWidth: 1)
                }
            }
        }
    }

    /// A probe's or fault's dashed connector to the block or wire it is pinned to.
    private func connector(_ a: RigBlock, _ b: RigBoard, _ o: CGPoint) -> some View {
        Canvas { ctx, _ in
            guard let target = a.attachedTo else { return }
            let ar = rect(a.id, b, o)
            let to: CGRect
            if let w = b.wire(target) { let m = midpoint(w, b, o); to = CGRect(x: m.x - 1, y: m.y - 1, width: 2, height: 2) }
            else if b.block(target) != nil { to = rect(target, b, o) }
            else { return }
            let (p, q, v) = Self.ends(ar, to)
            ctx.stroke(Self.curve(p, q, vertical: v), with: .color(t.rig(a.kind).border.color.opacity(0.8)), style: StrokeStyle(lineWidth: 1.2, dash: [3, 3]))
            ctx.fill(Path(ellipseIn: CGRect(x: q.x - 3, y: q.y - 3, width: 6, height: 6)), with: .color(t.rig(a.kind).border.color))
        }
        .allowsHitTesting(false)
    }

    @ViewBuilder private func chip(_ w: RigWire, _ b: RigBoard, _ o: CGPoint) -> some View {
        if let label = w.label {
            let m = midpoint(w, b, o)
            let sev = model.severity(wire: w.id)
            let on = model.selection == .wire(w.id)
            let ink: RGB = sev == .error ? t.rigWireError : on ? t.rigWireSelected : w.isContract ? t.accentText : t.text2
            let text = Text(label).wbFont(10.5, w.isContract ? .semibold : .regular, mono: true).foregroundStyle(ink.color).lineLimit(1)
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(t.canvas.color, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke((sev == .error ? t.rigWireError : on ? t.rigWireSelected : t.separator).color, lineWidth: w.isContract || on ? 1.2 : 0.8))
                .fixedSize()
            Group {
                if interactive {
                    Button { model.select(.wire(w.id)) } label: { text }.buttonStyle(.plain)
                        .accessibilityLabel("Wire \(b.block(w.from)?.label ?? w.from) to \(b.block(w.to)?.label ?? w.to)" + (sev != nil ? ", has a problem" : ""))
                        .accessibilityIdentifier("rig.wire.\(w.id)")
                } else { text }
            }
            .position(x: m.x, y: m.y)
        }
    }

    // MARK: Blocks

    @ViewBuilder private func placed(_ blk: RigBlock, _ b: RigBoard, _ o: CGPoint, _ scale: Double) -> some View {
        let r = rect(blk.id, b, o)
        let view = RigBlockView(block: blk, severity: model.severity(block: blk.id), selected: model.selection == .block(blk.id))
            .frame(width: r.width, height: r.height)
        if interactive {
            view
                .contentShape(Rectangle())
                .onTapGesture { model.select(.block(blk.id)) }
                .gesture(DragGesture(minimumDistance: 3)
                    .onChanged { g in
                        if dragStart == nil { dragStart = model.dragStart(blk.id) }
                        model.move(blk.id, by: g.translation.width, g.translation.height, from: dragStart ?? [:])
                    }
                    .onEnded { _ in dragStart = nil; model.saveLayout() })
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier("rig.block.\(blk.id)")
                .position(x: r.midX, y: r.midY)
        } else {
            view.position(x: r.midX, y: r.midY)
        }
    }
}

/// One rig block in its kind's shape (§ 3.1): a place has a thick black border and round corners; a probe is rounded
/// on the left and square on the right; a fault is a dashed red square; a scenario a blue card. A PASS / FAIL tag sits
/// on the top edge; DRAFT and MOCK badges on the bottom edge; a problem rings it red (amber for a warning).
struct RigBlockView: View {
    let block: RigBlock
    var severity: CanvasProblem.Severity?
    var selected = false
    @Environment(\.wbTheme) private var t

    var shape: AnyShape {
        switch block.kind {
        case .probe: return AnyShape(UnevenRoundedRectangle(topLeadingRadius: 18, bottomLeadingRadius: 18, bottomTrailingRadius: 3, topTrailingRadius: 3))
        case .fault: return AnyShape(RoundedRectangle(cornerRadius: 2))
        case .place: return AnyShape(RoundedRectangle(cornerRadius: 10))
        default: return AnyShape(RoundedRectangle(cornerRadius: 8))
        }
    }

    var ring: RGB? {
        switch severity {
        case .error?: return t.ring(.error)
        case .warning?: return t.ring(.wait)
        case nil: return selected ? t.ring(.selected) : nil
        }
    }

    var a11y: String {
        var s = "\(block.kind.title), \(block.label), \(block.sub)"
        if let tag = block.tag { s += ", \(tag.rawValue)" }
        if let b = block.badge { s += ", \(b)" }
        if severity == .error { s += ", has a problem" } else if severity == .warning { s += ", has a warning" }
        return s
    }

    private var content: some View {
        let c = t.rig(block.kind)
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                Image(systemName: block.kind.symbol).font(.system(size: 10, weight: .semibold)).foregroundStyle(c.ink.color)
                Text(block.label).wbFont(12.5, .semibold).foregroundStyle(c.ink.color).lineLimit(1)
            }
            Text(block.sub).wbFont(11).foregroundStyle(c.sub.color).lineLimit(1)
        }
        .padding(.leading, block.kind == .probe ? 14 : 10).padding(.trailing, 8).padding(.top, block.lane == nil ? 7 : 9)
    }

    private var body0: some View {
        let c = t.rig(block.kind)
        let dash: [CGFloat] = block.kind == .fault ? [4, 3] : []
        return ZStack(alignment: .topLeading) {
            shape.fill(c.fill.color)
            shape.stroke(c.border.color, style: StrokeStyle(lineWidth: t.rigBorderWidth(block.kind), dash: dash))
            if let ring { shape.stroke(ring.color, lineWidth: 2.5).padding(-3.5) }
            if !block.label.isEmpty { content }
        }
    }

    @ViewBuilder private var tagView: some View {
        if let tag = block.tag {
            let fill: RGB = tag == .pass ? t.rigPass : t.rigFail
            Text(tag.rawValue).wbFont(9, .bold).foregroundStyle(t.rigTagInk.color)
                .padding(.horizontal, 5).padding(.vertical, 1.5)
                .background(fill.color, in: RoundedRectangle(cornerRadius: 4))
                .offset(x: 4, y: -7)
        }
    }

    @ViewBuilder private var badgeView: some View {
        if let badge = block.badge {
            let draft = badge == "DRAFT"
            let ink: RGB = draft ? t.rigFail : t.mockInk
            let fill: RGB = draft ? t.rigProblemFill : t.mockFill
            Text(badge).wbFont(8.5, .bold).foregroundStyle(ink.color)
                .padding(.horizontal, 4).padding(.vertical, 1)
                .background(fill.color, in: RoundedRectangle(cornerRadius: 3))
                .overlay(RoundedRectangle(cornerRadius: 3).stroke(ink.color, style: StrokeStyle(lineWidth: 0.8, dash: [2, 1.5])))
                .offset(x: -6, y: 7)
        }
    }

    var body: some View {
        body0
            .overlay(alignment: .topTrailing) { tagView }
            .overlay(alignment: .bottomTrailing) { badgeView }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(a11y)
    }
}

// MARK: - The palette

struct RigPalette: View {
    let board: RigBoard
    var scrolls = true
    @Environment(\.wbTheme) private var t

    struct Item: Identifiable { var id: String { title }; let title: String; let sub: String; let kind: RigKind }

    var sections: [(String, [Item])] {
        let recipes = board.blocks.filter { $0.id.hasPrefix("place:recipe:") }.count
        let slots = board.rig.places.modelSlots.count
        return [
            ("THE SYSTEM, BY PLACE", [Item(title: "Intake contract", sub: "intake/ · \(board.rig.places.contract?.intents.count ?? 0) intents", kind: .place),
                                      Item(title: "Recipe", sub: "any of \(recipes) · pinned", kind: .place),
                                      Item(title: "Agent", sub: "any of \(slots)", kind: .place),
                                      Item(title: "Model slot", sub: "mock · real · command", kind: .slot),
                                      Item(title: "Package", sub: "ship/ · \(board.rig.places.package?.version ?? "—")", kind: .place)]),
            ("AROUND THE SYSTEM", [Item(title: "Request source", sub: "samples · inbox · API", kind: .source),
                                   Item(title: "Cast member", sub: "a scripted person", kind: .cast),
                                   Item(title: "Stand-in system", sub: "tracker, ticketing", kind: .standIn),
                                   Item(title: "Clock", sub: "fast-forward gates", kind: .clock)]),
            ("PROBES", [Item(title: "Expect outcome", sub: "what was written", kind: .probe),
                        Item(title: "Expect path", sub: "which blocks, which gate", kind: .probe),
                        Item(title: "Expect budget", sub: "time, $, model calls", kind: .probe),
                        Item(title: "Invariant", sub: "holds on every case", kind: .probe),
                        Item(title: "Tap", sub: "record, never assert", kind: .probe)]),
            ("FAULTS", [Item(title: "Model down", sub: "timeout, 503", kind: .fault),
                        Item(title: "Writer down", sub: "the write fails", kind: .fault)]),
            ("SCENARIOS", [Item(title: "Scenario", sub: "trial-set and impact views", kind: .scenario)]),
        ]
    }

    var body: some View {
        Scrolling(enabled: scrolls) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("BLOCKS").wbFont(11, .bold).foregroundStyle(t.text2.color)
                    Spacer()
                    Text("the rig's vocabulary").wbFont(10.5).foregroundStyle(t.text3.color)
                }
                ForEach(sections, id: \.0) { s in
                    Text(s.0).wbFont(10, .bold).foregroundStyle(t.text2.color).padding(.top, 8)
                    ForEach(s.1) { item in row(item) }
                }
            }
            .padding(14)
        }
        .background(t.surface.color)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Rig blocks")
    }

    private func row(_ item: Item) -> some View {
        let swatch = RigBlockView(block: RigBlock(id: item.title, kind: item.kind, lane: .system, label: "", sub: "")).frame(width: 26, height: 16)
        return HStack(spacing: 10) {
            swatch.environment(\.wbTheme, t).opacity(1)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title).wbFont(12.5, .semibold).foregroundStyle(t.text.color)
                Text(item.sub).wbFont(11).foregroundStyle(t.text2.color).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(t.canvas.color, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(t.separator.color, lineWidth: 1))
        .accessibilityElement(children: .combine)
        .help(RigDropItem.from(item.title) != nil ? "\(item.title): drag it onto the rig (a stand-in, a probe or a fault)" : "\(item.title): a \(item.kind.title) block, placed from the project's files")
        .modifier(PaletteDrag(title: item.title, enabled: scrolls && RigDropItem.from(item.title) != nil))
    }
}

// MARK: - The inspector

struct RigInspector: View {
    @Bindable var rig: RigWorkbenchModel
    var scrolls = true
    @Environment(\.wbTheme) private var t

    var body: some View {
        Scrolling(enabled: scrolls) {
            VStack(alignment: .leading, spacing: 12) {
                if let c = rig.contract { contract(c) }
                else if let w = rig.selectedWire { plainWire(w) }
                else if let b = rig.selectedBlock { block(b) }
                else { overview }
                Divider().padding(.vertical, 2)
                invariants
                Divider().padding(.vertical, 2)
                checks
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(t.surface.color)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Rig inspector")
    }

    private func header(_ s: String, _ chip: String? = nil) -> some View {
        HStack {
            Text(s).wbFont(11, .bold).foregroundStyle(t.text2.color)
            Spacer()
            if let chip {
                Text(chip).wbFont(10, .bold).foregroundStyle(t.mockInk.color)
                    .padding(.horizontal, 6).padding(.vertical, 2).background(t.mockFill.color, in: RoundedRectangle(cornerRadius: 4))
            }
        }
    }

    private func row(_ k: String, _ v: String, ok: Bool? = nil) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(k).wbFont(12.5).foregroundStyle(t.text2.color)
            Spacer(minLength: 12)
            Text(v + (ok == true ? " ✓" : ok == false ? " ✕" : "")).wbFont(12, mono: true)
                .foregroundStyle((ok == false ? t.needsText : t.text).color).multilineTextAlignment(.trailing).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func problemBox(_ p: CanvasProblem) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(p.check) · \(p.severity == .error ? "refused" : "warning")").wbFont(12.5, .semibold).foregroundStyle(t.rigProblemInk.color)
            Text(p.message).wbFont(12).foregroundStyle(t.rigProblemInk.color).fixedSize(horizontal: false, vertical: true)
            if let f = p.fixes.first { Text("Fix: \(f.title)").wbFont(11.5).foregroundStyle(t.rigProblemInk.color.opacity(0.85)) }
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(t.rigProblemFill.color, in: RoundedRectangle(cornerRadius: 9))
        .accessibilityElement(children: .combine)
    }

    private func scenarioChips(_ ids: [ScenarioID]) -> some View {
        let c = t.rig(.scenario)
        return RehearseFlow(spacing: 4) {
            ForEach(ids, id: \.self) { id in
                HStack(spacing: 3) {
                    Image(systemName: RigKind.scenario.symbol).font(.system(size: 8))
                    Text(id.split(separator: "-").first.map(String.init) ?? id).wbFont(10.5, .semibold, mono: true)
                }
                .foregroundStyle(c.ink.color)
                .padding(.horizontal, 5).padding(.vertical, 2)
                .background(c.fill.color, in: RoundedRectangle(cornerRadius: 5))
                .overlay(RoundedRectangle(cornerRadius: 5).stroke(c.border.color, lineWidth: 0.8))
                .help(id)
            }
        }
    }

    // MARK: T2c · the contract inspector

    @ViewBuilder private func contract(_ c: RigContract) -> some View {
        header("CONTRACT · WIRE", rig.board?.run == nil ? "EXPECTED" : "RUN #\(rig.board!.run!.number)")
        Text(c.title).wbFont(19, .semibold).foregroundStyle(t.text.color).fixedSize(horizontal: false, vertical: true)
        row("Sends", c.sends)
        row("Recipe accepts", c.accepts)
        row("Data class", "\(c.classFrom ?? "—") → \(c.classTo ?? "—")", ok: c.classFrom == nil ? nil : c.classesOK)
        VStack(alignment: .leading, spacing: 3) {
            Text("Pinned").wbFont(12.5).foregroundStyle(t.text2.color)
            ForEach(c.pins, id: \.self) { p in
                let bad = p.contains("draft") || p.contains("not ") || p.contains("the file is")
                Text(p).wbFont(12, mono: true).foregroundStyle((bad ? t.needsText : t.text).color)
            }
        }
        row("Probes on it", c.probes.isEmpty ? "none" : "\(c.probes.count) · " + c.probes.map(\.label).joined(separator: ", "))
        row("Scenarios through it", "\(c.scenarios.count) of \(c.total)")
        if !c.scenarios.isEmpty { scenarioChips(c.scenarios) }
        Text("From \(c.scenariosFrom)").wbFont(11).foregroundStyle(t.text3.color)
        if c.holds {
            VStack(alignment: .leading, spacing: 3) {
                Text("Contract holds").wbFont(12.5, .semibold).foregroundStyle(t.rigHoldsInk.color)
                Text("types, data class and pins all match").wbFont(12).foregroundStyle(t.rigHoldsInk.color)
            }
            .padding(10).frame(maxWidth: .infinity, alignment: .leading)
            .background(t.rigHoldsFill.color, in: RoundedRectangle(cornerRadius: 9))
            .accessibilityIdentifier("rig.contract.holds")
        }
        ForEach(c.problems) { problemBox($0) }
        if c.problems.isEmpty && !c.holds {
            problemBox(CanvasProblem(check: "Contract", at: [], message: !c.classesOK ? "the receiver's data class is less strict than what is sent" : "a pin does not hold: see Pinned"))
        }
    }

    @ViewBuilder private func plainWire(_ w: RigWire) -> some View {
        header("WIRE")
        Text("\(rig.board?.block(w.from)?.label ?? w.from) → \(rig.board?.block(w.to)?.label ?? w.to)").wbFont(17, .semibold).foregroundStyle(t.text.color)
        row("Says", w.label ?? "—")
        row("Kind", w.dashed ? "helper (plays, fast-forward)" : "flow")
        ForEach(rig.problems(wire: w.id)) { problemBox($0) }
    }

    // MARK: A block

    @ViewBuilder private func block(_ b: RigBlock) -> some View {
        header(b.kind.title.uppercased())
        Text(b.label).wbFont(19, .semibold).foregroundStyle(t.text.color)
        Text(b.sub).wbFont(12.5).foregroundStyle(t.text2.color)
        if let f = b.file { row("File", f) }
        if let tag = b.tag { row("Last run", tag.rawValue, ok: tag == .pass) }
        if let badge = b.badge { row("Badge", badge, ok: badge == "DRAFT" ? false : nil) }
        if let a = b.attachedTo { row("Pinned to", rig.board?.block(a)?.label ?? rig.board?.wire(a).map { "wire \($0.label ?? $0.id)" } ?? a) }
        if !b.scenarios.isEmpty {
            row("Scenarios", "\(b.scenarios.count)")
            scenarioChips(b.scenarios)
        }
        if b.kind == .standIn {
            Text(b.writes.isEmpty ? "RECORDED WRITES · none in this run" : "RECORDED WRITES · \(b.writes.count)").wbFont(10.5, .bold).foregroundStyle(t.text2.color).padding(.top, 4)
            ForEach(Array(b.writes.prefix(8).enumerated()), id: \.offset) { _, w in
                Text(w).wbFont(11, mono: true).foregroundStyle(t.text.color).fixedSize(horizontal: false, vertical: true)
            }
            Text("A stand-in records every write; nothing leaves the run (I4: at most once).").wbFont(11).foregroundStyle(t.text3.color)
        }
        let pinned = rig.board?.attachments(to: b.id) ?? []
        if !pinned.isEmpty { row("Probes and faults", pinned.map(\.label).joined(separator: ", ")) }
        ForEach(rig.problems(block: b.id)) { problemBox($0) }
    }

    @ViewBuilder private var overview: some View {
        let b = rig.board!
        header("THE RIG", b.readOnly ? "READ-ONLY" : nil)
        Text(b.project).wbFont(19, .semibold).foregroundStyle(t.text.color)
        Text("Click a wire between places for its contract, a block for its facts. Every cross-place problem is drawn on the block or wire it names.")
            .wbFont(12.5).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
        row("Clock", "\(b.rig.clock.mode) · today \(b.rig.clock.today ?? "real date")")
        if let r = b.run { row("Tags from", "run #\(r.number) · \(r.score)") } else { row("Tags from", "no stored run yet") }
        ForEach(b.problems.filter { $0.severity == .error }.prefix(4)) { problemBox($0) }
    }

    // MARK: T2d · the invariants panel

    private var invariants: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("INVARIANTS · I1–I7").wbFont(11, .bold).foregroundStyle(t.text2.color)
                Spacer()
                Text(rig.board?.run.map { "run #\($0.number)" } ?? "no run").wbFont(10.5).foregroundStyle(t.text3.color)
            }
            ForEach(rig.board?.invariants ?? []) { inv in
                HStack(alignment: .top, spacing: 8) {
                    if scrolls {
                        Toggle("", isOn: Binding(get: { inv.on }, set: { rig.setInvariant(inv.id, on: $0) }))
                            .toggleStyle(.switch).controlSize(.mini).labelsHidden()
                            .accessibilityLabel("\(inv.id) \(inv.on ? "on" : "off")")
                            .accessibilityIdentifier("rig.invariant.\(inv.id)")
                    } else {
                        Text(inv.on ? "ON" : "OFF").wbFont(9, .bold).foregroundStyle((inv.on ? t.rigHoldsInk : t.text3).color)
                            .padding(.horizontal, 4).padding(.vertical, 1)
                            .background((inv.on ? t.rigHoldsFill : t.control).color, in: RoundedRectangle(cornerRadius: 4))
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text("\(inv.id) · \(inv.title)").wbFont(12, .semibold).foregroundStyle((inv.on ? t.text : t.text3).color)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(inv.line).wbFont(11).foregroundStyle((inv.failed.isEmpty ? t.text2 : t.needsText).color)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private var checks: some View {
        let b = rig.board!
        let line = b.checkIds.map { id -> String in
            let n = b.problems.filter { $0.check == id }
            return n.isEmpty ? "\(id) ✓" : "\(id) ✕\(n.count > 1 ? " \(n.count)" : "")"
        }.joined(separator: " · ")
        return VStack(alignment: .leading, spacing: 6) {
            Text("CROSS-PLACE CHECKS").wbFont(11, .bold).foregroundStyle(t.text2.color)
            Text(line).wbFont(11.5, mono: true).foregroundStyle(t.text.color).fixedSize(horizontal: false, vertical: true)
            if !b.problems.isEmpty {
                ForEach(b.problems.prefix(6)) { p in
                    Text("\(p.severity == .error ? "✕" : "!") \(p.check) \(p.message)").wbFont(11.5)
                        .foregroundStyle((p.severity == .error ? t.needsText : t.text2).color).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// LAB-2758 · A palette row that can be dragged onto the rig carries its title (RigDropItem).
private struct PaletteDrag: ViewModifier {
    let title: String
    let enabled: Bool
    func body(content: Content) -> some View {
        if enabled { content.draggable(title) } else { content }
    }
}

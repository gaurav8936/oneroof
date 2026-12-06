import SwiftUI
import OneRoofCore

// LAB-2522 / LAB-2616 · V2 F4 · The Rehearse overlay's views (design reference V2 § 12.1, screen 02-5): the sample chips
// and step controls above the canvas, the lit path on it (fired wires glow green with their condition chip, the
// expectation ghosted dashed beneath, the divergent block red), the summary card under it, the inspector (the sample,
// the selected block's input and output, the step list) and the run bar. Every view draws nothing while the overlay is
// off, so the workbench hosts them unconditionally (`WorkbenchView`, `WorkbenchCanvas`: one line each).

// MARK: Above the canvas

/// SAMPLE chips (from the scenarios touching this recipe, D50) and ◀ Step · Step ▶ · Run all N.
struct RehearseHeader: View {
    @Bindable var model: WorkbenchModel
    var interactive = true
    @Environment(\.wbTheme) private var t

    var body: some View {
        if let r = model.rehearse {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text("REHEARSING").wbFont(10, .bold).foregroundStyle(t.diffAddText.color)
                        .padding(.horizontal, 6).padding(.vertical, 2).background(t.diffAddFill.color, in: RoundedRectangle(cornerRadius: 4))
                    Text("\(r.session.recipe) · on the emulator · \(r.session.project.name) scenarios")
                        .wbFont(12).foregroundStyle(t.text2.color).lineLimit(1)
                    Spacer(minLength: 8)
                    if model.rehearseIsStale {
                        control("Changed · rehearse again", enabled: true) { model.rehearseAgain() }
                    }
                    control("◀ Step", enabled: !r.isRefused && !r.atStart) { r.stepBack() }
                        .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
                        .accessibilityIdentifier("rehearse.stepBack")
                    control("Step ▶", enabled: !r.isRefused && !r.atEnd) { r.stepForward() }
                        .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
                        .accessibilityIdentifier("rehearse.stepForward")
                    control("Run all \(r.chips.count)", enabled: !r.isRefused && !r.chips.isEmpty) { r.runAll() }
                        .accessibilityIdentifier("rehearse.runAll")
                }
                if r.isRefused {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Rehearse is off until \(r.blockers.count == 1 ? "this is" : "these are") fixed:").wbFont(12.5, .semibold)
                        ForEach(r.blockers, id: \.self) { Text("· " + $0).wbFont(12) }
                    }
                    .foregroundStyle(t.needsText.color)
                    .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                    .background(t.diffDelFill.color, in: RoundedRectangle(cornerRadius: 8))
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("rehearse.refused")
                } else {
                    RehearseFlow(spacing: 6) {
                        Text("SAMPLE").wbFont(10.5, .bold).foregroundStyle(t.text2.color).padding(.trailing, 2)
                        ForEach(r.chips) { c in chip(c, r) }
                        if r.chips.isEmpty { Text("no scenario touches this recipe yet").wbFont(12).foregroundStyle(t.text3.color) }
                    }
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(t.canvas.color)
            .overlay(alignment: .bottom) { Divider() }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Rehearse samples and steps")
        }
    }

    private func chip(_ c: RehearseOverlayModel.Chip, _ r: RehearseOverlayModel) -> some View {
        let on = r.selected == c.id
        let mark = c.matched.map { $0 ? " ✓" : " ✕" } ?? ""
        return Button { r.pick(c.id) } label: {
            Text("\(c.label) → \(c.outcome)\(mark)" + (c.ghost ? " · ghost" : ""))
                .wbFont(12, .medium, mono: true)
                .foregroundStyle((on ? t.canvas : c.matched == false ? t.needsText : t.text).color)
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background((on ? t.text : t.canvas).color, in: Capsule())
                .overlay(Capsule().stroke((c.matched == false ? t.needsText : t.separatorStrong).color, style: StrokeStyle(lineWidth: 1, dash: c.ghost ? [3, 2] : [])))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Sample \(c.label), expected \(c.outcome)" + (c.matched.map { $0 ? ", matches" : ", does not match" } ?? ""))
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("rehearse.chip.\(c.id)")
    }

    private func control(_ s: String, enabled: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(s).wbFont(12.5, .medium).foregroundStyle((enabled ? t.text : t.text3).color)
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(t.control.color, in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(t.separator.color, lineWidth: 1))
        }
        .buttonStyle(.plain).disabled(!enabled)
        .accessibilityLabel(s)
    }
}

/// Chips that wrap onto the next line.
struct RehearseFlow: Layout {
    var spacing: CGFloat = 6
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(proposal.width ?? 10_000, subviews)
        return CGSize(width: proposal.width ?? rows.map(\.width).max() ?? 0, height: rows.reduce(0) { $0 + $1.height } + spacing * CGFloat(max(0, rows.count - 1)))
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(bounds.width, subviews) {
            var x = bounds.minX
            for i in row.items {
                let s = subviews[i].sizeThatFits(.unspecified)
                subviews[i].place(at: CGPoint(x: x, y: y + (row.height - s.height) / 2), proposal: .unspecified)
                x += s.width + spacing
            }
            y += row.height + spacing
        }
    }
    private func arrange(_ width: CGFloat, _ subviews: Subviews) -> [(items: [Int], width: CGFloat, height: CGFloat)] {
        var rows: [(items: [Int], width: CGFloat, height: CGFloat)] = [([], 0, 0)]
        for i in subviews.indices {
            let s = subviews[i].sizeThatFits(.unspecified)
            if !rows[rows.count - 1].items.isEmpty && rows[rows.count - 1].width + spacing + s.width > width { rows.append(([], 0, 0)) }
            let k = rows.count - 1
            rows[k].width += (rows[k].items.isEmpty ? 0 : spacing) + s.width
            rows[k].height = max(rows[k].height, s.height)
            rows[k].items.append(i)
        }
        return rows
    }
}

// MARK: On the canvas

/// Under the blocks: the expectation ghosted (dashed green: expected wires that did not fire, expected blocks not
/// reached) and the fired wires lit (a soft glow, then the wire in solid green; the newest brightest).
struct RehearseWiresLayer: View {
    @Bindable var model: WorkbenchModel
    @Environment(\.wbTheme) private var t

    var body: some View {
        if let r = model.rehearse, r.rehearsal != nil, model.detail > .bars {
            Canvas { ctx, _ in
                ctx.concatenate(CGAffineTransform(translationX: model.pan.width, y: model.pan.height).scaledBy(x: model.zoom, y: model.zoom))
                let lit = t.ring(.lit)!
                let fired = r.firedHops.filter(\.onGraph)
                let firedIds = Set(fired.map(\.id)), litBlocks = r.litBlocks
                for w in r.expectedWires where !firedIds.contains(w) {
                    guard let c = model.scene.curves[w] else { continue }
                    ctx.stroke(path(c), with: .color(lit.opacity(0.55).color), style: StrokeStyle(lineWidth: 2.4, lineCap: .round, dash: [6, 5]))
                }
                for b in r.expectedBlocks where !litBlocks.contains(b) {
                    guard let p = model.scene.placed(b) else { continue }
                    let rect = CGRect(x: p.rect.x - 6, y: p.rect.y - 6, width: p.rect.width + 12, height: p.rect.height + 12)
                    ctx.stroke(Path(roundedRect: rect, cornerRadius: 14), with: .color(lit.opacity(0.6).color), style: StrokeStyle(lineWidth: 2, dash: [6, 5]))
                }
                let redFrom = r.hopsBeforeDivergence   // LAB-2739: nil unless the overlay asks for red after the divergence
                for (i, h) in fired.enumerated() {
                    guard let c = model.scene.curves[h.id] else { continue }
                    let newest = i == fired.count - 1
                    let p = path(c)
                    let ink = redFrom.map { i >= $0 } == true ? (t.ring(.error) ?? lit) : lit
                    ctx.stroke(p, with: .color(ink.opacity(newest ? 0.35 : 0.2).color), style: StrokeStyle(lineWidth: newest ? 11 : 8, lineCap: .round))
                    ctx.stroke(p, with: .color(ink.color), style: StrokeStyle(lineWidth: 2.6, lineCap: .round))
                    arrow(&ctx, c, ink)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    private func path(_ c: WireCurve) -> Path {
        var p = Path()
        p.move(to: c.p0.cg); p.addCurve(to: c.p1.cg, control1: c.c1.cg, control2: c.c2.cg)
        return p
    }

    private func arrow(_ ctx: inout GraphicsContext, _ c: WireCurve, _ colour: RGB) {
        var d = c.tangent(at: 0.98)
        let len = (d.x * d.x + d.y * d.y).squareRoot()
        guard len > 0.001 else { return }
        d = d * (1 / len)
        let n = CanvasPoint(-d.y, d.x)
        let tip = c.p1, base = tip - d * 10
        var p = Path()
        p.move(to: tip.cg); p.addLine(to: (base + n * 5).cg); p.addLine(to: (base - n * 5).cg); p.closeSubpath()
        ctx.fill(p, with: .color(colour.color))
    }
}

/// Over the blocks: each fired wire's condition chip (with the value that fired it) and each rehearsed block's mark
/// (MOCK, PLUG-IN, FAULT, NO RECORDING; real blocks carry none, the inspector says "real").
struct RehearseChipsLayer: View {
    @Bindable var model: WorkbenchModel
    @Environment(\.wbTheme) private var t

    var body: some View {
        if let r = model.rehearse, let reh = r.rehearsal, model.detail > .bars, model.zoom >= 0.3 {
            let lit = t.ring(.lit)!
            ZStack(alignment: .topLeading) {
                ForEach(Array(r.firedHops.filter(\.onGraph).enumerated()), id: \.offset) { _, h in
                    if let c = model.scene.curves[h.id] {
                        Text(Self.chipText(h))
                            .wbFont(11, .semibold)
                            .foregroundStyle(t.runBarInk.color)
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(lit.color, in: Capsule())
                            .fixedSize()
                            .position(model.toScreen(model.scene.chipPoint(h.id, text: Self.chipText(h)) ?? c.midpoint))   // LAB-2687
                    }
                }
                ForEach(reh.steps.prefix(r.cursor + 1).filter { $0.phase == .recipe && $0.tag != "real" }, id: \.n) { s in
                    if let p = model.scene.placed(s.block) {
                        let c = t.rehearseTag(s.tag)
                        Text(Self.mark(s))
                            .wbFont(9.5, .bold)
                            .foregroundStyle(c.ink.color)
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(c.fill.color, in: RoundedRectangle(cornerRadius: 4))
                            .overlay(RoundedRectangle(cornerRadius: 4).stroke(c.border.color, lineWidth: 1))
                            .fixedSize()
                            .position(model.toScreen(CanvasPoint(p.rect.x + 40, p.rect.y - 9)))
                    }
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    /// `result ∈ ok · escalate → escalate`; a chip that already says its value (`result = ok`, `approve`) stays short.
    static func chipText(_ h: RehearsalHop) -> String {
        guard let v = h.value, h.chip != v, !h.chip.hasSuffix("= \(v)") else { return h.chip }
        return "\(h.chip) → \(v)"
    }

    static func mark(_ s: RehearsalStep) -> String {
        switch s.tag {
        case "fault": return "FAULT · \(s.fault ?? "")".uppercased()
        case "missing": return "NO RECORDING"
        case "plug-in": return "PLUG-IN"
        case "stand-in": return s.output.contains(StandInWrite.templateWarrantLabel) ? "STAND-IN · TEMPLATE WARRANT" : "STAND-IN"
        default: return s.tag.uppercased()
        }
    }
}

// MARK: Under the canvas

/// Steps, code time, mocks replayed, dollars; then Expected vs actual with ✓ or ✕ (§ 12.1's summary card).
struct RehearseSummaryCard: View {
    @Bindable var model: WorkbenchModel
    @Environment(\.wbTheme) private var t

    var body: some View {
        if let r = model.rehearse, let reh = r.rehearsal, !r.isRefused {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 16) {
                    stat("\(reh.summary.steps) steps", "\(reh.summary.codeMs) ms of code")
                    stat("\(reh.summary.mocks) mock\(reh.summary.mocks == 1 ? "" : "s")", "replayed from recordings")
                    if reh.summary.faults > 0 { stat("\(reh.summary.faults) fault\(reh.summary.faults == 1 ? "" : "s")", "from the scenario") }
                    stat(String(format: "$%.4f", reh.summary.usd), reh.summary.hostedCalls == 0 ? "nothing called a hosted model" : "\(reh.summary.hostedCalls) hosted call(s)")
                    Spacer(minLength: 0)
                }
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("Expected:").wbFont(12.5, .semibold).foregroundStyle(t.text.color)
                    Text(reh.expected.outcome).wbFont(12.5).foregroundStyle(t.text.color).lineLimit(1)
                    Text(reh.matches ? "✓ matches" : "✕ does not match").wbFont(12.5, .semibold)
                        .foregroundStyle((reh.matches ? t.diffAddText : t.needsText).color)
                    Spacer(minLength: 0)
                }
                if !reh.matches {
                    Text("Actual: \(reh.actualOutcome)" + (reh.divergence.map { " · diverges at \($0.block): \($0.message)" } ?? ""))
                        .wbFont(12).foregroundStyle(t.needsText.color).lineLimit(2)
                }
            }
            .padding(12)
            .background(t.surface.color, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(t.separator.color, lineWidth: 1))
            .padding(.horizontal, 16).padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(t.canvas.color)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("rehearse.summary")
        }
    }

    private func stat(_ a: String, _ b: String) -> some View {
        HStack(spacing: 4) {
            Text(a).wbFont(12.5, .semibold).foregroundStyle(t.text.color)
            Text(b).wbFont(12).foregroundStyle(t.text2.color)
        }
    }
}

// MARK: The inspector

/// The sample, the selected block's step (its input and output, real / mock / plug-in), any notable event or
/// divergence, the step list (click one to go there), and "Make this a scenario".
struct RehearseInspector: View {
    @Bindable var model: WorkbenchModel
    @Bindable var rehearse: RehearseOverlayModel
    var scrolls = true
    @Environment(\.wbTheme) private var t

    var body: some View {
        Scrolling(enabled: scrolls) {
            VStack(alignment: .leading, spacing: 12) {
                if rehearse.isRefused {
                    header("REHEARSE IS OFF", tag: nil)
                    ForEach(rehearse.blockers, id: \.self) { Text($0).wbFont(12.5).foregroundStyle(t.needsText.color) }
                    Text("Ghost blocks and error problems are allowed while designing; Rehearse runs only a whole recipe (D33).")
                        .wbFont(12).foregroundStyle(t.text2.color)
                } else if let r = rehearse.rehearsal {
                    header("SAMPLE \(r.chip.uppercased())", tag: r.ghost ? "ghost scenario" : "scenario")
                    Text(r.title ?? r.scenario).wbFont(17, .semibold).foregroundStyle(t.text.color)
                    if let b = model.selection.block, let s = rehearse.step(for: b) { blockStep(s) }
                    if let d = rehearse.rehearsal?.divergence, rehearse.divergentBlock != nil {
                        card("Diverges at \(d.block)", d.message, fill: t.diffDelFill, ink: t.needsText)
                    } else if let n = r.notable {
                        card("Worth reading", n, fill: t.mockFill, ink: t.mockInk)
                    }
                    Text("STEPS").wbFont(10.5, .bold).foregroundStyle(t.text2.color).padding(.top, 2)
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(r.steps, id: \.n) { s in stepRow(s, r) }
                    }
                    draftSection
                } else {
                    header("REHEARSE", tag: nil)
                    Text("Pick a sample above.").wbFont(12.5).foregroundStyle(t.text2.color)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(t.surface.color)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Rehearse inspector")
    }

    private func header(_ s: String, tag: String?) -> some View {
        HStack {
            Text(s).wbFont(11, .bold).foregroundStyle(t.text2.color)
            Spacer()
            if let tag { Text(tag.uppercased()).wbFont(10, .bold).foregroundStyle(t.mockInk.color).padding(.horizontal, 6).padding(.vertical, 2).background(t.mockFill.color, in: RoundedRectangle(cornerRadius: 4)) }
        }
    }

    private func card(_ title: String, _ body: String, fill: RGB, ink: RGB) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).wbFont(12.5, .semibold).foregroundStyle(ink.color)
            Text(body).wbFont(12.5).foregroundStyle(t.text.color)
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(fill.color, in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .combine)
    }

    private func tagBadge(_ s: RehearsalStep) -> some View {
        let c = t.rehearseTag(s.tag)
        let label = s.tag == "stand-in" && s.output.contains(StandInWrite.templateWarrantLabel) ? "stand-in · \(StandInWrite.templateWarrantLabel)" : s.tag
        return Text(s.tag == "fault" ? "fault" : s.tag == "missing" ? "no recording" : label)
            .wbFont(10, .bold, mono: true)
            .foregroundStyle(c.ink.color)
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(c.fill.color, in: RoundedRectangle(cornerRadius: 4))
    }

    @ViewBuilder private func blockStep(_ s: RehearsalStep) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("BLOCK \(s.block.uppercased())").wbFont(10.5, .bold).foregroundStyle(t.text2.color)
                tagBadge(s)
                Spacer()
                Text("step \(s.n)").wbFont(11, mono: true).foregroundStyle(t.text3.color)
            }
            if !s.input.isEmpty { labelled("In", s.input) }
            labelled("Out", ([s.result].compactMap { $0 } + (s.output.isEmpty ? [] : [s.output])).joined(separator: " · "))
            if let d = s.decidedBy { labelled("Decided by", d + (s.mode == s.tag ? "" : " · \(s.mode)")) }
            ForEach(s.hops, id: \.id) { h in labelled("Wire", "\(h.id) when \(RehearseChipsLayer.chipText(h))") }
        }
        .padding(10)
        .background(t.control.color.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("rehearse.blockStep")
    }

    private func labelled(_ k: String, _ v: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(k).wbFont(11).foregroundStyle(t.text2.color)
            Text(v).wbFont(12, mono: true).foregroundStyle(t.text.color).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func stepRow(_ s: RehearsalStep, _ r: Rehearsal) -> some View {
        let done = s.n - 1 <= rehearse.cursor, here = s.n - 1 == rehearse.cursor
        let dot: RGB = s.diverges && done ? t.ring(.error)! : !done ? t.text3 : s.tag == "waits" ? t.ring(.wait)! : t.ring(.lit)!
        return Button { rehearse.move(to: s.n - 1) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Circle().fill(dot.color).frame(width: 8, height: 8)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(s.name).wbFont(12.5, here ? .bold : .semibold).foregroundStyle((done ? t.text : t.text3).color).lineLimit(1)
                        tagBadge(s)
                        if s.expected == false { Text("not expected").wbFont(10).foregroundStyle(t.needsText.color) }
                    }
                    if !s.output.isEmpty || s.result != nil {
                        Text(s.output.isEmpty ? (s.result ?? "") : s.output).wbFont(11.5).foregroundStyle(t.text2.color).lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                Text(s.phase == .recipe ? "\(s.ms) ms" : "—").wbFont(11, mono: true).foregroundStyle(t.text3.color)
            }
            .padding(.vertical, 5).padding(.horizontal, 4)
            .background(here ? t.control.color : .clear, in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Step \(s.n), \(s.name), \(s.tag)" + (s.result.map { ", \($0)" } ?? ""))
        .accessibilityAddTraits(here ? [.isButton, .isSelected] : .isButton)
    }

    @ViewBuilder private var draftSection: some View {
        if model.isReplayingRun {
            // LAB-2767 · a run record is no scenario: "Make this a scenario" is hidden during a run replay (it would only
            // give the draft's own error). The note says where a scenario comes from instead.
            Text("A replayed run is a record, not a scenario. Draft a scenario from a sample in Rehearse.")
                .wbFont(12).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
                .accessibilityIdentifier("replay.noScenario")
        } else {
            makeScenarioButton
        }
    }

    @ViewBuilder private var makeScenarioButton: some View {
        Button { rehearse.makeScenario() } label: {
            Text("Make this a scenario").wbFont(12.5, .medium).foregroundStyle(t.text.color)
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(t.control.color, in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(t.separator.color, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .padding(.top, 6)
        .accessibilityIdentifier("rehearse.makeScenario")
        // LAB-2687: a draft holds the outcome only unless the path is pinned too (drawn by hand: snapshots skip toggles).
        Button { rehearse.draftLevel = rehearse.draftLevel == .full ? .outcome : .full } label: {
            HStack(spacing: 6) {
                Text(rehearse.draftLevel == .full ? "✓" : " ").wbFont(11, .bold).foregroundStyle(t.text.color)
                    .frame(width: 14, height: 14)
                    .overlay(RoundedRectangle(cornerRadius: 3).stroke(t.separatorStrong.color, lineWidth: 1))
                Text("Pin the path and budget too").wbFont(12).foregroundStyle(t.text.color)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Pin the path and budget too")
        .accessibilityValue(rehearse.draftLevel == .full ? "on" : "off")
        .accessibilityIdentifier("rehearse.draftLevel")
        Text(rehearse.draftLevel == .full ? "The draft holds the outcome, the path and the budget it took."
             : "The draft holds the outcome only: where the case ended and who reviewed it.")
            .wbFont(11).foregroundStyle(t.text2.color)
        if let m = rehearse.draftMessage { Text(m).wbFont(12).foregroundStyle(t.text2.color) }
        if let d = rehearse.draft, rehearse.draftMessage?.hasPrefix("Saved") != true {
            Text(d.yaml).wbFont(10.5, mono: true).foregroundStyle(t.text.color).textSelection(.enabled)
                .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                .background(t.control.color, in: RoundedRectangle(cornerRadius: 8))
        }
    }
}

// MARK: The run bar and the toolbar

/// Rehearsing · sample k of N · step i of M · what the step means; Back to designing; Run all N.
struct RehearseRunBar: View {
    @Bindable var model: WorkbenchModel
    @Bindable var rehearse: RehearseOverlayModel
    @Environment(\.wbTheme) private var t

    var body: some View {
        HStack(spacing: 14) {
            Text(rehearse.isRefused ? "● Rehearse is off" : "● Rehearsing").wbFont(12.5, .bold)
            Text(line).wbFont(12.5).lineLimit(1)
            Spacer()
            Button("Back to designing") { model.stopRehearse() }.accessibilityIdentifier("rehearse.back")
            if !rehearse.isRefused { Button("Run all \(rehearse.chips.count)") { rehearse.runAll() } }
        }
        .buttonStyle(.plain)
        .foregroundStyle(t.runBarInk.color)
        .padding(.horizontal, 16).frame(height: 44)
        .background((rehearse.isRefused ? t.runBarProblems : t.runBarRunning).color)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("rehearse.runBar")
    }

    var line: String {
        if rehearse.isRefused { return "\(rehearse.blockers.count) reason\(rehearse.blockers.count == 1 ? "" : "s"): " + (rehearse.blockers.first ?? "") }
        guard let r = rehearse.rehearsal else { return "pick a sample" }
        let k = (rehearse.chips.firstIndex { $0.id == r.scenario }).map { "\($0 + 1) of \(rehearse.chips.count)" } ?? "(not a chip)"
        var s = "sample \(r.chip) · \(k) · step \(rehearse.cursor + 1) of \(r.steps.count)"
        if let c = rehearse.current {
            if c.tag == "waits" { s += r.matches ? " · waiting at a gate is a pass for this sample" : " · waits at \(c.block)" }
            else if c.diverges { s += " · diverges here" }
            else if c.tag == "fault" { s += " · \(c.fault ?? "fault") at \(c.block)" }
        }
        return s
    }
}

/// The toolbar's Rehearse / Designing toggle (⌘R, § 4.1's shortcut line).
struct RehearseToolbarButton: View {
    @Bindable var model: WorkbenchModel
    var interactive = true
    @Environment(\.wbTheme) private var t

    var body: some View {
        if model.viewMode == .graph {
            let on = model.isRehearsing
            let b = Button { if on { model.stopRehearse() } else { model.startRehearse() } } label: {
                Text(on ? "Designing" : "Rehearse ⌘R").wbFont(12.5, .medium).foregroundStyle((on ? t.runBarInk : t.text).color)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background((on ? t.runBarRunning : t.control).color, in: RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(t.separator.color, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .disabled(!on && model.rehearseProjectRoot == nil)
            .accessibilityLabel(on ? "Back to designing" : "Rehearse, command R")
            .accessibilityIdentifier("rehearse.toggle")
            if interactive { b.keyboardShortcut("r", modifiers: .command) } else { b }
        }
    }
}

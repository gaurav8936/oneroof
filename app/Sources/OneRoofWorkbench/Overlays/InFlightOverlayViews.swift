import SwiftUI
import OneRoofCore

// LAB-2525 / LAB-2628 · V2 F7 · The In flight overlay's views (design reference V2 § 12.2, screen 02-6): one tile per
// stage above the canvas (count now, median time in stage); on the canvas the case tokens (written to the workbench's
// `tokens`), a budget arc per run, and under each gate a person must answer an inline card with the gate's answers;
// the inspector lists what waits on you (answers inline), the case's notes and the recipe's last 30 days; the run bar
// says what is in flight, what waits on you and the budget used today. The data-boundary layer (the system map's
// restricted flows) lives here too. Every view draws nothing while its overlay is off, so the workbench hosts them
// unconditionally (one line each in `WorkbenchView` and `WorkbenchCanvas`).

// MARK: Above the canvas

/// The stage tiles (§ 12.2: "one tile per stage with count in it and median time in stage").
struct InFlightHeader: View {
    @Bindable var model: WorkbenchModel
    @Environment(\.wbTheme) private var t

    var body: some View {
        if let f = model.inFlight, model.rehearse == nil {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    ForEach(f.tiles.prefix(8)) { tile in self.tile(tile) }
                    if f.tiles.isEmpty { Text("No stages on this canvas").wbFont(12).foregroundStyle(t.text3.color) }
                    Spacer(minLength: 0)
                }
                if let m = f.message {
                    Text(m).wbFont(12).foregroundStyle(t.needsText.color).accessibilityIdentifier("inflight.message")
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(t.canvas.color)
            .overlay(alignment: .bottom) { Divider() }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Stages in flight")
        }
    }

    private func tile(_ s: InFlightTile) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(s.label.uppercased()).wbFont(10.5, .bold).foregroundStyle((s.isGate ? t.mockInk : t.text2).color).lineLimit(1)
            Text("\(s.count)").wbFont(19, .semibold).foregroundStyle(t.text.color)
            Text(s.medianText).wbFont(11).foregroundStyle(t.text2.color).lineLimit(1)
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .frame(minWidth: 96, maxWidth: 140, alignment: .leading)
        .background(t.surface.color, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke((s.count > 0 && s.isGate ? t.ring(.wait)! : t.separator).color, lineWidth: 1))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(s.label): \(s.count) now, \(s.medianText)")
        .accessibilityIdentifier("inflight.tile.\(s.block)")
    }
}

/// Under the canvas while In flight is on.
struct InFlightHelpLine: View {
    @Bindable var model: WorkbenchModel
    @Environment(\.wbTheme) private var t

    var body: some View {
        HStack {
            Text("Tokens on blocks are real cases. A send-back wire counts its rounds; the arc by a token is the budget the run has used. Answer a gate on the canvas or in the inspector.")
                .wbFont(12).foregroundStyle(t.text2.color).lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16).frame(height: 30)
        .background(t.canvas.color)
    }
}

// MARK: On the canvas

/// Over the blocks: the budget arc by each token, the inline answers under each gate a person must answer, and the
/// data-boundary chips.
struct InFlightCanvasLayer: View {
    @Bindable var model: WorkbenchModel
    var interactive = true
    @Environment(\.wbTheme) private var t

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let f = model.inFlight, model.rehearse == nil, model.detail > .bars, model.zoom >= 0.3 {
                ForEach(Array(groups(f).enumerated()), id: \.offset) { _, g in
                    if let p = model.scene.placed(g.block) {
                        if let used = g.cases.compactMap(\.budgetUsed).max() {
                            BudgetArc(used: used)
                                .frame(width: 20, height: 20)
                                .position(model.toScreen(CanvasPoint(p.rect.x - 2, p.rect.y - 2)))
                                .accessibilityLabel("\(g.cases[0].label) has used \(Int((used * 100).rounded())) percent of its budget")
                                .accessibilityIdentifier("inflight.budget.\(g.block)")
                        }
                        if f.inlineAnswers, let c = g.cases.first(where: \.waitsOnPerson) {
                            GateAnswers(model: model, inFlight: f, c: c, interactive: interactive)
                                .fixedSize()
                                .position(model.toScreen(CanvasPoint(p.rect.x + p.rect.width / 2, p.rect.maxY + 26)))
                        }
                    }
                }
            }
            if !model.boundaryFlows.isEmpty, model.detail > .bars, model.zoom >= 0.3 {
                ForEach(model.boundaryFlows) { fl in
                    if let c = model.scene.curves[fl.wire] {
                        let colour = fl.fromClass == .restricted ? t.zone(.restricted).edge : t.zone(.confidential).edge
                        Text(fl.chip)
                            .wbFont(10.5, .bold)
                            .foregroundStyle(t.runBarInk.color)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(colour.color, in: Capsule())
                            .fixedSize()
                            .position(model.toScreen(c.midpoint + CanvasPoint(0, 14)))
                            .accessibilityLabel("Data leaves the \(fl.fromClass.rawValue) zone: \(fl.from) to \(fl.to)")
                            .accessibilityIdentifier("boundary.\(fl.wire)")
                    }
                }
            }
        }
        .allowsHitTesting(interactive)
    }

    private func groups(_ f: InFlightOverlayModel) -> [(block: BlockID, cases: [InFlightCase])] {
        var out: [BlockID: [InFlightCase]] = [:]
        for c in f.cases { if let b = f.block(of: c) { out[b, default: []].append(c) } }
        return out.keys.sorted().map { ($0, out[$0]!) }
    }
}

/// A ring with the used share of the budget drawn as an arc (amber past 80 %, red past the budget).
struct BudgetArc: View {
    let used: Double
    @Environment(\.wbTheme) private var t

    var body: some View {
        let colour = used > 1 ? t.ring(.error)! : used > 0.8 ? t.ring(.wait)! : t.ring(.lit)!
        ZStack {
            Circle().fill(t.canvas.color)
            Circle().stroke(t.separatorStrong.color, lineWidth: 2.5)
            Circle().trim(from: 0, to: min(1, max(0.02, used)))
                .stroke(colour.color, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text("$").wbFont(8.5, .bold).foregroundStyle(t.text2.color)
        }
    }
}

/// "LAB-2424 waits · Approve · Change… · Cancel" under a gate.
struct GateAnswers: View {
    @Bindable var model: WorkbenchModel
    let inFlight: InFlightOverlayModel
    let c: InFlightCase
    var interactive = true
    @Environment(\.wbTheme) private var t

    var body: some View {
        HStack(spacing: 6) {
            Text("\(c.token) waits").wbFont(11, .semibold).foregroundStyle(t.text.color)
            ForEach(c.answers, id: \.self) { a in
                let primary = a == c.answers.first
                let title = InFlightOverlayModel.buttonTitle(a)
                Button { if interactive { inFlight.answer(c, a) } } label: {
                    Text(title).wbFont(11, .semibold)
                        .foregroundStyle((primary ? t.onAccent : ["cancel", "reject"].contains(a) ? t.needsText : t.text).color)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background((primary ? t.accent : t.control).color, in: RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(primary ? Color.clear : t.separator.color, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(title) \(c.label) at \(c.gate ?? "the gate")")
                .accessibilityIdentifier("inflight.answer.\(c.id).\(a)")
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(t.surface.color, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(t.ring(.wait)!.color, lineWidth: 1.2))
        .shadow(color: .black.opacity(0.08), radius: 3, y: 1)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(c.label) waits at \(c.gate ?? "a gate")")
    }
}

/// Under the blocks: each flow out of a restricted (or confidential) zone, drawn thick in the zone's colour.
struct BoundaryWiresLayer: View {
    @Bindable var model: WorkbenchModel
    @Environment(\.wbTheme) private var t

    var body: some View {
        if !model.boundaryFlows.isEmpty, model.detail > .bars {
            Canvas { ctx, _ in
                ctx.concatenate(CGAffineTransform(translationX: model.pan.width, y: model.pan.height).scaledBy(x: model.zoom, y: model.zoom))
                for fl in model.boundaryFlows {
                    guard let c = model.scene.curves[fl.wire] else { continue }
                    let colour = fl.fromClass == .restricted ? t.zone(.restricted).edge : t.zone(.confidential).edge
                    var p = Path()
                    p.move(to: c.p0.cg); p.addCurve(to: c.p1.cg, control1: c.c1.cg, control2: c.c2.cg)
                    ctx.stroke(p, with: .color(colour.opacity(0.25).color), style: StrokeStyle(lineWidth: 10, lineCap: .round))
                    ctx.stroke(p, with: .color(colour.color), style: StrokeStyle(lineWidth: 2.6, lineCap: .round, dash: [7, 4]))
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

// MARK: The inspector and the run bar

/// WAITING ON YOU (answers inline), then the case's notes, then the recipe's last 30 days.
struct InFlightInspector: View {
    @Bindable var model: WorkbenchModel
    let inFlight: InFlightOverlayModel
    var scrolls = true
    @Environment(\.wbTheme) private var t

    var body: some View {
        Scrolling(enabled: scrolls) {
            VStack(alignment: .leading, spacing: 12) {
                Text("WAITING ON YOU").wbFont(11, .bold).foregroundStyle(t.text2.color)
                if inFlight.waiting.isEmpty {
                    Text("Nothing waits on you. \(inFlight.summary).").wbFont(12.5).foregroundStyle(t.text2.color)
                }
                ForEach(inFlight.waiting) { c in waiting(c) }
                if let c = inFlight.focusedCase, !c.waitsOnPerson || c.note != nil {
                    caseCard(c)
                }
                ForEach(inFlight.cases.filter { !$0.waitsOnPerson && $0.id != inFlight.focusedCase?.id && $0.note != nil }) { c in caseCard(c) }
                if let r = inFlight.recent {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("THIS RECIPE, LAST 30 DAYS").wbFont(10.5, .bold).foregroundStyle(t.text2.color)
                        Text(r.line).wbFont(12.5).foregroundStyle(t.text.color)
                    }
                    .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(t.control.color, in: RoundedRectangle(cornerRadius: 8))
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(t.surface.color)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Waiting on you")
    }

    private func row(_ k: String, _ v: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(k).wbFont(12.5).foregroundStyle(t.text2.color)
            Spacer(minLength: 12)
            Text(v).wbFont(12.5).foregroundStyle(t.text.color).multilineTextAlignment(.trailing).lineLimit(3)
        }
    }

    @ViewBuilder private func waiting(_ c: InFlightCase) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("\(c.label) · \((c.gate ?? "gate").replacingOccurrences(of: "_", with: " ").capitalized)").wbFont(17, .semibold).foregroundStyle(t.text.color)
            if let since = c.since { row("Asked", InFlightFormat.minutes(inFlight.snapshot.at.timeIntervalSince(since) / 60) + " ago") }
            if let a = c.asks { row("Asks", a) }
            ForEach(c.shows, id: \.name) { f in row(f.name, f.value) }
            if let b = c.budgetLine { row("Budget", b) }
            HStack(spacing: 8) {
                ForEach(c.answers, id: \.self) { a in
                    let primary = a == c.answers.first
                    Button { inFlight.answer(c, a) } label: {
                        Text(InFlightOverlayModel.buttonTitle(a)).wbFont(12.5, .semibold)
                            .foregroundStyle((primary ? t.onAccent : ["cancel", "reject"].contains(a) ? t.needsText : t.text).color)
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background((primary ? t.accent : t.control).color, in: RoundedRectangle(cornerRadius: 7))
                            .overlay(RoundedRectangle(cornerRadius: 7).stroke(primary ? Color.clear : t.separator.color, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("inflight.inspector.answer.\(c.id).\(a)")
                }
            }
            if scrolls {
                TextField("A note for Change… (optional)", text: Binding(get: { inFlight.notes[c.id] ?? "" }, set: { inFlight.notes[c.id] = $0 }))
                    .textFieldStyle(.roundedBorder).wbFont(12)
            }
        }
        .padding(.bottom, 6)
        .overlay(alignment: .bottom) { Divider() }
    }

    private func caseCard(_ c: InFlightCase) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(c.label) · \((inFlight.block(of: c) ?? c.block ?? "—").uppercased())\(c.round > 1 ? ", ROUND \(c.round)" : "")")
                .wbFont(10.5, .bold).foregroundStyle(t.text2.color)
            if let n = c.note { Text(n).wbFont(12.5).foregroundStyle(t.text.color) }
            if let b = c.budgetLine { Text(b).wbFont(12).foregroundStyle(t.text2.color) }
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(t.control.color, in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .combine)
    }
}

/// "● 2 in flight · 1 waiting on you   budget used today $4.10 of $20 · no case over its round limit   [Approve LAB-2424]".
struct InFlightRunBar: View {
    @Bindable var model: WorkbenchModel
    let inFlight: InFlightOverlayModel
    @Environment(\.wbTheme) private var t

    var body: some View {
        HStack(spacing: 14) {
            Text("● " + inFlight.summary).wbFont(12.5, .semibold).foregroundStyle(t.runBarInk.color)
                .accessibilityIdentifier("inflight.runbar.summary")
            Text(inFlight.budgetLine + " · " + (inFlight.overLimit.isEmpty ? "no case over its budget" : "\(inFlight.overLimit.count) over budget"))
                .wbFont(12).foregroundStyle(t.runBarInk.color.opacity(0.85))
            Spacer()
            if let c = inFlight.waiting.first, let a = c.answers.first {
                Button { inFlight.answer(c, a) } label: {
                    Text("\(InFlightOverlayModel.buttonTitle(a)) \(c.label)").wbFont(12.5, .semibold).foregroundStyle(t.text.color)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(t.canvas.color, in: RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("inflight.runbar.answer")
            }
        }
        .padding(.horizontal, 16).frame(height: 44)
        .background(t.runBarRunning.color)
    }
}

import SwiftUI
import OneRoofCore

// LAB-2718 · LAB-2720 · Trials T4b/T4d · the Impact page (design 08_trials § 5.11, screen 11_impact): the change card,
// how far it reaches, the net effect with the honest reading, where the change travelled (a graph from the change
// through the blocks it moves to the scenarios it changed, ± case badges), before / after per scenario, the sweep, and
// revert / try another value / save and accept. Colours come from the theme tokens only.

struct ImpactPage: View {
    @Bindable var model: ImpactPageModel
    var snapshot = false
    @Environment(\.wbTheme) private var t

    var body: some View {
        Scrolling(enabled: !snapshot) {
            VStack(alignment: .leading, spacing: 16) {
                head
                HStack(alignment: .top, spacing: 16) {
                    VStack(alignment: .leading, spacing: 12) {
                        changeCard
                        reachCard
                        netCard
                        actions
                    }
                    .frame(width: 300)
                    VStack(alignment: .leading, spacing: 16) {
                        travelCard
                        tableCard
                        sweepCard
                    }
                    .frame(maxWidth: .infinity)
                }
                if let m = model.message { Text(m).wbFont(12).foregroundStyle(t.text2.color).accessibilityIdentifier("impact.message") }
            }
            .padding(.horizontal, 24).padding(.vertical, 18)
        }
        .accessibilityIdentifier("trials.impact")
    }

    // MARK: Head

    private var head: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 6) {
                Text("TRIALS · IMPACT").wbFont(11, .bold).foregroundStyle(t.text2.color)
                Text(model.title).wbFont(24, .semibold).foregroundStyle(t.text.color).fixedSize(horizontal: false, vertical: true)
                Text(model.subtitle).wbFont(13).foregroundStyle(t.text2.color)
            }
            Spacer()
            HStack(spacing: 10) {
                if model.working { TrialsPill(text: "WORKING IT OUT…", kind: .neutral) }
                if let r = model.preview, !r.rows.isEmpty { TrialsPill(text: "ALL-MOCK · \(String(format: "%.1f", r.seconds)) S", kind: .neutral) }
                switch model.source {
                case .handed: TrialsPill(text: "NOT SAVED", kind: .amber)
                case .uncommitted: TrialsPill(text: "NOT COMMITTED", kind: .amber)
                case .none: TrialsPill(text: "NO CHANGE", kind: .neutral)
                }
            }
        }
    }

    // MARK: Left column

    private var changeCard: some View {
        let parts = model.preview.map { $0.diff.reaching.isEmpty ? $0.diff.parts : $0.diff.reaching } ?? []
        return VStack(alignment: .leading, spacing: 8) {
            Text("THE CHANGE").wbFont(11, .bold).foregroundStyle(t.mockInk.color)
            if parts.isEmpty {
                Text("Nothing pending.").wbFont(13).foregroundStyle(t.text2.color)
            }
            ForEach(Array(parts.prefix(3).enumerated()), id: \.offset) { _, p in
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(p.place) · \(p.name)").wbFont(14, .semibold).foregroundStyle(t.text.color).lineLimit(2)
                    Text([p.before ?? "–", p.after ?? "–"].joined(separator: " → ")).wbFont(12.5, mono: true).foregroundStyle(t.text.color).lineLimit(2)
                }
            }
            if parts.count > 3 { Text("+\(parts.count - 3) more").wbFont(12).foregroundStyle(t.text2.color) }
            if let v = model.tried { Text("trying \(JSONFieldDiff.num(v)) instead (not saved)").wbFont(12, .semibold).foregroundStyle(t.mockInk.color) }
            Text(model.changeFoot).wbFont(11.5).foregroundStyle(t.text2.color)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(t.mockFill.color.opacity(0.55), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(t.mockInk.color.opacity(0.55), lineWidth: 1))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("impact.change")
    }

    private var reachCard: some View {
        TrialsCard(title: "HOW FAR IT REACHES") {
            VStack(spacing: 0) {
                if let r = model.preview {
                    row("Parts downstream", r.reach.line)
                    Divider()
                    row("Scenarios that cross it", "\(r.selected.count) of \(r.total)")
                    Divider()
                    row("Re-run", r.rows.isEmpty ? "none" : "\(r.rows.count) · all-mock · \(String(format: "%.1f", r.seconds)) s")
                    Divider()
                    row("Outcome changed", "\(r.net.moved)", bold: true)
                } else {
                    row("Parts downstream", "…")
                }
            }
        }
        .accessibilityIdentifier("impact.reach")
    }

    private func row(_ k: String, _ v: String, bold: Bool = false) -> some View {
        HStack(alignment: .top) {
            Text(k).wbFont(12.5).foregroundStyle(t.text2.color)
            Spacer(minLength: 8)
            Text(v).wbFont(12.5, bold ? .bold : .regular).foregroundStyle(t.text.color).multilineTextAlignment(.trailing)
        }
        .padding(.vertical, 7)
        .accessibilityElement(children: .combine)
    }

    private var netCard: some View {
        TrialsCard(title: "NET, ON THESE \(model.preview?.net.scenarios ?? 0)") {
            if let n = model.preview?.net {
                VStack(alignment: .leading, spacing: 6) {
                    (Text("Right outcome ") + Text("\(n.rightBefore) → \(n.rightAfter)").bold() + Text(n.moved == 0 ? "" : " · " + Self.words(n)))
                        .wbFont(13).foregroundStyle(t.text.color)
                    (Text("People touched ") + Text("\(ImpactNet.pct(n.peopleBefore, n.scenarios)) → \(ImpactNet.pct(n.peopleAfter, n.scenarios))").bold())
                        .wbFont(13).foregroundStyle(t.text.color)
                    (Text("Cost a case ") + Text(String(format: "$%.3f → $%.3f", n.usdBefore, n.usdAfter)).bold())
                        .wbFont(13).foregroundStyle(t.text.color)
                    Text(n.reading).wbFont(12).foregroundStyle((n.canTell ? t.text2 : t.mockInk).color).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("impact.reading")
                }
            } else {
                Text("Working it out…").wbFont(12.5).foregroundStyle(t.text2.color)
            }
        }
    }

    static func words(_ n: ImpactNet) -> String {
        func w(_ k: Int) -> String { ["no", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine"].indices.contains(k) ? ["no", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine"][k] : "\(k)" }
        var parts = ["\(w(n.better)) better", "\(w(n.worse)) worse"]
        if n.changed > 0 { parts.append("\(w(n.changed)) changed") }
        return parts.joined(separator: ", ")
    }

    private var actions: some View {
        VStack(spacing: 8) {
            wide("Revert the change", enabled: model.canRevert) { model.revert() }
                .help(model.canRevert ? "Discard the edit in its place" : "Revert in the place you changed it, or with git")
                .accessibilityIdentifier("impact.revert")
            if let v = model.suggestion {
                wide("Try \(JSONFieldDiff.num(v)) instead", enabled: !model.working) { model.tryValue(v) }
                    .accessibilityIdentifier("impact.try")
            } else {
                wide("Try another value", enabled: false) {}
                    .help("Try works on a numeric setting")
            }
            if !model.signers.isEmpty {   // Trials T3f: who signs Save and accept (a team.yaml id, never a name)
                HStack(spacing: 8) {
                    Text("SIGN AS").wbFont(10.5, .bold).foregroundStyle(t.text3.color)
                    if snapshot { Text(model.signer ?? "pick a team id").wbFont(12, .semibold, mono: true).foregroundStyle(t.text.color) }
                    else {
                        Menu { ForEach(model.signers, id: \.id) { s in Button("\(s.id) · \(s.what)") { model.signer = s.id } } }
                            label: { Text(model.signer ?? "pick a team id").wbFont(12, .semibold, mono: true) }
                            .menuStyle(.borderlessButton).fixedSize().accessibilityLabel("Signer, a team.yaml id")
                    }
                    Spacer()
                }
            }
            wide(model.saveTitle, primary: true, enabled: model.saveRefusal == nil && !model.working) { model.saveAndAccept() }
                .help(model.saveRefusal ?? "Write the change and accept the differences, signed with your team id")
                .accessibilityIdentifier("impact.save")
            if let why = model.saveRefusal, model.source != .none {
                Text(why).wbFont(11.5).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func wide(_ title: String, primary: Bool = false, enabled: Bool = true, _ action: @escaping () -> Void) -> some View {
        let label = Text(title).wbFont(12.5, .semibold)
            .foregroundStyle((primary ? t.onAccent : enabled ? t.text : t.text3).color)
            .frame(maxWidth: .infinity).padding(.vertical, 7)
            .background((primary ? t.accent : t.window).color.opacity(enabled ? 1 : 0.5), in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(primary ? Color.clear : t.separatorStrong.color, lineWidth: 1))
        return Group {
            if snapshot { label } else { Button(action: action) { label }.buttonStyle(.plain).disabled(!enabled).accessibilityLabel(title) }
        }
    }

    // MARK: Travel graph

    private var travelCard: some View {
        TrialsCard(title: "WHERE THE CHANGE TRAVELLED, BEFORE AND AFTER") {
            if let tr = model.preview?.travel, !tr.nodes.isEmpty {
                ImpactTravelView(travel: tr, interactive: !snapshot)
            } else {
                Text("No scenario crosses this change, so there is nowhere to draw it travelling.").wbFont(12).foregroundStyle(t.text2.color)
            }
        }
        .accessibilityIdentifier("impact.travel")
    }

    // MARK: Before / after

    private var tableCard: some View {
        TrialsCard {
            VStack(spacing: 0) {
                HStack {
                    Text("SCENARIO").frame(width: 70, alignment: .leading)
                    Text("").frame(width: 200, alignment: .leading)
                    Text("BEFORE").frame(maxWidth: .infinity, alignment: .leading)
                    Text("AFTER").frame(maxWidth: .infinity, alignment: .leading)
                    Text("").frame(width: 70)
                }
                .wbFont(10.5, .bold).foregroundStyle(t.text2.color).padding(.bottom, 6)
                let rows = model.preview?.rows ?? []
                let moved = rows.filter { $0.verdict != .same }
                let same = rows.filter { $0.verdict == .same }
                let shown = moved + same.prefix(max(0, 4 - moved.count))
                ForEach(shown) { r in
                    Divider()
                    HStack(alignment: .top) {
                        Text(r.code ?? String(r.id.prefix(8))).wbFont(12.5, mono: true).foregroundStyle(t.text.color).frame(width: 70, alignment: .leading)
                        Text(r.title ?? r.id).wbFont(12.5).foregroundStyle(t.text.color).lineLimit(2).frame(width: 200, alignment: .leading)
                        side(r.before).frame(maxWidth: .infinity, alignment: .leading)
                        side(r.after, broken: r.verdict == .worse).frame(maxWidth: .infinity, alignment: .leading)
                        HStack { Spacer(); TrialsPill(text: r.verdict.rawValue, kind: Self.kind(r.verdict)) }.frame(width: 70)
                    }
                    .padding(.vertical, 7)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("impact.row.\(r.id)")
                }
                let rest = rows.count - shown.count
                if rest > 0 {
                    Divider()
                    Text("\(rest) more · same outcome.").wbFont(12).foregroundStyle(t.text2.color).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 7)
                }
                if rows.isEmpty {
                    Text(model.preview?.line.capitalizedFirst ?? "Working it out…").wbFont(12).foregroundStyle(t.text2.color).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .accessibilityIdentifier("impact.table")
    }

    private func side(_ s: ImpactRow.Side, broken: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(s.summary).wbFont(12.5).foregroundStyle(t.text.color).lineLimit(2)
            if broken, let b = s.broken { Text(b).wbFont(11).foregroundStyle(t.diffDelText.color).lineLimit(2) }
            else if s.usd > 0 || s.modelCalls > 0 { Text(String(format: "$%.3f · %d call%@", s.usd, s.modelCalls, s.modelCalls == 1 ? "" : "s")).wbFont(11).foregroundStyle(t.text3.color) }
        }
    }

    static func kind(_ v: ImpactVerdict) -> TrialsPill.Kind {
        switch v { case .worse: return .fail; case .better: return .pass; case .changed: return .amber; case .same: return .neutral }
    }

    // MARK: Sweep

    private var sweepCard: some View {
        TrialsCard(title: "SWEEP THE \(model.sweepKey.replacingOccurrences(of: "_", with: " ").uppercased())",
                   trailing: model.sweep == nil ? nil : "\(model.sweep!.columns.count) stored runs") {
            if let s = model.sweep {
                HStack(spacing: 8) {
                    ForEach(s.columns) { c in sweepColumn(c, best: s.best?.value == c.value && !c.isCurrent && (s.best?.passed ?? 0) > (s.columns.first(where: \.isCurrent)?.passed ?? 0)) }
                }
                Text(s.line).wbFont(11.5).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
            } else {
                HStack {
                    Text("Re-run the regression set at six neighbouring values of \(model.sweepKey), all-mock, one stored run each. " + ImpactSweep.caveat)
                        .wbFont(12).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 12)
                    TrialsButton(title: model.sweeping ? "Sweeping…" : "Sweep", enabled: !model.sweeping && model.project != nil, interactive: !snapshot) { model.runSweep() }
                        .accessibilityIdentifier("impact.sweep")
                }
            }
        }
        .accessibilityIdentifier("impact.sweepCard")
    }

    private func sweepColumn(_ c: ImpactSweep.Column, best: Bool) -> some View {
        let bad = !c.worse.isEmpty
        let (fill, stroke): (RGB, RGB) = best ? (t.diffAddFill, t.diffAddText) : bad ? (t.diffDelFill, t.diffDelText) : (t.window, t.separator)
        return VStack(spacing: 3) {
            Text(JSONFieldDiff.num(c.value)).wbFont(13, .bold, mono: true).foregroundStyle(t.text.color)
            Text(c.right).wbFont(12).foregroundStyle(t.text.color)
            Text(c.peopleLine).wbFont(11.5).foregroundStyle(t.text2.color)
            if c.isCurrent { Text("now").wbFont(10.5, .semibold).foregroundStyle(t.text3.color) }
        }
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity)
        .background(fill.color.opacity(best || bad ? 0.7 : 1), in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(stroke.color.opacity(best || bad ? 0.8 : 1), lineWidth: 1))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("impact.sweep.\(JSONFieldDiff.num(c.value))")
    }
}

// MARK: - The travel graph view

/// Four columns (change → blocks → where cases end → scenarios), fixed positions, curved wires drawn behind the nodes.
struct ImpactTravelView: View {
    let travel: ImpactTravel
    var interactive: Bool = true
    @Environment(\.wbTheme) private var t
    static let nodeW: CGFloat = 170, nodeH: CGFloat = 52, rowH: CGFloat = 78, colGap: CGFloat = 44

    var body: some View {
        let rows = (0...3).map { travel.column($0).count }.max() ?? 1
        let height = CGFloat(max(rows, 1)) * Self.rowH + 16
        let width = 4 * Self.nodeW + 3 * Self.colGap + 16
        let pos = positions(height: height)
        ZoomableContainer(id: "trials.impact", contentSize: CGSize(width: width, height: height), interactive: interactive) {
            ZStack(alignment: .topLeading) {
                Canvas { ctx, _ in
                    for e in travel.edges {
                        guard let a = pos[e.from], let b = pos[e.to] else { continue }
                        let from = CGPoint(x: a.x + Self.nodeW, y: a.y + Self.nodeH / 2), to = CGPoint(x: b.x, y: b.y + Self.nodeH / 2)
                        var path = Path()
                        path.move(to: from)
                        let mid = (from.x + to.x) / 2
                        path.addCurve(to: to, control1: CGPoint(x: mid, y: from.y), control2: CGPoint(x: mid, y: to.y))
                        let colour = tone(e.verdict) ?? t.separatorStrong
                        ctx.stroke(path, with: .color(colour.color), style: StrokeStyle(lineWidth: e.verdict == nil ? 1.2 : 2, dash: e.dashed ? [4, 4] : []))
                        var arrow = Path()
                        arrow.move(to: CGPoint(x: to.x - 7, y: to.y - 4)); arrow.addLine(to: to); arrow.addLine(to: CGPoint(x: to.x - 7, y: to.y + 4))
                        ctx.stroke(arrow, with: .color(colour.color), lineWidth: 1.5)
                    }
                }
                ForEach(travel.nodes) { n in
                    node(n).frame(width: Self.nodeW, height: Self.nodeH).offset(x: pos[n.id]?.x ?? 0, y: pos[n.id]?.y ?? 0)
                }
            }
            .frame(width: width, height: height, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(t.window.color.opacity(0.6), in: RoundedRectangle(cornerRadius: 9))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Where the change travelled")
    }

    func positions(height: CGFloat) -> [String: CGPoint] {
        var out: [String: CGPoint] = [:]
        for c in 0...3 {
            let col = travel.column(c)
            let top = (height - CGFloat(col.count) * Self.rowH) / 2 + (Self.rowH - Self.nodeH) / 2
            for (i, n) in col.enumerated() {
                out[n.id] = CGPoint(x: 8 + CGFloat(c) * (Self.nodeW + Self.colGap), y: top + CGFloat(i) * Self.rowH)
            }
        }
        return out
    }

    func tone(_ v: ImpactVerdict?) -> RGB? {
        switch v { case .worse?: return t.diffDelText; case .better?: return t.diffAddText; case .changed?: return t.mockInk; default: return nil }
    }

    @ViewBuilder func node(_ n: ImpactTravel.Node) -> some View {
        let isChange = n.kind == .change, rest = n.kind == .rest
        let stroke: RGB = isChange ? t.mockInk : tone(n.verdict) ?? (n.kind == .block ? t.accent : t.separatorStrong)
        let fill: RGB = isChange ? t.mockFill : n.kind == .scenario ? t.window : t.canvas
        ZStack(alignment: .topTrailing) {
            VStack(alignment: .leading, spacing: 2) {
                Text(n.label).wbFont(12.5, .semibold).foregroundStyle((rest ? t.text3 : t.text).color).lineLimit(1).truncationMode(.middle)
                Text(n.sub).wbFont(11).foregroundStyle((tone(n.verdict) ?? t.text2).color).lineLimit(1).truncationMode(.tail)
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(fill.color.opacity(rest ? 0.5 : 1), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(stroke.color, style: StrokeStyle(lineWidth: isChange || n.verdict != nil && !rest ? 2 : 1, dash: rest ? [4, 3] : [])))
            if let b = n.badge {
                Text(b > 0 ? "+\(b)" : "−\(abs(b))").wbFont(10.5, .bold).foregroundStyle(t.onAccent.color)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(t.accent.color, in: Capsule())
                    .offset(x: 6, y: -9)
            }
            if n.kind == .scenario, let v = n.verdict, v != .same {
                Text(v == .worse ? "FAIL" : v == .better ? "PASS" : "CHANGED").wbFont(9, .bold).foregroundStyle(t.onAccent.color)
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background((tone(v) ?? t.text2).color, in: RoundedRectangle(cornerRadius: 3))
                    .offset(x: -4, y: Self.nodeH - 8)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("impact.node.\(n.id)")
    }
}

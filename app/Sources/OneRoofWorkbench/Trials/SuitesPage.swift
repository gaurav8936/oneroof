import SwiftUI
import AppKit
import OneRoofCore

// LAB-2712 · Trials T3b · The Suites page (design 08_trials § 5.5; handoff screen 05_suites): `trials/suites.yaml` as
// columns of scenario cards (drag a card to another column: the file is written at once), the trigger → set → hold
// graph underneath (built from the same file), and the selected set's facts on the right. Theme tokens only; glyphs
// from the app's list.

public struct SuitesPage: View {
    @Bindable var model: SuitesPageModel
    var snapshot = false
    @Environment(\.wbTheme) private var t

    public init(model: SuitesPageModel) { self.model = model }
    init(model: SuitesPageModel, snapshot: Bool) { self.model = model; self.snapshot = snapshot }

    static let columnWidth: CGFloat = 214
    static let visibleCards = 6

    public var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: 18) {
                    header
                    if model.suites == nil {
                        Text(model.message ?? "No trial sets yet: + Suite writes \(TrialSuites.file).").wbFont(13).foregroundStyle(t.text2.color)
                    }
                    columns
                    Text("WHEN SUITES RUN, AND WHAT THEY HOLD BACK").wbFont(11, .bold).foregroundStyle(t.text2.color)
                    SuitesGraph(model: model, interactive: !snapshot)
                    if !model.problems.isEmpty {
                        ForEach(model.problems, id: \.self) { Text("X10 · \($0)").wbFont(11.5).foregroundStyle(t.diffDelText.color) }
                    }
                    Spacer(minLength: 0)
                }
                .padding(20)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                Rectangle().fill(t.separator.color).frame(width: 1)
                inspector.frame(width: 290).frame(maxHeight: .infinity, alignment: .top)
            }
            footer
        }
        .background(t.window.color)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("QA suites")
    }

    // MARK: Header

    var header: some View {
        HStack(spacing: 10) {
            Text(model.file ?? TrialSuites.file).wbFont(15, .semibold, mono: true).foregroundStyle(t.text.color)
            Text("SUITES").wbFont(10, .bold).foregroundStyle(t.onAccent.color)
                .padding(.horizontal, 6).padding(.vertical, 2).background(t.text.color, in: RoundedRectangle(cornerRadius: 4))
            Text("\(model.sets.count) suites · \(model.totalScenarios) scenarios · a scenario can sit in more than one")
                .wbFont(12.5).foregroundStyle(t.text2.color)
            Spacer()
            TrialsButton(title: "+ Suite", interactive: !snapshot) { model.addSet() }
                .accessibilityIdentifier("suites.add")
        }
    }

    // MARK: Columns

    var columns: some View {
        HStack(alignment: .top, spacing: 12) {
            ForEach(model.sets) { set in column(set) }
        }
    }

    @ViewBuilder func column(_ set: TrialSet) -> some View {
        let cards = model.cards(set.id)
        let open = model.expanded.contains(set.id)
        let shown = open ? cards : Array(cards.prefix(Self.visibleCards))
        let col = VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(set.name).wbFont(14, .semibold).foregroundStyle(t.text.color)
                Spacer()
                Text(model.score(set.id)).wbFont(11.5, .semibold, mono: true)
                    .foregroundStyle((model.hasFailure(set.id) ? t.diffDelText : t.diffAddText).color)
            }
            HStack(spacing: 6) {
                Text(set.modeText).wbFont(11, .semibold).foregroundStyle((set.mode == .real ? t.text : t.text2).color)
                Text(set.trigger == .touchedSave ? "touched parts" : set.triggerText).wbFont(11, .semibold).foregroundStyle(t.accentText.color).lineLimit(1)
                    .padding(.horizontal, 6).padding(.vertical, 1).background(t.selection.color, in: RoundedRectangle(cornerRadius: 4))
            }
            ForEach(shown) { c in card(c, in: set) }
            if cards.count > shown.count {
                moreButton("…  \(cards.count - shown.count) more", set.id)
            } else if open && cards.count > Self.visibleCards {
                moreButton("show fewer", set.id)
            }
            if !set.also.isEmpty {
                ForEach(set.also, id: \.self) { a in
                    Text("+ " + (a == "cross_place_checks" ? "X1–X12 cross-place checks" : a == "invariants" ? "invariants I1–I7 on every case" : a))
                        .wbFont(11.5, .semibold, mono: true).foregroundStyle(t.text2.color)
                        .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                        .background(t.window.color, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(t.separator.color, lineWidth: 1))
                }
            }
            Text("drop scenarios here").wbFont(11.5).foregroundStyle(t.text3.color)
                .frame(maxWidth: .infinity, minHeight: 30)
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(t.separatorStrong.color, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
        }
        .padding(12)
        .frame(width: Self.columnWidth, alignment: .topLeading)
        .background((model.selected == set.id ? t.selection : t.canvas).color.opacity(model.selected == set.id ? 0.55 : 1), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(model.selected == set.id ? t.accent.color : t.separator.color, lineWidth: model.selected == set.id ? 1.5 : 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(set.name), \(model.score(set.id)), \(set.modeText), \(set.triggerText)")
        if snapshot { col } else {
            col.contentShape(Rectangle())
                .onTapGesture { model.selected = set.id }
                .dropDestination(for: String.self) { items, _ in
                    guard let p = items.first else { return false }
                    return model.drop(p, on: set.id)
                }
                .accessibilityIdentifier("suites.column.\(set.id)")
        }
    }

    func moreButton(_ title: String, _ set: String) -> some View {
        let label = Text(title).wbFont(12, .semibold).foregroundStyle(t.text2.color)
            .padding(.horizontal, 10).padding(.vertical, 7).frame(maxWidth: .infinity, alignment: .leading)
            .background(t.window.color, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(t.separator.color, lineWidth: 1))
        return Group {
            if snapshot { label } else {
                Button { if model.expanded.contains(set) { model.expanded.remove(set) } else { model.expanded.insert(set) } } label: { label }.buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder func card(_ c: SuitesPageModel.Card, in set: TrialSet) -> some View {
        let failed = c.result == "fail", changed = c.result == "changed"
        let row = HStack(spacing: 7) {
            RoundedRectangle(cornerRadius: 4).stroke(t.accent.color, lineWidth: 1.2).frame(width: 18, height: 12)
            Text(c.label).wbFont(11.5, .bold, mono: true).foregroundStyle(t.text.color).fixedSize()
            Text(c.title ?? c.id).wbFont(12).foregroundStyle(t.text.color).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 0)
            if failed { TrialsPill(text: "fail", kind: .fail) } else if changed { TrialsPill(text: "changed", kind: .amber) }
            else if c.result == nil { Text("–").wbFont(11).foregroundStyle(t.text3.color) }
        }
        .padding(.horizontal, 9).padding(.vertical, 8)
        .background((failed ? t.diffDelFill : t.window).color, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke((failed ? t.diffDelText : t.separator).color.opacity(failed ? 0.6 : 1), lineWidth: 1))
        .help(c.id + (c.result.map { " · last result \($0)" } ?? " · not run yet"))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(c.label) \(c.title ?? c.id), \(c.result ?? "not run yet")")
        if snapshot { row } else {
            row.draggable(SuitesPageModel.payload(c.id, from: set.id))
                .contextMenu {
                    ForEach(model.sets.filter { $0.id != set.id }) { other in
                        Button("Move to \(other.name)") { model.move(c.id, from: set.id, to: other.id) }
                        Button("Copy to \(other.name)") { model.move(c.id, from: nil, to: other.id) }
                    }
                    Divider()
                    Button("Take out of \(set.name)") { model.remove(c.id, from: set.id) }
                }
                .accessibilityIdentifier("suites.card.\(set.id).\(c.id)")
        }
    }

    // MARK: Inspector

    var inspector: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("SUITE").wbFont(11, .bold).foregroundStyle(t.text2.color)
                Spacer()
                if model.acceptedWithoutAFix > 0 {
                    TrialsPill(text: "\(model.acceptedWithoutAFix) accepted without a fix", kind: .amber)
                }
            }
            if let s = model.selectedSet {
                Text(s.name).wbFont(18, .semibold).foregroundStyle(t.text.color)
                VStack(spacing: 0) {
                    fact("Scenarios", "\(model.members[s.id]?.count ?? 0)")
                    fact("Selects", s.select.text)
                    fact("Mode", s.modeText + (s.mode == .mock ? " · recordings only" : s.mode == .real ? " · \(s.runs ?? model.suites?.defaults.realRuns ?? 3) runs, all agree" : ""))
                    fact("Runs when", s.triggerText)
                    fact("Target", "emulator")
                    fact("Parallel", s.parallel.map { "\($0) scenarios" } ?? model.suites?.defaults.parallel.map { "\($0) scenarios" } ?? "cores − 1")
                    fact("Typical time", model.typicalTime(s.id))
                    fact("On fail", s.holds.isEmpty ? "nothing held" : s.holds.map { $0 == .badge ? "badge in the header" : "blocks " + $0.title }.joined(separator: " · "))
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("ONLY WHAT IT TOUCHES").wbFont(11, .bold).foregroundStyle(t.text2.color)
                Text("On a save, QA walks from the changed files to the scenarios whose last passing path crosses them, and runs only those of a must-pass set before Save as live. A scenario that never passed always runs. Save draft is never held.")
                    .wbFont(12).foregroundStyle(t.text.color).fixedSize(horizontal: false, vertical: true)
            }
            .padding(12).background(t.canvas.color, in: RoundedRectangle(cornerRadius: 10))
            if model.sets.contains(where: { $0.mode == .real }) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Ship gate is real mode").wbFont(12.5, .semibold).foregroundStyle(t.mockInk.color)
                    Text("Mocks never promote. The Ship gate swaps every model slot to its pinned real version; real runs arrive in Trials T7, so `run --set ship-gate` says \"not yet\".")
                        .wbFont(12).foregroundStyle(t.mockInk.color).fixedSize(horizontal: false, vertical: true)
                }
                .padding(12).background(t.mockFill.color, in: RoundedRectangle(cornerRadius: 10))
            }
            Spacer(minLength: 0)
        }
        .padding(18)
        .background(t.window.color)
    }

    func fact(_ k: String, _ v: String) -> some View {
        HStack(alignment: .top) {
            Text(k).wbFont(12).foregroundStyle(t.text2.color).frame(width: 92, alignment: .leading)
            Spacer(minLength: 6)
            Text(v).wbFont(12).foregroundStyle(t.text.color).multilineTextAlignment(.trailing).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 6)
        .overlay(alignment: .bottom) { Rectangle().fill(t.separator.color).frame(height: 1) }
    }

    // MARK: Footer

    var footer: some View {
        HStack(spacing: 14) {
            Text("● \(model.sets.count) suites").wbFont(12.5, .semibold).foregroundStyle(t.runBarInk.color)
            Text(model.message ?? model.footer).wbFont(12).foregroundStyle(t.runBarInk.color.opacity(0.9)).lineLimit(1)
            Spacer()
            if let s = model.selectedSet {
                TrialsButton(title: "Run \(s.name)", primary: true, enabled: s.mode == .mock, interactive: !snapshot) { model.onRun?(s.id) }
                    .help(s.mode == .mock ? "roof trials run --set \(s.id)" : "Real mode arrives in Trials T7")
            }
        }
        .padding(.horizontal, 16).frame(height: 44)
        .background(t.runBarReady.color)
    }
}

/// Triggers → sets → what they hold back, from the file (one block per trigger used, per set, per hold).
struct SuitesGraph: View {
    let model: SuitesPageModel
    var interactive: Bool = true
    @Environment(\.wbTheme) private var t

    static let box = CGSize(width: 150, height: 50)
    static let columnX: [CGFloat] = [0, 210, 430]
    static let rowH: CGFloat = 68

    func y(_ i: Int) -> CGFloat { CGFloat(i) * Self.rowH }

    var positions: [String: CGPoint] {
        var p: [String: CGPoint] = [:]
        for (i, tr) in model.triggerNodes.enumerated() { p["trigger:\(tr.rawValue)"] = CGPoint(x: Self.columnX[0], y: y(i)) }
        for (i, s) in model.sets.enumerated() { p["set:\(s.id)"] = CGPoint(x: Self.columnX[1], y: y(i)) }
        for (i, h) in model.holdNodes.enumerated() { p["hold:\(h.rawValue)"] = CGPoint(x: Self.columnX[2], y: y(i) + Self.rowH / 2) }
        return p
    }

    var body: some View {
        let pos = positions
        let rows = max(model.triggerNodes.count, model.sets.count, model.holdNodes.count + 1)
        let graphSize = CGSize(width: Self.columnX[2] + Self.box.width + 20, height: CGFloat(rows) * Self.rowH)
        ZoomableContainer(id: "trials.suites", contentSize: graphSize, interactive: interactive) {
            ZStack(alignment: .topLeading) {
                Canvas { ctx, _ in
                    for e in model.edges {
                        guard let a = pos[e.from], let b = pos[e.to] else { continue }
                        let from = CGPoint(x: a.x + Self.box.width, y: a.y + Self.box.height / 2), to = CGPoint(x: b.x, y: b.y + Self.box.height / 2)
                        var path = Path()
                        path.move(to: from)
                        path.addCurve(to: to, control1: CGPoint(x: from.x + 40, y: from.y), control2: CGPoint(x: to.x - 40, y: to.y))
                        ctx.stroke(path, with: .color(t.text3.color), lineWidth: 1.2)
                        var arrow = Path()
                        arrow.move(to: to); arrow.addLine(to: CGPoint(x: to.x - 7, y: to.y - 4)); arrow.addLine(to: CGPoint(x: to.x - 7, y: to.y + 4)); arrow.closeSubpath()
                        ctx.fill(arrow, with: .color(t.text3.color))
                    }
                }
                .frame(width: graphSize.width, height: graphSize.height)
                ForEach(Array(model.edges.enumerated()), id: \.offset) { _, e in
                    if let l = e.label, let a = pos[e.from], let b = pos[e.to] {
                        Text(l).wbFont(10, .semibold).foregroundStyle(t.text.color)
                            .padding(.horizontal, 4).padding(.vertical, 1)
                            .background(t.window.color, in: RoundedRectangle(cornerRadius: 4))
                            .overlay(RoundedRectangle(cornerRadius: 4).stroke(t.separator.color, lineWidth: 1))
                            .fixedSize()
                            .offset(x: (a.x + Self.box.width + b.x) / 2 - 24, y: (a.y + b.y) / 2 + Self.box.height / 2 - 9)
                    }
                }
                ForEach(model.triggerNodes, id: \.self) { tr in
                    node(tr.title, tr.sub, kind: .trigger).offset(x: pos["trigger:\(tr.rawValue)"]!.x, y: pos["trigger:\(tr.rawValue)"]!.y)
                }
                ForEach(model.sets) { s in
                    node("\(s.name) · \(model.members[s.id]?.count ?? 0)", s.modeText, kind: model.selected == s.id ? .selectedSet : .set)
                        .offset(x: pos["set:\(s.id)"]!.x, y: pos["set:\(s.id)"]!.y)
                }
                ForEach(model.holdNodes, id: \.self) { h in
                    node(h.title, h == .saveAsLive ? "per place" : h == .promote ? "in Ship" : "red when broken", kind: h == .badge ? .badge : .hold)
                        .offset(x: pos["hold:\(h.rawValue)"]!.x, y: pos["hold:\(h.rawValue)"]!.y)
                }
            }
            .frame(width: graphSize.width, height: graphSize.height, alignment: .topLeading)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(model.edges.map { "\($0.from) to \($0.to)" + ($0.label.map { ", \($0)" } ?? "") }.joined(separator: "; "))
    }

    enum Kind { case trigger, set, selectedSet, hold, badge }

    func node(_ title: String, _ sub: String, kind: Kind) -> some View {
        let (fill, ink, stroke, width): (RGB, RGB, RGB, CGFloat) = {
            switch kind {
            case .trigger: return (t.selection, t.text, t.accent, 1)
            case .set: return (t.window, t.text, t.accent, 1)
            case .selectedSet: return (t.window, t.text, t.accent, 2.5)
            case .hold: return (t.mockFill, t.mockInk, t.mockFill, 0)
            case .badge: return (t.text, t.window, t.text, 0)
            }
        }()
        return VStack(alignment: .leading, spacing: 2) {
            Text(title).wbFont(12.5, .semibold).foregroundStyle(ink.color).lineLimit(1)
            Text(sub).wbFont(11).foregroundStyle(ink.color.opacity(0.75)).lineLimit(1)
        }
        .padding(.horizontal, 10)
        .frame(width: Self.box.width, height: Self.box.height, alignment: .leading)
        .background(fill.color, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(stroke.color, lineWidth: width))
    }
}

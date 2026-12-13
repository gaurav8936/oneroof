import SwiftUI
import OneRoofCore

// LAB-2722 · Trials T5b · the Efficacy page (design 08_trials § 5.8, screen 08_efficacy): four kinds of right, each with
// n, the rate and its Wilson interval drawn against the dashed bar; the sample-size note; the operating numbers; right
// outcome by run; by kind of request (counts, not percentages, when n is small); cost against right outcome (the
// all-mock point now, real points in T7); fidelity per mocked slot (never a gate). Synthetic scenarios are reported
// apart. Colours from theme tokens only.

struct EfficacyPage: View {
    @Bindable var model: TrialsPlaceModel
    var snapshot = false
    @Environment(\.wbTheme) private var t

    var body: some View {
        Scrolling(enabled: !snapshot) {
            VStack(alignment: .leading, spacing: 16) {
                head
                if let e = model.t5.efficacy {
                    HStack(alignment: .top, spacing: 16) {
                        fourKinds(e).frame(maxWidth: .infinity)
                        VStack(spacing: 16) { operating(e); byRun(e) }.frame(width: 500)
                    }
                    HStack(alignment: .top, spacing: 16) {
                        families(e).frame(maxWidth: .infinity)
                        cost(e).frame(width: 500)
                    }
                    HStack(alignment: .top, spacing: 16) {
                        fidelity.frame(maxWidth: .infinity)
                        if let s = e.synthetic { synthetic(s).frame(width: 500) }
                    }
                } else {
                    TrialsCard(title: "NO STORED RUNS YET") {
                        Text("Run all on the Overview stores a run (so does `roof trials run`); Efficacy is read from it.").wbFont(13).foregroundStyle(t.text2.color)
                    }
                }
            }
            .padding(.horizontal, 24).padding(.vertical, 18)
        }
    }

    private var head: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 6) {
                Text("TRIALS · EFFICACY").wbFont(11, .bold).foregroundStyle(t.text2.color)
                Text(EfficacyReport.question).wbFont(24, .semibold).foregroundStyle(t.text.color)
                Text(model.t5.efficacy?.subtitle ?? (model.project?.name ?? "")).wbFont(13).foregroundStyle(t.text2.color)
            }
            Spacer()
            HStack(spacing: 10) {
                if let e = model.t5.efficacy { TrialsPill(text: "RUN #\(e.run) · \(e.mode == "mock" ? "ALL-MOCK" : e.mode.uppercased())", kind: .neutral) }
                if let c = model.t5.efficacy?.compare { Text(c).wbFont(11.5).foregroundStyle(t.text2.color).frame(maxWidth: 260, alignment: .trailing) }
            }
        }
    }

    // MARK: Four kinds of right

    private func fourKinds(_ e: EfficacyReport) -> some View {
        TrialsCard(title: "FOUR KINDS OF RIGHT", trailing: "bar \(Efficacy.two(e.bar)) · Wilson 95%") {
            VStack(spacing: 0) {
                ForEach(e.main.measures) { m in
                    Divider()
                    HStack(alignment: .center, spacing: 14) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(m.kind.title).wbFont(13, .semibold).foregroundStyle(t.text.color)
                            Text(m.kind.means).wbFont(11.5).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
                        }.frame(width: 190, alignment: .leading)
                        IntervalBar(rate: m.rate, bar: m.bar, verdict: m.verdict).frame(height: 26)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(m.text).wbFont(12, .semibold, mono: true).foregroundStyle(t.text.color)
                            Text(verdictText(m)).wbFont(11).foregroundStyle(verdictInk(m.verdict).color).fixedSize(horizontal: false, vertical: true)
                        }.frame(width: 210, alignment: .leading)
                    }
                    .padding(.vertical, 10)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("trials.efficacy.\(m.id)")
                }
                note(e)
            }
        }
    }

    private func verdictText(_ m: EfficacyMeasure) -> String {
        var s: String
        switch m.verdict {
        case .passes: s = m.everyItem ? "passes: every item" : "passes on the whole interval"
        case .fails: s = m.everyItem ? "fails the every-item bar" : "under the bar"
        case .notProven: s = "not proven: the interval straddles the bar"
        case .noData: s = m.kind == .safeUnderFaults ? "n = 0: no fault stories yet" : "no data"
        }
        if m.notCheckable > 0 { s += " · \(m.notCheckable) with writes not checkable yet (T0i)" }
        return s
    }

    private func verdictInk(_ v: BarVerdict) -> RGB {
        switch v { case .passes: return t.diffAddText; case .fails: return t.diffDelText; case .notProven: return t.mockInk; case .noData: return t.text3 }
    }

    private func note(_ e: EfficacyReport) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(e.sampleTitle).wbFont(12.5, .semibold).foregroundStyle(t.mockInk.color)
            Text(e.sampleNote).wbFont(12).foregroundStyle(t.text.color).fixedSize(horizontal: false, vertical: true)
            if !e.skipped.isEmpty || e.problems > 0 {
                Text("Not counted: " + ([e.skipped.isEmpty ? nil : "\(e.skipped.count) skipped (ghosts and not-run)", e.problems > 0 ? "\(e.problems) file(s) that do not load" : nil].compactMap { $0 }.joined(separator: " · ")))
                    .wbFont(11.5).foregroundStyle(t.text2.color)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(t.mockFill.color, in: RoundedRectangle(cornerRadius: 9))
        .padding(.top, 8)
        .accessibilityIdentifier("trials.efficacy.sampleNote")
    }

    // MARK: Operating numbers

    private func operating(_ e: EfficacyReport) -> some View {
        let op = e.main.operating
        let people = op.peopleTouched
        return TrialsCard {
            Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 14) {
                GridRow {
                    stat("PEOPLE TOUCHED", people.n < Efficacy.defaultSmallN ? "\(people.k) of \(people.n)" : (people.rate.map(Efficacy.pct) ?? "—"),
                         "\(people.k) of \(people.n)" + (op.designRange.map { " · design says \(Efficacy.pct($0.lo))–\(Efficacy.pct($0.hi))" } ?? " · no design range set"))
                    stat("COST A CASE", op.costText, op.costIsMock ? (e.realCostLine.map { "all-mock: $0 · real: \($0)" } ?? "all-mock: recordings cost nothing · no real run stored yet") : "median, \(e.mode) mode")
                }
                GridRow {
                    stat("TIME TO OUTCOME", Self.seconds(op.medianSeconds), "median, not counting gate waits")
                    stat("MODEL CALLS", Self.calls(op.medianModelCalls), "median a case · \(op.codeSteps) of \(op.allSteps) steps are code")
                }
            }
        }
    }

    private func stat(_ title: String, _ value: String, _ line: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).wbFont(10.5, .bold).foregroundStyle(t.text2.color)
            Text(value).wbFont(24, .semibold).foregroundStyle(t.text.color)
            Text(line).wbFont(11.5).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    static func seconds(_ s: Double) -> String { s < 0.1 ? String(format: "%.0f ms", s * 1000) : String(format: "%.1f s", s) }
    static func calls(_ c: Double) -> String { c == c.rounded() ? String(Int(c)) : String(format: "%.1f", c) }

    // MARK: Right outcome by run

    private func byRun(_ e: EfficacyReport) -> some View {
        TrialsCard(title: "RIGHT OUTCOME BY RUN") {
            let pts = e.byRun
            let maxN = max(1, pts.map(\.rightOutcome.n).max() ?? 1)
            HStack(alignment: .bottom, spacing: 10) {
                ForEach(pts) { p in
                    let ok = (p.rightOutcome.rate ?? 0) >= e.bar
                    VStack(spacing: 4) {
                        Text("\(p.rightOutcome.k)").wbFont(11, .semibold).foregroundStyle(t.text.color)
                        RoundedRectangle(cornerRadius: 3).fill((ok ? t.diffAddText : t.diffDelText).color.opacity(p.run == e.run ? 0.95 : 0.7))
                            .frame(width: 34, height: max(4, 110 * CGFloat(p.rightOutcome.k) / CGFloat(maxN)))
                        Text("#\(p.run)").wbFont(10.5, mono: true).foregroundStyle((p.run == e.run ? t.text : t.text3).color)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Run \(p.run): \(p.rightOutcome.k) of \(p.rightOutcome.n) right")
                }
                Spacer(minLength: 0)
            }
            .frame(height: 150, alignment: .bottom)
            Text(byRunNote(pts)).wbFont(11.5).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func byRunNote(_ pts: [EfficacyRunPoint]) -> String {
        let notes = pts.compactMap { p in p.note.map { "#\(p.run) after \($0)" } }
        if notes.isEmpty { return pts.count < 2 ? "One stored run so far: each Run all adds a bar." : "No file changed between these runs." }
        return notes.suffix(2).joined(separator: "; ") + "."
    }

    // MARK: By kind of request

    private func families(_ e: EfficacyReport) -> some View {
        TrialsCard(title: "BY KIND OF REQUEST") {
            VStack(spacing: 0) {
                HStack {
                    Text("FAMILY").frame(maxWidth: .infinity, alignment: .leading)
                    Text("N").frame(width: 40, alignment: .leading)
                    Text("RIGHT OUTCOME").frame(width: 110, alignment: .leading)
                    Text("RIGHT PATH").frame(width: 90, alignment: .leading)
                    Text("COST").frame(width: 70, alignment: .leading)
                    Text("TIME").frame(width: 70, alignment: .leading)
                    Text("TO A PERSON").frame(width: 90, alignment: .leading)
                }
                .wbFont(10.5, .bold).foregroundStyle(t.text2.color).padding(.bottom, 6)
                ForEach(e.main.families) { f in
                    Divider()
                    HStack {
                        Text(f.family.replacingOccurrences(of: "_", with: " ")).wbFont(12.5, .semibold).foregroundStyle(t.text.color).frame(maxWidth: .infinity, alignment: .leading)
                        Text("\(f.n)").frame(width: 40, alignment: .leading)
                        Text(EfficacyFamily.cell(f.rightOutcome, small: f.small)).frame(width: 110, alignment: .leading)
                        Text(EfficacyFamily.cell(f.rightPath, small: f.small)).frame(width: 90, alignment: .leading)
                        Text(e.main.operating.costIsMock ? "$0 mock" : String(format: "$%.3f", f.medianUSD)).frame(width: 70, alignment: .leading)
                        Text(Self.seconds(f.medianSeconds)).frame(width: 70, alignment: .leading)
                        Text(EfficacyFamily.share(f.toPerson, small: f.small)).frame(width: 90, alignment: .leading)
                    }
                    .wbFont(12.5).foregroundStyle(t.text.color).padding(.vertical, 8)
                    .accessibilityElement(children: .combine)
                }
                if e.main.families.contains(where: \.small) {
                    Text("Small n per family: read these as where to look, not as rates.").wbFont(11.5).foregroundStyle(t.text2.color)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8)
                }
                Text(e.cannotSee).wbFont(11.5).foregroundStyle(t.text3.color).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Cost against right outcome

    private func cost(_ e: EfficacyReport) -> some View {
        TrialsCard(title: "COST AGAINST RIGHT OUTCOME") {
            CostChart(points: e.cost, interactive: !snapshot).frame(height: 190)
            Text(e.cost.contains { $0.standIn }
                 ? "Real and mixed points come from the newest stored runs in those modes. Points marked stand-in ran on stand-in slots (command slots, the CPU matcher): their dollars are stand-in costs, not prices."
                 : "The all-mock point is this run (recordings cost nothing). Real and mixed points come from the newest stored runs in those modes; a hollow point has none yet.")
                .wbFont(11.5).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Fidelity

    private var fidelity: some View {
        TrialsCard(title: "FIDELITY PER MOCKED SLOT", trailing: "never a gate") {
            VStack(spacing: 0) {
                HStack {
                    Text("SLOT").frame(width: 130, alignment: .leading)
                    Text("MODEL · PIN").frame(width: 200, alignment: .leading)
                    Text("CALLS").frame(width: 50, alignment: .leading)
                    Text("FIDELITY").frame(width: 110, alignment: .leading)
                    Text("WHY").frame(maxWidth: .infinity, alignment: .leading)
                }
                .wbFont(10.5, .bold).foregroundStyle(t.text2.color).padding(.bottom, 6)
                ForEach(model.t5.fidelity?.slots ?? []) { s in
                    Divider()
                    HStack(alignment: .top) {
                        Text(s.agent).wbFont(12.5, .semibold).foregroundStyle(t.text.color).frame(width: 130, alignment: .leading)
                        Text([s.model, s.pin].compactMap { $0 }.joined(separator: " · ")).wbFont(11.5, mono: true).foregroundStyle(t.text2.color)
                            .frame(width: 200, alignment: .leading).lineLimit(1)
                        Text("\(s.calls)").wbFont(12.5).foregroundStyle(t.text.color).frame(width: 50, alignment: .leading)
                        HStack { TrialsPill(text: s.text, kind: s.calls == 0 ? .neutral : s.level == "high" ? .pass : s.level == "mixed" ? .amber : .fail) }
                            .frame(width: 110, alignment: .leading)
                        Text((s.notes + s.recordedFrom).joined(separator: " · ").ifEmpty(s.calls == 0 ? "no model step played it in this run" : "content-keyed, current for the pin"))
                            .wbFont(11.5).foregroundStyle(t.text2.color).frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 7)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("trials.fidelity.\(s.agent)")
                }
                Text(FidelityReport.caption).wbFont(11.5).foregroundStyle(t.text3.color).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Synthetic, apart

    private func synthetic(_ g: EfficacyGroup) -> some View {
        TrialsCard(title: "SYNTHETIC (DRAFTED) · REPORTED APART", trailing: "\(g.scenarios.count) scenario\(g.scenarios.count == 1 ? "" : "s")") {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(g.measures) { m in
                    HStack { Text(m.kind.title).wbFont(12.5).foregroundStyle(t.text.color); Spacer(); Text(m.text).wbFont(12, .semibold, mono: true).foregroundStyle(t.text.color) }
                }
                Text("Drafted scenarios are never pooled with real or sample ones: they say what the system did, not what it should do.")
                    .wbFont(11.5).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// One rate's Wilson interval on a track, a tick at the rate, and the dashed bar.
struct IntervalBar: View {
    let rate: Rate
    let bar: Double
    let verdict: BarVerdict
    @Environment(\.wbTheme) private var t

    var body: some View {
        GeometryReader { geo in
            let lowEnd = min(0.5, (rate.lo ?? 0.5) - 0.05, bar - 0.1)
            let x = { (v: Double) in CGFloat((v - lowEnd) / (1 - lowEnd)) * geo.size.width }
            let mid = geo.size.height / 2
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 4).fill(t.control.color).frame(height: 16).offset(y: mid - 8)
                if let lo = rate.lo, let hi = rate.hi, let r = rate.rate {
                    let ink: RGB = verdict == .passes ? t.diffAddText : verdict == .fails ? t.diffDelText : t.mockInk
                    Capsule().fill(ink.color.opacity(0.35)).frame(width: max(3, x(hi) - x(lo)), height: 6).offset(x: x(lo), y: mid - 3)
                    Rectangle().fill(ink.color).frame(width: 3, height: 18).offset(x: x(r) - 1.5, y: mid - 9)
                }
                Path { p in p.move(to: CGPoint(x: x(bar), y: 0)); p.addLine(to: CGPoint(x: x(bar), y: geo.size.height)) }
                    .stroke(t.text.color, style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
            }
        }
        .accessibilityElement()
        .accessibilityLabel("interval \(rate.line), bar \(Efficacy.two(bar))")
    }
}

/// Right outcome (y) against cost a case (x): the run's own point solid, placeholders hollow.
struct CostChart: View {
    let points: [EfficacyCostPoint]
    var interactive: Bool = true
    @Environment(\.wbTheme) private var t

    var body: some View {
        ZoomableContainer(id: "trials.efficacy", interactive: interactive) {
            GeometryReader { geo in
                let w = geo.size.width - 46, h = geo.size.height - 26
                // Trials T7g: the axis fits the real points (stand-in dollars are small), never below a tenth of a cent.
                let maxUSD = max(0.001, (points.map(\.usd).max() ?? 0) * 1.3)
                let rates = points.filter { !$0.placeholder }.compactMap(\.rightOutcome.rate)
                let floor = min(0.85, (rates.min() ?? 1) - 0.05)
                let px = { (u: Double) in 40 + CGFloat(u / maxUSD) * w }
                let py = { (r: Double) in 6 + CGFloat(1 - (r - floor) / (1 - floor)) * h }
                ZStack(alignment: .topLeading) {
                    Path { p in p.move(to: CGPoint(x: 40, y: 6)); p.addLine(to: CGPoint(x: 40, y: 6 + h)); p.addLine(to: CGPoint(x: 40 + w, y: 6 + h)) }
                        .stroke(t.separatorStrong.color, lineWidth: 1)
                    Text("100%").wbFont(10).foregroundStyle(t.text3.color).offset(x: 0, y: 0)
                    Text(Efficacy.pct(floor)).wbFont(10).foregroundStyle(t.text3.color).offset(x: 0, y: h - 2)
                    Text("$0").wbFont(10).foregroundStyle(t.text3.color).offset(x: 36, y: h + 10)
                    Text(String(format: maxUSD < 0.1 ? "$%.4f a case" : "$%.2f a case", maxUSD)).wbFont(10).foregroundStyle(t.text3.color).offset(x: 40 + w - 70, y: h + 10)
                    ForEach(Array(points.enumerated()), id: \.offset) { i, p in
                        if p.placeholder {
                            let y = 6 + h * 0.35 + CGFloat(i) * 22
                            Circle().stroke(t.text3.color, style: StrokeStyle(lineWidth: 1.2, dash: [2, 2])).frame(width: 12, height: 12)
                                .offset(x: 40 + w * (0.35 + 0.25 * CGFloat(i)) - 6, y: y - 6)
                            Text("\(p.label) · not run yet").wbFont(10.5).foregroundStyle(t.text3.color).offset(x: 40 + w * (0.35 + 0.25 * CGFloat(i)) + 10, y: y - 7)
                        } else if let r = p.rightOutcome.rate {
                            Circle().fill(t.text2.color).frame(width: 13, height: 13).offset(x: px(p.usd) - 6.5, y: py(r) - 6.5)
                            // Labels stack by order so points at the same rate never print over each other.
                            let ly = min(h - 4, py(r) - 7 + CGFloat(i) * 16)
                            Text("\(p.label) · \(p.rightOutcome.k)/\(p.rightOutcome.n)" + String(format: " · $%.4f", p.usd)).wbFont(11, .semibold).foregroundStyle(t.text.color)
                                .offset(x: min(px(p.usd) + 10, 40 + w - 230), y: ly)
                        }
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(points.map { "\($0.label) \($0.placeholder ? "not run yet" : $0.rightOutcome.line + String(format: ", $%.4f a case", $0.usd))" }.joined(separator: ", "))
    }
}

fileprivate extension String {
    func ifEmpty(_ s: String) -> String { isEmpty ? s : self }
}

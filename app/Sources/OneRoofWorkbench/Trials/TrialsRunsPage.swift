import SwiftUI
import OneRoofCore

// LAB-2559 · Trials T1c · the Runs page (design 08_trials § 5.6, screen 06_run): the run list, the scenario grid (one
// tile per scenario, green or red, each opens its replay), the failed table (where, expected, got, Replay), the run
// facts (started by, the change, scenarios run, project commit + unsaved-diff hash, recordings hash, seed, recordings
// missing), the outcome diff against the run before ("Compare with #n"), and the map coloured by where the run failed.

struct TrialsRunsPage: View {
    @Bindable var model: TrialsPlaceModel
    var snapshot = false
    @Environment(\.wbTheme) private var t

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Scrolling(enabled: !snapshot) {
                    VStack(alignment: .leading, spacing: 16) {
                        if let r = model.run {
                            head(r)
                            grid(r)
                            if !model.failing.isEmpty { failedTable(r) }
                            if model.comparing { compare(r) }
                            mapCard
                        } else {
                            Text("No stored runs yet: Run all on the Overview stores one, as `roof trials run` does.").wbFont(13).foregroundStyle(t.text2.color)
                        }
                    }
                    .padding(.horizontal, 24).padding(.vertical, 16)
                }
                .frame(maxWidth: .infinity)
                Divider()
                Scrolling(enabled: !snapshot) { side.padding(16) }.frame(width: 320)
            }
            if let line = model.runBarLine { runBar(line) }
        }
    }

    private func head(_ r: StoredRun) -> some View {
        HStack(spacing: 10) {
            Text("run #\(r.number) · \(r.set == "all" ? "All scenarios" : r.set)").wbFont(15, .semibold, mono: true).foregroundStyle(t.text.color)
            TrialsPill(text: r.score, kind: r.ok && r.changed == 0 ? .pass : .fail)
            Text("\(r.mode == "mock" ? "all-mock" : r.mode) · \(r.target) · \(String(format: "%.2f", r.seconds)) s · \(String(format: "$%.3f", r.scenarios.compactMap { $0.outcome?.usd }.reduce(0, +)))")
                .wbFont(12.5).foregroundStyle(t.text2.color)
            Spacer()
            if let p = model.previous {
                TrialsButton(title: model.comparing ? "Hide the diff with #\(p.number)" : "Compare with #\(p.number)", interactive: !snapshot) { model.comparing.toggle() }
                    .accessibilityIdentifier("trials.compare")
            }
            TrialsButton(title: "Re-run failed", enabled: !model.failing.isEmpty && !model.isRunning, interactive: !snapshot) { model.rerunFailed() }
        }
    }

    private func grid(_ r: StoredRun) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("\(r.scenarios.count) SCENARIOS · CLICK ONE TO OPEN IT").wbFont(11, .bold).foregroundStyle(t.text2.color)
                Spacer()
                Text("● \(r.passed) pass").wbFont(12).foregroundStyle(t.diffAddText.color)
                Text("● \(r.failed + r.changed) not passing").wbFont(12).foregroundStyle(t.diffDelText.color)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 58, maximum: 70), spacing: 6)], alignment: .leading, spacing: 6) {
                ForEach(r.scenarios, id: \.id) { s in tile(s) }
            }
        }
    }

    @ViewBuilder private func tile(_ s: StoredScenario) -> some View {
        let fill: RGB = s.passed ? (t.ring(.lit) ?? t.accent) : s.result == "skipped" ? t.control : (t.ring(.error) ?? t.accent)
        let label = Text(TrialsPlaceModel.tileLabel(s)).wbFont(11, .bold, mono: true).foregroundStyle((s.result == "skipped" ? t.text2 : t.runBarInk).color)
            .frame(maxWidth: .infinity, minHeight: 26)
            .background(fill.color, in: RoundedRectangle(cornerRadius: 6))
        if snapshot { label } else {
            Button { model.openReplay(s.id) } label: { label }.buttonStyle(.plain)
                .help("\(s.id): \(s.result)")
                .accessibilityLabel("\(s.id), \(s.result)")
                .accessibilityIdentifier("trials.tile.\(s.id)")
        }
    }

    private func failedTable(_ r: StoredRun) -> some View {
        TrialsCard {
            VStack(spacing: 0) {
                HStack(alignment: .top) {
                    Text("FAILED").frame(maxWidth: .infinity, alignment: .leading)
                    Text("WHERE").frame(width: 170, alignment: .leading)
                    Text("EXPECTED").frame(width: 190, alignment: .leading)
                    Text("GOT").frame(width: 190, alignment: .leading)
                    Text("").frame(width: 70)
                }
                .wbFont(10.5, .bold).foregroundStyle(t.text2.color).padding(.bottom, 6)
                ForEach(model.failing, id: \.id) { s in
                    Divider()
                    let f = s.broken.first
                    let ge = s.result == "changed" ? (got: s.baselineDiff.first ?? "changed", expected: "the accepted baseline") : TrialsPlaceModel.gotExpected(f)
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(TrialsPlaceModel.tileLabel(s)) · \(s.id)").wbFont(12.5, .semibold).foregroundStyle(t.text.color)
                            Text(s.title ?? "").wbFont(11.5).foregroundStyle(t.text2.color).lineLimit(2)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        Text(TrialsOverview.failedBlock(s).map(TrialsOverview.blockName).map { "\($0) · \(f?.id ?? s.result)" } ?? (f?.id ?? s.result))
                            .wbFont(12).foregroundStyle(t.text.color).frame(width: 170, alignment: .leading)
                        Text(ge.expected).wbFont(12).foregroundStyle(t.text.color).frame(width: 190, alignment: .leading)
                        Text(ge.got).wbFont(12).foregroundStyle(t.diffDelText.color).frame(width: 190, alignment: .leading)
                        Group {
                            if snapshot { Text("Replay ▸").wbFont(12, .semibold).foregroundStyle(t.accentText.color) }
                            else { Button("Replay ▸") { model.openReplay(s.id) }.buttonStyle(.plain).wbFont(12, .semibold).foregroundStyle(t.accentText.color) }
                        }.frame(width: 70, alignment: .trailing)
                    }
                    .padding(.vertical, 8)
                }
            }
        }
    }

    /// The outcome diff against the run before: per scenario, what the normalised outcome did differently (H2's diff).
    private func compare(_ r: StoredRun) -> some View {
        TrialsCard(title: "OUTCOME DIFF · RUN #\(model.previous?.number ?? 0) → #\(r.number)") {
            let rows: [(String, [String], String, String)] = r.scenarios.compactMap { s in
                guard let p = model.previous?.scenario(s.id) else { return (s.id, ["new in this run"], "—", s.result) }
                let d = (p.outcome != nil && s.outcome != nil) ? Baselines.diff(p.outcome!, s.outcome!) : []
                return (d.isEmpty && p.result == s.result) ? nil : (s.id, d.isEmpty ? ["same outcome"] : d, p.result, s.result)
            }
            if rows.isEmpty { Text("Every scenario's outcome is the same as in run #\(model.previous?.number ?? 0).").wbFont(12.5).foregroundStyle(t.text2.color) }
            ForEach(rows, id: \.0) { row in
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(row.0).wbFont(12.5, .semibold).foregroundStyle(t.text.color)
                        TrialsPill(text: "\(row.2) → \(row.3)", kind: row.3 == "pass" ? .pass : .fail)
                    }
                    ForEach(row.1.prefix(4), id: \.self) { Text($0).wbFont(11.5, mono: true).foregroundStyle(t.text2.color) }
                }
            }
        }
    }

    private var mapCard: some View {
        TrialsCard(title: "WHERE SCENARIOS FAILED, ON THE MAP") {
            if let wb = model.heatMap { TrialsCanvas(model: wb, snapshot: snapshot, id: "trials.runs").frame(height: 400).clipShape(RoundedRectangle(cornerRadius: 9)) }
        }
    }

    // MARK: The side: run list and run facts

    private var side: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("RUNS").wbFont(11, .bold).foregroundStyle(t.text2.color)
            ForEach(model.runs.prefix(snapshot ? 6 : 50), id: \.number) { r in runRow(r) }
            if let r = model.run { facts(r) }
        }
    }

    @ViewBuilder private func runRow(_ r: StoredRunSummary) -> some View {
        let on = model.run?.number == r.number
        let row = VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text("#\(r.number) · \(r.set == "all" ? "All scenarios" : r.set)").wbFont(12.5, .semibold, mono: true).foregroundStyle(t.text.color).lineLimit(1)
                Spacer()
                TrialsPill(text: r.score, kind: r.ok && r.changed == 0 ? .pass : .fail)
            }
            Text("\(r.trigger) · \(RunStore.age(r.date, now: model.now()))").wbFont(11.5).foregroundStyle(t.text2.color)
        }
        .padding(10)
        .background((on ? t.selection : t.canvas).color, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke((on ? t.accent : t.separator).color, lineWidth: on ? 1.5 : 1))
        if snapshot { row } else {
            Button { model.select(r.number) } label: { row }.buttonStyle(.plain).accessibilityIdentifier("trials.run.\(r.number)")
        }
    }

    private func facts(_ r: StoredRun) -> some View {
        let files = model.previous.map { RunStore.changedFiles(from: $0.stamps, to: r.stamps) } ?? r.stamps.unsaved
        let change = files.isEmpty ? (model.previous == nil ? "the first stored run" : "no file changed since #\(model.previous!.number)")
            : files.prefix(2).joined(separator: ", ") + (files.count > 2 ? " +\(files.count - 2)" : "")
        let rows: [(String, String)] = [
            ("Started by", r.trigger),
            ("The change", change),
            ("Scenarios run", "\(r.total - r.skipped) of \(r.total) (\(r.set))"),
            ("Project at", r.stamps.commit.map { $0 + (r.stamps.unsaved.isEmpty ? "" : " + \(r.stamps.unsaved.count) unsaved") } ?? "not a git checkout"),
            ("Unsaved diff", r.stamps.unsavedDiffHash.map(Self.shortHash) ?? "—"),
            ("Project hash", Self.shortHash(r.stamps.projectHash)),
            ("Recordings", Self.shortHash(r.stamps.recordingsHash)),
            ("Recordings missing", "\(r.recordingsMissing)"),
            ("Seed", "\(r.stamps.seed) · all-mock"),
        ]
        return VStack(alignment: .leading, spacing: 8) {
            Text("RUN #\(r.number)").wbFont(11, .bold).foregroundStyle(t.text2.color).padding(.top, 6)
            ForEach(rows, id: \.0) { k, v in
                HStack(alignment: .top) {
                    Text(k).wbFont(12).foregroundStyle(t.text2.color)
                    Spacer(minLength: 8)
                    Text(v).wbFont(12, mono: v.hasPrefix("sha") || k == "Project at").foregroundStyle(t.text.color).multilineTextAlignment(.trailing)
                }
                Divider()
            }
        }
    }

    static func shortHash(_ h: String) -> String {
        guard let r = h.range(of: "sha256:") else { return h }
        return "sha256:" + String(h[r.upperBound...].prefix(10))
    }

    private func runBar(_ line: String) -> some View {
        HStack(spacing: 12) {
            Text("● \(model.failing.count) not passing").wbFont(12.5, .semibold).foregroundStyle(t.runBarInk.color)
            Text(line).wbFont(12.5).foregroundStyle(t.runBarInk.color.opacity(0.85))
            Spacer()
            if let s = model.failing.first {
                TrialsButton(title: "Replay \(TrialsOverviewPage.short(s.id))", interactive: !snapshot) { model.openReplay(s.id) }
            }
        }
        .padding(.horizontal, 20).frame(height: 46)
        .background(t.runBarProblems.color)
    }
}

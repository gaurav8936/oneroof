import SwiftUI
import OneRoofCore

// LAB-2703 · Trials T1b · the Overview (design 08_trials § 5.1, screen 01_overview): the question as the title, the
// broken-by-a-change banner, five tiles (counts now; intervals, faults and coverage say which phase fills them), the
// system map coloured by the last run (green passed, red failed here, a badge counting scenarios), the trial-set table
// and "Where to look next". Everything is read from one stored run (`TrialsOverview`), so it opens in ≤ 300 ms.

struct TrialsOverviewPage: View {
    @Bindable var model: TrialsPlaceModel
    var snapshot = false
    @Environment(\.wbTheme) private var t

    var body: some View {
        Scrolling(enabled: !snapshot) {
            VStack(alignment: .leading, spacing: 16) {
                head
                if let o = model.overview {
                    if let b = o.banner { banner(b) }
                    HStack(alignment: .top, spacing: 12) { ForEach(o.tiles) { tile($0) } }
                    HStack(alignment: .top, spacing: 16) {
                        mapCard(o).frame(maxWidth: .infinity)
                        VStack(alignment: .leading, spacing: 16) { setsCard(o); nextCard(o) }.frame(width: 380)
                    }
                } else {
                    TrialsCard(title: "NO STORED RUNS YET") {
                        Text("Run all stores the first run of \(model.project?.name ?? "this project") (so does `roof trials run`). Runs live in the app's support folder, never in the project or git.")
                            .wbFont(13).foregroundStyle(t.text2.color)
                    }
                }
                if let m = model.message { Text(m).wbFont(12).foregroundStyle(t.text2.color).accessibilityIdentifier("trials.message") }
            }
            .padding(.horizontal, 24).padding(.vertical, 18)
        }
    }

    private var head: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 6) {
                Text("TRIALS · OVERVIEW").wbFont(11, .bold).foregroundStyle(t.text2.color)
                Text(TrialsOverview.question).wbFont(24, .semibold).foregroundStyle(t.text.color)
                Text(model.overview?.subtitle ?? (model.project?.name ?? "")).wbFont(13).foregroundStyle(t.text2.color)
            }
            Spacer()
            HStack(spacing: 10) {
                if let r = model.run { TrialsPill(text: "FROM RUN #\(r.number)", kind: .neutral) }
                TrialsButton(title: "Open the rig · T2", enabled: false, interactive: !snapshot) {}
                TrialsButton(title: model.isRunning ? "Running…" : "Run all", primary: true, enabled: !model.isRunning && model.project != nil, interactive: !snapshot) { model.runAllFromOverview() }
                    .accessibilityIdentifier("trials.runAll")
            }
        }
    }

    private func banner(_ b: OverviewBanner) -> some View {
        HStack(alignment: .center, spacing: 14) {
            TrialsPill(text: b.pill, kind: .fail)
            Text(b.text).wbFont(13).foregroundStyle(t.text.color).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            TrialsButton(title: "See the impact", interactive: !snapshot) { model.tab = .impact }   // Trials T4b
            if let id = b.replay {
                TrialsButton(title: "Replay \(Self.short(id))", primary: true, interactive: !snapshot) { model.openReplay(id) }
                    .accessibilityIdentifier("trials.banner.replay")
            }
        }
        .padding(14)
        .background(t.diffDelFill.color.opacity(0.6), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(t.diffDelText.color.opacity(0.35), lineWidth: 1))
        .accessibilityElement(children: .combine)
    }

    private func tile(_ x: OverviewTile) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(x.title).wbFont(10.5, .bold).foregroundStyle(t.text2.color)
                Spacer()
                if let c = x.comes { Text(c).wbFont(9.5, .semibold, mono: true).foregroundStyle(t.mockInk.color) }
            }
            Text(x.value).wbFont(26, .semibold).foregroundStyle((x.value == "—" ? t.text3 : t.text).color)
            Text(x.line).wbFont(12).foregroundStyle(t.text2.color).lineLimit(2)
            Text(x.foot).wbFont(11).foregroundStyle(t.text3.color).lineLimit(2)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 116, alignment: .topLeading)
        .background(t.canvas.color, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(t.separator.color, lineWidth: 1))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("trials.tile.\(x.id)")
    }

    private func mapCard(_ o: TrialsOverview) -> some View {
        TrialsCard(title: "THE SYSTEM MAP · LAST RUN, BY BLOCK", trailing: "Run #\(o.run.number) ▸") {
            if let wb = model.heatMap {
                TrialsCanvas(model: wb, snapshot: snapshot, id: "trials.overview")
                    .frame(height: 470)
                    .clipShape(RoundedRectangle(cornerRadius: 9))
            } else {
                Text("The project's system map does not load.").wbFont(12).foregroundStyle(t.text2.color)
            }
            Text("Green: every scenario through this block passed. Red: a scenario failed here. Grey: no scenario reached it. The badge counts scenarios.")
                .wbFont(11.5).foregroundStyle(t.text2.color)
        }
    }

    private func setsCard(_ o: TrialsOverview) -> some View {
        TrialsCard(title: "TRIAL SETS") {
            VStack(spacing: 0) {
                HStack {
                    Text("SET").frame(width: 120, alignment: .leading)
                    Text("MODE").frame(width: 110, alignment: .leading)
                    Text("LAST").frame(maxWidth: .infinity, alignment: .leading)
                }
                .wbFont(10.5, .bold).foregroundStyle(t.text2.color).padding(.bottom, 6)
                ForEach(o.sets) { s in
                    Divider()
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s.name).wbFont(12.5, .semibold).foregroundStyle((s.comes == nil ? t.text : t.text3).color)
                            Text(s.detail).wbFont(11).foregroundStyle(t.text3.color)
                        }.frame(width: 120, alignment: .leading)
                        VStack(alignment: .leading, spacing: 2) {
                            TrialsPill(text: s.mode, kind: .neutral)
                            Text(s.trigger).wbFont(11).foregroundStyle(t.text3.color).lineLimit(2)
                        }.frame(width: 110, alignment: .leading)
                        HStack(spacing: 6) {
                            if let l = s.last { TrialsPill(text: l, kind: s.ok == true ? .pass : .fail); Text(s.when).wbFont(11.5).foregroundStyle(t.text2.color) }
                            else { Text("comes in \(s.comes ?? "")").wbFont(11.5).foregroundStyle(t.text3.color) }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.vertical, 7)
                }
            }
        }
    }

    private func nextCard(_ o: TrialsOverview) -> some View {
        TrialsCard(title: "WHERE TO LOOK NEXT") {
            VStack(spacing: 0) {
                ForEach(Array(o.next.enumerated()), id: \.offset) { i, n in
                    if i > 0 { Divider() }
                    let row = HStack(alignment: .top) {
                        Text(n.text).wbFont(12.5).foregroundStyle(t.text.color).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        Text("\(n.tab) ▸").wbFont(12, .semibold).foregroundStyle(t.accentText.color)
                    }.padding(.vertical, 8)
                    if snapshot { row } else {
                        Button { go(n) } label: { row.contentShape(Rectangle()) }.buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func go(_ n: NextLook) {
        if let s = n.scenario { model.openReplay(s); return }
        model.tab = TrialsTab.allCases.first { $0.title == n.tab } ?? .overview
    }

    static func short(_ id: String) -> String { String(id.prefix(while: { $0 != "-" })) }
}

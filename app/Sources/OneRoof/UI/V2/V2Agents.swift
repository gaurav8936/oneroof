import AppKit
import SwiftUI
import OneRoofCore

/// LAB-2361 · Agents v0 (LAB-2382): the performance record on the Agents page. Reads the last 30 days of Claude Code
/// and Codex transcripts (every account folder; only changed files are re-read), then shows the matrix kind of task ×
/// agent and model. Every number carries how many work records it rests on; a cell under 5 says "not enough yet".
/// LAB-2383 · live collection: One Roof reads new and changed transcripts every 30 minutes while it runs (2 minutes
/// after it starts), off the main thread, so the record is current without opening the page.
final class AgentRecordCenter: ObservableObject {
    static let shared = AgentRecordCenter()
    @Published private(set) var records: [WorkRecord] = []
    @Published private(set) var loading = false
    @Published private(set) var readAt: Date?

    func collect() {
        guard !loading else { return }
        loading = true
        DispatchQueue.global(qos: .utility).async {
            let rs = AgentCollector().collect(days: 30)
            DispatchQueue.main.async { [self] in records = rs; loading = false; readAt = Date() }
        }
    }
}

struct AgentsRecordView: View {
    @Environment(\.theme) private var t
    @ObservedObject var model: AppModel
    @ObservedObject private var center = AgentRecordCenter.shared
    @State private var openKind: TaskKind?
    private var records: [WorkRecord] { center.records }
    private var loading: Bool { center.loading }
    private var readAt: Date? { center.readAt }

    private var ticketState: [String: String] {
        var out: [String: String] = [:]
        for list in model.issues.values { for i in list { out[i.identifier] = i.state } }
        return out
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                MicroLabel("The record · last 30 days · \(records.count) work records")
                Spacer()
                if let readAt { Text("read \(readAt.formatted(date: .omitted, time: .shortened))").ui(11).foregroundStyle(t.text3.color) }
                RoofButton(loading ? "Reading transcripts…" : "Read again", .secondary) { load() }.fixedSize().disabled(loading)
            }
            Text("One work record per agent session: who (agent, account, model), the kind of task, tokens, active time, your turns, whether it ended on an answer, and whether its ticket reached QA. Compare within a row only.")
                .ui(12).foregroundStyle(t.text2.color).fixedSize(horizontal: false, vertical: true)
            if records.isEmpty && !loading {
                Text("No agent transcripts in the last 30 days.").ui(12).foregroundStyle(t.text3.color)
            } else {
                matrix(AgentMatrix.build(records, ticketState: ticketState))
            }
            if let k = openKind { recent(k) }
        }
        .padding(.top, 6)
        .onAppear { if records.isEmpty { load() } }
    }

    private func load() { center.collect() }

    private func matrix(_ m: AgentMatrix) -> some View {
        let cols = Array(m.columns.prefix(6))
        return ScrollView(.horizontal) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 0) {
                    Text("Kind").ui(11, .semibold).foregroundStyle(t.text3.color).frame(width: 110, alignment: .leading)
                    ForEach(cols, id: \.self) { c in
                        Text(c).ui(11, .semibold).foregroundStyle(t.text2.color).lineLimit(2).frame(width: 150, alignment: .leading)
                    }
                }.padding(.bottom, 6)
                ForEach(m.rows, id: \.self) { k in
                    HStack(alignment: .top, spacing: 0) {
                        Button { openKind = openKind == k ? nil : k } label: {
                            Text(k.title).ui(12, .semibold).foregroundStyle(t.text.color).frame(width: 110, alignment: .leading)
                        }.buttonStyle(.plain).help("Show this kind's recent work records")
                        ForEach(cols, id: \.self) { c in cell(m.cells[k]?[c], best: m.best(in: k) == c).frame(width: 150, alignment: .leading) }
                    }
                    .padding(.vertical, 6)
                    .overlay(alignment: .bottom) { Rectangle().fill(t.border.color).frame(height: 1) }
                }
            }
        }
    }

    @ViewBuilder private func cell(_ c: AgentMatrix.Cell?, best: Bool) -> some View {
        if let c {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(c.enough ? "\(Int((c.finishRate * 100).rounded()))% finished" : "not enough yet")
                        .ui(12, best ? .bold : .regular).foregroundStyle(c.enough ? t.text.color : t.text3.color)
                    if best { Text("✓").ui(11, .bold).foregroundStyle(t.accentText.color).help("Best in this row with enough records") }
                }
                if let a = c.acceptRate, c.enough { Text("\(Int((a * 100).rounded()))% to QA (\(c.judged))").ui(11).foregroundStyle(t.text2.color) }
                Text("\(Self.tokens(c.medianTokens)) tok · \(Int(c.medianActiveMinutes.rounded())) min").ui(11).foregroundStyle(t.text2.color)
                Text("n = \(c.records) · \(String(format: "%.1f", c.ownerTurnsPerRecord)) turns").ui(10.5).foregroundStyle(t.text3.color)
            }
            .accessibilityElement(children: .combine)
        } else {
            Text("—").ui(12).foregroundStyle(t.text3.color)
        }
    }

    private func recent(_ k: TaskKind) -> some View {
        let rs = records.filter { $0.kind == k }.prefix(12)
        return VStack(alignment: .leading, spacing: 4) {
            MicroLabel("\(k.title) · recent work records")
            ForEach(Array(rs)) { r in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(r.start.formatted(date: .abbreviated, time: .shortened)).ui(11).foregroundStyle(t.text3.color).frame(width: 120, alignment: .leading)
                    Text(AgentMatrix.column(r)).ui(11).foregroundStyle(t.accentText.color).frame(width: 170, alignment: .leading).lineLimit(1)
                    Text(r.tickets.first ?? "untracked").ui(11, .semibold).foregroundStyle(t.text2.color).frame(width: 80, alignment: .leading)
                    Text(r.ask).ui(11.5).foregroundStyle(t.text.color).lineLimit(1).help(r.ask)
                    Spacer()
                    Text("\(Self.tokens(r.totalTokens)) · \(Int(r.activeMinutes.rounded())) min\(r.endedOnAnswer ? "" : " · open")").ui(11).foregroundStyle(t.text3.color)
                }
            }
        }
    }

    static func tokens(_ n: Int) -> String {
        n >= 1_000_000 ? String(format: "%.1fM", Double(n) / 1_000_000) : n >= 1_000 ? "\(n / 1_000)k" : "\(n)"
    }
}

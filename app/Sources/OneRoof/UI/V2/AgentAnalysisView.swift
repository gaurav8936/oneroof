import SwiftUI
import OneRoofCore

/// ONR-46 (owner 2026-12-14) · Agent Analysis: study the interaction itself. Opened from the Agents tab next to the
/// Viewer. Left: the session tree (primary agent → the sessions it started → reviewers), with each node's role, agent,
/// status and review rounds. Right: the timeline of what passed between them (started, review asked, verdict, findings
/// sent back). Click a node to open that session. Built by `AgentTrace` from the live board; nothing is invented.
struct AgentAnalysisView: View {
    @Environment(\.theme) private var t
    @ObservedObject var model: AppModel
    @ObservedObject var win: WindowState
    let focusId: String
    let close: () -> Void

    var body: some View {
        let rep = AgentTrace.build(around: focusId, items: model.sessionItems)
        let names = Dictionary(rep.nodes.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Agent Analysis").ui(16, .semibold).foregroundStyle(t.text.color)
                Text(names[rep.rootId] ?? "").ui(12).foregroundStyle(t.text2.color).lineLimit(1)
                Spacer()
                Button("Done", action: close).keyboardShortcut(.cancelAction)
            }
            HStack(spacing: 8) {
                stat("\(rep.nodes.count)", "sessions")
                stat("\(rep.nodes.filter { $0.role == .subagent }.count)", "helpers")
                stat("\(rep.reviewerSessions)", "reviewer sessions")
                stat("\(rep.rounds)", "review rounds")
                stat("\(rep.findingsRounds)", "rounds with findings")
                if rep.rounds > 0 { stat(rep.passed ? "✓" : "…", rep.passed ? "verified" : "not verified yet") }
            }
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("WHO STARTED WHOM").ui(10, .semibold).foregroundStyle(t.text3.color)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(rep.nodes) { n in node(n) }
                        }
                    }
                }
                .frame(minWidth: 330, maxWidth: .infinity, alignment: .topLeading)
                VStack(alignment: .leading, spacing: 6) {
                    Text("WHAT PASSED BETWEEN THEM").ui(10, .semibold).foregroundStyle(t.text3.color)
                    if rep.events.isEmpty {
                        Text("Nothing yet: this session has not started another session or run a review.")
                            .ui(12).foregroundStyle(t.text2.color)
                    }
                    ScrollView {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(rep.events) { e in event(e) }
                        }
                    }
                }
                .frame(minWidth: 330, maxWidth: .infinity, alignment: .topLeading)
            }
        }
        .padding(18)
        .frame(minWidth: 760, minHeight: 460)
        .background(t.window.color)
    }

    private func stat(_ v: String, _ label: String) -> some View {
        HStack(spacing: 4) {
            Text(v).ui(13, .bold).foregroundStyle(t.text.color)
            Text(label).ui(11).foregroundStyle(t.text2.color)
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: Radius.button, style: .continuous).fill(t.card.color))
    }

    private func roleColor(_ r: TraceRole) -> Color {
        switch r {
        case .primary: return t.accentText.color
        case .reviewer: return t.needsText.color
        case .subagent: return t.statusDone.color
        case .terminal: return t.text3.color
        }
    }

    private func node(_ n: TraceNode) -> some View {
        Button {
            win.selectedId = n.id
            model.show(.workspace, in: win)
            close()
        } label: {
            HStack(spacing: 6) {
                if n.depth > 0 { Text("↳").ui(11).foregroundStyle(t.text3.color) }
                AgentBadge(SeatMark(agent: n.agent, number: 1), size: 15)
                VStack(alignment: .leading, spacing: 1) {
                    Text(n.name).ui(12, .medium).foregroundStyle(t.text.color).lineLimit(1)
                    HStack(spacing: 6) {
                        Text(n.role.label).ui(10.5, .semibold).foregroundStyle(roleColor(n.role))
                        Text(n.agent.displayName).ui(10.5).foregroundStyle(t.text2.color)
                        Text(n.status.label).ui(10.5).foregroundStyle(t.text3.color)
                        if !n.rounds.isEmpty { Text(n.rounds).ui(10.5, mono: true).foregroundStyle(t.text2.color) }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, CGFloat(n.depth) * 16).padding(.vertical, 4).padding(.horizontal, 6)
            .background(RoundedRectangle(cornerRadius: 7).fill(n.id == focusId ? t.card.color : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Open \(n.name)")
        .accessibilityLabel("\(n.role.label) \(n.name), \(n.agent.displayName), \(n.status.label)")
    }

    private func event(_ e: TraceEvent) -> some View {
        let glyph: String = {
            switch e.kind {
            case .started: return "▸"
            case .reviewAsked: return "→"
            case .verdict: return "✓"
            case .findingsSent: return "↩"
            }
        }()
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(e.at.formatted(date: .omitted, time: .shortened)).ui(10.5, mono: true).foregroundStyle(t.text3.color)
            Text(glyph).ui(11).foregroundStyle(t.text2.color)
            Text(e.text).ui(11.5).foregroundStyle(t.text.color).fixedSize(horizontal: false, vertical: true)
        }
    }
}

extension AppModel {
    /// ONR-46: the Agents tab shows when the session is part of a tree (it started a session, or one started it).
    func hasAgentTree(_ item: BoardItem) -> Bool {
        if item.session.parentSessionId != nil && item.session.agent.isAgent { return true }
        if (item.session.orchestration?.rounds.isEmpty == false) { return true }
        return sessionItems.contains { $0.session.parentSessionId == item.id && $0.session.agent.isAgent }
    }
}

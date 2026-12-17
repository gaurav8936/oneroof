import AppKit
import SwiftUI
import OneRoofCore

/// ONR-109 · the groups a session's agents fall into (Companions · Subagents · Helpers · Background), closed by
/// default, each "▸ Name n   summary"; open, the agents of that group, each one click away. Used in the session card
/// (place "card") and the Crew tab (place "crew"); open/closed is remembered per place, session and group.
struct SessionAgentGroupsView: View {
    @Environment(\.theme) private var t
    /// Shared by both places; keys carry the place ("card|<session>|helpers").
    @AppStorage("v2SessionAgentGroupsOpen") private var openRaw = ""
    let groups: [SessionAgentGroup]
    let place: String
    let sessionId: String
    /// Groups whose members are drawn elsewhere when open (the card's companions: the review tree under the card).
    var membersElsewhere: Set<SessionAgentGroupKind> = []
    /// Extra content shown at the top of an open group (the Crew tab's companion lines).
    var extra: (SessionAgentGroupKind) -> AnyView? = { _ in nil }
    var compact = false
    let open: (SessionAgentMember.Target) -> Void

    static func key(_ place: String, _ session: String, _ g: SessionAgentGroupKind) -> String {
        SessionAgentGroups.openKey(place: place, session: session, group: g)
    }

    var body: some View {
        let openSet = SessionAgentGroups.decodeOpen(openRaw)
        VStack(alignment: .leading, spacing: compact ? 1 : 3) {
            ForEach(groups) { g in
                let isOpen = openSet.contains(Self.key(place, sessionId, g.kind))
                header(g, open: isOpen)
                if isOpen {
                    if let x = extra(g.kind) { x.padding(.leading, 16) }
                    if !membersElsewhere.contains(g.kind) {
                        VStack(alignment: .leading, spacing: 1) { ForEach(g.members) { member($0) } }
                            .padding(.leading, 14)
                    }
                }
            }
        }
    }

    private func header(_ g: SessionAgentGroup, open: Bool) -> some View {
        Button {
            withAnimation(.easeOut(duration: 0.12)) {
                openRaw = SessionAgentGroups.toggled(openRaw, key: Self.key(place, sessionId, g.kind))
            }
        } label: {
            HStack(spacing: 6) {
                Text(open ? "▾" : "▸").ui(compact ? 10 : 11, .bold).foregroundStyle(t.text3.color).frame(width: 10)
                Text(g.kind.title).ui(compact ? 11 : 12, .semibold).foregroundStyle(t.text.color).lineLimit(1).fixedSize()
                Text("\(g.count)").ui(compact ? 10.5 : 11, .bold, mono: true).foregroundStyle(wordColour(g.word)).fixedSize()
                Text(g.summary).ui(compact ? 10.5 : 11.5).foregroundStyle(t.text2.color).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 4).padding(.vertical, compact ? 2 : 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(GroupRowStyle())
        .help(g.kind.meaning + (g.kind == .helpers ? " Independent · reports nothing back." : ""))
        .accessibilityLabel("\(g.kind.title), \(g.count), \(g.word): \(g.summary)")
        .accessibilityHint(open ? "Collapse this group" : "Expand this group")
    }

    private func member(_ m: SessionAgentMember) -> some View {
        Button { open(m.target) } label: {
            HStack(spacing: 6) {
                if m.depth > 1 { Text("↳").ui(10.5).foregroundStyle(t.text3.color).padding(.leading, CGFloat(m.depth - 1) * 10) }
                if let a = m.agent { AgentBadge(SeatMark(agent: a, number: 1), size: compact ? 13 : 15) }
                else { Circle().fill(toneColour(m.tone)).frame(width: 6, height: 6) }
                if let tag = m.tag {
                    Text(tag.uppercased()).ui(8.5, .bold).tracking(0.4).foregroundStyle(t.text3.color)
                        .padding(.horizontal, 4).padding(.vertical, 1)
                        .background(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(t.separator.color, lineWidth: 1))
                        .fixedSize()
                }
                Text(m.title).ui(compact ? 11 : 11.5, .medium).foregroundStyle(t.text.color).lineLimit(1).layoutPriority(1)
                if !m.detail.isEmpty {
                    Text(m.detail).ui(compact ? 10.5 : 11).foregroundStyle(t.text3.color).lineLimit(1).truncationMode(.tail)
                }
                Spacer(minLength: 4)
                if m.companion != nil {
                    Text(m.state).ui(10, .bold).lineLimit(1).fixedSize().foregroundStyle(toneColour(m.tone))
                        .padding(.horizontal, 6).padding(.vertical, 1)
                        .background(Capsule().fill(toneColour(m.tone).opacity(0.14)))
                        .overlay(Capsule().strokeBorder(toneColour(m.tone).opacity(0.5), lineWidth: 1))
                } else {
                    Text(m.state).ui(10.5, .medium).foregroundStyle(toneColour(m.tone)).lineLimit(1).fixedSize()
                }
            }
            .padding(.horizontal, 4).padding(.vertical, compact ? 1.5 : 2.5)
            .contentShape(Rectangle())
        }
        .buttonStyle(GroupRowStyle())
        .help(m.detail.isEmpty ? "Open \(m.title)" : "Open \(m.title): \(m.detail)")
        .accessibilityLabel([m.tag, m.title, m.state, m.detail].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", "))
        .accessibilityHint("Opens it")
    }

    private func toneColour(_ tone: SessionAgentMember.Tone) -> Color {
        switch tone {
        case .working: return t.accentText.color
        case .good: return t.statusDone.color
        case .needs: return t.needsText.color
        case .muted: return t.text3.color
        case .normal: return t.text2.color
        }
    }

    private func wordColour(_ word: String) -> Color {
        switch word {
        case "findings": return t.needsText.color
        case "working", "running": return t.accentText.color
        case "passed", "done": return t.statusDone.color
        default: return t.text2.color
        }
    }
}

/// Hover at half the selection token, pressed at the selection token (app rule §4), rows' 9 pt corners at most.
private struct GroupRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { GroupRowBody(configuration: configuration) }
    private struct GroupRowBody: View {
        @Environment(\.theme) private var t
        let configuration: ButtonStyle.Configuration
        @State private var hover = false
        var body: some View {
            configuration.label
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(configuration.isPressed ? t.selection.color : hover ? t.selection.color.opacity(0.5) : .clear))
                .onHover { hover = $0 }
        }
    }
}

extension AppModel {
    /// ONR-109 · the groups for one session. `companions`: the list passes the review sessions in its section; the
    /// Crew tab passes its Crew lines. `kids`: every session by parent id (built once per list draw).
    func agentGroups(for item: BoardItem, companions: [SessionAgentGroups.CompanionInput], kids: [String: [BoardItem]]) -> [SessionAgentGroup] {
        let children = kids[item.id] ?? []
        let grand = children.filter { Delegation.isDelegated(label: $0.session.name) }.flatMap { kids[$0.id] ?? [] }
        let related = children + grand
        var captions: [String: String] = [:]
        for c in related { captions[c.id] = caption(for: c).text }
        return SessionAgentGroups.build(lead: item, companions: companions, items: [item] + related,
                                        subagents: subagents[item.id] ?? [], captions: captions,
                                        leadScreen: caption(for: item).text)
    }

    /// Every session by parent id.
    func sessionKids() -> [String: [BoardItem]] {
        Dictionary(grouping: sessionItems.filter { $0.session.parentSessionId != nil }, by: { $0.session.parentSessionId! })
    }

    /// Opens what a group row points at: a session in the list, or a subagent's trace on the Crew tab.
    func openAgentGroupTarget(_ target: SessionAgentMember.Target, in win: WindowState) {
        switch target {
        case .session(let id), .lead(let id):
            win.selectedId = id   // as clicking a companion row does: the session, on its own tab
        case .subagent(let sessionId, let id):
            win.selectedId = sessionId
            win.traceFocus = sessionId + "/" + id
            win.v2Trace = true
            show(.subagents, in: win)
        }
    }
}

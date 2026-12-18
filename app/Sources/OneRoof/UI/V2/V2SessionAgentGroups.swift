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
    /// ONR-109 (owner 2026-12-17, mockup design/screens/20261217_session-agent-tree): the session list draws the groups
    /// as a tree under the card: tree lines, a smaller size per level, compact two-line agent rows, and long groups cut
    /// to three with "+ n more · show all".
    var tree = false
    /// ONR-151: each row's "More information" button (its IDs).
    var info: ((SessionAgentMember, SessionAgentGroupKind) -> TraceInfo)? = nil
    let open: (SessionAgentMember.Target) -> Void
    @State private var showAll: Set<String> = []
    /// Rows a tree group shows before "+ n more" (top-level members; their own children come with them).
    static let treeCap = 3

    static func key(_ place: String, _ session: String, _ g: SessionAgentGroupKind) -> String {
        SessionAgentGroups.openKey(place: place, session: session, group: g)
    }

    var body: some View {
        if tree { treeBody } else { flatBody }
    }

    // MARK: tree (session list)

    private var treeBody: some View {
        let openSet = SessionAgentGroups.decodeOpen(openRaw)
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(groups.enumerated()), id: \.element.id) { n, g in
                let isOpen = openSet.contains(Self.key(place, sessionId, g.kind))
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 0) { connector; header(g, open: isOpen) }
                    if isOpen { treeMembers(g).padding(.leading, 20) }
                }
                .overlay(alignment: .topLeading) {
                    // The trunk: down the whole group, or only to this header for the last group.
                    if n < groups.count - 1 { trunk } else { trunk.frame(height: 12) }
                }
            }
        }
        .padding(.top, 4)
    }

    private var trunk: some View {
        Rectangle().fill(t.separator.color).frame(width: 1.5).frame(maxHeight: .infinity, alignment: .top)
    }
    private var connector: some View {
        Rectangle().fill(t.separator.color).frame(width: 10, height: 1.5).padding(.trailing, 2)
    }

    private func treeMembers(_ g: SessionAgentGroup) -> some View {
        let key = Self.key(place, sessionId, g.kind)
        let all = g.members
        // The first `treeCap` top-level rows and everything under them, unless "show all" was pressed.
        var shown: [SessionAgentMember] = []
        var tops = 0
        for m in all {
            if m.depth <= 1 { tops += 1 }
            if tops > Self.treeCap && !showAll.contains(key) { break }
            shown.append(m)
        }
        let hidden = all.count - shown.count
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(shown) { m in
                HStack(spacing: 0) {
                    if m.depth > 1 { Color.clear.frame(width: CGFloat(m.depth - 1) * 14) }
                    connector
                    treeMember(m)
                    if let info { TraceInfoButton(info: { info(m, g.kind) }, size: 10) }
                }
            }
            if hidden > 0 {
                HStack(spacing: 0) {
                    connector
                    Button { showAll.insert(key) } label: {
                        Text("+ \(hidden) more · show all").ui(11).foregroundStyle(t.text3.color)
                            .padding(.horizontal, 4).padding(.vertical, 3).contentShape(Rectangle())
                    }
                    .buttonStyle(GroupRowStyle())
                    .accessibilityLabel("Show all \(all.count) \(g.kind.title.lowercased())")
                }
            }
        }
        .overlay(alignment: .leading) { trunk.padding(.bottom, 10) }
    }

    private func treeMember(_ m: SessionAgentMember) -> some View {
        Button { open(m.target) } label: {
            HStack(alignment: .top, spacing: 7) {
                if let a = m.agent { AgentBadge(SeatMark(agent: a, number: 1), size: 16).padding(.top, 1) }
                else { Circle().fill(toneColour(m.tone)).frame(width: 7, height: 7).padding(.top, 5) }
                VStack(alignment: .leading, spacing: 0) {
                    Text(m.title).ui(11.5, .semibold).foregroundStyle(t.text.color).lineLimit(1).truncationMode(.tail)
                    let sub = m.detail.isEmpty ? (m.companion == nil ? m.state : "") : m.detail
                    if !sub.isEmpty { Text(sub).ui(10.5).foregroundStyle(t.text2.color).lineLimit(1).truncationMode(.tail) }
                }
                .layoutPriority(1)
                Spacer(minLength: 4)
                if m.companion != nil {
                    chip(m.state.uppercased(), toneColour(m.tone))
                } else if let tag = m.tag {
                    chip(tag.uppercased(), t.text3.color)
                }
                // ONR-114: its age, as in the mockup ("11m").
                if let age = SessionAgentGroups.age(since: m.startedAt) {
                    Text(age).ui(10, mono: true).foregroundStyle(t.text3.color).lineLimit(1).fixedSize().padding(.top, 1.5)
                        .accessibilityLabel("started \(age) ago")
                }
            }
            .padding(.horizontal, 4).padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(GroupRowStyle())
        .help(m.detail.isEmpty ? "Open \(m.title)" : "Open \(m.title): \(m.detail)")
        .accessibilityLabel([m.tag, m.title, m.state, m.detail].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", "))
        .accessibilityHint("Opens it")
    }

    private func chip(_ text: String, _ colour: Color) -> some View {
        Text(text).ui(9, .bold, mono: true).tracking(0.3).lineLimit(1).fixedSize()
            .foregroundStyle(colour)
            .padding(.horizontal, 5).padding(.vertical, 1.5)
            .background(Capsule().fill(colour.opacity(0.12)))
            .padding(.top, 1)
    }

    // MARK: flat (Crew tab)

    private var flatBody: some View {
        let openSet = SessionAgentGroups.decodeOpen(openRaw)
        return VStack(alignment: .leading, spacing: compact ? 1 : 3) {
            ForEach(groups) { g in
                let isOpen = openSet.contains(Self.key(place, sessionId, g.kind))
                header(g, open: isOpen)
                if isOpen {
                    if let x = extra(g.kind) { x.padding(.leading, 16) }
                    if !membersElsewhere.contains(g.kind) {
                        VStack(alignment: .leading, spacing: 1) {
                            ForEach(g.members) { m in
                                HStack(spacing: 2) {
                                    member(m)
                                    if let info { TraceInfoButton(info: { info(m, g.kind) }, size: 10) }
                                }
                            }
                        }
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
                Text(g.kind.title).ui(tree ? 12 : compact ? 11 : 12, .semibold).foregroundStyle(t.text.color).lineLimit(1).fixedSize()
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
                                        leadScreen: caption(for: item).text, delegated: Self.delegationEntries(lead: item.id))
    }

    /// ONR-144 · the lead's helper record (every helper it started, finished ones too), re-read when the file changes.
    private static var ledgerCache: [String: (Date, [DelegationLedger.Entry])] = [:]
    static func delegationEntries(lead: String) -> [DelegationLedger.Entry] {
        let path = DelegationLedger.defaultDir + "/" + lead.replacingOccurrences(of: "/", with: "_") + ".json"
        guard let m = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date else { return [] }
        if let c = ledgerCache[lead], c.0 == m { return c.1 }
        let e = DelegationLedger().entries(lead: lead)
        ledgerCache[lead] = (m, e)
        return e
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
        case .finishedHelper(let leadId, let helperId):
            // ONR-185: its session is gone; the lead's panel shows the helper's own last screen.
            win.selectedId = leadId
            win.selectedSubagent = leadId + "/helper:" + helperId
            if win.centre == .subagents { show(.workspace, in: win) }
        case .subagent(let sessionId, let id):
            // ONR-182 (owner 2026-12-18): like a companion row. The session panel shows this subagent's own stream;
            // the Subagents trace stays one click away on the session's tabs, focused on it.
            win.selectedId = sessionId
            win.selectedSubagent = sessionId + "/" + id
            win.traceFocus = sessionId + "/" + id
            if win.centre == .subagents { show(.workspace, in: win) }
        }
    }
}

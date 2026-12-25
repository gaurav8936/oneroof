import SwiftUI

// ONR-93 · iPad lane A: the Mac's session tabs inside the iPad's open session (V2/V2SessionTabs.swift, PlanPanelView).
//   Terminal · Shell n …  the session's own terminal and the terminals opened from it (G-14, Board.splitTerminals)
//   Crew n                the lead, its companions (roles from agent-routing/companions.json), the subagent policy
//                         (off / managed, cap, started) and the subagent cards with files touched (ONR-87, G-14)
//   Agents                Agent Analysis: who started whom and what passed between them (G-03, AgentTrace)
//   Plan                  Ticket · Notes · Usage (G-37)
// Files, Changes and the Viewer stay in the terminal's toolbar, as before. A finished session opens read-only (ONR-90
// View): its conversation, subagents and companions; nothing starts or resumes. Everything here is read-only: editing
// notes, attaching issues, delegating and Resume stay on the Mac. Needs the helper's bridge/sessionplus.py.

// MARK: - What the helper sends

struct TraceNodeRow: Codable, Hashable, Identifiable {
    let id: String
    let parent: String?
    let depth: Int
    let name: String
    let agent: String
    let agentName: String
    let role: String
    let roleLabel: String
    let status: String
    let statusLabel: String
    let started: Double?
    let rounds: String
    let delegated: Bool?
    let focus: Bool?
}
struct TraceEventRow: Codable, Hashable, Identifiable {
    let id: String
    let at: Double
    let kind: String
    let from: String
    let to: String
    let text: String
}
struct TraceStats: Codable, Hashable {
    let sessions: Int
    let helpers: Int
    let reviewerSessions: Int
    let rounds: Int
    let findingsRounds: Int
    let passed: Bool
}
struct AgentTracePage: Codable {
    let root: String
    let focus: String
    let nodes: [TraceNodeRow]
    let events: [TraceEventRow]
    let stats: TraceStats
}

struct SessionTabRow: Codable, Hashable { let id: String; let title: String; let count: Int?; let session: String? }
struct ShellTabRow: Codable, Hashable, Identifiable { let id: String; let title: String; let name: String; let cwd: String; let live: Bool }
struct SessionTabsPage: Codable {
    let tabs: [SessionTabRow]
    let shells: [ShellTabRow]
    let agentTree: Bool
    let saved: Bool
    func count(_ tab: String) -> Int { tabs.first { $0.id == tab }?.count ?? 0 }
}

struct FileTouchRow: Codable, Hashable { let path: String; let added: Int; let removed: Int; let read: Bool }
struct SubagentRow: Codable, Hashable, Identifiable {
    let id: String
    let parent: String?
    let name: String
    let model: String
    let asked: String
    let tokens: Int
    let started: Double
    let ended: Double?
    let status: String
    let inferred: Bool
    let touched: [FileTouchRow]
    let depth: Int
    let lastText: String?
    var running: Bool { ended == nil }
}
struct SubagentsPage: Codable {
    struct ProcessRow: Codable {
        let pid: Int
        let name: String
        let elapsed: String
    }
    var processes: [ProcessRow]?
    let subagents: [SubagentRow]
    let touched: [FileTouchRow]
    let summary: String
    let exact: Bool
    let note: String?
}

struct CrewLead: Codable, Hashable { let agent: String; let agentName: String; let model: String?; let account: String? }
struct CompanionLineRow: Codable, Hashable {
    let id: String?
    let role: String
    let title: String
    let about: String?
    let trigger: String
    let triggerLabel: String
    let runsNow: Bool
    let agent: String?
    let agentName: String
    let model: String?
    let now: String
    let verdict: String?
}
struct CrewPolicy: Codable, Hashable {
    let mode: String
    let cap: Int
    let started: Int
    let allowed: [String]
    let allowedNames: [String]
    let auto: Bool
    let text: String
    let left: Int?
    let builtInOff: Bool
}
struct CrewHelperRow: Codable, Hashable, Identifiable {
    let id: String
    let name: String
    let agent: String
    let agentName: String
    let status: String
    let statusLabel: String
    let started: Double?
}
struct CrewRoleRow: Codable, Hashable, Identifiable { let id: String; let title: String; let about: String?; let trigger: String }
struct CrewPage: Codable {
    let lead: CrewLead
    let companions: [CompanionLineRow]
    let noCompanions: String?
    let subagents: CrewPolicy
    let helpers: [CrewHelperRow]
    let rounds: String?
    let roundsPerChange: Int
    let askAfter: String
    let reviewPhase: String
    let roles: [CrewRoleRow]
}

struct PlanTicketRow: Codable, Hashable { let key: String; let title: String?; let status: String?; let url: String?; let project: String? }
struct PlanProject: Codable, Hashable { let code: String?; let name: String; let url: String?; let status: String? }
struct PlanTicketTab: Codable {
    let tickets: [PlanTicketRow]
    let linear: Bool
    let project: PlanProject?
    let workstream: String
    let objective: String
    let opening: String?
    let openingLabel: String?
    let args: String?
    let empty: String?
}
struct PlanNotesTab: Codable { let text: String; let saved: Bool; let note: String? }
struct UsageProcRow: Codable, Hashable, Identifiable { let pid: Int; let name: String; let depth: Int; let rssMB: Double; let cpu: Double; let etime: String; let role: String; var id: Int { pid } }
struct PlanUsageTab: Codable {
    let running: Bool?
    let text: String?
    let rssMB: Double?
    let cpu: Double?
    let processes: Int?
    let holderMB: Double?
    let list: [UsageProcRow]?
    let more: Int?
}
struct PlanPage: Codable { let ticket: PlanTicketTab; let notes: PlanNotesTab; let usage: PlanUsageTab }

struct ViewSessionHead: Codable {
    let id: String?
    let name: String
    let agent: String
    let agentName: String
    let model: String?
    let place: String
    let objective: String
    let started: Double?
    let exited: Bool
    let tickets: [String]
    let archived: Bool
}
struct SessionViewPage: Codable {
    let session: ViewSessionHead
    let readOnly: Bool
    let conversation: Timeline
    let subagents: SubagentsPage
    let crew: CrewPage
    let agents: AgentTracePage
    let resume: String
}

extension BridgeClient {
    func sessionTabs(_ id: String) async throws -> SessionTabsPage { try await request("GET", "/api/sessions/\(id)/tabs") }
    func sessionAgents(_ id: String) async throws -> AgentTracePage { try await request("GET", "/api/sessions/\(id)/agents") }
    func sessionSubagents(_ id: String) async throws -> SubagentsPage { try await request("GET", "/api/sessions/\(id)/subagents") }
    func sessionCrew(_ id: String) async throws -> CrewPage { try await request("GET", "/api/sessions/\(id)/crew") }
    func sessionPlan(_ id: String) async throws -> PlanPage { try await request("GET", "/api/sessions/\(id)/plan") }
    func sessionView(_ id: String) async throws -> SessionViewPage { try await request("GET", "/api/sessions/\(id)/view") }
}

enum SessionPlus {
    static let helper = "0.21.0"
    static func explain(_ error: Error) -> String { DeskError.explain(error).replacingOccurrences(of: DeskError.helperNeeded, with: helper) }
    static func tokens(_ n: Int) -> String { n <= 0 ? "" : (n >= 1000 ? String(format: "%.1fk", Double(n) / 1000) : "\(n)") }
    static func age(_ start: Double, _ end: Double?) -> String {
        let secs = Int(max(0, (end ?? Date().timeIntervalSince1970) - start))
        return secs < 60 ? "\(secs)s" : (secs < 3600 ? "\(secs / 60)m" : "\(secs / 3600)h")
    }
    static func time(_ t: Double?) -> String {
        guard let t, t > 0 else { return "" }
        return Date(timeIntervalSince1970: t).formatted(date: .omitted, time: .shortened)
    }
    static func mb(_ v: Double) -> String { v >= 1024 ? String(format: "%.1f GB", v / 1024) : String(format: "%.0f MB", v) }
    static func roleColor(_ role: String) -> Color {
        switch role {
        case "primary": return .accentColor
        case "reviewer": return .orange
        case "subagent": return .green
        default: return .secondary
        }
    }
    static func verdictColor(_ v: String?) -> Color { v == "PASSED" ? .green : (v == "FINDINGS" ? .orange : .secondary) }
}

// MARK: - The open session with its tabs

enum PadSessionTab: Hashable { case terminal, shell(String), crew, agents, plan }

/// The open session on iPad: the Mac's strip above it (Terminal · Shell n · Crew n · Agents · Plan), each tab below.
struct PadOpenSession: View {
    @Environment(AppModel.self) private var model
    @AppStorage(Look.storageKey) private var lookName = Look.ink.rawValue
    let session: RemoteSession
    let onExit: () -> Void
    @State private var tab: PadSessionTab = .terminal
    @State private var page: SessionTabsPage?
    private var look: Look { Look(stored: lookName) }
    /// The row as the last refresh has it (its review phase and stickers change while it is open).
    private var current: RemoteSession { model.sessions.first { $0.id == session.id } ?? session }

    var body: some View {
        VStack(spacing: 0) {
            strip
            PadReviewHoldBar(session: current)   // ONR-98 · G-02
            Divider()
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .task(id: session.id) { await load() }
    }

    private var strip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                chip("Terminal", .terminal, help: "The session's own terminal (Files, Changes and the Viewer are in its toolbar)")
                if let shells = page?.shells, !shells.isEmpty {
                    Divider().frame(height: 16).padding(.horizontal, 3)
                    ForEach(shells) { s in
                        chip("↳ " + s.title, .shell(s.id), help: "Terminal opened from this session · \(s.name) · \(s.cwd)")
                    }
                    Divider().frame(height: 16).padding(.horizontal, 3)
                }
                let subs = page?.count("crew") ?? 0
                chip(subs > 0 ? "Crew \(subs)" : "Crew", .crew, help: "The lead, its companions and its helpers")
                if page?.agentTree == true {
                    chip("Agents", .agents, help: "Agent Analysis: who started whom and what passed between them")
                }
                chip("Plan", .plan, help: "Ticket · Notes · Usage")
                Spacer(minLength: 8)
                let changes = page?.count("changes") ?? 0
                if changes > 0 {
                    Text("Changes \(changes) in the terminal's toolbar").font(.caption2).foregroundStyle(look.text3).lineLimit(1)
                }
                if !session.shell { PadSessionActionsMenu(session: current) }   // ONR-98 · G-15
            }
            .padding(.horizontal, 10)
        }
        .frame(height: 38)
        .background(look.surface)
    }

    private func chip(_ title: String, _ t: PadSessionTab, help: String) -> some View {
        let on = tab == t
        return Button { tab = t } label: {
            Text(title).font(.subheadline.weight(on ? .semibold : .regular)).lineLimit(1)
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(Capsule().fill(on ? look.accent.opacity(0.22) : Color.clear))
                .foregroundStyle(on ? look.text : look.text2)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityHint(help)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    @ViewBuilder private var content: some View {
        switch tab {
        case .terminal:
            NavigationStack { SessionView(session: session, onExit: onExit) }.id(session.id)
        case .shell(let id):
            if let s = model.sessions.first(where: { $0.id == id }) {
                NavigationStack { SessionView(session: s, onExit: { tab = .terminal }) }.id(id)
            } else {
                ContentUnavailableView("Terminal not in the list yet", systemImage: "terminal",
                                       description: Text("Pull to refresh the Terminals list, or open it from there."))
            }
        case .crew:
            NavigationStack { PadCrewTab(session: session) }
        case .agents:
            NavigationStack { PadAgentsTab(sessionId: session.id) }
        case .plan:
            NavigationStack { PadPlanTab(session: session) }
        }
    }

    private func load() async {
        guard let c = model.client(for: session) else { return }
        page = try? await c.sessionTabs(session.id)   // an older helper: the strip keeps Terminal, Crew and Plan
        if case .shell(let id) = tab, !(page?.shells.contains(where: { $0.id == id }) ?? false) { tab = .terminal }
    }
}

// MARK: - Crew

/// The Crew tab (ONR-87): the lead with both counters, one line per companion, the subagent policy, the helpers One
/// Roof started, then the subagent cards and the files they touched.
struct PadCrewTab: View {
    @Environment(AppModel.self) private var model
    let session: RemoteSession
    @State private var crew: CrewPage?
    @State private var subs: SubagentsPage?
    @State private var error: String?

    var body: some View {
        List {
            if let error { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
            let children = model.sessions.filter { $0.mac == session.mac && $0.parent == session.id }
            ForEach(AgentGroupKind.allCases, id: \.self) { kind in
                let members = children.filter { $0.familyKind == kind && !$0.shell }
                if !members.isEmpty && kind != .helpers {
                    Section("Session " + kind.title) {
                        ForEach(members) { child in
                            if child.openable {
                                NavigationLink { SessionView(session: child) } label: { SessionRow(session: child) }
                            } else { SessionRow(session: child) }
                        }
                    }
                }
            }
            if let subs {
                SubagentSections(page: subs)
                if let processes = subs.processes {
                    Section {
                        if processes.isEmpty { Text("No child processes running.") }
                        ForEach(processes, id: \.pid) { process in
                            LabeledContent(process.name, value: "#\(process.pid) · \(process.elapsed)")
                        }
                    } header: { Text("Live processes · \(processes.count)") }
                    footer: { Text("Includes foreground and background work. Processes are not counted as agents.") }
                }
            }
            if let crew { CrewSections(crew: crew) }
            Section { OnTheMac(text: "Changing the Crew, delegating a helper and asking a subagent to stop stay on the Mac.") }
        }
        .navigationTitle("Session activity")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task(id: session.id) {
            repeat {
                await load()
                guard !session.exited else { return }
                try? await Task.sleep(for: .seconds(10))
            } while !Task.isCancelled
        }
    }

    private func load() async {
        guard let c = model.client(for: session) else { return }
        do {
            async let a = c.sessionCrew(session.id)
            async let b = c.sessionSubagents(session.id)
            crew = try await a
            subs = try await b
            error = nil
        } catch { self.error = SessionPlus.explain(error) }
    }
}

/// The Crew header as list sections (shared by the Crew tab and View).
struct CrewSections: View {
    let crew: CrewPage
    var body: some View {
        Section("LEAD") {
            VStack(alignment: .leading, spacing: 4) {
                Text("Lead · \(crew.lead.agentName)" + (crew.lead.model.map { " · \($0)" } ?? "")).font(.headline)
                HStack(spacing: 10) {
                    Text(crew.subagents.text).font(.caption.monospaced())
                    if let r = crew.rounds { Text(r).font(.caption.monospaced()) }
                }
                .foregroundStyle(.secondary)
                Text(crew.askAfter).font(.caption).foregroundStyle(.tertiary)
            }
            .accessibilityElement(children: .combine)
        }
        Section("CONFIGURED COMPANIONS") {
            if let none = crew.noCompanions { Text(none).foregroundStyle(.secondary) }
            ForEach(Array(crew.companions.enumerated()), id: \.offset) { _, c in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(c.title) · \(c.agentName)").font(.callout.weight(.semibold))
                        Text(c.now).font(.caption).foregroundStyle(.secondary)
                        if let about = c.about { Text(about).font(.caption2).foregroundStyle(.tertiary) }
                    }
                    Spacer()
                    if let v = c.verdict {
                        Text(v).font(.caption.monospaced().weight(.bold)).foregroundStyle(SessionPlus.verdictColor(v))
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
        Section("SUBAGENTS") {
            LabeledContent("Policy", value: crew.subagents.mode == "managed" ? "Managed by One Roof" : "Off · the agent's own")
            if crew.subagents.mode == "managed" {
                LabeledContent("Started", value: "\(crew.subagents.started) of \(crew.subagents.cap)")
                LabeledContent("May hand work to", value: crew.subagents.allowedNames.isEmpty ? "any coding agent" : crew.subagents.allowedNames.joined(separator: ", "))
                if crew.subagents.builtInOff { Text("The lead's own subagent tool is off for this session.").font(.caption).foregroundStyle(.secondary) }
            }
            ForEach(crew.helpers) { h in
                HStack {
                    Text(h.name).font(.callout.monospaced())
                    Spacer()
                    Text("\(h.agentName) · \(h.statusLabel)").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// The subagent cards and FILES TOUCHED (V2SubagentsTab), as list sections.
struct SubagentSections: View {
    let page: SubagentsPage
    var body: some View {
        Section(page.summary.isEmpty ? "SUBAGENT CARDS" : "SUBAGENT CARDS · " + page.summary) {
            if let note = page.note { Text(note).foregroundStyle(.secondary) }
            else if page.subagents.isEmpty { Text("No subagents in this session yet.").foregroundStyle(.secondary) }
            ForEach(page.subagents) { s in SubagentCard(sub: s) }
        }
        if !page.touched.isEmpty {
            Section("FILES TOUCHED") {
                ForEach(page.touched, id: \.path) { f in
                    HStack {
                        Text((f.path as NSString).lastPathComponent).font(.caption.monospaced()).lineLimit(1)
                        Spacer()
                        Text(f.read && f.added + f.removed == 0 ? "read" : "+\(f.added) −\(f.removed)").font(.caption).foregroundStyle(.secondary)
                    }
                    .accessibilityHint(f.path)
                }
            }
        }
    }
}

struct SubagentCard: View {
    let sub: SubagentRow
    @State private var open = false
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 7) {
                Circle().fill(sub.running ? Color.green : Color.secondary).frame(width: 8, height: 8)
                Text(sub.name).font(.callout.weight(.semibold)).lineLimit(1)
                if sub.depth > 1 { Text("level \(sub.depth)").font(.caption2).foregroundStyle(.tertiary) }
                Spacer()
                Text([sub.model, SessionPlus.tokens(sub.tokens), SessionPlus.age(sub.started, sub.ended)].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if !sub.asked.isEmpty {
                (Text("Asked: ").bold() + Text(sub.asked)).font(.caption).foregroundStyle(.secondary).lineLimit(open ? nil : 2)
            }
            if let line = sub.lastText, !line.isEmpty {
                (Text(sub.running ? "Doing: " : "Done: ").bold() + Text(line)).font(.caption).foregroundStyle(.secondary).lineLimit(open ? nil : 2)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { withAnimation(.snappy) { open.toggle() } }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(sub.name), \(sub.running ? "running" : "done")")
    }
}

// MARK: - Agents (Agent Analysis)

struct PadAgentsTab: View {
    @Environment(AppModel.self) private var model
    let sessionId: String
    @State private var page: AgentTracePage?
    @State private var error: String?

    var body: some View {
        List {
            if let error { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
            if let page { AgentTraceSections(page: page) }
        }
        .navigationTitle("Agent Analysis")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task(id: sessionId) { await load() }
    }

    private func load() async {
        guard let c = model.client(forId: sessionId) else { return }
        do { page = try await c.sessionAgents(sessionId); error = nil } catch { self.error = SessionPlus.explain(error) }
    }
}

struct AgentTraceSections: View {
    let page: AgentTracePage
    var body: some View {
        Section {
            let s = page.stats
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    stat("\(s.sessions)", "sessions")
                    stat("\(s.helpers)", "helpers")
                    stat("\(s.reviewerSessions)", "reviewer sessions")
                    stat("\(s.rounds)", "review rounds")
                    stat("\(s.findingsRounds)", "rounds with findings")
                    if s.rounds > 0 { stat(s.passed ? "✓" : "…", s.passed ? "verified" : "not verified yet") }
                }
            }
        }
        Section("WHO STARTED WHOM") {
            if page.nodes.isEmpty { Text("This session is not part of a tree on the Mac.").foregroundStyle(.secondary) }
            ForEach(page.nodes) { n in
                HStack(spacing: 6) {
                    if n.depth > 0 { Text("↳").foregroundStyle(.tertiary) }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(n.name).font(.callout.weight(n.focus == true ? .bold : .medium)).lineLimit(1)
                        HStack(spacing: 6) {
                            Text(n.roleLabel).font(.caption.weight(.semibold)).foregroundStyle(SessionPlus.roleColor(n.role))
                            Text(n.agentName).font(.caption).foregroundStyle(.secondary)
                            Text(n.statusLabel).font(.caption).foregroundStyle(.tertiary)
                            if !n.rounds.isEmpty { Text(n.rounds).font(.caption.monospaced()).foregroundStyle(.secondary) }
                        }
                    }
                }
                .padding(.leading, CGFloat(min(n.depth, 6)) * 14)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(n.roleLabel) \(n.name), \(n.agentName), \(n.statusLabel)")
            }
        }
        Section("WHAT PASSED BETWEEN THEM") {
            if page.events.isEmpty { Text("Nothing yet: this session has not started another session or run a review.").foregroundStyle(.secondary) }
            ForEach(page.events) { e in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(SessionPlus.time(e.at)).font(.caption.monospaced()).foregroundStyle(.tertiary)
                    Text(glyph(e.kind)).foregroundStyle(.secondary)
                    Text(e.text).font(.callout)
                }
            }
        }
    }

    private func glyph(_ kind: String) -> String {
        switch kind { case "started": return "▸"; case "reviewAsked": return "→"; case "verdict": return "✓"; default: return "↩" }
    }

    private func stat(_ v: String, _ label: String) -> some View {
        HStack(spacing: 4) {
            Text(v).font(.callout.weight(.bold))
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color.secondary.opacity(0.12)))
    }
}

// MARK: - Plan · Ticket · Notes · Usage

enum PadPlanPart: String, CaseIterable { case ticket = "Ticket", notes = "Notes", usage = "Usage" }

struct PadPlanTab: View {
    @Environment(AppModel.self) private var model
    @AppStorage("padPlanPart") private var part: PadPlanPart = .ticket
    let session: RemoteSession
    @State private var page: PlanPage?
    @State private var error: String?

    var body: some View {
        List {
            Section {
                Picker("Plan", selection: $part) { ForEach(PadPlanPart.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                    .pickerStyle(.segmented)
            }
            .listRowBackground(Color.clear)
            if let error { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
            if let page {
                switch part {
                case .ticket: ticket(page.ticket)
                case .notes: notes(page.notes)
                case .usage: usage(page.usage)
                }
            }
        }
        .navigationTitle("Plan")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task(id: session.id) { await load() }
        .task(id: part) {   // Usage updates like the Mac's (every 3 s) while it is on screen
            guard part == .usage else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                if !Task.isCancelled { await load() }
            }
        }
    }

    @ViewBuilder private func ticket(_ t: PlanTicketTab) -> some View {
        Section("LINEAR") {
            if let e = t.empty { Text(e).foregroundStyle(.secondary) }
            ForEach(t.tickets, id: \.key) { i in
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(i.key).font(.callout.monospaced().weight(.semibold))
                        if let s = i.status { Text(s).font(.caption).foregroundStyle(.secondary) }
                        Spacer()
                        if let u = i.url, let url = URL(string: u) { Link("Linear ↗", destination: url).font(.caption) }
                    }
                    if let title = i.title, !title.isEmpty { Text(title).font(.callout) }
                }
            }
            if let p = t.project {
                LabeledContent("Project", value: p.name + (p.status.map { " · \($0)" } ?? ""))
            } else if !t.workstream.isEmpty {
                LabeledContent("Project", value: t.workstream)
            }
            if !t.linear { Text("Linear is not set up on this Mac: keys only.").font(.caption).foregroundStyle(.secondary) }
        }
        if !t.objective.isEmpty { Section("OBJECTIVE") { Text(t.objective) } }
        if let o = t.opening {
            Section((t.openingLabel ?? "Opening message").uppercased()) {
                Text(o.isEmpty ? "None" : o).font(.callout).foregroundStyle(o.isEmpty ? .secondary : .primary).textSelection(.enabled)
            }
        }
        if let a = t.args, !a.isEmpty { Section("AGENT ARGUMENTS") { Text(a).font(.callout.monospaced()) } }
        Section { OnTheMac(text: "Attaching an issue and editing the opening message stay on the Mac (Plan › Ticket).") }
    }

    @ViewBuilder private func notes(_ n: PlanNotesTab) -> some View {
        Section("NOTES") {
            if let note = n.note { Text(note).foregroundStyle(.secondary) }
            else if n.text.isEmpty { Text("No notes yet.").foregroundStyle(.secondary) }
            else { Text(n.text).textSelection(.enabled) }
        }
        Section { OnTheMac(text: "Notes are written on the Mac (Plan › Notes); they are kept with the session.") }
    }

    @ViewBuilder private func usage(_ u: PlanUsageTab) -> some View {
        if let total = u.rssMB {
            Section {
                HStack(spacing: 24) {
                    figure("Memory, session total", SessionPlus.mb(total))
                    figure("CPU, %", String(format: "%.1f", u.cpu ?? 0))
                    figure("Processes", "\(u.processes ?? 0)")
                }
            }
            Section("PROCESSES") {
                ForEach(u.list ?? []) { p in
                    HStack(spacing: 8) {
                        Text(p.name).font(.caption.monospaced()).lineLimit(1).truncationMode(.middle)
                            .padding(.leading, CGFloat(min(p.depth, 6)) * 10)
                            .foregroundStyle(p.role == "child" ? .secondary : .primary)
                        Spacer()
                        Text("\(p.pid)").font(.caption2.monospaced()).foregroundStyle(.tertiary)
                        Text(String(format: "%.1f", p.cpu)).font(.caption.monospaced()).frame(width: 44, alignment: .trailing)
                        Text(SessionPlus.mb(p.rssMB)).font(.caption.monospaced().weight(.semibold)).frame(width: 64, alignment: .trailing)
                    }
                    .accessibilityElement(children: .combine)
                }
                if let more = u.more, more > 0 { Text("\(more) more").font(.caption).foregroundStyle(.secondary) }
            }
        } else {
            Section {
                Text(u.text ?? "This session is not running, so it uses no memory or CPU.")
                Text("Every running session shows its holder (roofd session), the agent and everything the agent started, with memory and CPU. Resources shows all of them.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func figure(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label.uppercased()).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            Text(value).font(.title2.weight(.semibold)).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }

    private func load() async {
        guard let c = model.client(for: session) else { return }
        do { page = try await c.sessionPlan(session.id); error = nil } catch { self.error = SessionPlus.explain(error) }
    }
}

// MARK: - View (ONR-90): a finished session, read-only

enum PadViewPart: String, CaseIterable { case conversation = "Conversation", crew = "Crew", agents = "Agents", plan = "Plan" }

/// All sessions › View on the Mac: the finished session read-only: its conversation, subagents and companions (and
/// who started whom). Nothing starts or resumes; Resume stays on the Mac.
struct PadSessionReadOnly: View {
    @Environment(AppModel.self) private var model
    @AppStorage("padViewPart") private var part: PadViewPart = .conversation
    let session: RemoteSession
    @State private var page: SessionViewPage?
    @State private var error: String?
    @State private var reading = false

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(page?.session.name ?? session.displayName).font(.title3.weight(.semibold))
                    Text(head).font(.caption).foregroundStyle(.secondary)
                    if let o = page?.session.objective, !o.isEmpty { Text(o).font(.callout) }
                    Label("Read-only · finished session", systemImage: "eye").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                }
                Picker("Show", selection: $part) { ForEach(PadViewPart.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                    .pickerStyle(.segmented)
            }
            if let error { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
            if let page {
                switch part {
                case .conversation: conversation(page)
                case .crew:
                    CrewSections(crew: page.crew)
                    SubagentSections(page: page.subagents)
                case .agents: AgentTraceSections(page: page.agents)
                case .plan:
                    Section {
                        NavigationLink { PadPlanTab(session: session) } label: { Label("Ticket · Notes · Usage", systemImage: "list.bullet.rectangle") }
                    }
                }
                Section { OnTheMac(text: page.resume) }
            }
        }
        .navigationTitle("View")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(isPresented: $reading) {
            ConversationView(session: session, start: page?.conversation.milestones.last?.id ?? "", atNewest: true, onAsk: { _ in })
        }
        .refreshable { await load() }
        .task(id: session.id) { await load() }
    }

    private var head: String {
        let h = page?.session
        let started: String = h?.started.map { Date(timeIntervalSince1970: $0).formatted(date: .abbreviated, time: .shortened) } ?? ""
        let place: String = h?.place ?? session.place ?? ""
        let parts: [String] = [h?.agentName ?? session.agentName, h?.model ?? "", place, started,
                               (h?.tickets ?? []).joined(separator: ", "), h?.archived == true ? "archived" : ""]
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    @ViewBuilder private func conversation(_ p: SessionViewPage) -> some View {
        let t = p.conversation
        Section(t.turns.map { "CONVERSATION · \($0) turns" } ?? "CONVERSATION") {
            if t.milestones.isEmpty {
                Text("No transcript found for this session on the Mac.").foregroundStyle(.secondary)
            } else {
                Button { reading = true } label: { Label("Read the whole conversation", systemImage: "text.bubble") }
                ForEach(t.milestones) { m in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(SessionPlus.time(m.at)).font(.caption.monospaced()).foregroundStyle(.tertiary)
                            Text(m.title).font(.callout).lineLimit(3)
                        }
                        if !m.steps.isEmpty {
                            Text(m.steps.prefix(4).map(\.title).joined(separator: " · ") + (m.steps.count > 4 ? " · +\(m.steps.count - 4)" : ""))
                                .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        }
                    }
                }
            }
        }
    }

    private func load() async {
        guard let c = model.client(for: session) else { return }
        do { page = try await c.sessionView(session.id); error = nil } catch { self.error = SessionPlus.explain(error) }
    }
}

import Foundation

// ONR-109 (owner 2026-12-17) · every agent that belongs to a session, in up to four groups, in this order:
//   Companions  agents that stay with the session and check its work (reviewer, verifier, …; Crew.swift)
//   Subagents   do a piece of the work and report back to the lead: Auto (the agent's own built-in subagents, the
//               Subagents.swift traces) and Managed (One Roof delegate children, "delegate-<agent>-<n>", Delegation.swift)
//   Helpers     child sessions the lead started with `roof session run` that run an agent program: independent, they
//               report nothing back
//   Background  non-agent things running for the session: child shells started with `roof session run` (dev servers,
//               watchers, scripts) and monitors / background shells the lead's own screen reports
// Empty groups are left out. Each group has a count, a one-word state and a summary line. Pure: the views draw it.

public enum SessionAgentGroupKind: String, CaseIterable, Codable, Sendable {
    case companions, subagents, helpers, background

    public var title: String {
        switch self {
        case .companions: return "Companions"
        case .subagents: return "Subagents"
        case .helpers: return "Helpers"
        case .background: return "Background"
        }
    }

    /// One line on what the group is (tooltips).
    public var meaning: String {
        switch self {
        case .companions: return "Agents that stay with this session and check its work (reviewer, verifier, …)."
        case .subagents: return "Do a piece of the work and report back to the lead. Auto: the agent's own built-in subagents. Managed: started through One Roof's delegate door, within the session's cap."
        case .helpers: return "Agent sessions the lead started with roof session run. Independent: they report nothing back."
        case .background: return "Things running for this session that are not agents: shells started with roof session run (dev servers, watchers, scripts) and monitors the agent reports."
        }
    }
}

/// A companion's state, from the review loop (list) or the Crew summary (Crew tab).
public enum CompanionStatus: Equatable, Sendable {
    case working
    case pass
    case findings(Int?)
    case noAnswer
    case error
    /// Armed, between changes.
    case waiting
    /// Its trigger is not run yet (on the plan, at the end) or the loop is off.
    case notRun

    public static func from(_ s: ReviewHold.ReviewerState) -> CompanionStatus {
        switch s {
        case .working: return .working
        case .pass: return .pass
        case .findings(let n): return .findings(n)
        case .notAnswered: return .noAnswer
        case .idle: return .waiting
        }
    }

    /// A Crew summary line: its latest verdict ("PASSED", "FINDINGS", "ERROR") and what it does now.
    public static func from(verdict: String?, now: String) -> CompanionStatus {
        if now.hasPrefix("checking") { return .working }
        switch verdict {
        case "PASSED": return .pass
        case "FINDINGS": return .findings(nil)
        case "ERROR": return .error
        default: return now.hasPrefix("not run") || now == "off" ? .notRun : .waiting
        }
    }

    /// The word in the group's summary ("1 findings · 1 pass · 1 no answer", the owner's wording).
    public var label: String {
        switch self {
        case .working: return "working"
        case .pass: return "pass"
        case .findings: return "findings"
        case .noAnswer: return "no answer"
        case .error: return "error"
        case .waiting: return "waiting"
        case .notRun: return "not run"
        }
    }

    /// Order in the summary: what needs you first.
    var rank: Int {
        switch self {
        case .findings: return 0
        case .error: return 1
        case .working: return 2
        case .pass: return 3
        case .noAnswer: return 4
        case .waiting: return 5
        case .notRun: return 6
        }
    }
}

public struct SessionAgentMember: Identifiable, Equatable, Sendable {
    /// What clicking the row opens.
    public enum Target: Equatable, Sendable {
        /// A session in the list (companion, managed subagent, helper, background shell).
        case session(String)
        /// One of the agent's own subagents: its trace.
        case subagent(sessionId: String, id: String)
        /// Something only the lead's screen knows about (a monitor): the lead.
        case lead(String)
        /// ONR-185: a managed helper that finished and whose session is gone: its own last screen, in the lead's panel.
        case finishedHelper(leadId: String, helperId: String)
    }
    public enum Tone: Equatable, Sendable { case working, good, needs, muted, normal }

    public var id: String
    public var title: String
    /// What it is working on: its objective, latest caption or what it was asked.
    public var detail: String
    /// Short state: "working", "done", "idle", "PASS", "FINDINGS · 3".
    public var state: String
    public var tone: Tone
    /// "Auto" / "Managed" for subagents; nil elsewhere.
    public var tag: String?
    /// 1 = started by the lead; 2 = started by a subagent.
    public var depth: Int
    public var agent: AgentKind?
    public var companion: CompanionStatus?
    public var target: Target
    /// ONR-114: when it started (its session's launch, or the subagent's start); the tree row shows its age.
    public var startedAt: Date? = nil
}

public struct SessionAgentGroup: Identifiable, Equatable, Sendable {
    public var kind: SessionAgentGroupKind
    public var count: Int
    /// One word: "findings", "working", "done", "waiting", "running", "idle".
    public var word: String
    /// "1 findings · 1 pass · 1 no answer", "auto · all done · 2.2M tokens", "independent · 1 working", "1 monitor · 1 shell".
    public var summary: String
    public var members: [SessionAgentMember]
    public var id: String { kind.rawValue }
}

public enum SessionAgentGroups {
    /// The coding-agent programs One Roof knows. A child session running one of these is a Helper; anything else
    /// (npm, python, swift test, a watcher) is Background.
    public static let agentPrograms: Set<String> = ["claude", "codex", "kimi", "gemini", "agy", "opencode", "goose"]

    /// True when `command` (a command line, a label or a terminal title) starts with an agent program. Leading
    /// `VAR=value` assignments and `env`/`exec`/`command`/`npx`/`bunx` wrappers are skipped; the program's path is
    /// reduced to its name. "claude -p …" and "/opt/homebrew/bin/codex exec …" are agents; "npm run dev" is not.
    public static func isAgentProgram(_ command: String?) -> Bool {
        guard let command else { return false }
        let wrappers: Set<String> = ["env", "exec", "command", "npx", "bunx", "nohup", "time"]
        for raw in command.split(whereSeparator: { $0 == " " || $0 == "\t" }) {
            let word = String(raw)
            if word.contains("="), !word.hasPrefix("/") { continue }
            let name = (word as NSString).lastPathComponent.lowercased()
            if wrappers.contains(name) { continue }
            return agentPrograms.contains(name)
        }
        return false
    }

    /// The helper-vs-background rule for a child session that is neither a companion nor a managed delegate: an agent
    /// session (One Roof saw an agent in it), or a shell whose name or title names an agent program, is a Helper.
    public static func isHelper(_ child: BoardItem) -> Bool {
        child.session.agent.isAgent || isAgentProgram(child.session.name) || isAgentProgram(child.title)
    }

    /// Which group a child session of the lead belongs to (nil: none, e.g. a terminal tab the owner opened).
    public static func kind(ofChild child: BoardItem) -> SessionAgentGroupKind? {
        if ReviewFold.isReview(child.session) { return .companions }
        if Delegation.isDelegated(label: child.session.name) { return .subagents }
        if isHelper(child) { return .helpers }
        // Only shells an agent started with `roof session run` (adopted from the runtime under their parent) are
        // Background; a terminal the owner opened from the session is a tab of it, not something it runs.
        return child.adopted ? .background : nil
    }

    /// What the lead's own screen says is still running: "1 monitor still running", "2 background shells",
    /// "3 background tasks". Counts per word: monitors, shells (shell / bash / background task).
    private static let screenPattern = try? NSRegularExpression(
        pattern: #"(\d+)\s+(?:background\s+)?(monitor|shell|bash|task)s?\b"#, options: [.caseInsensitive])

    public static func screenBackground(_ text: String?) -> (monitors: Int, shells: Int) {
        guard let text, !text.isEmpty else { return (0, 0) }
        var monitors = 0, shells = 0
        guard let re = screenPattern else { return (0, 0) }
        let ns = text as NSString
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let n = Int(ns.substring(with: m.range(at: 1))) ?? 0
            let word = ns.substring(with: m.range(at: 2)).lowercased()
            let whole = ns.substring(with: m.range).lowercased()
            if word == "monitor" { monitors = max(monitors, n) }
            else if word == "task" { if whole.contains("background") { shells = max(shells, n) } }   // "3 tasks" alone is a todo list
            else { shells = max(shells, n) }
        }
        return (monitors, shells)
    }

    /// A companion as the view knows it: a review session in the list, or a Crew summary line.
    public struct CompanionInput: Equatable, Sendable {
        public var id: String
        public var title: String
        public var agent: AgentKind?
        public var status: CompanionStatus
        public var detail: String
        /// The review session to open (nil: not started yet).
        public var sessionId: String?
        /// ONR-114: when its session started.
        public var startedAt: Date?
        public init(id: String, title: String, agent: AgentKind?, status: CompanionStatus, detail: String = "", sessionId: String?,
                    startedAt: Date? = nil) {
            self.id = id; self.title = title; self.agent = agent; self.status = status; self.detail = detail; self.sessionId = sessionId
            self.startedAt = startedAt
        }
    }

    /// ONR-114 (owner mockup 2026-12-17) · a tree row's age: "<1m", "11m", "3h", "2d"; nil without a start.
    public static func age(since start: Date?, now: Date = Date()) -> String? {
        guard let start else { return nil }
        let s = max(0, now.timeIntervalSince(start))
        if s < 60 { return "<1m" }
        if s < 3600 { return "\(Int(s / 60))m" }
        if s < 86_400 { return "\(Int(s / 3600))h" }
        return "\(Int(s / 86_400))d"
    }

    /// Builds the groups for `lead`.
    /// - companions: the companions to show (the list: the review sessions in its section; the Crew tab: the Crew).
    /// - items: every session (children and grandchildren are found by parent).
    /// - subagents: the lead's own subagent traces (Auto).
    /// - captions: latest caption per session id.
    /// - leadScreen: the lead's latest screen line or caption, read for monitors.
    public static func build(lead: BoardItem, companions: [CompanionInput], items: [BoardItem], subagents: [Subagent],
                             captions: [String: String] = [:], leadScreen: String? = nil, now: Date = Date(),
                             delegated: [DelegationLedger.Entry] = []) -> [SessionAgentGroup] {
        let childrenOf = Dictionary(grouping: items.filter { $0.session.parentSessionId != nil }, by: { $0.session.parentSessionId! })
        let children = childrenOf[lead.id] ?? []
        var groups: [SessionAgentGroup] = []

        // Companions
        if !companions.isEmpty {
            let members = companions.map { c in
                SessionAgentMember(id: "companion:" + c.id, title: c.title, detail: c.detail, state: badge(c.status),
                                   tone: tone(c.status), tag: nil, depth: 1, agent: c.agent, companion: c.status,
                                   target: c.sessionId.map { .session($0) } ?? .lead(lead.id), startedAt: c.startedAt)
            }
            let byLabel = Dictionary(grouping: companions.map(\.status), by: \.label)
            let ordered = byLabel.sorted { ($0.value[0].rank, $0.key) < ($1.value[0].rank, $1.key) }
            let summary = ordered.map { "\($0.value.count) \($0.key)" }.joined(separator: " · ")
            let word = ordered.first.map { $0.key == "pass" && ordered.count == 1 ? "passed" : $0.key } ?? "waiting"
            groups.append(SessionAgentGroup(kind: .companions, count: companions.count, word: word, summary: summary, members: members))
        }

        // Subagents: Auto (the agent's own) then Managed (delegate children, a delegate's own delegates one level down)
        var subs: [SessionAgentMember] = []
        let autos = orderedTraces(subagents)
        for s in autos {
            subs.append(SessionAgentMember(
                id: "auto:" + s.id, title: s.name, detail: s.lastText ?? (s.caption.isEmpty ? s.asked : s.caption),
                state: s.isRunning ? "working" : "done", tone: s.isRunning ? .working : .good, tag: "Auto",
                depth: max(1, min(2, s.depth)), agent: nil, companion: nil, target: .subagent(sessionId: s.sessionId, id: s.id),
                startedAt: s.started))
        }
        let managed = children.filter { kind(ofChild: $0) == .subagents }
        // ONR-144/145: a managed subagent is named by its agent and task ("Subagent · Codex", what it was asked), with
        // its agent's badge; a one-shot helper at rest has finished ("done"), it does not sit at a prompt.
        func managedMember(_ c: BoardItem, depth: Int, entry: DelegationLedger.Entry? = nil) -> SessionAgentMember {
            let agent = entry?.agent ?? Delegation.agent(ofLabel: c.session.name) ?? (c.session.agent.isAgent ? c.session.agent : nil)
            let state = c.status == .running ? "working" : c.status == .needsYou ? "needs you" : "done"
            let detail = [entry?.task, work(c, captions: captions)].compactMap { $0 }.first { !$0.isEmpty } ?? ""
            return SessionAgentMember(id: "managed:" + c.id, title: agent.map { "Subagent · \($0.displayName)" } ?? c.session.name,
                                      detail: detail, state: state, tone: c.status == .running ? .working : c.status == .needsYou ? .needs : .good,
                                      tag: "Managed", depth: depth, agent: agent, companion: nil, target: .session(c.id),
                                      startedAt: c.session.launchedAt ?? entry?.at)
        }
        func matches(_ c: BoardItem, _ e: DelegationLedger.Entry) -> Bool {
            guard let h = e.helperId else { return false }
            return c.id == h || c.session.runtimeId == h
        }
        var shownManaged = 0
        for e in delegated.sorted(by: { $0.n < $1.n }) {
            shownManaged += 1
            if let c = managed.first(where: { matches($0, e) }) {
                subs.append(managedMember(c, depth: 1, entry: e))
                for g in (childrenOf[c.id] ?? []) where Delegation.isDelegated(label: g.session.name) { subs.append(managedMember(g, depth: 2)) }
            } else {
                // ONR-144: the runtime no longer lists it (it finished and its shell was cleared); it stays under its lead.
                subs.append(SessionAgentMember(id: "managed:" + (e.helperId ?? "n\(e.n)"), title: "Subagent · \(e.agent.displayName)",
                                               detail: e.task ?? "", state: "done", tone: .good, tag: "Managed", depth: 1,
                                               agent: e.agent, companion: nil,
                                               target: e.helperId.map { .finishedHelper(leadId: lead.id, helperId: $0) } ?? .lead(lead.id),
                                               startedAt: e.at))
            }
        }
        for c in managed where !delegated.contains(where: { matches(c, $0) }) {
            shownManaged += 1
            subs.append(managedMember(c, depth: 1))
            for g in (childrenOf[c.id] ?? []) where Delegation.isDelegated(label: g.session.name) { subs.append(managedMember(g, depth: 2)) }
        }
        if !subs.isEmpty {
            let working = autos.filter(\.isRunning).count + managed.filter { $0.status == .running || $0.status == .needsYou }.count
            var parts: [String] = []
            parts.append([autos.isEmpty ? nil : "auto", shownManaged == 0 ? nil : "managed"].compactMap { $0 }.joined(separator: " + "))
            if let p = lead.session.orchestration?.crewSetup.subagents, p.mode == .managed { parts.append("\(shownManaged) of \(p.cap)") }
            parts.append(working == 0 ? "all done" : "\(working) working")
            let tokens = autos.reduce(0) { $0 + $1.tokens }
            if tokens > 0 { parts.append(tokenLabel(tokens) + " tokens") }
            groups.append(SessionAgentGroup(kind: .subagents, count: subs.count, word: working == 0 ? "done" : "working",
                                            summary: parts.joined(separator: " · "), members: subs))
        }

        // Helpers
        let helpers = children.filter { kind(ofChild: $0) == .helpers }
        if !helpers.isEmpty {
            let working = helpers.filter { $0.status == .running || $0.status == .needsYou }.count
            let ended = helpers.filter { !isLive($0.status) }.count
            let state = working > 0 ? "\(working) working" : ended == helpers.count ? "all done" : "\(helpers.count - ended) idle"
            let members = helpers.map { c in
                SessionAgentMember(id: "helper:" + c.id, title: c.session.name, detail: work(c, captions: captions),
                                   state: stateWord(c.status), tone: tone(c.status), tag: nil, depth: 1,
                                   agent: c.session.agent.isAgent ? c.session.agent : nil, companion: nil, target: .session(c.id),
                                   startedAt: c.session.launchedAt)
            }
            groups.append(SessionAgentGroup(kind: .helpers, count: helpers.count,
                                            word: working > 0 ? "working" : ended == helpers.count ? "done" : "idle",
                                            summary: "independent · " + state, members: members))
        }

        // Background
        let shells = children.filter { kind(ofChild: $0) == .background }
        let screen = isLive(lead.status) ? screenBackground(leadScreen) : (monitors: 0, shells: 0)
        var bg: [SessionAgentMember] = []
        if screen.monitors > 0 {
            bg.append(SessionAgentMember(id: "monitor:" + lead.id, title: "\(screen.monitors) monitor\(screen.monitors == 1 ? "" : "s")",
                                         detail: "still running, reported on \(lead.session.agent.displayName)'s screen",
                                         state: "running", tone: .working, tag: nil, depth: 1, agent: nil, companion: nil, target: .lead(lead.id)))
        }
        if screen.shells > 0 {
            bg.append(SessionAgentMember(id: "screen-shell:" + lead.id, title: "\(screen.shells) background shell\(screen.shells == 1 ? "" : "s")",
                                         detail: "inside \(lead.session.agent.displayName), reported on its screen",
                                         state: "running", tone: .working, tag: nil, depth: 1, agent: nil, companion: nil, target: .lead(lead.id)))
        }
        for c in shells {
            bg.append(SessionAgentMember(id: "shell:" + c.id, title: c.session.name, detail: c.title ?? work(c, captions: captions),
                                         state: isLive(c.status) ? "running" : "ended", tone: isLive(c.status) ? .working : .muted,
                                         tag: nil, depth: 1, agent: nil, companion: nil, target: .session(c.id),
                                         startedAt: c.session.launchedAt))
        }
        if !bg.isEmpty {
            let shellCount = shells.count + screen.shells
            let parts = [screen.monitors > 0 ? "\(screen.monitors) monitor\(screen.monitors == 1 ? "" : "s")" : nil,
                         shellCount > 0 ? "\(shellCount) shell\(shellCount == 1 ? "" : "s")" : nil].compactMap { $0 }
            let running = screen.monitors + screen.shells + shells.filter { isLive($0.status) }.count
            groups.append(SessionAgentGroup(kind: .background, count: screen.monitors + shellCount,
                                            word: running > 0 ? "running" : "ended", summary: parts.joined(separator: " · "), members: bg))
        }
        return groups
    }

    // MARK: - Remembered open groups

    /// The key one open group is remembered under: "<place>|<session>|<group>" (place: "card" or "crew").
    public static func openKey(place: String, session: String, group: SessionAgentGroupKind) -> String {
        "\(place)|\(session)|\(group.rawValue)"
    }

    /// The open set from its stored form (newline-separated: session ids may hold commas).
    public static func decodeOpen(_ raw: String) -> Set<String> { Set(raw.split(separator: "\n").map(String.init)) }

    /// Toggles one key and returns the stored form (sorted, so it is stable).
    public static func toggled(_ raw: String, key: String) -> String {
        var s = decodeOpen(raw)
        if s.contains(key) { s.remove(key) } else { s.insert(key) }
        return s.sorted().joined(separator: "\n")
    }

    // MARK: - Helpers

    /// "2.2M", "12.3k", "800".
    public static func tokenLabel(_ n: Int) -> String {
        if n >= 1_000_000 { return String(format: "%.1fM", Double(n) / 1_000_000) }
        if n >= 1000 { return String(format: "%.1fk", Double(n) / 1000) }
        return "\(n)"
    }

    /// Parents before their children, each level in start order.
    static func orderedTraces(_ subs: [Subagent]) -> [Subagent] {
        let ids = Set(subs.map(\.id))
        let roots = subs.filter { $0.parentId == nil || !ids.contains($0.parentId!) }.sorted { $0.started < $1.started }
        var kids = Dictionary(grouping: subs.filter { $0.parentId != nil && ids.contains($0.parentId!) }, by: { $0.parentId! })
        var out: [Subagent] = []
        func walk(_ s: Subagent) {
            out.append(s)
            for k in (kids.removeValue(forKey: s.id) ?? []).sorted(by: { $0.started < $1.started }) { walk(k) }
        }
        roots.forEach(walk)
        return out
    }

    static func isLive(_ s: SessionStatus) -> Bool { s.isLive }

    static func work(_ c: BoardItem, captions: [String: String]) -> String {
        if let cap = captions[c.id], !cap.isEmpty { return cap }
        if !c.session.objective.isEmpty { return c.session.objective }
        return c.title ?? ""
    }

    static func stateWord(_ s: SessionStatus) -> String {
        switch s {
        case .running: return "working"
        case .needsYou: return "needs you"
        case .done: return "ready"
        case .idle: return "idle"
        case .exited: return "done"
        case .planned, .next: return "not started"
        case .doNotUse: return "parked"
        }
    }

    static func tone(_ s: SessionStatus) -> SessionAgentMember.Tone {
        switch s {
        case .running: return .working
        case .needsYou: return .needs
        case .done, .exited: return .good
        default: return .muted
        }
    }

    static func tone(_ c: CompanionStatus) -> SessionAgentMember.Tone {
        switch c {
        case .working: return .working
        case .pass: return .good
        case .findings, .error: return .needs
        case .noAnswer, .waiting, .notRun: return .muted
        }
    }

    /// The companion badge text, as the review rows say it today.
    public static func badge(_ c: CompanionStatus) -> String {
        switch c {
        case .working: return "reviewing"
        case .pass: return "PASS"
        case .findings(let n): return n.map { "FINDINGS · \($0)" } ?? "FINDINGS"
        case .noAnswer: return "no answer"
        case .error: return "ERROR"
        case .waiting: return "waiting"
        case .notRun: return "not run yet"
        }
    }
}

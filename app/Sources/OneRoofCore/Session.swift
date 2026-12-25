import Foundation

/// The CLI agents One Roof can start. `cliName` is the command that starts it.
public enum AgentKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case claude, codex, gemini, agy, kimi, opencode, goose
    /// ONR-HERMES-POC: Hermes Agent, a do-things agent spoken to over ACP by One Roof's host (tools/acp_host): no
    /// terminal of its own, every consequence an Inbox card, model calls through a capped gateway.
    case hermes
    /// A plain shell, no agent: One Roof as an ordinary terminal (kept by roofd like any session).
    case shell

    public var id: String { rawValue }

    public var isAgent: Bool { self != .shell }
    public var isHosted: Bool { self == .opencode || self == .goose }
    /// ONR-131 (owner 2026-12-17) · an Operator acts in the world (Hermes now, OpenClaw next); it is not a coding agent,
    /// so it never fills a companion or helper slot (docs/architecture/20261212_01_agents-that-do-things-hermes-openclaw.md).
    public var isOperator: Bool { self == .hermes }
    /// Any coding agent: subscription CLIs and the open-weight harnesses (OpenCode, Goose); not Operators, not a terminal.
    public var isCodingAgent: Bool { isAgent && !isOperator }
    /// The Operators New Session lists under their own heading.
    public static let operators: [AgentKind] = allCases.filter(\.isOperator)
    /// The process roofd starts owns the session's terminal for its whole life (a supervisor or host, not a CLI in a
    /// shell): roofd treats this kind as the foreground agent while that process lives.
    public var ownsTerminal: Bool { isHosted || self == .hermes }

    /// The least dangerous mode in which each CLI works without asking per command (objective steps only):
    /// Claude's classifier-gated auto mode, Codex approving for you inside its sandbox, Kimi asking only when needed;
    /// Gemini and Antigravity have only an approve-everything mode.
    public var autoApproveArgs: [String] {
        switch self {
        case .claude: return ["--permission-mode", "auto"]
        case .codex: return ["--approve-for-me"]
        case .kimi: return ["--yolo"]
        case .gemini: return ["--approval-mode", "yolo"]
        case .agy: return ["--dangerously-skip-permissions"]
        case .opencode, .goose, .hermes: return []
        case .shell: return []
        }
    }

    /// Model names offered in the picker (the CLI also accepts any other name). Empty = free text only.
    public var suggestedModels: [String] {
        switch self {
        case .claude: return ["opus", "sonnet", "haiku"]
        case .kimi: return ["kimi-code/kimi-for-coding", "kimi-code/kimi-for-coding-highspeed"]
        default: return []
        }
    }

    public var cliName: String { rawValue }

    public var displayName: String {
        switch self {
        case .claude: return "Claude"
        case .codex: return "Codex"
        case .gemini: return "Gemini"
        case .agy: return "Antigravity"
        case .kimi: return "Kimi"
        case .opencode: return "OpenCode"
        case .goose: return "Goose"
        case .hermes: return "Hermes"
        case .shell: return "Terminal"
        }
    }

    /// LAB-2241 · the name a session exports as ONEROOF_AGENT, so the workspace commit hook can sign the agent's commits
    /// (`Co-Authored-By: <name>`); the agent X-ray matches these names. A plain shell is no agent: nil.
    public var commitName: String? { isAgent ? displayName : nil }

    /// Short badge shown in the sidebar.
    public var badge: String {
        switch self {
        case .claude: return "CL"
        case .codex: return "CX"
        case .gemini: return "GM"
        case .agy: return "AG"
        case .kimi: return "KM"
        case .opencode: return "OC"
        case .goose: return "GS"
        case .hermes: return "HM"
        case .shell: return ">_"
        }
    }

    /// Map a detected agent or process name (e.g. "claude", "kimi-code") to a kind.
    public init?(detectedName: String?) {
        guard let n = detectedName?.lowercased() else { return nil }
        if let k = AgentKind(rawValue: n) { self = k; return }
        if n.contains("claude") { self = .claude; return }
        if n.contains("codex") { self = .codex; return }
        if n.contains("gemini") { self = .gemini; return }
        if n.contains("kimi") { self = .kimi; return }
        if n.contains("hermes") { self = .hermes; return }
        return nil
    }
}

/// Where a session is in its life. One Roof owns planned / next / do-not-use;
/// The runtime's live agent state drives running / needs-you / done / idle / exited.
public enum SessionStatus: String, Codable, CaseIterable, Sendable {
    case planned        // written ahead of time, not started
    case next           // planned and up next
    case running        // runtime: working
    case needsYou       // runtime: blocked (permission prompt, question)
    case done           // runtime: finished a turn you have not looked at yet
    case idle           // runtime: at its prompt, nothing new
    case exited         // was launched; the runtime no longer has it
    case doNotUse       // parked by the owner (the old "(DNU)" prefix)

    public var label: String {
        switch self {
        case .planned: return "Planned"
        case .next: return "Next"
        case .running: return "Working"
        case .needsYou: return "Needs you"
        case .done: return "Ready"
        case .idle: return "Idle"
        case .exited: return "Exited"
        case .doNotUse: return "Do not use"
        }
    }

    /// One line on what the status means (LAB-241), for tooltips and help. The filter chips and the group headings use
    /// the same names: Needs you · Working · Ready · Idle · Exited.
    public var meaning: String {
        switch self {
        case .planned: return "Written ahead of time, not started."
        case .next: return "Planned and up next."
        case .running: return "Busy right now: thinking, running a tool or writing. It goes back to Ready or Idle a few seconds after it stops."
        case .needsYou: return "Stopped on a question or a permission prompt. It waits for you."
        case .done: return "Finished a turn you have not looked at yet. It turns Idle as soon as you open the session or type in it."
        case .idle: return "Alive at its prompt with nothing new for you; not executing. Plain terminals are always Idle (they have no agent)."
        case .exited: return "The agent's process has ended. Resume the conversation (Claude), start a new session, or remove it."
        case .doNotUse: return "Parked by you: kept, but not to be used."
        }
    }

    /// Sort order in the "status" grouping (LAB-256): blocked first, then live work, then finished turns, then the rest.
    /// Matches the chip order: Needs you · Working · Ready · Idle · Exited.
    public var rank: Int {
        switch self {
        case .needsYou: return 0
        case .running: return 1
        case .done: return 2
        case .idle: return 3
        case .next: return 4
        case .planned: return 5
        case .exited: return 6
        case .doNotUse: return 7
        }
    }

    /// The Status group a session sits in (LAB-515): Working, Ready and Idle are all "Active" (alive, not waiting on you);
    /// the row's dot and caption say which. The rest keep their own name.
    public var groupLabel: String { [.running, .done, .idle].contains(self) ? "Active" : label }
    public var groupRank: Int {
        switch self {
        case .needsYou: return 0
        case .running, .done, .idle: return 1
        default: return rank
        }
    }
    public static let activeMeaning = "Alive: working right now, finished a turn you have not looked at (Ready), or resting at its prompt (Idle). The dot and the line under the name say which."

    public var isLive: Bool { [.running, .needsYou, .done, .idle].contains(self) }

    /// Why a message typed into this session's agent would land badly, or nil when it can take one (LAB-284). Working:
    /// it would interrupt or queue behind the turn. Needs you: the text would answer its question or permission prompt.
    public func typingRefusal(name: String) -> String? {
        switch self {
        case .running: return "\(name) is working; send when it is idle."
        case .needsYou: return "\(name) is waiting on a question or permission; answer it first."
        default: return nil
        }
    }

    /// Map an `agent_status` string (idle · working · blocked · done · unknown).
    public static func fromAgentStatus(_ s: String?) -> SessionStatus {
        switch s {
        case "working": return .running
        case "blocked": return .needsYou
        case "done": return .done
        default: return .idle
        }
    }
}

/// A session: planned work and/or a live agent in roofd.
public struct Session: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var agent: AgentKind
    /// Account slot label, e.g. "Claude1" / "Claude2". Nil = default account.
    public var account: String?
    /// Absolute repo or worktree path. Agents only ever start inside ~/Projects (RULE ZERO).
    public var repoPath: String
    public var workstream: String?
    public var objective: String
    public var openingMessage: String
    public var tags: [String]
    public var notes: String
    /// Owner-set lifecycle (planned / next / doNotUse). Live status comes from roofd.
    public var lifecycle: SessionStatus
    /// Runtime id once launched (unique, e.g. "roof-1a2b3c").
    public var runtimeId: String?
    /// Runtime group the session was started in (herdr-era workspaces; roofd nil).
    public var runtimeGroup: String?
    public var createdAt: Date
    public var launchedAt: Date?
    /// Start the agent inside `repoPath` (true) or in ~/Projects, the owner's usual launch folder (false).
    public var startInRepo: Bool
    /// The opening message has been delivered to the running agent.
    public var openingSent: Bool
    /// Extra arguments for the agent CLI, e.g. ["--resume", "<conversation-id>"] to bring a session over from another terminal.
    public var agentArgs: [String]
    /// Model for the agent CLI (`--model <name>`); nil = the CLI's own default.
    public var model: String?
    /// Stable reference only; credentials belong to the supervised launcher.
    public var hostedConnectionID: String?
    public var hostedLaunch: HostedPreparedLaunch?
    /// LAB-3139: per-session Auto-Routing, Multi-Model Delegation Roster, and Closed-Loop Adversarial Review state.
    public var orchestration: SessionOrchestration?
    /// An emoji shown instead of the agent logo.
    public var icon: String?
    /// Row colour from `Sticker.palette`, e.g. "blue".
    public var color: String?
    /// Pinned sessions sit in a "Pinned" group at the top of every grouping.
    public var pinned: Bool
    /// The Linear ticket this session works on (e.g. "ENG-281"), and its Linear id + team key for status updates.
    public var ticket: String?
    public var ticketId: String?
    public var ticketTeam: String?
    /// More issues the same session works on, attached after it started (LAB-474); `ticket` stays the first one.
    public var moreTickets: [SessionIssue] = []
    /// Issue keys already moved to QA for this session (on a commit naming them, on close or review), so the
    /// commit watch moves each one once (LAB-474).
    public var reviewedTickets: [String] = []
    /// Messages for the agent that arrived while it was working (an issue added mid-turn, LAB-474): sent together the
    /// next time it is at its prompt, never mid-turn. Saved, so an app restart does not drop them.
    public var pendingMessages: [String] = []
    /// Files this session's agent wrote or edited (LAB-513), newest first, kept after its turns end: the Artifacts tab.
    public var writtenFiles: [String] = []
    /// The repo the session was last seen working in (learnt from its agent's hooks or its terminal's folder); sessions
    /// start at the workspace root, so this is what "Group by repo" uses.
    public var lastRepo: String?
    /// A run terminal's agent session (LAB-598): Right-click › Run in Terminal made this shell for that session.
    public var parentSessionId: String?
    /// LAB-1510: the agent's own conversation id (Claude's `<id>.jsonl`) and its transcript, saved the first time One
    /// Roof sees them, so the session can be resumed after its terminal is gone or the app restarted (and found again in
    /// the session catalog). Nil until seen; the last one wins when the agent moves to another conversation.
    public var conversationId: String?
    public var conversationPath: String?
    /// LAB-1537: removed from its window's list but kept (All sessions shows it; Resume brings it back). Remove never
    /// deletes a record; Delete forever in All sessions does.
    public var archived: Bool = false
    /// LAB-1600: the permission mode the session was given when it was made (Settings › Permissions, or the New
    /// session sheet). Its flags are added at launch unless `agentArgs` already set a mode. Nil on rows made before.
    public var permissionMode: PermissionMode?
    /// LAB-1935: the owner's own flags for that mode (Settings › Permissions), copied when the session was made; nil = the
    /// mode's standard flags.
    public var permissionFlags: [String]?
    /// ONR-108: the role fence the session was launched in ("No waiting: trust and fences" on); nil = no fence (as before).
    public var fenceRole: AgentRole?
    /// ONR-108: where the agent process starts when it is not `repoPath` (a fenced companion starts in its scratch
    /// folder and reads `repoPath`); nil = as before.
    public var workFolder: String?
    /// ONR-131: an OpenCode companion run directly (not through the hosted launcher), fenced by its own permission config
    /// and a macOS write fence; the argv is rebuilt from this at every launch (data, never a stored command).
    public var openCodeRun: OpenCodeRun?

    /// Everything after the agent command: the model flag, then any extra arguments, then the permission mode's flags.
    public var launchArgs: [String] {
        guard agent.isAgent else { return [] }
        let m = model?.trimmingCharacters(in: .whitespaces) ?? ""
        // ONR-86: managed delegation switches the agent's own subagent tool off (where its CLI can), so One Roof's door
        // and its cap are the only way helpers start.
        let args = (m.isEmpty ? [] : ["--model", m]) + PermissionMode.launchArgs(agentArgs, mode: permissionMode, agent: agent, flags: permissionFlags)
        return orchestration?.crew?.subagents.mode == .managed ? Delegation.withBuiltInOff(args, agent: agent) : args
    }

    /// A plain terminal's runtime id; herdr-era rows hold "term:<terminal_id>".
    public static let terminalPrefix = "term:"
    /// Id prefix of rows adopted from live sessions the store did not know. The herdr-era spelling is kept: saved rows use it.
    public static let adoptedPrefix = "herdr:"
    /// LAB-2443: roofd ids of sessions the iPhone started through roof-bridge (`bridge/roof_bridge.py`).
    public static let phonePrefix = "phone-"
    /// The Mac's name for a session the iPhone started: its label without the bridge's " (phone)", then " · iPhone".
    public static func phoneDisplayName(label: String?, agent: AgentKind) -> String {
        var name = (label ?? "").trimmingCharacters(in: .whitespaces)
        if name.hasSuffix(" (phone)") { name = String(name.dropLast(" (phone)".count)) }
        return (name.isEmpty ? agent.displayName : name) + " · iPhone"
    }

    public init(
        id: String = UUID().uuidString,
        name: String,
        agent: AgentKind = .claude,
        account: String? = nil,
        repoPath: String,
        workstream: String? = nil,
        objective: String = "",
        openingMessage: String = "",
        tags: [String] = [],
        notes: String = "",
        lifecycle: SessionStatus = .planned,
        runtimeId: String? = nil,
        createdAt: Date = Date(),
        launchedAt: Date? = nil,
        startInRepo: Bool = false,
        openingSent: Bool = false,
        agentArgs: [String] = [],
        model: String? = nil,
        hostedConnectionID: String? = nil,
        icon: String? = nil,
        color: String? = nil,
        pinned: Bool = false,
        ticket: String? = nil,
        ticketId: String? = nil,
        ticketTeam: String? = nil
    ) {
        self.id = id
        self.name = name
        self.agent = agent
        self.account = account
        self.repoPath = repoPath
        self.workstream = workstream
        self.objective = objective
        self.openingMessage = openingMessage
        self.tags = tags
        self.notes = notes
        self.lifecycle = lifecycle
        self.runtimeId = runtimeId
        self.createdAt = createdAt
        self.launchedAt = launchedAt
        self.startInRepo = startInRepo
        self.openingSent = openingSent
        self.agentArgs = agentArgs
        self.model = model
        self.hostedConnectionID = hostedConnectionID
        self.hostedLaunch = nil
        self.icon = icon
        self.color = color
        self.pinned = pinned
        self.ticket = ticket
        self.ticketId = ticketId
        self.ticketTeam = ticketTeam
    }

    enum CodingKeys: String, CodingKey {
        case id, name, agent, account, repoPath, workstream, objective, openingMessage, tags, notes, lifecycle,
             createdAt, launchedAt, startInRepo, openingSent, agentArgs, model, icon, color, pinned, ticket, ticketId, ticketTeam,
             moreTickets, reviewedTickets, pendingMessages, lastRepo, writtenFiles, parentSessionId,
             conversationId, conversationPath, archived, permissionMode, permissionFlags, hostedConnectionID, hostedLaunch, orchestration,
             fenceRole, workFolder, openCodeRun
        // Renamed in LAB-15 (herdr → runtime); the stored keys stay, so old rows load unchanged.
        case runtimeId = "herdrAgent", runtimeGroup = "herdrWorkspace"
    }

    // Decode older rows that lack the newer fields.
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        agent = try c.decode(AgentKind.self, forKey: .agent)
        account = try c.decodeIfPresent(String.self, forKey: .account)
        repoPath = try c.decode(String.self, forKey: .repoPath)
        workstream = try c.decodeIfPresent(String.self, forKey: .workstream)
        objective = try c.decodeIfPresent(String.self, forKey: .objective) ?? ""
        openingMessage = try c.decodeIfPresent(String.self, forKey: .openingMessage) ?? ""
        tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        lifecycle = try c.decodeIfPresent(SessionStatus.self, forKey: .lifecycle) ?? .planned
        runtimeId = try c.decodeIfPresent(String.self, forKey: .runtimeId)
        runtimeGroup = try c.decodeIfPresent(String.self, forKey: .runtimeGroup)
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        launchedAt = try c.decodeIfPresent(Date.self, forKey: .launchedAt)
        startInRepo = try c.decodeIfPresent(Bool.self, forKey: .startInRepo) ?? false
        openingSent = try c.decodeIfPresent(Bool.self, forKey: .openingSent) ?? false
        agentArgs = try c.decodeIfPresent([String].self, forKey: .agentArgs) ?? []
        model = try c.decodeIfPresent(String.self, forKey: .model)
        hostedConnectionID = try c.decodeIfPresent(String.self, forKey: .hostedConnectionID)
        hostedLaunch = try c.decodeIfPresent(HostedPreparedLaunch.self, forKey: .hostedLaunch)
        orchestration = try c.decodeIfPresent(SessionOrchestration.self, forKey: .orchestration)
        icon = try c.decodeIfPresent(String.self, forKey: .icon)
        color = try c.decodeIfPresent(String.self, forKey: .color)
        pinned = try c.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
        ticket = try c.decodeIfPresent(String.self, forKey: .ticket)
        ticketId = try c.decodeIfPresent(String.self, forKey: .ticketId)
        ticketTeam = try c.decodeIfPresent(String.self, forKey: .ticketTeam)
        moreTickets = try c.decodeIfPresent([SessionIssue].self, forKey: .moreTickets) ?? []
        reviewedTickets = try c.decodeIfPresent([String].self, forKey: .reviewedTickets) ?? []
        pendingMessages = try c.decodeIfPresent([String].self, forKey: .pendingMessages) ?? []
        lastRepo = try c.decodeIfPresent(String.self, forKey: .lastRepo)
        writtenFiles = try c.decodeIfPresent([String].self, forKey: .writtenFiles) ?? []
        parentSessionId = try c.decodeIfPresent(String.self, forKey: .parentSessionId)
        conversationId = try c.decodeIfPresent(String.self, forKey: .conversationId)
        conversationPath = try c.decodeIfPresent(String.self, forKey: .conversationPath)
        archived = try c.decodeIfPresent(Bool.self, forKey: .archived) ?? false
        permissionMode = try? c.decodeIfPresent(PermissionMode.self, forKey: .permissionMode)
        permissionFlags = try? c.decodeIfPresent([String].self, forKey: .permissionFlags)
        fenceRole = try? c.decodeIfPresent(AgentRole.self, forKey: .fenceRole)
        workFolder = try? c.decodeIfPresent(String.self, forKey: .workFolder)
        openCodeRun = try? c.decodeIfPresent(OpenCodeRun.self, forKey: .openCodeRun)
    }

    /// LAB-1516: the launch fields roofd owns when it starts a session (Scheduler, Loops). Saving a row keeps the newer
    /// launch: if `disk` was started later than `app` knows (or `app` never saw a start), `disk`'s launch fields win, so
    /// an app save made from a stale copy cannot erase "running as holder X". Everything else is the app's.
    public static func keepingNewerLaunch(app: Session, disk: Session?) -> Session {
        guard let disk, let d = disk.launchedAt, app.launchedAt.map({ d > $0 }) ?? true else { return app }
        var out = app
        out.copyLaunch(from: disk)
        return out
    }
    /// The fields a launch sets (and nothing else).
    public mutating func copyLaunch(from o: Session) {
        runtimeId = o.runtimeId
        runtimeGroup = o.runtimeGroup
        launchedAt = o.launchedAt
        openingSent = o.openingSent
        lifecycle = o.lifecycle
        if o.agent.isHosted { hostedConnectionID = o.hostedConnectionID; hostedLaunch = o.hostedLaunch; model = o.model }
    }

    /// A waiting message can go in now: the agent is at its prompt (not working, not on a permission question).
    public static func canDeliver(_ status: SessionStatus) -> Bool { status == .idle || status == .done }

    /// ONR-161 (live crew test 2026-12-17): roofd can report an Antigravity session as working while it sits at its
    /// prompt (a standby reviewer stayed "working" 25 min with no output), so its queued round never went out. An
    /// Antigravity session that is ready and has written nothing for `quietSeconds` counts as at its prompt.
    public static let quietSeconds: TimeInterval = 60
    public static func canDeliver(_ status: SessionStatus, agent: AgentKind, ready: Bool, lastOutput: Date?, now: Date = Date(),
                                  screen: String? = nil) -> Bool {
        if canDeliver(status) { return true }
        guard agent == .agy, status == .running, ready, let last = lastOutput else { return false }
        // Claude review 2026-12-17 #5: a long silent command (swift test) is also quiet; its screen still shows the
        // working line ("⣽ 3/5 steps · Running command…"), so a screen that shows one is never typed into.
        if let screen, agyBusy(screen) { return false }
        return now.timeIntervalSince(last) >= quietSeconds
    }

    /// Antigravity's working line: a braille spinner, "Running …", or "esc to cancel/interrupt" in its last lines.
    public static func agyBusy(_ screen: String) -> Bool {
        let tail = screen.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.suffix(8)
        return tail.contains { l in
            l.unicodeScalars.contains { (0x2801...0x28FF).contains($0.value) }
                || l.range(of: #"\bRunning\b|esc to (cancel|interrupt)"#, options: [.regularExpression, .caseInsensitive]) != nil
        }
    }

    /// Every issue this session works on, the first one first (LAB-474).
    public var allTickets: [SessionIssue] {
        (ticket.map { [SessionIssue(key: $0, id: ticketId, team: ticketTeam)] } ?? []) + moreTickets
    }

    public func hasTicket(_ key: String) -> Bool { allTickets.contains { $0.key.caseInsensitiveCompare(key) == .orderedSame } }

    /// The row chip: "LAB-1", or "LAB-1 +2" when the session carries more.
    public var ticketChip: String? { ticket.map { moreTickets.isEmpty ? $0 : "\($0) +\(moreTickets.count)" } }

    /// Split an arguments string on whitespace, keeping "quoted parts" together.
    public static func parseArgs(_ text: String) -> [String] {
        var out: [String] = [], cur = "", quote: Character? = nil
        for ch in text {
            if let q = quote {
                if ch == q { quote = nil } else { cur.append(ch) }
            } else if ch == "\"" || ch == "'" {
                quote = ch
            } else if ch.isWhitespace {
                if !cur.isEmpty { out.append(cur); cur = "" }
            } else {
                cur.append(ch)
            }
        }
        if !cur.isEmpty { out.append(cur) }
        return out
    }

    /// Folder the agent process starts in.
    public var launchDirectory: String {
        if let w = workFolder, !w.isEmpty { return w }   // ONR-108: a fenced companion's scratch folder
        return startInRepo ? repoPath : Workspace.projectsRoot
    }

    /// True when an opening message is waiting to be sent.
    public var openingPending: Bool {
        !openingSent && !openingMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// The runtime id One Roof uses for a session it launches.
    public static func runtimeName(for id: String) -> String {
        "roof-" + id.replacingOccurrences(of: "-", with: "").prefix(8).lowercased()
    }
}

/// One Linear issue a session works on (LAB-474): key (LAB-474), Linear id and team key for state moves.
public struct SessionIssue: Codable, Equatable, Hashable, Sendable {
    public var key: String
    public var id: String?
    public var team: String?
    public init(key: String, id: String?, team: String?) { self.key = key; self.id = id; self.team = team }
}

/// The fields the plan panel edits, as loaded and as typed (LAB-487, LAB-512). Saving writes only the fields the owner
/// changed since loading: the panel used to write every field back, so a rename made from the menu or popover while the
/// panel was open was undone by the panel's stale copy of the name.
public struct SessionEdits: Equatable, Sendable {
    public var name, workstream, objective, opening, notes: String
    public var args: [String]

    public init(name: String, workstream: String, objective: String, opening: String, notes: String, args: [String]) {
        self.name = name; self.workstream = workstream; self.objective = objective
        self.opening = opening; self.notes = notes; self.args = args
    }

    public init(_ s: Session) {
        self.init(name: s.name, workstream: s.workstream ?? "", objective: s.objective, opening: s.openingMessage,
                  notes: s.notes, args: s.agentArgs)
    }

    /// Write the fields that differ from `base` into `s`. Returns whether anything was written.
    @discardableResult
    public func apply(over base: SessionEdits, to s: inout Session) -> Bool {
        var wrote = false
        let n = name.trimmingCharacters(in: .whitespaces)
        if name != base.name, !n.isEmpty { s.name = n; wrote = true }
        if workstream != base.workstream {
            let w = workstream.trimmingCharacters(in: .whitespaces)
            // Codes are upper case except a version segment (LAB-519: "LAB-ONEROOF-v0.50").
            s.workstream = w.isEmpty ? nil : (Workspace.projectCode(name: w + " · x") ?? w.uppercased()); wrote = true
        }
        if objective != base.objective { s.objective = objective; wrote = true }
        if opening != base.opening { s.openingMessage = opening; wrote = true }
        if notes != base.notes { s.notes = notes; wrote = true }
        if args != base.args { s.agentArgs = args; wrote = true }
        return wrote
    }

    /// The session changed elsewhere: take its new values for every field the owner has not touched here.
    public func rebased(from base: SessionEdits, onto now: SessionEdits) -> SessionEdits {
        SessionEdits(name: name == base.name ? now.name : name,
                     workstream: workstream == base.workstream ? now.workstream : workstream,
                     objective: objective == base.objective ? now.objective : objective,
                     opening: opening == base.opening ? now.opening : opening,
                     notes: notes == base.notes ? now.notes : notes,
                     args: args == base.args ? now.args : args)
    }
}

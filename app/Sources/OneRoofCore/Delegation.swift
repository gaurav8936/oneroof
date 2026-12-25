import Foundation

// ONR-86 · Crew step B: managed delegation. When a session's Crew says subagents are "managed", the lead hands work
// to other agents through ONE door, `roof session delegate`, which:
//   - refuses an agent the Crew does not allow, and any helper past the cap (counted over the session's life);
//   - starts the agent headless on the task as a child session (it shows under the lead in Sessions);
//   - returns its id, so the lead waits for it (`roof session wait <id> --for-exit`) and reads its report (`capture`).
// The agent's own built-in subagent tool is switched off where its CLI allows it (Claude: --disallowedTools), so the
// cap is the only way helpers start; elsewhere the opening message says so and the Crew tab flags strays.

public enum Delegation {
    /// The headless command that runs `task` on `agent` (nil: that agent cannot be a subagent).
    /// ONR-131: OpenCode runs an open-weight model (`model` = "provider/model", default `OpenWeightModels.defaultSpec`)
    /// with `opencode run --dir <cwd>`, fenced to `cwd` (OpenCodeRun.swift); `openCode` says where OpenCode and the
    /// provider key are, `home` is the helper's private OpenCode home. Goose and Operators (Hermes) have no runner.
    public static func command(agent: AgentKind, model: String?, task: String, cwd: String? = nil,
                               openCode: OpenCodeSetup? = nil, home: String? = nil) -> [String]? {
        let m = model?.trimmingCharacters(in: .whitespaces).nilIfEmpty
        switch agent {
        // ONR-146 (2026-12-17): helpers build AND test in their own worktree. acceptEdits refused every shell command (a
        // Claude helper could not run swift test); auto runs them, its safety check still stops risky actions.
        case .claude: return ["claude", "-p", task, "--permission-mode", "auto"] + (m.map { ["--model", $0] } ?? [])
        case .codex: return ["codex", "exec", "--sandbox", "workspace-write"] + (m.map { ["-m", $0] } ?? []) + [task]
        case .kimi: return ["kimi", "--yolo"] + (m.map { ["-m", $0] } ?? []) + ["-p", task]
        case .gemini: return ["gemini", "--approval-mode", "auto_edit"] + (m.map { ["-m", $0] } ?? []) + ["-p", task]
        case .agy: return ["agy", "--mode", "auto"] + (m.map { ["--model", $0] } ?? []) + ["-p", task]   // ONR-146: as Claude
        case .opencode:
            let work = cwd ?? FileManager.default.currentDirectoryPath
            return try? OpenCodeLauncher.argv(role: .helper, model: m ?? OpenWeightModels.defaultSpec, setup: openCode ?? OpenCodeSetup(),
                                              workFolder: work, writable: [],
                                              home: home ?? OpenCodeLauncher.homeBase + "/helpers/unnamed", task: task).get()
        case .goose, .hermes, .shell: return nil
        }
    }

    /// ONR-131 · the private OpenCode home of one delegated helper (by its session id).
    public static func openCodeHome(helper id: String) -> String {
        OpenCodeLauncher.homeBase + "/helpers/" + id.replacingOccurrences(of: "[^A-Za-z0-9._-]+", with: "-", options: .regularExpression)
    }

    /// Why this helper may not start (nil: it may). `started`: helpers this session already started through the door.
    /// ONR-108: `fenced` = "No waiting: trust and fences" is on: a helper that cannot be fenced to its worktree is refused.
    public static func refusal(policy: SubagentPolicy?, agent: AgentKind, started: Int, fenced: Bool = false) -> String? {
        guard let p = policy, p.mode == .managed else {
            return "This session's subagents are not managed by One Roof (Subagents: Model): use your own helpers."
        }
        if let why = CrewSetup.unavailable(agent) { return why }   // ONR-131: Operators, terminals, Goose
        guard command(agent: agent, model: nil, task: "") != nil else { return "\(agent.displayName) cannot run as a subagent." }
        // Review R7: an empty list allows nobody (clearing every agent never widens permission).
        if p.allowed.isEmpty { return "No helper agents are allowed for this session." }
        if !p.allowed.contains(agent) {
            return "\(agent.displayName) is not one of this session's allowed helpers (\(p.allowed.map(\.displayName).joined(separator: ", ")))."
        }
        if fenced, let why = RoleProfile.helper(agent: agent).unavailable { return why }
        if started >= p.cap { return "This session may start at most \(p.cap) helper\(p.cap == 1 ? "" : "s"); \(started) already started." }
        return nil
    }

    /// The lead's own built-in subagent tool, switched off when delegation is managed (only Claude's CLI can).
    public static func builtInOff(_ agent: AgentKind) -> [String] {
        agent == .claude ? ["--disallowedTools", "Task", "Agent"] : []
    }

    /// Review R7 (Antigravity #3): the off switch added once and never spliced into the owner's own flags.
    static func withBuiltInOff(_ args: [String], agent: AgentKind) -> [String] {
        let off = builtInOff(agent)
        guard !off.isEmpty else { return args }
        if let i = args.firstIndex(where: { $0 == "--disallowedTools" || $0 == "--disallowed-tools" }) {
            // The owner already denies some tools: add Task and Agent to that same list.
            var out = args, j = i + 1
            while j < out.count, !out[j].hasPrefix("-") { j += 1 }
            let have = Set(out[(i + 1)..<j])
            out.insert(contentsOf: ["Task", "Agent"].filter { !have.contains($0) }, at: j)
            return out
        }
        return args + off
    }

    /// The stored session a runtime id (`ONEROOF_SESSION`, e.g. "roof-bac90163") belongs to.
    public static func session(runtime id: String, in sessions: [Session]) -> Session? {
        sessions.first { Session.runtimeName(for: $0.id) == id || $0.runtimeId == id || $0.id == id }
    }

    /// ONR-108: set in a lead's environment when "No waiting: trust and fences" was on at its launch; the delegate door
    /// then fences helpers and registers trust for their folder.
    public static let noWaitingEnv = "ONEROOF_NO_WAITING"

    /// Review R11 · what a failed `start` means for the helper's reserved slot.
    public enum AfterFailedStart: Equatable, Sendable {
        /// It is running after all (the reply was lost): confirm the slot.
        case started
        /// Certainly never started: give the slot back.
        case neverStarted
        /// Not known (the daemon may have spawned it): keep the slot; it stays counted, across restarts too.
        case unknown
    }

    /// `preSpawn`: the request never reached the daemon (not running) or was refused before any spawn (bad id).
    /// `listed`: the session ids the daemon listed after the failure (nil: the list failed too).
    /// `socketExists`: the helper's own socket is on disk (a holder that is still starting has one before it answers).
    public static func afterFailedStart(id: String, preSpawn: Bool, listed: [String]?, socketExists: Bool) -> AfterFailedStart {
        if listed?.contains(id) == true { return .started }
        if preSpawn { return .neverStarted }
        if listed != nil, !socketExists { return .neverStarted }
        return .unknown
    }

    /// The label a delegated helper gets (how the door counts them): "delegate-<agent>-<n>".
    public static func label(agent: AgentKind, n: Int) -> String { "delegate-\(agent.rawValue)-\(n)" }
    public static func isDelegated(label: String) -> Bool { label.hasPrefix("delegate-") }
    /// ONR-145: the agent a helper label names ("delegate-codex-2" → Codex), or nil.
    public static func agent(ofLabel label: String) -> AgentKind? {
        guard isDelegated(label: label) else { return nil }
        let parts = label.split(separator: "-")
        return parts.count >= 3 ? AgentKind(rawValue: String(parts[1])) : nil
    }
    /// ONR-145: the task's first non-empty line, at most 200 characters.
    public static func shortTask(_ task: String) -> String {
        let line = task.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty } ?? ""
        return line.count > 200 ? String(line.prefix(199)) + "…" : line
    }

    /// What the lead's opening message says when delegation is managed.
    public static func brief(_ p: SubagentPolicy) -> [String] {
        guard p.mode == .managed else { return [] }
        let allowed = p.allowed.isEmpty ? "none" : p.allowed.map(\.rawValue).joined(separator: ", ")
        var lines = [
            "Subagents (Manual, through One Roof): you may start at most \(p.cap) helper\(p.cap == 1 ? "" : "s"), from: \(allowed).",
            "- Start one only with: roof session delegate --agent <agent>[:model] [--cwd <worktree>] -- \"<the task, self-contained>\"",
            "- It prints the helper's id. Then: roof session wait <id> --for-exit; roof session capture <id> to read its report.",
            "- Give each helper its own worktree when it edits files; merge its diff yourself. Your built-in subagent tool is off for this session.",
        ]
        // ONR-131: an open-weight helper runs on OpenCode; its model is "provider/model".
        if p.allowed.contains(.opencode), let m = p.model(for: .opencode) {
            lines.append("- Open-weight helper: --agent opencode (\(OpenWeightModels.label(m)), the default) or opencode:<provider/model>, e.g. opencode:\(m). It may write only in its --cwd.")
        }
        return lines
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

// MARK: - One Roof review R7 · the lifetime cap, kept on disk

/// Every helper a lead ever started through the door, one file per lead session, changed only under an exclusive file
/// lock: two requests at once cannot both take the last slot, closing a helper never frees its slot, and a roofd or
/// app restart keeps the count. A start that fails gives its slot back.
public struct DelegationLedger: Sendable {
    public let dir: String
    /// Review R8: fixed, never from the environment (a lead could point it at an empty folder and reset its cap).
    public static var defaultDir: String { NSHomeDirectory() + "/Library/Application Support/One Roof/delegations" }
    public init(dir: String = DelegationLedger.defaultDir) { self.dir = dir }

    public struct Entry: Codable, Equatable, Sendable {
        public var n: Int
        public var agent: AgentKind
        public var runtime: String?
        public var at: Date
        /// The session id the helper was to get (set at reservation, before the launch).
        public var intended: String?
        /// ONR-145: what the lead asked it to do (first line, cut to 200 characters) and the model, for its row.
        public var task: String? = nil
        public var model: String? = nil
        /// The helper's session id: confirmed, else the one it was to get.
        public var helperId: String? { runtime ?? intended }
    }

    private func path(_ lead: String) -> String { dir + "/" + lead.replacingOccurrences(of: "/", with: "_") + ".json" }

    public func entries(lead: String) -> [Entry] { (try? read(lead)) ?? [] }

    public struct Unreadable: Error, CustomStringConvertible {
        public let description = "This session's helper record cannot be read, so no helper may start (it is kept as it is)."
    }

    /// Review R8: only a ledger that does not exist is empty; one that exists but cannot be read or decoded refuses.
    func read(_ lead: String) throws -> [Entry] {
        let p = path(lead)
        guard FileManager.default.fileExists(atPath: p) else { return [] }
        guard let d = FileManager.default.contents(atPath: p) else { throw Unreadable() }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        guard let list = try? dec.decode([Entry].self, from: d) else { throw Unreadable() }
        return list
    }

    /// Runs `body` with the lead's entries under an exclusive lock and writes what it returns.
    private func locked<T>(_ lead: String, _ body: (inout [Entry]) throws -> T) throws -> T {
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let lockPath = path(lead) + ".lock"
        let fd = open(lockPath, O_CREAT | O_RDWR, 0o600)
        guard fd >= 0 else { throw CocoaError(.fileWriteUnknown) }
        defer { flock(fd, LOCK_UN); close(fd) }
        guard flock(fd, LOCK_EX) == 0 else { throw CocoaError(.fileLocking) }
        var list = try read(lead)
        let out = try body(&list)
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        try enc.encode(list).write(to: URL(fileURLWithPath: path(lead)), options: .atomic)
        return out
    }

    /// Takes the next slot (or says why not): the refusal checks run against the count under the lock.
    /// `runtime(n)`: the session id the helper will get, recorded with the reservation (review R8: an uncertain launch
    /// is checked against it before the slot is ever given back). `fenced` (ONR-108): "No waiting" is on.
    public func reserve(lead: String, agent: AgentKind, policy: SubagentPolicy?, fenced: Bool = false, now: Date = Date(),
                        runtime: ((Int) -> String)? = nil, task: String? = nil, model: String? = nil) throws -> Result<Int, DelegationRefusal> {
        try locked(lead) { list in
            // ONR-108: with "No waiting" on, an agent with no helper fence (Kimi) is refused too.
            if let why = Delegation.refusal(policy: policy, agent: agent, started: list.count, fenced: fenced) { return .failure(DelegationRefusal(why)) }
            let n = (list.map(\.n).max() ?? 0) + 1
            list.append(Entry(n: n, agent: agent, runtime: nil, at: now, intended: runtime?(n),
                              task: task.map(Delegation.shortTask), model: model))
            return .success(n)
        }
    }

    public func intended(lead: String, n: Int) -> String? { entries(lead: lead).first { $0.n == n }?.intended }

    public func confirm(lead: String, n: Int, runtime: String) throws {
        try locked(lead) { list in if let i = list.firstIndex(where: { $0.n == n }) { list[i].runtime = runtime } }
    }

    /// A start that failed gives its slot back.
    public func release(lead: String, n: Int) throws {
        try locked(lead) { list in list.removeAll { $0.n == n && $0.runtime == nil } }
    }
}

public struct DelegationRefusal: Error, Equatable, CustomStringConvertible {
    public let description: String
    public init(_ d: String) { description = d }
}

public extension Delegation {
    /// `--agent` as given: "codex" or "codex:gpt-6" (an empty name, a bare ":" or ":codex" is a usage error).
    static func parseAgent(_ spec: String) -> (agent: AgentKind, model: String?)? {
        let parts = spec.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        guard let name = parts.first?.trimmingCharacters(in: .whitespaces), !name.isEmpty,
              let agent = AgentKind.allCases.first(where: { $0.rawValue == name.lowercased() }) else { return nil }
        let model = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : nil
        if parts.count > 1, model?.isEmpty != false { return nil }
        return (agent, model)
    }

    /// A helper works inside the workspace (rule zero: agents run only under ~/Projects).
    static func allowedFolder(_ cwd: String, workspace: String = Workspace.projectsRoot) -> Bool {
        resolvedFolder(cwd, workspace: workspace) != nil
    }

    /// Review R8: the real folder a helper will run in (relative paths from here, every link followed), when it exists and
    /// is inside the workspace's real folder; nil otherwise. The helper is given this path, not the one asked for.
    static func resolvedFolder(_ cwd: String, workspace: String = Workspace.projectsRoot,
                               base: String = FileManager.default.currentDirectoryPath) -> String? {
        let e = Workspace.expand(cwd)
        let abs = e.hasPrefix("/") ? e : (base as NSString).appendingPathComponent(e)
        let c = URL(fileURLWithPath: abs).standardizedFileURL.resolvingSymlinksInPath().path
        let w = URL(fileURLWithPath: Workspace.expand(workspace)).standardizedFileURL.resolvingSymlinksInPath().path
        var dir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: c, isDirectory: &dir), dir.boolValue, c == w || c.hasPrefix(w + "/") else { return nil }
        return c
    }
}

import Foundation

/// LAB-2921 · bring the agents back after the Mac restarts. roofd's holders die with the machine and nothing re-spawns
/// them (measured, docs/architecture/20261209_01_r0-osc-status-and-reboot-spikes.md §3), but the app keeps every row
/// with its agent, seat, folder, arguments, permission mode and conversation id.
///
/// How it knows what was running: the app keeps `LiveSnapshot` (the session ids roofd had live, stamped with the
/// machine's boot time) up to date while it runs. On launch, a snapshot from an earlier boot names exactly the sessions
/// the restart cut off; a session closed on purpose before the restart was not in it, so it never comes back by
/// mistake. The owner ticks which ones come back (never automatic), and each is offered once: the snapshot is rewritten
/// for the new boot as soon as the sheet is answered.
///
/// Safety, after Rex's resume rules: never resumed twice; a Full-permission session (or one whose arguments skip
/// permissions) comes back in Manual unless the owner ticks "keep Full" on that row.
public enum RebootResume {
    /// The ids roofd had live, and the boot they belong to.
    public struct LiveSnapshot: Codable, Equatable, Sendable {
        public var bootTime: Double
        public var ids: [String]
        public init(bootTime: Double, ids: [String]) { self.bootTime = bootTime; self.ids = ids.sorted() }
    }

    /// How one session comes back.
    public enum How: Equatable, Sendable {
        case claude(conversation: String)   // claude … --resume <id>
        case codex(conversation: String)    // codex resume <id> …
        case fresh                          // the agent, started again in the same folder (no conversation to resume)
    }

    public struct Candidate: Identifiable, Equatable, Sendable {
        public let id: String
        public let name: String
        public let agent: AgentKind
        public let account: String?
        public let repo: String
        public let how: How
        /// It ran in Full, or its own arguments skip permissions: it comes back in Manual unless the owner keeps Full.
        public let wasFull: Bool
        public let lastActive: Date?

        /// One plain line for the sheet.
        public var detail: String {
            switch how {
            case .claude, .codex: return "Continues the same conversation"
            case .fresh: return "Starts \(agent.displayName) again in the same folder (no conversation to continue)"
            }
        }
    }

    // MARK: Boot time

    /// When this Mac last booted (seconds since 1970), from `kern.boottime`.
    public static func bootTime() -> Double {
        var tv = timeval()
        var size = MemoryLayout<timeval>.size
        var mib: [Int32] = [CTL_KERN, KERN_BOOTTIME]
        guard sysctl(&mib, 2, &tv, &size, nil, 0) == 0 else { return 0 }
        return Double(tv.tv_sec) + Double(tv.tv_usec) / 1_000_000
    }

    // MARK: Snapshot file

    public static func load(_ url: URL) -> LiveSnapshot? {
        guard let d = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(LiveSnapshot.self, from: d)
    }

    public static func save(_ s: LiveSnapshot, to url: URL) {
        guard let d = try? JSONEncoder().encode(s) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? d.write(to: url, options: .atomic)
    }

    /// The sessions a restart cut off: in a snapshot from an earlier boot, still saved, not archived, not running now,
    /// and agents (a plain terminal comes back with ⇧⌘T as before). Same boot = nothing (roofd restarts keep sessions).
    public static func candidates(snapshot: LiveSnapshot?, bootTime: Double, sessions: [Session], liveIds: Set<String>,
                                  lastActive: [String: Date] = [:], codexConversation: (Session) -> String? = { _ in nil })
        -> [Candidate] {
        guard let snap = snapshot, abs(snap.bootTime - bootTime) > 1 else { return [] }
        let was = Set(snap.ids)
        return sessions.compactMap { s in
            guard let rid = s.runtimeId, was.contains(rid), !liveIds.contains(rid), !s.archived, s.agent.isAgent,
                  s.lifecycle != .doNotUse else { return nil }
            let how: How
            switch s.agent {
            case .claude: how = s.conversationId.map { .claude(conversation: $0) } ?? .fresh
            case .codex: how = codexConversation(s).map { .codex(conversation: $0) } ?? .fresh
            default: how = .fresh
            }
            return Candidate(id: s.id, name: s.name, agent: s.agent, account: s.account, repo: s.lastRepo ?? s.repoPath,
                             how: how, wasFull: wasFull(s), lastActive: lastActive[s.id])
        }
        .sorted { ($0.lastActive ?? .distantPast) > ($1.lastActive ?? .distantPast) }
    }

    /// Full mode, or arguments that skip permissions.
    public static func wasFull(_ s: Session) -> Bool {
        if s.permissionMode == .full { return true }
        let full = PermissionMode.full.args(for: s.agent)
        let explicit = PermissionMode.detect(s.agentArgs + (s.permissionFlags ?? []), agent: s.agent)
        return explicit == .full || (!full.isEmpty && s.agentArgs.contains { a in full.contains { a == $0 || a.hasPrefix($0 + "=") } })
    }

    /// The session as it is launched again: the conversation to continue, and Manual instead of Full unless kept.
    /// Never an opening message (it was already sent), never a conversation choice it was first started with.
    public static func resumed(_ s: Session, how: How, keepFull: Bool) -> Session {
        var r = s
        if !keepFull, wasFull(s) {
            let drop = PermissionMode.modeFlags(for: s.agent)
            var args: [String] = [], skip = false
            for a in s.agentArgs {
                if skip { skip = false; continue }
                if drop.contains(a) {
                    // A mode flag that takes a value (`--permission-mode x`, `--approval-mode y`, `--mode z`, `-s x`).
                    if ["--permission-mode", "--approval-mode", "--mode", "-a", "--ask-for-approval", "-s", "--sandbox"].contains(a) { skip = true }
                    continue
                }
                if drop.contains(where: { a.hasPrefix($0 + "=") }) { continue }
                args.append(a)
            }
            r.agentArgs = args
            r.permissionMode = .manual
            r.permissionFlags = nil
        }
        switch how {
        case .claude(let id):
            r.agentArgs = ClaudeResume.args(r.agentArgs, sessionId: id)
        case .codex(let id):
            r.agentArgs = ["resume", id] + r.agentArgs.filter { $0 != "resume" }
        case .fresh:
            break
        }
        r.openingMessage = ""
        return r
    }

    // MARK: Codex conversation

    /// The Codex conversation a session had: the newest `rollout-*.jsonl` under a Codex home (`~/.codex`, `~/.codex-N`)
    /// whose first line (`session_meta`) names the session's folder and starts within 10 minutes after its launch.
    public static func codexConversation(cwd: String, launchedAt: Date, homes: [String]) -> String? {
        let fm = FileManager.default
        var best: (Date, String)?
        let days = Set([launchedAt, launchedAt.addingTimeInterval(600)].map { d -> String in
            let c = Calendar(identifier: .gregorian).dateComponents(in: .current, from: d)
            return String(format: "%04d/%02d/%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
        })
        for home in homes {
            for day in days {
                let dir = (home as NSString).appendingPathComponent("sessions/" + day)
                guard let files = try? fm.contentsOfDirectory(atPath: dir) else { continue }
                for f in files where f.hasPrefix("rollout-") && f.hasSuffix(".jsonl") {
                    let path = (dir as NSString).appendingPathComponent(f)
                    guard let meta = firstLine(path), let (id, at, folder) = parseCodexMeta(meta),
                          folder == cwd, at >= launchedAt.addingTimeInterval(-5), at <= launchedAt.addingTimeInterval(600)
                    else { continue }
                    if best == nil || at > best!.0 { best = (at, id) }
                }
            }
        }
        return best?.1
    }

    /// `{"type":"session_meta","payload":{"id":…,"timestamp":…,"cwd":…}}` → (id, start, folder).
    public static func parseCodexMeta(_ line: String) -> (String, Date, String)? {
        guard let d = line.data(using: .utf8), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              j["type"] as? String == "session_meta", let p = j["payload"] as? [String: Any],
              let id = (p["id"] as? String) ?? (p["session_id"] as? String), let ts = p["timestamp"] as? String,
              let cwd = p["cwd"] as? String else { return nil }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        guard let at = f.date(from: ts) ?? ISO8601DateFormatter().date(from: ts) else { return nil }
        return (id, at, cwd)
    }

    private static func firstLine(_ path: String) -> String? {
        guard let h = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? h.close() }
        let d = h.readData(ofLength: 16_384)
        guard let s = String(data: d, encoding: .utf8) else { return nil }
        return s.split(separator: "\n", maxSplits: 1).first.map(String.init)
    }

    /// Every Codex home on this Mac: `~/.codex` and the seats' `~/.codex-N`.
    public static func codexHomes(home: String = NSHomeDirectory()) -> [String] {
        let fm = FileManager.default
        let names = (try? fm.contentsOfDirectory(atPath: home)) ?? []
        return names.filter { $0 == ".codex" || $0.hasPrefix(".codex-") }.map { (home as NSString).appendingPathComponent($0) }
    }
}

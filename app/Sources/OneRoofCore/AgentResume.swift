import Foundation

// ONR-80 (owner 2026-12-16) · "Resume for EVERY agent": an older session of any agent can be continued, not only
// Claude's. Each CLI keeps its own record of a conversation; One Roof finds the one a session started (same folder,
// begun within 10 minutes after the session launched, the closest to the launch) and starts the CLI on it:
//   Claude       ~/.claude[-N]/projects/<folder, mangled>/<id>.jsonl          claude … --resume <id>
//   Codex        ~/.codex[-N]/sessions/YYYY/MM/DD/rollout-*.jsonl (cwd, id)   codex resume <id> …
//   Kimi         ~/.kimi-code[-N]/session_index.jsonl (workDir, sessionDir)   kimi --session <id> …
//   Antigravity  ~/.gemini/antigravity-cli/conversations/<id>.db               agy --conversation <id> …
//   Gemini       no ids on the command line: the folder's latest session      gemini --resume latest …
// Hosted OpenCode / Goose sessions start fresh (each launch prepares its own private home).

public enum AgentResume {
    /// A conversation the CLI recorded: its id, the folder it ran in (nil when the record does not say), when it began.
    public struct Record: Equatable, Sendable {
        public var id: String
        public var folder: String?
        public var started: Date
        public init(id: String, folder: String?, started: Date) { self.id = id; self.folder = folder; self.started = started }
    }

    /// The window after a launch in which the session's own conversation begins.
    public static let window: TimeInterval = 600

    /// The record a session launched at `launchedAt` in `folder` started: same folder (when the record names one),
    /// begun from 5 s before to 10 min after the launch, the closest to it.
    public static func match(_ records: [Record], folder: String, launchedAt: Date) -> String? {
        let f = (folder as NSString).standardizingPath
        return records
            .filter { r in
                (r.folder.map { ($0 as NSString).standardizingPath == f } ?? true)
                    && r.started >= launchedAt.addingTimeInterval(-5) && r.started <= launchedAt.addingTimeInterval(window)
            }
            .min { abs($0.started.timeIntervalSince(launchedAt)) < abs($1.started.timeIntervalSince(launchedAt)) }?.id
    }

    /// The arguments that continue conversation `id` (Gemini: its folder's latest), added in front of the session's own.
    public static func args(_ agent: AgentKind, id: String?, existing: [String]) -> [String]? {
        switch agent {
        case .claude: return id.map { ClaudeResume.args(existing, sessionId: $0) }
        case .codex: return id.map { ["resume", $0] + dropCodexResume(existing) }
        case .kimi: return id.map { ["--session", $0] + strip(existing, ["--session", "-S", "--continue", "-c"]) }
        case .agy: return id.map { ["--conversation", $0] + strip(existing, ["--conversation", "--continue", "-c"]) }
        case .gemini: return ["--resume", "latest"] + strip(existing, ["--resume", "-r"])
        default: return nil
        }
    }

    /// Why an agent's older session can't be continued (nil when it can).
    public static func unsupportedReason(_ agent: AgentKind) -> String? {
        switch agent {
        case .claude, .codex, .kimi, .agy, .gemini: return nil
        case .opencode, .goose: return "\(agent.displayName) hosted sessions start fresh: each launch prepares its own private home. Start a new session in the same folder."
        default: return "\(agent.displayName) has no resume One Roof can drive."
        }
    }

    /// Review R1 #5: an earlier `resume <id>` goes as a pair, never leaving the old id behind.
    private static func dropCodexResume(_ a: [String]) -> [String] {
        var out: [String] = [], i = 0
        while i < a.count {
            if a[i] == "resume" { i += (i + 1 < a.count && !a[i + 1].hasPrefix("-")) ? 2 : 1; continue }
            out.append(a[i]); i += 1
        }
        return out
    }

    private static func strip(_ a: [String], _ flags: [String]) -> [String] {
        var out: [String] = [], skip = false
        for x in a {
            if skip { skip = false; continue }
            if flags.contains(x) { skip = !["--continue", "-c"].contains(x); continue }
            out.append(x)
        }
        return out
    }

    // MARK: Reading each CLI's records (files only, never the CLI)

    private static func created(_ path: String) -> Date? {
        let a = try? FileManager.default.attributesOfItem(atPath: path)
        return (a?[.creationDate] as? Date) ?? (a?[.modificationDate] as? Date)
    }

    /// Claude: the transcripts in each Claude home's project folder for `folder` (file name = conversation id).
    public static func claudeRecords(folder: String, homes: [String]) -> [Record] {
        let fm = FileManager.default
        return homes.flatMap { home -> [Record] in
            let dir = home + "/projects/" + Workspace.mangle(folder)
            let files = (try? fm.contentsOfDirectory(atPath: dir)) ?? []
            return files.filter { $0.hasSuffix(".jsonl") }.compactMap { f in
                created(dir + "/" + f).map { Record(id: String(f.dropLast(6)), folder: folder, started: $0) }
            }
        }
    }

    /// Every Claude home: `~/.claude` and the seats' `~/.claude-N`.
    public static func claudeHomes(home: String = NSHomeDirectory()) -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: home)) ?? []
        return names.filter { $0 == ".claude" || ($0.hasPrefix(".claude-") && Int($0.dropFirst(8)) != nil) }
            .map { home + "/" + $0 }
    }

    /// Kimi: `session_index.jsonl` (`sessionId`, `sessionDir`, `workDir`); the session folder's creation is its start.
    public static func kimiRecords(index: String) -> [Record] {
        guard let text = try? String(contentsOfFile: index, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").compactMap { line in
            guard let d = line.data(using: .utf8), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                  let id = j["sessionId"] as? String, let dir = j["sessionDir"] as? String, let at = created(dir) else { return nil }
            return Record(id: id, folder: j["workDir"] as? String, started: at)
        }
    }

    /// Every Kimi home: `~/.kimi-code` and the seats' `~/.kimi-code-N`.
    public static func kimiHomes(home: String = NSHomeDirectory()) -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: home)) ?? []
        return names.filter { $0 == ".kimi-code" || ($0.hasPrefix(".kimi-code-") && Int($0.dropFirst(11)) != nil) }
            .map { home + "/" + $0 }
    }

    /// Antigravity: one `<id>.db` per conversation (the folder is not recorded, so time decides).
    public static func agyRecords(home: String = NSHomeDirectory()) -> [Record] {
        let dir = home + "/.gemini/antigravity-cli/conversations"
        let files = (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []
        return files.filter { $0.hasSuffix(".db") }.compactMap { f in
            created(dir + "/" + f).map { Record(id: String(f.dropLast(3)), folder: nil, started: $0) }
        }
    }

    /// Codex: the rollouts of one Codex home on the days around `around` (first line `session_meta`: id, cwd, start).
    public static func codexRecords(home: String, around: Date) -> [Record] {
        let fm = FileManager.default
        let days = Set([around.addingTimeInterval(-86_400), around, around.addingTimeInterval(86_400)].map { d -> String in
            let c = Calendar(identifier: .gregorian).dateComponents(in: .current, from: d)
            return String(format: "%04d/%02d/%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
        })
        return days.flatMap { day -> [Record] in
            let dir = home + "/sessions/" + day
            let files = (try? fm.contentsOfDirectory(atPath: dir)) ?? []
            return files.filter { $0.hasPrefix("rollout-") && $0.hasSuffix(".jsonl") }.compactMap { f in
                // Review R2 #1: the first line can be ~30 KB (instructions inline): read up to its newline (1 MB cap).
                guard let line = firstLine(dir + "/" + f) else { return nil }
                return RebootResume.parseCodexMeta(line).map { Record(id: $0.0, folder: $0.2, started: $0.1) }
            }
        }
    }

    /// A file's first line, read in chunks up to its newline (at most `cap` bytes).
    static func firstLine(_ path: String, cap: Int = 1 << 20) -> String? {
        guard let h = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? h.close() }
        var data = Data()
        while data.count < cap {
            let chunk = h.readData(ofLength: 65_536)
            if chunk.isEmpty { break }
            if let nl = chunk.firstIndex(of: 0x0a) { data.append(chunk[chunk.startIndex..<nl]); return String(decoding: data, as: UTF8.self) }
            data.append(chunk)
        }
        return data.isEmpty ? nil : String(decoding: data, as: UTF8.self)
    }

    /// Another One Roof session of the same agent: where and when it launched.
    public struct Launch: Equatable, Sendable {
        public var folder: String
        public var at: Date
        public init(folder: String, at: Date) { self.folder = folder; self.at = at }
    }

    /// Review R1 #2/#4: the conversation for this launch — the closest record in the window that no other One Roof session
    /// of the agent is closer to (same folder; any folder when the record names none). Antigravity's records name no
    /// folder, so its window is 2 minutes. Nil when nothing is clearly this session's.
    public static func pick(_ records: [Record], folder: String, launchedAt: Date, others: [Launch],
                            window: TimeInterval = AgentResume.window) -> String? {
        let f = (folder as NSString).standardizingPath
        let sameFolder = { (x: String?) in x.map { ($0 as NSString).standardizingPath == f } ?? true }
        let candidates = records
            .filter { sameFolder($0.folder) && $0.started >= launchedAt.addingTimeInterval(-5) && $0.started <= launchedAt.addingTimeInterval(window) }
            .sorted { abs($0.started.timeIntervalSince(launchedAt)) < abs($1.started.timeIntervalSince(launchedAt)) }
        // Review R2 #3 + R3 #2: first drop every record another launch is as close to (a tie is not ownership), then
        // refuse when the two closest left are equally close — the same answer whatever order the records come in.
        let mineOnly = candidates.filter { r in
            let mine = abs(r.started.timeIntervalSince(launchedAt))
            return !others.contains { o in
                (r.folder == nil || (o.folder as NSString).standardizingPath == f) && abs(r.started.timeIntervalSince(o.at)) <= mine
            }
        }
        guard let first = mineOnly.first else { return nil }
        if mineOnly.count > 1, abs(mineOnly[1].started.timeIntervalSince(launchedAt)) == abs(first.started.timeIntervalSince(launchedAt)) {
            return nil
        }
        return first.id
    }

    /// One Roof review R3 #3 · Gemini resumes only "latest": refuse when Gemini's own records (any project of this
    /// account) hold a conversation started after this session's window, which "latest" would open instead.
    /// Review R6 #1 · Gemini's own project folder for `folder` (its `projects.json` maps folders to project names).
    public static func geminiChats(folder: String, number: Int, home: String = NSHomeDirectory()) -> String? {
        let g = AgentAccounts.folder(.gemini, number, home: home) + "/.gemini"
        guard let d = FileManager.default.contents(atPath: g + "/projects.json"),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let projects = j["projects"] as? [String: String] else { return nil }
        let f = (folder as NSString).standardizingPath
        guard let name = projects.first(where: { ($0.key as NSString).standardizingPath == f })?.value else { return nil }
        return g + "/tmp/" + name + "/chats"
    }

    /// Review R4/R5/R6: "latest" is this session's only on a positive match IN ITS OWN PROJECT: exactly one chat there
    /// begun since the launch, inside its window (so it is that project's latest). No project, no chat, a sole later
    /// chat, or two chats: refuse. Chats of other projects neither allow nor block it.
    public static func geminiNewerConversation(after launchedAt: Date, number: Int, folder: String, home: String = NSHomeDirectory()) -> Bool {
        guard let chats = geminiChats(folder: folder, number: number, home: home) else { return true }
        let fm = FileManager.default
        var since: [Date] = []
        for f in (try? fm.contentsOfDirectory(atPath: chats)) ?? [] {
            let a = try? fm.attributesOfItem(atPath: chats + "/" + f)
            if let d = (a?[.creationDate] as? Date) ?? (a?[.modificationDate] as? Date), d >= launchedAt.addingTimeInterval(-5) { since.append(d) }
        }
        guard since.count == 1, let only = since.first, only <= launchedAt.addingTimeInterval(window) else { return true }
        return false
    }

    /// The conversation `agent` started for a session launched at `launchedAt` in `folder`, on account `number` (review
    /// R1 #3: only that account's home, the one LaunchPlan starts it in). `others`: the agent's other One Roof sessions.
    public static func find(_ agent: AgentKind, folder: String, launchedAt: Date, number: Int = 1, others: [Launch] = [],
                            home: String = NSHomeDirectory()) -> String? {
        let account = AgentAccounts.folder(agent, number, home: home)
        switch agent {
        case .claude:
            return pick(claudeRecords(folder: folder, homes: [account]), folder: folder, launchedAt: launchedAt, others: others)
        case .codex:
            return pick(codexRecords(home: account, around: launchedAt), folder: folder, launchedAt: launchedAt, others: others)
        case .kimi:
            return pick(kimiRecords(index: account + "/session_index.jsonl"), folder: folder, launchedAt: launchedAt, others: others)
        case .agy:
            return pick(agyRecords(home: home), folder: folder, launchedAt: launchedAt, others: others, window: 120)
        default:
            return nil
        }
    }
}

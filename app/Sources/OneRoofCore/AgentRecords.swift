import Foundation

// LAB-2361 · Agents v0: the performance record of every agent and model on our own work. One work record per agent
// session (Claude Code and Codex transcripts, every account folder), joined to its tickets, with the kind of task,
// tokens per model, time, owner turns and whether the work finished and was accepted. The Agents place shows the
// matrix kind × agent and model, every number with its sample size.
// Strategy: labs/oneroof/docs/strategy/20261202_02_agents-performance-record.md. v0 keeps records in a JSON cache
// (re-read only for transcript files that changed); the append-only SQLite store comes with live collection (v1).

/// The 11 kinds of task (strategy § 5).
public enum TaskKind: String, Codable, CaseIterable, Sendable {
    case build, fix, change, test, review, research, write, design, data, ops, plan

    public var title: String {
        switch self {
        case .data: return "Data and ML"
        default: return rawValue.prefix(1).uppercased() + rawValue.dropFirst()
        }
    }

    /// v0: a deterministic guess from the Linear Type label and the first ask. The model classifier with one-click
    /// correction is LAB-2386.
    public static func guess(ask: String, linearType: String? = nil) -> TaskKind {
        switch linearType?.lowercased() {
        case "bug": return .fix
        case "spike": return .research
        case "decision": return .plan
        default: break
        }
        let a = " " + ask.lowercased() + " "
        let rules: [(TaskKind, [String])] = [
            (.review, [" review", "second opinion", " verify", " audit", "check the diff", " qa "]),
            (.fix, [" fix", " bug", " crash", " broken", " regression", " error", "not working", "doesn't work", " failing"]),
            (.ops, [" deploy", " ship", " release", " ci ", " pipeline", " cluster", " dns", "kargo", "argo", "woodpecker", " push "]),
            (.test, [" test", " eval", " flaky"]),
            (.data, [" dataset", " training", " fine-tune", " model weights", " gpu", " mlflow", " pandas", " sql "]),
            (.design, [" design", " mockup", " ui ", " layout", " screen", " visual", " colour", " color", " icon"]),
            (.write, [" blog", " doc ", " docs", " handoff", " write up", " write-up", " strategy", " readme", " copy", " post "]),
            (.research, [" research", " compare", " price", " look up", " find out", " what is", " which "]),
            (.plan, [" plan", " triage", " break down", " estimate", " roadmap", " where are we"]),
            (.change, [" refactor", " migrate", " rename", " upgrade", " move ", " clean up", " cleanup"]),
        ]
        for (k, words) in rules where words.contains(where: { a.contains($0) }) { return k }
        return .build
    }
}

/// One piece of work by one agent and model: one transcript session.
public struct WorkRecord: Codable, Identifiable, Equatable, Sendable {
    public var id: String              // "<agent>:<session id>"
    public var agent: String           // claude · codex
    public var account: String         // the account folder (".claude-2", ".codex-account1")
    /// The model that did most of the output tokens.
    public var model: String
    public var start: Date
    public var end: Date
    /// Minutes with activity: gaps over 5 minutes do not count.
    public var activeMinutes: Double
    public var cwd: String
    /// The first owner ask, shortened.
    public var ask: String
    /// Ticket keys named in the asks and replies (LAB-2364), first one first.
    public var tickets: [String]
    public var ownerTurns: Int
    public var toolCalls: Int
    /// Tokens per model: input (fresh), cache read, cache write, output.
    public var tokens: [String: TokenCount]
    /// The last thing in the transcript was the agent's own answer (not a pending tool call or an unanswered ask).
    public var endedOnAnswer: Bool
    public var kind: TaskKind

    public var totalTokens: Int { tokens.values.reduce(0) { $0 + $1.total } }
    public var repo: String { Workspace.repoLabel(for: cwd) }
}

public struct TokenCount: Codable, Equatable, Sendable {
    public var input = 0, cacheRead = 0, cacheWrite = 0, output = 0
    public var total: Int { input + cacheRead + cacheWrite + output }
    public init(input: Int = 0, cacheRead: Int = 0, cacheWrite: Int = 0, output: Int = 0) {
        self.input = input; self.cacheRead = cacheRead; self.cacheWrite = cacheWrite; self.output = output
    }
    static func + (a: TokenCount, b: TokenCount) -> TokenCount {
        TokenCount(input: a.input + b.input, cacheRead: a.cacheRead + b.cacheRead, cacheWrite: a.cacheWrite + b.cacheWrite, output: a.output + b.output)
    }
}

/// Reads one transcript file into a work record. Unknown lines are skipped; a file with no owner ask is not work.
public enum TranscriptReader {
    /// A tracker key: 2–5 capitals, a dash, 1–5 digits (LAB-2364), minus standards that look like one.
    static let ticketPattern = try! NSRegularExpression(pattern: #"\b(?!(?:ISO|UTF|SHA|RFC|CVE|GPT|MD|TLS|SSL|HTTP|ES|PEP)-)[A-Z]{2,5}-\d{1,5}\b"#)
    static let iso: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f }()
    static let isoPlain = ISO8601DateFormatter()

    static func date(_ any: Any?) -> Date? {
        guard let s = any as? String else { return nil }
        return iso.date(from: s) ?? isoPlain.date(from: s)
    }

    public static func tickets(in text: String) -> [String] {
        let ns = text as NSString
        return ticketPattern.matches(in: text, range: NSRange(location: 0, length: ns.length))
            .map { ns.substring(with: $0.range) }
            .reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    /// Text of an owner message, skipping tool results and the harness's own notes.
    static func ownerText(_ content: Any?) -> String? {
        if let s = content as? String { return isHarness(s) ? nil : s }
        guard let parts = content as? [[String: Any]] else { return nil }
        if parts.contains(where: { $0["type"] as? String == "tool_result" }) { return nil }
        let text = parts.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }.joined(separator: "\n")
        return text.isEmpty || isHarness(text) ? nil : text
    }

    static func isHarness(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.hasPrefix("<system-reminder>") || t.hasPrefix("<command-") || t.hasPrefix("<local-command") || t.hasPrefix("Caveat:")
            || t.hasPrefix("<task-notification>") || t.hasPrefix("[Request interrupted")
    }

    static func active(_ times: [Date]) -> Double {
        let s = times.sorted()
        return zip(s, s.dropFirst()).reduce(0.0) { acc, p in
            let gap = p.1.timeIntervalSince(p.0)
            return acc + (gap <= 300 ? gap : 0)
        } / 60
    }

    static func shorten(_ s: String) -> String {
        let one = s.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
        return one.count > 200 ? String(one.prefix(199)) + "…" : one
    }

    static func lines(_ data: Data) -> [[String: Any]] {
        data.split(separator: UInt8(ascii: "\n")).compactMap { try? JSONSerialization.jsonObject(with: Data($0)) as? [String: Any] }
    }

    /// A Claude Code transcript (`<account>/projects/<dir>/<session>.jsonl`).
    public static func claude(_ data: Data, sessionId: String, account: String) -> WorkRecord? {
        var times: [Date] = [], asks: [String] = [], allText = "", cwd = "", tools = 0
        var tokens: [String: TokenCount] = [:], seen = Set<String>(), lastWasAnswer = false
        for d in lines(data) {
            let type = d["type"] as? String
            guard type == "user" || type == "assistant" else { continue }
            if d["isSidechain"] as? Bool == true { continue }   // sub-agent turns are their own work, not this session's
            if let t = date(d["timestamp"]) { times.append(t) }
            if cwd.isEmpty, let c = d["cwd"] as? String { cwd = c }
            guard let msg = d["message"] as? [String: Any] else { continue }
            if type == "user" {
                if let text = ownerText(msg["content"]), d["isMeta"] as? Bool != true {
                    asks.append(text); allText += text + "\n"; lastWasAnswer = false
                }
                continue
            }
            // A synthetic reply is the CLI's own note (an API error, a usage limit), not the agent's answer.
            if msg["model"] as? String == "<synthetic>" { lastWasAnswer = false; continue }
            let parts = msg["content"] as? [[String: Any]] ?? []
            let usesTool = parts.contains { $0["type"] as? String == "tool_use" }
            tools += parts.filter { $0["type"] as? String == "tool_use" }.count
            for p in parts where p["type"] as? String == "text" { allText += (p["text"] as? String ?? "") + "\n" }
            lastWasAnswer = !usesTool && parts.contains { $0["type"] as? String == "text" }
            let id = msg["id"] as? String ?? UUID().uuidString
            guard !seen.contains(id), let u = msg["usage"] as? [String: Any], let model = msg["model"] as? String, model != "<synthetic>" else { continue }
            seen.insert(id)
            tokens[model, default: TokenCount()] = tokens[model, default: TokenCount()] + TokenCount(
                input: u["input_tokens"] as? Int ?? 0, cacheRead: u["cache_read_input_tokens"] as? Int ?? 0,
                cacheWrite: u["cache_creation_input_tokens"] as? Int ?? 0, output: u["output_tokens"] as? Int ?? 0)
        }
        return make(agent: "claude", sessionId: sessionId, account: account, times: times, asks: asks, allText: allText,
                    cwd: cwd, tools: tools, tokens: tokens, endedOnAnswer: lastWasAnswer)
    }

    /// A Codex transcript (`<account>/sessions/YYYY/MM/DD/rollout-….jsonl`).
    public static func codex(_ data: Data, account: String) -> WorkRecord? {
        var times: [Date] = [], asks: [String] = [], allText = "", cwd = "", tools = 0, sessionId = ""
        var model = "codex", last = TokenCount(), lastWasAnswer = false
        for d in lines(data) {
            if let t = date(d["timestamp"]) { times.append(t) }
            let p = d["payload"] as? [String: Any] ?? [:]
            switch d["type"] as? String {
            case "session_meta":
                sessionId = p["id"] as? String ?? p["session_id"] as? String ?? ""
                if cwd.isEmpty { cwd = p["cwd"] as? String ?? "" }
            case "turn_context":
                // The model is a string in older files, {"model": …} or under collaboration_mode in newer ones.
                if let m = p["model"] as? String ?? (p["model"] as? [String: Any])?["model"] as? String
                    ?? (p["collaboration_mode"] as? [String: Any])?["model"] as? String { model = m }
                if cwd.isEmpty { cwd = p["cwd"] as? String ?? "" }
            case "event_msg":
                if p["type"] as? String == "token_count", let info = p["info"] as? [String: Any],
                   let u = info["total_token_usage"] as? [String: Any] {
                    let cached = u["cached_input_tokens"] as? Int ?? 0
                    last = TokenCount(input: max(0, (u["input_tokens"] as? Int ?? 0) - cached), cacheRead: cached,
                                      cacheWrite: u["cache_write_input_tokens"] as? Int ?? 0, output: u["output_tokens"] as? Int ?? 0)
                }
                if p["type"] as? String == "user_message", let m = p["message"] as? String, !isHarness(m) {
                    asks.append(m); allText += m + "\n"; lastWasAnswer = false
                }
                if p["type"] as? String == "task_complete" { lastWasAnswer = true }
            case "response_item":
                let t = p["type"] as? String ?? ""
                if t.hasSuffix("function_call") || t.hasSuffix("tool_call") { tools += 1; lastWasAnswer = false }
                if t == "message", p["role"] as? String == "assistant" {
                    for c in p["content"] as? [[String: Any]] ?? [] { allText += (c["text"] as? String ?? "") + "\n" }
                }
            default: break
            }
        }
        guard !sessionId.isEmpty else { return nil }
        return make(agent: "codex", sessionId: sessionId, account: account, times: times, asks: asks, allText: allText,
                    cwd: cwd, tools: tools, tokens: last.total > 0 ? [model: last] : [:], endedOnAnswer: lastWasAnswer)
    }

    /// A Kimi Code transcript (`<account>/sessions/<workdir>/<session>/agents/main/wire.jsonl`, LAB-2388): prompts,
    /// usage per step, tool calls, how each turn ended. Hook output the harness puts in front of a prompt is dropped.
    public static func kimi(_ data: Data, sessionId: String, account: String, cwd: String) -> WorkRecord? {
        var times: [Date] = [], asks: [String] = [], allText = "", tools = 0, lastWasAnswer = false
        var tokens: [String: TokenCount] = [:]
        for d in lines(data) {
            if let ms = d["time"] as? Double { times.append(Date(timeIntervalSince1970: ms / 1000)) }
            switch d["type"] as? String {
            case "turn.prompt":
                let text = ((d["input"] as? [[String: Any]]) ?? []).compactMap { $0["text"] as? String }.joined(separator: "\n")
                let clean = stripHooks(text)
                if !clean.isEmpty && !isHarness(clean) { asks.append(clean); allText += clean + "\n"; lastWasAnswer = false }
            case "usage.record":
                guard let u = d["usage"] as? [String: Any] else { continue }
                let model = (d["model"] as? String).map { $0.split(separator: "/").last.map(String.init) ?? $0 } ?? "kimi"
                tokens[model, default: TokenCount()] = tokens[model, default: TokenCount()] + TokenCount(
                    input: u["inputOther"] as? Int ?? 0, cacheRead: u["inputCacheRead"] as? Int ?? 0,
                    cacheWrite: u["inputCacheCreation"] as? Int ?? 0, output: u["output"] as? Int ?? 0)
            case "context.append_loop_event":
                let e = d["event"] as? [String: Any] ?? [:]
                if e["type"] as? String == "tool.call" { tools += 1 }
                if e["type"] as? String == "text", let t = e["text"] as? String { allText += t + "\n" }
            case "turn.ended":
                lastWasAnswer = d["reason"] as? String == "completed"
            default: break
            }
        }
        return make(agent: "kimi", sessionId: sessionId, account: account, times: times, asks: asks, allText: allText,
                    cwd: cwd, tools: tools, tokens: tokens, endedOnAnswer: lastWasAnswer)
    }

    /// Drop `<hook_result …>…</hook_result>` blocks the harness puts in front of the owner's words.
    static func stripHooks(_ s: String) -> String {
        var t = s
        while let a = t.range(of: "<hook_result"), let b = t.range(of: "</hook_result>", range: a.upperBound..<t.endIndex) {
            t.removeSubrange(a.lowerBound..<b.upperBound)
        }
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func make(agent: String, sessionId: String, account: String, times: [Date], asks: [String], allText: String,
                     cwd: String, tools: Int, tokens: [String: TokenCount], endedOnAnswer: Bool) -> WorkRecord? {
        guard let first = asks.first, let start = times.min(), let end = times.max() else { return nil }
        let model = tokens.max { $0.value.output < $1.value.output }?.key ?? "no reply"
        let tix = tickets(in: asks.joined(separator: "\n") + "\n" + allText)
        return WorkRecord(id: "\(agent):\(sessionId)", agent: agent, account: account, model: model, start: start, end: end,
                          activeMinutes: active(times), cwd: cwd, ask: shorten(first), tickets: tix, ownerTurns: asks.count,
                          toolCalls: tools, tokens: tokens, endedOnAnswer: endedOnAnswer, kind: TaskKind.guess(ask: first))
    }
}

/// Collects work records from every Claude and Codex account folder, re-reading only files that changed.
public struct AgentCollector: Sendable {
    public struct Cache: Codable, Sendable {
        /// File path → "size:mtime" it was read at.
        public var files: [String: String] = [:]
        public var records: [String: WorkRecord] = [:]
        public init() {}
    }

    public let home: String
    public let cacheFile: String
    public init(home: String = NSHomeDirectory(), cacheFile: String = Workspace.appSupport + "/agents-records.json") {
        self.home = home; self.cacheFile = cacheFile
    }

    public func loadCache() -> Cache {
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
        return (try? Data(contentsOf: URL(fileURLWithPath: cacheFile))).flatMap { try? d.decode(Cache.self, from: $0) } ?? Cache()
    }

    func saveCache(_ c: Cache) {
        try? FileManager.default.createDirectory(atPath: (cacheFile as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601
        if let data = try? e.encode(c) { try? data.write(to: URL(fileURLWithPath: cacheFile), options: .atomic) }
    }

    /// Transcript files modified in the last `days`: (path, agent, account).
    func files(days: Int, now: Date) -> [(String, String, String)] {
        let fm = FileManager.default, since = now.addingTimeInterval(-Double(days) * 86_400)
        let homes = ((try? fm.contentsOfDirectory(atPath: home)) ?? []).filter { $0.hasPrefix(".claude") || $0.hasPrefix(".codex") || $0.hasPrefix(".kimi") }
        var out: [(String, String, String)] = []
        for h in homes.sorted() {
            let isClaude = h.hasPrefix(".claude"), isKimi = h.hasPrefix(".kimi")
            let root = "\(home)/\(h)/" + (isClaude ? "projects" : "sessions")
            guard let e = fm.enumerator(at: URL(fileURLWithPath: root), includingPropertiesForKeys: [.contentModificationDateKey],
                                        options: [.skipsHiddenFiles]) else { continue }
            for case let u as URL in e where u.pathExtension == "jsonl" {
                if isClaude && u.path.contains("/subagents/") { continue }
                if isKimi && !u.path.hasSuffix("/agents/main/wire.jsonl") { continue }
                let m = (try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                if m >= since { out.append((u.path, isClaude ? "claude" : isKimi ? "kimi" : "codex", h)) }
            }
        }
        return out
    }

    /// Kimi's session folder → the folder the session ran in (`session_index.jsonl`).
    func kimiWorkDirs(account: String) -> [String: String] {
        guard let d = FileManager.default.contents(atPath: "\(home)/\(account)/session_index.jsonl") else { return [:] }
        var out: [String: String] = [:]
        for l in TranscriptReader.lines(d) { if let s = l["sessionDir"] as? String, let w = l["workDir"] as? String { out[(s as NSString).resolvingSymlinksInPath] = w } }
        return out
    }

    /// Read new and changed transcripts from the last `days` into the cache; returns every cached record in the window.
    @discardableResult
    public func collect(days: Int = 30, now: Date = Date()) -> [WorkRecord] {
        var cache = loadCache()
        let fm = FileManager.default
        for (path, agent, account) in files(days: days, now: now) {
            let a = (try? fm.attributesOfItem(atPath: path)) ?? [:]
            let stamp = "\((a[.size] as? Int) ?? 0):\(Int(((a[.modificationDate] as? Date) ?? .distantPast).timeIntervalSince1970))"
            if cache.files[path] == stamp { continue }
            cache.files[path] = stamp
            guard let data = fm.contents(atPath: path) else { continue }
            let sid = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
            let r: WorkRecord?
            switch agent {
            case "claude": r = TranscriptReader.claude(data, sessionId: sid, account: account)
            case "kimi":
                // …/sessions/<workdir>/<session>/agents/main/wire.jsonl: the session folder names it; its folder comes from the index.
                let session = (((path as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent
                r = TranscriptReader.kimi(data, sessionId: (session as NSString).lastPathComponent, account: account,
                                          cwd: kimiWorkDirs(account: account)[(session as NSString).resolvingSymlinksInPath] ?? "")
            default: r = TranscriptReader.codex(data, account: account)
            }
            if let r { cache.records[r.id] = r }
        }
        let since = now.addingTimeInterval(-Double(days) * 86_400)
        saveCache(cache)
        return cache.records.values.filter { $0.end >= since }.sorted { $0.start > $1.start }
    }
}

/// The matrix: kind of task × agent and model, each cell with its numbers and how many records it rests on.
public struct AgentMatrix: Equatable, Sendable {
    public struct Cell: Equatable, Sendable {
        public var records: Int
        /// Ended on the agent's answer.
        public var finished: Int
        /// Of the records whose tickets have a known state: ticket reached QA or Shipped.
        public var accepted: Int
        public var judged: Int
        public var medianTokens: Int
        public var medianActiveMinutes: Double
        public var ownerTurnsPerRecord: Double
        public var enough: Bool { records >= AgentMatrix.minRecords }
        public var finishRate: Double { records == 0 ? 0 : Double(finished) / Double(records) }
        public var acceptRate: Double? { judged == 0 ? nil : Double(accepted) / Double(judged) }
    }

    /// Below this many records a cell says "not enough yet" instead of a rank (fairness rule 2).
    public static let minRecords = 5

    /// Columns: "agent · model", the busiest first.
    public var columns: [String]
    public var rows: [TaskKind]
    public var cells: [TaskKind: [String: Cell]]

    public static func column(_ r: WorkRecord) -> String { "\(r.agent) · \(r.model)" }

    /// `ticketState`: a ticket key → its Linear state name, where known.
    public static func build(_ records: [WorkRecord], ticketState: [String: String] = [:]) -> AgentMatrix {
        let cols = Dictionary(grouping: records, by: column).sorted { $0.value.count != $1.value.count ? $0.value.count > $1.value.count : $0.key < $1.key }.map(\.key)
        var cells: [TaskKind: [String: Cell]] = [:]
        for (kind, list) in Dictionary(grouping: records, by: \.kind) {
            for (col, rs) in Dictionary(grouping: list, by: column) {
                let states = rs.compactMap { r in r.tickets.first.flatMap { ticketState[$0] } }
                let ok = states.filter { ["qa", "shipped", "done", "in review"].contains($0.lowercased()) }.count
                cells[kind, default: [:]][col] = Cell(
                    records: rs.count, finished: rs.filter(\.endedOnAnswer).count,
                    accepted: ok, judged: states.filter { !["backlog", "planned", "todo", "in progress"].contains($0.lowercased()) }.count,
                    medianTokens: median(rs.map(\.totalTokens)), medianActiveMinutes: median(rs.map(\.activeMinutes)),
                    ownerTurnsPerRecord: Double(rs.map(\.ownerTurns).reduce(0, +)) / Double(rs.count))
            }
        }
        let rows = TaskKind.allCases.filter { cells[$0] != nil }
        return AgentMatrix(columns: cols, rows: rows, cells: cells)
    }

    /// The column with the best finish rate in a row, only among cells with enough records; nil when none has enough.
    public func best(in kind: TaskKind) -> String? {
        (cells[kind] ?? [:]).filter { $0.value.enough }
            .max { ($0.value.acceptRate ?? $0.value.finishRate, -Double($0.value.medianTokens)) < ($1.value.acceptRate ?? $1.value.finishRate, -Double($1.value.medianTokens)) }?.key
    }

    static func median(_ xs: [Int]) -> Int { let s = xs.sorted(); return s.isEmpty ? 0 : s[s.count / 2] }
    static func median(_ xs: [Double]) -> Double { let s = xs.sorted(); return s.isEmpty ? 0 : s[s.count / 2] }
}

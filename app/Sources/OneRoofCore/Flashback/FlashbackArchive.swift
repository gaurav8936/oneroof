import Foundation
import SQLite3

/// What Flashback takes out of text before it is stored. A small protocol so the observability lane's `Redactor`
/// (LAB-2998) can stand in for the built-in one once it lands: `extension Redactor: FlashbackRedacting`.
public protocol FlashbackRedacting: Sendable {
    func scrub(_ text: String) -> String
}

/// The built-in redaction: API keys and tokens, passwords in URLs, private keys, emails. Each match becomes
/// `[redacted:<kind>]`.
public struct FlashbackBasicRedactor: FlashbackRedacting {
    static let patterns: [(String, NSRegularExpression)] = [
        ("private-key", #"-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?(-----END [A-Z ]*PRIVATE KEY-----|$)"#),
        ("key", #"\bsk-(?:ant-|proj-|or-)?[A-Za-z0-9_\-]{16,}"#),
        ("key", #"\bgh[pousr]_[A-Za-z0-9]{20,}"#),
        ("key", #"\bgithub_pat_[A-Za-z0-9_]{20,}"#),
        ("key", #"\bxox[abposr]-[A-Za-z0-9\-]{10,}"#),
        ("key", #"\bAKIA[0-9A-Z]{16}\b"#),
        ("key", #"\bAIza[0-9A-Za-z_\-]{30,}"#),
        ("key", #"\bhf_[A-Za-z0-9]{20,}"#),
        ("key", #"\blin_(?:api|oauth)_[A-Za-z0-9]{20,}"#),
        ("token", #"\beyJ[A-Za-z0-9_\-]{8,}\.[A-Za-z0-9_\-]{8,}\.[A-Za-z0-9_\-]{8,}"#),
        ("token", #"(?i)\bbearer\s+[A-Za-z0-9._\-+/=]{16,}"#),
        ("secret", #"(?i)\b(?:api[_-]?key|secret|token|password|passwd)\b(["']?\s*[:=]\s*["']?)[^\s"',;]{6,}"#),
        ("url-password", #"(?<=://)[^/\s:@]+:[^/\s@]+(?=@)"#),
        ("email", #"\b[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}\b"#),
    ].compactMap { k, p in (try? NSRegularExpression(pattern: p)).map { (k, $0) } }

    public init() {}

    public func scrub(_ text: String) -> String {
        var s = text
        for (kind, re) in Self.patterns {
            s = re.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "[redacted:\(kind)]")
        }
        return s
    }
}

/// An estimate of what a session cost from its tokens (list prices). A protocol so the observability lane's
/// `ModelPrices` (LAB-2995) can stand in; the default knows no prices and says so (nil = "not priced").
public protocol FlashbackPricing: Sendable {
    func costUSD(model: String, tokens: TokenCount) -> Double?
}

public struct FlashbackNoPrices: FlashbackPricing {
    public init() {}
    public func costUSD(model: String, tokens: TokenCount) -> Double? { nil }
}

/// LAB-2954 · the session archive: one row per agent session (Claude Code, Codex, Kimi) this Mac has seen, kept in
/// `<flashback>/archive.sqlite` after the agent's own transcript rotates away. It stores a pointer to the transcript
/// (never a copy), the first ask (redacted, one line), tickets, tokens, a cost estimate, the repo and the files the
/// session wrote (paths only). Ingest reads the agents' files read-only, skips files that did not change, and is
/// idempotent: a session already archived is updated in place, never duplicated, and never deleted when its source goes.
public final class FlashbackArchive {
    public let path: String
    private var db: OpaquePointer?
    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    public static func defaultPath(root: String = Flashback.root) -> String { root + "/archive.sqlite" }

    public init(path: String = FlashbackArchive.defaultPath()) throws {
        self.path = path
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        guard sqlite3_open(path, &db) == SQLITE_OK else { throw LoopStoreError("could not open the Flashback archive at \(path)") }
        sqlite3_busy_timeout(db, 5000)
        try exec("""
        PRAGMA journal_mode=WAL;
        CREATE TABLE IF NOT EXISTS sessions (
          id TEXT PRIMARY KEY, agent TEXT, account TEXT, model TEXT, start REAL, end REAL, cwd TEXT, repo TEXT, ask TEXT,
          tickets TEXT, tokens INTEGER, cost_usd REAL, transcript TEXT, files TEXT, first_seen REAL, last_ingest REAL);
        CREATE INDEX IF NOT EXISTS sessions_end ON sessions(end);
        CREATE TABLE IF NOT EXISTS sources (path TEXT PRIMARY KEY, stamp TEXT);
        """)
    }

    deinit { sqlite3_close(db) }

    private func exec(_ sql: String) throws {
        var err: UnsafeMutablePointer<CChar>?
        guard sqlite3_exec(db, sql, nil, nil, &err) == SQLITE_OK else {
            let m = err.map { String(cString: $0) } ?? "?"; sqlite3_free(err); throw LoopStoreError("archive: \(m)")
        }
    }

    private func run(_ sql: String, _ args: [Any?]) throws {
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { throw LoopStoreError("archive: \(String(cString: sqlite3_errmsg(db)))") }
        defer { sqlite3_finalize(st) }
        bind(st, args)
        guard sqlite3_step(st) == SQLITE_DONE else { throw LoopStoreError("archive: \(String(cString: sqlite3_errmsg(db)))") }
    }

    private func bind(_ st: OpaquePointer?, _ args: [Any?]) {
        for (i, a) in args.enumerated() {
            let n = Int32(i + 1)
            switch a {
            case let s as String: sqlite3_bind_text(st, n, s, -1, transient)
            case let d as Double: sqlite3_bind_double(st, n, d)
            case let v as Int: sqlite3_bind_int64(st, n, Int64(v))
            default: sqlite3_bind_null(st, n)
            }
        }
    }

    private func query(_ sql: String, _ args: [Any?], _ row: (OpaquePointer?) -> Void) {
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(st) }
        bind(st, args)
        while sqlite3_step(st) == SQLITE_ROW { row(st) }
    }

    private static func text(_ st: OpaquePointer?, _ i: Int32) -> String { sqlite3_column_text(st, i).map { String(cString: $0) } ?? "" }

    // MARK: Writing

    /// Insert or update one session (by id). The first time it was seen is kept.
    public func upsert(_ s: Flashback.SessionFact, now: Date = Date()) throws {
        let tickets = s.tickets.joined(separator: " ")
        let files = (try? String(data: JSONEncoder().encode(s.filesTouched), encoding: .utf8)) ?? "[]"
        try run("""
        INSERT INTO sessions (id, agent, account, model, start, end, cwd, repo, ask, tickets, tokens, cost_usd, transcript, files, first_seen, last_ingest)
        VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
        ON CONFLICT(id) DO UPDATE SET agent=excluded.agent, account=excluded.account, model=excluded.model, start=excluded.start,
          end=excluded.end, cwd=excluded.cwd, repo=excluded.repo, ask=excluded.ask, tickets=excluded.tickets, tokens=excluded.tokens,
          cost_usd=excluded.cost_usd, transcript=excluded.transcript, files=excluded.files, last_ingest=excluded.last_ingest
        """, [s.id, s.agent, s.account, s.model, s.start.timeIntervalSince1970, s.end.timeIntervalSince1970, s.cwd, s.repo, s.ask,
              tickets, s.tokens, s.costUSD, s.transcript, files, now.timeIntervalSince1970, now.timeIntervalSince1970])
    }

    func stamp(_ path: String) -> String? {
        var out: String?
        query("SELECT stamp FROM sources WHERE path=?", [path]) { out = Self.text($0, 0) }
        return out
    }

    func setStamp(_ path: String, _ stamp: String) throws {
        try run("INSERT INTO sources (path, stamp) VALUES (?,?) ON CONFLICT(path) DO UPDATE SET stamp=excluded.stamp", [path, stamp])
    }

    // MARK: Reading

    /// Sessions that overlap [from, to), newest first.
    public func sessions(from: Date, to: Date) -> [Flashback.SessionFact] {
        var out: [Flashback.SessionFact] = []
        query("SELECT id, agent, account, model, start, end, cwd, repo, ask, tickets, tokens, cost_usd, transcript, files FROM sessions WHERE end >= ? AND start < ? ORDER BY start DESC",
              [from.timeIntervalSince1970, to.timeIntervalSince1970]) { st in
            let files = (try? JSONDecoder().decode([String].self, from: Data(Self.text(st, 13).utf8))) ?? []
            let cost: Double? = sqlite3_column_type(st, 11) == SQLITE_NULL ? nil : sqlite3_column_double(st, 11)
            let transcript = Self.text(st, 12)
            out.append(Flashback.SessionFact(id: Self.text(st, 0), agent: Self.text(st, 1), account: Self.text(st, 2), model: Self.text(st, 3),
                                             start: Date(timeIntervalSince1970: sqlite3_column_double(st, 4)),
                                             end: Date(timeIntervalSince1970: sqlite3_column_double(st, 5)),
                                             repo: Self.text(st, 7), cwd: Self.text(st, 6), ask: Self.text(st, 8),
                                             tickets: Self.text(st, 9).split(separator: " ").map(String.init),
                                             tokens: Int(sqlite3_column_int64(st, 10)), costUSD: cost,
                                             transcript: transcript.isEmpty ? nil : transcript, filesTouched: files))
        }
        return out
    }

    public var count: Int {
        var n = 0
        query("SELECT COUNT(*) FROM sessions", []) { n = Int(sqlite3_column_int64($0, 0)) }
        return n
    }

    // MARK: Ingest

    public struct IngestResult: Equatable, Sendable {
        public var read = 0, skipped = 0, archived = 0
    }

    /// Read every agent transcript changed in the last `days` under `home` (`.claude*/projects`, `.codex*/sessions`,
    /// `.kimi*/sessions`), read-only, into the archive. Unchanged files are skipped by size and mtime.
    @discardableResult
    public func ingest(home: String = NSHomeDirectory(), days: Int = 7, now: Date = Date(), redactor: FlashbackRedacting = FlashbackBasicRedactor(),
                       pricing: FlashbackPricing = FlashbackNoPrices(), projectsRoot: String = Workspace.projectsRoot) -> IngestResult {
        let collector = AgentCollector(home: home, cacheFile: "/dev/null")
        let fm = FileManager.default
        var res = IngestResult()
        try? exec("BEGIN")
        defer { try? exec("COMMIT") }
        for (path, agent, account) in collector.files(days: days, now: now) {
            let a = (try? fm.attributesOfItem(atPath: path)) ?? [:]
            let st = "\((a[.size] as? Int) ?? 0):\(Int(((a[.modificationDate] as? Date) ?? .distantPast).timeIntervalSince1970))"
            if stamp(path) == st { res.skipped += 1; continue }
            guard let data = fm.contents(atPath: path) else { continue }
            res.read += 1
            let sid = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
            let rec: WorkRecord?
            switch agent {
            case "claude": rec = TranscriptReader.claude(data, sessionId: sid, account: account)
            case "kimi":
                let session = (((path as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent
                rec = TranscriptReader.kimi(data, sessionId: (session as NSString).lastPathComponent, account: account,
                                            cwd: collector.kimiWorkDirs(account: account)[(session as NSString).resolvingSymlinksInPath] ?? "")
            default: rec = TranscriptReader.codex(data, account: account)
            }
            if let r = rec {
                let fact = Self.fact(r, transcript: path, files: Self.filesWritten(data, agent: agent, cwd: r.cwd),
                                     redactor: redactor, pricing: pricing, projectsRoot: projectsRoot)
                if (try? upsert(fact, now: now)) != nil { res.archived += 1 }
            }
            try? setStamp(path, st)
        }
        return res
    }

    static func fact(_ r: WorkRecord, transcript: String, files: [String], redactor: FlashbackRedacting, pricing: FlashbackPricing,
                     projectsRoot: String) -> Flashback.SessionFact {
        let priced = r.tokens.map { pricing.costUSD(model: $0.key, tokens: $0.value) }
        let cost: Double? = priced.contains { $0 != nil } ? priced.compactMap { $0 }.reduce(0, +) : nil
        return Flashback.SessionFact(id: r.id, agent: r.agent, account: r.account, model: r.model, start: r.start, end: r.end,
                                     repo: r.cwd.isEmpty ? "unknown" : Workspace.repoLabel(for: r.cwd, root: projectsRoot), cwd: r.cwd,
                                     ask: redactor.scrub(r.ask), tickets: r.tickets, tokens: r.totalTokens, costUSD: cost,
                                     transcript: transcript, filesTouched: files)
    }

    /// The files a session wrote (paths only, absolute, at most 400): Claude's Write/Edit/MultiEdit/NotebookEdit inputs,
    /// Codex's apply_patch headers, Kimi's file writes, and folders made with `mkdir`.
    public static func filesWritten(_ data: Data, agent: String, cwd: String) -> [String] {
        var out: [String] = []
        func add(_ p: String) {
            var path = p.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !path.isEmpty, path.count < 600 else { return }
            if path.hasPrefix("~") { path = (path as NSString).expandingTildeInPath }
            if !path.hasPrefix("/"), !cwd.isEmpty { path = (cwd as NSString).appendingPathComponent(path) }
            path = (path as NSString).standardizingPath
            if !out.contains(path) { out.append(path) }
        }
        func mkdirs(_ cmd: String) {
            for m in mkdirRe.matches(in: cmd, range: NSRange(cmd.startIndex..., in: cmd)) {
                guard let r = Range(m.range(at: 1), in: cmd) else { continue }
                for p in cmd[r].split(separator: " ") where !p.hasPrefix("-") { add(String(p).trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))) }
            }
        }
        for d in TranscriptReader.lines(data) {
            switch agent {
            case "claude":
                guard d["type"] as? String == "assistant", let msg = d["message"] as? [String: Any],
                      let parts = msg["content"] as? [[String: Any]] else { continue }
                for p in parts where p["type"] as? String == "tool_use" {
                    let input = p["input"] as? [String: Any] ?? [:]
                    switch p["name"] as? String ?? "" {
                    case "Write", "Edit", "MultiEdit": if let f = input["file_path"] as? String { add(f) }
                    case "NotebookEdit": if let f = input["notebook_path"] as? String { add(f) }
                    case "Bash": if let c = input["command"] as? String { mkdirs(c) }
                    default: break
                    }
                }
            case "kimi":
                guard d["type"] as? String == "context.append_loop_event", let e = d["event"] as? [String: Any],
                      e["type"] as? String == "tool.call" else { continue }
                let disp = e["display"] as? [String: Any] ?? [:]
                let op = (disp["operation"] as? String ?? "").lowercased()
                if ["write", "edit", "create", "replace", "patch"].contains(op), let f = disp["path"] as? String { add(f) }
                let args = e["args"] as? [String: Any] ?? [:]
                if let c = args["command"] as? String { mkdirs(c) }
            default:   // codex
                guard let p = d["payload"] as? [String: Any] else { continue }
                let blob = [p["input"] as? String, p["arguments"] as? String].compactMap { $0 }.joined(separator: "\n")
                for m in patchRe.matches(in: blob, range: NSRange(blob.startIndex..., in: blob)) {
                    if let r = Range(m.range(at: 1), in: blob) { add(String(blob[r])) }
                }
                mkdirs(blob)
            }
            if out.count >= 400 { break }
        }
        return out
    }

    static let mkdirRe = try! NSRegularExpression(pattern: #"\bmkdir\s+((?:-[a-z]+\s+)*[^;&|\n]+)"#)
    static let patchRe = try! NSRegularExpression(pattern: #"\*\*\* (?:Add|Update) File: ([^\n\\]+)"#)
}

// The observability lane's redaction and list prices (LAB-2998, LAB-2995) stand in for the built-in ones, so a pattern
// added in Trace › Settings also keeps it out of the Flashback archive, and costs are estimated from the same table.
extension Redactor: FlashbackRedacting {
    public func scrub(_ text: String) -> String { redact(text).text }
}

extension ModelPrices: FlashbackPricing {
    public func costUSD(model: String, tokens: TokenCount) -> Double? { cost(model: model, tokens) }
}

extension FlashbackNightly {
    /// The owner's redaction rules (Trace › Settings) and prices (`<telemetry>/prices.json` on top of the list prices).
    public static var defaultRedactor: FlashbackRedacting { Redactor(TelemetrySettings.load(dir: SpanStore.defaultDir).redaction) }
    public static var defaultPricing: FlashbackPricing { ModelPrices.load(dir: SpanStore.defaultDir) }
}

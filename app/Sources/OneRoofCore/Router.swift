import Foundation
import CryptoKit

/// How full a seat's usage windows are. Subscriptions are flat, so "cost" is the share of a window used.
public struct SeatUsage: Equatable, Sendable {
    public var seat: String               // Claude1, Claude2, Codex
    public var fiveHour: Double?          // percent used, 0–100
    public var fiveHourResets: Date?
    public var sevenDay: Double?
    public var sevenDayResets: Date?
    public var updated: Date

    /// The tighter of the two windows.
    public var worst: Double? { [fiveHour, sevenDay].compactMap { $0 }.max() }
    public var stale: Bool { isStale() }

    /// Whether this reading is older than 6 hours relative to `now`.
    public func isStale(now: Date = Date()) -> Bool { now.timeIntervalSince(updated) > 6 * 3600 }

    /// Which window drives `worst` ("week" or "5h"), or nil when no window has a value.
    public var worstWindow: String? {
        switch (fiveHour, sevenDay) {
        case let (f?, w?): return w >= f ? "week" : "5h"
        case (nil, .some): return "week"
        case (.some, nil): return "5h"
        case (nil, nil): return nil
        }
    }

    /// Returns a copy with any window whose reset timestamp is already in the past cleared, so expired windows from
    /// an earlier 5-hour or 7-day period are never displayed or acted on as current usage.
    public func pruningExpiredWindows(at now: Date = Date()) -> SeatUsage {
        var copy = self
        if let r = copy.fiveHourResets, r <= now {
            copy.fiveHour = nil
            copy.fiveHourResets = nil
        }
        if let r = copy.sevenDayResets, r <= now {
            copy.sevenDay = nil
            copy.sevenDayResets = nil
        }
        return copy
    }

    /// Compact freshness string ("just now", "3m ago", "2h ago", "1d ago").
    public func ageLabel(now: Date = Date()) -> String {
        let secs = max(0, now.timeIntervalSince(updated))
        if secs < 60 { return "just now" }
        let mins = Int(secs / 60)
        if mins < 60 { return "\(mins)m ago" }
        let hrs = mins / 60
        if hrs < 24 { return "\(hrs)h ago" }
        return "\(hrs / 24)d ago"
    }
}

public enum Usage {
    public static var dir: String {
        (FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!.path) + "/One Roof/usage"
    }

    public static var liveSnapshotPath: String {
        (FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!.path) + "/One Roof/usage-live.json"
    }

    /// Claude seats from the files the workspace status line writes (`_common/hooks/statusline-lane.sh`).
    public static func claude(dir: String = Usage.dir, accounts: [String] = AccountResolver.claudeAccounts()) -> [SeatUsage] {
        accounts.compactMap { lane in
            guard let d = FileManager.default.contents(atPath: dir + "/" + lane + ".json"),
                  let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                  let rl = j["rate_limits"] as? [String: Any] else { return nil }
            func w(_ k: String) -> (Double?, Date?) {
                let o = rl[k] as? [String: Any] ?? [:]
                return ((o["used_percentage"] as? NSNumber)?.doubleValue,
                        (o["resets_at"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) })
            }
            let (f, fr) = w("five_hour"), (s, sr) = w("seven_day")
            return SeatUsage(seat: lane, fiveHour: f, fiveHourResets: fr, sevenDay: s, sevenDayResets: sr,
                             updated: Date(timeIntervalSince1970: (j["updated"] as? NSNumber)?.doubleValue ?? 0))
        }
    }

    /// Codex from the newest session log that carries non-empty `rate_limits` (primary = 5 h window, secondary = 7 days).
    /// Skips empty entries (e.g. `limit_id: "premium"` with null windows) and prefers `limit_id == "codex"`.
    public static func codex(home: String = NSHomeDirectory() + "/.codex") -> SeatUsage? {
        let fm = FileManager.default
        let root = home + "/sessions"
        guard let e = fm.enumerator(atPath: root) else { return nil }
        var files: [(String, Date)] = []
        for case let rel as String in e where rel.hasSuffix(".jsonl") {
            let p = root + "/" + rel
            if let d = try? fm.attributesOfItem(atPath: p)[.modificationDate] as? Date { files.append((p, d)) }
        }
        var fallback: SeatUsage?
        for (p, date) in files.sorted(by: { $0.1 > $1.1 }).prefix(40) {
            guard let text = try? String(contentsOfFile: p, encoding: .utf8) else { continue }
            for line in text.split(separator: "\n").reversed() where line.contains("\"rate_limits\":{") {
                guard let j = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                      let rl = findKey("rate_limits", in: j) as? [String: Any] else { continue }
                func w(_ k: String) -> (Double?, Date?) {
                    let o = rl[k] as? [String: Any] ?? [:]
                    return ((o["used_percent"] as? NSNumber)?.doubleValue,
                            (o["resets_at"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) })
                }
                let (f, fr) = w("primary"), (s, sr) = w("secondary")
                guard f != nil || s != nil else { continue }
                let updated = (j["timestamp"] as? String).flatMap(parseISO8601) ?? date
                let limitId = (rl["limit_id"] as? String)?.lowercased()
                let reading = SeatUsage(seat: "Codex", fiveHour: f, fiveHourResets: fr, sevenDay: s, sevenDayResets: sr, updated: updated)
                if limitId == nil || limitId == "codex" { return reading }
                if fallback == nil { fallback = reading }
            }
        }
        return fallback
    }

    /// Live Codex rate-limits query via `codex app-server` JSON-RPC (`account/rateLimits/read`), respecting `CODEX_HOME`.
    public static func codexLive(home: String = NSHomeDirectory() + "/.codex", seat: String = "Codex",
                                 timeout: TimeInterval = 10) -> SeatUsage? {
        guard let line = runCodexRateLimitsRPC(home: home, timeout: timeout) else { return nil }
        return parseCodexRateLimits(line, seat: seat)
    }

    /// Live probe for every configured Codex account on this Mac.
    public static func codexLiveAll(home: String = NSHomeDirectory(), timeout: TimeInterval = 10) -> [SeatUsage] {
        AgentAccounts.accounts(for: .codex, home: home).compactMap { a in
            let seat = a.number == 1 ? "Codex" : a.id
            return codexLive(home: a.folder(home: home), seat: seat, timeout: timeout)
        }
    }

    /// Parses one JSON-RPC response line from `codex app-server`'s `account/rateLimits/read`.
    static func parseCodexRateLimits(_ line: String, seat: String = "Codex", now: Date = Date()) -> SeatUsage? {
        guard let data = line.data(using: .utf8),
              let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let result = j["result"] as? [String: Any] else { return nil }
        func decodeBucket(_ rl: [String: Any]) -> SeatUsage? {
            func w(_ k: String) -> (Double?, Date?) {
                guard let o = rl[k] as? [String: Any] else { return (nil, nil) }
                let pct = (o["usedPercent"] as? NSNumber)?.doubleValue ?? (o["used_percent"] as? NSNumber)?.doubleValue
                let reset = ((o["resetsAt"] as? NSNumber)?.doubleValue ?? (o["resets_at"] as? NSNumber)?.doubleValue)
                    .map { Date(timeIntervalSince1970: $0) }
                if let r = reset, r <= now { return (nil, nil) }
                return (pct.map { min(100, max(0, $0)) }, reset)
            }
            let (f, fr) = w("primary"), (s, sr) = w("secondary")
            guard f != nil || s != nil else { return nil }
            return SeatUsage(seat: seat, fiveHour: f, fiveHourResets: fr, sevenDay: s, sevenDayResets: sr, updated: now)
        }
        if let rl = result["rateLimits"] as? [String: Any], let u = decodeBucket(rl) { return u }
        if let byId = result["rateLimitsByLimitId"] as? [String: Any] {
            if let codex = byId["codex"] as? [String: Any], let u = decodeBucket(codex) { return u }
            for key in byId.keys.sorted() {
                if let bucket = byId[key] as? [String: Any], let u = decodeBucket(bucket) { return u }
            }
        }
        return nil
    }

    private static func runCodexRateLimitsRPC(home: String, timeout: TimeInterval) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = ["-lc", "exec codex app-server"]
        p.currentDirectoryURL = URL(fileURLWithPath: Workspace.projectsRoot)
        var env = ProcessInfo.processInfo.environment
        let defaultHome = NSHomeDirectory() + "/.codex"
        if home != defaultHome { env["CODEX_HOME"] = home }
        p.environment = env

        let inPipe = Pipe(), outPipe = Pipe()
        p.standardInput = inPipe
        p.standardOutput = outPipe
        p.standardError = FileHandle.nullDevice

        final class Collector: @unchecked Sendable {
            private let lock = NSLock()
            private var buffer = Data()
            private var matched: String?
            private var signaled = false
            let done = DispatchSemaphore(value: 0)

            func finish() {
                lock.lock()
                let shouldSignal = !signaled
                signaled = true
                lock.unlock()
                if shouldSignal { done.signal() }
            }

            func append(_ data: Data) {
                if data.isEmpty { finish(); return }
                lock.lock()
                if signaled { lock.unlock(); return }
                buffer.append(data)
                var found = false
                while let nl = buffer.firstIndex(of: 0x0A) {
                    let lineData = buffer.subdata(in: buffer.startIndex..<nl)
                    buffer.removeSubrange(buffer.startIndex...nl)
                    if let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any],
                       let id = obj["id"] as? NSNumber, id.intValue == 2 {
                        matched = String(decoding: lineData, as: UTF8.self)
                        signaled = true
                        found = true
                        break
                    }
                }
                lock.unlock()
                if found { done.signal() }
            }

            var result: String? { lock.lock(); defer { lock.unlock() }; return matched }
        }

        let collector = Collector()
        outPipe.fileHandleForReading.readabilityHandler = { h in collector.append(h.availableData) }
        do { try p.run() } catch {
            outPipe.fileHandleForReading.readabilityHandler = nil
            try? inPipe.fileHandleForWriting.close()
            try? outPipe.fileHandleForReading.close()
            return nil
        }

        let rpc = """
        {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"clientInfo":{"name":"oneroof","version":"1.0"}}}
        {"jsonrpc":"2.0","method":"initialized","params":{}}
        {"jsonrpc":"2.0","id":2,"method":"account/rateLimits/read","params":{}}

        """
        inPipe.fileHandleForWriting.write(Data(rpc.utf8))
        _ = collector.done.wait(timeout: .now() + timeout)

        outPipe.fileHandleForReading.readabilityHandler = nil
        try? inPipe.fileHandleForWriting.close()
        if p.isRunning {
            p.terminate()
            let exitDeadline = Date().addingTimeInterval(0.5)
            while p.isRunning && Date() < exitDeadline { usleep(10_000) }
            if p.isRunning { kill(p.processIdentifier, SIGKILL) }
        }
        p.waitUntilExit()
        try? outPipe.fileHandleForReading.close()
        return collector.result
    }

    /// Keychain service name Claude Code uses for a given account ("Claude1" → default, "ClaudeN" → hashed folder).
    static func claudeKeychainService(account: String, home: String = NSHomeDirectory()) -> String {
        let n = AgentAccounts.number(account, agent: .claude)
        guard n > 1 else { return "Claude Code-credentials" }
        let folder = AgentAccounts.folder(.claude, n, home: home)
        let digest = SHA256.hash(data: Data(folder.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return "Claude Code-credentials-\(hex.prefix(8))"
    }

    /// Live Claude usage query via Anthropic's OAuth usage endpoint, using `/usr/bin/security` (authorized by Claude
    /// Code's own Keychain ACL so macOS does not prompt). Skips silently when Keychain is disabled or token expired.
    public static func claudeLive(accounts: [String] = AccountResolver.claudeAccounts(),
                                  home: String = NSHomeDirectory(),
                                  persistDir: String? = Usage.dir,
                                  timeout: TimeInterval = 8) -> [SeatUsage] {
        guard !ConnectorKeychain.disabled else { return [] }
        let now = Date()
        return accounts.compactMap { lane -> SeatUsage? in
            let service = claudeKeychainService(account: lane, home: home)
            let (status, raw) = Foundations.run("/usr/bin/security", ["find-generic-password", "-s", service, "-w"], timeout: 5)
            guard status == 0 else { return nil }
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let credData = trimmed.data(using: .utf8),
                  let cred = try? JSONSerialization.jsonObject(with: credData) as? [String: Any],
                  let oauth = cred["claudeAiOauth"] as? [String: Any],
                  let token = oauth["accessToken"] as? String, !token.isEmpty else { return nil }
            if let expMs = (oauth["expiresAt"] as? NSNumber)?.doubleValue,
               expMs <= now.timeIntervalSince1970 * 1000 {
                return nil
            }
            guard let url = URL(string: "https://api.anthropic.com/api/oauth/usage") else { return nil }
            var req = URLRequest(url: url, timeoutInterval: timeout)
            req.httpMethod = "GET"
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            req.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
            req.setValue("claude-code/2.1", forHTTPHeaderField: "User-Agent")

            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = timeout
            config.timeoutIntervalForResource = timeout
            let session = URLSession(configuration: config)
            defer { session.invalidateAndCancel() }

            final class Box: @unchecked Sendable { var data: Data?; var code: Int = 0 }
            let box = Box()
            let done = DispatchSemaphore(value: 0)
            session.dataTask(with: req) { d, r, _ in
                box.data = d
                box.code = (r as? HTTPURLResponse)?.statusCode ?? 0
                done.signal()
            }.resume()
            _ = done.wait(timeout: .now() + timeout + 1)
            guard box.code == 200, let data = box.data,
                  let usage = parseClaudeOAuthUsage(data, seat: lane, now: Date()) else { return nil }
            if let persistDir { persistClaudeStatusFile(usage, dir: persistDir) }
            return usage
        }
    }

    /// Parses the JSON body of `GET https://api.anthropic.com/api/oauth/usage`.
    static func parseClaudeOAuthUsage(_ data: Data, seat: String, now: Date = Date()) -> SeatUsage? {
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        func window(_ key: String) -> (Double?, Date?) {
            guard let o = j[key] as? [String: Any] else { return (nil, nil) }
            let pct = (o["utilization"] as? NSNumber)?.doubleValue
            let reset = (o["resets_at"] as? String).flatMap(parseISO8601)
            if let r = reset, r <= now { return (nil, nil) }
            return (pct.map { min(100, max(0, $0)) }, reset)
        }
        let (f, fr) = window("five_hour"), (s, sr) = window("seven_day")
        guard f != nil || s != nil else { return nil }
        return SeatUsage(seat: seat, fiveHour: f, fiveHourResets: fr, sevenDay: s, sevenDayResets: sr, updated: now)
    }

    /// Atomically updates `~/Library/Application Support/One Roof/usage/<lane>.json` so statusline-based readers
    /// (including the iPhone/iPad bridge) see the refreshed Claude usage while preserving any existing `model` field.
    static func persistClaudeStatusFile(_ u: SeatUsage, dir: String) {
        let fm = FileManager.default
        try? fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let path = dir + "/" + u.seat + ".json"
        var existingModel: String?
        if let d = fm.contents(atPath: path),
           let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
            existingModel = j["model"] as? String
        }
        var rl: [String: Any] = [:]
        if let f = u.fiveHour {
            var o: [String: Any] = ["used_percentage": f]
            if let r = u.fiveHourResets { o["resets_at"] = r.timeIntervalSince1970 }
            rl["five_hour"] = o
        }
        if let s = u.sevenDay {
            var o: [String: Any] = ["used_percentage": s]
            if let r = u.sevenDayResets { o["resets_at"] = r.timeIntervalSince1970 }
            rl["seven_day"] = o
        }
        var payload: [String: Any] = ["lane": u.seat, "rate_limits": rl, "updated": u.updated.timeIntervalSince1970]
        if let m = existingModel { payload["model"] = m }
        guard let data = try? JSONSerialization.data(withJSONObject: payload) else { return }
        let tmp = dir + "/.\(u.seat).json.tmp"
        if (try? data.write(to: URL(fileURLWithPath: tmp), options: .atomic)) != nil {
            _ = try? fm.replaceItemAt(URL(fileURLWithPath: path), withItemAt: URL(fileURLWithPath: tmp))
        }
    }

    /// Writes a compact snapshot of merged seats for out-of-process consumers (e.g. the iPhone/iPad bridge).
    public static func saveLiveSnapshot(_ seats: [SeatUsage], path: String = Usage.liveSnapshotPath, now: Date = Date()) {
        let fm = FileManager.default
        let parent = (path as NSString).deletingLastPathComponent
        try? fm.createDirectory(atPath: parent, withIntermediateDirectories: true)
        let rows: [[String: Any]] = seats.map { s in
            var row: [String: Any] = ["seat": s.seat, "updated": s.updated.timeIntervalSince1970]
            if let f = s.fiveHour { row["five_hour"] = f }
            if let fr = s.fiveHourResets { row["five_hour_resets"] = fr.timeIntervalSince1970 }
            if let w = s.sevenDay { row["seven_day"] = w }
            if let wr = s.sevenDayResets { row["seven_day_resets"] = wr.timeIntervalSince1970 }
            return row
        }
        let doc: [String: Any] = ["updated": now.timeIntervalSince1970, "seats": rows]
        guard let data = try? JSONSerialization.data(withJSONObject: doc) else { return }
        let tmp = path + ".tmp"
        if (try? data.write(to: URL(fileURLWithPath: tmp), options: .atomic)) != nil {
            _ = try? fm.replaceItemAt(URL(fileURLWithPath: path), withItemAt: URL(fileURLWithPath: tmp))
        }
    }

    /// Merges passive local reads, fresh live probes, and previously cached live probes: picks the newest reading
    /// per seat (so transient live probe failures never wipe a good cached reading), then prunes any window whose
    /// reset time has already passed.
    public static func merge(passive: [SeatUsage], live: [SeatUsage], previousLive: [String: SeatUsage] = [:],
                             now: Date = Date()) -> [SeatUsage] {
        var best: [String: SeatUsage] = [:]
        var order: [String] = []
        func consider(_ u: SeatUsage, preferOnTie: Bool) {
            if best[u.seat] == nil { order.append(u.seat); best[u.seat] = u; return }
            let cur = best[u.seat]!
            if u.updated > cur.updated || (preferOnTie && u.updated == cur.updated) {
                best[u.seat] = u
            }
        }
        for u in passive { consider(u, preferOnTie: false) }
        for u in previousLive.values.sorted(by: { $0.seat < $1.seat }) { consider(u, preferOnTie: true) }
        for u in live { consider(u, preferOnTie: true) }
        return order.compactMap { seat in
            guard let pruned = best[seat]?.pruningExpiredWindows(at: now),
                  pruned.fiveHour != nil || pruned.sevenDay != nil else { return nil }
            return pruned
        }
    }

    static func parseISO8601(_ s: String) -> Date? {
        let withFrac = ISO8601DateFormatter()
        withFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = withFrac.date(from: s) { return d }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: s)
    }

    public static func antigravity() -> SeatUsage? {
        let (status, output) = Foundations.run("/bin/zsh", ["-lc", "exec agy usage --json"],
                                               cwd: Workspace.projectsRoot, timeout: 12)
        guard status == 0 else { return nil }
        return parseAntigravity(output)
    }

    static func parseAntigravity(_ output: String, now: Date = Date()) -> SeatUsage? {
        struct Quota: Decodable {
            struct Command: Decodable {
                struct Payload: Decodable {
                    struct Group: Decodable {
                        struct Bucket: Decodable {
                            let window: String
                            let remaining_fraction: Double?
                            let reset_time: String?
                        }
                        let buckets: [Bucket]
                    }
                    let groups: [Group]
                }
                let data: Payload
            }
            let status: String
            let command: Command
        }

        // The command may write diagnostics before its JSON response.
        guard let quota = output.split(separator: "\n").reversed().lazy.compactMap({
            try? JSONDecoder().decode(Quota.self, from: Data($0.utf8))
        }).first, quota.status == "SUCCESS" else { return nil }

        let buckets = quota.command.data.groups.flatMap(\.buckets)
        func window(_ name: String) -> (Double?, Date?) {
            let candidates = buckets.filter {
                $0.window == name && $0.remaining_fraction.map { (0...1).contains($0) } == true
            }
            guard let bucket = candidates.min(by: { ($0.remaining_fraction ?? 1) < ($1.remaining_fraction ?? 1) }),
                  let remaining = bucket.remaining_fraction else { return (nil, nil) }
            let reset = bucket.reset_time.flatMap(parseISO8601).flatMap { $0 > now ? $0 : nil }
            return ((1 - remaining) * 100, reset)
        }

        let (fiveHour, fiveHourResets) = window("5h")
        let (sevenDay, sevenDayResets) = window("weekly")
        guard fiveHour != nil || sevenDay != nil else { return nil }
        return SeatUsage(seat: AgentKind.agy.displayName, fiveHour: fiveHour, fiveHourResets: fiveHourResets,
                         sevenDay: sevenDay, sevenDayResets: sevenDayResets, updated: now)
    }

    static func findKey(_ key: String, in obj: Any) -> Any? {
        if let d = obj as? [String: Any] {
            if let v = d[key], !(v is NSNull) { return v }
            for v in d.values { if let f = findKey(key, in: v) { return f } }
        } else if let a = obj as? [Any] {
            for v in a { if let f = findKey(key, in: v) { return f } }
        }
        return nil
    }

    /// Every seat with a usage feed: each Claude account's status-line file, each Codex account's session logs
    /// (LAB-1999: Codex2 from ~/.codex-2, named "Codex2").
    public static func all(home: String = NSHomeDirectory()) -> [SeatUsage] {
        let codexes = AgentAccounts.accounts(for: .codex, home: home).compactMap { a -> SeatUsage? in
            guard var u = codex(home: a.folder(home: home)) else { return nil }
            u.seat = a.number == 1 ? "Codex" : a.id
            return u
        }
        return claude(accounts: AccountResolver.claudeAccounts(home: home)) + codexes
    }
}

/// Routing rules: One Roof's own `agent-routing/routing.json` (app Resources), or yours in ~/.config/oneroof/agent-routing/ (see AEFolder).
public struct RoutingPolicy: Sendable {
    public struct Choice: Equatable, Sendable { public var agent: AgentKind; public var model: String? }
    public var kinds: [String: [Choice]]
    public var skipFiveHour: Double
    public var skipSevenDay: Double

    public static let builtIn = RoutingPolicy(kinds: [
        "research": [.init(agent: .kimi), .init(agent: .agy), .init(agent: .claude, model: "sonnet")],
        "code": [.init(agent: .claude, model: "opus"), .init(agent: .codex), .init(agent: .claude, model: "sonnet")],
        "review": [.init(agent: .codex), .init(agent: .claude, model: "sonnet")],
        "docs": [.init(agent: .kimi), .init(agent: .claude, model: "sonnet")],
    ], skipFiveHour: 90, skipSevenDay: 95)

    public init(kinds: [String: [Choice]], skipFiveHour: Double, skipSevenDay: Double) {
        self.kinds = kinds; self.skipFiveHour = skipFiveHour; self.skipSevenDay = skipSevenDay
    }

    public static func load(agenticEngineering: String = AEFolder.resolve(setting: "").path) -> RoutingPolicy {
        guard let f = AEFolder.routingFile(agenticEngineering, "routing.json"),
              let d = FileManager.default.contents(atPath: f),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return builtIn }
        var kinds: [String: [Choice]] = [:]
        for (k, v) in j["kinds"] as? [String: Any] ?? [:] {
            kinds[k] = (v as? [[String: Any]] ?? []).compactMap { c in
                guard let a = (c["agent"] as? String).flatMap({ AgentKind(rawValue: $0) }) else { return nil }
                return Choice(agent: a, model: c["model"] as? String)
            }
        }
        let skip = j["skip_above"] as? [String: Any] ?? [:]
        return RoutingPolicy(kinds: kinds.isEmpty ? builtIn.kinds : kinds,
                             skipFiveHour: (skip["five_hour"] as? NSNumber)?.doubleValue ?? 90,
                             skipSevenDay: (skip["seven_day"] as? NSNumber)?.doubleValue ?? 95)
    }
}

/// A routing suggestion with the reason shown to the owner.
public struct RouteSuggestion: Equatable, Sendable {
    public var agent: AgentKind
    public var account: String?
    public var model: String?
    public var reason: String
}

public enum Router {
    /// Rules first (kind → ordered choices, reordered by budget), then capacity (skip seats near their limit; pick the
    /// emptier Claude seat). `avoid` keeps a review off the vendor family of the agent that wrote the code. `claudeSeats` are the Claude
    /// accounts on this Mac; a seat that does not exist is never suggested.
    public static func suggest(kind: String?, budget: String = "normal", usage: [SeatUsage], policy: RoutingPolicy,
                               avoid: AgentKind? = nil,
                               claudeSeats: [String] = AccountResolver.claudeAccounts(),
                               now: Date = Date()) -> RouteSuggestion {
        let k = (kind ?? "code").lowercased()
        var choices = policy.kinds[k] ?? policy.kinds["code"] ?? RoutingPolicy.builtIn.kinds["code"]!
        if budget == "light" {
            choices = choices.filter { !($0.agent == .claude && $0.model == "opus") } + choices.filter { $0.agent == .claude && $0.model == "opus" }
        } else if budget == "max", ["design", "code", "review"].contains(k) {
            choices = choices.filter { $0.agent == .claude && $0.model == "opus" } + choices.filter { !($0.agent == .claude && $0.model == "opus") }
            if !choices.contains(where: { $0.agent == .claude && $0.model == "opus" }) { choices.insert(.init(agent: .claude, model: "opus"), at: 0) }
        }
        func seat(_ name: String) -> SeatUsage? {
            usage.first { $0.seat == name && !$0.isStale(now: now) }?.pruningExpiredWindows(at: now)
        }
        func full(_ u: SeatUsage?) -> Bool {
            guard let u else { return false }
            return (u.fiveHour ?? 0) >= policy.skipFiveHour || (u.sevenDay ?? 0) >= policy.skipSevenDay
        }
        var skipped: [String] = []
        for c in choices where avoid.map({ c.agent.vendorFamily != $0.vendorFamily }) ?? true {
            switch c.agent {
            case .claude:
                let available = claudeSeats.isEmpty ? ["Claude1"] : claudeSeats
                let seats = available.filter { !full(seat($0)) }
                guard !seats.isEmpty else {
                    skipped.append(available.count > 1 ? "both Claude seats near their limit" : "Claude near its limit"); continue
                }
                let pick = seats.min { (seat($0)?.fiveHour ?? 0) < (seat($1)?.fiveHour ?? 0) } ?? "Claude1"
                let use = seat(pick)?.fiveHour.map { " (\(Int($0))% of its 5-hour window)" } ?? ""
                return RouteSuggestion(agent: .claude, account: pick, model: c.model,
                                       reason: "\(k) → Claude\(c.model.map { " \($0)" } ?? "") on \(pick)\(use)" + note(skipped))
            case .codex where full(seat("Codex")):
                skipped.append("Codex near its limit"); continue
            default:
                let use = c.agent == .codex ? seat("Codex")?.fiveHour.map { " (\(Int($0))% of 5 h)" } ?? "" : ""
                return RouteSuggestion(agent: c.agent, account: nil, model: c.model,
                                       reason: "\(k) → \(c.agent.displayName)\(use)" + note(skipped))
            }
        }
        return RouteSuggestion(agent: .claude, account: "Claude1", model: nil, reason: "no rule fits \(k); default Claude1" + note(skipped))
    }

    static func note(_ skipped: [String]) -> String { skipped.isEmpty ? "" : " · skipped: " + skipped.joined(separator: ", ") }
}

/// A role: a skill from the bundled deck plus the agent that should run it, read from One Roof's routing rules
/// (`agent-routing/roles.json`, see AEFolder.routingFile).
public struct Role: Identifiable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var skill: String
    public var kind: String
    public var agent: AgentKind
    public var model: String?
    public var opening: String

    /// The opening message with {repo} and {workstream} filled in.
    public func opening(repo: String, workstream: String?) -> String {
        opening.replacingOccurrences(of: "{repo}", with: repo).replacingOccurrences(of: "{workstream}", with: workstream ?? "the current work")
    }

    public static func load(agenticEngineering: String = AEFolder.resolve(setting: "").path) -> [Role] {
        guard let f = AEFolder.routingFile(agenticEngineering, "roles.json"),
              let d = FileManager.default.contents(atPath: f),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return [] }
        return (j["roles"] as? [[String: Any]] ?? []).compactMap { r in
            guard let id = r["id"] as? String, let title = r["title"] as? String, let skill = r["skill"] as? String,
                  let agent = (r["agent"] as? String).flatMap({ AgentKind(rawValue: $0) }) else { return nil }
            return Role(id: id, title: title, skill: skill, kind: r["kind"] as? String ?? "code", agent: agent,
                        model: r["model"] as? String, opening: r["opening"] as? String ?? "Use the \(skill) skill.")
        }
    }
}

public extension AgentKind {
    /// The model vendor behind an agent; a review avoids the family that wrote the code. Gemini and Antigravity are
    /// one family (Google).
    var vendorFamily: String {
        switch self {
        case .claude: return "anthropic"
        case .codex: return "openai"
        case .gemini, .agy: return "google"
        case .kimi: return "moonshot"
        case .opencode, .goose, .hermes: return "hosted"
        case .shell: return "shell"
        }
    }
}

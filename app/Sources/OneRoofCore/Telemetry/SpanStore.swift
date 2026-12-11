import Darwin
import Foundation

/// One measurement over time (quota percent, open places, memory): name, value, when, a few labels.
public struct MetricPoint: Codable, Equatable, Sendable {
    public var name: String
    public var value: Double
    public var at: Date
    public var attributes: [String: String]
    public init(name: String, value: Double, at: Date = Date(), attributes: [String: String] = [:]) {
        self.name = name; self.value = value; self.at = at; self.attributes = attributes
    }
}

/// LAB-2994 · the local store: always on, on this Mac only. One JSON line per span in
/// `<dir>/spans-YYYY-MM-DD-<writer>.jsonl` (one file per day per process, so the app and roofd never write the same
/// file), and metrics in `metrics-YYYY-MM-DD-<writer>.jsonl`. Writes are batched: spans wait in memory until 64 are
/// queued or `flush()` runs (the Tracer flushes every 5 s). Files older than the retention are deleted.
public final class SpanStore: @unchecked Sendable {
    public let dir: String
    public let writer: String
    private let lock = NSLock()
    private var pendingSpans: [TraceSpan] = []
    private var pendingMetrics: [MetricPoint] = []
    public static let batch = 64

    public init(dir: String, writer: String) {
        self.dir = dir; self.writer = writer.replacingOccurrences(of: "/", with: "-")
    }

    /// `ONEROOF_TELEMETRY_DIR`; a test run's store folder; else `<One Roof data>/telemetry`.
    public static var defaultDir: String {
        let env = ProcessInfo.processInfo.environment
        if let d = env["ONEROOF_TELEMETRY_DIR"], !d.isEmpty { return d }
        // A test or self-test run (its own store) keeps its spans next to that store, never in the owner's.
        if let store = env["ONEROOF_STORE"], !store.isEmpty { return (store as NSString).deletingLastPathComponent + "/telemetry" }
        return Workspace.appSupport + "/telemetry"
    }

    static let day: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = .current; f.dateFormat = "yyyy-MM-dd"; return f
    }()
    static func encoder() -> JSONEncoder { let e = JSONEncoder(); e.dateEncodingStrategy = .millisecondsSince1970; e.outputFormatting = [.sortedKeys]; return e }
    static func decoder() -> JSONDecoder { let d = JSONDecoder(); d.dateDecodingStrategy = .millisecondsSince1970; return d }

    // MARK: Write

    public func append(_ span: TraceSpan) {
        lock.lock(); pendingSpans.append(span); let full = pendingSpans.count >= Self.batch; lock.unlock()
        if full { flush() }
    }

    public func append(_ point: MetricPoint) {
        lock.lock(); pendingMetrics.append(point); let full = pendingMetrics.count >= Self.batch; lock.unlock()
        if full { flush() }
    }

    public var pendingCount: Int { lock.lock(); defer { lock.unlock() }; return pendingSpans.count + pendingMetrics.count }

    /// Write what is queued (grouped by the day each span started).
    public func flush() {
        lock.lock(); let spans = pendingSpans, metrics = pendingMetrics; pendingSpans = []; pendingMetrics = []; lock.unlock()
        guard !spans.isEmpty || !metrics.isEmpty else { return }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let e = Self.encoder()
        for (d, list) in Dictionary(grouping: spans, by: { Self.day.string(from: $0.start) }) {
            write(list.compactMap { try? e.encode($0) }, to: "\(dir)/spans-\(d)-\(writer).jsonl")
        }
        for (d, list) in Dictionary(grouping: metrics, by: { Self.day.string(from: $0.at) }) {
            write(list.compactMap { try? e.encode($0) }, to: "\(dir)/metrics-\(d)-\(writer).jsonl")
        }
    }

    /// One `write` with O_APPEND per batch, so processes sharing a file (roofd's holders) never interleave lines.
    private func write(_ lines: [Data], to path: String) {
        var blob = Data()
        for l in lines { blob.append(l); blob.append(0x0A) }
        let fd = open(path, O_WRONLY | O_APPEND | O_CREAT, 0o600)
        guard fd >= 0 else { return }
        blob.withUnsafeBytes { _ = Darwin.write(fd, $0.baseAddress, $0.count) }
        close(fd)
    }

    // MARK: Read

    /// Every span file whose day is on or after `since`'s day (any writer).
    func files(prefix: String, since: Date) -> [String] {
        let first = Self.day.string(from: since)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []
        return names.filter { $0.hasPrefix(prefix + "-") && $0.hasSuffix(".jsonl") }
            .filter { String($0.dropFirst(prefix.count + 1).prefix(10)) >= first }
            .sorted().map { dir + "/" + $0 }
    }

    /// Spans that started at or after `since` (what is still queued included), oldest first.
    public func spans(since: Date) -> [TraceSpan] {
        let d = Self.decoder()
        var out: [TraceSpan] = []
        for f in files(prefix: "spans", since: since) {
            guard let data = FileManager.default.contents(atPath: f) else { continue }
            for line in data.split(separator: 0x0A) { if let s = try? d.decode(TraceSpan.self, from: Data(line)), s.start >= since { out.append(s) } }
        }
        lock.lock(); out += pendingSpans.filter { $0.start >= since }; lock.unlock()
        return out.sorted { $0.start < $1.start }
    }

    public func metrics(since: Date, name: String? = nil) -> [MetricPoint] {
        let d = Self.decoder()
        var out: [MetricPoint] = []
        for f in files(prefix: "metrics", since: since) {
            guard let data = FileManager.default.contents(atPath: f) else { continue }
            for line in data.split(separator: 0x0A) {
                if let p = try? d.decode(MetricPoint.self, from: Data(line)), p.at >= since, name == nil || p.name == name { out.append(p) }
            }
        }
        lock.lock(); out += pendingMetrics.filter { $0.at >= since && (name == nil || $0.name == name) }; lock.unlock()
        return out.sorted { $0.at < $1.at }
    }

    // MARK: Retention and clear (LAB-2998)

    /// Delete span and metric files from days before `days` ago. Returns how many files went.
    @discardableResult
    public func prune(days: Int, now: Date = Date()) -> Int {
        let cut = Self.day.string(from: now.addingTimeInterval(-Double(max(1, days)) * 86_400))
        var n = 0
        for name in (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [] {
            for p in ["spans-", "metrics-"] where name.hasPrefix(p) && name.hasSuffix(".jsonl") {
                if String(name.dropFirst(p.count).prefix(10)) < cut { try? FileManager.default.removeItem(atPath: dir + "/" + name); n += 1 }
            }
        }
        return n
    }

    /// Clear all: every span, metric and the agent-trace cache (settings stay).
    public func clearAll() {
        lock.lock(); pendingSpans = []; pendingMetrics = []; lock.unlock()
        for name in (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [] where name != "settings.json" {
            try? FileManager.default.removeItem(atPath: dir + "/" + name)
        }
    }

    /// Bytes on disk (Trace › Settings shows it).
    public func bytesOnDisk() -> Int {
        ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).reduce(0) {
            $0 + (((try? FileManager.default.attributesOfItem(atPath: dir + "/" + $1))?[.size] as? Int) ?? 0)
        }
    }
}

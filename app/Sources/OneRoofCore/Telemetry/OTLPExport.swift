import Foundation

/// LAB-2993 · optional export to a self-hosted Langfuse over OTLP/HTTP with a JSON body: `POST <base>/api/public/otel/v1/traces`,
/// `Authorization: Basic base64(<public key>:<secret key>)`. Off by default; when on, payloads stay home unless the owner
/// also turns on "send payloads" (they are redacted either way, because only redacted spans are ever stored).
public enum OTLPTrace {
    public static let scope = "one-roof"

    static func kind(_ k: SpanKind) -> Int { switch k { case .internal: return 1; case .server: return 2; case .client: return 3 } }
    static func status(_ s: SpanStatus) -> Int { switch s.code { case .unset: return 0; case .ok: return 1; case .error: return 2 } }
    static func nanos(_ d: Date) -> String { String(UInt64(max(0, d.timeIntervalSince1970) * 1_000_000_000)) }

    static func value(_ v: SpanValue) -> [String: Any] {
        switch v {
        case .string(let s): return ["stringValue": s]
        case .int(let i): return ["intValue": String(i)]   // OTLP/JSON: 64-bit integers are strings
        case .double(let d): return ["doubleValue": d]
        case .bool(let b): return ["boolValue": b]
        }
    }

    /// The attributes as sent: payloads only with `payloads`, and mapped to the names Langfuse reads (`input.value`).
    static func attributes(_ s: TraceSpan, payloads: Bool) -> [[String: Any]] {
        var a = s.attributes
        let input = a.removeValue(forKey: SpanKeys.input), output = a.removeValue(forKey: SpanKeys.output)
        if payloads {
            if let input { a["input.value"] = input }
            if let output { a["output.value"] = output }
        }
        a["oneroof.source"] = .string(s.source.rawValue)
        return a.keys.sorted().map { ["key": $0, "value": value(a[$0]!)] }
    }

    /// An ExportTraceServiceRequest (OTLP/JSON): one resource per source (One Roof, roofd, agents, studio).
    public static func payload(_ spans: [TraceSpan], version: String, payloads: Bool) -> Data {
        let bySource = Dictionary(grouping: spans, by: \.source)
        let resources: [[String: Any]] = SpanSource.allCases.compactMap { src in
            guard let list = bySource[src], !list.isEmpty else { return nil }
            let service: [[String: Any]] = [
                ["key": "service.name", "value": ["stringValue": "one-roof-\(src.rawValue)"]],
                ["key": "service.version", "value": ["stringValue": version]],
            ]
            let out: [[String: Any]] = list.map { s in
                var d: [String: Any] = [
                    "traceId": s.traceId, "spanId": s.spanId, "name": s.name, "kind": kind(s.kind),
                    "startTimeUnixNano": nanos(s.start), "endTimeUnixNano": nanos(s.end),
                    "attributes": attributes(s, payloads: payloads),
                    "status": ["code": status(s.status)].merging(s.status.message.map { ["message": $0] } ?? [:]) { a, _ in a },
                ]
                if let p = s.parentSpanId { d["parentSpanId"] = p }
                return d
            }
            return ["resource": ["attributes": service], "scopeSpans": [["scope": ["name": scope, "version": version], "spans": out]]]
        }
        return (try? JSONSerialization.data(withJSONObject: ["resourceSpans": resources], options: [.sortedKeys])) ?? Data()
    }

    public static func authorization(publicKey: String, secretKey: String) -> String {
        "Basic " + Data("\(publicKey):\(secretKey)".utf8).base64EncodedString()
    }

    public static func request(_ spans: [TraceSpan], settings: ExportSettings, secretKey: String, version: String) -> URLRequest? {
        guard let url = settings.tracesURL, !settings.publicKey.isEmpty, !secretKey.isEmpty else { return nil }
        var r = URLRequest(url: url, timeoutInterval: 20)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue(authorization(publicKey: settings.publicKey, secretKey: secretKey), forHTTPHeaderField: "Authorization")
        r.httpBody = payload(spans, version: version, payloads: settings.sendPayloads)
        return r
    }

    /// Why export cannot run, in words for Trace › Settings (nil: ready).
    public static func problem(_ s: ExportSettings, hasSecret: Bool) -> String? {
        if s.baseURL.trimmingCharacters(in: .whitespaces).isEmpty { return "Give the Langfuse address (for example http://localhost:3000)." }
        if s.tracesURL == nil { return "The address must start with http:// or https://." }
        if s.publicKey.isEmpty { return "Give the public key (pk-lf-…)." }
        if !hasSecret { return "Give the secret key (sk-lf-…); it is kept in the Keychain." }
        return nil
    }
}

/// Sends spans in batches and remembers which spans went (ids only), so a span is exported once.
public final class OTLPExporter: @unchecked Sendable {
    public struct Result: Equatable, Sendable {
        public var sent: Int
        public var status: Int?
        public var error: String?
        public var ok: Bool { error == nil && (status.map { (200..<300).contains($0) } ?? false) }
    }
    public static let batch = 500
    public let dir: String
    private let lock = NSLock()
    private var sent: Set<String>
    private let session: URLSession

    public init(dir: String = SpanStore.defaultDir, session: URLSession = .shared) {
        self.dir = dir; self.session = session
        let ids = (FileManager.default.contents(atPath: dir + "/export-sent.json")).flatMap { try? JSONDecoder().decode([String].self, from: $0) } ?? []
        sent = Set(ids)
    }

    public func unsent(_ spans: [TraceSpan]) -> [TraceSpan] { lock.lock(); defer { lock.unlock() }; return spans.filter { !sent.contains($0.id) } }

    func mark(_ spans: [TraceSpan]) {
        lock.lock(); spans.forEach { sent.insert($0.id) }
        // Keep the newest 50 000 ids; older spans are past retention anyway.
        let ids = Array(sent.suffix(50_000)); lock.unlock()
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(ids) { try? d.write(to: URL(fileURLWithPath: dir + "/export-sent.json"), options: .atomic) }
    }

    /// Send the spans not sent yet, in batches. Calls back once with the total (on a background queue).
    public func export(_ spans: [TraceSpan], settings: ExportSettings, secretKey: String, version: String, done: @escaping @Sendable (Result) -> Void) {
        let todo = unsent(spans)
        guard !todo.isEmpty else { done(Result(sent: 0, status: 200, error: nil)); return }
        let batches = stride(from: 0, to: todo.count, by: Self.batch).map { Array(todo[$0..<min($0 + Self.batch, todo.count)]) }
        func next(_ i: Int, _ total: Int) {
            guard i < batches.count else { done(Result(sent: total, status: 200, error: nil)); return }
            guard let req = OTLPTrace.request(batches[i], settings: settings, secretKey: secretKey, version: version) else {
                done(Result(sent: total, status: nil, error: OTLPTrace.problem(settings, hasSecret: !secretKey.isEmpty) ?? "not set up")); return
            }
            session.dataTask(with: req) { data, resp, err in
                let code = (resp as? HTTPURLResponse)?.statusCode
                if let err { done(Result(sent: total, status: code, error: err.localizedDescription)); return }
                guard let code, (200..<300).contains(code) else {
                    let body = data.map { String(decoding: $0.prefix(200), as: UTF8.self) } ?? ""
                    done(Result(sent: total, status: code, error: "HTTP \(code ?? 0) \(body)")); return
                }
                self.mark(batches[i])
                next(i + 1, total + batches[i].count)
            }.resume()
        }
        next(0, 0)
    }

    /// Forget what went (after Clear all, or a new Langfuse address).
    public func reset() {
        lock.lock(); sent = []; lock.unlock()
        try? FileManager.default.removeItem(atPath: dir + "/export-sent.json")
    }
}

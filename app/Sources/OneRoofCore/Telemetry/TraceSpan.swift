import Foundation

// LAB-2965 · Observability (decision: docs/decisions/20261210_07_observability-trace-model.md). One Roof records what
// it and the agents do as OpenTelemetry-shaped spans: a trace id (32 hex), a span id (16 hex), a parent, a name, start
// and end, a status, and attributes named after the OpenTelemetry GenAI semantic conventions where one exists
// (`gen_ai.*`), and `oneroof.*` otherwise. The spans live on this Mac (SpanStore); export to a self-hosted Langfuse
// over OTLP is optional and off by default (OTLPExport).

/// One attribute value (the OTLP AnyValue kinds One Roof uses).
public enum SpanValue: Codable, Equatable, Hashable, Sendable, CustomStringConvertible {
    case string(String), int(Int), double(Double), bool(Bool)

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let i = try? c.decode(Int.self) { self = .int(i) }
        else if let d = try? c.decode(Double.self) { self = .double(d) }
        else { self = .string(try c.decode(String.self)) }
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self { case .string(let s): try c.encode(s); case .int(let i): try c.encode(i); case .double(let d): try c.encode(d); case .bool(let b): try c.encode(b) }
    }
    public var description: String {
        switch self { case .string(let s): return s; case .int(let i): return String(i); case .double(let d): return String(d); case .bool(let b): return b ? "true" : "false" }
    }
    public var int: Int? { if case .int(let i) = self { return i }; if case .double(let d) = self { return Int(d) }; return nil }
    public var double: Double? { if case .double(let d) = self { return d }; if case .int(let i) = self { return Double(i) }; return nil }
    public var string: String? { if case .string(let s) = self { return s }; return nil }
}

extension SpanValue: ExpressibleByStringLiteral, ExpressibleByIntegerLiteral, ExpressibleByFloatLiteral, ExpressibleByBooleanLiteral {
    public init(stringLiteral v: String) { self = .string(v) }
    public init(integerLiteral v: Int) { self = .int(v) }
    public init(floatLiteral v: Double) { self = .double(v) }
    public init(booleanLiteral v: Bool) { self = .bool(v) }
}

/// What produced a span: the app, roofd, an agent's transcript, a studio system (Factory, Experiments, Tools).
public enum SpanSource: String, Codable, CaseIterable, Sendable {
    case app, roofd, agent, studio
    public var title: String {
        switch self { case .app: return "One Roof"; case .roofd: return "roofd"; case .agent: return "Agents"; case .studio: return "Studio" }
    }
}

/// OTel span kind (the ones used here).
public enum SpanKind: String, Codable, Sendable { case `internal`, client, server }

public struct SpanStatus: Codable, Equatable, Sendable {
    public enum Code: String, Codable, Sendable { case unset, ok, error }
    public var code: Code
    public var message: String?
    public init(_ code: Code = .unset, _ message: String? = nil) { self.code = code; self.message = message }
    public static let ok = SpanStatus(.ok)
    public static func error(_ m: String?) -> SpanStatus { SpanStatus(.error, m) }
}

/// The parent a new span hangs under.
public struct SpanContext: Codable, Equatable, Hashable, Sendable {
    public var traceId: String
    public var spanId: String
    public init(traceId: String, spanId: String) { self.traceId = traceId; self.spanId = spanId }
}

public struct TraceSpan: Codable, Equatable, Identifiable, Sendable {
    public var traceId: String
    public var spanId: String
    public var parentSpanId: String?
    public var name: String
    public var kind: SpanKind
    public var source: SpanSource
    public var start: Date
    public var end: Date
    public var status: SpanStatus
    public var attributes: [String: SpanValue]

    public var id: String { traceId + "/" + spanId }
    public var context: SpanContext { SpanContext(traceId: traceId, spanId: spanId) }
    public var duration: TimeInterval { max(0, end.timeIntervalSince(start)) }
    public var isError: Bool { status.code == .error }

    public init(traceId: String, spanId: String, parentSpanId: String? = nil, name: String, kind: SpanKind = .internal,
                source: SpanSource, start: Date, end: Date, status: SpanStatus = SpanStatus(), attributes: [String: SpanValue] = [:]) {
        self.traceId = traceId; self.spanId = spanId; self.parentSpanId = parentSpanId; self.name = name; self.kind = kind
        self.source = source; self.start = start; self.end = end; self.status = status; self.attributes = attributes
    }

    public subscript(_ key: String) -> SpanValue? { attributes[key] }
    public var costUSD: Double? { attributes[SpanKeys.costUSD]?.double }
}

/// Attribute names. `gen_ai.*` follow the OpenTelemetry GenAI semantic conventions; `oneroof.*` are One Roof's own.
public enum SpanKeys {
    // OpenTelemetry GenAI semantic conventions
    public static let system = "gen_ai.system"                         // anthropic · openai · moonshot
    public static let operation = "gen_ai.operation.name"              // chat · execute_tool · invoke_agent
    public static let requestModel = "gen_ai.request.model"
    public static let responseModel = "gen_ai.response.model"
    public static let inputTokens = "gen_ai.usage.input_tokens"
    public static let outputTokens = "gen_ai.usage.output_tokens"
    public static let toolName = "gen_ai.tool.name"
    public static let toolCallId = "gen_ai.tool.call.id"
    public static let agentName = "gen_ai.agent.name"
    public static let conversationId = "gen_ai.conversation.id"
    public static let errorType = "error.type"
    // One Roof
    public static let cacheRead = "oneroof.usage.cache_read_tokens"
    public static let cacheWrite = "oneroof.usage.cache_write_tokens"
    public static let costUSD = "oneroof.cost_usd"
    public static let costEstimated = "oneroof.cost_estimated"
    public static let account = "oneroof.account"
    public static let agent = "oneroof.agent"                          // claude · codex · kimi
    public static let cwd = "oneroof.cwd"
    public static let place = "oneroof.place"
    public static let session = "oneroof.session"
    public static let toolSystem = "oneroof.tool.system"               // claude · codex · factory · experiments · one-roof
    public static let input = "oneroof.payload.input"                  // redacted, truncated
    public static let output = "oneroof.payload.output"                // redacted, truncated
    public static let resultBytes = "oneroof.tool.result_bytes"
    public static let redactions = "oneroof.redactions"
    public static let transcript = "oneroof.transcript"
}

public enum SpanIds {
    public static func trace() -> String { hex(16) }
    public static func span() -> String { hex(8) }
    static func hex(_ bytes: Int) -> String {
        var g = SystemRandomNumberGenerator()
        return (0..<bytes).map { _ in String(format: "%02x", UInt8.random(in: 0...255, using: &g)) }.joined()
    }
    /// A stable id from a string (transcripts: the same session gives the same trace every time it is read).
    public static func stable(_ s: String, bytes: Int) -> String {
        // FNV-1a 64, repeated with a counter for longer ids: stable across runs, not cryptographic.
        var out = ""
        var round: UInt64 = 0
        while out.count < bytes * 2 {
            var h: UInt64 = 0xcbf29ce484222325 ^ round
            for b in s.utf8 { h ^= UInt64(b); h = h &* 0x100000001b3 }
            out += String(format: "%016llx", h)
            round += 1
        }
        let id = String(out.prefix(bytes * 2))
        return id.allSatisfy { $0 == "0" } ? String(repeating: "1", count: bytes * 2) : id
    }
}

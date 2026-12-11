import Foundation

// LAB-2994 / LAB-2996 · the span API. Every lane records through `Tracer.shared`:
//
//   let s = Tracer.shared.begin("factory.run", source: .studio, attributes: ["oneroof.recipe": "maker-checker"])
//   … s.set("oneroof.rounds", 2) … s.end()                                  // or s.end(error: "budget used up")
//
//   Tracer.shared.toolCall(TracedToolCall(system: "factory", tool: "swift test", arguments: "--filter X",
//                                   result: output, start: t0, end: Date(), error: nil, parent: s.context))
//
// Spans are redacted, sampled and batched before they reach the local store (SpanStore). Cheap: a span is a struct
// appended to an in-memory queue; the file write happens every 5 s or every 64 spans, off the caller's thread.

/// A span that is open. `end` records it (once).
public final class SpanHandle: @unchecked Sendable {
    public let context: SpanContext
    private let lock = NSLock()
    private var span: TraceSpan
    private var ended = false
    private weak var tracer: Tracer?

    init(span: TraceSpan, tracer: Tracer) { self.span = span; self.context = span.context; self.tracer = tracer }

    public func set(_ key: String, _ value: SpanValue) { lock.lock(); span.attributes[key] = value; lock.unlock() }
    public func rename(_ name: String) { lock.lock(); span.name = name; lock.unlock() }

    public func end(at: Date = Date(), error: String? = nil) {
        lock.lock()
        guard !ended else { lock.unlock(); return }
        ended = true
        span.end = max(at, span.start)
        span.status = error.map { SpanStatus.error($0) } ?? .ok
        if let error { span.attributes[SpanKeys.errorType] = .string(String(error.prefix(80))) }
        let s = span
        lock.unlock()
        tracer?.record(s)
    }
}

/// LAB-2996 · one tool call, the same shape for an agent's tool (from its transcript) and a studio system's step
/// (Factory, Experiments, Tools). `system` says who called it, `tool` what was called.
public struct TracedToolCall: Sendable {
    public var system: String
    public var tool: String
    public var arguments: String?
    public var result: String?
    public var resultBytes: Int?
    public var start: Date
    public var end: Date
    public var error: String?
    public var parent: SpanContext?
    public var source: SpanSource
    public var costUSD: Double?
    public var callId: String?
    public var attributes: [String: SpanValue]

    public init(system: String, tool: String, arguments: String? = nil, result: String? = nil, resultBytes: Int? = nil,
                start: Date, end: Date = Date(), error: String? = nil, parent: SpanContext? = nil, source: SpanSource = .studio,
                costUSD: Double? = nil, callId: String? = nil, attributes: [String: SpanValue] = [:]) {
        self.system = system; self.tool = tool; self.arguments = arguments; self.result = result; self.resultBytes = resultBytes
        self.start = start; self.end = end; self.error = error; self.parent = parent; self.source = source; self.costUSD = costUSD
        self.callId = callId; self.attributes = attributes
    }

    /// The span this call becomes: `execute_tool <tool>` (the GenAI convention's operation name).
    public func span(traceId: String? = nil, spanId: String? = nil) -> TraceSpan {
        var a = attributes
        a[SpanKeys.operation] = "execute_tool"
        a[SpanKeys.toolName] = .string(tool)
        a[SpanKeys.toolSystem] = .string(system)
        if let callId { a[SpanKeys.toolCallId] = .string(callId) }
        if let arguments { a[SpanKeys.input] = .string(arguments) }
        if let result { a[SpanKeys.output] = .string(result) }
        if let b = resultBytes ?? result.map({ $0.utf8.count }) { a[SpanKeys.resultBytes] = .int(b) }
        if let costUSD { a[SpanKeys.costUSD] = .double(costUSD) }
        if let error { a[SpanKeys.errorType] = .string(String(error.prefix(80))) }
        return TraceSpan(traceId: traceId ?? parent?.traceId ?? SpanIds.trace(), spanId: spanId ?? SpanIds.span(), parentSpanId: parent?.spanId,
                    name: "execute_tool \(tool)", kind: .client, source: source, start: start, end: max(end, start),
                    status: error.map { SpanStatus.error($0) } ?? .ok, attributes: a)
    }
}

public final class Tracer: @unchecked Sendable {
    /// The process's tracer: the app's by default; roofd calls `Tracer.configure(writer: "roofd", source: .roofd)`.
    public private(set) static var shared = Tracer(store: SpanStore(dir: SpanStore.defaultDir, writer: "app"), source: .app)

    public static func configure(writer: String, source: SpanSource, dir: String = SpanStore.defaultDir) {
        shared = Tracer(store: SpanStore(dir: dir, writer: writer), source: source)
    }

    public let store: SpanStore
    public let source: SpanSource
    private let lock = NSLock()
    private var settings: TelemetrySettings
    private var redactor: Redactor
    private var flushScheduled = false
    /// Called for every recorded span (after redaction), on the recording thread. The app hangs alerts and export here.
    private var observers: [@Sendable (TraceSpan) -> Void] = []
    public func observe(_ f: @escaping @Sendable (TraceSpan) -> Void) { lock.lock(); observers.append(f); lock.unlock() }
    /// Off in a test or when the owner turns recording off for a run (ONEROOF_TELEMETRY=0).
    public var enabled: Bool

    public init(store: SpanStore, source: SpanSource, settings: TelemetrySettings? = nil) {
        self.store = store; self.source = source
        let s = settings ?? TelemetrySettings.load(dir: store.dir)
        self.settings = s; self.redactor = Redactor(s.redaction)
        self.enabled = ProcessInfo.processInfo.environment["ONEROOF_TELEMETRY"] != "0"
    }

    public var currentSettings: TelemetrySettings { lock.lock(); defer { lock.unlock() }; return settings }

    public func update(_ s: TelemetrySettings) {
        lock.lock(); settings = s; redactor = Redactor(s.redaction); lock.unlock()
        s.save(dir: store.dir)
    }

    public var redaction: Redactor { lock.lock(); defer { lock.unlock() }; return redactor }

    // MARK: Spans

    /// Open a span. With no parent it starts a new trace.
    public func begin(_ name: String, source: SpanSource? = nil, parent: SpanContext? = nil, kind: SpanKind = .internal,
                      at: Date = Date(), attributes: [String: SpanValue] = [:]) -> SpanHandle {
        let s = TraceSpan(traceId: parent?.traceId ?? SpanIds.trace(), spanId: SpanIds.span(), parentSpanId: parent?.spanId, name: name,
                     kind: kind, source: source ?? self.source, start: at, end: at, attributes: attributes)
        return SpanHandle(span: s, tracer: self)
    }

    /// Run `body` inside a span; a thrown error ends the span as an error and is rethrown.
    @discardableResult
    public func span<T>(_ name: String, source: SpanSource? = nil, parent: SpanContext? = nil,
                        attributes: [String: SpanValue] = [:], _ body: (SpanHandle) throws -> T) rethrows -> T {
        let h = begin(name, source: source, parent: parent, attributes: attributes)
        do { let v = try body(h); h.end(); return v } catch { h.end(error: String(describing: error)); throw error }
    }

    /// A span that already happened (start and end known), e.g. a place that took 180 ms to open.
    @discardableResult
    public func event(_ name: String, source: SpanSource? = nil, parent: SpanContext? = nil, start: Date, end: Date = Date(),
                      error: String? = nil, attributes: [String: SpanValue] = [:]) -> SpanContext {
        let s = TraceSpan(traceId: parent?.traceId ?? SpanIds.trace(), spanId: SpanIds.span(), parentSpanId: parent?.spanId, name: name,
                     source: source ?? self.source, start: start, end: max(end, start),
                     status: error.map { SpanStatus.error($0) } ?? .ok, attributes: attributes)
        record(s)
        return s.context
    }

    /// LAB-2996 · record one tool call; returns its span's context (to hang nested calls under it).
    @discardableResult
    public func toolCall(_ c: TracedToolCall) -> SpanContext {
        let s = c.span()
        record(s)
        return s.context
    }

    /// Redact, sample, queue. Spans from transcripts are not recorded here (they are rebuilt from the files).
    public func record(_ span: TraceSpan) {
        guard enabled else { return }
        lock.lock(); let r = redactor, rate = settings.sampleRate, obs = observers; lock.unlock()
        guard Self.keep(span, rate: rate) else { return }
        var s = span
        r.apply(&s)
        store.append(s)
        for o in obs { o(s) }
        scheduleFlush()
    }

    public func metric(_ name: String, _ value: Double, at: Date = Date(), attributes: [String: String] = [:]) {
        guard enabled else { return }
        store.append(MetricPoint(name: name, value: value, at: at, attributes: attributes))
        scheduleFlush()
    }

    /// Head sampling by trace: a trace is kept or dropped whole. Errors, agent, studio and tool spans are always kept.
    public static func keep(_ s: TraceSpan, rate: Double) -> Bool {
        if rate >= 1 || s.isError || s.source == .agent || s.source == .studio || s.attributes[SpanKeys.toolName] != nil { return true }
        if rate <= 0 { return false }
        let h = UInt64(s.traceId.prefix(8), radix: 16) ?? 0
        return Double(h) / Double(UInt32.max) < rate
    }

    private func scheduleFlush() {
        lock.lock()
        if flushScheduled { lock.unlock(); return }
        flushScheduled = true
        lock.unlock()
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self else { return }
            self.lock.lock(); self.flushScheduled = false; self.lock.unlock()
            self.store.flush()
        }
    }

    /// Write what is queued now (at quit, and in tests).
    public func flush() { store.flush() }
}

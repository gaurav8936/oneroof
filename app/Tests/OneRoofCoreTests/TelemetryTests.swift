import XCTest
@testable import OneRoofCore

/// LAB-2994 / 2995 / 2996 / 2998 · the span model, the local store, the tracer API, redaction and transcripts → spans.
final class TelemetryTests: XCTestCase {
    var dir: String!

    override func setUp() {
        dir = NSTemporaryDirectory() + "oneroof-telemetry-\(UUID().uuidString)"
    }
    override func tearDown() { try? FileManager.default.removeItem(atPath: dir) }

    func tracer(_ s: TelemetrySettings = TelemetrySettings()) -> Tracer {
        let t = Tracer(store: SpanStore(dir: dir, writer: "test"), source: .app, settings: s)
        t.enabled = true
        return t
    }

    // MARK: Ids and values

    func test_ids_areOTelSized() {
        XCTAssertEqual(SpanIds.trace().count, 32)
        XCTAssertEqual(SpanIds.span().count, 16)
        XCTAssertEqual(SpanIds.stable("x", bytes: 16), SpanIds.stable("x", bytes: 16))
        XCTAssertNotEqual(SpanIds.stable("x", bytes: 8), SpanIds.stable("y", bytes: 8))
        XCTAssertTrue(SpanIds.stable("x", bytes: 16).allSatisfy(\.isHexDigit))
    }

    func test_values_roundTrip() throws {
        let a: [String: SpanValue] = ["s": "x", "i": 3, "d": 1.5, "b": true]
        let back = try JSONDecoder().decode([String: SpanValue].self, from: JSONEncoder().encode(a))
        XCTAssertEqual(back, a)
    }

    // MARK: Store

    func test_store_batchesAndReadsBack() {
        let store = SpanStore(dir: dir, writer: "test")
        let now = Date()
        for i in 0..<3 { store.append(TraceSpan(traceId: SpanIds.trace(), spanId: SpanIds.span(), name: "s\(i)", source: .app, start: now, end: now)) }
        XCTAssertEqual(store.pendingCount, 3, "nothing written before the batch fills or flush runs")
        XCTAssertEqual(store.spans(since: now.addingTimeInterval(-1)).count, 3, "queued spans are readable")
        store.flush()
        XCTAssertEqual(store.pendingCount, 0)
        XCTAssertEqual(SpanStore(dir: dir, writer: "other").spans(since: now.addingTimeInterval(-1)).map(\.name), ["s0", "s1", "s2"])
    }

    func test_store_fullBatchWritesItself() {
        let store = SpanStore(dir: dir, writer: "test")
        for _ in 0..<SpanStore.batch { store.append(TraceSpan(traceId: "a", spanId: "b", name: "n", source: .app, start: Date(), end: Date())) }
        XCTAssertEqual(store.pendingCount, 0)
    }

    func test_store_pruneKeepsRetention_andClearAllKeepsSettings() {
        let store = SpanStore(dir: dir, writer: "test")
        let old = Date().addingTimeInterval(-20 * 86_400)
        store.append(TraceSpan(traceId: "a", spanId: "b", name: "old", source: .app, start: old, end: old))
        store.append(TraceSpan(traceId: "a", spanId: "c", name: "new", source: .app, start: Date(), end: Date()))
        store.append(MetricPoint(name: "m", value: 1, at: old))
        store.flush()
        var s = TelemetrySettings(); s.retentionDays = 3; s.save(dir: dir)
        XCTAssertEqual(store.prune(days: 14), 2, "the old span file and the old metric file")
        XCTAssertEqual(store.spans(since: .distantPast).map(\.name), ["new"])
        store.clearAll()
        XCTAssertTrue(store.spans(since: .distantPast).isEmpty)
        XCTAssertEqual(TelemetrySettings.load(dir: dir).retentionDays, 3, "clear all keeps the settings")
    }

    // MARK: ONR-101 · spans kept forever by default

    func test_ONR101_spansKeptForeverByDefault() {
        let s = TelemetrySettings()
        XCTAssertTrue(s.keepForever)
        XCTAssertNil(s.pruneDays, "nothing to prune: the app skips SpanStore.prune")
        XCTAssertTrue(TelemetrySettings.load(dir: dir).keepForever, "no settings file: forever")
        // What a launch does with the default settings: spans and metrics from 40 days ago survive.
        let store = SpanStore(dir: dir, writer: "test")
        let old = Date().addingTimeInterval(-40 * 86_400)
        store.append(TraceSpan(traceId: "a", spanId: "b", name: "old", source: .app, start: old, end: old))
        store.append(MetricPoint(name: "m", value: 1, at: old))
        store.flush()
        if let d = TelemetrySettings.load(dir: dir).pruneDays { store.prune(days: d) }
        XCTAssertEqual(store.spans(since: .distantPast).map(\.name), ["old"])
        XCTAssertEqual(store.metrics(since: .distantPast).count, 1)
    }

    func test_ONR101_oldDefault14MovesToForever_chosenValueKept() throws {
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try #"{"retentionDays":14,"sampleRate":1}"#.write(toFile: dir + "/settings.json", atomically: true, encoding: .utf8)
        XCTAssertTrue(TelemetrySettings.load(dir: dir).keepForever, "the old default cannot be told from untouched: forever")
        try #"{"retentionDays":60}"#.write(toFile: dir + "/settings.json", atomically: true, encoding: .utf8)
        var s = TelemetrySettings.load(dir: dir)
        XCTAssertFalse(s.keepForever, "a number moved with the stepper was chosen on purpose")
        XCTAssertEqual(s.pruneDays, 60)
        // Saved after ONR-101: the explicit flag wins, even for 14.
        s.retentionDays = 14; s.save(dir: dir)
        XCTAssertEqual(TelemetrySettings.load(dir: dir).pruneDays, 14, "an explicit opt-in to 14 stays")
        s.keepForever = true; s.save(dir: dir)
        XCTAssertNil(TelemetrySettings.load(dir: dir).pruneDays)
    }

    // MARK: Tracer

    func test_tracer_beginEnd_parentChild() {
        let t = tracer()
        let root = t.begin("factory.run", source: .studio, attributes: ["oneroof.recipe": "maker-checker"])
        let child = t.begin("round 1", parent: root.context)
        child.set("oneroof.round", 1)
        child.end(error: "checker said FAIL")
        root.end()
        root.end()   // twice: recorded once
        let spans = t.store.spans(since: .distantPast)
        XCTAssertEqual(spans.count, 2)
        let c = spans.first { $0.name == "round 1" }!, r = spans.first { $0.name == "factory.run" }!
        XCTAssertEqual(c.traceId, r.traceId)
        XCTAssertEqual(c.parentSpanId, r.spanId)
        XCTAssertNil(r.parentSpanId)
        XCTAssertTrue(c.isError)
        XCTAssertEqual(c[SpanKeys.errorType], "checker said FAIL")
        XCTAssertEqual(r.source, .studio)
        XCTAssertEqual(c.source, .app)
    }

    func test_tracer_spanHelperRethrows() {
        struct Boom: Error {}
        let t = tracer()
        XCTAssertThrowsError(try t.span("x") { _ in throw Boom() })
        XCTAssertEqual(t.store.spans(since: .distantPast).first?.isError, true)
    }

    func test_toolCall_sharedShape() {
        let t = tracer()
        let parent = t.begin("experiment.run", source: .studio)
        let ctx = t.toolCall(TracedToolCall(system: "experiments", tool: "swift test", arguments: "--filter X", result: "ok", start: Date().addingTimeInterval(-2),
                                      parent: parent.context, callId: "c1"))
        parent.end()
        let s = t.store.spans(since: .distantPast).first { $0.spanId == ctx.spanId }!
        XCTAssertEqual(s.name, "execute_tool swift test")
        XCTAssertEqual(s[SpanKeys.operation], "execute_tool")
        XCTAssertEqual(s[SpanKeys.toolName], "swift test")
        XCTAssertEqual(s[SpanKeys.toolSystem], "experiments")
        XCTAssertEqual(s[SpanKeys.toolCallId], "c1")
        XCTAssertEqual(s[SpanKeys.resultBytes], 2)
        XCTAssertEqual(s.parentSpanId, parent.context.spanId)
        XCTAssertEqual(s.kind, .client)
        XCTAssertGreaterThan(s.duration, 1.5)
    }

    func test_tracer_redactsBeforeStoring() {
        let t = tracer()
        t.toolCall(TracedToolCall(system: "tools", tool: "curl", arguments: "curl -H 'Authorization: Bearer abcdefghijklmnopqrstuvwxyz0123' mail a.person@example.com",
                            result: "key sk-ant-api03-ABCDEFGHIJKLMNOPQRSTUV", start: Date()))   // ae:allow-secret (fictitious fixture)
        let s = t.store.spans(since: .distantPast)[0]
        let input = s[SpanKeys.input]?.string ?? ""
        XCTAssertFalse(input.contains("abcdefghijklmnop"))
        XCTAssertFalse(input.contains("a.person@example.com"))
        XCTAssertTrue(input.contains("[redacted:email]"))
        XCTAssertEqual(s[SpanKeys.output], "key [redacted:key]")
        XCTAssertEqual(s[SpanKeys.redactions], 3)
    }

    func test_sampling_keepsErrorsAgentsAndTools() {
        let ok = TraceSpan(traceId: "ffffffff" + String(repeating: "0", count: 24), spanId: "1", name: "place.open", source: .app, start: Date(), end: Date())
        XCTAssertFalse(Tracer.keep(ok, rate: 0.5))
        var err = ok; err.status = .error("x")
        XCTAssertTrue(Tracer.keep(err, rate: 0))
        var agent = ok; agent.source = .agent
        XCTAssertTrue(Tracer.keep(agent, rate: 0))
        var low = ok; low.traceId = "00000001" + String(repeating: "0", count: 24)
        XCTAssertTrue(Tracer.keep(low, rate: 0.5))
        XCTAssertTrue(Tracer.keep(ok, rate: 1))
    }

    func test_disabledTracerRecordsNothing() {
        let t = tracer(); t.enabled = false
        t.event("x", start: Date())
        XCTAssertTrue(t.store.spans(since: .distantPast).isEmpty)
    }

    // MARK: Redaction (LAB-2998)

    func test_redaction_rules() {
        let r = Redactor()
        let cases: [(String, String)] = [
            ("token ghp_abcdefghijklmnopqrstuvwxyz0123", "token [redacted:key]"),
            ("xox" + "b-1234567890-abcdefghij", "[redacted:key]"),   // fictitious, built at run time
            ("AKI" + "AABCDEFGHIJKLMNOP", "[redacted:key]"),   // fictitious, built at run time
            ("pk-lf-1234abcd-5678 and sk-lf-abcd1234-9999", "[redacted:key] and [redacted:key]"),
            ("https://bob:hunter22@git.example.com/x", "https://[redacted:url-password]@git.example.com/x"),   // ae:allow-secret (fictitious fixture)
            ("password=hunter22hunter", "password=[redacted:secret]"),
            ("write to ops@example.org now", "write to [redacted:email] now"),
            ("nothing secret here", "nothing secret here"),
        ]
        for (input, want) in cases { XCTAssertEqual(r.redact(input).text, want, input) }
    }

    func test_redaction_configurable() {
        var rules = RedactionRules(); rules.emails = false; rules.custom = ["ACME-\\d+"]
        XCTAssertEqual(Redactor(rules).redact("a@b.co ACME-42").text, "a@b.co [redacted:custom]")
        rules.maxPayload = 20
        XCTAssertTrue(Redactor(rules).redact(String(repeating: "x", count: 50)).text.hasSuffix("[cut at 20 characters]"))
        XCTAssertEqual(Redactor.invalid(["(", "ok"]), ["("])
    }

    // MARK: Prices

    func test_prices_prefixAndOwnTable() throws {
        let p = ModelPrices()
        XCTAssertEqual(p.cost(model: "claude-opus-4-8", TokenCount(input: 1_000_000, output: 1_000_000)) ?? 0, 30, accuracy: 0.001)
        XCTAssertEqual(p.cost(model: "claude-sonnet-4-5-20250929", TokenCount(output: 1_000_000)) ?? 0, 15, accuracy: 0.001)
        XCTAssertEqual(p.cost(model: "claude-opus-5-5", TokenCount(cacheRead: 1_000_000)) ?? 0, 0.20, accuracy: 0.0001)
        XCTAssertNil(p.cost(model: "gpt-5.3-codex", TokenCount(output: 10)), "no invented prices")
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try #"{"gpt-5.3-codex": {"input": 1, "output": 2}}"#.write(toFile: dir + "/prices.json", atomically: true, encoding: .utf8)
        XCTAssertEqual(ModelPrices.load(dir: dir).cost(model: "gpt-5.3-codex", TokenCount(output: 1_000_000)) ?? 0, 2, accuracy: 0.001)
    }

    // MARK: Transcripts → spans (LAB-2995)

    func ctx(_ agent: String) -> TranscriptSpans.Context {
        TranscriptSpans.Context(agent: agent, account: ".\(agent)", sessionId: "s1", path: "/tmp/x.jsonl", prices: ModelPrices(), redactor: Redactor())
    }

    static func jsonl(_ lines: [[String: Any]]) -> Data {
        Data(lines.map { String(decoding: try! JSONSerialization.data(withJSONObject: $0), as: UTF8.self) }.joined(separator: "\n").utf8)
    }

    func test_claudeTranscript_traceTurnsTools() {
        let data = Self.jsonl([
            ["type": "user", "timestamp": "2026-12-10T10:00:00.000Z", "cwd": "/Users/x/Projects/labs/oneroof",
             "message": ["role": "user", "content": "Fix the build, my key is sk-ant-api03-SECRETSECRETSECRET"]],   // ae:allow-secret (fictitious fixture)
            ["type": "assistant", "timestamp": "2026-12-10T10:00:05.000Z",
             "message": ["id": "m1", "model": "claude-opus-4-8", "usage": ["input_tokens": 100, "output_tokens": 50, "cache_read_input_tokens": 1000, "cache_creation_input_tokens": 10],
                         "content": [["type": "tool_use", "id": "t1", "name": "Bash", "input": ["command": "swift build"]]]]],
            ["type": "user", "timestamp": "2026-12-10T10:00:35.000Z",
             "message": ["role": "user", "content": [["type": "tool_result", "tool_use_id": "t1", "content": "error: no such module", "is_error": true]]]],
            ["type": "assistant", "timestamp": "2026-12-10T10:00:40.000Z",
             "message": ["id": "m2", "model": "claude-opus-4-8", "usage": ["input_tokens": 10, "output_tokens": 20],
                         "content": [["type": "text", "text": "Fixed."]]]],
            ["type": "user", "timestamp": "2026-12-10T10:05:00.000Z", "message": ["role": "user", "content": "Thanks, now test it"]],
            ["type": "assistant", "timestamp": "2026-12-10T10:05:10.000Z",
             "message": ["id": "m3", "model": "claude-opus-4-8", "usage": ["input_tokens": 5, "output_tokens": 5], "content": [["type": "text", "text": "Done"]]]],
        ])
        let spans = TranscriptSpans.claude(data, ctx("claude"))
        XCTAssertEqual(spans.count, 4, "root + 2 turns + 1 tool")
        let root = spans[0]
        XCTAssertNil(root.parentSpanId)
        XCTAssertEqual(root[SpanKeys.operation], "invoke_agent")
        XCTAssertEqual(root[SpanKeys.outputTokens], 75)
        XCTAssertEqual(root[SpanKeys.cacheRead], 1000)
        XCTAssertEqual(root["oneroof.turns"], 2)
        XCTAssertEqual(root["oneroof.errors"], 1)
        XCTAssertFalse(root[SpanKeys.input]?.string?.contains("SECRET") ?? true, "the ask is redacted")
        let turns = spans.filter { $0.parentSpanId == root.spanId }
        XCTAssertEqual(turns.count, 2)
        let tool = spans.first { $0[SpanKeys.toolName] == "Bash" }!
        XCTAssertEqual(tool.parentSpanId, turns[0].spanId)
        XCTAssertEqual(tool.duration, 30, accuracy: 0.01)
        XCTAssertTrue(tool.isError)
        XCTAssertEqual(tool.source, .agent)
        XCTAssertEqual(tool[SpanKeys.input], #"{"command":"swift build"}"#)
        // cost: 115 in × 5 + 75 out × 25 + 1000 read × 0.5 + 10 write × 6.25, per million
        let want: Double = 0.003_0125   // (575 + 1875 + 500 + 62.5) / 1e6
        XCTAssertEqual(root.costUSD ?? 0, want, accuracy: 1e-9)
        XCTAssertEqual(spans, TranscriptSpans.claude(data, ctx("claude")), "the same file gives the same trace")
    }

    func test_codexTranscript_functionCallsAndExitCodes() {
        let data = Self.jsonl([
            ["timestamp": "2026-12-10T10:00:00.000Z", "type": "session_meta", "payload": ["id": "abc", "cwd": "/tmp/repo"]],
            ["timestamp": "2026-12-10T10:00:00.100Z", "type": "turn_context", "payload": ["model": "gpt-5.3-codex"]],
            ["timestamp": "2026-12-10T10:00:01.000Z", "type": "event_msg", "payload": ["type": "user_message", "message": "Run the tests"]],
            ["timestamp": "2026-12-10T10:00:02.000Z", "type": "response_item", "payload": ["type": "function_call", "name": "shell", "arguments": #"{"cmd":"make test"}"#, "call_id": "c1"]],
            ["timestamp": "2026-12-10T10:00:12.000Z", "type": "response_item", "payload": ["type": "function_call_output", "call_id": "c1",
                                                                                          "output": #"{"output":"FAILED 2 tests","metadata":{"exit_code":2}}"#]],
            ["timestamp": "2026-12-10T10:00:13.000Z", "type": "token_usage_record", "payload": ["model": "gpt-5.3-codex", "usage": ["input_tokens": 500, "cached_input_tokens": 300, "output_tokens": 40]]],
        ])
        let spans = TranscriptSpans.codex(data, ctx("codex"))
        XCTAssertEqual(spans.count, 3)
        XCTAssertEqual(spans[0][SpanKeys.conversationId], "abc")
        XCTAssertNil(spans[0].costUSD, "no price for this model: no cost, never a guess")
        let tool = spans.first { $0[SpanKeys.toolName] == "shell" }!
        XCTAssertEqual(tool.status.message, "exit code 2")
        XCTAssertEqual(tool[SpanKeys.output], "FAILED 2 tests")
        let turn = spans.first { $0.name.hasPrefix("turn 1") }!
        XCTAssertEqual(turn[SpanKeys.inputTokens], 500)
        XCTAssertEqual(turn[SpanKeys.cacheRead], 300)
    }

    func test_kimiTranscript_toolsAndUsage() {
        let t0 = 1_765_360_800_000.0
        let data = Self.jsonl([
            ["type": "turn.prompt", "time": t0, "input": [["type": "text", "text": "List the files"]]],
            ["type": "context.append_loop_event", "time": t0 + 1000, "event": ["type": "tool.call", "toolCallId": "k1", "name": "Shell", "argsRaw": #"{"command":"ls"}"#]],
            ["type": "context.append_loop_event", "time": t0 + 3000, "event": ["type": "tool.result", "toolCallId": "k1", "result": ["output": "a\nb", "durationMs": 1500]]],
            ["type": "usage.record", "time": t0 + 3500, "model": "moonshot/kimi-k2.7", "usage": ["inputOther": 10, "output": 5, "inputCacheRead": 7, "inputCacheCreation": 0]],
            ["type": "turn.ended", "time": t0 + 4000, "reason": "completed"],
        ])
        let spans = TranscriptSpans.kimi(data, ctx("kimi"))
        XCTAssertEqual(spans.count, 3)
        let tool = spans.first { $0[SpanKeys.toolName] == "Shell" }!
        XCTAssertEqual(tool.duration, 1.5, accuracy: 0.01)
        XCTAssertFalse(tool.isError)
        XCTAssertEqual(spans[0][SpanKeys.requestModel], "kimi-k2.7")
    }

    func test_emptyTranscript_noSpans() {
        XCTAssertTrue(TranscriptSpans.claude(Data(), ctx("claude")).isEmpty)
    }
}

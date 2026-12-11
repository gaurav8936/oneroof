import XCTest
@testable import OneRoofCore

/// LAB-2997 · the Trace view's lists and the Machine page's numbers, and when an alert fires.
final class TraceAnalyticsTests: XCTestCase {
    let now = Date()

    func agentTrace(account: String, cost: Double, tools: [(String, TimeInterval, Bool)], at: Date) -> [TraceSpan] {
        let t = SpanIds.trace(), root = SpanIds.span(), turn = SpanIds.span()
        var out = [
            TraceSpan(traceId: t, spanId: root, name: "invoke_agent claude · oneroof", source: .agent, start: at, end: at.addingTimeInterval(100),
                      attributes: [SpanKeys.account: .string(account), SpanKeys.costUSD: .double(cost)]),
            TraceSpan(traceId: t, spanId: turn, parentSpanId: root, name: "turn 1 · fix", source: .agent, start: at, end: at.addingTimeInterval(100),
                      attributes: [SpanKeys.operation: "chat", SpanKeys.account: .string(account), SpanKeys.requestModel: "claude-opus-4-8",
                                   SpanKeys.costUSD: .double(cost), SpanKeys.inputTokens: 1000, SpanKeys.outputTokens: 100]),
        ]
        for (i, (name, d, err)) in tools.enumerated() {
            out.append(TracedToolCall(system: "claude", tool: name, start: at.addingTimeInterval(Double(i)), end: at.addingTimeInterval(Double(i) + d),
                                      error: err ? "exit code 1" : nil, parent: SpanContext(traceId: t, spanId: turn), source: .agent).span())
        }
        return out
    }

    func test_traces_groupedNewestFirst_withCostErrorsTools() {
        let a = agentTrace(account: ".claude", cost: 1.5, tools: [("Bash", 2, true), ("Read", 0.1, false)], at: now.addingTimeInterval(-600))
        let b = agentTrace(account: ".claude-2", cost: 0.5, tools: [], at: now.addingTimeInterval(-60))
        let t = TraceAnalytics.traces(a + b)
        XCTAssertEqual(t.count, 2)
        XCTAssertEqual(t[0].root[SpanKeys.account], ".claude-2")
        XCTAssertEqual(t[1].errors, 1)
        XCTAssertEqual(t[1].toolCalls, 2)
        XCTAssertEqual(t[1].costUSD, 1.5)
        XCTAssertEqual(TraceAnalytics.filter(t, .errors).count, 1)
        XCTAssertEqual(TraceAnalytics.filter(t, .all, query: "claude-2").count, 1)
        XCTAssertEqual(TraceAnalytics.filter(t, .app).count, 0)
    }

    func test_waterfall_depthAndOffsets() {
        let spans = agentTrace(account: ".claude", cost: 1, tools: [("Bash", 50, false)], at: now)
        let rows = TraceAnalytics.waterfall(spans)
        XCTAssertEqual(rows.map(\.depth), [0, 1, 2])
        XCTAssertEqual(rows[0].offset, 0, accuracy: 1e-9)
        XCTAssertEqual(rows[0].width, 1, accuracy: 1e-9)
        XCTAssertEqual(rows[2].width, 0.5, accuracy: 1e-6)
        XCTAssertTrue(TraceAnalytics.waterfall([]).isEmpty)
    }

    func test_dailyCost_errors_slowTools() {
        let spans = agentTrace(account: ".claude", cost: 2, tools: [("Bash", 30, true), ("Bash", 10, false), ("Bash", 20, false), ("Read", 0.1, false)], at: now.addingTimeInterval(-60))
            + agentTrace(account: ".claude", cost: 3, tools: [], at: now.addingTimeInterval(-30))
        let c = TraceAnalytics.dailyCost(spans)
        XCTAssertEqual(c.count, 1)
        XCTAssertEqual(c[0].costUSD, 5, accuracy: 1e-9)
        XCTAssertEqual(c[0].outputTokens, 200)
        let e = TraceAnalytics.errors(spans, since: now.addingTimeInterval(-3600))
        XCTAssertEqual(e.first?.tool, "Bash")
        XCTAssertEqual(e.first?.who, "claude")
        let slow = TraceAnalytics.slowTools(spans, since: now.addingTimeInterval(-3600))
        XCTAssertEqual(slow.map(\.tool), ["Bash"], "Read has fewer than 3 calls")
        XCTAssertEqual(slow[0].p95, 30, accuracy: 0.01)
        XCTAssertEqual(slow[0].p50, 20, accuracy: 0.01)
    }

    func test_burnPerHour() {
        let pts = [MetricPoint(name: "seat", value: 40, at: now.addingTimeInterval(-1800)), MetricPoint(name: "seat", value: 50, at: now)]
        XCTAssertEqual(TraceAnalytics.burnPerHour(pts, now: now) ?? 0, 20, accuracy: 0.01)
        XCTAssertNil(TraceAnalytics.burnPerHour([pts[1]], now: now))
    }

    func test_alerts_thresholds() {
        var t = AlertThresholds(); t.dailyCostUSD = 4; t.errorsPerHour = 1; t.slowToolSeconds = 25; t.quotaPercent = 90
        let spans = agentTrace(account: ".claude", cost: 5, tools: [("Bash", 30, true)], at: now.addingTimeInterval(-120))
        let a = TraceAlerts.check(spans, seats: ["C1": 95, "C2": 10], t: t, now: now)
        XCTAssertEqual(Set(a.map { $0.id.components(separatedBy: "-").first! }), ["cost", "errors", "slow", "quota"])
        XCTAssertTrue(a.contains { $0.title.hasPrefix("C1 is at 95%") })
        t.enabled = false
        XCTAssertTrue(TraceAlerts.check(spans, seats: ["C1": 95], t: t, now: now).isEmpty)
        XCTAssertTrue(TraceAlerts.check([], seats: [:], t: AlertThresholds(), now: now).isEmpty)
    }
}

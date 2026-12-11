import Foundation

/// LAB-2997 · what the Trace view and the Machine page show, computed from spans (pure, testable).
public struct TraceSummary: Identifiable, Equatable, Sendable {
    public var id: String { traceId }
    public var traceId: String
    public var root: TraceSpan
    public var spanCount: Int
    public var errors: Int
    public var toolCalls: Int
    public var costUSD: Double?
    public var start: Date
    public var end: Date
    public var duration: TimeInterval { end.timeIntervalSince(start) }
    public var source: SpanSource { root.source }
}

/// One row of the waterfall: the span, its depth under the root, and its offset and width as fractions of the trace.
public struct WaterfallRow: Identifiable, Equatable, Sendable {
    public var id: String { span.spanId }
    public var span: TraceSpan
    public var depth: Int
    public var offset: Double
    public var width: Double
}

public enum TraceFilter: String, CaseIterable, Sendable {
    case all, agents, app, tools, errors
    public var title: String {
        switch self { case .all: return "All"; case .agents: return "Agents"; case .app: return "One Roof"; case .tools: return "Studio and tools"; case .errors: return "Errors" }
    }
}

public enum TraceAnalytics {
    /// Group spans into traces, newest first. A trace whose root is missing uses its earliest span as the root.
    public static func traces(_ spans: [TraceSpan]) -> [TraceSummary] {
        Dictionary(grouping: spans, by: \.traceId).compactMap { id, list in
            let ids = Set(list.map(\.spanId))
            guard let root = list.filter({ $0.parentSpanId == nil || !ids.contains($0.parentSpanId!) }).min(by: { $0.start < $1.start }) else { return nil }
            let errors = list.filter(\.isError).count
            let tools = list.filter { $0.attributes[SpanKeys.toolName] != nil }.count
            // Cost: the root's own (a session total) when it has one, else the sum of the spans'.
            let cost = root.costUSD ?? { let c = list.compactMap(\.costUSD); return c.isEmpty ? nil : c.reduce(0, +) }()
            return TraceSummary(traceId: id, root: root, spanCount: list.count, errors: errors, toolCalls: tools, costUSD: cost,
                                start: list.map(\.start).min()!, end: list.map(\.end).max()!)
        }.sorted { $0.end > $1.end }
    }

    public static func filter(_ t: [TraceSummary], _ f: TraceFilter, query: String = "") -> [TraceSummary] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return t.filter { s in
            let ok: Bool
            switch f {
            case .all: ok = true
            case .agents: ok = s.source == .agent
            case .app: ok = s.source == .app || s.source == .roofd
            case .tools: ok = s.source == .studio || (s.source == .app && s.toolCalls > 0)
            case .errors: ok = s.errors > 0
            }
            return ok && (q.isEmpty || s.root.name.lowercased().contains(q) || (s.root[SpanKeys.account]?.string ?? "").lowercased().contains(q))
        }
    }

    /// Depth-first rows, children by start time; offsets relative to the trace's span of time.
    public static func waterfall(_ spans: [TraceSpan]) -> [WaterfallRow] {
        guard let start = spans.map(\.start).min(), let end = spans.map(\.end).max() else { return [] }
        let total = max(end.timeIntervalSince(start), 0.001)
        let ids = Set(spans.map(\.spanId))
        let children = Dictionary(grouping: spans.filter { $0.parentSpanId != nil && ids.contains($0.parentSpanId!) }, by: { $0.parentSpanId! })
        let roots = spans.filter { $0.parentSpanId == nil || !ids.contains($0.parentSpanId!) }.sorted { $0.start < $1.start }
        var out: [WaterfallRow] = []
        func visit(_ s: TraceSpan, _ d: Int) {
            out.append(WaterfallRow(span: s, depth: d, offset: s.start.timeIntervalSince(start) / total, width: max(s.duration / total, 0)))
            for c in (children[s.spanId] ?? []).sorted(by: { $0.start < $1.start }) { visit(c, d + 1) }
        }
        roots.forEach { visit($0, 0) }
        return out
    }

    // MARK: Dashboards

    public struct CostRow: Identifiable, Equatable, Sendable {
        public var id: String { "\(day)|\(account)|\(model)" }
        public var day: String
        public var account: String
        public var model: String
        public var costUSD: Double
        public var inputTokens: Int
        public var outputTokens: Int
        public var priced: Bool
    }

    /// Daily cost per account and model, from agent turn spans (the leaves that carry tokens).
    public static func dailyCost(_ spans: [TraceSpan]) -> [CostRow] {
        var rows: [String: CostRow] = [:]
        for s in spans where s.source == .agent && s.attributes[SpanKeys.operation] == "chat"
            && (s[SpanKeys.inputTokens]?.int ?? 0) + (s[SpanKeys.outputTokens]?.int ?? 0) > 0 {
            let day = SpanStore.day.string(from: s.start)
            let account = s[SpanKeys.account]?.string ?? "?", model = s[SpanKeys.requestModel]?.string ?? "?"
            let key = "\(day)|\(account)|\(model)"
            var r = rows[key] ?? CostRow(day: day, account: account, model: model, costUSD: 0, inputTokens: 0, outputTokens: 0, priced: true)
            r.costUSD += s.costUSD ?? 0
            if s.costUSD == nil && (s[SpanKeys.outputTokens]?.int ?? 0) > 0 { r.priced = false }
            r.inputTokens += s[SpanKeys.inputTokens]?.int ?? 0
            r.outputTokens += s[SpanKeys.outputTokens]?.int ?? 0
            rows[key] = r
        }
        return rows.values.sorted { $0.day != $1.day ? $0.day > $1.day : $0.costUSD > $1.costUSD }
    }

    public static func cost(_ spans: [TraceSpan], since: Date) -> Double {
        dailyCost(spans.filter { $0.start >= since }).reduce(0) { $0 + $1.costUSD }
    }

    public struct ErrorRow: Identifiable, Equatable, Sendable {
        public var id: String { "\(who)|\(tool)" }
        public var who: String
        public var tool: String
        public var count: Int
        public var last: Date
        public var lastMessage: String
    }

    /// Errors per agent (or system) and tool, most first.
    public static func errors(_ spans: [TraceSpan], since: Date) -> [ErrorRow] {
        var rows: [String: ErrorRow] = [:]
        for s in spans where s.isError && s.start >= since {
            let who = s[SpanKeys.toolSystem]?.string ?? s[SpanKeys.agent]?.string ?? s.source.rawValue
            let tool = s[SpanKeys.toolName]?.string ?? s.name.components(separatedBy: " · ").first ?? s.name
            let k = who + "|" + tool
            var r = rows[k] ?? ErrorRow(who: who, tool: tool, count: 0, last: .distantPast, lastMessage: "")
            r.count += 1
            if s.end > r.last { r.last = s.end; r.lastMessage = s.status.message ?? "" }
            rows[k] = r
        }
        return rows.values.sorted { $0.count != $1.count ? $0.count > $1.count : $0.last > $1.last }
    }

    public struct ToolRow: Identifiable, Equatable, Sendable {
        public var id: String { "\(who)|\(tool)" }
        public var who: String
        public var tool: String
        public var calls: Int
        public var p50: TimeInterval
        public var p95: TimeInterval
        public var max: TimeInterval
    }

    /// The slowest tools by p95 latency (at least `minCalls` calls).
    public static func slowTools(_ spans: [TraceSpan], since: Date, minCalls: Int = 3, limit: Int = 8) -> [ToolRow] {
        let calls = spans.filter { $0.start >= since && $0.attributes[SpanKeys.toolName] != nil && $0.attributes["oneroof.tool.unfinished"] == nil }
        return Dictionary(grouping: calls) { ($0[SpanKeys.toolSystem]?.string ?? "?") + "|" + ($0[SpanKeys.toolName]?.string ?? "?") }
            .compactMap { k, list -> ToolRow? in
                guard list.count >= minCalls else { return nil }
                let d = list.map(\.duration).sorted(), parts = k.split(separator: "|", maxSplits: 1).map(String.init)
                return ToolRow(who: parts[0], tool: parts.count > 1 ? parts[1] : "?", calls: d.count, p50: pct(d, 0.5), p95: pct(d, 0.95), max: d.last ?? 0)
            }
            .sorted { $0.p95 > $1.p95 }.prefix(limit).map { $0 }
    }

    static func pct(_ sorted: [TimeInterval], _ p: Double) -> TimeInterval {
        sorted.isEmpty ? 0 : sorted[min(sorted.count - 1, Int((Double(sorted.count - 1) * p).rounded()))]
    }

    /// Quota burn: percent per hour for a seat, from its readings over the last `hours` (nil with fewer than 2).
    public static func burnPerHour(_ points: [MetricPoint], now: Date = Date(), hours: Double = 1) -> Double? {
        let recent = points.filter { $0.at >= now.addingTimeInterval(-hours * 3600) }.sorted { $0.at < $1.at }
        guard let a = recent.first, let b = recent.last, b.at.timeIntervalSince(a.at) >= 300 else { return nil }
        return max(0, b.value - a.value) / (b.at.timeIntervalSince(a.at) / 3600)
    }

    /// Loop outcomes from loop spans: name → (runs, failed).
    public static func loops(_ spans: [TraceSpan], since: Date) -> [(name: String, runs: Int, failed: Int)] {
        Dictionary(grouping: spans.filter { $0.start >= since && $0.name.hasPrefix("loop.run") }) { $0[ "oneroof.loop"]?.string ?? $0.name }
            .map { ($0.key, $0.value.count, $0.value.filter(\.isError).count) }.sorted { $0.runs > $1.runs }
    }
}

/// LAB-2997 · an alert to post (through the app's notification path), with an id so it fires once per period.
public struct TraceAlert: Equatable, Sendable {
    public var id: String
    public var title: String
    public var body: String
}

public enum TraceAlerts {
    /// Alerts crossing the thresholds now. `seats` = monogram → percent used. Ids carry the day or hour, so each fires
    /// once per period (the caller keeps the fired ids).
    public static func check(_ spans: [TraceSpan], seats: [String: Double], t: AlertThresholds, now: Date = Date()) -> [TraceAlert] {
        guard t.enabled else { return [] }
        var out: [TraceAlert] = []
        let day = SpanStore.day.string(from: now)
        let startOfDay = Calendar.current.startOfDay(for: now)
        if t.dailyCostUSD > 0 {
            let c = TraceAnalytics.cost(spans, since: startOfDay)
            if c >= t.dailyCostUSD {
                out.append(TraceAlert(id: "cost-\(day)", title: String(format: "Agent cost today: $%.2f", c),
                                      body: String(format: "Past your $%.0f a day line (estimated from list prices). Trace › Cost has the breakdown.", t.dailyCostUSD)))
            }
        }
        if t.errorsPerHour > 0 {
            let hour = now.addingTimeInterval(-3600)
            let n = spans.filter { $0.isError && $0.end >= hour }.count
            if n >= t.errorsPerHour {
                let top = TraceAnalytics.errors(spans, since: hour).first
                out.append(TraceAlert(id: "errors-\(day)-\(Calendar.current.component(.hour, from: now))", title: "\(n) errors in the last hour",
                                      body: top.map { "Most from \($0.who) · \($0.tool) (\($0.count)). Trace › Errors." } ?? "Trace › Errors."))
            }
        }
        if t.slowToolSeconds > 0 {
            let hour = now.addingTimeInterval(-3600)
            let slow = spans.filter { $0.end >= hour && $0.attributes[SpanKeys.toolName] != nil && $0.duration >= t.slowToolSeconds }
            for s in slow.sorted(by: { $0.duration > $1.duration }).prefix(3) {
                out.append(TraceAlert(id: "slow-\(s.spanId)", title: "Slow tool: \(s[SpanKeys.toolName]?.string ?? "tool") took \(Int(s.duration)) s",
                                      body: "\(s[SpanKeys.toolSystem]?.string ?? s.source.title) · over your \(Int(t.slowToolSeconds)) s line."))
            }
        }
        if t.quotaPercent > 0 {
            for (seat, p) in seats.sorted(by: { $0.key < $1.key }) where p >= t.quotaPercent {
                out.append(TraceAlert(id: "quota-\(seat)-\(day)", title: "\(seat) is at \(Int(p.rounded()))% of its window",
                                      body: "Past your \(Int(t.quotaPercent))% line."))
            }
        }
        return out
    }
}

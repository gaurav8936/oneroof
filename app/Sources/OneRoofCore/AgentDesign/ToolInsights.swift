import Foundation

// LAB-2971 · Agent design 6 · Insights from tool calls. Beyond the data a call returns, the calls themselves say where
// a system wastes time and money and where it is about to fail. Computed from recorded calls (`ToolCallRecord`, one run
// or many), each finding names its evidence and a suggested change:
//   repeat     the same tool with the same input more than once in a run
//   unused     a result no later step read
//   slow       a tool whose slowest call is far over its median, or over a fixed limit
//   failing    a tool that fails often
//   sequence   a tool whose failure is followed by an escalation (a failure signature)
//   cacheable  the same input across runs on L2/L3: serve it from L1
//   climb      calls that climbed tiers: the lower tier keeps failing its check

public struct ToolInsight: Equatable, Identifiable, Sendable {
    public enum Kind: String, CaseIterable, Sendable {
        case repeatCall = "repeat", unused, slow, failing, sequence, cacheable, climb
        public var title: String {
            switch self {
            case .repeatCall: return "Repeated call"
            case .unused: return "Result never used"
            case .slow: return "Slow tool"
            case .failing: return "Failing tool"
            case .sequence: return "Failure signature"
            case .cacheable: return "Move to L1"
            case .climb: return "Lower tier keeps failing"
            }
        }
    }
    public var kind: Kind
    public var tool: String
    public var count: Int
    public var evidence: [String]
    public var suggestion: String
    public var id: String { kind.rawValue + ":" + tool }
}

public enum ToolInsights {
    public static let slowSeconds = 30.0
    public static let failingRate = 0.2

    public static func of(_ calls: [ToolCallRecord]) -> [ToolInsight] {
        var out: [ToolInsight] = []
        let byTool = Dictionary(grouping: calls, by: \.tool)
        let runs = Set(calls.map(\.runId))

        // Repeats inside one run.
        for (tool, cs) in byTool {
            let dup = Dictionary(grouping: cs, by: { $0.runId + "|" + $0.inputHash }).values.filter { $0.count > 1 && !$0.allSatisfy(\.cached) }
            if !dup.isEmpty {
                let n = dup.map { $0.count - 1 }.reduce(0, +)
                out.append(ToolInsight(kind: .repeatCall, tool: tool, count: n,
                                       evidence: dup.prefix(3).map { "run \($0[0].runId.prefix(8)): \($0.count) calls with input \($0[0].inputHash.prefix(10))" },
                                       suggestion: "Keep the first answer for the run (stage it and pass the reference) instead of calling \(tool) again."))
            }
        }
        // Unused results.
        for (tool, cs) in byTool {
            let un = cs.filter { $0.ok && !$0.resultUsed }
            if !un.isEmpty {
                out.append(ToolInsight(kind: .unused, tool: tool, count: un.count,
                                       evidence: ["\(un.count) of \(cs.count) results never read (\(un.map(\.resultBytes).reduce(0, +)) bytes)"],
                                       suggestion: "Drop the call, or call it only on the path that reads it."))
            }
        }
        // Slow tools: a call far over its run's median call (and at least 10 s), or over the fixed limit.
        var runMedian: [String: Double] = [:]
        for (run, cs) in Dictionary(grouping: calls, by: \.runId) {
            let s = cs.filter { !$0.cached }.map(\.seconds).sorted()
            runMedian[run] = s.isEmpty ? 0 : s[s.count / 2]
        }
        for (tool, cs) in byTool {
            let slow = cs.filter { !$0.cached && ($0.seconds > slowSeconds || ($0.seconds >= 10 && $0.seconds > 3 * (runMedian[$0.runId] ?? 0))) }
            if let worst = slow.max(by: { $0.seconds < $1.seconds }) {
                out.append(ToolInsight(kind: .slow, tool: tool, count: slow.count,
                                       evidence: [String(format: "slowest %.1f s against a run median of %.1f s (%d slow call(s))", worst.seconds, runMedian[worst.runId] ?? 0, slow.count)],
                                       suggestion: "Split the work (fan out per part) or give \(tool) a tighter budget and a cheaper first tier."))
            }
        }
        // Failing tools.
        for (tool, cs) in byTool {
            let bad = cs.filter { !$0.ok }
            if !bad.isEmpty && Double(bad.count) / Double(cs.count) >= failingRate {
                out.append(ToolInsight(kind: .failing, tool: tool, count: bad.count,
                                       evidence: ["\(bad.count) of \(cs.count) calls failed"] + Array(Set(bad.compactMap(\.error))).sorted().prefix(2),
                                       suggestion: "Fix the input it is given, or check it with code before the call."))
            }
        }
        // Failure followed by an escalation in the same run: a signature.
        for (run, cs) in Dictionary(grouping: calls, by: \.runId) {
            let ordered = cs.sorted { $0.at < $1.at }
            for (i, c) in ordered.enumerated() where !c.ok {
                if ordered[(i + 1)...].contains(where: { $0.mode == "person" || $0.escalatedFrom != nil }) {
                    if let k = out.firstIndex(where: { $0.kind == .sequence && $0.tool == c.tool }) {
                        out[k].count += 1
                    } else {
                        out.append(ToolInsight(kind: .sequence, tool: c.tool, count: 1,
                                               evidence: ["run \(run.prefix(8)): \(c.tool) failed (\(c.error ?? "no answer")), then the run escalated"],
                                               suggestion: "Route on \(c.tool)'s failure at once (escalate early) instead of running the steps after it."))
                    }
                }
            }
        }
        // Same input across runs on a paid tier: cacheable.
        if runs.count > 1 {
            for (tool, cs) in byTool {
                let paid = cs.filter { $0.tier != .l1 && $0.ok }
                let across = Dictionary(grouping: paid, by: \.inputHash).values.filter { Set($0.map(\.runId)).count > 1 }
                if !across.isEmpty {
                    let units = across.flatMap { $0.dropFirst() }.map(\.costUnits).reduce(0, +)
                    out.append(ToolInsight(kind: .cacheable, tool: tool, count: across.count,
                                           evidence: [String(format: "%d input(s) asked again in later runs: %.1f units spent twice", across.count, units)],
                                           suggestion: "Serve \(tool) from the pack cache (L1) while its pack version holds."))
                }
            }
        }
        // Calls that climbed.
        for (tool, cs) in byTool {
            let up = cs.filter { $0.escalatedFrom != nil }
            if !up.isEmpty {
                out.append(ToolInsight(kind: .climb, tool: tool, count: up.count,
                                       evidence: up.prefix(3).map { "\($0.escalatedFrom!.label) → \($0.tier.label) in run \($0.runId.prefix(8))" },
                                       suggestion: "Start \(tool) one tier higher for these inputs, or improve the lower tier's prompt or examples."))
            }
        }
        return out.sorted { ($0.kind.rawValue, $0.tool) < ($1.kind.rawValue, $1.tool) }
    }
}

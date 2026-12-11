import Foundation

// LAB-2979 · Agentless 6: the planner against the owner's own picks. There is no agent-sxs result set on this Mac yet,
// so the first evaluation replays the owner's past work (AgentRecords: one record per agent session, with its kind,
// tokens, active minutes and whether it ended on the agent's answer). For every kind of work, the planner's pick
// (with no quota pressure: its first usable rule) is compared with what the owner chose, on the records each pick has
// in that kind: quality (finish rate), cost (median tokens) and time (median active minutes). A cell with fewer than
// AgentMatrix.minRecords records says "not enough records" instead of a verdict. The same report is the place an
// agent-sxs run (same tasks, both picks, several trials) will land when one exists.

public enum WorkEval {
    public struct Side: Equatable, Sendable {
        public var agent: String
        public var records: Int
        public var finished: Int
        public var medianTokens: Int
        public var medianMinutes: Double
        public var finishRate: Double { records == 0 ? 0 : Double(finished) / Double(records) }
        public var enough: Bool { records >= AgentMatrix.minRecords }
    }

    public struct Row: Equatable, Sendable {
        public var kind: String
        public var records: Int
        /// The owner's picks in this kind: agent → records.
        public var ownerPicks: [String: Int]
        public var planner: String
        /// Records where the owner picked the planner's agent.
        public var agree: Int
        /// What the owner's picks did (all records in the kind).
        public var owner: Side
        /// What the planner's agent did on this kind (its own records).
        public var plannerSide: Side

        public var verdict: String {
            if agree == records { return "same pick" }
            guard plannerSide.enough else { return "not enough records for \(planner) on \(kind) (\(plannerSide.records))" }
            let q = plannerSide.finishRate - owner.finishRate
            if abs(q) < 0.05 { return "about equal quality" }
            return q > 0 ? "planner's pick finished more often" : "owner's picks finished more often"
        }
    }

    public struct Report: Equatable, Sendable {
        public var rows: [Row]
        public var total: Int
        public var agreement: Int
        public var from: Date?
        public var to: Date?
        public var noReply: Int
    }

    static func side(_ agent: String, _ rs: [WorkRecord]) -> Side {
        Side(agent: agent, records: rs.count, finished: rs.filter(\.endedOnAnswer).count,
             medianTokens: AgentMatrix.median(rs.map(\.totalTokens)), medianMinutes: AgentMatrix.median(rs.map(\.activeMinutes)))
    }

    /// The planner's agent for a kind when no seat is near its limit: the first rule choice whose agent is usable.
    public static func plannerAgent(kind: String, policy: RoutingPolicy, usable: Set<AgentKind>) -> AgentKind? {
        Allocator.choices(kind: kind, budget: "normal", policy: policy).first { usable.contains($0.agent) }?.agent
    }

    public static func run(_ records: [WorkRecord], policy: RoutingPolicy, usable: Set<AgentKind>) -> Report {
        let byKind = Dictionary(grouping: records) { AgentRegistry.routingKind($0.kind) }
        var rows: [Row] = []
        for (kind, rs) in byKind.sorted(by: { $0.value.count != $1.value.count ? $0.value.count > $1.value.count : $0.key < $1.key }) {
            guard let p = plannerAgent(kind: kind, policy: policy, usable: usable) else { continue }
            let picks = Dictionary(grouping: rs, by: \.agent).mapValues(\.count)
            let mine = rs.filter { $0.agent == p.rawValue }
            rows.append(Row(kind: kind, records: rs.count, ownerPicks: picks, planner: p.rawValue, agree: mine.count,
                            owner: side("owner", rs), plannerSide: side(p.rawValue, mine)))
        }
        return Report(rows: rows, total: records.count, agreement: rows.map(\.agree).reduce(0, +),
                      from: records.map(\.start).min(), to: records.map(\.end).max(),
                      noReply: records.filter { $0.model == "no reply" }.count)
    }

    static func pct(_ x: Double) -> String { "\(Int((x * 100).rounded()))%" }

    /// The report's table as Markdown (aggregates only: no asks, repos or ticket keys).
    public static func markdown(_ r: Report) -> String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"
        var out = "Records: \(r.total) agent sessions"
        if let a = r.from, let b = r.to { out += " from \(f.string(from: a)) to \(f.string(from: b))" }
        out += ". The planner picks the same agent as the owner on \(r.agreement) of \(r.total) (\(pct(r.total == 0 ? 0 : Double(r.agreement) / Double(r.total)))).\n\n"
        out += "| Kind | Records | Owner's picks | Planner | Same | Owner finish | Planner's agent finish (n) | Median tokens owner / planner | Median active min owner / planner | Verdict |\n"
        out += "|---|---|---|---|---|---|---|---|---|---|\n"
        for row in r.rows {
            let picks = row.ownerPicks.sorted { $0.value > $1.value }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")
            out += "| \(row.kind) | \(row.records) | \(picks) | \(row.planner) | \(row.agree) | \(pct(row.owner.finishRate)) | "
                + "\(row.plannerSide.records == 0 ? "–" : pct(row.plannerSide.finishRate)) (\(row.plannerSide.records)) | "
                + "\(row.owner.medianTokens) / \(row.plannerSide.records == 0 ? "–" : String(row.plannerSide.medianTokens)) | "
                + "\(String(format: "%.1f", row.owner.medianMinutes)) / \(row.plannerSide.records == 0 ? "–" : String(format: "%.1f", row.plannerSide.medianMinutes)) | "
                + "\(row.verdict) |\n"
        }
        return out
    }
}

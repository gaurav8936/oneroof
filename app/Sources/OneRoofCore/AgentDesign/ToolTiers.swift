import Foundation

// LAB-2970 · Agent design 5 · Tiered tool calls. Every call a step makes sits on a ladder:
//   L1  deterministic or cached: code, a lookup, a context pack or answer already computed for the same input
//   L2  a cheap model or retrieval
//   L3  a strong model, an outside system, or a person
// A call starts on the lowest tier that can serve it and climbs only when that tier fails its check (the contract, or
// the adjudicator), the same idea as the escalation ladder for fields. The savings are measured per run against the
// same calls all made on L3.
//
// Cost is in price-index units, not dollars: one unit = 1k tokens on a "low" cost-tier model. The index comes from the
// catalogue's cost tier, so it never quotes a provider's price. Token counts on the emulator are estimates (characters
// / 4) and say so.
//
// LAB-2971 shares `ToolCallRecord`. Observability (LAB-2996) owns the span schema; until its tool-call span API is on
// ganarasi/live, records go through `ToolCallSink`, and an adapter maps them onto spans when it lands.

public enum ToolTier: Int, Codable, CaseIterable, Comparable, Sendable {
    case l1 = 1, l2 = 2, l3 = 3
    public static func < (a: ToolTier, b: ToolTier) -> Bool { a.rawValue < b.rawValue }
    public var label: String { "L\(rawValue)" }
    public var title: String {
        switch self {
        case .l1: return "L1 · code or cached"
        case .l2: return "L2 · cheap model"
        case .l3: return "L3 · strong model or person"
        }
    }
    public var next: ToolTier? { ToolTier(rawValue: rawValue + 1) }
}

/// The price index per catalogue cost tier (units per 1k tokens).
public enum TierPrices {
    public static let perThousand: [String: Double] = ["lowest": 0.1, "low": 1, "medium": 3, "high": 15]
    /// What every model call would cost on L3 (the strongest tier the baseline assumes).
    public static let l3Tier = "medium"
    public static func units(forCostTier t: String?) -> Double { perThousand[t ?? ""] ?? perThousand["low"]! }
    /// The tier a catalogue cost tier calls from.
    public static func tier(forCostTier t: String?) -> ToolTier { (t == "medium" || t == "high") ? .l3 : .l2 }
    public static func estimateTokens(_ text: String) -> Int { max(1, text.utf8.count / 4) }
}

/// One call a step made, on its tier. What LAB-2971's insights read.
public struct ToolCallRecord: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var runId: String
    public var step: String
    public var tool: String
    public var tier: ToolTier
    /// The tier the call started on, when it climbed.
    public var escalatedFrom: ToolTier?
    /// Offset from the run's start (virtual clock), and how long it took.
    public var at: Double
    public var seconds: Double
    public var tokens: Int
    public var tokensEstimated: Bool
    public var costUnits: Double
    /// What the same call would cost on L3 (the baseline).
    public var l3CostUnits: Double
    public var ok: Bool
    public var cached: Bool
    public var resultBytes: Int
    /// Did a later step read this call's result?
    public var resultUsed: Bool
    public var error: String?
    /// Hash of the call's input (repeats and cache hits are found by it).
    public var inputHash: String
    /// recorded · code · cache · real · person
    public var mode: String

    public init(id: String, runId: String, step: String, tool: String, tier: ToolTier, escalatedFrom: ToolTier? = nil, at: Double, seconds: Double,
                tokens: Int, tokensEstimated: Bool = true, costUnits: Double, l3CostUnits: Double, ok: Bool, cached: Bool = false,
                resultBytes: Int, resultUsed: Bool = true, error: String? = nil, inputHash: String, mode: String) {
        self.id = id; self.runId = runId; self.step = step; self.tool = tool; self.tier = tier; self.escalatedFrom = escalatedFrom
        self.at = at; self.seconds = seconds; self.tokens = tokens; self.tokensEstimated = tokensEstimated; self.costUnits = costUnits
        self.l3CostUnits = l3CostUnits; self.ok = ok; self.cached = cached; self.resultBytes = resultBytes; self.resultUsed = resultUsed
        self.error = error; self.inputHash = inputHash; self.mode = mode
    }
}

/// Where tool calls are written. The run's staging folder (calls.jsonl) today; the observability span store when its
/// tool-call API lands (LAB-2996).
public protocol ToolCallSink: AnyObject {
    func record(_ call: ToolCallRecord)
}

/// Keeps calls in memory (tests, and the run before it is staged).
public final class MemoryToolCallSink: ToolCallSink {
    public private(set) var calls: [ToolCallRecord] = []
    public init() {}
    public func record(_ call: ToolCallRecord) { calls.append(call) }
}

/// The ladder for one step.
public enum TierLadder {
    /// The tier a step starts on: code and cache hits on L1; a model by its cost tier; a person on L3.
    public static func start(by: String, costTier: String?, cached: Bool) -> ToolTier {
        if cached || by == "code" { return .l1 }
        if by == "person" { return .l3 }
        return TierPrices.tier(forCostTier: costTier)
    }

    /// After a failed check: the next tier up, or nil when L3 failed (the adjudicator, then a person, decides).
    public static func climb(from t: ToolTier) -> ToolTier? { t.next }
}

/// Calls per tier, cost against all-L3, for one run or many.
public struct TierSavings: Equatable, Sendable {
    public var calls: [ToolTier: Int]
    public var escalations: Int
    public var costUnits: Double
    public var l3CostUnits: Double
    public var total: Int { calls.values.reduce(0, +) }
    public func share(_ t: ToolTier) -> Double { total == 0 ? 0 : Double(calls[t] ?? 0) / Double(total) }
    public var saved: Double { max(0, l3CostUnits - costUnits) }
    public var savedFraction: Double { l3CostUnits == 0 ? 0 : saved / l3CostUnits }

    public static func of(_ calls: [ToolCallRecord]) -> TierSavings {
        var by: [ToolTier: Int] = [:]
        for c in calls { by[c.tier, default: 0] += 1 }
        return TierSavings(calls: by, escalations: calls.filter { $0.escalatedFrom != nil }.count,
                           costUnits: calls.map(\.costUnits).reduce(0, +), l3CostUnits: calls.map(\.l3CostUnits).reduce(0, +))
    }

    public var line: String {
        let parts = ToolTier.allCases.map { "\($0.label) \(calls[$0] ?? 0) (\(Int((share($0) * 100).rounded())) %)" }
        return parts.joined(separator: " · ") + String(format: " · %.1f of %.1f units against all-L3 (%d %% saved)", costUnits, l3CostUnits,
                                                       Int((savedFraction * 100).rounded()))
    }
}

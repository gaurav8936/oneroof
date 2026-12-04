import Foundation

// LAB-2543 · SCN-H0d · The normalised outcome (§ 22.6): what a run did, with everything that differs between two
// identical runs taken out, so two runs compare byte for byte and a baseline (H2) shows only real change. Kept:
// decision, intents, use case, recipe, the intake's reason, state, end, review (queue, reviewer, escalated), the ordered
// steps as (block, result, mode, decided_by), citations count, a hash of the warrant text, dollars. Dropped: case and
// work ids, created_at / at / ts, every `ms`, the run's wall time (SCN-S2 audit, NOTES-scenarios.md). Wires fired and
// rounds join in H1 (they need CaseRun to record transitions, gap 1).

/// Everything one scenario run produced on its target, as the target answered it.
public struct ScenarioEvidence: Equatable, Sendable {
    /// The `POST /intake` answer.
    public var intake: JSONValue
    /// `GET /cases/{id}` after the run (the case exists for every decision; refused and person cases are not run).
    public var caseValue: JSONValue
    /// `GET /emulator/trace/{id}`: the intake steps, then the crew's.
    public var trace: [JSONValue]
    /// The run call's error, when the target refused to run a routed case.
    public var runError: String?

    public init(intake: JSONValue, caseValue: JSONValue = .null, trace: [JSONValue] = [], runError: String? = nil) {
        self.intake = intake; self.caseValue = caseValue; self.trace = trace; self.runError = runError
    }

    /// The case's own steps (with `by`, `recorded_from`, `output_summary`), without the intake's.
    public var caseSteps: [JSONValue] { caseValue["steps"]?.array ?? [] }
    /// The intake's steps (schema, input gate, intent scoring, refinement, allowed?, decision).
    public var intakeSteps: [JSONValue] { caseValue["intake_trace"]?.array ?? [] }
}

public struct NormalisedOutcome: Codable, Equatable, Sendable {
    public struct Review: Codable, Equatable, Sendable {
        public var queue: String?
        public var reviewer: String?
        public var escalated: Bool
    }
    public struct Step: Codable, Equatable, Sendable {
        public var block: String
        public var result: String?
        public var mode: String
        public var decidedBy: String
        enum CodingKeys: String, CodingKey { case block, result, mode, decidedBy = "decided_by" }
    }

    public var decision: String?
    public var intents: [String]
    public var useCase: String?
    public var recipe: String?
    public var reason: String?
    public var state: String?
    /// person | refusal | finish, from the state; nil while it has not ended (running, failed).
    public var end: String?
    public var review: Review?
    public var steps: [Step]
    public var citations: Int
    public var warrantHash: String?
    public var usd: Double

    enum CodingKeys: String, CodingKey {
        case decision, intents, useCase = "use_case", recipe, reason, state, end, review, steps, citations, warrantHash = "warrant_hash", usd
    }

    /// States where a case waits for a person, where it was refused, and where it reached its finish line (R3).
    public static let personStates: Set<String> = ["needs_review", "with_person", "escalated", "approved", "corrected", "rejected"]
    public static let finishStates: Set<String> = ["committed"]

    public static func end(ofState s: String?) -> String? {
        guard let s else { return nil }
        if s == "refused" { return ScenarioEnd.refusal.rawValue }
        if personStates.contains(s) { return ScenarioEnd.person.rawValue }
        if finishStates.contains(s) { return ScenarioEnd.finish.rawValue }
        return nil
    }

    public init(_ e: ScenarioEvidence) {
        let i = e.intake, c = e.caseValue
        decision = i["decision"]?.string
        intents = (i["intents_present"]?.array ?? []).compactMap(\.string).sorted()
        useCase = i["use_case"]?.string
        recipe = i["recipe"]?.string
        reason = i["reason"]?.string
        state = c["state"]?.string
        end = Self.end(ofState: state)
        if let r = c["review"], r != .null {
            review = Review(queue: r["queue"]?.string, reviewer: r["reviewer_id"]?.string ?? r["reviewer"]?.string, escalated: r["escalated"]?.bool ?? false)
        }
        steps = e.trace.map { s in
            Step(block: s["step"]?.string ?? s["role"]?.string ?? "?", result: s["result"]?.string, mode: s["mode"]?.string ?? "",
                 decidedBy: s["decided_by"]?.string ?? "")
        }
        citations = c["warrant"]?["citations"]?.array.count ?? 0
        warrantHash = c["warrant"]?["text"]?.string.map { "sha256:" + sha256Hex(Data($0.utf8)) }
        // Rounded to a micro-dollar so a float sum's last bit never reads as a change.
        usd = ((c["run"]?["cost_usd"]?.double ?? 0) * 1_000_000).rounded() / 1_000_000
    }

    /// The baseline bytes: sorted keys, so equal outcomes are equal files.
    public var json: Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
        return (try? enc.encode(self)) ?? Data()
    }
}

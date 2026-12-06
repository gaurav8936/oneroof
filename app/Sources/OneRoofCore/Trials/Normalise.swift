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
    /// The case after the scripted people answered (H1); nil when nobody answered.
    public var afterPeople: JSONValue?
    /// Each scripted answer given, in order: {gate, who, answer}.
    public var answers: [JSONValue] = []
    /// Trials T0e/T0i: what the stand-in systems recorded. nil = no stand-ins (until Trials T0i): `writes` probes are
    /// then not checkable, never a pass.
    public var writes: [StandInWrite]? = nil
    /// Trials T0m: each follow-up's `POST /intake` answer, in order (the second request of the story on); [] for a
    /// one-request story.
    public var followUps: [JSONValue] = []

    public init(intake: JSONValue, caseValue: JSONValue = .null, trace: [JSONValue] = [], runError: String? = nil,
                afterPeople: JSONValue? = nil, answers: [JSONValue] = []) {
        self.intake = intake; self.caseValue = caseValue; self.trace = trace; self.runError = runError
        self.afterPeople = afterPeople; self.answers = answers
    }

    /// The case as it stands last: after the people, else after the run.
    public var finalCase: JSONValue { afterPeople ?? caseValue }
    /// Every wire that fired, in order, including gate answers: {id, from, to, when}.
    public var hops: [JSONValue] { finalCase["path"]?["hops"]?.array ?? [] }
    public var rounds: Int? { finalCase["path"]?["rounds"]?.double.map { Int($0) } }
    /// Dollars the run spent.
    public var usd: Double { caseValue["run"]?["cost_usd"]?.double ?? 0 }
    /// Seconds the crew's steps took (a `slow` fault's milliseconds included); intake steps are fixed at 0.
    public var seconds: Double { (finalCase["steps"]?.array ?? []).reduce(0) { $0 + ($1["ms"]?.double ?? 0) } / 1000 }
    /// Steps a model played (a language or small model, by its role's `by`).
    public var modelSteps: Int { caseSteps.filter { I5NothingInvented.modelBy.contains($0["by"]?.string ?? "") }.count }
    /// Calls to a hosted model slot.
    public var hostedCalls: Int { (caseValue["run"]?["slot_calls"]?.array ?? []).filter { $0["kind"]?.string == "hosted" }.count }

    /// Trials T0h: what the clock did for the people ({at_s, at, gate, event, who, …}), in order.
    public var clock: [JSONValue] { finalCase["path"]?["clock"]?.array ?? [] }
    /// People time: how far the virtual clock moved for this case (seconds).
    public var waited: Double { clock.compactMap { $0["at_s"]?.double }.max() ?? 0 }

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
    /// H1: the wires that fired, in order (`<from>><to>` ids, gate answers as `<gate>.on_<answer>`); nil when the case
    /// never ran a recipe by its transitions.
    public var wires: [String]?
    public var rounds: Int?
    /// H1: what the scripted people answered and where the case stood after them; nil when nobody answered.
    public var afterPeople: AfterPeople?
    /// Trials T0h: the people's time line on the virtual clock (`+72h review: reminded rev-acme-gc-reg`); nil when the
    /// clock never moved, so every outcome from before the clock reads the same.
    public var clock: [String]?
    /// Trials T0i: what the stand-ins recorded, one line each (`StandIns.line`); nil when nothing was written, so every
    /// outcome with no write reads as before.
    public var writes: [String]?
    /// Trials T0m: each follow-up's intake answer, one line each (`FollowUpLine.line`); nil for a one-request story, so
    /// every older outcome reads the same.
    public var followUps: [String]?

    public struct AfterPeople: Codable, Equatable, Sendable {
        /// `<gate>: <who> <answer>`, in order.
        public var answers: [String]
        public var state: String?
        public var review: Review?
    }

    enum CodingKeys: String, CodingKey {
        case decision, intents, useCase = "use_case", recipe, reason, state, end, review, steps, citations, warrantHash = "warrant_hash", usd
        case wires, rounds, afterPeople = "after_people", clock, writes, followUps = "follow_ups"
    }

    /// One clock event as a line: `+72h review: reminded rev-acme-gc-reg`.
    public static func clockLine(_ ev: JSONValue) -> String {
        let at = ev["at"]?.string ?? "+0", g = ev["gate"]?.string ?? "?", who = ev["who"]?.string ?? "?"
        switch ev["event"]?.string ?? "" {
        case "reminder": return "\(at) \(g): reminded \(who)"
        case "deputy": return "\(at) \(g): deputy \(who) for \(ev["for"]?.string ?? "?")"
        case "timeout": return "\(at) \(g): timed out, then \(ev["then"]?.string ?? "?")"
        case "answer": return "\(at) \(g): \(who) \(ev["answer"]?.string ?? "?")"
        case let other: return "\(at) \(g): \(other)"
        }
    }

    /// States where a case waits for a person, where it was refused, and where it reached its finish line (I3).
    public static let personStates: Set<String> = ["needs_review", "with_person", "escalated", "approved", "corrected", "rejected"]
    public static let finishStates: Set<String> = ["committed", "finished"]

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
        if let hops = e.finalCase["path"]?["hops"]?.array {
            wires = hops.map { h in h["id"]?.string ?? "\(h["from"]?.string ?? "?")>\(h["to"]?.string ?? "?")" }
            rounds = e.rounds
        }
        if let a = e.afterPeople, !e.answers.isEmpty {
            var rv: Review?
            if let r = a["review"], r != .null {
                rv = Review(queue: r["queue"]?.string, reviewer: r["reviewer_id"]?.string ?? r["reviewer"]?.string, escalated: r["escalated"]?.bool ?? false)
            }
            afterPeople = AfterPeople(answers: e.answers.map { "\($0["gate"]?.string ?? "?"): \($0["who"]?.string ?? "?") \($0["answer"]?.string ?? "?")" },
                                      state: a["state"]?.string, review: rv)
        }
        if e.waited > 0 { clock = e.clock.map(Self.clockLine) }
        if let w = e.writes, !w.isEmpty { writes = w.map(StandIns.line) }
        if !e.followUps.isEmpty {
            let thread = e.finalCase["follow_ups"]?.array ?? []
            followUps = e.followUps.map { a in
                let n = a["follow_up"]?.double
                return FollowUpLine.line(a, elapsed: thread.first { $0["n"]?.double == n }?["elapsed"]?.double)
            }
        }
    }

    /// The baseline bytes: sorted keys, so equal outcomes are equal files.
    public var json: Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
        return (try? enc.encode(self)) ?? Data()
    }
}

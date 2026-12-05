import Foundation

// LAB-2543 · SCN-H0d · System rules (§ 22.7.1): the blueprint's house rules, checked on the evidence of every run in
// every mode on every target. They are not written per scenario (D54): a scenario fails when any rule breaks. H0 has
// R3 (ended at a person, a refusal or a finish line), R5 (nothing invented) and R6 (every step says who decided). R1,
// R2 and R4 need the path and budget levels (H1). Rules are pure: the same list runs in the place, the CLI and CI.

/// One check's verdict, said in one line.
public struct ScenarioFinding: Equatable, Sendable, Codable {
    /// `decision`, `intents_present`, … for an expectation; `R3`, `R5`, `R6` for a rule.
    public var id: String
    public var ok: Bool
    public var message: String
    public init(id: String, ok: Bool, message: String) { self.id = id; self.ok = ok; self.message = message }
}

/// What a rule may know beyond the evidence: the run's mode, which roles had a plug-in slot switched on (and its kind),
/// the case's data class, the recipe's budget and which of its blocks are gates.
public struct RuleContext: Sendable {
    public var mode: RunMode
    public var slotRoles: Set<String>
    /// The scenario's own expected state (a `failed` end is only fine when the scenario says so).
    public var expectedState: String?
    /// The case's data class (`control.data_classes[use_case]`): public, internal, confidential, restricted.
    public var dataClass: String?
    /// Role → the kind of slot switched on for it (`hosted`, `local-file`, `command`).
    public var slotKinds: [String: String]
    /// The recipe's budget: dollars per case, minutes, rounds (nil = no recipe ran).
    public var budget: (usd: Double?, minutes: Double?, rounds: Int?)?
    /// The recipe's gate ids.
    public var gates: Set<String>
    /// The recipe's blocks whose agent's type is a verifier (C5's types: verifier, field-check, checker, judge).
    public var verifierBlocks: Set<String> = []

    public init(mode: RunMode = .mock, slotRoles: Set<String> = [], expectedState: String? = nil, dataClass: String? = nil,
                slotKinds: [String: String] = [:], budget: (usd: Double?, minutes: Double?, rounds: Int?)? = nil, gates: Set<String> = []) {
        self.mode = mode; self.slotRoles = slotRoles; self.expectedState = expectedState
        self.dataClass = dataClass; self.slotKinds = slotKinds; self.budget = budget; self.gates = gates
    }

    /// The context a run on a project has: the recipe's budget and gates, the case's data class from the engine's control.
    public static func of(project: SystemProject, recipe id: String?, useCase: String?, control: JSONValue, mode: RunMode,
                          expectedState: String?, slots: [String: Slot] = [:]) -> RuleContext {
        var ctx = RuleContext(mode: mode, slotRoles: Set(slots.keys), expectedState: expectedState)
        ctx.slotKinds = slots.mapValues { $0.kind.rawValue }
        if let uc = useCase { ctx.dataClass = control["data_classes"]?[uc]?.string }
        if let id, let r = project.recipes.first(where: { $0["id"]?.string == id }) {
            let b = r["budget"]
            ctx.budget = (b?["per_case_usd"]?.double ?? b?["dollars"]?.double, b?["minutes"]?.double, b?["rounds"]?.double.map { Int($0) })
            ctx.gates = Set((r["gates"]?.array ?? []).compactMap { $0["id"]?.string })
            // The same verifiers the static C5 counts: by the agent's declared type.
            for s in r["stages"]?.array ?? [] {
                guard let sid = s["id"]?.string, let role = s["role"]?.string ?? s["id"]?.string,
                      let agent = r["roles"]?[role]?["agent"]?.string,
                      let type = project.agents.first(where: { $0["id"]?.string == agent })?["type"]?.string else { continue }
                if C5LMValueReachesAWriteOnlyThroughAVerifier.verifierTypes.contains(type) { ctx.verifierBlocks.insert(sid) }
            }
        }
        return ctx
    }
}

public protocol SystemRule: Sendable {
    var id: String { get }
    var title: String { get }
    /// The problems this run has with the rule, one line each; empty = the rule held.
    func check(_ e: ScenarioEvidence, _ ctx: RuleContext) -> [String]
}

public enum SystemRules {
    /// The rules every run is held to, in order.
    public static let all: [any SystemRule] = [R1NothingSensitiveReachedAHostedModel(), R2ModelOutputVerifiedBeforeAnyWrite(), R3EndsSomewhere(),
                                                 R4WithinTheRecipesBudget(), R5NothingInvented(), R6EveryStepSaysWhoDecided()]

    public static func check(_ e: ScenarioEvidence, _ ctx: RuleContext, rules: [any SystemRule] = all) -> [ScenarioFinding] {
        rules.map { r in
            let p = r.check(e, ctx)
            return ScenarioFinding(id: r.id, ok: p.isEmpty, message: p.isEmpty ? r.title : p.joined(separator: "; "))
        }
    }
}

/// R3 · Every case ended at a person, a refusal or a finish line: never `running`; `failed` only when expected.
public struct R3EndsSomewhere: SystemRule {
    public let id = "R3"
    public let title = "ended at a person, a refusal or a finish line"
    public init() {}
    public func check(_ e: ScenarioEvidence, _ ctx: RuleContext) -> [String] {
        guard e.caseValue != .null else { return ["no case: the request ended nowhere"] }
        let s = e.caseValue["state"]?.string ?? ""
        if s == "failed", ctx.expectedState == "failed" { return [] }
        if NormalisedOutcome.end(ofState: s) != nil { return [] }
        let why = e.caseValue["error"]?.string.map { " (\($0))" } ?? e.runError.map { " (\($0))" } ?? ""
        return ["the case ended in \(s.isEmpty ? "no state" : s)\(why), not at a person, a refusal or a finish line"]
    }
}

/// R5 · Nothing invented: every model step answered from a recording (and says which), from a plug-in slot that was
/// switched on, or had no answer and said so (its `on_missing` rule: a person, a failed step, or the fixed template).
public struct R5NothingInvented: SystemRule {
    public let id = "R5"
    public let title = "nothing invented: every model step is a recording, a slot, or said out loud"
    public init() {}

    static let modelBy: Set<String> = ["model", "small model", "language model", "small-model", "language-model"]

    public func check(_ e: ScenarioEvidence, _ ctx: RuleContext) -> [String] {
        var out: [String] = []
        for s in e.caseSteps {
            let role = s["role"]?.string ?? "?", agent = s["agent"]?.string ?? role
            let mode = s["mode"]?.string ?? "", by = s["by"]?.string ?? "", decided = s["decided_by"]?.string ?? ""
            let isModel = Self.modelBy.contains(by) || ["mock", "no recording", "real + mock"].contains(mode) || mode.hasPrefix("plug-in")
            guard isModel else { continue }
            switch mode {
            case "mock":
                if s["recorded_from"] == nil || s["recorded_from"] == .null { out.append("\(role) answered as a recording but names none (no recorded_from)") }
            case "no recording":
                // Said out loud: the step names no model as its decider (or its result is the on_missing outcome) and
                // its summary says what happened instead.
                let said = decided == "no recording" || ["escalate", "failed", "skipped"].contains(s["result"]?.string ?? "")
                if !said || (s["output_summary"]?.string ?? "").isEmpty {
                    out.append("\(role) had no recording and did not say what happened instead")
                }
            case "skipped":
                break
            default:
                if decided.hasPrefix("template") { break }         // on_missing: fallback-template, said in decided_by
                if mode == "real" || mode == "real + mock" || mode.hasPrefix("plug-in") {
                    if ctx.mode == .mock || !(ctx.slotRoles.contains(role) || ctx.slotRoles.contains(agent)) {
                        out.append("\(role) answered as a live model (mode \(mode)) with no slot switched on")
                    }
                } else {
                    out.append("\(role) has mode \(mode.isEmpty ? "none" : mode): not a recording, a slot or a said-out-loud miss")
                }
            }
        }
        // The intake's own small model (refinement), when the customer switched it on.
        for s in e.intakeSteps where s["step"]?.string == "refinement" {
            let mode = s["mode"]?.string ?? ""
            switch mode {
            case "mock":
                let rf = e.intake["refinement"]?["recorded_from"]
                if rf == nil || rf == .null { out.append("refinement answered as a recording but names none") }
            case "no recording": break                               // said in the step; the rules score stands
            case "real":
                if ctx.mode == .mock || !(ctx.slotRoles.contains("refinement") || ctx.slotRoles.contains("intent-refiner")) {
                    out.append("refinement answered as a live model with no slot switched on")
                }
            default: out.append("refinement has mode \(mode.isEmpty ? "none" : mode)")
            }
        }
        return out
    }
}

/// R6 · Every step says who decided: `decided_by` on every intake and case step, a reviewer on every gate answer.
public struct R6EveryStepSaysWhoDecided: SystemRule {
    public let id = "R6"
    public let title = "every step says who decided"
    public init() {}
    public func check(_ e: ScenarioEvidence, _ ctx: RuleContext) -> [String] {
        var out: [String] = []
        for s in e.intakeSteps + e.caseSteps where (s["decided_by"]?.string ?? "").trimmingCharacters(in: .whitespaces).isEmpty {
            out.append("step \(s["step"]?.string ?? s["role"]?.string ?? "?") does not say who decided")
        }
        for d in e.finalCase["decisions"]?.array ?? [] where (d["reviewer"]?.string ?? "").trimmingCharacters(in: .whitespaces).isEmpty {
            out.append("a gate answer (\(d["decision"]?.string ?? "?")) names no reviewer")
        }
        return out
    }
}

/// R1 · Nothing restricted or confidential reached a hosted model (pairs with C2). Read from the slot calls the run made
/// (every hosted call is recorded, also when the slot guard in `PUT /emulator/slots` was bypassed) and from the slots
/// switched on for roles whose steps answered live.
public struct R1NothingSensitiveReachedAHostedModel: SystemRule {
    public let id = "R1"
    public let title = "nothing restricted or confidential reached a hosted model"
    public init() {}
    static let sensitive: Set<String> = ["restricted", "confidential"]

    public func check(_ e: ScenarioEvidence, _ ctx: RuleContext) -> [String] {
        let dc = (ctx.dataClass ?? e.caseValue["data_class"]?.string ?? "").lowercased()
        guard Self.sensitive.contains(dc) else { return [] }
        var roles: [String] = []
        for c in e.caseValue["run"]?["slot_calls"]?.array ?? [] where c["kind"]?.string == "hosted" {
            let r = c["role"]?.string ?? "?"
            if !roles.contains(r) { roles.append(r) }
        }
        for s in e.caseSteps {
            let role = s["role"]?.string ?? "", agent = s["agent"]?.string ?? role
            let mode = s["mode"]?.string ?? ""
            guard mode == "real" || mode == "real + mock" || mode.hasPrefix("plug-in") else { continue }
            if ctx.slotKinds[role] == "hosted" || ctx.slotKinds[agent] == "hosted", !roles.contains(agent), !roles.contains(role) { roles.append(role) }
        }
        return roles.map { "\($0) sent \(dc) data to a hosted model" }
    }
}

/// R2 · Every language model's output passed a verifier or a gate before any write (pairs with C5, the same verifiers).
/// In step order: after a step played by a language model, a write (committer, outbox) needs a verifier step or a gate
/// between the two. A verifier is a block whose agent's type C5 counts (verifier, field-check, checker, judge); a block
/// with no typed agent counts by its part (checker, prover, judge, verifier).
public struct R2ModelOutputVerifiedBeforeAnyWrite: SystemRule {
    public let id = "R2"
    public let title = "every language model's output passed a verifier or a gate before any write"
    public init() {}
    static let languageModel: Set<String> = ["model", "language model", "language-model"]
    static let verifiers: Set<String> = ["checker", "prover", "judge", "verifier"]
    static let writes: Set<String> = ["committer", "write", "outbox"]

    public func check(_ e: ScenarioEvidence, _ ctx: RuleContext) -> [String] {
        let steps = e.finalCase["steps"]?.array ?? e.caseSteps
        func isWrite(_ s: JSONValue) -> Bool {
            Self.writes.contains(s["kind"]?.string ?? "") || s["result"]?.string == "committed" || s["writes"]?.bool == true
        }
        // A gate passed between step i and step j: a hop into a gate recorded after step i (1-based counts).
        let gateAfter = e.hops.filter { h in
            let to = h["to"]?.string ?? ""
            return ctx.gates.contains(to) || (h["when"]?["gate_answer"] != nil)
        }.compactMap { $0["after_step"]?.double.map { Int($0) } }
        var out: [String] = []
        for (i, m) in steps.enumerated() where Self.languageModel.contains(m["by"]?.string ?? "") && m["mode"]?.string != "skipped" {
            guard let j = steps[(i + 1)...].firstIndex(where: isWrite) else { continue }
            let verified = steps[(i + 1)..<j].contains {
                ctx.verifierBlocks.contains($0["block_id"]?.string ?? "") || Self.verifiers.contains($0["kind"]?.string ?? "")
            }
            let gated = gateAfter.contains { $0 > i && $0 <= j }
            if !verified && !gated {
                out.append("\(m["role"]?.string ?? "?")'s output reached the write at \(steps[j]["role"]?.string ?? "?") with no verifier or gate between")
            }
        }
        return out
    }
}

/// R4 · Within the recipe's budget (pairs with C6): dollars per case, minutes, rounds.
public struct R4WithinTheRecipesBudget: SystemRule {
    public let id = "R4"
    public let title = "within the recipe's budget"
    public init() {}
    public func check(_ e: ScenarioEvidence, _ ctx: RuleContext) -> [String] {
        guard let b = ctx.budget, e.caseValue["run"] != nil, e.caseValue["run"] != .null else { return [] }
        var out: [String] = []
        if let usd = b.usd, e.usd > usd + 1e-9 { out.append(String(format: "spent $%.4f of a $%.4f budget per case", e.usd, usd)) }
        if let m = b.minutes, e.seconds > m * 60 { out.append(String(format: "took %.1f s of a %.0f-minute budget", e.seconds, m)) }
        let rounds = e.rounds ?? 1
        if rounds > (b.rounds ?? 1) { out.append("ran \(rounds) rounds of \(b.rounds ?? 1)") }
        return out
    }
}

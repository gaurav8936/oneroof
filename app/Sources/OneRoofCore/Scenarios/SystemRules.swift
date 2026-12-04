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

/// What a rule may know beyond the evidence: the run's mode and which roles had a plug-in slot switched on.
public struct RuleContext: Sendable {
    public var mode: RunMode
    public var slotRoles: Set<String>
    /// The scenario's own expected state (a `failed` end is only fine when the scenario says so).
    public var expectedState: String?
    public init(mode: RunMode = .mock, slotRoles: Set<String> = [], expectedState: String? = nil) {
        self.mode = mode; self.slotRoles = slotRoles; self.expectedState = expectedState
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
    public static let all: [any SystemRule] = [R3EndsSomewhere(), R5NothingInvented(), R6EveryStepSaysWhoDecided()]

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
        for d in e.caseValue["decisions"]?.array ?? [] where (d["reviewer"]?.string ?? "").trimmingCharacters(in: .whitespaces).isEmpty {
            out.append("a gate answer (\(d["decision"]?.string ?? "?")) names no reviewer")
        }
        return out
    }
}

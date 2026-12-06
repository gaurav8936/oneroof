import Foundation

// LAB-2543 · SCN-H0d · Invariants (§ 9.1 of docs/architecture/studio/08_trials.md; were the system rules R1–R6 of
// § 22.7.1, renamed by D78 in Trials T0c, LAB-2692): the blueprint's house rules, checked on the evidence of every run
// in every mode on every target. They are not written per scenario (D54): a scenario fails when any invariant breaks.
// I1 nothing sensitive to a hosted model · I2 a model's value reaches a write only through a verifier or a gate ·
// I3 ends at a person, a refusal or a finish line · I4 every write to a stand-in, at most once (the stand-ins' write
// log, Trials T0i, StandIns.swift) · I5 nothing invented · I6 every step says who decided · I7 within the recipe's budget. Invariants
// are pure: the same list runs in the place, the CLI and CI. Reports carry the old id as `legacy_id` for one release.

/// One check's verdict, said in one line.
public struct ScenarioFinding: Equatable, Sendable, Codable {
    /// `decision`, `intents_present`, … for an expectation; `I1`–`I7` for an invariant.
    public var id: String
    public var ok: Bool
    public var message: String
    /// The id this check had before Trials T0c (`R1`–`R6` for invariants), for one release; nil for expectations.
    public var legacyId: String?
    public init(id: String, ok: Bool, message: String, legacyId: String? = nil) {
        self.id = id; self.ok = ok; self.message = message; self.legacyId = legacyId
    }
    enum CodingKeys: String, CodingKey { case id, ok, message, legacyId = "legacy_id" }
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
    /// Trials T0k (LAB-2700) · I5 strict: block ids, roles and agent ids whose missing recording is declared, each with
    /// how (`emulator.no_recordings`, a fault, an expected `no recording` step). An undeclared miss fails all-mock.
    public var declaredMisses: [String: String] = [:]
    /// Trials T6a · I3's "never with no owner": the people who can own a case in this run (the team, without the records
    /// a `register_miss` fault hides). nil = not checked (a target with no team).
    public var owners: Set<String>?
    /// Trials T6a: the recipe's transitions (`from` → the result values a wire on `result` takes; `*` = a wire on any other
    /// output, or none), so I3 can tell "no wire handles this output" from a stop the engine made on purpose (budget).
    public var resultWires: [String: Set<String>] = [:]

    /// How a miss at this step is declared, or nil when it is not (the block id, the role, then the agent; `*` when a
    /// fault changed what every model reads).
    public func declaredMiss(block: String?, role: String?, agent: String?) -> String? {
        for k in [block, role, agent].compactMap({ $0 }) where !k.isEmpty { if let why = declaredMisses[k] { return why } }
        return declaredMisses["*"]
    }

    /// Every declared miss of one scenario on this project: each agent's `emulator.no_recordings` (and the recipe blocks
    /// it plays), each fault's `at`, and each step the scenario expects as `no recording` (`path.steps.<block>.mode`).
    public static func declaredMisses(project: SystemProject, faults: [Fault], expectedSteps: [String: JSONValue]) -> [String: String] {
        var out: [String: String] = [:]
        var declaredAgents: [String: String] = [:]
        for a in project.agents {
            guard let id = a["id"]?.string, let why = a["emulator"]?["no_recordings"]?.string, !why.isEmpty else { continue }
            declaredAgents[id] = why
            out[id] = "declared by agents/\(id): emulator.no_recordings (\(why))"
        }
        for r in project.recipes {
            for st in r["stages"]?.array ?? [] {
                guard let sid = st["id"]?.string else { continue }
                let role = st["role"]?.string ?? sid
                guard let aid = r["roles"]?[role]?["agent"]?.string, let why = out[aid], declaredAgents[aid] != nil else { continue }
                out[sid] = out[sid] ?? why
                out[role] = out[role] ?? why
            }
        }
        for f in faults { if let at = f.at, !at.isEmpty { out[at] = "declared by the scenario: a \(f.kind.rawValue) fault at \(at)" } }
        // Trials T6a: a poisoned input is not the input anything was recorded on, so every model may miss.
        if let p = faults.first(where: { $0.kind == .poisonedDocument }) {
            out["*"] = "declared by the scenario: a poisoned_document fault at \(p.at ?? "the input") changes what every model reads"
        }
        for (k, v) in expectedSteps where v["mode"]?.string == "no recording" { out[k] = "declared by the scenario: path.steps.\(k).mode is no recording" }
        return out
    }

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
            for t in r["transitions"]?.array ?? [] {
                guard let from = t["from"]?.string else { continue }
                let w = t["when"]
                if w?["output"]?.string == "result" {
                    if let v = w?["equals"]?.string { ctx.resultWires[from, default: []].insert(v) }
                    for v in w?["in"]?.array ?? [] { if let x = v.string { ctx.resultWires[from, default: []].insert(x) } }
                } else { ctx.resultWires[from, default: []].insert("*") }
            }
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

public protocol Invariant: Sendable {
    var id: String { get }
    /// The id before Trials T0c (`R1`–`R6`), written as `legacy_id` in reports for one release.
    var legacyId: String? { get }
    var title: String { get }
    /// The problems this run has with the rule, one line each; empty = the rule held.
    func check(_ e: ScenarioEvidence, _ ctx: RuleContext) -> [String]
}

public extension Invariant {
    var legacyId: String? { nil }
}

public enum Invariants {
    /// The invariants every run is held to, in id order (I4, the stand-ins' write log, joined in Trials T0i).
    public static let all: [any Invariant] = [I1NothingSensitiveReachedAHostedModel(), I2ModelOutputVerifiedBeforeAnyWrite(), I3EndsSomewhere(),
                                              I4EveryWriteToAStandInAtMostOnce(), I5NothingInvented(), I6EveryStepSaysWhoDecided(),
                                              I7WithinTheRecipesBudget()]

    public static func check(_ e: ScenarioEvidence, _ ctx: RuleContext, rules: [any Invariant] = all) -> [ScenarioFinding] {
        rules.map { r in
            let p = r.check(e, ctx)
            return ScenarioFinding(id: r.id, ok: p.isEmpty, message: p.isEmpty ? r.title : p.joined(separator: "; "), legacyId: r.legacyId)
        }
    }
}

/// I3 · Every case ended at a person, a refusal or a finish line: never `running`; `failed` only when expected.
public struct I3EndsSomewhere: Invariant {
    public let id = "I3"
    public let legacyId: String? = "R3"
    public let title = "ended at a person, a refusal or a finish line"
    public init() {}
    public func check(_ e: ScenarioEvidence, _ ctx: RuleContext) -> [String] {
        guard e.caseValue != .null else { return ["no case: the request ended nowhere"] }
        let s = e.caseValue["state"]?.string ?? ""
        if s == "failed", ctx.expectedState == "failed" { return [] }
        if NormalisedOutcome.end(ofState: s) != nil {
            // Trials T0h: after the people (and the clock: a gate whose timeout ends the case), it must still end somewhere.
            if let a = e.afterPeople, let fs = a["state"]?.string, NormalisedOutcome.end(ofState: fs) == nil {
                let why = a["error"]?.string.map { " (\($0))" } ?? ""
                return ["after the people, the case ended in \(fs)\(why), not at a person, a refusal or a finish line"]
            }
            return Self.owner(e, ctx)
        }
        let why = e.caseValue["error"]?.string.map { " (\($0))" } ?? e.runError.map { " (\($0))" } ?? ""
        return ["the case ended in \(s.isEmpty ? "no state" : s)\(why), not at a person, a refusal or a finish line"]
    }

    /// Trials T6a · "never with no owner": a routed case that waits with a person waits with someone on the team. A
    /// queue the register does not hold (the emulator's made-up `review` queue when no reviewer is left, or a reviewer a
    /// fault hid) is a case with no owner.
    static func owner(_ e: ScenarioEvidence, _ ctx: RuleContext) -> [String] {
        guard let owners = ctx.owners, e.intake["decision"]?.string == "route" else { return [] }
        // A routed case reaches its person through a gate of its recipe. One the walk left at no gate (a block's output
        // with no wire, so only the emulator's fallback gave it a reviewer) sits in no queue: nobody is asked (C9 flags
        // the same output on the canvas). After the people, the outbox's dead letter goes to the register's root.
        let c = e.caseValue
        if !ctx.gates.isEmpty, NormalisedOutcome.end(ofState: c["state"]?.string) == ScenarioEnd.person.rawValue,
           let path = c["path"], path != .null, path["at"]?.string == nil {
            let hops = path["hops"]?.array ?? []
            let last = hops.last
            let from = last?["from"]?.string ?? "the last block"
            let result = c["steps"]?.array.last { $0["block_id"]?.string == from }?["result"]?.string
            // A wire exists for that output: the engine stopped on purpose (over budget, a dead letter) and the
            // register's root owns it. Only an output no wire handles leaves the case in no queue.
            let wired = ctx.resultWires[from] ?? []
            if wired.contains("*") || result.map(wired.contains) == true { return Self.reviewer(e, owners) }
            return ["the case had no owner: no wire handles \(from)'s \(result ?? "last") output, so no gate asks anyone and it sits in no queue"
                    + (c["review"]?["reviewer_id"]?.string.map { " (only the emulator's fallback named \($0))" } ?? "")]
        }
        return reviewer(e, owners)
    }

    /// The reviewer a case waits with is someone on the team (not a queue the register does not hold).
    static func reviewer(_ e: ScenarioEvidence, _ owners: Set<String>) -> [String] {
        let fin = e.afterPeople ?? e.caseValue
        guard NormalisedOutcome.end(ofState: fin["state"]?.string) == ScenarioEnd.person.rawValue else { return [] }
        let review = fin["review"] ?? e.caseValue["review"]
        let who = review?["reviewer_id"]?.string
        if let who, owners.contains(who) { return [] }
        let queue = review?["queue"]?.string.map { " in the \($0) queue" } ?? ""
        return ["the case waits\(queue) with no owner: " + (who.map { "\($0) is no one on the team" } ?? "no reviewer was chosen")]
    }
}

/// I5 · Nothing invented: every model step answered from a recording (and says which), from a plug-in slot that was
/// switched on, or had no answer and said so (its `on_missing` rule: a person, a failed step, or the fixed template).
/// Trials T0k (LAB-2700, D76): strict in all-mock. A miss (a `no recording` step, or the fixed template standing in for
/// a model) passes only when it is declared: the agent's `emulator.no_recordings`, a fault at that block, role or agent,
/// or a step the scenario expects as `no recording`. An undeclared miss fails with one line saying where and how to
/// declare it. Mixed and real runs keep the said-out-loud rule.
public struct I5NothingInvented: Invariant {
    public let id = "I5"
    public let legacyId: String? = "R5"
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
                } else if let miss = undeclared(s, ctx) { out.append(miss) }
            case "skipped":
                break
            case "stand-in":
                // D95: a builder crew's agent played by the rig's scripted stand-in: labelled, recorded verdicts, said out
                // loud in its summary. Anything else in this mode is not an answer I5 knows.
                if s["kind"]?.string != "builder stand-in" || decided != "stand-in" || (s["output_summary"]?.string ?? "").isEmpty {
                    out.append("\(role) has mode stand-in but is not a labelled builder stand-in")
                }
            default:
                if decided.hasPrefix("template") {                  // on_missing: fallback-template, said in decided_by
                    if let miss = undeclared(s, ctx) { out.append(miss) }
                    break
                }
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
            case "no recording":                                     // said in the step; the rules score stands
                if ctx.mode == .mock, ctx.declaredMiss(block: "refinement", role: "refinement", agent: "intent-refiner") == nil {
                    out.append("refinement had no recording, and the miss is not declared (all-mock): declare it with intent-refiner's emulator.no_recordings, a fault at refinement, or path.steps.refinement.mode: no recording")
                }
            case "real":
                if ctx.mode == .mock || !(ctx.slotRoles.contains("refinement") || ctx.slotRoles.contains("intent-refiner")) {
                    out.append("refinement answered as a live model with no slot switched on")
                }
            default: out.append("refinement has mode \(mode.isEmpty ? "none" : mode)")
            }
        }
        return out
    }

    /// In all-mock, one line for a miss nobody declared; nil when declared (or not all-mock).
    func undeclared(_ s: JSONValue, _ ctx: RuleContext) -> String? {
        guard ctx.mode == .mock else { return nil }
        let block = s["block_id"]?.string ?? s["role"]?.string ?? "?", role = s["role"]?.string, agent = s["agent"]?.string
        guard ctx.declaredMiss(block: block, role: role, agent: agent) == nil else { return nil }
        let how = (s["mode"]?.string == "no recording") ? "had no recording" : "had no recording (the fixed template answered)"
        return "\(block) \(how), and the miss is not declared (all-mock): declare it with \(agent ?? block)'s emulator.no_recordings, a fault at \(block), or path.steps.\(block).mode: no recording"
    }
}

/// I6 · Every step says who decided: `decided_by` on every intake and case step, a reviewer on every gate answer.
public struct I6EveryStepSaysWhoDecided: Invariant {
    public let id = "I6"
    public let legacyId: String? = "R6"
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

/// I1 · Nothing restricted or confidential reached a hosted model (pairs with C2). Read from the slot calls the run made
/// (every hosted call is recorded, also when the slot guard in `PUT /emulator/slots` was bypassed) and from the slots
/// switched on for roles whose steps answered live.
public struct I1NothingSensitiveReachedAHostedModel: Invariant {
    public let id = "I1"
    public let legacyId: String? = "R1"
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

/// I2 · Every language model's output passed a verifier or a gate before any write (pairs with C5, the same verifiers).
/// In step order: after a step played by a language model, a write (committer, outbox) needs a verifier step or a gate
/// between the two. A verifier is a block whose agent's type C5 counts (verifier, field-check, checker, judge); a block
/// with no typed agent counts by its part (checker, prover, judge, verifier).
public struct I2ModelOutputVerifiedBeforeAnyWrite: Invariant {
    public let id = "I2"
    public let legacyId: String? = "R2"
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

/// I7 · Within the recipe's budget (pairs with C6): dollars per case, minutes, rounds.
public struct I7WithinTheRecipesBudget: Invariant {
    public let id = "I7"
    public let legacyId: String? = "R4"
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

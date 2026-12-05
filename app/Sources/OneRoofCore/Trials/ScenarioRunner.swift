import Foundation

// LAB-2541 · SCN-H0b · Running scenarios (§ 22.4, § 22.14). Each scenario gets its own fresh target (an in-memory
// EmulatorEngine, D51) and the scenarios run in parallel. A run sends the request through intake, runs the case when it
// is routed, reads the case and its trace, and then checks the outcome expectations (H0) and the system rules. Path,
// budget, people and faults (H1) are listed as not checkable yet and never counted as a pass of those levels; a
// scenario with faults is skipped until faults exist, because running it without them would prove nothing.

public enum ScenarioResult: Equatable, Sendable {
    case pass
    case fail
    /// Expectations and rules held, but the normalised outcome differs from the accepted baseline (H2, § 22.6).
    case changed
    case skipped(String)
    // `unsteady` (real mode, H7) joins later.

    public var label: String {
        switch self { case .pass: return "pass"; case .fail: return "fail"; case .changed: return "changed"; case .skipped: return "skipped" }
    }
}

public struct ScenarioRun: Sendable {
    public var scenario: ScenarioID
    public var mode: RunMode
    public var target: TargetKind
    public var evidence: ScenarioEvidence?
    public var outcome: NormalisedOutcome?
    public var expectations: [ScenarioFinding]
    public var rules: [ScenarioFinding]
    /// Expectations written but not checkable in this phase (path, budget, after_people, people, unknown keys).
    public var notCheckable: [String]
    public var seconds: Double
    public var result: ScenarioResult
    /// How the outcome compares with the accepted baseline (H2); `notCompared` until `Baselines.compare` runs.
    public var baseline: BaselineStatus = .notCompared
    /// The outcome diff against the baseline when `changed`, first divergence first.
    public var baselineDiff: [String] = []

    /// One line: `r10-payment-refused: decision refuse, expected route`, or the skip reason, or `… pass`.
    public var line: String {
        switch result {
        case .pass: return "\(scenario): pass"
        case .skipped(let why): return "\(scenario): skipped (\(why))"
        case .changed: return "\(scenario): changed: " + (baselineDiff.first ?? "the outcome differs from its baseline")
        case .fail:
            let first = expectations.first { !$0.ok }.map(\.message) ?? rules.first { !$0.ok }.map { "\($0.id) \($0.message)" } ?? "failed"
            return "\(scenario): \(first)"
        }
    }
}

public struct SuiteRun: Sendable {
    public var mode: RunMode
    public var target: TargetKind
    public var runs: [ScenarioRun]
    /// Scenario files that would not load (file → problem); each counts as not passed.
    public var problems: [String: String]
    public var seconds: Double

    public var passed: Int { runs.filter { $0.result == .pass }.count }
    public var total: Int { runs.count + problems.count }
    public var failures: [String] { runs.filter { $0.result != .pass }.map(\.line) + problems.keys.sorted().map { "\($0): \(problems[$0]!)" } }
    public func run(_ id: ScenarioID) -> ScenarioRun? { runs.first { $0.scenario == id } }
}

public struct ScenarioRunner: Sendable {
    public let project: SystemProject
    public var mode: RunMode
    /// Run scenarios side by side (each on its own engine). Off for timing one at a time.
    public var parallel: Bool

    /// The people's default answers (`scenarios/cast.yaml`, D47) and what is wrong with the file.
    public let cast: Cast
    public let castProblems: [String]

    public init(project: SystemProject, mode: RunMode = .mock, parallel: Bool = true) {
        self.project = project; self.mode = mode; self.parallel = parallel
        (cast, castProblems) = Cast.load(project)
    }

    /// Every scenario in the project's `scenarios/` folder.
    public func runAll() -> SuiteRun {
        let loaded = ScenarioCodec.load(project)
        var s = run(loaded.scenarios)
        s.problems = loaded.problems
        // A cast that names someone the register does not know is a problem of the suite (X10).
        if !castProblems.isEmpty { s.problems[Cast.file(for: project)] = castProblems.joined(separator: "; ") }
        return s
    }

    public func run(_ scenarios: [Scenario]) -> SuiteRun {
        let t0 = Date()
        var runs = [ScenarioRun?](repeating: nil, count: scenarios.count)
        if parallel && scenarios.count > 1 {
            let lock = NSLock()
            DispatchQueue.concurrentPerform(iterations: scenarios.count) { i in
                let r = run(scenarios[i])
                lock.lock(); runs[i] = r; lock.unlock()
            }
        } else {
            for (i, s) in scenarios.enumerated() { runs[i] = run(s) }
        }
        return SuiteRun(mode: mode, target: .emulator, runs: runs.compactMap { $0 }, problems: [:], seconds: Date().timeIntervalSince(t0))
    }

    /// One scenario on a fresh emulator.
    public func run(_ s: Scenario) -> ScenarioRun {
        let t0 = Date()
        func skipped(_ why: String) -> ScenarioRun {
            ScenarioRun(scenario: s.id, mode: mode, target: .emulator, evidence: nil, outcome: nil, expectations: [], rules: [],
                        notCheckable: [], seconds: Date().timeIntervalSince(t0), result: .skipped(why))
        }
        func failed(_ findings: [ScenarioFinding]) -> ScenarioRun {
            ScenarioRun(scenario: s.id, mode: mode, target: .emulator, evidence: nil, outcome: nil, expectations: findings, rules: [],
                        notCheckable: [], seconds: Date().timeIntervalSince(t0), result: .fail)
        }
        guard mode == .mock else { return skipped("only all-mock runs exist yet") }
        guard s.allows(mode) else { return skipped("not allowed in \(mode.rawValue) mode") }
        // V2 F4 / SCN-H5d: a drafted scenario (`ghost: true`, "Make this a scenario") counts only once accepted.
        if s.extra["ghost"]?.bool == true { return skipped("ghost: a drafted scenario, delete `ghost: true` to make it count") }
        if let safe = s.safeOn, !safe.contains(.emulator) { return skipped("not safe on the emulator") }
        let req = Self.requestBody(s.request, project: project)
        guard let body = req.body else { return skipped(req.problem ?? "no request") }
        let sample = req.sample

        // What the scenario script says, read before anything runs: a broken script fails, it never half-runs.
        let script: Script
        do { script = try Script(s, project: project) } catch {
            return failed([ScenarioFinding(id: "scenario", ok: false, message: (error as? LocalizedError)?.errorDescription ?? "\(error)")])
        }
        // Faults run in mock and mixed only, on the emulator only (D59).
        if !script.faults.isEmpty && mode == .real { return skipped("faults run in mock and mixed mode only") }

        let target = EmulatorTarget(project: project)
        var evidence: ScenarioEvidence
        var peopleFindings = script.unknownPeople
        do {
            if !script.faults.isEmpty { try target.setFaults(FaultPlan(script.faults)) }
            if let c = s.controls, !c.object.isEmpty { try target.setControl(c) }
            let a = try target.intake(body, sample: sample)
            evidence = ScenarioEvidence(intake: a)
            if let cid = a["case_id"]?.string {
                if a["decision"]?.string == "route" {
                    do { _ = try target.run(case: cid) } catch { evidence.runError = (error as? LocalizedError)?.errorDescription ?? "\(error)" }
                }
                evidence.caseValue = try target.caseValue(cid)
                evidence.trace = try target.trace(case: cid)["steps"]?.array ?? []
                peopleFindings += try answerGates(cid, target: target, script: script, evidence: &evidence)
            }
        } catch {
            return failed([ScenarioFinding(id: "request", ok: false, message: "the emulator refused the request: " + ((error as? LocalizedError)?.errorDescription ?? "\(error)"))])
        }

        let outcome = NormalisedOutcome(evidence)
        var exp = Self.checkOutcome(s.expect.outcome, outcome, evidence)
        exp += Self.checkAfterPeople(s.expect.outcome?.extra["after_people"], evidence)
        exp += peopleFindings
        if let p = script.path { exp += p.check(evidence) }
        if let b = script.budget { exp += b.check(evidence) }
        let ctx = RuleContext.of(project: project, recipe: evidence.intake["recipe"]?.string, useCase: evidence.intake["use_case"]?.string,
                                 control: target.engine.call("GET", "/control"), mode: mode, expectedState: s.expect.outcome?.state)
        let rules = Invariants.check(evidence, ctx)
        let ok = exp.allSatisfy(\.ok) && rules.allSatisfy(\.ok)
        return ScenarioRun(scenario: s.id, mode: mode, target: .emulator, evidence: evidence, outcome: outcome, expectations: exp, rules: rules,
                           notCheckable: Self.notCheckable(s, script), seconds: Date().timeIntervalSince(t0), result: ok ? .pass : .fail)
    }

    /// A scenario's script beyond the outcome: path, budget, people, faults (H1).
    struct Script {
        var path: PathExpect?
        var budget: BudgetExpect?
        /// nil = the cast's defaults answer; [] = nobody answers.
        var people: [ScriptedAnswer]?
        var faults: [Fault] = []
        var unknownPeople: [ScenarioFinding] = []

        init(_ s: Scenario, project: SystemProject) throws {
            if let p = s.expect.extra["path"], p != .null { path = try PathExpect.from(p) }
            if let b = s.expect.extra["budget"], b != .null { budget = try BudgetExpect.from(b) }
            if let pv = s.extra["people"], pv != .null {
                guard case .array(let a) = pv else { throw Fault.Problem(message: "people must be a list of {who, at, answer}") }
                people = try a.enumerated().map { try ScriptedAnswer.from($1, "people[\($0)]") }
                let known = Cast.knownPeople(project)
                for x in people! where !known.contains(x.who) {
                    unknownPeople.append(ScenarioFinding(id: "people", ok: false, message: "people: \(x.who) is not in \(Cast.registerName(project))"))
                }
            }
            if let fv = s.extra["faults"], fv != .null {
                guard case .array(let a) = fv else { throw Fault.Problem(message: "faults must be a list of {at, kind, …}") }
                faults = try a.map(Fault.from)
            }
        }
    }

    /// The people answer each gate the case waits at, in turn: the scenario's own `people` in order, else the cast's
    /// default for the reviewer the case waits with. At most five answers (an escalation loop stops there).
    func answerGates(_ cid: String, target: ScenarioTarget, script: Script, evidence e: inout ScenarioEvidence) throws -> [ScenarioFinding] {
        var findings: [ScenarioFinding] = []
        var current = e.caseValue
        var used = Set<Int>()
        for _ in 0..<5 {
            guard let g = current["path"]?["at"]?.string else { break }
            let waitsWith = current["review"]?["reviewer_id"]?.string
            var a: ScriptedAnswer?
            if let people = script.people {
                if let i = people.indices.first(where: { !used.contains($0) && (people[$0].at == nil || people[$0].at == g) }) {
                    used.insert(i); a = people[i]
                    if let w = waitsWith, a!.who != w {
                        findings.append(ScenarioFinding(id: "people", ok: false, message: "people: \(a!.who) answered at \(g), but the case waits with \(w)"))
                    }
                }
            } else if let w = waitsWith, let d = cast.answer(for: w) {
                a = ScriptedAnswer(who: w, at: g, answer: d.answer, note: d.note, corrections: d.corrections)
            }
            guard let answer = a else { break }
            current = try target.decide(case: cid, answer)
            e.answers.append(.object(["gate": .string(g), "who": .string(answer.who), "answer": .string(answer.answer)]))
        }
        if !e.answers.isEmpty { e.afterPeople = current }
        for (i, p) in (script.people ?? []).enumerated() where !used.contains(i) {
            findings.append(ScenarioFinding(id: "people", ok: false, message: "people: \(p.who) never answered at \(p.at ?? "a gate"): the case did not wait there"))
        }
        return findings
    }

    /// `after_people: {state, review: {queue, reviewer, escalated}}`: where the case stood after the people answered.
    static func checkAfterPeople(_ v: JSONValue?, _ e: ScenarioEvidence) -> [ScenarioFinding] {
        guard let v, case .object(let o) = v else { return [] }
        var out: [ScenarioFinding] = []
        let c = e.afterPeople
        func add(_ id: String, _ got: String?, _ want: String) {
            let ok = got == want
            out.append(ScenarioFinding(id: "after_people.\(id)", ok: ok, message: "after the people, \(id) \(got ?? (c == nil ? "none (nobody answered)" : "none"))" + (ok ? "" : ", expected \(want)")))
        }
        if let s = o["state"]?.string { add("state", c?["state"]?.string, s) }
        if let r = o["review"] {
            if let q = r["queue"]?.string { add("review.queue", c?["review"]?["queue"]?.string, q) }
            if let w = r["reviewer"]?.string { add("review.reviewer", c?["review"]?["reviewer_id"]?.string, w) }
            if let x = r["escalated"]?.bool { add("review.escalated", c?["review"]?["escalated"]?.bool.map { String($0) }, String(x)) }
        }
        return out
    }

    /// The `POST /intake` body: a sample from `data/requests/` without its answer key (`expected`, `teaches`), with
    /// the scenario's overrides; or the inline request.
    static func requestBody(_ r: ScenarioRequest?, project: SystemProject) -> (body: JSONValue?, sample: String?, problem: String?) {
        switch r {
        case nil: return (nil, nil, "no request")
        case .inline(let v): return (v, nil, nil)
        case .sample(let id, let over):
            guard let sample = project.requests.first(where: { $0["id"]?.string == id }) else { return (nil, nil, "no sample request \(id) in data/requests/") }
            var o = sample.object
            o["expected"] = nil; o["teaches"] = nil
            for (k, v) in over { o[k] = v }
            return (.object(o), id, nil)
        }
    }

    // MARK: The outcome level

    static func show(_ v: String?) -> String { v ?? "none" }
    static func show(_ v: [String]) -> String { "[" + v.joined(separator: ", ") + "]" }

    /// One finding per expectation written: `decision refuse, expected route`.
    public static func checkOutcome(_ x: OutcomeExpect?, _ o: NormalisedOutcome, _ e: ScenarioEvidence) -> [ScenarioFinding] {
        guard let x else { return [] }
        var out: [ScenarioFinding] = []
        func add(_ id: String, _ ok: Bool, _ actual: String, _ expected: String) {
            out.append(ScenarioFinding(id: id, ok: ok, message: "\(id) \(actual)" + (ok ? "" : ", expected \(expected)")))
        }
        if let d = x.decision { add("decision", o.decision == d, show(o.decision), d) }
        if let want = x.intentsPresent { add("intents_present", Set(want) == Set(o.intents), show(o.intents), show(want.sorted())) }
        if let r = x.recipe { add("recipe", o.recipe == r, show(o.recipe), show(r)) }
        if let end = x.ends { add("ends", o.end == end.rawValue, show(o.end), end.rawValue) }
        if let s = x.state { add("state", o.state == s, show(o.state), s) }
        if let rv = x.review {
            if let q = rv.queue { add("review.queue", o.review?.queue == q, show(o.review?.queue), q) }
            if let r = rv.reviewer { add("review.reviewer", o.review?.reviewer == r, show(o.review?.reviewer), r) }
            if let esc = rv.escalated {
                let got = o.review?.escalated
                add("review.escalated", got == esc, got.map { String($0) } ?? "none", String(esc))
            }
        }
        if let rc = x.reasonContains {
            let ok = (o.reason ?? "").localizedCaseInsensitiveContains(rc)
            out.append(ScenarioFinding(id: "reason", ok: ok, message: ok ? "reason says \"\(rc)\"" : "reason \"\(o.reason ?? "")\" does not say \"\(rc)\""))
        }
        return out
    }

    /// Written expectations this version cannot check. Never reported as a pass.
    static func notCheckable(_ s: Scenario, _ script: Script? = nil) -> [String] {
        var out: [String] = []
        for k in (s.expect.outcome?.extra.keys.sorted() ?? []) where k != "after_people" { out.append("expect.outcome.\(k): not checkable") }
        for k in (s.expect.outcome?.review?.extra.keys.sorted() ?? []) { out.append("expect.outcome.review.\(k): not checkable") }
        for k in s.expect.extra.keys.sorted() where !["path", "budget"].contains(k) { out.append("expect.\(k): not checkable") }
        for k in script?.path?.unknown ?? [] { out.append("expect.path.\(k): not checkable") }
        for k in script?.budget?.unknown ?? [] { out.append("expect.budget.\(k): not checkable") }
        return out
    }
}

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

    public init(project: SystemProject, mode: RunMode = .mock, parallel: Bool = true) {
        self.project = project; self.mode = mode; self.parallel = parallel
    }

    /// Every scenario in the project's `scenarios/` folder.
    public func runAll() -> SuiteRun {
        let loaded = ScenarioCodec.load(project)
        var s = run(loaded.scenarios)
        s.problems = loaded.problems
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
        guard mode == .mock else { return skipped("only all-mock runs exist yet") }
        guard s.allows(mode) else { return skipped("not allowed in \(mode.rawValue) mode") }
        if let safe = s.safeOn, !safe.contains(.emulator) { return skipped("not safe on the emulator") }
        if !(s.extra["faults"]?.array ?? []).isEmpty { return skipped("faults run from H1") }
        let req = Self.requestBody(s.request, project: project)
        guard let body = req.body else { return skipped(req.problem ?? "no request") }
        let sample = req.sample

        let target = EmulatorTarget(project: project)
        var evidence: ScenarioEvidence
        do {
            if let c = s.controls, !c.object.isEmpty { try target.setControl(c) }
            let a = try target.intake(body, sample: sample)
            evidence = ScenarioEvidence(intake: a)
            if let cid = a["case_id"]?.string {
                if a["decision"]?.string == "route" {
                    do { _ = try target.run(case: cid) } catch { evidence.runError = (error as? LocalizedError)?.errorDescription ?? "\(error)" }
                }
                evidence.caseValue = try target.caseValue(cid)
                evidence.trace = try target.trace(case: cid)["steps"]?.array ?? []
            }
        } catch {
            let f = ScenarioFinding(id: "request", ok: false, message: "the emulator refused the request: " + ((error as? LocalizedError)?.errorDescription ?? "\(error)"))
            return ScenarioRun(scenario: s.id, mode: mode, target: .emulator, evidence: nil, outcome: nil, expectations: [f], rules: [],
                               notCheckable: [], seconds: Date().timeIntervalSince(t0), result: .fail)
        }

        let outcome = NormalisedOutcome(evidence)
        let exp = Self.checkOutcome(s.expect.outcome, outcome, evidence)
        let ctx = RuleContext(mode: mode, slotRoles: [], expectedState: s.expect.outcome?.state)
        let rules = SystemRules.check(evidence, ctx)
        let ok = exp.allSatisfy(\.ok) && rules.allSatisfy(\.ok)
        return ScenarioRun(scenario: s.id, mode: mode, target: .emulator, evidence: evidence, outcome: outcome, expectations: exp, rules: rules,
                           notCheckable: Self.notCheckable(s), seconds: Date().timeIntervalSince(t0), result: ok ? .pass : .fail)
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

    /// Written expectations this phase cannot check yet. Never reported as a pass.
    static func notCheckable(_ s: Scenario) -> [String] {
        var out: [String] = []
        for k in (s.expect.outcome?.extra.keys.sorted() ?? []) { out.append("expect.outcome.\(k): not checkable yet (H1)") }
        for k in (s.expect.outcome?.review?.extra.keys.sorted() ?? []) { out.append("expect.outcome.review.\(k): not checkable yet") }
        for k in s.expect.extra.keys.sorted() { out.append("expect.\(k): not checkable yet (H1)") }
        if !(s.extra["people"]?.array ?? []).isEmpty { out.append("people: scripted answers run from H1") }
        return out
    }
}

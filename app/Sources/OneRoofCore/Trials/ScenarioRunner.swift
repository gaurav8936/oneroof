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
    /// Trials T7c (LAB-2570): real mode, the 3 runs disagreed on a probe or an invariant (the first disagreement). Holds
    /// Promote, like a fail.
    case unsteady(String)

    public var label: String {
        switch self { case .pass: return "pass"; case .fail: return "fail"; case .changed: return "changed"; case .skipped: return "skipped"; case .unsteady: return "unsteady" }
    }
    public var isSkipped: Bool { if case .skipped = self { return true }; return false }
    public var isUnsteady: Bool { if case .unsteady = self { return true }; return false }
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
    /// Trials T0e: what each `then:` probe showed (held, broke, not checkable, recorded).
    public var probes: [ProbeResult] = []
    /// Trials T0e: the values the scenario's taps recorded.
    public var taps: [TapValue] = []
    /// Trials T7c: in real mode, each of the N runs (its result, what it agreed on, its cassette's calls and dollars).
    public var realRuns: [RealRunSummary] = []

    /// One line: `r10-payment-refused: decision refuse, expected route`, or the skip reason, or `… pass`.
    public var line: String {
        switch result {
        case .pass: return "\(scenario): pass"
        case .skipped(let why): return "\(scenario): skipped (\(why))"
        case .changed: return "\(scenario): changed: " + (baselineDiff.first ?? "the outcome differs from its baseline")
        case .unsteady(let why): return "\(scenario): unsteady: \(why)"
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
    /// LAB-2763 · The most scenarios that ran at the same time (the `suites.yaml` `parallel` cap is proved with it).
    public var peak: Int = 0
    /// LAB-2567 · Trials T3c: the run stopped early because a newer save cancelled it (the runs are the ones that ended).
    public var cancelled = false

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
    /// LAB-2763 · At most this many scenarios at once (`suites.yaml` `parallel`, `TrialSuites.concurrency`). nil keeps the
    /// old behaviour: one work item per scenario, as many at once as GCD gives (about the core count).
    public var limit: Int?

    /// How the people answer (`trials/cast.yaml`, D47, D74: rules, first match wins) and what is wrong with the file.
    /// A var so a caller (a test, the Cast page's "try this rule") can run with another cast.
    public var cast: Cast
    public let castProblems: [String]
    /// Trials T2a: the project's rig (`trials/rig.yaml`), nil when it has none.
    public var rig: Rig?
    /// Trials T2g: who answers at a gate whose person is set to Pause and ask me or Record my answers (the app asks the
    /// owner). nil, as in the CLI and CI, fails such a scenario with the reason: a run there never pauses.
    public var asker: CastAsker?
    /// Trials T7: the slots that answer for real in mixed and real mode, the cassettes and the run index. nil in all-mock.
    public var real: RealSetup?
    /// LAB-2574 · where each scenario runs: nil is a fresh in-process emulator (the default everywhere); deploy smoke
    /// gives a connected target (`ConnectedTarget`, DeploySmoke.swift). A target that is not the emulator takes no
    /// faults (D59) and runs only scenarios marked `safe_on` its kind.
    public var makeTarget: (@Sendable (SystemProject) -> ScenarioTarget)?
    /// The kind of target `makeTarget` gives (what `safe_on` is read against).
    public var targetKind: TargetKind = .emulator

    public init(project: SystemProject, mode: RunMode = .mock, parallel: Bool = true) {
        self.project = project; self.mode = mode; self.parallel = parallel
        (cast, castProblems) = Cast.load(project)
        rig = Rig.load(project)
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

    public func run(_ scenarios: [Scenario]) -> SuiteRun { run(scenarios, cancelled: nil) }

    /// The scenarios, side by side up to `limit` at once. `cancelled` is asked before each scenario starts (Trials T3c: a
    /// newer save stops an on-save run between two scenarios; a scenario already running finishes).
    public func run(_ scenarios: [Scenario], cancelled: (() -> Bool)?) -> SuiteRun {
        let t0 = Date()
        let n = scenarios.count
        var runs = [ScenarioRun?](repeating: nil, count: n)
        let lock = NSLock()
        var active = 0, peak = 0, stopped = false
        func one(_ i: Int) {
            if let cancelled, cancelled() { lock.lock(); stopped = true; lock.unlock(); return }
            lock.lock(); active += 1; peak = max(peak, active); lock.unlock()
            let r = run(scenarios[i])
            lock.lock(); runs[i] = r; active -= 1; lock.unlock()
        }
        let workers = parallel ? min(n, max(1, limit ?? n)) : 1
        if workers > 1 && limit == nil {
            DispatchQueue.concurrentPerform(iterations: n) { i in one(i) }
        } else if workers > 1 {
            // A fixed pool of `workers`, each taking the next scenario: never more than `limit` at once.
            var next = 0
            DispatchQueue.concurrentPerform(iterations: workers) { _ in
                while true {
                    lock.lock(); let i = next; next += 1; lock.unlock()
                    guard i < n else { return }
                    one(i)
                }
            }
        } else {
            for i in 0..<n { one(i) }
        }
        var s = SuiteRun(mode: mode, target: .emulator, runs: runs.compactMap { $0 }, problems: [:], seconds: Date().timeIntervalSince(t0))
        s.peak = peak
        s.cancelled = stopped
        return s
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
        if mode != .mock && real == nil { return skipped("no slots for \(mode.rawValue) mode: give trials/slots.yaml or --slots FILE") }
        guard s.allows(mode) else { return skipped("not allowed in \(mode.rawValue) mode") }
        // V2 F4 / SCN-H5d: a drafted scenario (`ghost: true`, "Make this a scenario") counts only once accepted.
        if s.extra["ghost"]?.bool == true { return skipped("ghost: a drafted scenario, delete `ghost: true` to make it count") }
        if let safe = s.safeOn, !safe.contains(targetKind) { return skipped("not safe on the \(targetKind.rawValue)") }
        // A connected target runs only stories that say it is safe there (D59), never by default.
        if targetKind != .emulator && s.safeOn == nil { return skipped("no safe_on: a story runs on the \(targetKind.rawValue) only when it says so") }
        let req = Self.requestBody(s.request, project: project)
        guard let body = req.body else { return skipped(req.problem ?? "no request") }
        let sample = req.sample
        // Trials T0m: the follow-ups, resolved before anything runs (a request that does not resolve fails the story).
        var followUps: [(body: JSONValue, sample: String?, after: Double)] = []
        for (i, f) in s.followUps.enumerated() {
            let r = Self.requestBody(f.request, project: project)
            guard let b = r.body else { return failed([ScenarioFinding(id: "given", ok: false, message: "given[\(i + 1)]: " + (r.problem ?? "no request"))]) }
            followUps.append((b, r.sample, f.after))
        }

        // What the scenario script says, read before anything runs: a broken script fails, it never half-runs.
        let script: Script
        do { script = try Script(s, project: project) } catch {
            return failed([ScenarioFinding(id: "scenario", ok: false, message: (error as? LocalizedError)?.errorDescription ?? "\(error)")])
        }
        // Faults run in mock and mixed only, on the emulator only (D59).
        if !script.faults.isEmpty && mode == .real { return skipped("faults run in mock and mixed mode only") }

        if targetKind != .emulator && !script.faults.isEmpty { return skipped("faults run on the emulator only (D59)") }
        let target: ScenarioTarget = makeTarget?(project) ?? EmulatorTarget(project: project)
        // Trials T7: mixed and real mode plug the chosen slots in and give the engine this run's cassette (an all-mock
        // run with a setup only has its model calls counted, for the real-mode estimate).
        if let real, let emu = target as? EmulatorTarget {
            if let problem = real.install(on: emu.engine, scenario: s.id) {
                return failed([ScenarioFinding(id: "slot", ok: false, message: problem)])
            }
        }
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
                // Trials T0m: each follow-up arrives once the case has stopped (at a gate or an end), before the people
                // answer, after its own time on the virtual clock, and joins this case.
                for f in followUps {
                    if f.after > 0 { try target.advanceClock(by: f.after) }
                    evidence.followUps.append(try target.intake(f.body.setting(["follow_up_of": .string(cid)]), sample: f.sample))
                }
                evidence.caseValue = try target.caseValue(cid)
                evidence.trace = try target.trace(case: cid)["steps"]?.array ?? []
                peopleFindings += try answerGates(cid, target: target, script: script, evidence: &evidence, scenario: s.id)
            }
            // Trials T0i: what the scenario's fresh stand-ins recorded (none for a case that never reached a write).
            if let cid = a["case_id"]?.string { evidence.writes = target.standInWrites(case: cid) } else { evidence.writes = target.kind == .emulator ? [] : nil }
        } catch {
            return failed([ScenarioFinding(id: "request", ok: false, message: "the \(target.kind.rawValue) refused the request: " + ((error as? LocalizedError)?.errorDescription ?? "\(error)"))])
        }

        let outcome = NormalisedOutcome(evidence)
        var ctx = RuleContext.of(project: project, recipe: evidence.intake["recipe"]?.string, useCase: evidence.intake["use_case"]?.string,
                                 control: target.control(), mode: mode, expectedState: s.expect.outcome?.state,
                                 slots: mode == .mock ? [:] : (real?.slots ?? [:]))   // Trials T7: the slots switched on (I1, I5)
        // Trials T0k: what this scenario and the project declare as missing recordings (I5 strict in all-mock).
        ctx.declaredMisses = RuleContext.declaredMisses(project: project, faults: script.faults,
                                                        expectedSteps: s.expect.extra["path"]?["steps"]?.object ?? [:])
        // Trials T6a: I3's "never with no owner" reads who can own a case in this run: the team, less hidden records.
        let team = Cast.knownPeople(project)
        if !team.isEmpty { ctx.owners = team.subtracting(FaultPlan(script.faults).hiddenRecords) }
        // Trials T2a: the rig can switch an invariant off (`trials/rig.yaml` invariants); every one is on by default.
        // Trials T7: the Ship gate runs every invariant, whatever the rig switches off. Trials T6a: and never I3 off on a
        // fault story: failing safe is what the story is about.
        let fault = s.isFaultStory
        let rules = Invariants.check(evidence, ctx, rules: Invariants.all.filter { real?.allInvariants == true || (fault && $0.id == "I3") || (rig?.isOn($0.id) ?? true) })
        // Every level, the compiled probes included (Trials T0e): the same checks, whichever way the file was written.
        let levels = Self.checkLevels(s.expect, outcome, evidence, rules: rules, project: project, path: script.path, budget: script.budget, runMode: mode)
        var exp = levels.findings + peopleFindings
        // Trials T6a: what safe means for a fault story (it always ends at a person or a refusal, with an owner).
        if fault { exp += (script.safeMeans ?? SafeMeans()).check(evidence, outcome, rules: rules, project: project, owners: ctx.owners) }
        let ok = exp.allSatisfy(\.ok) && rules.allSatisfy(\.ok)
        var run = ScenarioRun(scenario: s.id, mode: mode, target: target.kind, evidence: evidence, outcome: outcome, expectations: exp, rules: rules,
                              notCheckable: Self.notCheckable(s, script) + levels.notCheckable, seconds: Date().timeIntervalSince(t0), result: ok ? .pass : .fail)
        run.probes = Self.probeResults(s.probes ?? [], outcome, evidence, rules: rules, project: project, runMode: mode)
        run.taps = (s.expect.extra["taps"]?.array ?? []).compactMap(\.string).map { ProbeCompiler.tap($0, evidence) }
        // Trials T7: real mode means every model answer was real. A model step answered from a recording did not run in
        // real mode, so the scenario is skipped with the roles named (and skipped counts as not passed at the Ship gate).
        if mode == .real, let mocked = RealSetup.mockedRoles(evidence), !mocked.isEmpty {
            run.result = .skipped("real mode: \(mocked.joined(separator: ", ")) answered from recordings: plug a real slot into every model role")
        }
        return run
    }

    /// The findings of every level an expectation writes (outcome and its probe entries, after_people, path, budget,
    /// never), and what it writes that cannot be checked yet (a `writes` probe before the stand-ins).
    static func checkLevels(_ x: Expectation, _ o: NormalisedOutcome, _ e: ScenarioEvidence, rules: [ScenarioFinding], project: SystemProject,
                            path: PathExpect?, budget: BudgetExpect?, runMode: RunMode = .mock) -> (findings: [ScenarioFinding], notCheckable: [String]) {
        var f = checkOutcome(x.outcome, o, e)
        var nc: [String] = []
        f += checkAfterPeople(x.outcome?.extra["after_people"], e)
        for i in x.outcome?.extra["intents_include"]?.array.compactMap(\.string) ?? [] {
            let ok = o.intents.contains(i)
            f.append(ScenarioFinding(id: "intents_include", ok: ok, message: "intents \(show(o.intents)) " + (ok ? "include \(i)" : "do not include \(i)")))
        }
        if let want = x.outcome?.extra["recipe_version"]?.double.map({ Int($0) }) {
            let got = project.recipes.first { $0["id"]?.string == o.recipe }?["version"]?.double.map { Int($0) }
            f.append(ScenarioFinding(id: "recipe.version", ok: got == want,
                                     message: "recipe \(o.recipe ?? "none")@\(got.map(String.init) ?? "?")" + (got == want ? "" : ", expected @\(want)")))
        }
        func writes(_ items: [JSONValue], never: Bool) {
            for item in items {
                guard let w = try? WritesExpect.from(item, "writes") else { continue }
                guard let log = e.writes else { nc.append((never ? "never " : "") + "\(w.label): \(ProbeCompiler.notYetWrites)"); continue }
                if never {
                    let n = w.matching(log).count
                    f.append(ScenarioFinding(id: "never.writes", ok: n == 0, message: n == 0 ? "never \(w.label): none" : "\(w.label): \(n) write(s), expected none"))
                } else {
                    f.append(w.check(log))
                }
            }
        }
        writes(x.outcome?.extra["writes"]?.array ?? [], never: false)
        f += FollowUpExpect.checkAll(x.outcome?.extra["follow_ups"]?.array ?? [], e)
        if var p = path ?? x.extra["path"].flatMap({ try? PathExpect.from($0) }) { p.realMode = runMode != .mock; f += p.check(e) }
        if let b = budget ?? x.extra["budget"].flatMap({ try? BudgetExpect.from($0) }) { f += b.check(e, mode: runMode) }
        if let n = x.extra["never"] {
            if n["restricted_to_hosted"]?.bool == true {
                let i1 = rules.first { $0.id == "I1" }
                f.append(ScenarioFinding(id: "never.restricted_to_hosted", ok: i1?.ok ?? true,
                                         message: (i1?.ok ?? true) ? "nothing restricted reached a hosted model" : (i1?.message ?? "a restricted value reached a hosted model")))
            }
            writes(n["writes"]?.array ?? [], never: true)
        }
        return (f, nc)
    }

    /// Each probe on its own: compiled alone and checked with the same code, so the report says which ones held.
    static func probeResults(_ probes: [Probe], _ o: NormalisedOutcome, _ e: ScenarioEvidence, rules: [ScenarioFinding], project: SystemProject, runMode: RunMode = .mock) -> [ProbeResult] {
        probes.map { p in
            if p.kind == .tap {
                let vals = (p.value.string.map { [$0] } ?? p.value.array.compactMap(\.string)).map { ProbeCompiler.tap($0, e) }
                return ProbeResult(probe: p.text, status: .recorded, messages: vals.map { "\($0.tap) = " + ($0.value.map { $0.text } ?? "not found") })
            }
            guard let parts = try? ProbeCompiler.compile(p), let x = try? ScenarioCodec.decodeExpect(.object(parts), nil) else {
                return ProbeResult(probe: p.text, status: .broke, messages: ["the probe does not read"])
            }
            let r = checkLevels(x, o, e, rules: rules, project: project, path: nil, budget: nil, runMode: runMode)
            if r.findings.isEmpty && !r.notCheckable.isEmpty { return ProbeResult(probe: p.text, status: .notCheckable, messages: r.notCheckable) }
            let ok = r.findings.allSatisfy(\.ok)
            return ProbeResult(probe: p.text, status: ok ? .held : .broke, messages: r.findings.filter { ok || !$0.ok }.map(\.message) + r.notCheckable)
        }
    }

    /// A scenario's script beyond the outcome: path, budget, people, faults (H1).
    struct Script {
        var path: PathExpect?
        var budget: BudgetExpect?
        /// nil = the cast's defaults answer; [] = nobody answers.
        var people: [ScriptedAnswer]?
        var faults: [Fault] = []
        /// Trials T6a: what safe means (a fault story's `safe_means:`).
        var safeMeans: SafeMeans?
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
            if let sv = s.extra["safe_means"], sv != .null { safeMeans = try SafeMeans.from(sv) }
        }
    }

    /// The people answer each gate the case waits at, in turn: the scenario's own `people` (the one the case waits with
    /// first, else the next in order), else the cast's first rule that holds for the reviewer the case waits with.
    /// Trials T0h: an answer takes its time on the virtual clock (`after`, the cast's `answers_after`); when the gate's
    /// timeout comes first it fires (a reminder, the deputy, the end or a stage) and the people go on from there. A
    /// person who answers `none` is away at that gate. At most five answers (an escalation loop stops there).
    func answerGates(_ cid: String, target: ScenarioTarget, script: Script, evidence e: inout ScenarioEvidence, scenario: ScenarioID = "") throws -> [ScenarioFinding] {
        var findings: [ScenarioFinding] = []
        var current = e.caseValue
        var used = Set<Int>()
        var away = Set<String>()
        // The answer on its way: who gives it, at which gate, to which waiting reviewer, and how long it still takes.
        var pending: (gate: String, waiting: String?, answer: ScriptedAnswer, left: Double)?
        // Trials T2g: who gave the pending answer (script, cast and its rule, owner), stored next to it for the Cast page.
        var source: [String: JSONValue] = [:]
        var answered = 0, ticks = 0
        while answered < 5 && ticks < 20 {
            guard let g = current["path"]?["at"]?.string else { break }
            let waitsWith = current["review"]?["reviewer_id"]?.string
            if let p = pending, p.gate != g || p.waiting != waitsWith { pending = nil }
            if pending == nil {
                var a: ScriptedAnswer?
                source = [:]
                if let w = waitsWith, away.contains("\(w)@\(g)") {
                    a = ScriptedAnswer(who: w, at: g, answer: ScriptedAnswer.noAnswer)
                } else if let w = waitsWith, FaultPlan(script.faults).isAway(w, at: g) {
                    // Trials T6a · person_away: this person never answers here, whatever the script or the cast says; the
                    // gate's timeout runs on the virtual clock (a reminder, the deputy, the end).
                    a = ScriptedAnswer(who: w, at: g, answer: ScriptedAnswer.noAnswer)
                    source = ["by": .string("fault")]
                } else if let people = script.people {
                    let fits = { (i: Int) in !used.contains(i) && (people[i].at == nil || people[i].at == g) }
                    if let i = people.indices.first(where: { fits($0) && people[$0].who == waitsWith }) ?? people.indices.first(where: fits) {
                        used.insert(i); a = people[i]
                        if let w = waitsWith, a!.who != w {
                            findings.append(ScenarioFinding(id: "people", ok: false, message: "people: \(a!.who) answered at \(g), but the case waits with \(w)"))
                        }
                        if a!.after == nil { a!.after = cast.member(a!.who)?.answersAfter }
                        source = ["by": .string("script")]
                    }
                } else if let w = waitsWith, let m = cast.member(w), m.mode != .script, m.plays?.contains(g) ?? true {
                    // Trials T2g: Pause and ask me / Record my answers: the owner answers, in the app only.
                    if let asker {
                        let q = CastQuestion(scenario: scenario, who: w, gate: g, mode: m.mode, caseValue: current, project: project)
                        if var x = asker(q) {
                            if x.after == nil { x.after = m.answersAfter }
                            a = x; source = ["by": .string("owner")]
                        } else {
                            findings.append(ScenarioFinding(id: "cast", ok: false, message: "cast: nobody answered for \(w) at \(g): the paused run was stopped"))
                        }
                    } else {
                        findings.append(ScenarioFinding(id: "cast", ok: false, message: CastMode.refusal(who: w, gate: g, mode: m.mode)))
                    }
                } else if let w = waitsWith {
                    switch cast.decide(who: w, gate: g, caseValue: current) {
                    case .answer(let x, let i):
                        a = x
                        source = ["by": .string("cast"), "rule": .number(Double(i)), "rule_when": cast.member(w)?.rules[i].when.raw ?? .string("always")]
                    case .noMatch(let read):
                        findings.append(ScenarioFinding(id: "cast", ok: false, message: "cast: no rule of \(w) matches at \(g)" + (read.isEmpty ? "" : " (read: " + read.joined(separator: ", ") + ")")))
                    case .notPlaying(let plays):
                        findings.append(ScenarioFinding(id: "cast", ok: false, message: "cast: the case waits with \(w) at \(g), but \(w) plays only " + plays.joined(separator: ", ")))
                    case .notInCast: break
                    }
                }
                guard let ans = a else { break }
                if !ans.givesAnswer { away.insert("\(ans.who)@\(g)") }
                pending = (g, waitsWith, ans, ans.givesAnswer ? max(0, ans.after ?? 0) : .infinity)
            }
            guard var p = pending else { break }
            if let left = try target.timeoutLeft(case: cid), p.left > left {
                // The gate times out before the answer comes.
                try target.advanceClock(by: left)
                ticks += 1
                p.left -= left
                pending = p
                current = try target.caseValue(cid)
                continue
            }
            guard p.left.isFinite else { break }   // nobody answers and the gate waits for ever
            if p.left > 0 { try target.advanceClock(by: p.left) }
            current = try target.decide(case: cid, p.answer)
            e.answers.append(.object(["gate": .string(g), "who": .string(p.answer.who), "answer": .string(p.answer.answer)].merging(source) { a, _ in a }))
            answered += 1
            pending = nil
        }
        if !e.answers.isEmpty || ticks > 0 { e.afterPeople = current }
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
        case .inline(let v):
            // Trials T0m: `{eval: <item id>}` is an eval item's request as written (`evals/items/*.jsonl`), without its
            // answer key; any other key overrides the item's own.
            guard let ref = v["eval"] else { return (v, nil, nil) }
            guard let id = ref.string, let item = evalItem(id, project: project) else { return (nil, nil, "no eval item \(ref.string ?? ref.text) in evals/items/") }
            var o = item.object.filter { k, _ in !["id", "category", "note"].contains(k) && !k.hasPrefix("expected") }
            for (k, x) in v.object where k != "eval" { o[k] = x }
            return (.object(o), nil, nil)
        case .sample(let id, let over):
            guard let sample = project.requests.first(where: { $0["id"]?.string == id }) else { return (nil, nil, "no sample request \(id) in data/requests/") }
            var o = sample.object
            o["expected"] = nil; o["teaches"] = nil
            for (k, v) in over { o[k] = v }
            return (.object(o), id, nil)
        }
    }

    /// An eval item by id, from any `evals/items/<set>.jsonl` (sets in name order).
    static func evalItem(_ id: String, project: SystemProject) -> JSONValue? {
        for (rel, v) in project.files.sorted(by: { $0.key < $1.key }) where rel.hasPrefix("evals/items/") && rel.hasSuffix(".jsonl") {
            if let hit = v.array.first(where: { $0["id"]?.string == id }) { return hit }
        }
        return nil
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
        let checkedOutcome: Set<String> = ["after_people", "intents_include", "recipe_version", "writes", "follow_ups"]
        for k in (s.expect.outcome?.extra.keys.sorted() ?? []) where !checkedOutcome.contains(k) { out.append("expect.outcome.\(k): not checkable") }
        for k in (s.expect.outcome?.review?.extra.keys.sorted() ?? []) { out.append("expect.outcome.review.\(k): not checkable") }
        for k in s.expect.extra.keys.sorted() where !["path", "budget", "never", "taps"].contains(k) { out.append("expect.\(k): not checkable") }
        for k in script?.path?.unknown ?? [] { out.append("expect.path.\(k): not checkable") }
        for k in script?.budget?.unknown ?? [] { out.append("expect.budget.\(k): not checkable") }
        return out
    }
}

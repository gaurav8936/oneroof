import XCTest
@testable import OneRoofCore

/// LAB-2499 · E5 · Recipes v2: the format (JSON and YAML), the validator, v1 recipes as presets, the transition engine
/// (code decides), gates, the runner on the objectives engine, and the work-in-flight board.
final class RecipeV2Tests: XCTestCase {
    private var tmp: String!
    override func setUp() {
        tmp = NSTemporaryDirectory() + "recipe-v2-" + UUID().uuidString.prefix(8)
        try? FileManager.default.createDirectory(atPath: tmp, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(atPath: tmp) }

    private let task = FactoryTask(ticket: "LAB-1", title: "Add a greeting", details: "Say hello.", doneWhen: "hello prints", repoPath: "/r")

    // The § 9.2 example, as a file (with `next: build` so approve leads somewhere).
    static let yaml = """
    recipe: build-and-check
    name: Build and check
    version: 3                       # a run keeps the version it started with
    kind: builder
    pattern: maker-checker
    lead: lead
    sources: [linear, typed-ask]
    roles:
      lead:    {by: model, agent: claude-code, model: claude-sonnet}
      maker:   {by: model, agent: claude-code, model: claude-opus, writes: [worktree]}
      checker: {by: model, agent: codex, writes: ["<run>/checker.verdict"], independent_of: maker}
    stages:
      - id: triage
        role: lead
        inputs: [ticket.title, ticket.description]
        outputs: [scope, done_when]
        procedure: procedures/triage.md
      - id: build
        role: maker
        inputs: [scope, done_when, last_verdict.reasons]
        outputs: [handoff]
      - id: check
        role: checker
        inputs: [handoff, done_when]
        outputs: [verdict]
    transitions:
      - from: triage
        to: spec_gate
        when: {output: scope, equals: large}
        says: "Large work needs an approved spec first."
      - from: triage
        to: build
        when: {output: done_when, present: true}
        says: "The ticket says what done means."
      - from: build              # not in the § 9.2 excerpt; without it nothing starts the check
        to: check
      - from: check
        to: build
        when: {verdict: FAIL, rounds_left: true}
        says: "Send back with the checker's reasons."
      - from: check
        to: finish
        when: {verdict: PASS}
    gates:
      - id: spec_gate
        asks: owner
        shows: [scope, plan]
        answers: [approve, change, cancel]
        next: build
        on_change: triage
        on_cancel: end
        timeout: {after: 24h, then: remind}
    finish_line:
      check: "make check"
      timeout: 15m
      result: qa
    budget: {minutes: 90, dollars: 15, rounds: 3, parallel: 1}
    record: {to: agents, handoff: required}
    rehearse: none
    """

    // MARK: Format

    func testTheDesignExampleParsesFromYAMLAndIsValid() throws {
        let r = try RecipeV2.parse(Self.yaml)
        XCTAssertEqual(r.id, "build-and-check"); XCTAssertEqual(r.version, 3); XCTAssertEqual(r.kind, .builder)
        XCTAssertEqual(r.pattern, .makerChecker); XCTAssertEqual(r.lead, "lead")
        XCTAssertEqual(r.sources, ["linear", "typed-ask"])
        XCTAssertEqual(r.roles.map(\.id), ["lead", "maker", "checker"])
        XCTAssertEqual(r.role("lead")?.agentKind, .claude, "claude-code is Claude")
        XCTAssertEqual(r.role("checker")?.writes, ["<run>/checker.verdict"])
        XCTAssertEqual(r.role("checker")?.independentOf, "maker")
        XCTAssertEqual(r.stages.map(\.id), ["triage", "build", "check"])
        XCTAssertEqual(r.stage("triage")?.procedure, "procedures/triage.md")
        XCTAssertEqual(r.transitions.count, 5)
        XCTAssertEqual(r.transitions[0].when, TransitionCondition(output: "scope", equals: "large"))
        XCTAssertEqual(r.transitions[3].when, TransitionCondition(verdict: "FAIL", roundsLeft: true))
        XCTAssertEqual(r.gates.first?.on, ["change": "triage", "cancel": "end"])
        XCTAssertEqual(r.gates.first?.timeoutAfter, "24h")
        XCTAssertEqual(r.finishCheck, "make check"); XCTAssertEqual(r.finishTimeout, "15m")
        XCTAssertEqual(r.budget, RecipeBudget(minutes: 90, dollars: 15, rounds: 3, maxParallel: 1))
        XCTAssertEqual(r.problems, [])
    }

    func testJSONRoundTripKeepsEverything() throws {
        for r in RecipesV2.builtIn + AgentRecipes.builtIn.map(RecipeV2.from) {
            var back = try RecipeV2.parse(r.json)
            back.builtIn = r.builtIn
            XCTAssertEqual(back, r, r.id)
            XCTAssertTrue(RecipeV2.isV2(r.json))
        }
        XCTAssertFalse(RecipeV2.isV2(AgentRecipes.json(AgentRecipes.builtIn[0])), "a v1 file stays v1")
    }

    func testYAMLSubsetReadsFlowAndBlockForms() throws {
        let v = try RecipeYAML.parse("""
        a: 1
        b: "two: quoted"   # a comment
        c: [x, "y, z", 3]
        d: {e: true, f: [1, 2], g: {h: plain words}}
        list:
          - one
          - id: two
            more: yes
          - [3, 4]
        """)
        XCTAssertEqual(v["a"], .number(1))
        XCTAssertEqual(v["b"], .string("two: quoted"))
        XCTAssertEqual(v["c"], .array([.string("x"), .string("y, z"), .number(3)]))
        XCTAssertEqual(v["d"]?["g"]?["h"], .string("plain words"))
        XCTAssertEqual(v["d"]?["e"], .bool(true))
        XCTAssertEqual(v["list"]?.array.count, 3)
        XCTAssertEqual(v["list"]?.array[1]["more"], .bool(true))
        XCTAssertThrowsError(try RecipeV2.parse("name: no stages\n"), "a file with no stages is not a v2 recipe")
    }

    // MARK: Validator

    func testValidatorSaysWhatIsWrongInPlainWords() {
        var r = RecipesV2.buildAndCheck
        r.stages.append(RecipeStageV2(id: "orphan", role: "maker"))
        r.transitions.append(RecipeTransitionV2(from: "build", to: "nowhere"))
        r.transitions.append(RecipeTransitionV2(from: "triage", to: "build", when: TransitionCondition(output: "colour", equals: "red")))
        r.gates[0].on.removeValue(forKey: "cancel")
        r.roles[2].agent = "claude"; r.roles[2].model = "opus"   // the checker now equals the maker
        r.budget.minutes = 0
        let p = r.problems
        func has(_ s: String) { XCTAssertTrue(p.contains { $0.contains(s) }, "missing: \(s)\n\(p.joined(separator: "\n"))") }
        has("goes to nowhere, which is not a stage")
        has("reads colour, which triage does not output")
        has("the answer cancel leads nowhere")
        has("checker must be independent of maker but is the same agent and model")
        has("budget needs minutes")
        XCTAssertFalse(p.contains { $0.contains("orphan can never be reached") } && false)
        has("stage orphan can never be reached")
    }

    func testValidatorCatchesUnknownRolesLeadAndSendBackWithoutRounds() {
        var r = RecipesV2.buildAndCheck
        r.lead = "maker"
        r.stages[1].role = "ghost"
        r.transitions[4].when.roundsLeft = nil
        let p = r.problems
        XCTAssertTrue(p.contains { $0.contains("the lead maker does not play the first stage") }, p.joined(separator: "\n"))
        XCTAssertTrue(p.contains { $0.contains("played by ghost, which is not a role") })
        XCTAssertTrue(p.contains { $0.contains("needs `rounds_left: true`") })
        var s = RecipesV2.docketChangeToAction
        XCTAssertEqual(s.problems, [], "a system recipe of code, small models and a model is valid")
        s.kind = .builder
        XCTAssertTrue(s.problems.contains { $0.contains("a builder recipe's roles are played by agents") })
    }

    func testBuiltInsAreValidAndEveryV1RecipeConverts() {
        for r in RecipesV2.builtIn { XCTAssertEqual(r.problems, [], r.id) }
        for v1 in AgentRecipes.builtIn {
            let r = RecipeV2.from(v1)
            XCTAssertEqual(r.problems, [], v1.id)
            XCTAssertEqual(r.pattern, v1.pattern)
            XCTAssertEqual(Set(r.roles.map(\.id)), Set(v1.pattern.roleNames))
        }
    }

    // MARK: Transition engine

    private func run(_ r: RecipeV2, _ script: [(stage: String, outputs: [String: String], verdict: String?)]) -> [TransitionEngine.Next] {
        var s = RecipeRunState(); var out: [TransitionEngine.Next] = [TransitionEngine.start(r, state: &s)]
        for step in script {
            for (k, v) in step.outputs { s.outputs["\(step.stage).\(k)"] = v }
            if let v = step.verdict { s.verdicts[step.stage] = v; s.reasons[step.stage] = v == "FAIL" ? ["test fails"] : [] }
            out.append(TransitionEngine.after(r, state: &s, finished: step.stage))
        }
        return out
    }

    func testCodeDecidesTheTransitionsNotProse() {
        let r = RecipesV2.buildAndCheck
        XCTAssertEqual(run(r, [("triage", ["scope": "small", "done_when": "tests pass"], nil)]), [.start(["triage"]), .start(["build"])])
        XCTAssertEqual(run(r, [("triage", ["scope": "LARGE", "done_when": "x"], nil)]).last, .gate("spec_gate"), "equals is case-insensitive")
        XCTAssertEqual(run(r, [("triage", ["scope": "small"], nil)]).last, .end("The ticket does not say what done means; ask for it first."))
        var changed = r; changed.transitions[0].says = "anything at all"
        XCTAssertEqual(run(changed, [("triage", ["scope": "large", "done_when": "x"], nil)]).last, .gate("spec_gate"), "says never changes the path")
    }

    func testSendBackCountsRoundsAndStopsAtTheBudget() {
        let r = RecipesV2.buildAndCheck   // 3 rounds
        let script: [(String, [String: String], String?)] = [("triage", ["scope": "small", "done_when": "x"], nil), ("build", [:], nil),
                                                            ("check", [:], "FAIL"), ("build", [:], nil), ("check", [:], "FAIL"),
                                                            ("build", [:], nil), ("check", [:], "FAIL")]
        let n = run(r, script)
        XCTAssertEqual(n[3], .start(["build"]), "round 2")
        XCTAssertEqual(n[5], .start(["build"]), "round 3")
        guard case .end(let why) = n[7] else { return XCTFail("no rounds left must end") }
        XCTAssertTrue(why.contains("no rounds are left"), why)
        XCTAssertEqual(run(r, [("triage", ["scope": "small", "done_when": "x"], nil), ("build", [:], nil), ("check", [:], "PASS")]).last, .finish)
    }

    func testGatesWaitForAnAnswerAndGoWhereItSays() {
        let r = RecipesV2.buildAndCheck
        var s = RecipeRunState()
        _ = TransitionEngine.start(r, state: &s)
        s.outputs = ["triage.scope": "large", "triage.done_when": "x"]
        XCTAssertEqual(TransitionEngine.after(r, state: &s, finished: "triage"), .gate("spec_gate"))
        var a = s, c = s, x = s
        XCTAssertEqual(TransitionEngine.answer(r, state: &a, gate: "spec_gate", answer: "approve"), .start(["build"]))
        XCTAssertEqual(TransitionEngine.answer(r, state: &c, gate: "spec_gate", answer: "change"), .start(["triage"]))
        XCTAssertEqual(c.sendBacks, 1, "a change is rework")
        guard case .end = TransitionEngine.answer(r, state: &x, gate: "spec_gate", answer: "cancel") else { return XCTFail() }
        guard case .end = TransitionEngine.answer(r, state: &x, gate: "spec_gate", answer: "maybe") else { return XCTFail("not an answer") }
        let since = Date(timeIntervalSince1970: 0)
        XCTAssertNil(TransitionEngine.timedOut(r, state: &s, gate: "spec_gate", since: since, now: since.addingTimeInterval(3600)))
        XCTAssertEqual(TransitionEngine.timedOut(r, state: &s, gate: "spec_gate", since: since, now: since.addingTimeInterval(86_400)), .gate("spec_gate"), "remind")
    }

    func testJoinsWaitForEveryStageAndBudgetStops() {
        let judge = RecipeV2.from(AgentRecipes.builtIn.first { $0.id == "second-opinion" }!)
        var s = RecipeRunState()
        XCTAssertEqual(TransitionEngine.start(judge, state: &s), .start(["first", "second"]))
        XCTAssertEqual(TransitionEngine.after(judge, state: &s, finished: "first"), .wait, "the judge waits for both")
        XCTAssertEqual(TransitionEngine.after(judge, state: &s, finished: "second"), .start(["judge"]))
        s.verdicts["judge"] = "PASS"
        XCTAssertEqual(TransitionEngine.after(judge, state: &s, finished: "judge"), .finish)
        var b = RecipeRunState(); b.minutes = 500
        guard case .end(let why) = TransitionEngine.after(judge, state: &b, finished: "first") else { return XCTFail() }
        XCTAssertTrue(why.hasPrefix("Out of budget"))
    }

    // MARK: v1 recipes as presets give the same steps as the v1 runner

    func testV1PresetsGiveTheSameStepOrder() {
        let mc = RecipeV2.from(AgentRecipes.builtIn.first { $0.id == "maker-checker" }!)
        XCTAssertEqual(run(mc, [("maker", [:], nil), ("checker", [:], "FAIL"), ("maker", [:], nil), ("checker", [:], "PASS")]),
                       [.start(["maker"]), .start(["checker"]), .start(["maker"]), .start(["checker"]), .finish])
        let pipe = RecipeV2.from(AgentRecipes.builtIn.first { $0.id == "ticket-pipeline" }!)
        XCTAssertEqual(run(pipe, [("planner", [:], nil), ("builder", [:], nil), ("tester", [:], "PASS"), ("writer", [:], nil)]).map { "\($0)" },
                       ["start([\"planner\"])", "start([\"builder\"])", "start([\"tester\"])", "start([\"writer\"])", "finish"])
        guard case .end = run(pipe, [("planner", [:], nil), ("builder", [:], nil), ("tester", [:], "FAIL")]).last else { return XCTFail("tester FAIL ends a pipeline, as v1") }
        let fan = RecipeV2.from(AgentRecipes.builtIn.first { $0.id == "bug-sweep" }!)
        XCTAssertEqual(run(fan, [("splitter", ["parts": "p1, p2"], nil)]).last, .start(["worker"]))
        guard case .end = run(fan, [("splitter", [:], nil)]).last else { return XCTFail("no parts ends the run, as v1") }
    }

    // MARK: The runner on the objectives engine

    private func objective(_ plan: Plan, done: [String]) -> Objective {
        var o = Objective(title: "t"); o.plan = plan; o.status = .done
        for id in done { o.stepResults[id] = StepResult(ok: true, text: "ok") }
        return o
    }

    func testARunGoesStageByStageThroughAGateToTheFinish() throws {
        let r = RecipesV2.buildAndCheck
        let (c, info) = FactoryRunnerV2.compile(r, task: task, worktree: "/w", runDir: tmp)
        XCTAssertEqual(c.problems, [])
        XCTAssertEqual(c.plan?.steps.map(\.id), ["triage"], "the lead plays the first stage")
        XCTAssertTrue(c.plan!.steps[0].prompt.contains("\(tmp!)/triage.outputs.json"), "the lead writes its outputs for the transitions")
        XCTAssertTrue(c.notes.contains { $0.contains("Gate spec_gate") })
        var run = FactoryRun(recipe: r, task: task, objectiveId: "o", worktree: "/w", branch: "wt/factory/x")
        run.v2 = info; run.status = .running
        var plan = c.plan!

        try #"{"scope": "large", "done_when": "hello prints", "plan": "one file"}"#.write(toFile: "\(tmp!)/triage.outputs.json", atomically: true, encoding: .utf8)
        XCTAssertEqual(FactoryRunnerV2.decide(&run, recipe: r, objective: objective(plan, done: ["triage"]), runDir: tmp), .gate("spec_gate"))
        XCTAssertEqual(run.status, .waitingGate)
        let waits = GateWait.of([run], recipes: [r])
        XCTAssertEqual(waits.first?.gate, "spec_gate")
        XCTAssertEqual(waits.first?.shows.first?.1, "large", "the gate shows the triage's scope")

        guard case .addRound(let build, _) = FactoryRunnerV2.answerGate(&run, recipe: r, answer: "approve", runDir: tmp) else { return XCTFail() }
        XCTAssertEqual(build.map(\.id), ["build"]); XCTAssertEqual(run.status, .running)
        plan.steps += build

        // Build finishes: the runner adds the check.
        guard case .addRound(let check, _) = FactoryRunnerV2.decide(&run, recipe: r, objective: objective(plan, done: ["triage", "build"]), runDir: tmp) else { return XCTFail() }
        XCTAssertEqual(check.map(\.id), ["check"]); XCTAssertEqual(check[0].agent, "codex")
        XCTAssertTrue(check[0].prompt.contains("\(tmp!)/check.verdict"))
        plan.steps += check

        // The checker says FAIL: round 2 of build, with the reasons.
        try "VERDICT: FAIL\n- no test for the greeting".write(toFile: "\(tmp!)/check.verdict", atomically: true, encoding: .utf8)
        guard case .addRound(let again, let reasons) = FactoryRunnerV2.decide(&run, recipe: r, objective: objective(plan, done: ["triage", "build", "check"]), runDir: tmp) else {
            return XCTFail()
        }
        XCTAssertEqual(again.map(\.id), ["build-2"]); XCTAssertEqual(run.round, 2)
        XCTAssertTrue(reasons.contains("no test for the greeting"))
        XCTAssertTrue(again[0].prompt.contains("no test for the greeting"), "the maker gets the checker's reasons")
        plan.steps += again
        guard case .addRound(let check2, _) = FactoryRunnerV2.decide(&run, recipe: r, objective: objective(plan, done: ["triage", "build", "check", "build-2"]), runDir: tmp) else { return XCTFail() }
        XCTAssertEqual(check2.map(\.id), ["check-2"])
        plan.steps += check2

        // A check with no verdict file fails the run, never a silent pass.
        var noVerdict = run
        guard case .end(.failed, let why) = FactoryRunnerV2.decide(&noVerdict, recipe: r, objective: objective(plan, done: ["triage", "build", "check", "build-2", "check-2"]), runDir: tmp) else {
            return XCTFail()
        }
        XCTAssertTrue(why.contains("without a verdict file"))

        try "VERDICT: PASS\n- greeting tested".write(toFile: "\(tmp!)/check-2.verdict", atomically: true, encoding: .utf8)
        XCTAssertEqual(FactoryRunnerV2.decide(&run, recipe: r, objective: objective(plan, done: ["triage", "build", "check", "build-2", "check-2"]), runDir: tmp), .runFinishLine)

        // The finish line fails with a round left: back to build.
        let fail = FinishResult(command: "make check", exitCode: 1, outputTail: "1 failure", seconds: 3)
        guard case .addRound(let third, _) = FactoryRunnerV2.afterFinishLine(&run, recipe: r, result: fail, runDir: tmp) else { return XCTFail() }
        XCTAssertEqual(third.map(\.id), ["build-3"])
        let pass = FinishResult(command: "make check", exitCode: 0, outputTail: "ok", seconds: 3)
        guard case .end(.passed, _) = FactoryRunnerV2.afterFinishLine(&run, recipe: r, result: pass, runDir: tmp) else { return XCTFail() }

        XCTAssertEqual(run.v2?.recipeVersion, 3, "a run keeps the version it started with")
        XCTAssertEqual(run.v2?.state.sendBacks, 2)
    }

    func testASystemRecipeDoesNotRunAsSessions() {
        let (c, info) = FactoryRunnerV2.compile(RecipesV2.docketChangeToAction, task: task, worktree: "/w", runDir: tmp)
        XCTAssertNil(info)
        XCTAssertTrue(c.problems.contains { $0.contains("rehearse it in the Emulator") })
    }

    func testOldRunRecordsStillDecode() throws {
        var run = FactoryRun(recipe: AgentRecipes.builtIn[0], task: task, objectiveId: "o", worktree: "/w", branch: "b")
        run.v2 = nil
        let data = try JSONEncoder().encode(run)
        var obj = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        obj.removeValue(forKey: "v2")
        let back = try JSONDecoder().decode(FactoryRun.self, from: JSONSerialization.data(withJSONObject: obj))
        XCTAssertNil(back.v2)
        let v2run = FactoryRun(recipe: RecipesV2.buildAndCheck, task: task, objectiveId: "o", worktree: "/w", branch: "b")
        XCTAssertEqual(try JSONDecoder().decode(FactoryRun.self, from: JSONEncoder().encode(v2run)), v2run)
    }

    // MARK: Library and work in flight

    func testLibraryLoadsYourV2FilesBesideV1() throws {
        let dir = URL(fileURLWithPath: tmp)
        try Self.yaml.replacingOccurrences(of: "recipe: build-and-check", with: "recipe: my-crew").write(to: dir.appendingPathComponent("mine.yaml"), atomically: true, encoding: .utf8)
        try AgentRecipes.save(AgentRecipes.draft(from: AgentRecipes.builtIn[0], taken: []), in: dir)
        try "stages: [oops".write(to: dir.appendingPathComponent("bad.yaml"), atomically: true, encoding: .utf8)
        let l = RecipesV2.load(from: dir)
        XCTAssertTrue(l.recipes.contains { $0.id == "my-crew" && !$0.builtIn })
        XCTAssertEqual(l.skipped.count, 1, l.skipped.joined())
        XCTAssertTrue(RecipesV2.all(from: dir).contains { $0.id == "my-maker-checker" }, "v1 files show as v2 presets")
        XCTAssertThrowsError(try RecipesV2.save(RecipesV2.buildAndCheck, in: dir), "a built-in's id")
        var mine = RecipesV2.buildAndCheck; mine.id = "mine-2"
        let url = try RecipesV2.save(mine, in: dir)
        XCTAssertEqual(try RecipeV2.parse(String(contentsOf: url, encoding: .utf8)).id, "mine-2")
    }

    func testWorkInFlightCountsStagesGatesReworkAndPasses() {
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        func make(_ status: FactoryRun.Status, sendBacks: Int, gate: String? = nil, dollars: Double? = nil, outcome: String? = nil) -> FactoryRun {
            var r = FactoryRun(recipe: RecipesV2.buildAndCheck, task: task, objectiveId: "o", worktree: "/w", branch: "b", startedAt: t0)
            r.status = status; r.dollars = dollars; r.outcome = outcome
            r.v2!.state.sendBacks = sendBacks
            r.v2!.spans = [StageSpan(stage: "triage", step: "triage", start: t0, end: t0.addingTimeInterval(120)),
                           StageSpan(stage: "build", step: "build", start: t0.addingTimeInterval(120), end: status.finished ? t0.addingTimeInterval(1320) : nil)]
            if let gate { r.v2!.gate = gate; r.v2!.gateSince = t0.addingTimeInterval(60) }
            return r
        }
        let runs = [make(.passed, sendBacks: 1, dollars: 4), make(.passed, sendBacks: 0, dollars: 6), make(.failed, sendBacks: 2, outcome: "Out of budget: 90 minutes"),
                    make(.running, sendBacks: 0), make(.waitingGate, sendBacks: 0, gate: "spec_gate")]
        let w = WorkInFlight.of(runs, now: t0.addingTimeInterval(3660)).recipes.first!
        XCTAssertEqual(w.runs, 5); XCTAssertEqual(w.inFlight, 2)
        XCTAssertEqual(w.stages.first { $0.stage == "triage" }?.medianMinutes, 2)
        XCTAssertEqual(w.stages.first { $0.stage == "build" }?.n, 3)
        XCTAssertEqual(w.stages.first { $0.stage == "build" }?.now, 2)
        XCTAssertEqual(w.waitingAtGates, 1); XCTAssertEqual(w.medianGateWait, 60)
        XCTAssertTrue(w.stages.first { $0.stage == "spec_gate" }?.isGate == true)
        XCTAssertEqual(w.reworkRate, 0.6)
        XCTAssertEqual(w.passRate.k, 2); XCTAssertEqual(w.passRate.n, 3)
        XCTAssertEqual(w.dollarsPerPass, 5)
        XCTAssertEqual(w.budgetStops, 1)
        XCTAssertEqual(w.bottleneck, "triage", "only triage has 5 finished spans; build (n=3) is not ranked")
    }

    // MARK: LAB-2586 · V2 F0a · the full condition grammar: parse, emit, evaluate, and the canvas's Condition 1:1

    /// Every form of `when`, its parsed condition and the canvas's `Condition`.
    static let grammar: [(String, TransitionCondition, Condition?)] = [
        ("{output: kind, equals: material}", TransitionCondition(output: "kind", equals: "material"), .outputIn("kind", ["material"])),
        ("{output: kind, in: [material, deleted]}", TransitionCondition(output: "kind", in: ["material", "deleted"]), .outputIn("kind", ["material", "deleted"])),
        ("{output: kind, not_in: [reworded]}", TransitionCondition(output: "kind", notIn: ["reworded"]), .outputNot("kind", ["reworded"])),
        ("{output: score, at_least: 0.8}", TransitionCondition(output: "score", atLeast: 0.8), .compare("score", .atLeast, 0.8)),
        ("{output: score, at_most: 3}", TransitionCondition(output: "score", atMost: 3), .compare("score", .atMost, 3)),
        ("{output: failing, present: true}", TransitionCondition(output: "failing", present: true), .present("failing")),
        ("{output: failing, present: false}", TransitionCondition(output: "failing", present: false), .absent("failing")),
        ("{verdict: PASS}", TransitionCondition(verdict: "PASS"), .verdict(.pass)),
        ("{rounds_left: true}", TransitionCondition(roundsLeft: true), .roundsLeft),
        ("{rounds_left: false}", TransitionCondition(roundsLeft: false), .noRoundsLeft),
        ("{budget_left: true}", TransitionCondition(budgetLeft: true), .budgetLeft),
        ("{budget_left: false}", TransitionCondition(budgetLeft: false), .noBudgetLeft),
        ("{gate_answer: approve}", TransitionCondition(gateAnswer: "approve"), .gateAnswer("approve")),
        ("{verdict: FAIL, rounds_left: true}", TransitionCondition(verdict: "FAIL", roundsLeft: true), .all([.verdict(.fail), .roundsLeft])),
        ("{output: escalate, equals: true}", TransitionCondition(output: "escalate", equals: "true"), .outputIn("escalate", ["true"])),
        ("{all: [{output: kind, equals: material}, {output: score, at_least: 0.5}]}",
         TransitionCondition(all: [TransitionCondition(output: "kind", equals: "material"), TransitionCondition(output: "score", atLeast: 0.5)]),
         .all([.all([.outputIn("kind", ["material"]), .compare("score", .atLeast, 0.5)])])),
        ("{any: [{verdict: PASS}, {budget_left: false}]}",
         TransitionCondition(any: [TransitionCondition(verdict: "PASS"), TransitionCondition(budgetLeft: false)]), .any([.verdict(.pass), .noBudgetLeft])),
    ]

    func testEveryConditionParsesEmitsAndMapsOneToOne() throws {
        for (text, want, cond) in Self.grammar {
            let when = try RecipeYAML.parse("w: " + text)["w"]
            let c = TransitionCondition.from(when)
            XCTAssertEqual(c, want, text)
            XCTAssertTrue(c.unknownKeys.isEmpty, text)
            // Emit → parse is a fixed point, and the emitted map is the file's (booleans and numbers stay typed).
            XCTAssertEqual(TransitionCondition.from(c.json), c, text)
            XCTAssertEqual(c.json, when, text)
            // The canvas reads the same file into the same Condition, and back.
            let (graphCond, rest) = Condition.decode(try RecipeYAML.parseDocument("w: " + text).root["w"])
            XCTAssertTrue(rest.isEmpty, text)
            if case .all(let parts)? = cond, parts.count == 1 { XCTAssertEqual(graphCond, parts[0], text) } else { XCTAssertEqual(graphCond, cond, text) }
            XCTAssertEqual(c.condition.map { $0.allParts.count == 1 ? $0.allParts[0] : $0 }, graphCond.map { $0.allParts.count == 1 ? $0.allParts[0] : $0 }, text)
            XCTAssertEqual(TransitionCondition(graphCond).condition.map(\.fileForm.json), graphCond?.fileForm.json, text)
            XCTAssertEqual(TransitionCondition.from(graphCond?.fileForm.json), TransitionCondition(graphCond), text)
        }
        XCTAssertEqual(TransitionCondition.from(nil), TransitionCondition())
        XCTAssertTrue(TransitionCondition.from(.object(["step": "done"])).isAlways, "a key the grammar does not know never decides")
        XCTAssertEqual(TransitionCondition.from(.object(["step": "done"])).unknownKeys, ["step"])
    }

    func testEveryConditionEvaluates() throws {
        var r = RecipesV2.buildAndCheck
        r.gates.append(RecipeGateV2(id: "ok_gate", answers: ["approve", "change"], next: "build"))
        func holds(_ text: String, _ outputs: [String: String] = [:], verdict: String? = nil, round: Int = 1, dollars: Double = 0,
                   gate: (String, String)? = nil, from: String = "triage") throws -> Bool {
            var s = RecipeRunState()
            for (k, v) in outputs { s.outputs["\(from).\(k)"] = v }
            if let verdict { s.verdicts[from] = verdict }
            s.round = round; s.dollars = dollars
            if let (g, a) = gate { s.gateAnswers[g] = a; s.lastGate = g }
            return TransitionEngine.holds(TransitionCondition.from(try RecipeYAML.parse("w: " + text)["w"]), from: from, recipe: r, state: s)
        }
        XCTAssertTrue(try holds("{output: kind, equals: material}", ["kind": "Material"]), "case-insensitive")
        XCTAssertFalse(try holds("{output: kind, equals: material}", ["kind": "reworded"]))
        XCTAssertTrue(try holds("{output: kind, in: [material, deleted]}", ["kind": "deleted"]))
        XCTAssertFalse(try holds("{output: kind, in: [material, deleted]}", ["kind": "moved"]))
        XCTAssertFalse(try holds("{output: kind, in: [material]}"), "nothing written is in no list")
        XCTAssertTrue(try holds("{output: kind, not_in: [reworded]}", ["kind": "material"]))
        XCTAssertFalse(try holds("{output: kind, not_in: [reworded]}", ["kind": "REWORDED"]))
        XCTAssertTrue(try holds("{output: score, at_least: 0.8}", ["score": "0.8"]))
        XCTAssertFalse(try holds("{output: score, at_least: 0.8}", ["score": "0.79"]))
        XCTAssertFalse(try holds("{output: score, at_least: 0.8}", ["score": "high"]), "not a number: never holds")
        XCTAssertTrue(try holds("{output: score, at_most: 3}", ["score": "3"]))
        XCTAssertFalse(try holds("{output: score, at_most: 3}", ["score": "3.5"]))
        XCTAssertTrue(try holds("{output: failing, present: true}", ["failing": "amount"]))
        XCTAssertTrue(try holds("{output: failing, present: false}", ["failing": "  "]), "blank is not present")
        XCTAssertTrue(try holds("{verdict: PASS}", verdict: "pass"))
        XCTAssertFalse(try holds("{verdict: PASS}", verdict: "FAIL"))
        XCTAssertTrue(try holds("{rounds_left: true}", round: 1))
        XCTAssertTrue(try holds("{rounds_left: false}", round: 3))
        XCTAssertTrue(try holds("{budget_left: true}", dollars: 0))
        XCTAssertTrue(try holds("{budget_left: false}", dollars: r.budget.dollars + 1))
        XCTAssertTrue(try holds("{gate_answer: approve}", gate: ("spec_gate", "approve")), "the gate answered last")
        XCTAssertFalse(try holds("{gate_answer: approve}", gate: ("spec_gate", "change")))
        XCTAssertTrue(try holds("{gate_answer: change}", gate: ("spec_gate", "approve"), from: "ok_gate") == false, "from a gate: its own answer")
        XCTAssertTrue(try holds("{all: [{output: kind, equals: material}, {output: score, at_least: 0.5}]}", ["kind": "material", "score": "0.9"]))
        XCTAssertFalse(try holds("{all: [{output: kind, equals: material}, {output: score, at_least: 0.5}]}", ["kind": "material", "score": "0.1"]))
        XCTAssertTrue(try holds("{any: [{verdict: PASS}, {output: kind, equals: material}]}", ["kind": "material"], verdict: "FAIL"))
        XCTAssertFalse(try holds("{any: [{verdict: PASS}, {output: kind, equals: material}]}", ["kind": "moved"], verdict: "FAIL"))
        XCTAssertTrue(try holds("{}"), "an empty condition always holds")
    }

    func testAGateWithoutOnAnswerFollowsItsGateAnswerTransitions() throws {
        var r = RecipesV2.buildAndCheck
        let i = r.gates.firstIndex { $0.id == "spec_gate" }!
        r.gates[i].on = [:]; r.gates[i].next = nil
        r.transitions.append(RecipeTransitionV2(from: "spec_gate", to: "build", when: TransitionCondition(gateAnswer: "approve")))
        r.transitions.append(RecipeTransitionV2(from: "spec_gate", to: "end", when: TransitionCondition(any: [TransitionCondition(gateAnswer: "change"), TransitionCondition(gateAnswer: "cancel")])))
        var s = RecipeRunState()
        XCTAssertEqual(TransitionEngine.answer(r, state: &s, gate: "spec_gate", answer: "approve"), .start(["build"]))
        XCTAssertEqual(s.lastGate, "spec_gate")
        var s2 = RecipeRunState()
        guard case .end = TransitionEngine.answer(r, state: &s2, gate: "spec_gate", answer: "cancel") else { return XCTFail("cancel ends") }
        XCTAssertFalse(r.problems.contains { $0.contains("leads nowhere") }, "\(r.problems)")
    }

    func testTheValidatorReadsTheWholeGrammar() {
        func problems(_ c: TransitionCondition, outputs: [String] = ["scope", "done_when", "plan"], decls: [String: PortDecl] = [:]) -> [String] {
            var r = RecipesV2.buildAndCheck
            r.stages[0].outputs = outputs; r.stages[0].outputDecls = decls
            r.transitions[0].when = c
            return r.problems
        }
        XCTAssertTrue(problems(TransitionCondition(in: ["a"])).contains { $0.contains("tests a value but names no output") })
        XCTAssertTrue(problems(TransitionCondition(output: "scope")).contains { $0.contains("not what it must be") })
        XCTAssertTrue(problems(TransitionCondition(output: "nope", equals: "x")).contains { $0.contains("does not output") })
        XCTAssertTrue(problems(TransitionCondition(output: "scope", in: [])).contains { $0.contains("empty list") })
        XCTAssertTrue(problems(TransitionCondition(gateAnswer: "maybe")).contains { $0.contains("no gate has the answer maybe") })
        XCTAssertTrue(problems(TransitionCondition(any: [])).contains { $0.contains("lists no condition") })
        XCTAssertTrue(problems(TransitionCondition(all: [TransitionCondition(output: "nope", present: true)])).contains { $0.contains("nope") })
        XCTAssertTrue(problems(TransitionCondition(output: "scope", in: ["huge"]), decls: ["scope": PortDecl(.scope, values: ["small", "large"])])
            .contains { $0.contains("scope is never huge") })
        XCTAssertFalse(problems(TransitionCondition(output: "scope", in: ["LARGE"]), decls: ["scope": PortDecl(.scope, values: ["small", "large"])])
            .contains { $0.contains("never") }, "declared values compare case-insensitively")
    }
}

import XCTest
@testable import OneRoofCore

/// LAB-2362 · Factory v0: compile a recipe and a task into a plan, read verdicts, decide rounds, run the finish line,
/// keep run records.
final class FactoryTests: XCTestCase {
    private var tmp: String!

    override func setUp() {
        tmp = NSTemporaryDirectory() + "factory-tests-" + UUID().uuidString.prefix(8)
        try? FileManager.default.createDirectory(atPath: tmp, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(atPath: tmp) }

    private func recipe(_ id: String) -> AgentRecipe { AgentRecipes.builtIn.first { $0.id == id }! }
    private let task = FactoryTask(ticket: "LAB-1", title: "Add a greeting", details: "Say hello.", doneWhen: "hello prints", repoPath: "/r")

    private func compiled(_ id: String) -> Plan {
        let c = RecipeCompiler.compile(recipe(id), task: task, worktree: "/r/.worktrees/factory-x", runDir: tmp)
        XCTAssertEqual(c.problems, [], id)
        return c.plan!
    }

    // FA0.3 · compile

    func testPipelineCompilesToAStraightLine() {
        let p = compiled("ticket-pipeline")
        XCTAssertEqual(p.steps.map(\.id), ["planner", "builder", "tester", "writer"])
        XCTAssertEqual(p.steps.map(\.deps), [[], ["planner"], ["builder"], ["tester"]])
        XCTAssertEqual(p.steps.map(\.kind), ["research", "code", "review", "docs"])
        XCTAssertTrue(p.steps.allSatisfy { $0.repo == "/r/.worktrees/factory-x" }, "every role works in the run's worktree")
        XCTAssertEqual(p.steps[2].agent, "codex", "the recipe's agent plays the role")
        XCTAssertTrue(p.steps[1].prompt.contains("\(tmp!)/planner.handoff.md"), "the builder reads the planner's handoff")
        XCTAssertTrue(p.steps[2].prompt.contains("VERDICT: PASS"), "the tester answers with a verdict")
        XCTAssertFalse(p.steps[1].prompt.contains("VERDICT"), "the builder does not")
        XCTAssertFalse(p.steps.contains { $0.prompt.contains(".done") }, "the engine adds the .done marker line itself")
        XCTAssertTrue(p.objective!.contains("LAB-1 · Add a greeting"))
        XCTAssertEqual(p.done_when, "hello prints")
    }

    func testTwoAnswersRunInParallelThenTheJudge() {
        let p = compiled("second-opinion")
        XCTAssertEqual(p.steps.map(\.id), ["first", "second", "judge"])
        XCTAssertEqual(p.steps[2].deps, ["first", "second"])
        XCTAssertTrue(p.steps[0].deps.isEmpty && p.steps[1].deps.isEmpty)
        XCTAssertTrue(p.steps[2].prompt.contains("PICK: first"))
        XCTAssertTrue(p.steps[0].prompt.contains("read only"))
    }

    func testMakerCheckerAndLoopCompileOneRoundAndSayRounds() {
        let c = RecipeCompiler.compile(recipe("maker-checker"), task: task, worktree: "/w", runDir: tmp)
        XCTAssertEqual(c.plan?.steps.map(\.id), ["maker", "checker"])
        XCTAssertTrue(c.notes.contains { $0.contains("Up to 3 rounds") })
        XCTAssertEqual(RecipeCompiler.compile(recipe("fix-until-green"), task: task, worktree: "/w", runDir: tmp).plan?.steps.map(\.id), ["builder", "checker"])
    }

    func testFanOutAndSignedOutAgentsAndEmptyTaskAreProblems() {
        XCTAssertEqual(RecipeCompiler.compile(recipe("bug-sweep"), task: task, worktree: "/w", runDir: tmp).plan?.steps.map(\.id), ["splitter"],
                       "fan-out: only the splitter is known before it runs")
        let off = RecipeCompiler.compile(recipe("maker-checker"), task: task, worktree: "/w", runDir: tmp, unavailable: [.codex])
        XCTAssertNil(off.plan)
        XCTAssertTrue(off.problems.contains { $0.contains("checker uses Codex, which is not signed in") })
        var empty = task; empty.title = " "
        XCTAssertTrue(RecipeCompiler.compile(recipe("maker-checker"), task: empty, worktree: "/w", runDir: tmp).problems.contains("the task has no title"))
    }

    func testBuiltInsUseAgentsThisMacHasSignedIn() {
        // FA0.8 / FD5: Gemini shows "off" on the owner's Mac; the judge is Claude Sonnet, a different model from the first answer.
        XCTAssertFalse(AgentRecipes.builtIn.filter { RecipeCompiler.runnable.contains($0.pattern) }.flatMap(\.agents).contains(.gemini))
        XCTAssertEqual(recipe("second-opinion").role("judge")?.model, "sonnet")
    }

    // FA0.5 · verdicts

    func testVerdictParsing() {
        let v = Verdict.parse("Looked at it.\nVERDICT: FAIL\n- no test for the empty name (Greeter.swift:12)\n- typo in README\n")
        XCTAssertEqual(v, Verdict(pass: false, reasons: ["no test for the empty name (Greeter.swift:12)", "typo in README"]))
        XCTAssertEqual(Verdict.parse("verdict: pass\nPICK: Combined")?.pick, "combined")
        XCTAssertEqual(Verdict.parse("verdict: pass")?.pass, true)
        XCTAssertNil(Verdict.parse("Looks good to me!"), "no VERDICT line is never read as a pass")
    }

    // Deciding what happens next

    private func objective(_ plan: Plan, done: [String: Bool]) -> Objective {
        var o = Objective(title: "t"); o.plan = plan; o.status = .running
        for (id, ok) in done { o.stepResults[id] = StepResult(ok: ok, text: ok ? "ok" : "broke") }
        if done.values.contains(false) { o.status = .failed } else if plan.steps.allSatisfy({ done[$0.id] == true }) { o.status = .done }
        return o
    }

    private func write(_ name: String, _ text: String) { try? text.write(toFile: "\(tmp!)/\(name)", atomically: true, encoding: .utf8) }

    func testMakerCheckerFailSendsTheWorkBackThenGivesUpAtTheRoundCap() {
        let r = recipe("maker-checker")
        var run = FactoryRun(recipe: r, task: task, objectiveId: "o", worktree: "/w", branch: "b"); run.status = .running
        var plan = compiled("maker-checker")
        write("checker.verdict", "VERDICT: FAIL\n- missing test")
        guard case .addRound(let steps, let reasons) = FactoryRunner.decide(&run, recipe: r, objective: objective(plan, done: ["maker": true, "checker": true]), runDir: tmp) else {
            return XCTFail("a FAIL with rounds left starts round 2")
        }
        XCTAssertEqual(reasons, ["missing test"])
        XCTAssertEqual(steps.map(\.id), ["maker-2", "checker-2"])
        XCTAssertEqual(steps[0].deps, ["checker"], "round 2 waits for round 1's checker")
        XCTAssertEqual(steps[1].deps, ["maker-2"])
        XCTAssertTrue(steps[0].prompt.contains("- missing test"), "the maker gets the reasons")
        XCTAssertEqual(run.round, 2)
        plan.steps += steps
        write("checker-2.verdict", "VERDICT: FAIL\n- still no test")
        run.round = 3   // pretend round 3 also ran and failed
        plan.steps += RecipeCompiler.round(r, task: task, worktree: "/w", runDir: tmp, n: 3, sendBack: [], after: ["checker-2"])
        write("checker-3.verdict", "VERDICT: FAIL\n- gave up")
        let all = Dictionary(uniqueKeysWithValues: plan.steps.map { ($0.id, true) })
        guard case .end(.failed, let why) = FactoryRunner.decide(&run, recipe: r, objective: objective(plan, done: all), runDir: tmp) else {
            return XCTFail("no rounds left ends the run")
        }
        XCTAssertTrue(why.contains("after 3 rounds") && why.contains("gave up"), why)
    }

    func testPassGoesToTheFinishLineAndAMissingVerdictFails() {
        let r = recipe("maker-checker")
        var run = FactoryRun(recipe: r, task: task, objectiveId: "o", worktree: "/w", branch: "b"); run.status = .running
        let plan = compiled("maker-checker")
        XCTAssertEqual(FactoryRunner.decide(&run, recipe: r, objective: objective(plan, done: ["maker": true]), runDir: tmp), .wait)
        guard case .end(.failed, let why) = FactoryRunner.decide(&run, recipe: r, objective: objective(plan, done: ["maker": true, "checker": true]), runDir: tmp) else {
            return XCTFail()
        }
        XCTAssertTrue(why.contains("without a verdict"))
        var run2 = FactoryRun(recipe: r, task: task, objectiveId: "o", worktree: "/w", branch: "b"); run2.status = .running
        write("checker.verdict", "VERDICT: PASS\n- tests cover it")
        XCTAssertEqual(FactoryRunner.decide(&run2, recipe: r, objective: objective(plan, done: ["maker": true, "checker": true]), runDir: tmp), .runFinishLine)
    }

    func testAFailedStepAndTheBudgetEndTheRun() {
        let r = recipe("ticket-pipeline")
        var run = FactoryRun(recipe: r, task: task, objectiveId: "o", worktree: "/w", branch: "b"); run.status = .running
        let plan = compiled("ticket-pipeline")
        guard case .end(.failed, let why) = FactoryRunner.decide(&run, recipe: r, objective: objective(plan, done: ["planner": true, "builder": false]), runDir: tmp) else { return XCTFail() }
        XCTAssertTrue(why.contains("builder") && why.contains("broke"))
        let late = run.startedAt.addingTimeInterval(Double(r.budget.minutes + 1) * 60)
        guard case .end(.stopped, let w2) = FactoryRunner.decide(&run, recipe: r, objective: objective(plan, done: ["planner": true]), runDir: tmp, now: late) else { return XCTFail() }
        XCTAssertTrue(w2.contains("Out of budget"))
    }

    func testLoopUntilCheckRepeatsWhenTheFinishLineFails() {
        let r = recipe("fix-until-green")
        var run = FactoryRun(recipe: r, task: task, objectiveId: "o", worktree: "/w", branch: "b"); run.status = .running
        let red = FinishResult(command: "swift test", exitCode: 1, outputTail: "1 failure", seconds: 3)
        guard case .addRound(let steps, _) = FactoryRunner.afterFinishLine(&run, recipe: r, result: red, runDir: tmp) else { return XCTFail() }
        XCTAssertEqual(steps.map(\.id), ["builder-2", "checker-2"])
        XCTAssertTrue(steps[0].prompt.contains("1 failure"))
        let green = FinishResult(command: "swift test", exitCode: 0, outputTail: "ok", seconds: 3)
        XCTAssertEqual(FactoryRunner.afterFinishLine(&run, recipe: r, result: green, runDir: tmp), .end(.passed, "Finish line passed: `swift test` exited 0."))
        var once = FactoryRun(recipe: recipe("ticket-pipeline"), task: task, objectiveId: "o", worktree: "/w", branch: "b")
        guard case .end(.failed, _) = FactoryRunner.afterFinishLine(&once, recipe: recipe("ticket-pipeline"), result: red, runDir: tmp) else {
            return XCTFail("a pipeline does not repeat")
        }
    }

    // FA0.6 · finish line, FA0.7 · run records

    func testFinishLineRunsInTheWorktreeAndKeepsTheTail() {
        try? "x".write(toFile: "\(tmp!)/answer.md", atomically: true, encoding: .utf8)
        XCTAssertTrue(FactoryShell.finishLine("test -s answer.md && echo found", in: tmp).passed)
        let bad = FactoryShell.finishLine("echo nope; exit 3", in: tmp)
        XCTAssertEqual(bad.exitCode, 3)
        XCTAssertEqual(bad.outputTail, "nope")
        XCTAssertEqual(FactoryShell.finishLine("sleep 5", in: tmp, timeout: 0.5).exitCode, 124)
    }

    func testWorktreeIsMadeOnItsOwnBranch() throws {
        let repo = tmp + "/repo"
        for args in [["init", "-q", repo], ["-C", repo, "-c", "user.email=a@b", "-c", "user.name=t", "commit", "-q", "--allow-empty", "-m", "start"]] {
            XCTAssertEqual(FactoryShell.run("/usr/bin/git", args, in: tmp, timeout: 30).exitCode, 0)
        }
        let w = try FactoryShell.makeWorktree(repo: repo, runId: "ABCDEF123456")
        XCTAssertEqual(w.branch, "wt/factory/abcdef12")
        XCTAssertTrue(FileManager.default.fileExists(atPath: w.path + "/.git"))
        // Rollback: the worktree and branch go; the repo is as before the run.
        try FactoryShell.discard(repo: repo, worktree: w.path, branch: w.branch)
        XCTAssertFalse(FileManager.default.fileExists(atPath: w.path))
        XCTAssertFalse(FactoryShell.run("/usr/bin/git", ["-C", repo, "branch", "--list", w.branch], in: repo, timeout: 30).outputTail.contains("factory"))
        XCTAssertThrowsError(try FactoryShell.discard(repo: repo, worktree: repo, branch: "main"), "only a Factory run's branch")
    }

    func testRunRecordsAndStats() {
        let store = FactoryRunStore(dir: tmp + "/runs")
        var a = FactoryRun(recipe: recipe("maker-checker"), task: task, objectiveId: "o1", worktree: "/w", branch: "b", startedAt: Date(timeIntervalSince1970: 100))
        a.status = .passed; a.dollars = 4; a.verdicts["checker"] = Verdict(pass: true, reasons: ["ok"])
        var b = FactoryRun(recipe: recipe("maker-checker"), task: task, objectiveId: "o2", worktree: "/w", branch: "b", startedAt: Date(timeIntervalSince1970: 200))
        b.status = .failed; b.dollars = 2
        let c = FactoryRun(recipe: recipe("second-opinion"), task: task, objectiveId: "o3", worktree: "/w", branch: "b")
        [a, b, c].forEach(store.save)
        let mine = store.runs(of: "maker-checker")
        XCTAssertEqual(mine.map(\.objectiveId), ["o2", "o1"], "newest first")
        XCTAssertEqual(mine.last, a, "round-trips")
        let s = RecipeStats.of(mine)
        XCTAssertEqual(s.passRate, 0.5)
        XCTAssertEqual(s.dollarsPerPass, 6)
        XCTAssertNil(RecipeStats.of([c]).passRate, "no finished runs, no rate")
        let ev = FactoryRunner.evidence(a)
        XCTAssertTrue(ev.contains("maker = claude opus") && ev.contains("checker: PASS") && ev.contains("PASSED"), ev)
    }
}

extension FactoryTests {
    func testUnavailableMeansEveryAccountSignedOut() {
        let all = AgentAccounts.list(home: tmp)
        let codex = all.filter { $0.agent == .codex }, claude = all.filter { $0.agent == .claude }
        XCTAssertFalse(codex.isEmpty || claude.isEmpty)
        let off = RecipeCompiler.unavailable(all) { $0.agent == .codex ? false : ($0.agent == .gemini ? nil : true) }
        XCTAssertTrue(off.contains(.codex))
        XCTAssertFalse(off.contains(.claude))
        XCTAssertFalse(off.contains(.gemini), "not knowable from a file is not 'signed out'")
    }
}


/// LAB-2427 · fan-out → merge.
extension FactoryTests {
    func testFanOutSplitsIntoWorkersAndAMerger() throws {
        let r = recipe("bug-sweep")
        let plan = compiled("bug-sweep")
        XCTAssertTrue(plan.steps[0].prompt.contains("\(tmp!)/parts.json"), "the splitter is told where to write the parts")
        var run = FactoryRun(recipe: r, task: task, objectiveId: "o", worktree: "/w", branch: "wt/factory/abc"); run.status = .running
        guard case .end(.failed, let why) = FactoryRunner.decide(&run, recipe: r, objective: objective(plan, done: ["splitter": true]), runDir: tmp) else { return XCTFail() }
        XCTAssertTrue(why.contains("no usable parts"))
        write("parts.json", #"[{"id":"P-1","title":"Fix A","ask":"fix a","files":["a.swift"]},{"id":"p2","ask":"fix b"},{"id":"p2","ask":"dup"},{"id":"p3","ask":" "}]"#)
        guard case .split(let parts) = FactoryRunner.decide(&run, recipe: r, objective: objective(plan, done: ["splitter": true]), runDir: tmp) else { return XCTFail() }
        XCTAssertEqual(parts.map(\.id), ["p1", "p2"], "ids cleaned, duplicates and empty asks dropped")
        let steps = FanOut.steps(r, task: task, runWorktree: "/w", runDir: tmp, parts: parts,
                                 worktrees: ["p1": ("/w-p1", "wt/factory/abc-p1"), "p2": ("/w-p2", "wt/factory/abc-p2")])
        XCTAssertEqual(steps.map(\.id), ["worker-p1", "worker-p2", "merger"])
        XCTAssertEqual(steps[0].repo, "/w-p1", "each worker in its own worktree")
        XCTAssertEqual(steps[0].agent, "kimi")
        XCTAssertTrue(steps[0].prompt.contains("Your part (p1): fix a") && steps[0].prompt.contains("a.swift"))
        XCTAssertEqual(steps[2].deps, ["worker-p1", "worker-p2"])
        XCTAssertEqual(steps[2].repo, "/w")
        XCTAssertTrue(steps[2].prompt.contains("wt/factory/abc-p1, wt/factory/abc-p2"), "the merger knows the branches")
        var full = plan; full.steps += steps
        XCTAssertEqual(FactoryRunner.decide(&run, recipe: r, objective: objective(full, done: Dictionary(uniqueKeysWithValues: full.steps.map { ($0.id, true) })), runDir: tmp), .runFinishLine)
    }

    func testPartWorktreesAreFoundAndDiscarded() throws {
        let repo = tmp + "/repo2"
        for args in [["init", "-q", repo], ["-C", repo, "-c", "user.email=a@b", "-c", "user.name=t", "commit", "-q", "--allow-empty", "-m", "start"]] {
            XCTAssertEqual(FactoryShell.run("/usr/bin/git", args, in: tmp, timeout: 30).exitCode, 0)
        }
        let main = try FactoryShell.makeWorktree(repo: repo, runId: "FEEDBEEF99")
        let p1 = try FactoryShell.makeWorktree(repo: repo, runId: "FEEDBEEF99", part: "p1", from: main.branch)
        XCTAssertEqual(p1.branch, "wt/factory/feedbeef-p1")
        let found = FactoryShell.partWorktrees(repo: repo, runId: "FEEDBEEF99")
        XCTAssertEqual(found.map(\.branch), ["wt/factory/feedbeef-p1"])
        XCTAssertTrue(found[0].path.hasSuffix("/.worktrees/factory-feedbeef-p1"))
        for p in found { try FactoryShell.discard(repo: repo, worktree: p.path, branch: p.branch) }
        XCTAssertTrue(FactoryShell.partWorktrees(repo: repo, runId: "FEEDBEEF99").isEmpty)
    }
}

/// LAB-2429 · structured handoffs.
extension FactoryTests {
    func testHandoffsHaveFourHeadingsAndGapsAreRecorded() {
        let h = Handoff.parse("# notes\n## Did\n- added the test\n## files\nGreeter.swift\n## How to check\n\n## Left\nnone\n")
        XCTAssertEqual(h.sections["Did"], "- added the test")
        XCTAssertEqual(h.sections["Files"], "Greeter.swift", "headings match whatever the case")
        XCTAssertEqual(h.missing, ["How to check"], "an empty heading counts as missing; 'none' is an answer")
        let plan = compiled("maker-checker")
        XCTAssertTrue(plan.steps[0].prompt.contains("`## How to check`"))
        let r = recipe("maker-checker")
        var run = FactoryRun(recipe: r, task: task, objectiveId: "o", worktree: "/w", branch: "b"); run.status = .running
        write("maker.handoff.md", "## Did\nx\n## Files\ny\n## How to check\nz\n## Left\nnone")
        write("checker.verdict", "VERDICT: PASS\n- ok")
        _ = FactoryRunner.decide(&run, recipe: r, objective: objective(plan, done: ["maker": true, "checker": true]), runDir: tmp)
        XCTAssertEqual(run.handoffGaps?["maker"], [])
        XCTAssertEqual(run.handoffGaps?["checker"], ["the handoff file"])
        XCTAssertTrue(FactoryRunner.evidence(run).contains("Handoffs missing: checker (the handoff file)"))
    }

    func testOldRunRecordsStillLoad() throws {
        let store = FactoryRunStore(dir: tmp + "/old")
        let run = FactoryRun(recipe: recipe("maker-checker"), task: task, objectiveId: "o", worktree: "/w", branch: "b")
        store.save(run)
        let f = tmp + "/old/\(run.id).json"
        var obj = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: f))) as! [String: Any]
        obj.removeValue(forKey: "handoffGaps")
        try JSONSerialization.data(withJSONObject: obj).write(to: URL(fileURLWithPath: f))
        XCTAssertEqual(store.all().count, 1, "a record from before handoffs loads")
    }
}

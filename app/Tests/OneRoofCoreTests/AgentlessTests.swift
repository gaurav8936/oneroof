import XCTest
@testable import OneRoofCore

/// LAB-2962 · agentless sessions: the registry (2974), the quota tracker (2975), the work planner and allocator (2976),
/// the lifecycle (2977) and the evaluation (2979). Fictitious accounts and usage only; nothing reads the real home.
final class AgentlessTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let policy = RoutingPolicy(kinds: [
        "research": [.init(agent: .kimi), .init(agent: .claude, model: "sonnet")],
        "code": [.init(agent: .claude, model: "opus"), .init(agent: .codex), .init(agent: .claude, model: "sonnet")],
        "review": [.init(agent: .codex), .init(agent: .claude, model: "sonnet"), .init(agent: .kimi)],
        "docs": [.init(agent: .kimi), .init(agent: .claude, model: "sonnet")],
        "test": [.init(agent: .codex), .init(agent: .claude, model: "sonnet")],
        "chore": [.init(agent: .claude, model: "haiku"), .init(agent: .kimi)],
        "design": [.init(agent: .claude, model: "opus"), .init(agent: .codex)],
    ], skipFiveHour: 90, skipSevenDay: 95)

    let accounts = [AgentAccount(agent: .claude, number: 1), AgentAccount(agent: .claude, number: 2, label: "Work Claude"),
                    AgentAccount(agent: .codex, number: 1), AgentAccount(agent: .kimi, number: 1),
                    AgentAccount(agent: .goose, number: 1)]

    func usage(_ seat: String, five: Double?, week: Double?, weekResetsIn: TimeInterval = 2 * 86_400) -> SeatUsage {
        SeatUsage(seat: seat, fiveHour: five, fiveHourResets: five == nil ? nil : now.addingTimeInterval(3 * 3600),
                  sevenDay: week, sevenDayResets: week == nil ? nil : now.addingTimeInterval(weekResetsIn), updated: now)
    }

    func record(_ agent: String, _ kind: TaskKind, finished: Bool, tokens: Int = 1000, minutes: Double = 10) -> WorkRecord {
        WorkRecord(id: UUID().uuidString, agent: agent, account: "." + agent, model: agent == "claude" ? "claude-x" : "no reply",
                   start: now, end: now, activeMinutes: minutes, cwd: "/tmp", ask: "x", tickets: [], ownerTurns: 1, toolCalls: 1,
                   tokens: ["m": TokenCount(output: tokens)], endedOnAnswer: finished, kind: kind)
    }

    func registry(_ u: [SeatUsage] = [], records: [WorkRecord] = [], signedOut: Set<String> = []) -> [RegistryEntry] {
        AgentRegistry.build(accounts: accounts, policy: policy, usage: u, records: records,
                            signedIn: { signedOut.contains($0.id) ? false : true }, installed: { _ in true })
    }

    // MARK: LAB-2974 registry

    func test_2974_registry_oneRowPerAccount_withUsageNamesWindowsModelsAndRules() {
        let r = registry([usage("Claude2", five: 10, week: 14), usage("Codex", five: 5, week: 20)])
        XCTAssertEqual(r.map(\.id), ["Claude1", "Claude2", "Codex1", "Kimi1", "Goose1"])
        XCTAssertEqual(r.map(\.usageName), ["Claude1", "Claude2", "Codex", "Kimi", nil])
        XCTAssertEqual(r[1].usage?.sevenDay, 14)
        XCTAssertEqual(r[1].label, "Work Claude")
        XCTAssertEqual(r[0].windows, [.fiveHour, .sevenDay])
        XCTAssertEqual(r[3].windows, [])
        XCTAssertEqual(r[0].ruleRank["code"], 1)
        XCTAssertEqual(r[2].ruleRank["review"], 1)
        XCTAssertTrue(r[0].models.contains("opus") && r[0].models.contains("sonnet"))
        XCTAssertTrue(r[3].cost.contains("not reported"))
        // Goose is in no routing rule: listed, never allocated.
        XCTAssertFalse(r[4].allocatable)
        XCTAssertEqual(r[4].unavailableReason, "not in the routing rules (agent-routing/routing.json)")
    }

    func test_2974_registry_strengthsFromRecords_perAgentAndRoutingKind() {
        let recs = [record("claude", .review, finished: true), record("claude", .review, finished: false),
                    record("codex", .fix, finished: true), record("codex", .build, finished: true)]
        let r = registry(records: recs)
        XCTAssertEqual(r[0].strength("review"), AgentStrength(kind: "review", records: 2, finished: 1))
        XCTAssertEqual(r[2].strength("code")?.records, 2)
        XCTAssertEqual(r[2].strength("code")?.phrase, "finished 2 of 2 code tasks")
    }

    func test_2974_signedOutAccount_isNotAllocatable() {
        let r = registry(signedOut: ["Claude1"])
        XCTAssertEqual(r[0].unavailableReason, "not signed in")
        XCTAssertFalse(r[0].allocatable)
        XCTAssertTrue(r[1].allocatable)
    }

    // MARK: LAB-2975 quota tracker

    func test_2975_forecast_averageSinceWindowOpened_withNoHistory() {
        // Week resets in 3.5 d: 3.5 d elapsed, 35 % used → 10 %/day; 35 more days of headroom → unused at reset.
        let f = QuotaTracker.forecast(seat: "Claude1", window: .sevenDay, used: 35, resets: now.addingTimeInterval(3.5 * 86_400),
                                      history: [], now: now)
        XCTAssertEqual(f.pacePerHour!, 35 / 84, accuracy: 0.001)
        XCTAssertNil(f.runsOut)
        XCTAssertEqual(f.unusedAtReset!, 30, accuracy: 0.01)
        XCTAssertTrue(f.basis.hasPrefix("average since the window opened"))
        XCTAssertTrue(f.summary(now: now).hasPrefix("about 30% unused when it resets in 3 d 12 h"))
    }

    func test_2975_forecast_recentPace_runsOutBeforeReset() {
        let resets = now.addingTimeInterval(4 * 3600)
        let h = [QuotaSample(seat: "Codex", window: .fiveHour, percent: 40, at: now.addingTimeInterval(-3600), resets: resets)]
        let f = QuotaTracker.forecast(seat: "Codex", window: .fiveHour, used: 70, resets: resets, history: h, now: now)
        XCTAssertEqual(f.pacePerHour!, 30, accuracy: 0.001)
        XCTAssertEqual(f.runsOut!.timeIntervalSince(now), 3600, accuracy: 1)
        XCTAssertEqual(f.unusedAtReset, 0)
        XCTAssertEqual(f.basis, "pace over the last 1 h")
        XCTAssertEqual(f.summary(now: now), "runs out in 1 h at this pace")
    }

    func test_2975_forecast_ignoresSamplesFromAnEarlierWindow() {
        let old = QuotaSample(seat: "Codex", window: .fiveHour, percent: 90, at: now.addingTimeInterval(-3600), resets: now.addingTimeInterval(-600))
        let f = QuotaTracker.forecast(seat: "Codex", window: .fiveHour, used: 10, resets: now.addingTimeInterval(4 * 3600), history: [old], now: now)
        XCTAssertTrue(f.basis.hasPrefix("average"))
    }

    func test_2975_forecast_windowResetSinceTheReading_projectsNothing() {
        let f = QuotaTracker.forecast(seat: "Claude2", window: .sevenDay, used: 14, resets: now.addingTimeInterval(-3600), history: [], now: now)
        XCTAssertTrue(f.resetPassed)
        XCTAssertNil(f.pacePerHour)
        XCTAssertEqual(f.summary(now: now), "reset since the last reading")
    }

    func test_2976_allocator_ignoresAWindowThatHasReset() {
        var u = usage("Claude1", five: 95, week: 10); u.fiveHourResets = now.addingTimeInterval(-60)
        let s = [WorkStep(id: "s1", title: "Build it", kind: "code", prompt: "p", doneWhen: "d")]
        let a = Allocator.allocate(s, registry: registry([u, usage("Claude2", five: 20, week: 50)]), policy: policy, forecasts: [], budget: "normal", now: now)
        XCTAssertEqual(a[0].seat?.account, "Claude1")
        XCTAssertFalse(a[0].reason.contains("skipped"), a[0].reason)
    }

    func test_2975_merge_keepsOneSamplePerFiveMinutes_andDropsOldOnes() {
        let r = now.addingTimeInterval(3600)
        let a = QuotaSample(seat: "C", window: .fiveHour, percent: 1, at: now, resets: r)
        let b = QuotaSample(seat: "C", window: .fiveHour, percent: 2, at: now.addingTimeInterval(60), resets: r)
        let c = QuotaSample(seat: "C", window: .fiveHour, percent: 3, at: now.addingTimeInterval(400), resets: r)
        let ancient = QuotaSample(seat: "C", window: .fiveHour, percent: 9, at: now.addingTimeInterval(-9 * 86_400), resets: nil)
        let m = QuotaTracker.merge([ancient, a], [b, c], now: now.addingTimeInterval(400))
        XCTAssertEqual(m.map(\.percent), [1, 3])
    }

    func test_2975_samplesFromUsage_skipStaleReadings() {
        var stale = usage("Claude2", five: 5, week: 5); stale.updated = now.addingTimeInterval(-7 * 3600)
        let s = QuotaTracker.samples([usage("Claude1", five: nil, week: 38), stale], now: now)
        XCTAssertEqual(s, [QuotaSample(seat: "Claude1", window: .sevenDay, percent: 38, at: now, resets: now.addingTimeInterval(2 * 86_400))])
    }

    func test_2975_backtest_steadyPace_hasNoError() {
        let resets = now.addingTimeInterval(7 * 86_400)
        // 1 point per hour, steady.
        let h = (0..<6).map { QuotaSample(seat: "C", window: .sevenDay, percent: Double($0), at: now.addingTimeInterval(Double($0) * 3600), resets: resets) }
        let b = QuotaTracker.backtest(h)
        XCTAssertNotNil(b)
        XCTAssertEqual(b!.meanError, 0, accuracy: 0.0001)
    }

    func test_2975_span() {
        XCTAssertEqual(QuotaTracker.span(25 * 60), "25 m")
        XCTAssertEqual(QuotaTracker.span(130 * 60), "2 h 10 m")
        XCTAssertEqual(QuotaTracker.span(28 * 3600), "1 d 4 h")
    }

    // MARK: LAB-2976 planner and allocator

    func test_2976_steps_singleCodeObjective_getsAReviewByAnotherVendor() {
        let s = WorkPlanner.steps(objective: "Add a dark mode toggle to the settings page", doneWhen: "toggle persists")
        XCTAssertEqual(s.map(\.kind), ["code", "review"])
        XCTAssertEqual(s[0].doneWhen, "toggle persists")
        XCTAssertEqual(s[1].depends, ["s1"])
        let a = Allocator.allocate(s, registry: registry(), policy: policy, forecasts: [], budget: "normal", now: now)
        XCTAssertEqual(a[0].seat?.agent, .claude)
        XCTAssertEqual(a[0].seat?.model, "opus")
        XCTAssertEqual(a[1].seat?.agent, .codex, "a review goes to another vendor")
        XCTAssertTrue(a[0].reason.hasPrefix("code → Claude opus on Claude1: first choice for code"))
    }

    func test_2976_steps_splitOnThen_andLines() {
        XCTAssertEqual(WorkPlanner.clauses("Research the payment providers, then write a short doc comparing them"),
                       ["Research the payment providers", "write a short doc comparing them"])
        XCTAssertEqual(WorkPlanner.clauses("1. Fix the login crash\n2. Add a test for it\n- Update the readme"),
                       ["Fix the login crash", "Add a test for it", "Update the readme"])
        let s = WorkPlanner.steps(objective: "Research the payment providers, then write a short doc comparing them", doneWhen: "")
        XCTAssertEqual(s.map(\.kind), ["research", "docs"])
        XCTAssertEqual(s[1].depends, ["s1"])
        XCTAssertTrue(s[1].prompt.contains("Your step (2 of 2)"))
    }

    func test_2976_allocator_skipsSeatNearItsLimit_andSaysSo() {
        let u = [usage("Claude1", five: 92, week: 40), usage("Claude2", five: 10, week: 20)]
        let s = [WorkStep(id: "s1", title: "Build it", kind: "code", prompt: "p", doneWhen: "d")]
        let a = Allocator.allocate(s, registry: registry(u), policy: policy, forecasts: [], budget: "normal", now: now)
        XCTAssertEqual(a[0].seat?.account, "Claude2")
        XCTAssertTrue(a[0].reason.contains("skipped: Claude1 (near its limit"), a[0].reason)
        XCTAssertTrue(a[0].reason.contains("on Work Claude"), a[0].reason)
    }

    func test_2976_allocator_prefersTheAccountThatWouldWasteMostOfItsWeek() {
        let u = [usage("Claude1", five: 5, week: 30), usage("Claude2", five: 5, week: 30)]
        let f = [QuotaForecast(seat: "Claude1", window: .sevenDay, used: 30, resets: nil, pacePerHour: 1, runsOut: nil, unusedAtReset: 10, endOfDay: nil, basis: ""),
                 QuotaForecast(seat: "Claude2", window: .sevenDay, used: 30, resets: now.addingTimeInterval(86_400), pacePerHour: 1, runsOut: nil, unusedAtReset: 50, endOfDay: nil, basis: "")]
        let s = [WorkStep(id: "s1", title: "Build it", kind: "code", prompt: "p", doneWhen: "d")]
        let a = Allocator.allocate(s, registry: registry(u), policy: policy, forecasts: f, budget: "normal", now: now)
        XCTAssertEqual(a[0].seat?.account, "Claude2")
        XCTAssertTrue(a[0].reason.contains("~50% would go unused"), a[0].reason)
    }

    func test_2976_allocator_spreadsStepsAcrossAccounts() {
        let s = [WorkStep(id: "s1", title: "A", kind: "code", prompt: "", doneWhen: ""),
                 WorkStep(id: "s2", title: "B", kind: "code", prompt: "", doneWhen: "", depends: ["s1"])]
        let a = Allocator.allocate(s, registry: registry(), policy: policy, forecasts: [], budget: "normal", now: now)
        XCTAssertEqual(a.map { $0.seat?.account }, ["Claude1", "Claude2"])
        XCTAssertTrue(a[1].reason.contains("spreads the plan across Claude accounts"))
    }

    func test_2976_allocator_lightBudget_movesOpusLast() {
        let s = [WorkStep(id: "s1", title: "A", kind: "code", prompt: "", doneWhen: "")]
        let a = Allocator.allocate(s, registry: registry(), policy: policy, forecasts: [], budget: "light", now: now)
        XCTAssertEqual(a[0].seat?.agent, .codex)
        XCTAssertTrue(a[0].reason.contains("(Light budget)"))
    }

    func test_2976_allocator_pinKeepsTheOwnersPick() {
        let s = [WorkStep(id: "s1", title: "A", kind: "code", prompt: "", doneWhen: "")]
        let pin = WorkSeat(agent: .kimi, account: "Kimi1")
        let a = Allocator.allocate(s, registry: registry(), policy: policy, forecasts: [], budget: "normal", pins: ["s1": pin], now: now)
        XCTAssertEqual(a[0].seat, pin)
        XCTAssertTrue(a[0].pinned)
        XCTAssertEqual(a[0].reason, "pinned by you")
        XCTAssertEqual(a[0].alternatives.first, WorkSeat(agent: .claude, account: "Claude1", model: "opus"))
        XCTAssertTrue(a[0].alternatives.contains { $0.account == "Kimi1" }, "an override can go to any usable account")
    }

    func test_2976_allocator_noUsableAgent_saysWhy() {
        let s = [WorkStep(id: "s1", title: "A", kind: "research", prompt: "", doneWhen: "")]
        let a = Allocator.allocate(s, registry: registry(signedOut: ["Kimi1", "Claude1", "Claude2"]), policy: policy, forecasts: [],
                                   budget: "normal", now: now)
        XCTAssertNil(a[0].seat)
        XCTAssertTrue(a[0].reason.hasPrefix("no agent available for research"), a[0].reason)
        XCTAssertTrue(a[0].reason.contains("Kimi (not signed in)"))
    }

    func test_2976_plan_isDeterministic_andBecomesAnObjectivePlan() {
        let p1 = WorkPlanner.plan(objective: "Fix the login crash then update the docs", doneWhen: "", repo: "/tmp/r", budget: "normal",
                                  registry: registry(), policy: policy, forecasts: [], now: now)
        let p2 = WorkPlanner.plan(objective: "Fix the login crash then update the docs", doneWhen: "", repo: "/tmp/r", budget: "normal",
                                  registry: registry(), policy: policy, forecasts: [], now: now)
        XCTAssertEqual(p1, p2)
        let plan = p1.objectivePlan()
        XCTAssertEqual(plan.steps.map(\.id), ["s1", "s2", "s3"])
        XCTAssertEqual(plan.steps[0].agent, "claude")
        XCTAssertEqual(plan.steps[0].account, "Claude1")
        XCTAssertEqual(plan.steps[2].kind, "review")
        XCTAssertTrue(plan.steps.allSatisfy { $0.resolvedAgentKind?.isAgent == true })
    }

    // MARK: LAB-2977 lifecycle

    func test_2977_verdicts() {
        func v(_ s: SessionStatus?, live: Bool = true, marker: StepResult? = nil, quiet: Double = 0, u: SeatUsage? = nil) -> WorkLifecycle.Verdict {
            WorkLifecycle.verdict(.init(status: s, live: live, marker: marker, quietMinutes: quiet, usage: u), policy: policy)
        }
        XCTAssertEqual(v(.idle, marker: StepResult(ok: true, text: "tests pass")), .closeDone("tests pass"))
        XCTAssertEqual(v(.exited, live: false, marker: StepResult(ok: true, text: "ok")), .finished("ok"))
        XCTAssertEqual(v(.idle, marker: StepResult(ok: false, text: "no access")), .failed("no access"))
        XCTAssertEqual(v(.running, quiet: 60), .working, "a working session is never stalled")
        XCTAssertEqual(v(.idle, quiet: 25), .closeStalled(25))
        XCTAssertEqual(v(.idle, quiet: 5), .working)
        XCTAssertEqual(v(.running, u: usage("Claude1", five: 93, week: 10)), .handOff("Claude1 at 93% of its 5 h window"))
        XCTAssertEqual(v(.planned, live: false), .starting)
        XCTAssertEqual(v(nil), .starting)
    }

    func test_2977_needsYou_isNeverClosedOrHandedOff() {
        let i = WorkLifecycle.Input(status: .needsYou, live: true, marker: nil, quietMinutes: 120, usage: usage("Claude1", five: 99, week: 99))
        let verdict = WorkLifecycle.verdict(i, policy: policy)
        XCTAssertEqual(verdict, .needsYou)
        XCTAssertFalse(verdict.closesEarly)
        XCTAssertFalse(WorkLifecycle.closesWithoutAsking(verdict, allowed: true))
        XCTAssertTrue(verdict.detail.contains("never answers an agent's permission prompt"))
    }

    func test_2977_closeEarly_asksUnlessTheSettingAllowsIt() {
        XCTAssertFalse(WorkLifecycle.closesWithoutAsking(.closeDone("x"), allowed: false))
        XCTAssertTrue(WorkLifecycle.closesWithoutAsking(.closeDone("x"), allowed: true))
        XCTAssertTrue(WorkLifecycle.closesWithoutAsking(.closeStalled(30), allowed: true))
        XCTAssertFalse(WorkLifecycle.closesWithoutAsking(.handOff("x"), allowed: true))
        XCTAssertTrue(WorkLifecycle.confirm(.closeStalled(30), step: "s2", session: "Fix").message.contains("30 minutes"))
    }

    func test_2977_objective_agentlessFlag_roundTrips_andDefaultsOff() throws {
        var o = Objective(title: "x"); o.agentless = true
        let d = try JSONEncoder().encode(o)
        XCTAssertTrue(try JSONDecoder().decode(Objective.self, from: d).agentless)
        let old = #"{"id":"a","title":"t"}"#
        XCTAssertFalse(try JSONDecoder().decode(Objective.self, from: Data(old.utf8)).agentless)
    }

    // MARK: LAB-2979 evaluation

    func test_2979_eval_comparesOwnerPicksWithThePlanner() {
        var recs: [WorkRecord] = []
        for _ in 0..<6 { recs.append(record("claude", .review, finished: true, tokens: 5000, minutes: 20)) }
        for i in 0..<5 { recs.append(record("codex", .review, finished: i < 3, tokens: 2000, minutes: 8)) }
        recs.append(record("kimi", .research, finished: true))
        let r = WorkEval.run(recs, policy: policy, usable: [.claude, .codex, .kimi])
        XCTAssertEqual(r.total, 12)
        let review = r.rows.first { $0.kind == "review" }!
        XCTAssertEqual(review.planner, "codex")
        XCTAssertEqual(review.agree, 5)
        XCTAssertEqual(review.plannerSide.finishRate, 0.6, accuracy: 0.001)
        XCTAssertEqual(review.verdict, "owner's picks finished more often")
        let research = r.rows.first { $0.kind == "research" }!
        XCTAssertEqual(research.verdict, "same pick")
        let md = WorkEval.markdown(r)
        XCTAssertTrue(md.contains("| review | 11 |"), md)
        XCTAssertFalse(md.contains("/tmp"), "the report carries no paths or asks")
    }

    /// The LAB-2979 report's table from this Mac's own record cache (AgentRecords). Runs only with
    /// ONEROOF_WORKEVAL_OUT=<file>; aggregates only (no asks, repos or ticket keys) so it can go in the public repo.
    func test_2979_report_fromThisMacsRecords() throws {
        guard let out = ProcessInfo.processInfo.environment["ONEROOF_WORKEVAL_OUT"] else { throw XCTSkip("set ONEROOF_WORKEVAL_OUT to write the report table") }
        let records = Array(AgentCollector().loadCache().records.values)
        let usable = Set(AgentAccounts.list().filter { AgentAccounts.signedIn($0) == true }.map(\.agent))
        let r = WorkEval.run(records, policy: RoutingPolicy.load(), usable: usable)
        let rules = AEFolder.routingFile("", "routing.json").map { ($0 as NSString).abbreviatingWithTildeInPath } ?? "built-in"
        try (WorkEval.markdown(r) + "\nRules: \(rules). Usable agents (signed in): \(usable.map(\.rawValue).sorted().joined(separator: ", ")).\n")
            .write(toFile: out, atomically: true, encoding: .utf8)
    }
}

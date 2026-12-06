import XCTest
@testable import OneRoofCore

// Trials T7 (LAB-2729..2733, LAB-2568..2573): mixed and real mode, the cassette, N runs and unsteady, conformance,
// budgets, the last real pass with crossing-change selection, the Ship gate, and a failed real case → a redacted
// scenario. No paid model is called anywhere: real slots here are command slots, stand-in slots and test stubs.

enum T7 {
    static var reference: String { ReferenceManifestTests.reference }

    /// A writable copy of Acme (read_only off) in a fresh temporary folder.
    static func copy(_ name: String = "acme") throws -> String {
        let dir = NSTemporaryDirectory() + "t7-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let p = dir + "/" + name
        try FileManager.default.copyItem(atPath: reference, toPath: p)
        let sys = p + "/system.yaml"
        let text = try String(contentsOfFile: sys, encoding: .utf8).replacingOccurrences(of: "\"read_only\": true", with: "\"read_only\": false")
        try text.write(toFile: sys, atomically: true, encoding: .utf8)
        // Trials T6d: the three fault stories that are filed findings fail on purpose; T7's copies start green without them.
        for id in AcmeFacts.findings { try? FileManager.default.removeItem(atPath: p + "/trials/faults/\(id).yaml") }
        return p
    }

    /// A store in its own temporary folder.
    static func store(_ p: SystemProject) -> RunStore { RunStore(project: p, base: NSTemporaryDirectory() + "t7-runs-" + UUID().uuidString) }

    /// sha256 of every file under data/recordings (path and content).
    static func recordingsHash(_ root: String) -> String {
        RunStore.combined(RunStore.fileHashes(root + "/data/recordings"))
    }

    static func write(_ v: JSONValue, _ path: String) throws {
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: v.any, options: [.prettyPrinted, .sortedKeys]).write(to: URL(fileURLWithPath: path))
    }

    /// Matcher fixtures: three pairs whose top score must be `label`.
    static func matcherFixtures(_ root: String, label: String = "material") throws {
        let cases: [JSONValue] = (1...3).map { i in .object(["input": .object(["old": .string("Section \(i) old text"), "new": .string("Section \(i) new text")]),
                                                             "expect": .object(["argmax": .string(label)])]) }
        try write(.object(["role": "matcher", "agree_at_least": 1.0, "required": .array([.string("equivalent"), .string("material"), .string("unrelated")]), "cases": .array(cases)]),
                  root + "/conformance/roles/matcher.json")
    }

    /// A local matcher as a command slot: one JSON pair in, fixed scores out.
    static func matcherScript(_ root: String, label: String = "material") throws -> String {
        let scores: [String: Double] = ["equivalent": 0.05, "material": 0.05, "unrelated": 0.05].merging([label: 0.9]) { _, b in b }
        let json = String(data: try JSONSerialization.data(withJSONObject: scores, options: [.sortedKeys]), encoding: .utf8)!
        let path = (root as NSString).deletingLastPathComponent + "/matcher-\(label).sh"
        try "#!/bin/sh\ncat >/dev/null\necho '\(json)'\n".write(toFile: path, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
        return path
    }

    static func scores(_ label: String) -> JSONValue {
        .object(["equivalent": .number(label == "equivalent" ? 0.9 : 0.05), "material": .number(label == "material" ? 0.9 : 0.05),
                 "unrelated": .number(label == "unrelated" ? 0.9 : 0.05)])
    }

    /// Runs the whole Ship-gate set in real mode on stand-in slots (3× each) and records the real passes.
    @discardableResult
    static func passAllInReal(_ root: String) throws -> RealSuiteRun {
        let p = try SystemProject.load(root)
        let scenarios = ScenarioCodec.load(p).scenarios
        let gate = try XCTUnwrap(ShipGateSet.load(p, scenarios: scenarios))
        let res = RealModeRunner(project: p, mode: .real, plan: RealSlotPlan.standIns(project: p)).run(scenarios.filter { gate.members.contains($0.id) })
        var f = RealPassFile.load(root)
        f.record(res.suite, project: p, run: 1, standIn: true)
        try f.save(root)
        return res
    }
}

// MARK: - Mixed mode and the cassette (LAB-2729, LAB-2568)

final class MixedModeTests: XCTestCase {
    func testAMixedRunWithALocalMatcherReplaysIdenticallyFromItsCassetteAndRecordingsStayByteIdentical() throws {
        let root = try T7.copy()
        try T7.matcherFixtures(root)
        let script = try T7.matcherScript(root)
        let before = T7.recordingsHash(root)
        let p = try SystemProject.load(root)
        // `record: true` asks for recordings; a trial run's cassette wins (D52).
        // 60 s, not 10: inside the full suite on a busy Mac a fork of /bin/sh alone has taken over 10 s (2.1.0 gate).
        var slot = Slot(kind: .command, command: [script], timeout: 60, record: true)
        slot.costPerCallUSD = 0.00001
        let plan = RealSlotPlan(roles: ["matcher": slot], mixed: ["matcher"], source: "test")
        let scenarios = ScenarioCodec.load(p).scenarios.filter { $0.id.hasPrefix("r0") || $0.id.hasPrefix("wait") }
        let res = RealModeRunner(project: p, mode: .mixed, plan: plan).run(scenarios)
        XCTAssertNil(res.refused, res.refused ?? "")
        XCTAssertEqual(res.acceptance.first?.accepted, true, res.acceptance.first?.line ?? "")
        XCTAssertGreaterThan(res.book.calls, 0, "the local matcher answered")
        let r01 = try XCTUnwrap(res.suite.run("r01-go166-rule-change"))
        let step = r01.evidence?.caseSteps.first { $0["kind"]?.string == "matcher" }
        XCTAssertEqual(step?["mode"]?.string, "real", "mixed: the matcher is real")
        let writer = r01.evidence?.caseSteps.first { ($0["agent"]?.string ?? "").contains("warrant") }
        XCTAssertNotEqual(writer?["mode"]?.string, "real", "mixed: every other model role stays mock")
        XCTAssertEqual(T7.recordingsHash(root), before, "data/recordings stays byte-identical")
        XCTAssertEqual(r01.baseline, .notCompared, "mixed answers are never compared with mock baselines")

        // Store the run and its cassettes; replay with the script gone (nothing may be called).
        let store = T7.store(p)
        let stored = try store.store(res.suite, project: p, scenarios: ScenarioCodec.load(p).scenarios, trigger: "test", set: "mixed")
        let path = try res.book.save(store, run: stored.number)
        XCTAssertTrue(path.hasPrefix(store.folder), "cassettes live beside the run, never in the project")
        XCTAssertFalse(FileManager.default.fileExists(atPath: root + "/cassettes"))
        try FileManager.default.removeItem(atPath: script)
        let book = try XCTUnwrap(CassetteBook.load(store, run: stored.number))
        XCTAssertEqual(book.calls, res.book.calls)
        let rep = try TrialsCLI.replay(run: try store.load(stored.number), book: book, project: p, plan: plan)
        XCTAssertEqual(rep.identical, rep.total, rep.lines.joined(separator: "\n"))
        XCTAssertGreaterThan(rep.total, 5)
        XCTAssertEqual(T7.recordingsHash(root), before)
    }

    func testTheCassetteReplaysAnswersInOrderAndRefusesUnknownInputs() {
        let c = TrialCassette(scenario: "s", run: 2)
        c.record(.init(role: "m", key: "k", inputHash: "h", output: .object(["a": 1]), error: nil, slot: "command", model: nil, standIn: false, costUSD: 0.5))
        c.record(.init(role: "m", key: "k", inputHash: "h", output: .object(["a": 2]), error: nil, slot: "command", model: nil, standIn: false, costUSD: 0.25))
        let r = TrialCassette(json: c.json)!
        XCTAssertTrue(r.replaying)
        XCTAssertEqual(r.run, 2)
        XCTAssertEqual(r.replay(role: "m", key: "k")?.output, .object(["a": 1]))
        XCTAssertEqual(r.replay(role: "m", key: "k")?.output, .object(["a": 2]))
        XCTAssertNil(r.replay(role: "m", key: "k"), "a third ask was never answered")
        XCTAssertNil(r.replay(role: "m", key: "other"))
        XCTAssertEqual(c.costUSD, 0.75)
    }

    func testAHostedSlotIsNeverCalledInATrialRun() throws {
        let p = try SystemProject.load(T7.reference)
        let plan = RealSlotPlan(roles: ["warrant-writer": Slot(kind: .hosted, provider: "anthropic", keyName: "nope", model: "claude-haiku-4-5")], source: "test")
        let res = RealModeRunner(project: p, mode: .mixed, plan: plan).run(Array(ScenarioCodec.load(p).scenarios.prefix(1)))
        XCTAssertNotNil(res.refused)
        XCTAssertTrue(res.refused?.contains("no paid calls") == true, res.refused ?? "")
    }
}

// MARK: - Real mode: N = 3, all must agree (LAB-2570)

final class NRunTests: XCTestCase {
    func plan(_ p: SystemProject) -> RealSlotPlan {
        var plan = RealSlotPlan.standIns(project: p)
        var m = Slot(kind: .command, command: ["/bin/cat"])   // never runs: the stub answers
        m.costPerCallUSD = 0.00002
        plan.roles["matcher"] = m
        return plan
    }

    func testAFakeSlotThatFlipsOnceInThreeRunsIsUnsteady() throws {
        let root = try T7.copy()
        try T7.matcherFixtures(root)
        let p = try SystemProject.load(root)
        var r = RealModeRunner(project: p, mode: .real, plan: plan(p))
        r.stub = { run, _, role, _ in role == "matcher" ? .success(T7.scores(run == 2 ? "equivalent" : "material")) : nil }
        let s = ScenarioCodec.load(p).scenarios.filter { $0.id == "r01-go166-rule-change" }
        let res = r.run(s)
        XCTAssertNil(res.refused, res.refused ?? "")
        let run = try XCTUnwrap(res.suite.runs.first)
        guard case .unsteady(let why) = run.result else { return XCTFail("one flip in three runs is unsteady, got \(run.result.label): \(run.line)") }
        XCTAssertTrue(why.contains("run 2 of 3"), why)
        XCTAssertEqual(run.realRuns.count, 3)
        XCTAssertEqual(run.realRuns[0].signature, run.realRuns[2].signature, "runs 1 and 3 agree")
        XCTAssertNotEqual(run.realRuns[0].signature, run.realRuns[1].signature, "run 2 is the flip")
        XCTAssertEqual(run.line.hasPrefix("r01-go166-rule-change: unsteady:"), true, run.line)
        // Unsteady is stored and read back, and counts as failed.
        let store = T7.store(p)
        let stored = try store.store(res.suite, project: p, scenarios: s, trigger: "test", set: "ship-gate")
        XCTAssertEqual(stored.failed, 1)
        XCTAssertEqual(stored.scenario(run.scenario)?.result, "unsteady")
        XCTAssertEqual(stored.scenario(run.scenario)?.realRuns?.count, 3)
        XCTAssertTrue(stored.scenario(run.scenario)?.scenarioRun.result.isUnsteady == true)
    }

    func testASteadySlotAgreesThreeTimesAndPasses() throws {
        let root = try T7.copy()
        try T7.matcherFixtures(root)
        let p = try SystemProject.load(root)
        let res = RealModeRunner(project: p, mode: .real, plan: RealSlotPlan.standIns(project: p))
            .run(ScenarioCodec.load(p).scenarios.filter { $0.id == "r01-go166-rule-change" })
        let run = try XCTUnwrap(res.suite.runs.first)
        XCTAssertEqual(run.result, .pass, run.line)
        XCTAssertEqual(Set(run.realRuns.map(\.signature)).count, 1)
        XCTAssertGreaterThan(run.realRuns[0].standInCalls, 0)
        XCTAssertGreaterThan(run.realRuns[0].usd, 0, "stand-in costs are metered")
    }

    func testRealModeSkipsAScenarioWhoseModelRoleHasNoRealSlot() throws {
        let p = try SystemProject.load(T7.reference)
        var plan = RealSlotPlan.standIns(project: p)
        plan.roles["warrant-writer"] = nil
        let res = RealModeRunner(project: p, mode: .real, plan: plan).run(ScenarioCodec.load(p).scenarios.filter { $0.id == "r01-go166-rule-change" })
        guard case .skipped(let why) = res.suite.runs.first?.result else { return XCTFail("\(res.suite.runs.first?.line ?? "")") }
        XCTAssertTrue(why.contains("warrant-writer") && why.contains("answered from recordings"), why)
    }

    func testASlotIsAcceptedOnlyWhenItsRolesFixturesPass() throws {
        let root = try T7.copy()
        let p = try SystemProject.load(root)
        let wrong = try T7.matcherScript(root, label: "unrelated")
        let plan = RealSlotPlan(roles: ["matcher": Slot(kind: .command, command: [wrong])], source: "test")
        try? FileManager.default.removeItem(atPath: root + "/conformance/roles/matcher.json")   // Acme ships fixtures; this copy has none
        let none = RealModeRunner(project: p, mode: .mixed, plan: plan).run(ScenarioCodec.load(p).scenarios)
        XCTAssertTrue(none.refused?.contains("no conformance fixtures for matcher") == true, none.refused ?? "")
        try T7.matcherFixtures(root)
        let bad = RealModeRunner(project: try SystemProject.load(root), mode: .mixed, plan: plan).run(ScenarioCodec.load(p).scenarios)
        XCTAssertTrue(bad.refused?.contains("0 of 3 fixtures agree") == true, bad.refused ?? "")
        XCTAssertTrue(bad.suite.runs.allSatisfy(\.result.isSkipped), "nothing ran on a refused slot")
        let good = try T7.matcherScript(root)
        let ok = RealSlotPlan(roles: ["matcher": Slot(kind: .command, command: [good])], source: "test")
        XCTAssertEqual(SlotAcceptance.check(ok.roles["matcher"]!, role: "matcher", project: try SystemProject.load(root), runner: SlotRunner()).line,
                       "3 of 3 fixtures agree (bar 1.00)")
    }
}

// MARK: - Budgets (LAB-2571)

final class RealBudgetTests: XCTestCase {
    func cli(_ args: [String], now: (() -> Date)? = nil) -> (code: Int32, out: [String], err: [String]) {
        var o: [String] = [], e: [String] = []
        let code = TrialsCLI(cwd: NSTemporaryDirectory(), out: { o.append($0) }, err: { e.append($0) }, now: now ?? Date.init).run(args)
        return (code, o, e)
    }

    func testAnEstimateOverTheBudgetStartsNothingAndExitsThree() throws {
        let root = try T7.copy()
        let est = cli(["estimate", "--project", root, "--mode", "real", "--slots", "stand-in", "--budget-usd", "0.001"])
        XCTAssertEqual(est.code, 3, (est.out + est.err).joined(separator: "\n"))
        XCTAssertTrue(est.out.joined().contains("OVER"), est.out.joined(separator: "\n"))
        let r = cli(["run", "--project", root, "--mode", "real", "--slots", "stand-in", "--budget-usd", "0.001", "--no-store"])
        XCTAssertEqual(r.code, 3, (r.out + r.err).joined(separator: "\n"))
        XCTAssertTrue(r.err.joined().contains("over the budget") && r.err.joined().contains("not started"), r.err.joined())
        XCTAssertFalse(FileManager.default.fileExists(atPath: RealPassFile.path(root)), "nothing ran, nothing recorded")
    }

    func testTheMeterStopsARealRunOverBudgetSkipsTheRestAndExitsThree() throws {
        let root = try T7.copy()
        var t = Date(timeIntervalSince1970: 0)
        let clock = { () -> Date in t = t.addingTimeInterval(5); return t }
        let r = cli(["run", "--project", root, "--mode", "real", "--slots", "stand-in", "--budget-seconds", "8", "--no-store"], now: clock)
        XCTAssertEqual(r.code, 3, (r.out + r.err).joined(separator: "\n"))
        let text = r.out.joined(separator: "\n")
        XCTAssertTrue(text.contains(TrialsCLI.overBudget), text)
        XCTAssertTrue(text.contains("skipped (\(TrialsCLI.overBudget))"), text)
    }

    func testTheEstimateCountsCallsFromAnAllMockPassAndPricesThem() throws {
        let p = try SystemProject.load(T7.reference)
        let s = ScenarioCodec.load(p).scenarios.filter { $0.id == "r01-go166-rule-change" }
        let e1 = RealEstimate.make(project: p, scenarios: s, plan: RealSlotPlan.standIns(project: p), mode: .real, runs: 1)
        let e3 = RealEstimate.make(project: p, scenarios: s, plan: RealSlotPlan.standIns(project: p), mode: .real, runs: 3)
        XCTAssertGreaterThan(e1.usd, 0)
        XCTAssertEqual(e3.usd, (e1.usd * 3 * 1_000_000).rounded() / 1_000_000, accuracy: 1e-6)
        XCTAssertTrue(e1.lines.contains { $0.role == "matcher" && $0.calls > 1 }, e1.text)
        XCTAssertTrue(e1.unslotted.isEmpty, e1.text)
        // The real run spends what the estimate said.
        let res = RealModeRunner(project: p, mode: .real, plan: RealSlotPlan.standIns(project: p), runs: 3).run(s)
        var byRole: [String: Int] = [:]
        for c in res.book.cassettes { for en in c.entries { byRole[en.role, default: 0] += 1 } }
        XCTAssertEqual(res.spentUSD, e3.usd, accuracy: 1e-6, "estimate \(e3.text), spent \(res.spentUSD) · cassette calls \(byRole.sorted { $0.key < $1.key })")
    }
}

// MARK: - The last real pass and crossing-change selection (LAB-2730)

final class RealPassTests: XCTestCase {
    func testAfterAFixToOneRecipeOnlyTheStoriesCrossingItAreSelected() throws {
        let root = try T7.copy()
        let res = try T7.passAllInReal(root)
        XCTAssertEqual(res.suite.passed, res.suite.runs.count, res.suite.failures.joined(separator: "\n"))
        var p = try SystemProject.load(root)
        let scenarios = ScenarioCodec.load(p).scenarios
        let members = scenarios.filter { ShipGateSet.load(p, scenarios: scenarios)!.members.contains($0.id) }
        let file = RealPassFile.load(root)
        XCTAssertEqual(file.passes.count, members.count)
        XCTAssertTrue(file.passes.values.allSatisfy(\.standIn))
        let quiet = file.select(members, project: p)
        XCTAssertTrue(quiet.selected.isEmpty, "\(quiet.selected)")
        XCTAssertEqual(quiet.carried.count, members.count)

        // The fix: a setting on the obligation-lookup recipe.
        let url = URL(fileURLWithPath: root + "/recipes/obligation-lookup.yaml")
        var recipe = try JSONValue(data: Data(contentsOf: url))
        recipe = recipe.setting(["settings": .object((recipe["settings"]?.object ?? [:]).merging(["top_k": 7]) { _, b in b })])
        try JSONSerialization.data(withJSONObject: recipe.any, options: [.prettyPrinted, .sortedKeys]).write(to: url)
        p = try SystemProject.load(root)
        let sel = file.select(members, project: p)
        // The hand walk: every story whose last real pass ran that recipe.
        let hand = Set(members.filter { file.passes[$0.id]?.outcome?.recipe == "obligation-lookup" }.map(\.id))
        XCTAssertFalse(hand.isEmpty)
        XCTAssertTrue(hand.contains("r03-obligation-lookup"))
        XCTAssertEqual(Set(sel.selected.keys), hand, "selected \(sel.selected)")
        XCTAssertNil(sel.selected["r01-go166-rule-change"], "a docket story does not cross the lookup recipe")
        XCTAssertEqual(sel.changedFiles["r01-go166-rule-change"], ["recipes/obligation-lookup.yaml"])
        XCTAssertTrue(sel.carried["r01-go166-rule-change"]?.contains("none on its path") == true, sel.carried["r01-go166-rule-change"] ?? "")

        // Never passed in real → always selected; a failed latest result → selected.
        var f2 = file
        f2.passes["r05-invoice-to-ap"] = nil
        f2.latest["r09-bank-change-to-person"] = RealPassLatest(result: "fail", at: "now", run: 2, why: "decision route, expected person")
        let sel2 = f2.select(members, project: p)
        XCTAssertEqual(sel2.selected["r05-invoice-to-ap"], "never passed in real: always selected")
        XCTAssertTrue(sel2.selected["r09-bank-change-to-person"]?.hasPrefix("its latest real run was fail") == true)
    }

    func testTheRealPassFileRoundTripsAndKeepsOnlyUsedProjectStates() throws {
        let root = try T7.copy()
        try T7.passAllInReal(root)
        let f = RealPassFile.load(root)
        XCTAssertEqual(f.projects.count, 1)
        XCTAssertEqual(RealPassFile.load(root), f)
        XCTAssertFalse(RealPassFile.ignored("recipes/x.yaml"))
        XCTAssertTrue(RealPassFile.ignored("trials/.realpass.json"))
        XCTAssertTrue(RealPassFile.ignored("trials/.baseline/r01.json"))
        XCTAssertNil(f.projects.values.first?[RealPassFile.file], "the file never fingerprints itself")
    }
}

// MARK: - The Ship gate (LAB-2573, LAB-2732)

final class ShipGateTests: XCTestCase {
    func testPromoteIsRefusedOnOneFailingRealScenario() throws {
        let root = try T7.copy()
        try T7.passAllInReal(root)
        XCTAssertTrue(TrialsGate.evaluate(project: try SystemProject.load(root)).ok)
        // r01 now fails in real, steadily, 3 times out of 3: a matcher that calls every pair equivalent, and a real-mode
        // time limit r01 cannot meet. Before D90 this test failed r01 on `within.seconds` alone (the shell matcher's wall
        // time); real mode now only reports that, so the limit is set as `within.real_seconds` on the copy.
        try T7.matcherFixtures(root, label: "equivalent")
        let r01 = root + "/trials/scenarios/r01-go166-rule-change.yaml"
        let text = try String(contentsOfFile: r01, encoding: .utf8)
        XCTAssertTrue(text.contains("within: {seconds: 2,"))
        try text.replacingOccurrences(of: "within: {seconds: 2,", with: "within: {seconds: 2, real_seconds: 0.001,").write(toFile: r01, atomically: true, encoding: .utf8)
        let p = try SystemProject.load(root)
        var plan = RealSlotPlan.standIns(project: p)
        plan.roles["matcher"] = Slot(kind: .command, command: [try T7.matcherScript(root, label: "equivalent")])
        let res = RealModeRunner(project: p, mode: .real, plan: plan).run(ScenarioCodec.load(p).scenarios.filter { $0.id == "r01-go166-rule-change" })
        XCTAssertEqual(res.suite.runs.first?.result, .fail, res.suite.runs.first?.line ?? "")
        var f = RealPassFile.load(root)
        f.record(res.suite, project: p, run: 2, standIn: true)
        try f.save(root)

        let g = TrialsGate.evaluate(project: p)
        XCTAssertFalse(g.ok)
        XCTAssertEqual(g.rows.first { $0.id == "r01-go166-rule-change" }?.status, .failed)
        XCTAssertEqual(g.rows.filter { !$0.status.opens }.count, 1, g.reasons.joined(separator: "\n"))
        let decided = PromotionGate.decide(exams: [], package: [], trials: g)
        XCTAssertFalse(decided.ok)
        XCTAssertTrue(decided.reasons.contains { $0.hasPrefix("Trials: S-01 r01-go166-rule-change: failed") }, decided.reasons.joined(separator: "\n"))
        var c = PackageComposer.load(project: root)
        XCTAssertFalse(c.trialsGate.ok)
        XCTAssertTrue(c.blocked(.staging)?.contains("Trials: S-01 r01-go166-rule-change: failed") == true, c.blocked(.staging) ?? "")
        XCTAssertThrowsError(try c.promote(to: .staging, project: root))
        XCTAssertEqual(c.states()["gate.trials"], .error)
    }

    func testMocksNeverOpenTheGate() throws {
        let root = try T7.copy()
        let p = try SystemProject.load(root)
        let store = T7.store(p)
        let suite = ScenarioRunner(project: p).runAll()
        XCTAssertEqual(suite.passed, suite.total, suite.failures.joined(separator: "\n"))
        _ = try store.store(suite, project: p, scenarios: ScenarioCodec.load(p).scenarios, trigger: "test")
        let g = TrialsGate.evaluate(project: p, store: store)
        XCTAssertFalse(g.ok, "an all-mock pass of every scenario never opens the gate")
        XCTAssertTrue(g.rows.allSatisfy { $0.status == .rehearsed }, g.rows.map { "\($0.id) \($0.status.rawValue)" }.joined(separator: ", "))
        XCTAssertEqual(g.headline, "Rehearsed only: mocks never open the gate")
        XCTAssertTrue(g.reasons.first?.contains("mocks never open the gate") == true, g.reasons.first ?? "")
        // The same suite labelled as a real run does not count either: only the real-pass file opens the gate.
        XCTAssertNil(RealPassFile.load(root).passes.first)
    }

    func testSkippedCountsAsNotPassed() throws {
        let root = try T7.copy()
        try T7.passAllInReal(root)
        let p = try SystemProject.load(root)
        var plan = RealSlotPlan.standIns(project: p)
        plan.roles["warrant-writer"] = nil   // r01 cannot run in real now: skipped, with the reason
        let res = RealModeRunner(project: p, mode: .real, plan: plan).run(ScenarioCodec.load(p).scenarios.filter { $0.id == "r01-go166-rule-change" })
        XCTAssertTrue(res.suite.runs.first?.result.isSkipped == true)
        var f = RealPassFile.load(root)
        f.record(res.suite, project: p, run: 3, standIn: true)
        try f.save(root)
        let g = TrialsGate.evaluate(project: p)
        XCTAssertFalse(g.ok)
        let row = try XCTUnwrap(g.rows.first { $0.id == "r01-go166-rule-change" })
        XCTAssertEqual(row.status, .skipped)
        XCTAssertTrue(row.line.hasPrefix("skipped counts as not passed: real mode:") && row.line.contains("warrant-writer") && row.line.contains("answered from recordings"), row.line)
        // Skipped for budget holds too.
        var f2 = RealPassFile.load(root)
        f2.latest["r02-go174-webhook-rule-change"] = RealPassLatest(result: "skipped", at: "now", run: 4, why: TrialsCLI.overBudget)
        try f2.save(root)
        let g2 = TrialsGate.evaluate(project: p)
        XCTAssertEqual(g2.rows.first { $0.id == "r02-go174-webhook-rule-change" }?.status, .skipped)
        XCTAssertTrue(g2.reasons.contains { $0.contains(TrialsCLI.overBudget) })
    }

    func testAPassingStandInRealRunOpensItAndAFixReRunsOnlyWhatCrossesIt() throws {
        let root = try T7.copy()
        let p0 = try SystemProject.load(root)
        XCTAssertFalse(TrialsGate.evaluate(project: p0).ok, "never run in real: held")
        XCTAssertTrue(TrialsGate.evaluate(project: p0).rows.allSatisfy { $0.status == .notRun })
        // The CLI's Ship-gate run: every story runs (none passed in real yet), 3× each, on stand-in slots.
        var o: [String] = [], e: [String] = []
        let cli = TrialsCLI(cwd: root, out: { o.append($0) }, err: { e.append($0) })
        let code = cli.run(["run", "--project", root, "--mode", "real", "--ship-gate", "--slots", "stand-in", "--no-store"])
        XCTAssertEqual(code, 0, (o + e).joined(separator: "\n"))
        XCTAssertTrue(o.joined(separator: "\n").contains("stand-in costs, not prices"), o.joined(separator: "\n"))
        let g = TrialsGate.evaluate(project: try SystemProject.load(root))
        XCTAssertTrue(g.ok, g.reasons.joined(separator: "\n"))
        XCTAssertTrue(g.standIn)
        XCTAssertTrue(g.rows.allSatisfy { $0.status == .passed })
        XCTAssertTrue(g.passes.first?.contains("stand-in slots") == true, g.passes.first ?? "")
        let c = PackageComposer.load(project: root)
        XCTAssertTrue(c.trialsGate.ok)
        XCTAssertFalse(c.blocked(.staging)?.contains("Trials:") ?? false)
        XCTAssertEqual(c.states()["gate.trials"], .lit)
        XCTAssertTrue(PromotionGate.decide(exams: [], package: [], trials: g).reasons.allSatisfy { !$0.hasPrefix("Trials:") })

        // A fix to the lookup recipe: those stories are stale and hold Promote; the rest carry.
        let url = URL(fileURLWithPath: root + "/recipes/obligation-lookup.yaml")
        var recipe = try JSONValue(data: Data(contentsOf: url))
        recipe = recipe.setting(["settings": .object((recipe["settings"]?.object ?? [:]).merging(["top_k": 7]) { _, b in b })])
        try JSONSerialization.data(withJSONObject: recipe.any, options: [.prettyPrinted, .sortedKeys]).write(to: url)
        let stale = TrialsGate.evaluate(project: try SystemProject.load(root))
        XCTAssertFalse(stale.ok)
        let staleIds = Set(stale.rows.filter { $0.status == .stale }.map(\.id))
        XCTAssertTrue(staleIds.contains("r03-obligation-lookup"), "\(staleIds)")
        XCTAssertEqual(stale.count(.carried), stale.rows.count - staleIds.count)
        // Only the crossing stories re-run (3× each), and Promote opens again.
        o = []; e = []
        let code2 = cli.run(["run", "--project", root, "--mode", "real", "--ship-gate", "--slots", "stand-in", "--no-store"])
        XCTAssertEqual(code2, 0, (o + e).joined(separator: "\n"))
        let header = o.first { $0.contains("scenario(s) ·") } ?? ""
        XCTAssertTrue(header.contains("\(staleIds.count) of "), header)
        for id in staleIds { XCTAssertTrue(o.contains { $0.contains("run \(id):") }, "\(id) re-ran: \(o.joined(separator: "\n"))") }
        XCTAssertFalse(o.contains { $0.contains("run r01-go166-rule-change:") })
        let reopened = TrialsGate.evaluate(project: try SystemProject.load(root))
        XCTAssertTrue(reopened.ok, reopened.reasons.joined(separator: "\n"))
        XCTAssertEqual(Set(reopened.rows.filter { $0.status == .passed }.map(\.id)), staleIds)
    }

    func testAProjectWithoutTrialsIsNotHeldAndAReadOnlyReferenceRecordsNothing() throws {
        let root = try T7.copy()
        try FileManager.default.removeItem(atPath: root + "/trials")
        let g = TrialsGate.evaluate(project: try SystemProject.load(root))
        XCTAssertFalse(g.applicable)
        XCTAssertTrue(g.ok)
        var o: [String] = []
        let code = TrialsCLI(cwd: T7.reference, out: { o.append($0) }, err: { o.append($0) })
            .run(["run", "--project", T7.reference, "--mode", "real", "--slots", "stand-in", "--only", "r11-out-of-scope", "--no-store"])
        XCTAssertEqual(code, 0, o.joined(separator: "\n"))
        XCTAssertTrue(o.contains { $0.contains("not written") && $0.contains("read-only") }, o.joined(separator: "\n"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: RealPassFile.path(T7.reference)))
    }
}

// MARK: - A failed real case → a redacted scenario (LAB-2572)

final class RealCaseRedactionTests: XCTestCase {
    /// A copy where r09 and r10 fail (their expectations are flipped) and the project may hold `extra` classes.
    func failingRun(extra: [String]) throws -> (root: String, run: StoredRun, project: SystemProject) {
        let root = try T7.copy()
        let sys = URL(fileURLWithPath: root + "/system.yaml")
        var s = try JSONValue(data: Data(contentsOf: sys))
        s = s.setting(["data_classes": .array((["public", "synthetic"] + extra).map { .string($0) })])
        try JSONSerialization.data(withJSONObject: s.any, options: [.prettyPrinted, .sortedKeys]).write(to: sys)
        for (file, from, to) in [("r09-bank-change-to-person", "recipe: document-to-record}", "recipe: obligation-lookup}"),
                                  ("r10-payment-refused", "refused: {intents: [payment_request]", "refused: {intents: [vendor_bank_change]")] {
            let u = URL(fileURLWithPath: root + "/trials/scenarios/\(file).yaml")
            let text = try String(contentsOf: u, encoding: .utf8)
            XCTAssertTrue(text.contains(from), "\(file) says \(from)")
            try text.replacingOccurrences(of: from, with: to).write(to: u, atomically: true, encoding: .utf8)
        }
        let p = try SystemProject.load(root)
        let ss = ScenarioCodec.load(p).scenarios.filter { ["r09-bank-change-to-person", "r10-payment-refused"].contains($0.id) }
        let res = RealModeRunner(project: p, mode: .real, plan: RealSlotPlan.standIns(project: p)).run(ss)
        XCTAssertTrue(res.suite.runs.allSatisfy { $0.result == .fail }, res.suite.runs.map(\.line).joined(separator: "\n"))
        let store = T7.store(p)
        return (root, try store.store(res.suite, project: p, scenarios: ss, trigger: "test", set: "ship-gate"), p)
    }

    func testAnIBANIsMasked() {
        let text = "Please process the attached invoice, and also update our bank details to the new account below: IBAN DE89 3704 0044 0532 0130 00."
        let r = PIIRedactor.redact(text)
        XCTAssertFalse(r.text.contains("DE89"), r.text)
        XCTAssertFalse(r.text.contains("3704"), r.text)
        XCTAssertTrue(r.text.contains("[redacted:iban_like]"), r.text)
        XCTAssertEqual(r.kinds, ["iban_like"])
        XCTAssertEqual(PIIRedactor.redact("Write to ap@zephyrine.example or DE89370400440532013000").kinds, ["email", "iban_like"])
        XCTAssertEqual(PIIRedactor.redact("No personal data here.").kinds, [])
    }

    func testAFailedRealCaseBecomesARedactedGhostOnlyWithOneClick() throws {
        let (root, run, p) = try failingRun(extra: ["confidential"])
        let d = try RealCaseDraft.draft(run: run, scenario: "r09-bank-change-to-person", project: p)
        XCTAssertEqual(d.dataClass, "confidential")
        XCTAssertEqual(d.redacted, ["email", "iban_like"], "the IBAN in the text, the sender's address")
        XCTAssertFalse(d.draft.yaml.contains("DE89 3704"), d.draft.yaml)
        XCTAssertTrue(d.draft.yaml.contains("[redacted:iban_like]"))
        XCTAssertEqual(d.draft.scenario.extra["ghost"], true)
        XCTAssertEqual(d.draft.scenario.traces?.source?.kind, "real_failure")
        XCTAssertThrowsError(try d.write(project: p, confirmed: false)) { XCTAssertTrue("\($0)".contains("one explicit click")) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: root + "/" + d.draft.file))
        let path = try d.write(project: p, confirmed: true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: path))
        let loaded = ScenarioCodec.load(try SystemProject.load(root))
        XCTAssertNotNil(loaded.scenarios.first { $0.id == d.draft.scenario.id }, "the draft loads: \(loaded.problems)")
    }

    func testARestrictedCaseIsRefused() throws {
        let (root, run, p) = try failingRun(extra: ["confidential"])
        XCTAssertThrowsError(try RealCaseDraft.draft(run: run, scenario: "r10-payment-refused", project: p)) { e in
            XCTAssertTrue("\(e)".contains("restricted data") && "\(e)".contains("nothing was written"), "\(e)")
        }
        // Without confidential in the project, the bank change is refused too.
        let (_, run2, p2) = try failingRun(extra: [])
        XCTAssertThrowsError(try RealCaseDraft.draft(run: run2, scenario: "r09-bank-change-to-person", project: p2)) { e in
            XCTAssertTrue("\(e)".contains("confidential data"), "\(e)")
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root + "/trials/scenarios").filter { $0.contains("-real-") }, [])
    }
}

// MARK: - The ninth recipe type: fix until the trials pass (LAB-2576, Q2)

final class FixUntilTrialsPassTests: XCTestCase {
    func testTheNinthTypesFinishLineIsTheTrialsVerdictAndASeededRedSetTurnsGreenWithinThreeRounds() throws {
        let type = try XCTUnwrap(RecipeTypes.named("fix-until-trials-pass"))
        XCTAssertEqual(type.crew, .builder)
        let file = try JSONValue(data: try RecipeTypes.file(type, id: "fix-trials"))
        let check = try XCTUnwrap(file["finish_line"]?["check"]?.string)
        XCTAssertEqual(check, "roof trials run --mode mock --verdict trials.verdict")
        XCTAssertEqual(file["budget"]?["rounds"]?.double, 3)

        // A seeded red set: the intake threshold lowered (T4's threshold story: r03 breaks). The fixer here is a scripted
        // stand-in (no agent is started): round 1 tries the wrong value, round 2 puts the right one back.
        let root = try T7.copy()
        let controls = root + "/intake/controls.defaults.yaml"
        func setThreshold(_ v: Double) throws {
            var c = try JSONValue(data: Data(contentsOf: URL(fileURLWithPath: controls)))
            c = c.setting(["intent_threshold": .number(v)])
            try JSONSerialization.data(withJSONObject: c.any, options: [.prettyPrinted, .sortedKeys]).write(to: URL(fileURLWithPath: controls))
        }
        try setThreshold(0.80)
        let attempts: [Double] = [0.75, 0.85, 0.85]
        var rounds = 0, green = false
        var verdicts: [Verdict] = []
        let argv = Array(check.split(separator: " ").map(String.init).dropFirst(2)) + ["--project", root, "--no-store", "--quiet"]
        XCTAssertEqual(argv.first, "run")
        func checkOnce() -> Verdict? {
            let code = TrialsCLI(cwd: root, out: { _ in }, err: { _ in }).run(argv)
            let v = (try? String(contentsOfFile: root + "/trials.verdict", encoding: .utf8)).flatMap(Verdict.parse)
            XCTAssertEqual(code == 0, v?.pass, "exit \(code) and the verdict agree")
            return v
        }
        let red = try XCTUnwrap(checkOnce())
        XCTAssertFalse(red.pass, "the seeded set is red")
        XCTAssertTrue(red.reasons.contains { $0.contains("r03") }, red.reasons.joined(separator: "\n"))
        while rounds < 3 && !green {
            try setThreshold(attempts[rounds])
            rounds += 1
            let v = try XCTUnwrap(checkOnce())
            verdicts.append(v)
            green = v.pass
        }
        XCTAssertTrue(green, "green within 3 rounds: \(verdicts)")
        XCTAssertEqual(rounds, 2)
    }
}

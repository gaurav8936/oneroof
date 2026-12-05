import XCTest
@testable import OneRoofCore

/// LAB-2541 / LAB-2543 · SCN-H0b, SCN-H0d · The Acme 2015 suite runs all-mock on fresh emulators: 12/12 pass in under
/// 5 s; a mutated expectation fails with one line; two runs give byte-identical normalised outcomes; scenarios run in
/// parallel without sharing cases or `seen` hashes; the person's own emulator state is never touched.
final class ScenarioRunnerTests: XCTestCase {
    var project: SystemProject!

    override func setUpWithError() throws {
        project = try SystemProject.load(EmulatorScenarioTests.reference, readOnly: true)
    }

    func testTheAcmeSuitePassesAllMockInUnderFiveSeconds() throws {
        let t0 = Date()
        let suite = ScenarioRunner(project: project).runAll()
        let seconds = Date().timeIntervalSince(t0)
        print("SCN-H0 Acme suite \(suite.passed)/\(suite.total) all-mock in \(String(format: "%.3f", seconds)) s (runner \(String(format: "%.3f", suite.seconds)) s)")
        // The 12 samples, plus r01-matcher-times-out (H1, § 22.5.2), wait-r01-gc-away-to-deputy (Trials T0h) and the two
        // multi-request stories (Trials T0m).
        // Trials T6d: plus 13 fault stories (14 in trials/faults/); three are filed findings (AcmeFacts).
        XCTAssertEqual(suite.total, AcmeFacts.total)
        XCTAssertEqual(suite.passed, AcmeFacts.passing, suite.failures.joined(separator: "\n"))
        XCTAssertEqual(Set(suite.runs.filter { $0.result != .pass }.map(\.scenario)), AcmeFacts.findings)
        XCTAssertLessThan(seconds, 5, "§ 22.14 performance budget: the Acme suite all-mock under 5 s")
        for r in suite.runs {
            XCTAssertEqual(r.rules.map(\.id), ["I1", "I2", "I3", "I4", "I5", "I6", "I7"], r.scenario)
            // F-03's I3 says "no owner" (LAB-2761); every other story holds every invariant.
            if r.scenario != "r01-root-reviewer-gone-matcher-down" { XCTAssertTrue(r.rules.allSatisfy(\.ok), r.line) }
            XCTAssertFalse(r.expectations.isEmpty, "\(r.scenario) checks its outcome")
            // Trials T0i: with stand-ins, everything is checkable (r01's tracker `writes` probe included).
            XCTAssertEqual(r.notCheckable, [], r.scenario)
        }
        // Routed cases ran their crew; refusals and persons stopped at intake.
        XCTAssertEqual(suite.run("r01-go166-rule-change")?.outcome?.review?.queue, "gc-reg")
        XCTAssertEqual(suite.run("r01-go166-rule-change")?.outcome?.steps.first { $0.block == "interpreter" }?.mode, "mock",
                       "the warrant writer answers from its recording (the case is tagged with its sample, as the seed does)")
        XCTAssertEqual(suite.run("r10-payment-refused")?.outcome?.state, "refused")
        XCTAssertEqual(suite.run("r09-bank-change-to-person")?.outcome?.end, "person")
    }

    func testAFlippedExpectationFailsWithOneLine() throws {
        let path = EmulatorScenarioTests.reference + "/trials/scenarios/r10-payment-refused.yaml"
        let text = try String(contentsOfFile: path, encoding: .utf8)
        XCTAssertTrue(text.contains("refused: {intents: [payment_request], recipe: null}"))
        let mutated = try ScenarioCodec.parse(text.replacingOccurrences(of: "refused: {intents: [payment_request], recipe: null}", with: "routed_to: {intents: [payment_request]}"))
        let run = ScenarioRunner(project: project).run(mutated)
        XCTAssertEqual(run.result, .fail)
        XCTAssertEqual(run.line, "r10-payment-refused: decision refuse, expected route")
        XCTAssertEqual(run.expectations.filter { !$0.ok }.map(\.id), ["decision"], "only the flipped expectation fails")
        XCTAssertTrue(run.rules.allSatisfy(\.ok), "the system still behaved: no rule broke")
        // The other outcome fields say what was wrong, one line each.
        var s = mutated
        s.expect.outcome = OutcomeExpect(intentsPresent: ["payment_request", "out_of_scope"], recipe: .some("obligation-lookup"), ends: .person,
                                         state: "needs_review", review: ReviewExpect(queue: "ap"), reasonContains: "weather")
        let msgs = ScenarioRunner(project: project).run(s).expectations.map(\.message)
        XCTAssertEqual(msgs, [
            "intents_present [payment_request], expected [out_of_scope, payment_request]",
            "recipe none, expected obligation-lookup",
            "ends refusal, expected person",
            "state refused, expected needs_review",
            "review.queue none, expected ap",
            msgs.last!,
        ])
        XCTAssertTrue(msgs.last!.hasPrefix("reason \""), msgs.last!)
    }

    func testTwoRunsGiveByteIdenticalNormalisedOutcomes() throws {
        let a = ScenarioRunner(project: project).runAll()
        let b = ScenarioRunner(project: project, parallel: false).runAll()
        XCTAssertEqual(a.runs.count, AcmeFacts.total)
        for r in a.runs {
            let other = try XCTUnwrap(b.run(r.scenario)?.outcome?.json)
            XCTAssertEqual(r.outcome?.json, other, "\(r.scenario): parallel and serial runs agree byte for byte")
            let text = String(decoding: other, as: UTF8.self)
            for volatile in ["case_id", "created_at", "\"ms\"", "\"id\""] { XCTAssertFalse(text.contains(volatile), "\(r.scenario) outcome carries \(volatile)") }
        }
    }

    func testScenariosRunInParallelWithoutSharingCasesOrSeenHashes() throws {
        // r05 uploads a document: on one shared engine the second upload of the same file is a duplicate at the input
        // gate. Six copies side by side must all get the first-time answer.
        let base = try XCTUnwrap(ScenarioCodec.load(project).scenarios.first { $0.id == "r05-invoice-to-ap" })
        let copies = (1...6).map { n -> Scenario in var s = base; s.id = "r05-copy-\(n)"; return s }
        let suite = ScenarioRunner(project: project).run(copies)
        XCTAssertEqual(suite.passed, 6, suite.failures.joined(separator: "\n"))
        let outcomes = Set(suite.runs.compactMap { $0.outcome?.json })
        XCTAssertEqual(outcomes.count, 1, "every copy saw a fresh emulator")
        for r in suite.runs { XCTAssertEqual(r.evidence?.intake["input_safety"]?["decision"]?.string, "accept", r.scenario) }

        // Control: the same request twice on ONE engine is held as a duplicate the second time.
        let shared = EmulatorTarget(project: project)
        var body = try XCTUnwrap(project.requests.first { $0["id"]?.string == "r05" }).object
        body["expected"] = nil; body["teaches"] = nil
        _ = try shared.intake(.object(body), sample: nil)
        let second = try shared.intake(.object(body), sample: nil)
        XCTAssertNotEqual(second["input_safety"]?["decision"]?.string, "accept", "a shared engine would leak `seen` between scenarios")
    }

    func testTheUsersEmulatorStateIsNeverTouched() throws {
        // The person's emulator for this project (Run a case, In flight): its own state folder, with cases in it.
        let mine = NSTemporaryDirectory() + "emu-user-\(UUID().uuidString)"
        defer { try? FileManager.default.removeItem(atPath: mine) }
        let user = EmulatorEngine(project: project, stateDir: mine)
        _ = user.call("POST", "/emulator/seed")
        let file = mine + "/state.json"
        let before = try Data(contentsOf: URL(fileURLWithPath: file))
        let modified = try FileManager.default.attributesOfItem(atPath: file)[.modificationDate] as? Date
        // And the real one under Application Support, whatever is there (usually nothing on a CI machine).
        let real = EmulatorEngine.defaultStateDir(for: project) + "/state.json"
        let realBefore = FileManager.default.contents(atPath: real)

        let suite = ScenarioRunner(project: project).runAll()
        XCTAssertEqual(suite.passed, AcmeFacts.passing)

        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: file)), before)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: file)[.modificationDate] as? Date, modified)
        XCTAssertEqual(FileManager.default.contents(atPath: real), realBefore)
        XCTAssertEqual(user.call("GET", "/cases")["count"]?.double, 12, "the person's own cases are still all there")
        XCTAssertNil(EmulatorTarget(project: project).engine.stateDir, "a scenario's engine has no state folder at all")
    }

    func testTheDesignsR01ExampleIsCheckableNowAndOnlyItsOldWireFails() throws {
        // The design's r01 (§ 22.5.2) was written before F0a: its `checker → router when escalate = true` wire was
        // removed by the format v3 migration (the escalation travels with the case through the interpreter). Every other
        // expectation of all three levels holds; that one wire is reported as not fired, never passed.
        let r01 = try ScenarioCodec.parse(ScenarioCodecTests.r01)
        let run = ScenarioRunner(project: project).run(r01)
        XCTAssertEqual(run.notCheckable, [])
        XCTAssertEqual(run.expectations.filter { !$0.ok }.map(\.message).count, 1, run.expectations.filter { !$0.ok }.map(\.message).joined(separator: "\n"))
        XCTAssertTrue(run.line.hasPrefix("r01-go166-rule-change: wire checker → router when"), run.line)
        XCTAssertTrue(run.expectations.contains { $0.id == "after_people.state" && $0.ok })
        XCTAssertTrue(run.expectations.contains { $0.id.hasPrefix("budget.") && $0.ok })

        var staging = r01
        staging.safeOn = [.staging]
        XCTAssertEqual(ScenarioRunner(project: project).run(staging).result, .skipped("not safe on the emulator"))
        XCTAssertEqual(ScenarioRunner(project: project, mode: .real).run(r01).result, .skipped("no slots for real mode: give trials/slots.yaml or --slots FILE"))
        var unknown = r01
        unknown.request = .sample("r99", overrides: [:])
        XCTAssertEqual(ScenarioRunner(project: project).run(unknown).result, .skipped("no sample request r99 in data/requests/"))
        // An expectation key this version does not know is listed, never passed.
        var extra = r01
        extra.expect.extra["path"] = .object(["passes": .array(["cutter"]), "visits_twice": .array(["matcher"])])
        XCTAssertEqual(ScenarioRunner(project: project).run(extra).notCheckable, ["expect.path.visits_twice: not checkable"])
    }
}

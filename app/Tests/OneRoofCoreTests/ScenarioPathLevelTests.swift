import XCTest
@testable import OneRoofCore

/// LAB-2546 / LAB-2547 · SCN-H1c, SCN-H1d · r01 passes all three levels (outcome, path, budget) with its scripted
/// person; every kind of path, budget and people assertion has a test where it fails, with its one line; the cast
/// answers for the reviewer a case waits with, and a person the register does not know is a problem.
final class ScenarioPathLevelTests: XCTestCase {
    var project: SystemProject!
    var r01: Scenario!

    override func setUpWithError() throws {
        project = try SystemProject.load(EmulatorScenarioTests.reference, readOnly: true)
        r01 = try XCTUnwrap(ScenarioCodec.load(project).scenarios.first { $0.id == "r01-go166-rule-change" })
    }

    func run(_ s: Scenario) -> ScenarioRun { ScenarioRunner(project: project).run(s) }

    /// r01 with one expectation replaced; returns the failed findings' messages.
    func failing(path: [String: JSONValue]? = nil, budget: [String: JSONValue]? = nil, people: JSONValue? = nil, faults: JSONValue? = nil,
                 afterPeople: JSONValue? = nil) -> [String] {
        var s = r01!
        if let path { s.expect.extra["path"] = .object(path) }
        if let budget { s.expect.extra["budget"] = .object(budget) }
        if let people { s.extra["people"] = people }
        if let faults { s.extra["faults"] = faults }
        if let afterPeople { s.expect.outcome?.extra["after_people"] = afterPeople }
        let r = run(s)
        return r.expectations.filter { !$0.ok }.map(\.message) + r.rules.filter { !$0.ok }.map { "\($0.id) \($0.message)" }
    }

    func testR01PassesAllThreeLevels() throws {
        let r = run(r01)
        XCTAssertEqual(r.result, .pass, r.line)
        let ids = Set(r.expectations.map(\.id))
        for level in ["decision", "review.queue", "after_people.state", "path.passes", "path.wires", "path.avoids", "path.steps", "path.rounds_max",
                      "budget.usd_max", "budget.seconds_max", "budget.model_steps_max", "budget.hosted_calls"] {
            XCTAssertTrue(ids.contains(level), "r01 checks \(level)")
        }
        XCTAssertEqual(r.expectations.filter { $0.id == "path.wires" }.count, 4)
        XCTAssertEqual(r.outcome?.afterPeople?.answers, ["review: rev-acme-gc-reg approve"])
        XCTAssertEqual(r.outcome?.afterPeople?.state, "approved")
        XCTAssertEqual(r.outcome?.state, "needs_review", "the outcome's state is before the people answer")
        XCTAssertEqual(r.outcome?.wires?.suffix(2), ["review.on_approve", "tracker_task>finish"], "Trials T0j: then the tracker write's own wire")
        XCTAssertEqual(r.outcome?.rounds, 1)
        XCTAssertEqual(r.rules.map(\.id), ["I1", "I2", "I3", "I4", "I5", "I6", "I7"])
    }

    // MARK: Path: each assertion fails

    func testPassesFailsOutOfOrderOrMissing() {
        XCTAssertEqual(failing(path: ["passes": .array(["checker", "matcher"])]).first,
                       "path does not pass matcher in order (it went schema → input gate → intent scoring → allowed? → decision → cutter → shortlist → matcher → guard → mapper → checker → interpreter → router)")
        XCTAssertEqual(failing(path: ["passes": .array(["framer"])]).first?.hasPrefix("path does not pass framer in order"), true)
    }

    func testWiresFailWhenAWireDidNotFireOrFiredOnAnotherCondition() {
        let notFired = failing(path: ["wires": .array([.object(["from": "matcher", "to": "review"])])])
        XCTAssertEqual(notFired.count, 1)
        XCTAssertTrue(notFired[0].hasPrefix("wire matcher → review did not fire (fired: cutter>shortlist, "), notFired[0])
        // The right wire, the wrong condition.
        let when = failing(path: ["wires": .array([.object(["from": "checker", "to": "interpreter", "when": .object(["output": "result", "equals": "ok"])])])])
        XCTAssertEqual(when.count, 1)
        XCTAssertTrue(when[0].contains("did not fire"), when[0])
        XCTAssertEqual(failing(path: ["wires": .array([.object(["id": "review.on_reject"])])]).first?.hasPrefix("wire review.on_reject did not fire"), true)
    }

    func testAvoidsFailsWhenTheBlockRan() {
        XCTAssertEqual(failing(path: ["avoids": .array(["guard"])]), ["path reached guard, which it must avoid"])
    }

    func testStepsFailOnResultModeDecidedByOrABlockThatNeverRan() {
        XCTAssertEqual(failing(path: ["steps": .object(["checker": .object(["result": "ok"])])]), ["step checker result escalate, expected ok"])
        XCTAssertEqual(failing(path: ["steps": .object(["matcher": .object(["mode": "real"])])]), ["step matcher mode mock, expected real"])
        XCTAssertEqual(failing(path: ["steps": .object(["interpreter": .object(["decided_by": "model"])])]), ["step interpreter decided_by recording, expected model"])
        XCTAssertEqual(failing(path: ["steps": .object(["committer": .object(["result": "committed"])])]), ["step committer never ran"])
    }

    func testRoundsMaxFails() {
        XCTAssertEqual(failing(path: ["rounds_max": 0]), ["rounds 1, expected at most 0"])
    }

    // MARK: Budget: each assertion fails

    func testBudgetAssertionsFail() {
        XCTAssertEqual(failing(budget: ["model_steps_max": 1]), ["2 model step(s), expected at most 1"])
        XCTAssertEqual(failing(budget: ["hosted_calls": 1]), ["0 hosted call(s), expected 1"])
        XCTAssertEqual(failing(budget: ["usd_max": -0.01]), ["spent $0.0000, expected at most $-0.0100"])
        // A slow cutter (a fault) blows the seconds; the recipe's 2 minutes still hold, so I7 does not.
        XCTAssertEqual(failing(budget: ["seconds_max": 2], faults: .array([.object(["at": "cutter", "kind": "slow", "ms": 5000])])).first?.hasPrefix("took 5."), true)
    }

    func testABudgetOrPathThatIsNotAMapFailsTheScenario() {
        var s = r01!
        s.expect.extra["path"] = .array([])
        XCTAssertEqual(run(s).line, "r01-go166-rule-change: expect.path must be a map (passes, wires, avoids, steps, rounds_max)")
    }

    // MARK: People

    func testAfterPeopleFailsOnTheWrongStateAndWhenNobodyAnswered() {
        XCTAssertEqual(failing(afterPeople: .object(["state": "rejected"])), ["after the people, state approved, expected rejected"])
        XCTAssertTrue(failing(people: .array([]), afterPeople: .object(["state": "approved"]))
            .contains("after the people, state none (nobody answered), expected approved"))
    }

    func testAPersonTheRegisterDoesNotKnowIsAProblem() {
        let msgs = failing(people: .array([.object(["who": "rev-acme-nobody", "at": "review", "answer": "approve"])]))
        XCTAssertTrue(msgs.contains("people: rev-acme-nobody is not in team.yaml"), msgs.joined(separator: "\n"))
    }

    func testTheWrongPersonAnsweringOrAnAnswerNeverGivenFails() {
        let wrong = failing(people: .array([.object(["who": "rev-acme-regaff", "at": "review", "answer": "approve"])]))
        XCTAssertTrue(wrong.contains("people: rev-acme-regaff answered at review, but the case waits with rev-acme-gc-reg"), wrong.joined(separator: "\n"))
        let unused = failing(people: .array([.object(["who": "rev-acme-gc-reg", "at": "review", "answer": "approve"]),
                                             .object(["who": "rev-acme-gc-reg", "at": "spec", "answer": "approve"])]))
        XCTAssertEqual(unused, ["people: rev-acme-gc-reg never answered at spec: the case did not wait there"])
        XCTAssertEqual(failing(people: .array([.object(["who": "rev-acme-gc-reg", "answer": "maybe"])])).first,
                       "people[0]: rev-acme-gc-reg's answer must be one of approve, correct, reject, escalate, none")
    }

    func testTheCastAnswersForTheReviewerTheCaseWaitsWith() throws {
        let suite = ScenarioRunner(project: project).runAll()
        XCTAssertEqual(suite.problems, [:])
        // r04 waits with the CISO, whose default is to escalate; the root reviewer then approves.
        XCTAssertEqual(suite.run("r04-soc2-stale-review")?.outcome?.afterPeople?.answers,
                       ["review: rev-acme-ciso escalate", "review: rev-acme-regaff approve"])
        XCTAssertEqual(suite.run("r05-invoice-to-ap")?.outcome?.afterPeople?.state, "corrected", "AP fixes the PO number")
        // `people: []` is nobody; a refusal never waits at a gate.
        XCTAssertNil(suite.run("r01-matcher-times-out")?.outcome?.afterPeople)
        XCTAssertNil(suite.run("r10-payment-refused")?.outcome?.afterPeople)
    }

    func testACastThatNamesSomeoneUnknownIsASuiteProblem() throws {
        let tmp = NSTemporaryDirectory() + "cast-\(UUID().uuidString)"
        try FileManager.default.copyItem(atPath: EmulatorScenarioTests.reference, toPath: tmp)
        defer { try? FileManager.default.removeItem(atPath: tmp) }
        let cast = tmp + "/trials/cast.yaml"
        try (String(contentsOfFile: cast, encoding: .utf8) + "  - {who: rev-acme-ghost, default: approve}\n").write(toFile: cast, atomically: true, encoding: .utf8)
        let suite = ScenarioRunner(project: try SystemProject.load(tmp)).runAll()
        XCTAssertEqual(suite.problems["trials/cast.yaml"], "rev-acme-ghost is not in team.yaml")
        XCTAssertTrue(suite.failures.contains("trials/cast.yaml: rev-acme-ghost is not in team.yaml"))
        // People come from the team registry first (F2); a project without one falls back to the register.
        let team = try SystemProject.load(tmp)
        XCTAssertEqual(Cast.registerName(team), "team.yaml")
        XCTAssertEqual(Cast.knownPeople(team).count, 12)
        try FileManager.default.removeItem(atPath: tmp + "/team.yaml")
        let noTeam = try SystemProject.load(tmp)
        XCTAssertEqual(Cast.registerName(noTeam), "data/register/reviewers.json")
        XCTAssertEqual(Cast.knownPeople(noTeam), Cast.knownPeople(team))
    }
}

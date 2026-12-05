import XCTest
@testable import OneRoofCore

/// LAB-2697 · Trials T0h · The virtual clock. "Answers after 2 h" takes no wall time and shows `+2h`; a gate timeout
/// takes its `then` (remind, then the deputy; end; a stage); an answer that comes after the timeout lets the timeout fire
/// first; people time is a budget (`within: {wait}`); model and code steps keep measured time; the person's own emulator
/// keeps the wall clock; and runs stay byte-identical with clock times in the outcome.
final class TrialClockTests: XCTestCase {
    var project: SystemProject!
    var r01: Scenario!
    static let docket = "recipes/docket-change-to-action.yaml"

    override func setUpWithError() throws {
        project = try SystemProject.load(EmulatorScenarioTests.reference, readOnly: true)
        r01 = try XCTUnwrap(ScenarioCodec.load(project).scenarios.first { $0.id == "r01-go166-rule-change" })
    }

    /// The project with the docket recipe's review gate timing out after `after`, then `then` (nil = no timeout).
    func withReviewTimeout(_ after: String?, then: String?) -> SystemProject {
        var p = project!
        var r = p.files[Self.docket]!.object
        r["gates"] = .array(r["gates"]!.array.map { g in
            guard g["id"]?.string == "review" else { return g }
            var o = g.object
            o["timeout"] = after.map { .object(["after": .string($0), "then": .string(then ?? "remind")]) }
            return .object(o)
        })
        p.files[Self.docket] = .object(r)
        return p
    }

    /// r01 with General Counsel scripted as given.
    func r01(people: String) throws -> Scenario {
        var s = r01!
        s.extra["people"] = try ProjectYAML.parse("people: " + people)["people"]
        return s
    }

    // MARK: The clock itself

    func testTheVirtualClockMovesOnlyWhenToldAndOffsetsRead() {
        let c = VirtualClock()
        XCTAssertEqual(c.now(), VirtualClock.epoch)
        c.advance(by: 7200); c.advance(by: -5)
        XCTAssertEqual(c.elapsed, 7200)
        XCTAssertEqual(TrialTime.seconds("2h"), 7200)
        XCTAssertEqual(TrialTime.seconds("1h30m"), 5400)
        XCTAssertEqual(TrialTime.seconds("7d"), 604_800)
        XCTAssertNil(TrialTime.seconds("soon"))
        XCTAssertEqual(["+0", "+45s", "+2h", "+72h", "+146h", "+1h30m", "+9d4h"],
                       [0, 45, 7200, 259_200, 525_600, 5400, 9 * 86_400 + 4 * 3600].map { TrialTime.offset(Double($0)) })
        XCTAssertTrue(EmulatorEngine(project: project).clock is WallClock, "the person's own emulator keeps the wall clock")
        XCTAssertTrue(EmulatorTarget(project: project).engine.clock is VirtualClock, "a Trials run gets the virtual clock")
    }

    // MARK: Cast timing

    func testAnswersAfterTwoHoursTakesNoWallTimeAndTheTraceShowsPlus2h() throws {
        var runner = ScenarioRunner(project: project)
        runner.cast = Cast.parse(try ProjectYAML.parse("people:\n  - {who: rev-acme-gc-reg, plays: [review], answers_after: 2h, rules: [{when: always, answer: approve}]}\n"),
                                 known: nil).cast
        var s = r01!
        s.extra["people"] = nil
        let script = try ScenarioRunner.Script(s, project: project)
        let target = EmulatorTarget(project: project)
        let body = try XCTUnwrap(ScenarioRunner.requestBody(s.request, project: project).body)
        let cid = try XCTUnwrap(target.intake(body, sample: "r01")["case_id"]?.string)
        _ = try target.run(case: cid)
        var e = ScenarioEvidence(intake: .object([:]), caseValue: try target.caseValue(cid))
        let t0 = Date()
        let findings = try runner.answerGates(cid, target: target, script: script, evidence: &e)
        let wall = Date().timeIntervalSince(t0)
        XCTAssertEqual(findings, [])
        XCTAssertLessThan(wall, 0.05, "two hours of a person's time in \(Int(wall * 1000)) ms of wall time")
        let clock = try target.trace(case: cid)["clock"]?.array ?? []
        XCTAssertEqual(clock.map { $0["at"]?.string }, ["+2h"])
        XCTAssertEqual(clock.first?["event"], "answer")
        XCTAssertEqual(e.waited, 7200)
        // In a whole run, the outcome carries the time line; the case still ends where it did.
        let r = runner.run(s)
        XCTAssertEqual(r.result, .pass, r.line)
        XCTAssertEqual(r.outcome?.clock, ["+2h review: rev-acme-gc-reg approve"])
        XCTAssertEqual(r.outcome?.afterPeople?.state, "approved")
        XCTAssertLessThan(r.evidence?.seconds ?? 99, 2, "the steps' own time stays measured, and small")
    }

    func testAScriptedAfterOverridesAndAnAnswerAtOnceLeavesTheClockStill() throws {
        let later = ScenarioRunner(project: project).run(try r01(people: "[{who: rev-acme-gc-reg, at: review, answer: approve, after: 30m}]"))
        XCTAssertEqual(later.outcome?.clock, ["+30m review: rev-acme-gc-reg approve"])
        let now = ScenarioRunner(project: project).run(r01)
        XCTAssertNil(now.outcome?.clock, "a clock that never moved adds nothing to the outcome (every older baseline reads the same)")
    }

    // MARK: Gate timeouts

    func testGeneralCounselAwayTheGateRemindsThenTheDeputyTakesIt() throws {
        let s = try XCTUnwrap(ScenarioCodec.load(project).scenarios.first { $0.id == "wait-r01-gc-away-to-deputy" })
        let r = ScenarioRunner(project: project).run(s)
        XCTAssertEqual(r.result, .pass, r.line)
        XCTAssertEqual(r.outcome?.clock, ["+72h review: reminded rev-acme-gc-reg", "+144h review: deputy rev-acme-regaff for rev-acme-gc-reg",
                                          "+146h review: rev-acme-regaff approve"])
        XCTAssertEqual(r.outcome?.wires.map { Array($0.suffix(4)) }, ["review.timeout", "review.deputy", "review.on_approve", "tracker_task>finish"])
        XCTAssertEqual(r.outcome?.afterPeople?.review?.reviewer, "rev-acme-regaff")
        XCTAssertEqual(r.outcome?.state, "needs_review", "where the case waited before the people is unchanged")
        XCTAssertLessThan(r.seconds, 1, "six days of waiting in a fraction of a second")
    }

    func testPeopleTimeIsABudgetThatBreaks() throws {
        var s = try XCTUnwrap(ScenarioCodec.load(project).scenarios.first { $0.id == "wait-r01-gc-away-to-deputy" })
        var b = s.expect.extra["budget"]!.object
        b["wait_max"] = .number(100 * 3600)
        s.expect.extra["budget"] = .object(b)
        let r = ScenarioRunner(project: project).run(s)
        XCTAssertEqual(r.result, .fail)
        XCTAssertEqual(r.expectations.filter { !$0.ok }.map(\.message), ["people time +146h, expected at most +100h"])
    }

    func testAnAnswerSlowerThanTheTimeoutLetsTheReminderFireFirst() throws {
        let r = ScenarioRunner(project: project).run(try r01(people: "[{who: rev-acme-gc-reg, at: review, answer: approve, after: 80h}]"))
        XCTAssertEqual(r.result, .pass, r.line)
        XCTAssertEqual(r.outcome?.clock, ["+72h review: reminded rev-acme-gc-reg", "+80h review: rev-acme-gc-reg approve"])
    }

    func testATimeoutThatEndsTheCaseLeavesNoOwnerAndI3SaysSo() throws {
        let p = withReviewTimeout("24h", then: "end")
        let r = ScenarioRunner(project: p).run(try r01(people: "[{who: rev-acme-gc-reg, at: review, answer: none}]"))
        XCTAssertEqual(r.result, .fail)
        XCTAssertEqual(r.evidence?.afterPeople?["state"], "timed_out")
        XCTAssertEqual(r.outcome?.clock, ["+24h review: timed out, then end"])
        XCTAssertEqual(r.rules.first { $0.id == "I3" }?.message,
                       "after the people, the case ended in timed_out (Nobody answered review in 24h.), not at a person, a refusal or a finish line")
    }

    func testATimeoutToAStageWalksOnFromThere() throws {
        let p = withReviewTimeout("48h", then: "interpreter")
        let target = EmulatorTarget(project: p)
        let body = try XCTUnwrap(ScenarioRunner.requestBody(.sample("r01", overrides: [:]), project: p).body)
        let cid = try XCTUnwrap(target.intake(body, sample: "r01")["case_id"]?.string)
        _ = try target.run(case: cid)
        XCTAssertEqual(try target.timeoutLeft(case: cid), 48 * 3600)
        let stepsBefore = try target.caseValue(cid)["steps"]?.array.count ?? 0
        try target.advanceClock(by: 47 * 3600)
        XCTAssertEqual(try target.caseValue(cid)["path"]?["clock"]?.array.count ?? 0, 0, "not due yet")
        try target.advanceClock(by: 3600)
        let c = try target.caseValue(cid)
        let hop = c["path"]?["hops"]?.array.first { $0["id"]?.string == "review.timeout" }
        XCTAssertEqual(hop?["to"], "interpreter")
        XCTAssertGreaterThan(c["steps"]?.array.count ?? 0, stepsBefore, "the interpreter and the router ran again")
        XCTAssertEqual(c["path"]?["at"], "review", "and the case waits at the gate again")
        XCTAssertEqual(try target.timeoutLeft(case: cid), 48 * 3600, "a new wait starts when it gets there")
    }

    func testNobodyAnsweringAGateWithoutATimeoutWaitsAndTheStoryBreaks() throws {
        let p = withReviewTimeout(nil, then: nil)
        var s = try XCTUnwrap(ScenarioCodec.load(p).scenarios.first { $0.id == "wait-r01-gc-away-to-deputy" })
        s.expect.extra["path"] = nil
        let r = ScenarioRunner(project: p).run(s)
        XCTAssertEqual(r.result, .fail)
        XCTAssertNil(r.outcome?.clock, "no timeout, no time line")
        XCTAssertTrue(r.expectations.contains { !$0.ok && $0.message.hasPrefix("after the people, state none") }, r.expectations.map(\.message).description)
    }

    // MARK: Determinism

    func testTenRunsOfEveryAcmeScenarioAreIdenticalClockTimesIncluded() throws {
        let loaded = ScenarioCodec.load(project)
        XCTAssertEqual(loaded.problems, [:])
        let runner = ScenarioRunner(project: project)
        let suites = (0..<10).map { _ in runner.run(loaded.scenarios) }
        for s in loaded.scenarios {
            let outcomes = suites.compactMap { $0.run(s.id)?.outcome?.json }
            XCTAssertEqual(outcomes.count, 10, s.id)
            XCTAssertEqual(Set(outcomes).count, 1, "\(s.id): the normalised outcome differs between runs")
            let probes = suites.map { $0.run(s.id)?.probes.map(\.status) ?? [] }
            XCTAssertEqual(Set(probes.map { $0.map(\.rawValue).joined(separator: ",") }).count, 1, s.id)
        }
        XCTAssertNotNil(suites[0].run("wait-r01-gc-away-to-deputy")?.outcome?.clock)
    }
}

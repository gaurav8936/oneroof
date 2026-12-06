import XCTest
@testable import OneRoofCore

/// LAB-2695 · Trials T0f · The cast with rules. First match wins; no match fails the scenario, naming the person and the
/// case fields read; `plays:` binds a person to gates; `answers_after` is read (its clock is TrialClockTests');
/// per-scenario `people:` still override; the H1 `default:` form still reads; Acme's generated cast answers as before;
/// X8 reads `plays`, X10 reads the rules.
final class CastRuleTests: XCTestCase {
    var project: SystemProject!
    var r01: Scenario!

    override func setUpWithError() throws {
        project = try SystemProject.load(EmulatorScenarioTests.reference, readOnly: true)
        r01 = try XCTUnwrap(ScenarioCodec.load(project).scenarios.first { $0.id == "r01-go166-rule-change" })
    }

    func cast(_ yaml: String) throws -> Cast {
        let (c, problems) = Cast.parse(try ProjectYAML.parse(yaml), known: Cast.knownPeople(project))
        XCTAssertEqual(problems, [])
        return c
    }

    /// r01 with nobody scripted, so the cast answers.
    func runWithCast(_ c: Cast) -> ScenarioRun {
        var s = r01!
        s.extra["people"] = nil
        var runner = ScenarioRunner(project: project)
        runner.cast = c
        return runner.run(s)
    }

    /// A case where it waits at review: two citations, the guard escalated, the comma-joined changes.
    static let waiting: JSONValue = .object([
        "warrant": .object(["citations": .array([.object([:]), .object([:])])]),
        "review": .object(["escalated": true, "queue": "gc-reg"]),
        "path": .object(["state": .object(["outputs": .object(["guard.result": "escalate", "guard.changes": "material,editorial"])])]),
    ])

    // MARK: First match wins

    func testTheFirstRuleThatHoldsAnswers() throws {
        let c = try cast("""
        people:
          - who: rev-acme-gc-reg
            rules:
              - {when: {guard.result: escalate}, answer: approve}
              - {when: always, answer: reject}
        """)
        guard case .answer(let a, let rule) = c.decide(who: "rev-acme-gc-reg", gate: "review", caseValue: Self.waiting) else { return XCTFail() }
        XCTAssertEqual(a.answer, "approve")
        XCTAssertEqual(rule, 0)
        let later = try cast("""
        people:
          - who: rev-acme-gc-reg
            rules:
              - {when: always, answer: reject}
              - {when: {guard.result: escalate}, answer: approve}
        """)
        guard case .answer(let b, let r2) = later.decide(who: "rev-acme-gc-reg", gate: "review", caseValue: Self.waiting) else { return XCTFail() }
        XCTAssertEqual(b.answer, "reject", "a rule written first beats a later one that also holds")
        XCTAssertEqual(r2, 0)
    }

    func testConditionsReadOutputsCaseFieldsOperatorsListsAndCombinations() throws {
        let v = CastCondition.View(caseValue: Self.waiting, gate: "review")
        func holds(_ yaml: String) throws -> Bool {
            var read: [String] = []
            // A bare flow value is not a document ProjectYAML reads on its own: wrap it under a key.
            return try CastCondition.from(ProjectYAML.parse("when: " + yaml)["when"], "when").holds(v, read: &read)
        }
        XCTAssertTrue(try holds("{warrant.citations: \">= 1\"}"), "a list compares by its count")
        XCTAssertFalse(try holds("{warrant.citations: \"> 2\"}"))
        XCTAssertTrue(try holds("{warrant.citations: 2}"))
        XCTAssertTrue(try holds("{review.escalated: true}"))
        XCTAssertTrue(try holds("{review.queue: [vp-ops, gc-reg]}"), "a list is one of")
        XCTAssertTrue(try holds("{guard.changes: material}"), "comma-joined outputs contain")
        XCTAssertTrue(try holds("{guard.result: \"!= ok\"}"))
        XCTAssertTrue(try holds("{gate: review}"))
        XCTAssertTrue(try holds("{drift: {present: false}}"))
        XCTAssertFalse(try holds("{drift: true}"), "a field the case does not have never matches a value")
        XCTAssertTrue(try holds("{any: [{drift: true}, {guard.result: escalate}]}"))
        XCTAssertFalse(try holds("{all: [{drift: true}, {guard.result: escalate}]}"))
        XCTAssertTrue(try holds("{not: {review.queue: vp-ops}}"))
        XCTAssertThrowsError(try CastCondition.from(.string("sometimes"), "when"))
    }

    // MARK: No match fails

    func testNoMatchFailsTheScenarioNamingThePersonAndTheFieldsRead() throws {
        let c = try cast("""
        people:
          - who: rev-acme-gc-reg
            rules:
              - {when: {warrant.citations: 0}, answer: reject}
              - {when: {drift: true}, answer: correct}
            no_match: fail
        """)
        let r = runWithCast(c)
        XCTAssertEqual(r.result, .fail)
        let f = try XCTUnwrap(r.expectations.first { $0.id == "cast" })
        XCTAssertFalse(f.ok)
        XCTAssertTrue(f.message.hasPrefix("cast: no rule of rev-acme-gc-reg matches at review (read: warrant.citations = "), f.message)
        XCTAssertTrue(f.message.contains("drift = absent"), f.message)
        XCTAssertNil(r.evidence?.afterPeople, "nobody guessed an answer")
    }

    func testAMatchingRulePassesWithTheSameOutcome() throws {
        let c = try cast("""
        people:
          - who: rev-acme-gc-reg
            rules:
              - {when: {warrant.citations: ">= 1"}, answer: approve}
              - {when: always, answer: reject}
        """)
        let r = runWithCast(c)
        XCTAssertEqual(r.result, .pass, r.line)
        XCTAssertEqual(r.outcome?.afterPeople?.answers, ["review: rev-acme-gc-reg approve"])
    }

    // MARK: plays

    func testPlaysBindsAPersonToGates() throws {
        let elsewhere = try cast("people:\n  - {who: rev-acme-gc-reg, plays: [approval], rules: [{when: always, answer: approve}]}\n")
        let r = runWithCast(elsewhere)
        XCTAssertEqual(r.result, .fail)
        XCTAssertEqual(r.expectations.first { $0.id == "cast" }?.message, "cast: the case waits with rev-acme-gc-reg at review, but rev-acme-gc-reg plays only approval")
        let here = try cast("people:\n  - {who: rev-acme-gc-reg, plays: review, answers_after: 2h, rules: [{when: always, answer: approve}]}\n")
        XCTAssertEqual(runWithCast(here).result, .pass)
        XCTAssertEqual(here.member("rev-acme-gc-reg")?.answersAfter, 7200)
    }

    // MARK: Overrides and the old form

    func testAScenariosOwnPeopleStillOverrideTheCast() throws {
        let never = try cast("people:\n  - {who: rev-acme-gc-reg, rules: [{when: {drift: true}, answer: reject}]}\n")
        var runner = ScenarioRunner(project: project)
        runner.cast = never
        let r = runner.run(r01)   // r01 scripts General Counsel's approval itself
        XCTAssertEqual(r.result, .pass, r.line)
        XCTAssertEqual(r.outcome?.afterPeople?.answers, ["review: rev-acme-gc-reg approve"])
    }

    func testTheDefaultFormIsOneAlwaysRule() throws {
        let old = try cast("people:\n  - {who: rev-acme-ap, default: correct, note: \"fixes the PO number\"}\n")
        XCTAssertEqual(old.member("rev-acme-ap")?.rules, [CastRule(when: CastCondition(), answer: "correct", after: nil, note: "fixes the PO number", corrections: nil)])
    }

    func testBadCastEntriesAreProblems() throws {
        func problems(_ yaml: String) throws -> [String] { Cast.parse(try ProjectYAML.parse(yaml), known: Cast.knownPeople(project)).problems }
        XCTAssertEqual(try problems("people:\n  - {who: rev-acme-gc-reg, rules: [{answer: approve}], no_match: guess}\n"),
                       ["people[0]: rev-acme-gc-reg's no_match can only be fail: Trials never guesses an answer"])
        XCTAssertEqual(try problems("people:\n  - {who: rev-acme-gc-reg, default: approve, rules: [{answer: approve}]}\n").first?.contains("rules and a default"), true)
        XCTAssertEqual(try problems("people:\n  - {who: rev-acme-gc-reg, rules: [{answer: maybe}]}\n").first?.contains("must be one of"), true)
        XCTAssertEqual(try problems("people:\n  - {who: rev-acme-gc-reg}\n"), ["people[0]: rev-acme-gc-reg has no rules (and no default)"])
        XCTAssertEqual(try problems("people:\n  - {who: rev-nobody, default: approve}\n"), ["rev-nobody is not in team.yaml"])
    }

    // MARK: Acme

    func testAcmesGeneratedCastHasRulesAndAnswersAsBefore() throws {
        let (c, problems) = Cast.load(project)
        XCTAssertEqual(problems, [])
        XCTAssertEqual(c.members.map(\.who), try TeamRegistry.parse(XCTUnwrap(project.files[TeamRegistry.file])).people.map(\.id), "everyone, from team.yaml, in its order")
        XCTAssertTrue(c.members.allSatisfy { $0.plays == ["review"] })
        XCTAssertEqual(c.member("rev-acme-gc-reg")?.rules.count, 2)
        // H1's defaults, unchanged: AP corrects, the Controller rejects, the CISO escalates, the rest approve.
        for (who, want) in ["rev-acme-ap": "correct", "rev-acme-controller": "reject", "rev-acme-ciso": "escalate", "rev-acme-vp-asset": "approve", "rev-acme-gc-reg": "approve"] {
            guard case .answer(let a, _) = c.decide(who: who, gate: "review", caseValue: Self.waiting) else { XCTFail(who); continue }
            XCTAssertEqual(a.answer, want, who)
        }
    }

    // MARK: X8 and X10 read the rules

    func testX8ReadsPlaysAndX10ReadsTheRules() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("t0f-\(UUID().uuidString)").path
        defer { try? FileManager.default.removeItem(atPath: tmp) }
        try FileManager.default.copyItem(atPath: EmulatorScenarioTests.reference, toPath: tmp)
        let castPath = (tmp as NSString).appendingPathComponent("trials/cast.yaml")
        let people = Cast.knownPeople(project).sorted()
        var text = "people:\n"
        for p in people { text += "  - {who: \(p), plays: [approval], rules: [{when: always, answer: approve}]}\n" }
        text += "  - {who: \(people[0]), plays: [approval], rules: [{when: always, answer: perhaps}]}\n"
        try text.write(toFile: castPath, atomically: true, encoding: .utf8)
        let report = CrossPlaceChecks.run(project: tmp)
        let msgs = report.problems.map { "\($0.check) \($0.message)" }
        XCTAssertTrue(msgs.contains { $0.hasPrefix("X8 ") && $0.contains("nobody in the cast can answer gate review") }, msgs.joined(separator: "\n"))
        XCTAssertTrue(msgs.contains { $0.hasPrefix("X10 ") && $0.contains("plays approval, which is not a gate of any recipe") }, msgs.joined(separator: "\n"))
        XCTAssertTrue(msgs.contains { $0.hasPrefix("X10 ") && $0.contains("the cast entry does not read") }, msgs.joined(separator: "\n"))
    }
}

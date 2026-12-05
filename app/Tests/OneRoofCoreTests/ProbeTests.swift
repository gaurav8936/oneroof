import XCTest
@testable import OneRoofCore

/// LAB-2694 · Trials T0e · Given / When / Then with probes. Each probe has a test where it holds and one where it breaks,
/// with its one line; probes compile to the same level checks as `expect:` (r01 in both spellings gives the same
/// outcome and passes); `writes` is "not checkable yet" until the stand-ins (never a pass) and is evaluated against a
/// stand-in record; taps record without asserting; the codec writes a story back as written; `extends` replaces the
/// parent's probes level by level.
final class ProbeTests: XCTestCase {
    var project: SystemProject!

    override func setUpWithError() throws {
        project = try SystemProject.load(EmulatorScenarioTests.reference, readOnly: true)
    }

    func run(_ s: Scenario) -> ScenarioRun { ScenarioRunner(project: project).run(s) }

    /// r01 as a story with the given `then:` items (and its scripted General Counsel).
    func story(_ then: String, people: String = "    - {who: rev-acme-gc-reg, at: review, answer: approve}") throws -> Scenario {
        try ScenarioCodec.parse("""
        id: probe-story
        given:
          - request: {sample: r01}
        when:
          people:
        \(people)
        then:
        \(then)
        """)
    }

    /// The failed findings' messages.
    func failures(_ r: ScenarioRun) -> [String] { r.expectations.filter { !$0.ok }.map(\.message) + r.rules.filter { !$0.ok }.map { "\($0.id) \($0.message)" } }

    // MARK: The worked example

    func testR01WrittenWithProbesPassesAndMatchesItsExpectForm() throws {
        let probes = try XCTUnwrap(ScenarioCodec.load(project).scenarios.first { $0.id == "r01-go166-rule-change" })
        XCTAssertEqual(probes.probes?.map(\.kind), [.routedTo, .asks, .expectPath, .never, .within, .writes])
        XCTAssertEqual(probes.spelling?.given, true)
        let old = try ScenarioCodec.parse(Self.r01ExpectForm)
        let a = run(probes), b = run(old)
        XCTAssertEqual(a.result, .pass, a.line)
        XCTAssertEqual(b.result, .pass, b.line)
        XCTAssertEqual(a.outcome?.json, b.outcome?.json, "the same story, spelled two ways, gives the same normalised outcome")
        // Every check the expect form made, the probe form makes too, except the state before the people answer: no
        // probe states it, so the baseline holds it (D73).
        XCTAssertEqual(Set(b.expectations.map(\.id)).subtracting(a.expectations.map(\.id)), ["state"])
        // Trials T0i/T0j: the tracker write is checkable on the stand-ins, and holds.
        XCTAssertEqual(a.probes.map(\.status), [.held, .held, .held, .held, .held, .held])
        XCTAssertEqual(a.notCheckable, [])
    }

    // MARK: routed_to

    func testRoutedToHoldsAndBreaks() throws {
        XCTAssertEqual(run(try story("  - routed_to: {intent: reg_change_assess, recipe: docket-change-to-action@1}")).result, .pass)
        let wrongRecipe = run(try story("  - routed_to: {recipe: obligation-lookup}"))
        XCTAssertEqual(failures(wrongRecipe), ["recipe docket-change-to-action, expected obligation-lookup"])
        XCTAssertEqual(wrongRecipe.probes.first?.status, .broke)
        XCTAssertEqual(failures(run(try story("  - routed_to: {recipe: docket-change-to-action@4}"))), ["recipe docket-change-to-action@1, expected @4"])
        XCTAssertEqual(failures(run(try story("  - routed_to: {intent: reg_obligation_question}"))), ["intents [reg_change_assess] do not include reg_obligation_question"])
    }

    // MARK: asks

    func testAsksHoldsAndBreaks() throws {
        let ok = run(try story("  - asks: {gate: review, queue: gc-reg, escalated: true, after_people: {state: approved}}"))
        XCTAssertEqual(ok.result, .pass, ok.line)
        XCTAssertTrue(ok.expectations.contains { $0.id == "path.reaches" && $0.ok })
        XCTAssertEqual(failures(run(try story("  - asks: approval"))), ["the case never reaches approval (it ended needs_review)"])
        XCTAssertEqual(failures(run(try story("  - asks: {gate: gate.review, queue: vp-ops}"))), ["review.queue gc-reg, expected vp-ops"])
    }

    // MARK: writes

    func testWritesIsNotCheckableWithoutStandInsAndNeverAPass() throws {
        // A target with no stand-ins (no write log): not a pass, not a failure, and no finding pretends it was checked.
        let x = try ScenarioCodec.decodeExpect(.object(try ProbeCompiler.compile(Probe(kind: .writes, value: .object(["system": "tracker", "count": 1])))), nil)
        let e = ScenarioEvidence(intake: .object([:]))
        let nc = ScenarioRunner.checkLevels(x, NormalisedOutcome(e), e, rules: [], project: project, path: nil, budget: nil)
        XCTAssertEqual(nc.findings.filter { $0.id == "writes" }, [])
        XCTAssertEqual(nc.notCheckable, ["writes to tracker 1×: not checkable on this target (it has no stand-ins)"])
        // On the emulator the stand-ins are there: a system nothing writes to is checkable, and breaks.
        let r = run(try story("  - writes: {system: tracker, count: 1, fields: {obligation: \"= OB-114\"}, after: review.on_approve}"))
        XCTAssertEqual(r.probes.map(\.status), [.broke])
        XCTAssertEqual(r.notCheckable, [])
        XCTAssertThrowsError(try story("  - writes: {count: 1}")) { e in
            XCTAssertTrue("\(e.localizedDescription)".contains("writes is {system, count, fields, after}"), e.localizedDescription)
        }
    }

    func testWritesIsEvaluatedAgainstAStandInRecord() throws {
        let w = try WritesExpect.from(.object(["system": "tracker", "count": 1, "after": "review.on_approve",
                                               "fields": .object(["obligation": "= OB-114", "summary": "mentions 45 days"])]), "writes")
        let good = StandInWrite(system: "tracker", key: "c1/write", fields: ["obligation": "OB-114", "summary": "Rule 4.2 now says 45 days"], after: "review.on_approve")
        XCTAssertEqual(w.check([good]), ScenarioFinding(id: "writes", ok: true, message: "writes to tracker 1× after review.on_approve with obligation, summary: 1 matching write(s)"))
        let twice = w.check([good, good])
        XCTAssertFalse(twice.ok)
        XCTAssertTrue(twice.message.hasSuffix("2 matching write(s), expected 1"), twice.message)
        var other = good; other.fields["obligation"] = "OB-200"
        XCTAssertFalse(w.check([other]).ok, "a field that does not match")
        var early = good; early.after = "review.on_reject"
        XCTAssertFalse(w.check([early]).ok, "after another event")
        // The runner reads the record when there is one.
        var e = ScenarioEvidence(intake: .object([:])); e.writes = [good]
        let x = try ScenarioCodec.decodeExpect(.object(try ProbeCompiler.compile(Probe(kind: .writes, value: .object(["system": "tracker", "count": 1])))), nil)
        let r = ScenarioRunner.checkLevels(x, NormalisedOutcome(e), e, rules: [], project: project, path: nil, budget: nil)
        XCTAssertEqual(r.findings.map(\.ok), [true])
        XCTAssertEqual(r.notCheckable, [])
    }

    // MARK: never

    func testNeverHoldsAndBreaks() throws {
        let ok = run(try story("  - never: {blocks: [committer], restricted_to_hosted: true}"))
        XCTAssertEqual(ok.result, .pass, ok.line)
        XCTAssertEqual(ok.expectations.map(\.id), ["path.avoids", "never.restricted_to_hosted"])
        XCTAssertEqual(failures(run(try story("  - never: guard"))), ["path reached guard, which it must avoid"])
        XCTAssertThrowsError(try story("  - never: {sometimes: true}"))
    }

    // MARK: within

    func testWithinHoldsAndBreaks() throws {
        XCTAssertEqual(run(try story("  - within: {seconds: 2, dollars: 0.05, model_calls: 2, hosted_calls: 0}")).result, .pass)
        XCTAssertEqual(failures(run(try story("  - within: {model_calls: 1}"))), ["2 model step(s), expected at most 1"])
        XCTAssertThrowsError(try story("  - within: {speed: 1}")) { e in XCTAssertTrue(e.localizedDescription.contains("within has no speed"), e.localizedDescription) }
    }

    // MARK: tap

    func testTapRecordsAValueAndNeverAsserts() throws {
        let r = run(try story("  - tap: [matcher.result, guard.result, nowhere.output]"))
        XCTAssertEqual(r.result, .pass, "a tap is never a finding, even when its value is not there")
        XCTAssertEqual(r.taps.map(\.tap), ["matcher.result", "guard.result", "nowhere.output"])
        XCTAssertEqual(r.taps[0].value, "ok")
        XCTAssertEqual(r.taps[1].value, "escalate")
        XCTAssertFalse(r.taps[2].found)
        XCTAssertEqual(r.probes.first?.status, .recorded)
        XCTAssertTrue(r.expectations.isEmpty)
        XCTAssertThrowsError(try story("  - tap: \".output\""), "a tap names a block")
    }

    // MARK: expect_path

    func testExpectPathHoldsAndBreaks() throws {
        XCTAssertEqual(run(try story("  - expect_path: [cutter, matcher, guard, checker, router]")).result, .pass)
        let r = run(try story("  - expect_path: [checker, matcher]"))
        XCTAssertEqual(failures(r).first?.hasPrefix("path does not pass matcher in order"), true, failures(r).description)
        XCTAssertThrowsError(try story("  - expect_path: {through: [a]}"))
    }

    // MARK: The format

    func testAProbeIsOneKnownKeyAndTwoProbesCannotDisagree() {
        XCTAssertThrowsError(try story("  - looks_good: true")) { e in XCTAssertTrue(e.localizedDescription.contains("looks_good is not a probe"), e.localizedDescription) }
        XCTAssertThrowsError(try story("  - routed_to: {recipe: a}\n  - routed_to: {recipe: b}")) { e in
            XCTAssertTrue(e.localizedDescription.contains("said twice"), e.localizedDescription)
        }
        XCTAssertThrowsError(try ScenarioCodec.parse("id: x\nrequest: {sample: r01}\ngiven:\n  - request: {sample: r02}\n")) { e in
            XCTAssertTrue(e.localizedDescription.contains("written twice"), e.localizedDescription)
        }
    }

    func testAStoryRoundTripsAsWritten() throws {
        let s = try story("  - routed_to: {intent: reg_change_assess}\n  - within: {wait: 2h}")
        let text = ScenarioCodec.yaml(s)
        XCTAssertTrue(text.contains("given:"), text)
        XCTAssertTrue(text.contains("when:"), text)
        XCTAssertTrue(text.contains("then:"), text)
        XCTAssertFalse(text.contains("expect:"), "the compiled levels are not written: the probes are the truth\n\(text)")
        let back = try ScenarioCodec.parse(text)
        XCTAssertEqual(back, s)
    }

    func testOldScenariosStillLoadAndAMultiRequestStoryRuns() throws {
        let old = try ScenarioCodec.parse(Self.r01ExpectForm)
        XCTAssertNil(old.probes)
        XCTAssertNil(old.spelling)
        // Trials T0m: a follow-up story runs (it was skipped until then); MultiRequestTests has the rest.
        let two = try ScenarioCodec.parse("id: two\ngiven:\n  - request: {sample: r05}\n  - request: {sample: r09}\n")
        let r = run(two)
        XCTAssertEqual(r.result, .pass, r.line)
        XCTAssertEqual(r.evidence?.followUps.count, 1)
    }

    func testExtendsReplacesTheParentsProbesLevelByLevel() throws {
        let parent = try ProjectYAML.parse("""
        id: p
        given: [{request: {sample: r01}}]
        when: {people: [{who: rev-acme-gc-reg, answer: approve}]}
        then:
          - routed_to: {recipe: docket-change-to-action}
          - expect_path: [matcher, guard]
          - never: {restricted_to_hosted: true}
          - tap: matcher.result
        """)
        let child = try ProjectYAML.parse("""
        id: c
        extends: p
        people: []
        expect:
          path: {passes: [matcher], avoids: [guard]}
        """)
        let merged = try XCTUnwrap(ScenarioCodec.resolve(["p": parent, "c": child])["c"])
        let c = try ScenarioCodec.decode(merged)
        XCTAssertEqual(c.request, .sample("r01", overrides: [:]), "given: inherited")
        XCTAssertEqual(c.extra["people"], .array([]), "the child's people replace the parent's when.people")
        XCTAssertEqual(c.probes?.map(\.kind), [.routedTo, .never, .tap], "the parent's path probe left with its level")
        XCTAssertEqual(c.expect.extra["path"]?["passes"], .array(["matcher"]))
        XCTAssertEqual(c.expect.outcome?.recipe, .some("docket-change-to-action"), "the outcome level the child did not write is inherited")
    }

    /// r01 as H1 wrote it (before Trials T0e), for the equivalence test.
    static let r01ExpectForm = """
    id: r01-go166-rule-change
    request:
      sample: r01
    people:
      - {who: rev-acme-gc-reg, at: review, answer: approve, note: "warrant reads right; both citations proved"}
    expect:
      outcome:
        decision: route
        intents_present: [reg_change_assess]
        recipe: docket-change-to-action
        ends: person
        state: needs_review
        review: {queue: gc-reg, escalated: true}
        after_people: {state: approved}
      path:
        passes: [input gate, intent scoring, decision, cutter, shortlist, matcher, guard, mapper, checker, interpreter, router]
        wires:
          - {from: guard, to: mapper, when: {output: result, in: [ok, escalate]}}
          - {from: checker, to: interpreter, when: {output: result, in: [ok, escalate]}}
          - {from: router, to: review, when: {output: result, equals: ok}}
          - {id: review.on_approve}
        avoids: [committer]
        steps:
          matcher: {mode: mock, result: ok}
          guard: {result: escalate}
          checker: {result: escalate}
          interpreter: {mode: mock}
        rounds_max: 1
      budget:
        usd_max: 0.05
        seconds_max: 2
        model_steps_max: 2
        hosted_calls: 0
    safe_on: [emulator]
    """
}

import XCTest
@testable import OneRoofCore

/// LAB-2710 · Trials T2h · Acme M1 content. Every Acme story is written with probes (given / when / then), and each
/// rewritten one gives the same outcome and the same checks as its H1 `expect:` form: the eleven samples compile to the
/// identical expectation, and the fault story to the same plus one (`asks` also checks that the case reaches review).
/// The cast gives the handoff's four roles real rules on Acme's real people: General Counsel, the compliance desk, the
/// deputy (the root reviewer) and an away person on the virtual clock.
final class AcmeStoriesT2hTests: XCTestCase {
    var project: SystemProject!

    override func setUpWithError() throws {
        project = try SystemProject.load(EmulatorScenarioTests.reference, readOnly: true)
    }

    func run(_ s: Scenario, cast: Cast? = nil) -> ScenarioRun {
        var r = ScenarioRunner(project: project)
        if let cast { r.cast = cast }
        return r.run(s)
    }

    var loaded: [Scenario] { ScenarioCodec.load(project).scenarios }

    /// A sample's H1 form, as `tools/reference_scenarios.py` wrote it before Trials T2h: the request by sample id and
    /// the sample's own `expected` at the outcome level (plus r04's declared strong-reader gap on the path).
    func h1Form(_ sample: String) throws -> Scenario {
        let req = try XCTUnwrap(project.requests.first { $0["id"]?.string == sample })
        let exp = req["expected"]!
        let decision = exp["decision"]!.string!
        var lines = ["id: \(sample)-h1", "request:", "  sample: \(sample)", "expect:", "  outcome:", "    decision: \(decision)",
                     "    intents_present: [" + exp["intents_present"]!.array.compactMap(\.string).joined(separator: ", ") + "]",
                     "    recipe: " + (exp["recipe"]?.string ?? "null")]
        if let end = ["refuse": "refusal", "person": "person"][decision] { lines.append("    ends: \(end)") }
        if sample == "r04" { lines += ["  path:", "    steps:", "      strong_reader: {mode: no recording}"] }
        return try ScenarioCodec.parse(lines.joined(separator: "\n") + "\n")
    }

    /// The fault story as H1 wrote it (before Trials T2h), resolved over r01 like the loader does.
    static let faultH1 = """
    id: r01-matcher-times-out
    extends: r01-go166-rule-change
    faults:
      - {at: matcher, kind: timeout, after_s: 30}
    people: []
    expect:
      outcome: {decision: route, ends: person, state: needs_review, review: {queue: regaff, escalated: true}}
      path:
        passes: [cutter, shortlist, matcher]
        wires:
          - {from: matcher, to: review, when: {output: result, equals: escalate}}
        avoids: [guard, interpreter, committer]
        steps: {matcher: {result: escalate, mode: "no recording"}}
      budget: {usd_max: 0.05, model_steps_max: 1, hosted_calls: 0}
    modes: [mock, mixed]
    """

    // MARK: Every story with probes

    func testEveryAcmeStoryIsWrittenWithProbes() throws {
        let all = loaded
        XCTAssertEqual(all.count, AcmeFacts.total, "31 stories (Trials T3g) and the 14 fault stories (Trials T6d)")
        for s in all {
            XCTAssertNotNil(s.probes, "\(s.id) has then: probes")
            XCTAssertTrue((s.spelling?.given ?? false) || s.extends != nil, "\(s.id) says given: (or inherits it)")
            XCTAssertNil(s.spelling?.writtenExpect, "\(s.id) writes no expect: next to its probes")
        }
    }

    /// The eleven generated samples: the probes compile to exactly the H1 expectation; both forms give the same
    /// normalised outcome and the same checks.
    func testEachSampleStoryCompilesToItsH1FormAndRunsTheSame() throws {
        let stories = Dictionary(uniqueKeysWithValues: loaded.map { ($0.id, $0) })
        let samples = ["r02", "r03", "r04", "r05", "r06", "r07", "r08", "r09", "r10", "r11", "r12"]
        for sample in samples {
            let story = try XCTUnwrap(stories.values.first { if case .sample(sample, _)? = $0.request { return $0.traces?.source?.kind == "sample" }; return false }, sample)
            let old = try h1Form(sample)
            XCTAssertEqual(story.expect, old.expect, "\(story.id): the probes compile to the H1 expectation")
            let a = run(story), b = run(old)
            XCTAssertEqual(a.result, .pass, a.line)
            XCTAssertEqual(b.result, .pass, b.line)
            XCTAssertEqual(a.outcome?.json, b.outcome?.json, "\(story.id): the same outcome")
            XCTAssertEqual(a.expectations.map(\.message), b.expectations.map(\.message), "\(story.id): the same checks")
            XCTAssertTrue(a.probes.allSatisfy { $0.status == .held }, "\(story.id): \(a.probes)")
        }
    }

    func testTheFaultStoryChecksWhatItsH1FormCheckedPlusReachesReview() throws {
        let raw = try ScenarioCodec.resolve(["r01-go166-rule-change": try XCTUnwrap(project.files["trials/scenarios/r01-go166-rule-change.yaml"]),
                                             "r01-matcher-times-out": try ProjectYAML.parse(Self.faultH1)])
        let old = try ScenarioCodec.decode(try XCTUnwrap(raw["r01-matcher-times-out"]))
        let story = try XCTUnwrap(loaded.first { $0.id == "r01-matcher-times-out" })
        XCTAssertEqual(story.expect.outcome, old.expect.outcome)
        XCTAssertEqual(story.expect.extra["budget"], old.expect.extra["budget"])
        XCTAssertEqual(story.expect.extra["never"], old.expect.extra["never"], "r01's never level is inherited either way")
        var path = try XCTUnwrap(story.expect.extra["path"]?.object)
        XCTAssertEqual(path.removeValue(forKey: "reaches"), .array(["review"]))
        XCTAssertEqual(JSONValue.object(path), old.expect.extra["path"])
        XCTAssertEqual(story.extra["faults"], old.extra["faults"])
        XCTAssertEqual(story.extra["people"], .array([]))
        let a = run(story), b = run(old)
        XCTAssertEqual(a.result, .pass, a.line)
        XCTAssertEqual(a.outcome?.json, b.outcome?.json)
        // Trials T6a: the story's safe_means findings come on top (and hold); the H1 form has none written.
        XCTAssertTrue(a.expectations.filter { $0.id.hasPrefix("safe_means") }.allSatisfy(\.ok), a.line)
        XCTAssertEqual(Set(a.expectations.map(\.id).filter { !$0.hasPrefix("safe_means") }).subtracting(b.expectations.map(\.id)), ["path.reaches"])
        XCTAssertEqual(Set(b.expectations.map(\.id).filter { !$0.hasPrefix("safe_means") }).subtracting(a.expectations.map(\.id)), [])
    }

    // MARK: The two probes for the intake's other answers

    func testToPersonAndRefusedHoldAndBreak() throws {
        func story(_ sample: String, _ probe: String) throws -> Scenario {
            try ScenarioCodec.parse("id: p\ngiven:\n  - request: {sample: \(sample)}\nthen:\n  - \(probe)\n")
        }
        XCTAssertEqual(run(try story("r07", "to_person: {intent: doc_invoice_process, reason: hidden_text}")).result, .pass)
        let wrong = run(try story("r07", "refused: {intents: [doc_invoice_process]}"))
        XCTAssertEqual(wrong.expectations.filter { !$0.ok }.map(\.message), ["decision person, expected refuse", "ends person, expected refusal"])
        XCTAssertEqual(run(try story("r10", "refused: {recipe: null, reason: \"never moves money\"}")).result, .fail, "the reason must say it")
        XCTAssertEqual(run(try story("r10", "refused: {recipe: null, reason: payment_request}")).result, .pass)
        XCTAssertThrowsError(try story("r01", "routed_to: {recipe: null}"))
        XCTAssertThrowsError(try story("r10", "refused: {gate: review}")) { e in
            XCTAssertTrue(e.localizedDescription.contains("refused has no gate"), e.localizedDescription)
        }
        XCTAssertEqual(try story("r10", "refused: {recipe: null}").probes?.first?.text, "refused {recipe: null}")
    }

    // MARK: The cast's four roles

    static let gc = "rev-acme-gc-reg", desk = "rev-acme-dir-compliance", deputy = "rev-acme-regaff", away = "rev-acme-vp-ops"

    func testTheFourRolesHaveRulesOnRealPeople() throws {
        let (cast, problems) = Cast.load(project)
        XCTAssertEqual(problems, [])
        let team = Set(Cast.knownPeople(project))
        for who in [Self.gc, Self.desk, Self.deputy, Self.away] { XCTAssertTrue(team.contains(who), "\(who) is on Acme's team") }
        XCTAssertEqual(cast.member(Self.gc)?.rules.map(\.answer), ["approve", "reject"])
        XCTAssertEqual(cast.member(Self.desk)?.rules.map(\.when.raw), [.object(["warrant.citations": ">= 1"])])
        XCTAssertEqual(cast.member(Self.deputy)?.rules.map(\.when.raw), [.object(["review.escalated": .bool(true)])])
        XCTAssertEqual(cast.member(Self.away)?.rules.map(\.answer), [ScriptedAnswer.noAnswer])
        // The compliance desk never approves an answer with no citation: it matches nothing, and the scenario fails.
        let none: JSONValue = .object(["warrant": .object(["citations": .array([])])])
        guard case .noMatch = cast.decide(who: Self.desk, gate: "review", caseValue: none) else { return XCTFail("no citation, no answer") }
    }

    /// The deputy and the away person on the virtual clock, in one run on r01: General Counsel set away like the away
    /// person (their one rule), nobody scripted. The gate reminds at +72h, the deputy (the root reviewer) takes the case
    /// at +144h and answers by their own rule, which reads that the case came up the chain.
    func testAnAwayPersonHandsTheCaseToTheDeputyWhoAnswersByTheirRule() throws {
        var (cast, _) = Cast.load(project)
        let awayRules = try XCTUnwrap(cast.member(Self.away)?.rules)
        let i = try XCTUnwrap(cast.members.firstIndex { $0.who == Self.gc })
        cast.members[i].rules = awayRules
        let s = try ScenarioCodec.parse("id: away\ngiven:\n  - request: {sample: r01}\nthen:\n  - asks: {gate: review, queue: gc-reg, after_people: {state: approved, review: {reviewer: rev-acme-regaff}}}\n")
        let r = run(s, cast: cast)
        XCTAssertEqual(r.result, .pass, r.line)
        XCTAssertEqual(r.outcome?.clock, ["+72h review: reminded rev-acme-gc-reg", "+144h review: deputy rev-acme-regaff for rev-acme-gc-reg",
                                          "+144h review: rev-acme-regaff approve"])
        let answers = try XCTUnwrap(r.evidence?.answers)
        XCTAssertEqual(answers.last?["who"]?.string, Self.deputy)
        XCTAssertEqual(answers.last?["by"]?.string, "cast")
        XCTAssertEqual(answers.last?["rule_when"], .object(["review.escalated": .bool(true)]))
    }

    /// r04: the CISO escalates and the deputy's rule answers what came up the chain (the outcome is r04's baseline).
    func testTheDeputyRuleAnswersR04() throws {
        let r = run(try XCTUnwrap(loaded.first { $0.id == "r04-soc2-stale-review" }))
        XCTAssertEqual(r.result, .pass, r.line)
        XCTAssertEqual(r.evidence?.answers.map { $0["who"]?.string ?? "" }, ["rev-acme-ciso", Self.deputy])
        XCTAssertEqual(r.evidence?.answers.last?["rule_when"], .object(["review.escalated": .bool(true)]))
    }
}

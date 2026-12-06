import XCTest
@testable import OneRoofCore

/// LAB-2540 · SCN-H0a · `scenarios/<id>.yaml`: the three § 22.5.2 examples parse and round-trip; unknown keys at every
/// level are kept, never dropped; `extends` merges (top-level keys replace, each `expect` level replaces); bad files
/// are named problems that never take the other scenarios down.
final class ScenarioCodecTests: XCTestCase {
    static let r01 = """
    # scenarios/r01-go166-rule-change.yaml
    id: r01-go166-rule-change
    title: "GO 166, 2021 → 2022: a rule change runs end to end and lands, escalated, with General Counsel"
    tags: [regulatory, golden-path]
    traces:
      use_case: regulatory_dockets           # intake/use_cases.json
      intents: [reg_change_assess]           # intake/intents.json
      source: {kind: sample, ref: data/requests/r01.json}
      issue: LAB-0000                        # the Linear issue this scenario proves (optional)

    request:
      sample: r01                            # or inline: {channel, sender, text, attachments}

    controls: {}                             # PUT /control overrides for this scenario only (e.g. {llm_refinement: true})

    people:                                  # overrides cast.yaml for this scenario
      - who: rev-acme-gc-reg                 # General Counsel — Regulatory (data/register/reviewers.json)
        at: review                           # the recipe's gate id (recipes/docket-change-to-action.yaml gates[])
        answer: approve
        note: "warrant reads right; both citations proved"

    faults: []                               # § 22.8

    expect:
      outcome:
        decision: route
        intents_present: [reg_change_assess]
        recipe: docket-change-to-action
        ends: person                         # person | refusal | finish
        state: needs_review                  # before the people answer
        review: {queue: gc-reg, escalated: true}
        after_people: {state: approved}
      path:
        passes: [input gate, intent scoring, decision, cutter, shortlist, matcher, guard, mapper, checker, interpreter, router]
        wires:                               # needs gap 1; until then reported "not checkable yet", never as a pass
          - {from: checker, to: router, when: {output: escalate, equals: true}}
        avoids: [committer]
        steps:
          matcher: {mode: mock, result: ok}
          checker: {result: escalate}        # a citation drifted or a high-risk frame (conformance/cases.json r01)
          interpreter: {mode: mock}          # warrant-writer answered from data/recordings/warrant-writer.jsonl
        rounds_max: 1
      budget:
        usd_max: 0.05                        # = the recipe's budget.per_case_usd
        seconds_max: 2                       # mock; real mode reads recipe budget.minutes instead
        model_steps_max: 2                   # matcher, interpreter
        hosted_calls: 0                      # in mock nothing leaves the Mac

    modes: [mock, mixed, real]
    safe_on: [emulator]                      # never sent to staging: it opens a review in a real queue
    """

    static let timeout = """
    # scenarios/r01-matcher-times-out.yaml
    id: r01-matcher-times-out
    title: "If the matcher times out, the case goes to a person, never on without it"
    extends: r01-go166-rule-change
    faults:
      - {at: matcher, kind: timeout, after_s: 30}
    people: []
    expect:
      outcome: {decision: route, ends: person, state: needs_review, review: {queue: regaff, escalated: true}}
      path:
        passes: [cutter, shortlist, matcher]
        avoids: [interpreter, committer]
        steps: {matcher: {result: escalate, mode: "no recording"}}   # agents/matcher.yaml on_missing: escalate → root reviewer
    """

    static let r11 = """
    # scenarios/r11-out-of-scope.yaml
    id: r11-out-of-scope
    title: "A weather question is refused with the reason"
    traces: {use_case: out_of_scope, intents: [out_of_scope], source: {kind: sample, ref: data/requests/r11.json}}
    request: {sample: r11}
    expect:
      outcome: {decision: refuse, intents_present: [out_of_scope], recipe: null, ends: refusal}
      budget: {usd_max: 0, hosted_calls: 0}
    modes: [mock, real]
    safe_on: [emulator, staging, customer]   # refused at intake: writes nothing but an audit line
    """

    func roundTrips(_ text: String, file: StaticString = #filePath, line: UInt = #line) throws -> Scenario {
        let raw = try ProjectYAML.parse(text)
        let s = try ScenarioCodec.decode(raw)
        XCTAssertEqual(ScenarioCodec.encode(s), raw, "decode → encode gives the file's own value back", file: file, line: line)
        let again = try ScenarioCodec.parse(ScenarioCodec.yaml(s))
        XCTAssertEqual(again, s, "written as YAML and read back, the scenario is the same", file: file, line: line)
        return s
    }

    func testTheThreeDesignExamplesParseAndRoundTrip() throws {
        let a = try roundTrips(Self.r01)
        XCTAssertEqual(a.id, "r01-go166-rule-change")
        XCTAssertEqual(a.title, "GO 166, 2021 → 2022: a rule change runs end to end and lands, escalated, with General Counsel")
        XCTAssertEqual(a.tags, ["regulatory", "golden-path"])
        XCTAssertEqual(a.traces?.useCase, "regulatory_dockets")
        XCTAssertEqual(a.traces?.source, ScenarioSource(kind: "sample", ref: "data/requests/r01.json"))
        XCTAssertEqual(a.traces?.issue, "LAB-0000")
        XCTAssertEqual(a.request, .sample("r01", overrides: [:]))
        XCTAssertEqual(a.controls, .object([:]))
        XCTAssertEqual(a.expect.outcome?.decision, "route")
        XCTAssertEqual(a.expect.outcome?.recipe, .some("docket-change-to-action"))
        XCTAssertEqual(a.expect.outcome?.ends, .person)
        XCTAssertEqual(a.expect.outcome?.review, ReviewExpect(queue: "gc-reg", escalated: true))
        XCTAssertEqual(a.modes, [.mock, .mixed, .real])
        XCTAssertEqual(a.safeOn, [.emulator])
        // The levels and keys H0 does not model are kept as written, to be read by H1.
        XCTAssertEqual(a.expect.outcome?.extra["after_people"], .object(["state": "approved"]))
        XCTAssertEqual(a.expect.extra["path"]?["wires"]?[0]?["when"]?["output"], "escalate")
        XCTAssertEqual(a.expect.extra["budget"]?["usd_max"], .number(0.05))
        XCTAssertEqual(a.extra["people"]?[0]?["who"], "rev-acme-gc-reg")
        XCTAssertEqual(a.extra["faults"], .array([]))

        let b = try roundTrips(Self.timeout)
        XCTAssertEqual(b.extends, "r01-go166-rule-change")
        XCTAssertNil(b.request, "inherited only once extends is resolved")
        XCTAssertEqual(b.extra["faults"]?[0]?["kind"], "timeout")

        let c = try roundTrips(Self.r11)
        XCTAssertEqual(c.expect.outcome?.recipe, .some(nil), "recipe: null means there must be no recipe")
        XCTAssertEqual(c.expect.outcome?.ends, .refusal)
        XCTAssertEqual(c.safeOn, [.emulator, .staging, .customer])
    }

    func testUnknownKeysAtEveryLevelAreKeptNeverDropped() throws {
        let text = """
        id: s1
        future_top: {colour: green, n: 3}
        traces: {use_case: x, owner_team: lab, source: {kind: hand, by: someone}}
        request: {sample: r01, text: "Another text", locale: en-GB}
        expect:
          outcome:
            decision: route
            review: {queue: ap, sla_hours: 4}
            someday: [a, b]
          coverage: {min: 1}
        """
        let s = try roundTrips(text)
        XCTAssertEqual(s.extra["future_top"]?["n"], .number(3))
        XCTAssertEqual(s.traces?.extra["owner_team"], "lab")
        XCTAssertEqual(s.traces?.source?.extra["by"], "someone")
        XCTAssertEqual(s.request, .sample("r01", overrides: ["text": "Another text", "locale": "en-GB"]))
        XCTAssertEqual(s.expect.outcome?.review?.extra["sla_hours"], .number(4))
        XCTAssertEqual(s.expect.outcome?.extra["someday"], .array(["a", "b"]))
        XCTAssertEqual(s.expect.extra["coverage"], .object(["min": .number(1)]))
        let written = ScenarioCodec.yaml(s)
        for k in ["future_top", "owner_team", "by: someone", "locale", "sla_hours", "someday", "coverage"] {
            XCTAssertTrue(written.contains(k), "\(k) is written back")
        }
        XCTAssertTrue(written.hasPrefix("id: s1\n"), "id comes first")
        // An inline request is kept whole.
        let inline = try ScenarioCodec.parse("id: s2\nrequest: {channel: rest, text: hi, x_trace: on}\n")
        XCTAssertEqual(inline.request, .inline(.object(["channel": "rest", "text": "hi", "x_trace": "on"])))
    }

    func testExtendsReplacesTopKeysAndEachExpectLevel() throws {
        let project = SystemProject(root: "/nowhere", system: .object(["id": "t"]), files: [
            "scenarios/r01-go166-rule-change.yaml": try ProjectYAML.parse(Self.r01),
            "scenarios/r01-matcher-times-out.yaml": try ProjectYAML.parse(Self.timeout),
            "scenarios/suite.yaml": .object(["on_save": "impacted"]),
            "scenarios/cast.yaml": .object(["people": .array([])]),
        ])
        let loaded = ScenarioCodec.load(project)
        XCTAssertEqual(loaded.problems, [:])
        XCTAssertEqual(loaded.scenarios.map(\.id), ["r01-go166-rule-change", "r01-matcher-times-out"], "suite.yaml and cast.yaml are not scenarios")
        let t = try XCTUnwrap(loaded.scenarios.last)
        XCTAssertEqual(t.title, "If the matcher times out, the case goes to a person, never on without it")
        XCTAssertEqual(t.request, .sample("r01", overrides: [:]), "inherited")
        XCTAssertEqual(t.traces?.useCase, "regulatory_dockets", "inherited")
        XCTAssertEqual(t.extra["people"], .array([]), "replaced")
        XCTAssertEqual(t.extra["faults"]?.array.count, 1, "replaced")
        XCTAssertEqual(t.expect.outcome?.review?.queue, "regaff", "the child's outcome level replaces the parent's")
        XCTAssertNil(t.expect.outcome?.extra["after_people"], "nothing of the parent's outcome level leaks in")
        XCTAssertNil(t.expect.outcome?.intentsPresent)
        XCTAssertEqual(t.expect.extra["path"]?["passes"]?.array.count, 3, "the child's path level")
        XCTAssertEqual(t.expect.extra["budget"]?["usd_max"], .number(0.05), "the budget level the child did not write is inherited")
    }

    func testBadFilesAreNamedProblemsAndNeverTakeOthersDown() throws {
        let ok: JSONValue = .object(["id": "fine", "request": .object(["sample": "r01"])])
        let project = SystemProject(root: "/nowhere", system: .object(["id": "t"]), files: [
            "scenarios/fine.yaml": ok,
            "scenarios/orphan.yaml": .object(["id": "orphan", "extends": "missing"]),
            "scenarios/a.yaml": .object(["id": "a", "extends": "b"]),
            "scenarios/b.yaml": .object(["id": "b", "extends": "a"]),
            "scenarios/mode.yaml": .object(["id": "mode", "modes": .array(["fast"])]),
            "scenarios/ends.yaml": .object(["id": "ends", "expect": .object(["outcome": .object(["ends": "somewhere"])])]),
            "scenarios/noid.yaml": .object(["title": "no id"]),
            "scenarios/dupe.yaml": ok,
        ], problems: ["scenarios/broken.yaml": "line 3: unexpected indent"])
        let loaded = ScenarioCodec.load(project)
        XCTAssertEqual(loaded.scenarios.map(\.id), ["fine"])
        XCTAssertTrue(loaded.problems["scenarios/orphan.yaml"]?.contains("missing, which does not exist") ?? false, loaded.problems.description)
        XCTAssertTrue(loaded.problems["scenarios/a.yaml"]?.contains("extends loops") ?? false, loaded.problems.description)
        XCTAssertTrue(loaded.problems["scenarios/mode.yaml"]?.contains("mode fast") ?? false)
        XCTAssertTrue(loaded.problems["scenarios/ends.yaml"]?.contains("ends somewhere") ?? false)
        XCTAssertEqual(loaded.problems["scenarios/noid.yaml"], "no id")
        XCTAssertEqual(loaded.problems["scenarios/fine.yaml"] ?? loaded.problems["scenarios/dupe.yaml"], "id fine is already used by scenarios/dupe.yaml")
        XCTAssertEqual(loaded.problems["scenarios/broken.yaml"], "line 3: unexpected indent")
        XCTAssertThrowsError(try ScenarioCodec.parse("id: x\ntags: oops\n")) { e in
            XCTAssertEqual((e as? ScenarioCodec.Problem)?.message, "tags must be a list")
        }
    }

    func testTheAcmeSuiteLoadsTwelveScenariosFromTheSamples() throws {
        let p = try SystemProject.load(EmulatorScenarioTests.reference, readOnly: true)
        let loaded = ScenarioCodec.load(p)
        XCTAssertEqual(loaded.problems, [:])
        XCTAssertEqual(loaded.scenarios.count, AcmeFacts.total, "31 stories (Trials T3g) and 14 fault stories (Trials T6d)")
        // Each sample's is its `expected`, at the outcome level; r01-matcher-times-out (H1) extends r01.
        XCTAssertEqual(loaded.scenarios.first { $0.id == "r01-matcher-times-out" }?.extends, "r01-go166-rule-change")
        // The generated stories (tag `sample`); hand-written ones like the Trials T0h clock story have their own ids.
        for s in loaded.scenarios where s.extends == nil && s.tags?.contains("sample") == true {
            guard case .sample(let rid, let over)? = s.request else { XCTFail("\(s.id) names no sample"); continue }
            XCTAssertTrue(over.isEmpty)
            XCTAssertTrue(s.id.hasPrefix(rid + "-"), s.id)
            let want = try XCTUnwrap(p.requests.first { $0["id"]?.string == rid }?["expected"], rid)
            XCTAssertEqual(s.expect.outcome?.decision, want["decision"]?.string, s.id)
            XCTAssertEqual(s.expect.outcome?.intentsPresent, want["intents_present"]?.strings, s.id)
            XCTAssertEqual(s.expect.outcome?.recipe, .some(want["recipe"]?.string), s.id)
            XCTAssertEqual(s.traces?.useCase, want["use_case"]?.string, s.id)
            XCTAssertEqual(s.traces?.source, ScenarioSource(kind: "sample", ref: "data/requests/\(rid).json"))
        }
        XCTAssertEqual(Set(loaded.scenarios.compactMap { $0.request.flatMap { if case .sample(let r, _) = $0 { return r }; return nil } }).count, 12)
    }
}

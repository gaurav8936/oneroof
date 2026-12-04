import XCTest
@testable import OneRoofCore

/// LAB-2543 · SCN-H0d · System rules R3, R5, R6 (§ 22.7.1), one pass and one fail (or more) per rule, on hand-made
/// evidence shaped like the emulator's case and trace.
final class SystemRuleTests: XCTestCase {
    func step(_ role: String, by: String = "code", mode: String = "real", decidedBy: String = "deterministic", result: String = "ok",
              recordedFrom: JSONValue = .null, summary: String = "did its part") -> JSONValue {
        .object(["role": .string(role), "by": .string(by), "mode": .string(mode), "decided_by": .string(decidedBy), "result": .string(result),
                 "recorded_from": recordedFrom, "output_summary": .string(summary)])
    }

    func intakeStep(_ name: String, mode: String = "real", decidedBy: String = "code") -> JSONValue {
        .object(["step": .string(name), "mode": .string(mode), "decided_by": .string(decidedBy)])
    }

    func evidence(state: String = "needs_review", steps: [JSONValue] = [], intake: [JSONValue]? = nil, decisions: [JSONValue] = [],
                  refinement: JSONValue = .null, error: String? = nil) -> ScenarioEvidence {
        let it = intake ?? ["schema", "input gate", "intent scoring", "allowed?", "decision"].map { intakeStep($0) }
        var c: [String: JSONValue] = ["state": .string(state), "steps": .array(steps), "intake_trace": .array(it), "decisions": .array(decisions)]
        if let error { c["error"] = .string(error) }
        return ScenarioEvidence(intake: .object(["decision": "route", "refinement": refinement]), caseValue: .object(c))
    }

    func problems(_ r: any SystemRule, _ e: ScenarioEvidence, _ ctx: RuleContext = RuleContext()) -> [String] { r.check(e, ctx) }

    // MARK: R3

    func testR3PassesAtAPersonARefusalOrAFinishLine() {
        for s in ["needs_review", "with_person", "refused", "committed", "approved", "escalated"] {
            XCTAssertEqual(problems(R3EndsSomewhere(), evidence(state: s)), [], s)
        }
        XCTAssertEqual(problems(R3EndsSomewhere(), evidence(state: "failed"), RuleContext(expectedState: "failed")), [], "failed is fine when the scenario expects it")
    }

    func testR3FailsWhenACaseEndsNowhere() {
        XCTAssertEqual(problems(R3EndsSomewhere(), evidence(state: "running")),
                       ["the case ended in running, not at a person, a refusal or a finish line"])
        XCTAssertEqual(problems(R3EndsSomewhere(), evidence(state: "failed", error: "no docket pair")),
                       ["the case ended in failed (no docket pair), not at a person, a refusal or a finish line"])
        XCTAssertEqual(problems(R3EndsSomewhere(), ScenarioEvidence(intake: .object([:]))), ["no case: the request ended nowhere"])
    }

    // MARK: R5

    func testR5PassesForRecordingsSaidOutLoudMissesTemplatesAndSwitchedOnSlots() {
        let honest = [
            step("cutter"),
            step("matcher", by: "small-model", mode: "mock", decidedBy: "recording", recordedFrom: .object(["model": "cross-encoder"])),
            step("matcher", by: "small-model", mode: "no recording", decidedBy: "no recording", result: "escalate", summary: "no recording: sent to a person"),
            step("strong_reader", by: "model", mode: "no recording", decidedBy: "no recording", result: "ok", summary: "0 of 2 read; no recording for total → review"),
            step("interpreter", by: "model", mode: "real", decidedBy: "template (no recording)"),
            step("judge", by: "model", mode: "skipped", decidedBy: "skipped", result: "skipped"),
        ]
        XCTAssertEqual(problems(R5NothingInvented(), evidence(steps: honest)), [])
        let slot = step("matcher", by: "small-model", mode: "real", decidedBy: "model")
        XCTAssertEqual(problems(R5NothingInvented(), evidence(steps: [slot]), RuleContext(mode: .mixed, slotRoles: ["matcher"])), [])
    }

    func testR5FailsWhenAModelAnswerHasNoSource() {
        let mockNoSource = step("matcher", by: "small-model", mode: "mock", decidedBy: "recording")
        XCTAssertEqual(problems(R5NothingInvented(), evidence(steps: [mockNoSource])), ["matcher answered as a recording but names none (no recorded_from)"])
        // A live answer in an all-mock run, or from a role with no slot switched on, came from nowhere.
        let live = step("interpreter", by: "model", mode: "real", decidedBy: "model")
        XCTAssertEqual(problems(R5NothingInvented(), evidence(steps: [live])), ["interpreter answered as a live model (mode real) with no slot switched on"])
        XCTAssertEqual(problems(R5NothingInvented(), evidence(steps: [live]), RuleContext(mode: .mixed, slotRoles: ["matcher"])).count, 1)
        // A miss that still claims a model decided (the strong reader before LAB-2538) is not said out loud.
        let quietMiss = step("strong_reader", by: "model", mode: "no recording", decidedBy: "model", result: "ok")
        XCTAssertEqual(problems(R5NothingInvented(), evidence(steps: [quietMiss])), ["strong_reader had no recording and did not say what happened instead"])
        let odd = step("extractor", by: "model", mode: "guess")
        XCTAssertEqual(problems(R5NothingInvented(), evidence(steps: [odd])), ["extractor has mode guess: not a recording, a slot or a said-out-loud miss"])
        // The intake's refinement model, when switched on.
        let refine = ["schema", "intent scoring"].map { intakeStep($0) } + [intakeStep("refinement", mode: "mock", decidedBy: "mock")]
        XCTAssertEqual(problems(R5NothingInvented(), evidence(intake: refine, refinement: .object(["mode": "mock", "recorded_from": .null]))),
                       ["refinement answered as a recording but names none"])
        XCTAssertEqual(problems(R5NothingInvented(), evidence(intake: refine, refinement: .object(["mode": "mock", "recorded_from": .object(["model": "m"])]))), [])
    }

    // MARK: R6

    func testR6PassesWhenEveryStepAndAnswerSaysWhoDecided() {
        let e = evidence(steps: [step("cutter", decidedBy: "fingerprint")], decisions: [.object(["decision": "approve", "reviewer": "rev-acme-gc-reg"])])
        XCTAssertEqual(problems(R6EveryStepSaysWhoDecided(), e), [])
    }

    func testR6FailsOnAStepOrAGateAnswerWithNobody() {
        let e = evidence(steps: [step("mapper", decidedBy: " ")], intake: [intakeStep("schema", decidedBy: "")],
                         decisions: [.object(["decision": "approve", "reviewer": ""])])
        XCTAssertEqual(problems(R6EveryStepSaysWhoDecided(), e), ["step schema does not say who decided", "step mapper does not say who decided",
                                                                 "a gate answer (approve) names no reviewer"])
    }

    // MARK: All rules on a run

    func testEveryRuleRunsOnEveryRunAndOneBrokenRuleFailsTheScenario() throws {
        let findings = SystemRules.check(evidence(state: "running"), RuleContext())
        XCTAssertEqual(findings.map(\.id), ["R3", "R5", "R6"])
        XCTAssertEqual(findings.map(\.ok), [false, true, true])
        XCTAssertEqual(findings[1].message, R5NothingInvented().title)
        // On a real run: a scenario whose case is still running would fail with the rule's line.
        let run = ScenarioRun(scenario: "s", mode: .mock, target: .emulator, evidence: nil, outcome: nil, expectations: [], rules: findings,
                              notCheckable: [], seconds: 0, result: .fail)
        XCTAssertEqual(run.line, "s: R3 the case ended in running, not at a person, a refusal or a finish line")
    }
}

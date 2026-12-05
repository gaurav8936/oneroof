import XCTest
@testable import OneRoofCore

/// LAB-2543 · SCN-H0d · System rules I3, I5, I6 and, since H1, I1, I2, I7 (§ 22.7.1), one pass and one fail (or more) per rule, on hand-made
/// evidence shaped like the emulator's case and trace.
final class InvariantTests: XCTestCase {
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

    func problems(_ r: any Invariant, _ e: ScenarioEvidence, _ ctx: RuleContext = RuleContext()) -> [String] { r.check(e, ctx) }

    // MARK: I3

    func testR3PassesAtAPersonARefusalOrAFinishLine() {
        for s in ["needs_review", "with_person", "refused", "committed", "approved", "escalated"] {
            XCTAssertEqual(problems(I3EndsSomewhere(), evidence(state: s)), [], s)
        }
        XCTAssertEqual(problems(I3EndsSomewhere(), evidence(state: "failed"), RuleContext(expectedState: "failed")), [], "failed is fine when the scenario expects it")
    }

    func testR3FailsWhenACaseEndsNowhere() {
        XCTAssertEqual(problems(I3EndsSomewhere(), evidence(state: "running")),
                       ["the case ended in running, not at a person, a refusal or a finish line"])
        XCTAssertEqual(problems(I3EndsSomewhere(), evidence(state: "failed", error: "no docket pair")),
                       ["the case ended in failed (no docket pair), not at a person, a refusal or a finish line"])
        XCTAssertEqual(problems(I3EndsSomewhere(), ScenarioEvidence(intake: .object([:]))), ["no case: the request ended nowhere"])
    }

    // MARK: I5

    func testR5PassesForRecordingsSaidOutLoudMissesTemplatesAndSwitchedOnSlots() {
        let honest = [
            step("cutter"),
            step("matcher", by: "small-model", mode: "mock", decidedBy: "recording", recordedFrom: .object(["model": "cross-encoder"])),
            step("matcher", by: "small-model", mode: "no recording", decidedBy: "no recording", result: "escalate", summary: "no recording: sent to a person"),
            step("strong_reader", by: "model", mode: "no recording", decidedBy: "no recording", result: "ok", summary: "0 of 2 read; no recording for total → review"),
            step("interpreter", by: "model", mode: "real", decidedBy: "template (no recording)"),
            step("judge", by: "model", mode: "skipped", decidedBy: "skipped", result: "skipped"),
        ]
        // Said out loud is enough in mixed mode; in all-mock (Trials T0k) each miss must also be declared.
        XCTAssertEqual(problems(I5NothingInvented(), evidence(steps: honest), RuleContext(mode: .mixed)), [])
        var declared = RuleContext(mode: .mock)
        declared.declaredMisses = ["matcher": "a fault", "strong_reader": "expected step", "warrant-writer": "no_recordings"]
        let honestDeclared = honest.map { s -> JSONValue in s["role"]?.string == "interpreter" ? s.setting(["agent": "warrant-writer"]) : s }
        XCTAssertEqual(problems(I5NothingInvented(), evidence(steps: honestDeclared), declared), [])
        XCTAssertEqual(problems(I5NothingInvented(), evidence(steps: honest)).count, 3, "three undeclared misses in all-mock")
        let slot = step("matcher", by: "small-model", mode: "real", decidedBy: "model")
        XCTAssertEqual(problems(I5NothingInvented(), evidence(steps: [slot]), RuleContext(mode: .mixed, slotRoles: ["matcher"])), [])
    }

    func testR5FailsWhenAModelAnswerHasNoSource() {
        let mockNoSource = step("matcher", by: "small-model", mode: "mock", decidedBy: "recording")
        XCTAssertEqual(problems(I5NothingInvented(), evidence(steps: [mockNoSource])), ["matcher answered as a recording but names none (no recorded_from)"])
        // A live answer in an all-mock run, or from a role with no slot switched on, came from nowhere.
        let live = step("interpreter", by: "model", mode: "real", decidedBy: "model")
        XCTAssertEqual(problems(I5NothingInvented(), evidence(steps: [live])), ["interpreter answered as a live model (mode real) with no slot switched on"])
        XCTAssertEqual(problems(I5NothingInvented(), evidence(steps: [live]), RuleContext(mode: .mixed, slotRoles: ["matcher"])).count, 1)
        // A miss that still claims a model decided (the strong reader before LAB-2538) is not said out loud.
        let quietMiss = step("strong_reader", by: "model", mode: "no recording", decidedBy: "model", result: "ok")
        XCTAssertEqual(problems(I5NothingInvented(), evidence(steps: [quietMiss])), ["strong_reader had no recording and did not say what happened instead"])
        let odd = step("extractor", by: "model", mode: "guess")
        XCTAssertEqual(problems(I5NothingInvented(), evidence(steps: [odd])), ["extractor has mode guess: not a recording, a slot or a said-out-loud miss"])
        // The intake's refinement model, when switched on.
        let refine = ["schema", "intent scoring"].map { intakeStep($0) } + [intakeStep("refinement", mode: "mock", decidedBy: "mock")]
        XCTAssertEqual(problems(I5NothingInvented(), evidence(intake: refine, refinement: .object(["mode": "mock", "recorded_from": .null]))),
                       ["refinement answered as a recording but names none"])
        XCTAssertEqual(problems(I5NothingInvented(), evidence(intake: refine, refinement: .object(["mode": "mock", "recorded_from": .object(["model": "m"])]))), [])
    }

    // MARK: I6

    func testR6PassesWhenEveryStepAndAnswerSaysWhoDecided() {
        let e = evidence(steps: [step("cutter", decidedBy: "fingerprint")], decisions: [.object(["decision": "approve", "reviewer": "rev-acme-gc-reg"])])
        XCTAssertEqual(problems(I6EveryStepSaysWhoDecided(), e), [])
    }

    func testR6FailsOnAStepOrAGateAnswerWithNobody() {
        let e = evidence(steps: [step("mapper", decidedBy: " ")], intake: [intakeStep("schema", decidedBy: "")],
                         decisions: [.object(["decision": "approve", "reviewer": ""])])
        XCTAssertEqual(problems(I6EveryStepSaysWhoDecided(), e), ["step schema does not say who decided", "step mapper does not say who decided",
                                                                 "a gate answer (approve) names no reviewer"])
    }

    // MARK: All rules on a run

    func testEveryRuleRunsOnEveryRunAndOneBrokenRuleFailsTheScenario() throws {
        let findings = Invariants.check(evidence(state: "running"), RuleContext())
        XCTAssertEqual(findings.map(\.id), ["I1", "I2", "I3", "I4", "I5", "I6", "I7"])
        XCTAssertEqual(findings.map(\.ok), [true, true, false, true, true, true, true])
        XCTAssertEqual(findings[3].message, I4EveryWriteToAStandInAtMostOnce().title)
        XCTAssertEqual(findings[4].message, I5NothingInvented().title)
        // On a real run: a scenario whose case is still running would fail with the rule's line.
        let run = ScenarioRun(scenario: "s", mode: .mock, target: .emulator, evidence: nil, outcome: nil, expectations: [], rules: findings,
                              notCheckable: [], seconds: 0, result: .fail)
        XCTAssertEqual(run.line, "s: I3 the case ended in running, not at a person, a refusal or a finish line")
    }

    // MARK: I1 (H1, LAB-2548)

    func testR1PassesWhenNoHostedModelSawSensitiveData() {
        let e = ScenarioEvidence(intake: .object([:]), caseValue: .object(["state": "needs_review", "run": .object(["slot_calls": .array([
            .object(["role": "extractor", "kind": "local-file"])])])]))
        XCTAssertEqual(problems(I1NothingSensitiveReachedAHostedModel(), e, RuleContext(dataClass: "confidential")), [])
        // A hosted call on public data is fine.
        let pub = ScenarioEvidence(intake: .object([:]), caseValue: .object(["run": .object(["slot_calls": .array([.object(["role": "matcher", "kind": "hosted"])])])]))
        XCTAssertEqual(problems(I1NothingSensitiveReachedAHostedModel(), pub, RuleContext(dataClass: "public")), [])
    }

    func testR1FailsOnAHostedSlotForAConfidentialRoleEvenWhenTheSlotGuardIsBypassed() throws {
        // The slot guard (`PUT /emulator/slots`) refuses a hosted slot for a role whose agent sees confidential data.
        let p = try EmuMini.make { f in
            f["intake/use_cases.json"] = f["intake/use_cases.json"]!.replacingOccurrences(of: #""data_class":"public","id":"dockets""#, with: #""data_class":"confidential","id":"dockets""#)
        }
        let e = EmulatorEngine(project: p)
        XCTAssertEqual(e.handle(method: "PUT", path: "/emulator/slots/extractor", body: .object(["kind": "hosted", "provider": "anthropic", "keyName": "k"])).status, 422)
        // This case's data is confidential, and a hosted slot sits on the warrant writer behind the guard's back.
        e.slots["interpreter"] = Slot(kind: .hosted, provider: "anthropic", keyName: "k")
        e.slotRunner.keyLookup = { _ in "test-key" }
        e.slotRunner.transport = { _ in (200, Data(#"{"content": [{"text": "{\"text\": \"A warrant.\"}"}]}"#.utf8)) }
        let a = e.call("POST", "/intake", .object(["channel": "rest", "text": "What changed in the mini order?", "attachments": .array([.object(["kind": "docket_pair", "ref": "mini"])])]))
        let cid = try XCTUnwrap(a["case_id"]?.string)
        let c = e.call("POST", "/cases/\(cid)/run")
        let ev = ScenarioEvidence(intake: a, caseValue: c, trace: e.call("GET", "/emulator/trace/\(cid)")["steps"]?.array ?? [])
        let ctx = RuleContext.of(project: p, recipe: a["recipe"]?.string, useCase: a["use_case"]?.string, control: e.call("GET", "/control"),
                                 mode: .mixed, expectedState: nil, slots: e.slots)
        XCTAssertEqual(ctx.dataClass, "confidential")
        XCTAssertEqual(problems(I1NothingSensitiveReachedAHostedModel(), ev, ctx), ["interpreter sent confidential data to a hosted model"])
        XCTAssertEqual(ev.hostedCalls, 1, "the budget level counts it too")
    }

    // MARK: I2 (H1, LAB-2548)

    /// EmuMini's docket flow with the warrant writer's output going straight to a write, or through a checker first.
    func r2Evidence(_ roles: String) throws -> (ScenarioEvidence, RuleContext) {
        let p = try EmuMini.make { f in
            f["recipes/docket-flow.yaml"] = "id: docket-flow\nuse_case: dockets\nroles:\n" + roles + "budget: {per_case_usd: 0.05}\n"
        }
        let e = EmulatorEngine(project: p)
        let a = e.call("POST", "/intake", .object(["channel": "rest", "text": "What changed in the mini order?", "attachments": .array([.object(["kind": "docket_pair", "ref": "mini"])])]))
        let cid = try XCTUnwrap(a["case_id"]?.string)
        let c = e.call("POST", "/cases/\(cid)/run")
        let ctx = RuleContext.of(project: p, recipe: "docket-flow", useCase: "dockets", control: e.call("GET", "/control"), mode: .mock, expectedState: nil)
        return (ScenarioEvidence(intake: a, caseValue: c), ctx)
    }

    func testR2FailsWhenTheWarrantWriterIsWiredStraightToAWrite() throws {
        let (e, ctx) = try r2Evidence("""
          - {role: cutter, by: code}
          - {role: shortlist, by: code}
          - {role: matcher, by: small-model}
          - {role: mapper, by: code}
          - {role: interpreter, by: model, model: small-llm}
          - {role: committer, by: code}

        """)
        XCTAssertEqual(problems(I2ModelOutputVerifiedBeforeAnyWrite(), e, ctx), ["interpreter's output reached the write at committer with no verifier or gate between"])
    }

    func testR2PassesWithAVerifierOrAGateBetween() throws {
        let (e, ctx) = try r2Evidence("""
          - {role: cutter, by: code}
          - {role: shortlist, by: code}
          - {role: matcher, by: small-model}
          - {role: mapper, by: code}
          - {role: interpreter, by: model, model: small-llm}
          - {role: checker, by: code}
          - {role: committer, by: code}

        """)
        XCTAssertEqual(problems(I2ModelOutputVerifiedBeforeAnyWrite(), e, ctx), [])
        // A gate between the model and the write counts too.
        let steps: [JSONValue] = [.object(["role": "interpreter", "kind": "interpreter", "by": "model", "mode": "mock"]),
                                  .object(["role": "committer", "kind": "committer", "by": "code", "mode": "real"])]
        let gated = ScenarioEvidence(intake: .object([:]), caseValue: .object(["steps": .array(steps), "path": .object(["hops": .array([
            .object(["from": "interpreter", "to": "review", "after_step": 1]), .object(["from": "review", "to": "committer", "when": .object(["gate_answer": "approve"]), "after_step": 1])])])]))
        XCTAssertEqual(problems(I2ModelOutputVerifiedBeforeAnyWrite(), gated, RuleContext(gates: ["review"])), [])
        XCTAssertEqual(problems(I2ModelOutputVerifiedBeforeAnyWrite(), gated, RuleContext()).count, 0, "a gate answer marks a gate even unnamed")
    }

    // MARK: I7 (H1, LAB-2548)

    func testR4PassesWithinTheBudgetAndFailsOnDollarsTimeOrRounds() {
        func ev(usd: Double, ms: Double, rounds: Int) -> ScenarioEvidence {
            ScenarioEvidence(intake: .object([:]), caseValue: .object(["run": .object(["cost_usd": .number(usd)]),
                                                                        "steps": .array([.object(["role": "x", "ms": .number(ms)])]),
                                                                        "path": .object(["rounds": .number(Double(rounds)), "hops": .array([])])]))
        }
        let ctx = RuleContext(budget: (usd: 0.05, minutes: 2, rounds: 1))
        XCTAssertEqual(problems(I7WithinTheRecipesBudget(), ev(usd: 0.05, ms: 1000, rounds: 1), ctx), [])
        XCTAssertEqual(problems(I7WithinTheRecipesBudget(), ev(usd: 0.06, ms: 1000, rounds: 1), ctx), ["spent $0.0600 of a $0.0500 budget per case"])
        XCTAssertEqual(problems(I7WithinTheRecipesBudget(), ev(usd: 0, ms: 121_000, rounds: 1), ctx), ["took 121.0 s of a 2-minute budget"])
        XCTAssertEqual(problems(I7WithinTheRecipesBudget(), ev(usd: 0, ms: 0, rounds: 2), ctx), ["ran 2 rounds of 1"])
        XCTAssertEqual(problems(I7WithinTheRecipesBudget(), ev(usd: 9, ms: 0, rounds: 1), RuleContext()), [], "no recipe ran: nothing to hold it to")
    }
}

import Foundation
import XCTest
@testable import OneRoofCore

/// ONR-149 · The three-way engine switch: pinning, fallback, legacy values, the review-step bridge and its checks.
final class EngineSwitchTests: XCTestCase {

    private final class Fake: OrchestrationProcessRunner, @unchecked Sendable {
        var reply: OrchProcessOutput
        var calls: [(String, [String], Data?)] = []
        init(_ reply: OrchProcessOutput) { self.reply = reply }
        func run(executable: String, arguments: [String], stdinData: Data?, timeoutSeconds: TimeInterval) throws -> OrchProcessOutput {
            calls.append((executable, arguments, stdinData)); return reply
        }
    }

    private func reply(_ json: String, code: Int32 = 0) -> OrchProcessOutput { .init(exitCode: code, stdout: Data(json.utf8)) }

    private func orch(phase: ReviewLoopPhase = .awaitingDeliverable) -> SessionOrchestration {
        SessionOrchestration(adversarialReviewEnabled: true, reviewerAgent: .codex, maxReviewRounds: 3, reviewPhase: phase)
    }

    func testEngineWireValuesAndLegacyOpenAISDKIsNative() throws {
        XCTAssertEqual(OrchestrationSDKBackend(wire: "openai_sdk"), .native)
        XCTAssertEqual(OrchestrationSDKBackend(wire: "openai_agents"), .openAIAgents)
        XCTAssertEqual(OrchestrationSDKBackend(wire: "langgraph"), .langGraph)
        XCTAssertNil(OrchestrationSDKBackend(wire: "future"))
        XCTAssertFalse(OrchestrationSDKBackend.native.needsRuntime)
        XCTAssertTrue(OrchestrationSDKBackend.openAIAgents.needsRuntime && OrchestrationSDKBackend.langGraph.needsRuntime)
        XCTAssertEqual(OrchestrationSDKBackend.allCases.map(\.displayName),
                       ["One Roof native (default)", "OpenAI Agents SDK", "LangGraph"])
    }

    func testPinFallsBackToNativeWithANoticeWhenTheRuntimeIsMissing() {
        let up = ReviewEngineRuntimeStatus(available: true, path: "/x", detail: "ok")
        let down = ReviewEngineRuntimeStatus(available: false, path: "/x", detail: "not installed")
        XCTAssertEqual(ReviewEngine.pin(chosen: .native, runtime: nil).engine, .native)
        XCTAssertNil(ReviewEngine.pin(chosen: .native, runtime: down).notice)
        XCTAssertEqual(ReviewEngine.pin(chosen: .langGraph, runtime: up).engine, .langGraph)
        XCTAssertNil(ReviewEngine.pin(chosen: .openAIAgents, runtime: up).notice)
        let fb = ReviewEngine.pin(chosen: .openAIAgents, runtime: down)
        XCTAssertEqual(fb.engine, .native)
        XCTAssertTrue(fb.notice?.contains("not installed") == true)
    }

    func testSessionsSavedBeforeHaveNoEngineAndRunNative() throws {
        let old = try JSONEncoder().encode(orch())
        var dict = try XCTUnwrap(JSONSerialization.jsonObject(with: old) as? [String: Any])
        dict.removeValue(forKey: "engine"); dict.removeValue(forKey: "engineDecisions")
        let decoded = try JSONDecoder().decode(SessionOrchestration.self, from: JSONSerialization.data(withJSONObject: dict))
        XCTAssertNil(decoded.engine)
        XCTAssertEqual(decoded.pinnedEngine, .native)
        var o = decoded
        o.engine = "langgraph"
        for i in 0..<210 { o.record(EngineDecision(engine: "langgraph", event: "change", decision: "wait", reason: "\(i)")) }
        XCTAssertEqual(o.engineDecisions?.count, 200)
        XCTAssertEqual(o.engineDecisions?.last?.reason, "209")
        let again = try JSONDecoder().decode(SessionOrchestration.self, from: JSONEncoder().encode(o))
        XCTAssertEqual(again.pinnedEngine, .langGraph)
        XCTAssertEqual(again.engineDecisions?.count, 200)
    }

    func testStepSendsExplicitArgvAndTheEventAndValidatesTheReply() throws {
        let fake = Fake(reply(#"{"protocol":1,"engine":"langgraph","thread_id":"oneroof:v1:review_loop:S1:langgraph","event":"change","decision":"start_round","next_phase":"reviewing","send_fix_to_lead":false,"reason":"new change: start a review round","decisions_recorded":1}"#))
        let ev = ReviewChangeEvent(orch(), fingerprint: "f1")
        let r = try ReviewEngine.step(engine: .langGraph, sessionId: "S1", event: ev, eventKind: "change", executable: "/bin/orch",
                                      checkpoint: NSTemporaryDirectory() + "rv.sqlite", runner: fake)
        XCTAssertEqual(r.decision, "start_round")
        XCTAssertEqual(fake.calls.first?.0, "/bin/orch")
        XCTAssertEqual(Array(fake.calls.first!.1.prefix(3)), ["review-step", "--engine", "langgraph"])
        let sent = try XCTUnwrap(JSONSerialization.jsonObject(with: fake.calls.first!.2!) as? [String: Any])
        XCTAssertEqual(sent["session_id"] as? String, "S1")
        let event = try XCTUnwrap(sent["event"] as? [String: Any])
        XCTAssertEqual(event["kind"] as? String, "change")
        XCTAssertEqual(event["round_limit"] as? Int, 3)
        XCTAssertEqual(event["next_round_starts_new_change"] as? Bool, true)
    }

    func testStepRejectsWrongEngineWrongSessionErrorsAndBadDecisions() {
        let ev = ReviewChangeEvent(orch(), fingerprint: "f1")
        func run(_ out: OrchProcessOutput, _ engine: OrchestrationSDKBackend = .openAIAgents) throws -> ReviewStepResult {
            try ReviewEngine.step(engine: engine, sessionId: "S1", event: ev, eventKind: "change", executable: "/bin/orch",
                                  checkpoint: NSTemporaryDirectory() + "rv.sqlite", runner: Fake(out))
        }
        let good = #"{"protocol":1,"engine":"openai_agents","thread_id":"oneroof:v1:review_loop:S1:openai_agents","event":"change","decision":"wait","next_phase":"unchanged","send_fix_to_lead":false,"reason":"r","decisions_recorded":1}"#
        XCTAssertNoThrow(try run(reply(good)))
        XCTAssertThrowsError(try run(reply(good), .langGraph))                                             // wrong engine
        XCTAssertThrowsError(try run(reply(good.replacingOccurrences(of: ":S1:", with: ":S2:"))))           // wrong session
        XCTAssertThrowsError(try run(reply(good.replacingOccurrences(of: "\"wait\"", with: "\"pass\""))))   // not a change decision
        XCTAssertThrowsError(try run(reply(#"{"error":"ValidationError: x"}"#, code: 3)))                   // error line
        XCTAssertThrowsError(try run(reply("not json")))                                                    // malformed
        XCTAssertThrowsError(try run(reply(good), .native))                                                 // native never asks Python
    }

    func testVerdictPhasesMatchNative() {
        XCTAssertEqual(ReviewEngine.phase(for: "pass"), .passed)
        XCTAssertEqual(ReviewEngine.phase(for: "fix"), .fixing)
        XCTAssertEqual(ReviewEngine.phase(for: "ask_owner"), .needsDecision)
        XCTAssertNil(ReviewEngine.phase(for: "start_round"))
        let o = orch(phase: .reviewing)
        let ev = ReviewVerdictsEvent(o, merged: .findings, reviewers: [])
        XCTAssertEqual(ev.merged, "FINDINGS")
        XCTAssertEqual(ev.roundLimit, o.roundLimit)
    }

    /// The real runtime, when this Mac has it: every engine answers the same sequence as native would.
    func testLiveRuntimeBothEnginesAgreeWithNativeRules() throws {
        let exe = ReviewEngine.executablePath(projectsFolder: NSHomeDirectory() + "/Projects")
        let status = ReviewEngine.probe(executable: exe)
        try XCTSkipUnless(status.available, "oneroof-orch runtime not installed: \(status.detail)")
        let db = NSTemporaryDirectory() + "engine-live-\(UUID().uuidString).sqlite"
        for engine in [OrchestrationSDKBackend.openAIAgents, .langGraph] {
            let sid = "live-\(UUID().uuidString.prefix(8))"
            var o = orch()
            let start = try ReviewEngine.step(engine: engine, sessionId: sid, event: ReviewChangeEvent(o, fingerprint: "f1"),
                                              eventKind: "change", executable: exe, checkpoint: db)
            XCTAssertEqual(start.decision, "start_round")
            o.beginRound()
            o.reviewPhase = .reviewing
            XCTAssertEqual(try ReviewEngine.step(engine: engine, sessionId: sid, event: ReviewChangeEvent(o, fingerprint: "f1"),
                                                 eventKind: "change", executable: exe, checkpoint: db).decision, "wait")
            let fix = try ReviewEngine.step(engine: engine, sessionId: sid, event: ReviewVerdictsEvent(o, merged: .findings, reviewers: []),
                                            eventKind: "verdicts", executable: exe, checkpoint: db)
            XCTAssertEqual(fix.decision, "fix")
            XCTAssertTrue(fix.sendFixToLead)
            XCTAssertEqual(ReviewEngine.phase(for: fix.decision), o.phaseAfter(.findings))
            XCTAssertEqual(fix.decisionsRecorded, 3)
        }
    }

    // MARK: Review R1 (Codex) guards

    private func reviewing(engine: OrchestrationSDKBackend = .langGraph, verdicts: [ReviewVerdictKind]) -> SessionOrchestration {
        var o = orch(phase: .reviewing)
        o.engine = engine.rawValue
        o.beginRound()
        o.reviewPhase = .reviewing
        let parts = verdicts.map { ReviewerVerdict(agent: .codex, sessionId: "r", verdictPath: "/tmp/v", verdict: $0) }
        o.rounds = [ReviewRoundRecord(round: o.currentRound, reviewerAgent: .codex, diffFingerprint: "fp1", reviewers: parts)]
        return o
    }

    func test_R1_1_aRoundWithEveryAnswerButNoDecisionIsDecidedAgain() {
        XCTAssertTrue(ReviewEngine.needsVerdictDecision(reviewing(verdicts: [.findings, .pass])))
        XCTAssertFalse(ReviewEngine.needsVerdictDecision(reviewing(verdicts: [.findings, .pending])))   // still waiting
        XCTAssertFalse(ReviewEngine.needsVerdictDecision(reviewing(engine: .native, verdicts: [.pass])))  // native unchanged
        var settled = reviewing(verdicts: [.pass]); settled.rounds[0].finishedAt = Date()
        XCTAssertFalse(ReviewEngine.needsVerdictDecision(settled))
    }

    func test_R1_2_aVerdictAnswerAppliesOnlyToItsOwnOpenRound() {
        let o = reviewing(verdicts: [.findings])
        XCTAssertTrue(ReviewEngine.canApplyVerdicts(o, engine: .langGraph, round: o.currentRound, fingerprint: "fp1"))
        var paused = o; paused.reviewPhase = .paused
        XCTAssertFalse(ReviewEngine.canApplyVerdicts(paused, engine: .langGraph, round: o.currentRound, fingerprint: "fp1"))
        var stopped = o; stopped.adversarialReviewEnabled = false; stopped.reviewPhase = .inactive
        XCTAssertFalse(ReviewEngine.canApplyVerdicts(stopped, engine: .langGraph, round: o.currentRound, fingerprint: "fp1"))
        XCTAssertFalse(ReviewEngine.canApplyVerdicts(o, engine: .langGraph, round: o.currentRound + 1, fingerprint: "fp1"))
        XCTAssertFalse(ReviewEngine.canApplyVerdicts(o, engine: .langGraph, round: o.currentRound, fingerprint: "other"))
        XCTAssertFalse(ReviewEngine.canApplyVerdicts(o, engine: .openAIAgents, round: o.currentRound, fingerprint: "fp1"))
        XCTAssertFalse(ReviewEngine.canApplyVerdicts(nil, engine: .langGraph, round: 1, fingerprint: "fp1"))
    }

    func test_R1_3_aStartAnswerStartsOnlyIfNothingMoved() {
        var o = orch(); o.engine = "openai_agents"
        func can(_ x: SessionOrchestration?, phase: ReviewLoopPhase = .awaitingDeliverable, round: Int = 0, fp: String = "f2", ready: Bool = true) -> Bool {
            ReviewEngine.canStartFromChange(x, engine: .openAIAgents, askedPhase: phase, askedRound: round, fingerprint: fp, leadReady: ready)
        }
        XCTAssertTrue(can(o))
        XCTAssertFalse(can(o, ready: false))                       // the lead is busy or has queued messages
        var p = o; p.reviewPhase = .paused
        XCTAssertFalse(can(p, phase: .paused))                     // paused never starts a round
        var r = o; r.reviewPhase = .reviewing
        XCTAssertFalse(can(r))                                     // a round started meanwhile
        var n = o; n.currentRound = 1
        XCTAssertFalse(can(n))                                     // another round ran since
        var seen = o; seen.lastReviewedFingerprint = "f2"
        XCTAssertFalse(can(seen))                                  // already reviewed
    }

    func test_R1_4_contradictoryRepliesAndLooseThreadsAreRejected() {
        func res(_ d: String, _ ph: String, _ fix: Bool, _ ev: String) -> ReviewStepResult {
            ReviewStepResult(protocolVersion: 1, engine: "langgraph", threadId: "t", event: ev, decision: d, nextPhase: ph,
                             sendFixToLead: fix, reason: "", decisionsRecorded: 1)
        }
        XCTAssertTrue(ReviewEngine.consistent(res("fix", "fixing", true, "verdicts"), eventKind: "verdicts"))
        XCTAssertFalse(ReviewEngine.consistent(res("pass", "passed", true, "verdicts"), eventKind: "verdicts"))
        XCTAssertFalse(ReviewEngine.consistent(res("fix", "fixing", false, "verdicts"), eventKind: "verdicts"))
        XCTAssertFalse(ReviewEngine.consistent(res("start_round", "reviewing", false, "change"), eventKind: "verdicts"))
        XCTAssertFalse(ReviewEngine.fits(decision: "pass", merged: .findings))
        XCTAssertFalse(ReviewEngine.fits(decision: "fix", merged: .pass))
        XCTAssertFalse(ReviewEngine.fits(decision: "ask_owner", merged: .pass))
        XCTAssertTrue(ReviewEngine.fits(decision: "ask_owner", merged: .error))
        let good = #"{"protocol":1,"engine":"langgraph","thread_id":"oneroof:v1:review_loop:S1:langgraph","event":"change","decision":"wait","next_phase":"unchanged","send_fix_to_lead":false,"reason":"r","decisions_recorded":1}"#
        let ev = ReviewChangeEvent(orch(), fingerprint: "f1")
        XCTAssertThrowsError(try ReviewEngine.step(engine: .langGraph, sessionId: "S1", event: ev, eventKind: "change", executable: "/x",
                                                   checkpoint: NSTemporaryDirectory() + "rv.sqlite",
                                                   runner: Fake(reply(good.replacingOccurrences(of: "review_loop:S1", with: "review_loop:xS1")))))
        XCTAssertThrowsError(try ReviewEngine.step(engine: .langGraph, sessionId: "S1", event: ev, eventKind: "change", executable: "/x",
                                                   checkpoint: NSTemporaryDirectory() + "rv.sqlite",
                                                   runner: Fake(reply(good.replacingOccurrences(of: "\"unchanged\"", with: "\"reviewing\"")))))
    }

    // MARK: Review R2 (Codex) guards

    func test_R2_5_aFixAtTheRoundLimitIsRefused() {
        var o = orch(phase: .reviewing); o.engine = "langgraph"
        o.currentRound = 3; o.changeStartRound = 0          // round 3 of 3 on this change
        XCTAssertFalse(ReviewEngine.withinBudget(decision: "fix", merged: .findings, o))
        XCTAssertTrue(ReviewEngine.withinBudget(decision: "ask_owner", merged: .findings, o))
        o.currentRound = 1
        XCTAssertTrue(ReviewEngine.withinBudget(decision: "fix", merged: .findings, o))
        XCTAssertFalse(ReviewEngine.withinBudget(decision: "ask_owner", merged: .findings, o))   // native would send a fix
        XCTAssertTrue(ReviewEngine.withinBudget(decision: "pass", merged: .pass, o))
        XCTAssertTrue(ReviewEngine.withinBudget(decision: "ask_owner", merged: .error, o))
    }

    func test_R2_7_theFailureNoticeIsRecognisable() {
        let notice = "LangGraph \(ReviewEngine.failureNoticeMarker)timed out). The review is paused"
        XCTAssertTrue(notice.contains(ReviewEngine.failureNoticeMarker))
        let fallback = ReviewEngine.pin(chosen: .langGraph, runtime: .init(available: false, path: "/x", detail: "missing")).notice ?? ""
        XCTAssertFalse(fallback.contains(ReviewEngine.failureNoticeMarker))   // a native-fallback notice is never cleared
    }

    // MARK: Review R3 (Codex)

    func test_R3_4_aFailedEnterIsRetriedAsEnterNeverRetyped() throws {
        let rt = FakeRuntime()
        let ref = try rt.start(LaunchSpec(id: "roof-lead", label: "lead", cwd: "/tmp", agent: .claude))
        rt.enterFailsOnce.insert(ref.id)
        try submitOnce(rt, ref.id, text: "fix these findings")
        XCTAssertEqual(rt.submitted.filter { $0.id == ref.id }.count, 1)          // typed once
        XCTAssertEqual(rt.pressed.last?.keys, [.enter])                            // then Enter alone
        rt.notReady.insert(ref.id)
        XCTAssertThrowsError(try submitOnce(rt, ref.id, text: "x")) { XCTAssertFalse($0 is SubmitEnterNotSent) }   // not typed: caller requeues
    }

    // MARK: ONR-167

    func test_ONR167_newSessionSaysWhichEngineTheSessionWillRunOn() {
        let up = ReviewEngineRuntimeStatus(available: true, path: "/x", detail: "ok")
        let down = ReviewEngineRuntimeStatus(available: false, path: "/x", detail: "missing")
        XCTAssertEqual(ReviewEngine.newSessionLabel(chosen: .native, runtime: nil), "Engine: Native")
        XCTAssertEqual(ReviewEngine.newSessionLabel(chosen: .native, runtime: down), "Engine: Native")
        XCTAssertEqual(ReviewEngine.newSessionLabel(chosen: .langGraph, runtime: up), "Engine: LangGraph")
        XCTAssertEqual(ReviewEngine.newSessionLabel(chosen: .openAIAgents, runtime: nil), "Engine: checking runtime…")
        XCTAssertEqual(ReviewEngine.newSessionLabel(chosen: .langGraph, runtime: down), "Engine: Native (LangGraph not available: missing)")
        // It names what pinning will do.
        for chosen in OrchestrationSDKBackend.allCases {
            for rt in [up, down] {
                XCTAssertTrue(ReviewEngine.newSessionLabel(chosen: chosen, runtime: rt).hasPrefix("Engine: " + ReviewEngine.pin(chosen: chosen, runtime: rt).engine.shortName))
            }
        }
    }
}

import Foundation
import XCTest
@testable import OneRoofCore

/// ONR-197 · The owner's answer to a LangGraph session paused at "Needs decision" (`oneroof-orch review-resume`).
final class OwnerResumeTests: XCTestCase {

    private final class Fake: OrchestrationProcessRunner, @unchecked Sendable {
        var reply: OrchProcessOutput
        var calls: [(String, [String], Data?)] = []
        init(_ reply: OrchProcessOutput) { self.reply = reply }
        func run(executable: String, arguments: [String], stdinData: Data?, timeoutSeconds: TimeInterval) throws -> OrchProcessOutput {
            calls.append((executable, arguments, stdinData)); return reply
        }
    }

    private func reply(_ json: String, code: Int32 = 0) -> OrchProcessOutput { .init(exitCode: code, stdout: Data(json.utf8)) }

    private let good = #"{"protocol":1,"engine":"langgraph","thread_id":"oneroof:v1:review_loop:S1:langgraph","action":"another_round","next_phase":"fixing","send_fix_to_lead":true,"reason":"the owner chose another_round: from the One Roof app","decisions_recorded":4}"#

    private func orch(engine: OrchestrationSDKBackend, phase: ReviewLoopPhase, enabled: Bool = true) -> SessionOrchestration {
        var o = SessionOrchestration(adversarialReviewEnabled: enabled, reviewerAgent: .codex, maxReviewRounds: 3, reviewPhase: phase)
        o.engine = engine.rawValue
        return o
    }

    func testOnlyLangGraphPausesForTheOwner() {
        XCTAssertTrue(OrchestrationSDKBackend.langGraph.pausesForOwner)
        XCTAssertFalse(OrchestrationSDKBackend.openAIAgents.pausesForOwner)
        XCTAssertFalse(OrchestrationSDKBackend.native.pausesForOwner)
    }

    func testEachButtonMapsToItsAnswerOnlyAtNeedsDecisionOnLangGraph() {
        let waiting = orch(engine: .langGraph, phase: .needsDecision)
        XCTAssertEqual(ReviewEngine.ownerAnswer(for: .sendFindingsToCoder, waiting), .anotherRound)
        XCTAssertEqual(ReviewEngine.ownerAnswer(for: .stop, waiting), .stop)
        for phase in [ReviewLoopPhase.reviewing, .fixing, .passed, .paused, .awaitingDeliverable, .inactive] {
            XCTAssertNil(ReviewEngine.ownerAnswer(for: .stop, orch(engine: .langGraph, phase: phase)), "\(phase)")
        }
        XCTAssertNil(ReviewEngine.ownerAnswer(for: .stop, orch(engine: .native, phase: .needsDecision)))
        XCTAssertNil(ReviewEngine.ownerAnswer(for: .stop, orch(engine: .openAIAgents, phase: .needsDecision)))
        XCTAssertNil(ReviewEngine.ownerAnswer(for: .stop, orch(engine: .langGraph, phase: .needsDecision, enabled: false)))
    }

    func testResumeSendsExplicitArgvAndTheAnswerAndValidatesTheReply() throws {
        let fake = Fake(reply(good))
        let r = try ReviewEngine.resume(engine: .langGraph, sessionId: "S1", answer: ReviewOwnerAnswer(action: .anotherRound, note: "n"),
                                        executable: "/bin/orch", checkpoint: "/tmp/rv.sqlite", runner: fake)
        XCTAssertEqual(r.action, "another_round")
        XCTAssertEqual(r.nextPhase, "fixing")
        XCTAssertEqual(r.decisionsRecorded, 4)
        XCTAssertEqual(fake.calls.first?.0, "/bin/orch")
        XCTAssertEqual(fake.calls.first?.1, ["review-resume", "--engine", "langgraph", "--session-id", "S1",
                                             "--checkpoint-db", "/tmp/rv.sqlite"])
        let sent = try XCTUnwrap(JSONSerialization.jsonObject(with: fake.calls.first!.2!) as? [String: Any])
        XCTAssertEqual(sent["action"] as? String, "another_round")
        XCTAssertEqual(sent["note"] as? String, "n")
    }

    func testResumeRejectsOtherEnginesSessionsAnswersAndErrors() {
        func run(_ out: OrchProcessOutput, _ engine: OrchestrationSDKBackend = .langGraph,
                 _ action: ReviewOwnerAction = .anotherRound) throws -> ReviewOwnerResult {
            try ReviewEngine.resume(engine: engine, sessionId: "S1", answer: ReviewOwnerAnswer(action: action),
                                    executable: "/bin/orch", checkpoint: "/tmp/rv.sqlite", runner: Fake(out))
        }
        XCTAssertNoThrow(try run(reply(good)))
        XCTAssertThrowsError(try run(reply(good), .openAIAgents))                                          // never pauses
        XCTAssertThrowsError(try run(reply(good), .native))                                                // never asks Python
        XCTAssertThrowsError(try run(reply(good.replacingOccurrences(of: ":S1:", with: ":S2:"))))          // wrong session
        XCTAssertThrowsError(try run(reply(good), .langGraph, .stop))                                      // another answer
        XCTAssertThrowsError(try run(reply(good.replacingOccurrences(of: "\"protocol\":1", with: "\"protocol\":2"))))
        XCTAssertThrowsError(try run(reply("not json")))
        XCTAssertThrowsError(try run(reply("", code: 1)))
    }

    func testNothingPausedIsRecognisedAndOtherErrorsAreNot() {
        let nothing = #"{"error":"ValueError: session S1 has no paused owner decision"}"#
        XCTAssertThrowsError(try ReviewEngine.resume(engine: .langGraph, sessionId: "S1", answer: ReviewOwnerAnswer(action: .stop),
                                                     executable: "/bin/orch", runner: Fake(reply(nothing, code: 3)))) { e in
            XCTAssertTrue(ReviewEngine.isNothingPaused(e))
        }
        XCTAssertThrowsError(try ReviewEngine.resume(engine: .langGraph, sessionId: "S1", answer: ReviewOwnerAnswer(action: .stop),
                                                     executable: "/bin/orch", runner: Fake(reply(#"{"error":"OSError: disk"}"#, code: 3)))) { e in
            XCTAssertFalse(ReviewEngine.isNothingPaused(e))
        }
        XCTAssertFalse(ReviewEngine.isNothingPaused(OrchestrationBridgeError.invalidInput("x")))
    }

    /// The real runtime: findings at the round limit pause the LangGraph graph; the owner's answer resumes it once.
    func testLiveRuntimeAsksTheOwnerThenTakesTheAnswerOnce() throws {
        let exe = liveOrchExecutable()
        let status = ReviewEngine.probe(executable: exe)
        try XCTSkipUnless(status.available, "oneroof-orch runtime not installed: \(status.detail)")
        let db = NSTemporaryDirectory() + "owner-live-\(UUID().uuidString).sqlite"
        let sid = "owner-\(UUID().uuidString.prefix(8))"
        var o = SessionOrchestration(adversarialReviewEnabled: true, reviewerAgent: .codex, maxReviewRounds: 1,
                                     reviewPhase: .awaitingDeliverable)
        o.engine = OrchestrationSDKBackend.langGraph.rawValue
        XCTAssertEqual(try ReviewEngine.step(engine: .langGraph, sessionId: sid, event: ReviewChangeEvent(o, fingerprint: "f1"),
                                             eventKind: "change", executable: exe, checkpoint: db).decision, "start_round")
        o.beginRound()
        o.reviewPhase = .reviewing
        let ask = try ReviewEngine.step(engine: .langGraph, sessionId: sid, event: ReviewVerdictsEvent(o, merged: .findings, reviewers: []),
                                        eventKind: "verdicts", executable: exe, checkpoint: db)
        XCTAssertEqual(ask.decision, "ask_owner")
        o.reviewPhase = .needsDecision
        let action = try XCTUnwrap(ReviewEngine.ownerAnswer(for: .sendFindingsToCoder, o))
        let r = try ReviewEngine.resume(engine: .langGraph, sessionId: sid, answer: ReviewOwnerAnswer(action: action),
                                        executable: exe, checkpoint: db)
        XCTAssertEqual(r.action, "another_round")
        XCTAssertEqual(r.nextPhase, "fixing")
        XCTAssertTrue(r.sendFixToLead)
        XCTAssertEqual(r.decisionsRecorded, 3)
        XCTAssertThrowsError(try ReviewEngine.resume(engine: .langGraph, sessionId: sid, answer: ReviewOwnerAnswer(action: .stop),
                                                     executable: exe, checkpoint: db)) { e in
            XCTAssertTrue(ReviewEngine.isNothingPaused(e), "\(e)")
        }
    }
}

/// Review R1 #2 · which runtime the live tests pick.
final class LiveOrchRuntimeTests: XCTestCase {
    func testTheEnvironmentWinsThenThisCheckoutThenTheAppDefault() throws {
        XCTAssertEqual(liveOrchExecutable(env: ["ONEROOF_ORCH_BIN": "/x/oneroof-orch"]), "/x/oneroof-orch")
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("orch-\(UUID().uuidString)")
        let bin = tmp.appendingPathComponent("orchestration/.venv/bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let exe = bin.appendingPathComponent("oneroof-orch")
        FileManager.default.createFile(atPath: exe.path, contents: Data("#!/bin/sh\n".utf8), attributes: [.posixPermissions: 0o755])
        defer { try? FileManager.default.removeItem(at: tmp) }
        let fakeTest = tmp.appendingPathComponent("app/Tests/OneRoofCoreTests/X.swift").path
        XCTAssertEqual(liveOrchExecutable(env: [:], testFile: fakeTest), exe.path)
        let elsewhere = tmp.appendingPathComponent("none/app/Tests/OneRoofCoreTests/X.swift").path
        XCTAssertEqual(liveOrchExecutable(env: [:], testFile: elsewhere),
                       ReviewEngine.executablePath(projectsFolder: NSHomeDirectory() + "/Projects", env: [:]))
    }
}

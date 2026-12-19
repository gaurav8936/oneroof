import Foundation
import XCTest
@testable import OneRoofCore

/// ONR-202 · "last call and continue": the new session copies the setup, starts its run fresh, and the chain ends.
final class SessionContinuationTests: XCTestCase {

    private func source() -> Session {
        var s = Session(name: "ONR-176 LangGraph basic", agent: .claude, account: "Claude1",
                        repoPath: "/tmp/repo", workstream: "ONR-QA", objective: "tests pass",
                        openingMessage: "the old task", tags: ["important"], lifecycle: .done,
                        startInRepo: true, openingSent: true, agentArgs: ["--verbose"], model: "claude-opus-5-5",
                        ticket: "ONR-176")
        s.permissionMode = .auto
        s.permissionFlags = ["--permission-mode", "auto"]
        s.writtenFiles = ["/tmp/repo/a.py"]
        s.pendingMessages = ["queued"]
        s.conversationId = "abc"
        var o = SessionOrchestration(maxSubagents: 2, allowMeteredSubagents: false, adversarialReviewEnabled: true,
                                     reviewerAgent: .agy, maxReviewRounds: 3, reviewPhase: .passed)
        o.engine = "langgraph"
        o.currentRound = 7
        o.changeStartRound = 6
        o.changeCount = 5
        o.rounds = [ReviewRoundRecord(round: 7, reviewerAgent: .agy, diffFingerprint: "fp")]
        o.activeReviewerSessionId = "R1"
        o.lastReviewedFingerprint = "fp"
        o.reviewBaselines = [:]
        o.engineDecisions = [EngineDecision(engine: "langgraph", event: "change", decision: "wait", reason: "r")]
        o.engineNotice = "old notice"
        o.standbyStartedAt = Date()
        s.orchestration = o
        return s
    }

    private func make(_ src: Session, _ ov: ContinueOverrides = ContinueOverrides(), chain: Int = 0) throws -> Session {
        try SessionContinuation.make(from: src, opening: "Read the handoff and continue.", overrides: ov,
                                     chainLeft: chain, initialCommit: "c0ffee").get()
    }

    func testTheSetupIsCopied() throws {
        let src = source()
        let s = try make(src)
        XCTAssertNotEqual(s.id, src.id)
        XCTAssertEqual(s.agent, .claude)
        XCTAssertEqual(s.account, "Claude1")
        XCTAssertEqual(s.model, "claude-opus-5-5")
        XCTAssertEqual(s.agentArgs, ["--verbose"])
        XCTAssertEqual(s.permissionMode, .auto)
        XCTAssertEqual(s.permissionFlags, ["--permission-mode", "auto"])
        XCTAssertEqual(s.repoPath, "/tmp/repo")
        XCTAssertEqual(s.workstream, "ONR-QA")
        XCTAssertEqual(s.ticket, "ONR-176")
        XCTAssertTrue(s.startInRepo)
        let o = try XCTUnwrap(s.orchestration)
        XCTAssertTrue(o.adversarialReviewEnabled)
        XCTAssertEqual(o.reviewerAgent, .agy)
        XCTAssertEqual(o.maxReviewRounds, 3)
        XCTAssertEqual(o.maxSubagents, 2)
        XCTAssertEqual(o.engine, "langgraph")
    }

    func testTheRunStartsFresh() throws {
        let s = try make(source())
        XCTAssertEqual(s.openingMessage, "Read the handoff and continue.")
        XCTAssertFalse(s.openingSent)
        XCTAssertEqual(s.lifecycle, .next)
        XCTAssertTrue(s.writtenFiles.isEmpty)
        XCTAssertTrue(s.pendingMessages.isEmpty)
        XCTAssertNil(s.conversationId)
        let o = try XCTUnwrap(s.orchestration)
        XCTAssertEqual(o.reviewPhase, .awaitingDeliverable)
        XCTAssertEqual(o.currentRound, 0)
        XCTAssertNil(o.changeStartRound)
        XCTAssertNil(o.changeCount)
        XCTAssertTrue(o.rounds.isEmpty)
        XCTAssertNil(o.activeReviewerSessionId)
        XCTAssertNil(o.lastReviewedFingerprint)
        XCTAssertNil(o.reviewBaselines)
        XCTAssertNil(o.engineDecisions)
        XCTAssertNil(o.engineNotice)
        XCTAssertNil(o.standbyStartedAt)
        XCTAssertEqual(o.initialCommit, "c0ffee")
    }

    func testANewLeadDropsWhatBelongedToTheOldOne() throws {
        let s = try make(source(), ContinueOverrides(agent: .codex))
        XCTAssertEqual(s.agent, .codex)
        XCTAssertNil(s.account)
        XCTAssertNil(s.model)
        XCTAssertEqual(s.agentArgs, [])
        XCTAssertNil(s.permissionMode)   // the app sets the new lead's own mode
        XCTAssertEqual(s.orchestration?.reviewerAgent, .agy)
    }

    func testANewLeadWithItsOwnSeatAndModel() throws {
        let s = try make(source(), ContinueOverrides(agent: .codex, model: "gpt-6", account: "Codex2"))
        XCTAssertEqual(s.account, "Codex2")
        XCTAssertEqual(s.model, "gpt-6")
    }

    func testReviewerOverridesAndTurningReviewOff() throws {
        let other = try make(source(), ContinueOverrides(reviewer: .codex, reviewerModel: "gpt-6"))
        XCTAssertEqual(other.orchestration?.reviewerAgent, .codex)
        XCTAssertEqual(other.orchestration?.reviewerModel, "gpt-6")
        let off = try make(source(), ContinueOverrides(noReview: true))
        XCTAssertEqual(off.orchestration?.adversarialReviewEnabled, false)
        XCTAssertEqual(off.orchestration?.reviewPhase, .inactive)
    }

    func testTheLeadNeverReviewsItself() {
        let r = SessionContinuation.make(from: source(), opening: "x", overrides: ContinueOverrides(agent: .agy))
        guard case .failure(let e) = r else { return XCTFail("expected a refusal") }
        XCTAssertTrue(e.message.contains("review its own work"), e.message)
    }

    func testAnEmptyOpeningIsRefused() {
        guard case .failure = SessionContinuation.make(from: source(), opening: "  \n") else { return XCTFail() }
    }

    func testTheChainIsBoundedAndRecorded() throws {
        let last = try make(source(), chain: 0)
        XCTAssertTrue(last.notes.contains("last session"), last.notes)
        let more = try make(source(), chain: 2)
        XCTAssertTrue(more.notes.contains("continue 2 more times"), more.notes)
        XCTAssertTrue(more.notes.contains(source().name))
        for bad in [-1, SessionContinuation.maxChain] {
            guard case .failure = SessionContinuation.make(from: source(), opening: "x", chainLeft: bad) else {
                return XCTFail("chain \(bad) should be refused")
            }
        }
    }

    func testNamesAreContinuedOnceNotStacked() throws {
        XCTAssertEqual(SessionContinuation.continuedName("A"), "A · continued")
        XCTAssertEqual(SessionContinuation.continuedName("A · continued"), "A · continued")
        XCTAssertEqual(try make(source(), ContinueOverrides(name: "Next")).name, "Next")
    }

    func testTheSummarySaysWhatItRunsAs() throws {
        let line = SessionContinuation.summary(try make(source()))
        for part in ["lead Claude", "claude-opus-5-5", "Claude1", "reviewer Antigravity", "3 rounds per change",
                     "up to 2 helpers", "engine langgraph", "permissions auto"] {
            XCTAssertTrue(line.contains(part), "\(part) missing from: \(line)")
        }
    }

    // MARK: Review R2 (Antigravity)

    private let roles: [CompanionRole] = [
        .reviewer,
        CompanionRole(id: "planner", title: "Planner", instructions: "check the plan", trigger: .plan),
    ]

    private func crewSource(_ companions: [Companion]) -> Session {
        var s = source()
        s.orchestration?.crew = CrewSetup(companions: companions, roundsPerChange: 3)
        return s
    }

    private func makeCrew(_ src: Session, _ ov: ContinueOverrides) throws -> Session {
        try SessionContinuation.make(from: src, opening: "go", overrides: ov, roles: roles).get()
    }

    private func active(_ s: Session) -> [AgentKind] {
        (s.orchestration?.crew?.active(lead: s.agent, enabled: { _ in true }, roles: roles) ?? []).map(\.agent)
    }

    func test_R2_1_aReviewerOverrideChangesTheCrewThatRoundsStart() throws {
        let src = crewSource([Companion(id: "c1", role: "reviewer", agent: .agy),
                              Companion(id: "p1", role: "planner", agent: .codex)])
        XCTAssertEqual(active(src), [.agy])
        let s = try makeCrew(src, ContinueOverrides(reviewer: .codex, reviewerModel: "gpt-6"))
        XCTAssertEqual(active(s), [.codex])
        XCTAssertEqual(s.orchestration?.crew?.companions.first?.model, "gpt-6")
        XCTAssertEqual(s.orchestration?.crew?.companions.count, 2)   // the plan companion stays
        let line = SessionContinuation.summary(s, roles: roles)
        XCTAssertTrue(line.contains("reviewer Codex · gpt-6"), line)
        XCTAssertFalse(line.contains("Antigravity"), line)
    }

    func test_R2_1_aReviewerModelOverrideReachesTheCrewCompanion() throws {
        let s = try makeCrew(crewSource([Companion(role: "reviewer", agent: .agy)]), ContinueOverrides(reviewerModel: "gemini-4"))
        XCTAssertEqual(s.orchestration?.crew?.companions.first?.agent, .agy)
        XCTAssertEqual(s.orchestration?.crew?.companions.first?.model, "gemini-4")
    }

    func test_R2_1_aCrewWithNoPerChangeCompanionGetsTheNamedReviewer() throws {
        let s = try makeCrew(crewSource([Companion(role: "planner", agent: .codex)]), ContinueOverrides(reviewer: .agy))
        XCTAssertEqual(active(s), [.agy])
    }

    func test_R2_1_noReviewEmptiesTheCrewAndTheSummarySaysSo() throws {
        let s = try makeCrew(crewSource([Companion(role: "reviewer", agent: .agy), Companion(role: "planner", agent: .codex)]),
                             ContinueOverrides(noReview: true))
        XCTAssertEqual(s.orchestration?.adversarialReviewEnabled, false)
        XCTAssertEqual(active(s), [])
        XCTAssertEqual(s.orchestration?.crew?.companions.count, 0)
        let line = SessionContinuation.summary(s, roles: roles)
        XCTAssertTrue(line.contains("no review"), line)
        XCTAssertFalse(line.contains("companion"), line)
    }

    func test_R2_1_aCrewThatWouldOnlyReviewWithTheLeadIsRefused() {
        let src = crewSource([Companion(role: "reviewer", agent: .agy)])
        guard case .failure = SessionContinuation.make(from: src, opening: "go", overrides: ContinueOverrides(agent: .agy),
                                                       roles: roles) else { return XCTFail("the lead would review itself") }
        guard case .failure = SessionContinuation.make(from: src, opening: "go", overrides: ContinueOverrides(reviewer: .claude),
                                                       roles: roles) else { return XCTFail("the reviewer is the lead") }
    }

    func test_R2_2_aSessionWithoutReviewGetsTheNamedReviewer() throws {
        var src = source()
        src.orchestration = nil
        let s = try SessionContinuation.make(from: src, opening: "go", overrides: ContinueOverrides(reviewer: .codex, reviewerModel: "gpt-6"),
                                             initialCommit: "abc", roles: roles).get()
        let o = try XCTUnwrap(s.orchestration)
        XCTAssertTrue(o.adversarialReviewEnabled)
        XCTAssertEqual(o.reviewerAgent, .codex)
        XCTAssertEqual(o.reviewerModel, "gpt-6")
        XCTAssertEqual(o.reviewPhase, .awaitingDeliverable)
        XCTAssertEqual(o.initialCommit, "abc")
        guard case .failure = SessionContinuation.make(from: src, opening: "go", overrides: ContinueOverrides(reviewer: .claude),
                                                       roles: roles) else { return XCTFail("self-review must be refused") }
        let none = try SessionContinuation.make(from: src, opening: "go", roles: roles).get()
        XCTAssertNil(none.orchestration)   // no override: still no review set-up
    }
}

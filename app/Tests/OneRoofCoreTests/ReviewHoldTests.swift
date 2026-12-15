import XCTest
@testable import OneRoofCore

/// ONR-67 · the parent waits for its review; a slow reviewer stops holding the round after the limit.
final class ReviewHoldTests: XCTestCase {
    func orch(_ parts: [ReviewerVerdict], started: Date) -> SessionOrchestration {
        var o = SessionOrchestration(adversarialReviewEnabled: true)
        o.rounds = [ReviewRoundRecord(round: 1, reviewerAgent: .codex, verdict: .pending, startedAt: started, reviewers: parts)]
        return o
    }

    func test_limit_defaultsTo15min_andIsSettable() {
        var o = SessionOrchestration(adversarialReviewEnabled: true)
        XCTAssertEqual(ReviewHold.limit(o), 900)
        o.reviewerTimeoutMinutes = 5
        XCTAssertEqual(ReviewHold.limit(o), 300)
    }

    func test_stopWaiting_pastLimit_orOwnerSaidGoOn() {
        XCTAssertFalse(ReviewHold.stopWaiting(age: 899, limit: 900, goOn: false))
        XCTAssertTrue(ReviewHold.stopWaiting(age: 900, limit: 900, goOn: false))
        XCTAssertTrue(ReviewHold.stopWaiting(age: 10, limit: 900, goOn: true))
    }

    /// The owner's 12-15 case: Codex PASS, Antigravity still at work; each row shows its own state.
    func test_state_perReviewer() {
        let t0 = Date(timeIntervalSince1970: 1_000)
        var cx = ReviewerVerdict(agent: .codex, sessionId: "cx", verdictPath: "/v1"); cx.verdict = .pass
        let ag = ReviewerVerdict(agent: .agy, sessionId: "ag", verdictPath: "/v2")
        let o = orch([cx, ag], started: t0)
        XCTAssertEqual(ReviewHold.state(of: "cx", in: o, now: t0.addingTimeInterval(240)), .pass)
        XCTAssertEqual(ReviewHold.state(of: "ag", in: o, now: t0.addingTimeInterval(240)), .working(seconds: 240))
        XCTAssertEqual(ReviewHold.state(of: "other", in: o), .idle)
        XCTAssertEqual(ReviewHold.progress(o).done, 1); XCTAssertEqual(ReviewHold.progress(o).total, 2)
    }

    func test_findingCount_countsNumberedItems() {
        XCTAssertEqual(ReviewHold.findingCount("Intro\n1. a\n2. b\n   3. c\nnot 4"), 3)
        XCTAssertEqual(ReviewHold.findingCount("no list"), 1)
    }

    /// A reviewer that timed out never hides another's findings: they still go to the coder.
    func test_timedOutReviewer_withOthersFindings_isFindings_withPass_isDecision() {
        var cx = ReviewerVerdict(agent: .codex, sessionId: "cx", verdictPath: "/v1"); cx.verdict = .findings
        var ag = ReviewerVerdict(agent: .agy, sessionId: "ag", verdictPath: "/v2"); ag.verdict = .error
        XCTAssertEqual(ReviewMerge.combine([cx, ag]).kind, .findings)
        cx.verdict = .pass
        XCTAssertEqual(ReviewMerge.combine([cx, ag]).kind, .error)
    }
}

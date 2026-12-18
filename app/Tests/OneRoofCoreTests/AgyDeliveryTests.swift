import XCTest
@testable import OneRoofCore

/// ONR-161: a standby Antigravity reviewer stayed "working" at its prompt and never received its review round.
final class AgyDeliveryTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    func test_ONR153_quietReadyAntigravityCountsAsAtItsPrompt() {
        XCTAssertTrue(Session.canDeliver(.running, agent: .agy, ready: true, lastOutput: now.addingTimeInterval(-61), now: now))
        XCTAssertFalse(Session.canDeliver(.running, agent: .agy, ready: true, lastOutput: now.addingTimeInterval(-10), now: now), "still writing")
        XCTAssertFalse(Session.canDeliver(.running, agent: .agy, ready: false, lastOutput: now.addingTimeInterval(-600), now: now), "not ready")
        XCTAssertFalse(Session.canDeliver(.running, agent: .claude, ready: true, lastOutput: now.addingTimeInterval(-600), now: now),
                       "other agents report their status reliably; unchanged")
        XCTAssertFalse(Session.canDeliver(.needsYou, agent: .agy, ready: true, lastOutput: now.addingTimeInterval(-600), now: now))
        XCTAssertTrue(Session.canDeliver(.idle, agent: .claude, ready: false, lastOutput: nil, now: now))
    }
}

/// ONR-161: a session started in a worktree is reviewed there, not in the main checkout (unless it wrote files there).
final class WorktreeTargetTests: XCTestCase {
    func test_ONR153_mainCheckoutLeavesTheTargetsOfAWorktreeSession() {
        let main = "/w/labs/oneroof", wt = main + "/.worktrees/crew-c2"
        XCTAssertEqual(ReviewTargets.dropMainCheckout([main, wt], worktree: wt, writtenFiles: []), [wt])
        XCTAssertEqual(ReviewTargets.dropMainCheckout([main, wt], worktree: wt, writtenFiles: [wt + "/a.txt"]), [wt])
        XCTAssertEqual(ReviewTargets.dropMainCheckout([main, wt], worktree: wt, writtenFiles: [main + "/tools/x.py"]), [main, wt],
                       "it wrote in the main checkout itself: still reviewed there")
        XCTAssertEqual(ReviewTargets.dropMainCheckout(["/w/r", "/w/other"], worktree: "/w/other", writtenFiles: []), ["/w/r", "/w/other"],
                       "not a .worktrees folder: unchanged")
    }
}

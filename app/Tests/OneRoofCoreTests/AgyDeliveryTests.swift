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
        // Review R3: targets [main, A, B]: a write only in B keeps [A, B]; a write in main keeps all three.
        let b = main + "/.worktrees/other"
        XCTAssertEqual(ReviewTargets.dropMainCheckout([main, wt, b], worktree: wt, writtenFiles: [b + "/f.swift"]), [wt, b])
        XCTAssertEqual(ReviewTargets.dropMainCheckout([main, wt, b], worktree: wt, writtenFiles: [b + "/f.swift", main + "/g.swift"]),
                       [main, wt, b])
        XCTAssertEqual(ReviewTargets.dropMainCheckout(["/w/r", "/w/other"], worktree: "/w/other", writtenFiles: []), ["/w/r", "/w/other"],
                       "not a .worktrees folder: unchanged")
    }
}

/// ONR-163: a PASS, or findings on the last round, tells the lead how the review ended (it was told to wait for it).
final class SettledMessageTests: XCTestCase {
    func test_ONR162_passAndLastRoundFindingsBothReachTheLead() {
        let p = OrchestrationPlanner.coderSettledMessage(round: 1, maxRounds: 1, passed: true, summary: "clean one-line change")
        XCTAssertTrue(p.contains("Adversarial Review Round 1/1 — PASS"))
        XCTAssertTrue(p.contains("You may finish") && p.contains("Do not push or merge"))
        let f = OrchestrationPlanner.coderSettledMessage(round: 3, maxRounds: 3, passed: false, summary: "")
        XCTAssertTrue(f.contains("Adversarial Review Round 3/3 — FINDINGS, round limit reached"))
        XCTAssertTrue(f.contains("the owner decides"))
    }
}

/// ONR-165: with "No waiting: trust and fences" on, reviewers are only agents One Roof can fence read-only (never Kimi).
final class FencedReviewerTests: XCTestCase {
    func test_ONR164_secondReviewerSkipsAnAgentWithNoFence() {
        let enabled: [AgentKind] = [.claude, .codex, .kimi]
        XCTAssertEqual(ReviewMerge.secondReviewer(coder: .claude, first: .codex, enabled: enabled), AgentKind.kimi, "unfenced: unchanged")
        XCTAssertNil(ReviewMerge.secondReviewer(coder: .claude, first: .codex, enabled: enabled, fenced: true),
                     "fenced: none rather than Kimi")
        XCTAssertEqual(ReviewMerge.secondReviewer(coder: .claude, first: .codex, enabled: enabled + [.agy], fenced: true), AgentKind.agy)
    }

    func test_ONR164_firstReviewerIsFenceableUnderNoWaiting() {
        var s = AppSettings(); s.noWaitingTrustAndFences = true
        // The router's first choice for review is Kimi (as in the crew run); fenced, the pick must move on.
        let kimiFirst = RoutingPolicy(kinds: ["review": [.init(agent: .kimi), .init(agent: .codex)]], skipFiveHour: 90, skipSevenDay: 95)
        let r = OrchestrationPlanner.pickAdversarialReviewer(coder: .claude, policy: kimiFirst, usage: [], settings: s, claudeSeats: [])
        XCTAssertNotEqual(r.agent, AgentKind.kimi)
        XCTAssertNil(RoleProfile.companion(agent: r.agent, leadTree: "/", scratch: "/", verdictFolder: "/").unavailable)
    }
}

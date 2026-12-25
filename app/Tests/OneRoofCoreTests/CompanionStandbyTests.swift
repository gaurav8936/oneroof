import XCTest
@testable import OneRoofCore

/// ONR-115 / ONR-116 (owner 2026-12-17): companions start with their lead; the review finds the session's work in any
/// workspace repo, and a crew with nothing to check says so.
final class CompanionStandbyTests: XCTestCase {
    func test_ONR115_standbyMissing_onlyAgentsWithoutALiveReviewer() {
        XCTAssertEqual(ReviewTargets.standbyMissing(wanted: [.codex, .agy, .codex], liveReviewers: [.agy]), [.codex])
        XCTAssertEqual(ReviewTargets.standbyMissing(wanted: [.codex], liveReviewers: [.codex]), [])
    }

    func test_ONR115_brief_waitsAndNamesTheLead() {
        let b = CompanionStandby.brief(roleTitle: "Reviewer", leadName: "Fix login", leadAgent: "Claude", repo: "/r")
        XCTAssertTrue(b.contains("Reviewer") && b.contains("Fix login") && b.contains("/r"))
        XCTAssertTrue(b.contains("wait"))
    }

    /// The first round reuses the standby companion: with no rounds yet, the live review child is the standing reviewer.
    func test_ONR115_firstRoundReusesTheStandbyCompanion() {
        let kid = ReviewSessionPolicy.Child(id: "standby-codex", agent: .codex, isReview: true, alive: true, startedAt: Date())
        XCTAssertEqual(ReviewSessionPolicy.standingReviewer(for: .codex, rounds: [], children: [kid]), "standby-codex")
        let d = ReviewSessionPolicy.decide(.init(reviewerSessionId: "standby-codex", reviewerAlive: true, reviewerAgent: .codex,
                                                 wantedAgent: .codex, roundsWithReviewer: 0, deadlocked: false,
                                                 ownerAskedFresh: false, reviewerModel: nil, wantedModel: nil))
        XCTAssertEqual(d, .reuse(sessionId: "standby-codex"))
    }

    /// Older saved sessions (no standby field) still decode; the field round-trips.
    func test_ONR115_orchestrationDecodesWithoutAndWithStandby() throws {
        var o = SessionOrchestration(adversarialReviewEnabled: true, reviewerAgent: .codex)
        let old = try JSONEncoder().encode(o)
        XCTAssertNil(try JSONDecoder().decode(SessionOrchestration.self, from: old).standbyStartedAt)
        o.standbyStartedAt = Date(timeIntervalSince1970: 5)
        let back = try JSONDecoder().decode(SessionOrchestration.self, from: JSONEncoder().encode(o))
        XCTAssertEqual(back.standbyStartedAt, Date(timeIntervalSince1970: 5))
    }

    func test_ONR116_workspaceRepos_findsReposSkipsWorktreesAndHidden() throws {
        let root = NSTemporaryDirectory() + "onr116-\(UUID().uuidString)"
        let fm = FileManager.default
        for d in ["a/.git", "dom/b/.git", "dom/b/.worktrees/x/.git", ".hidden/c/.git", "dom/node_modules/d/.git", "e/f/g/h/.git"] {
            try fm.createDirectory(atPath: root + "/" + d, withIntermediateDirectories: true)
        }
        defer { try? fm.removeItem(atPath: root) }
        let found = ReviewTargets.workspaceRepos(root: root).map { String($0.dropFirst((root as NSString).standardizingPath.count + 1)) }
        XCTAssertEqual(found, ["a", "dom/b"])   // depth 3: e/f/g/h is too deep
    }

    func test_ONR116_touched_readsHeadLogAndWorktreeLogs() throws {
        let root = NSTemporaryDirectory() + "onr116t-\(UUID().uuidString)"
        let fm = FileManager.default
        try fm.createDirectory(atPath: root + "/.git/logs", withIntermediateDirectories: true)
        try fm.createDirectory(atPath: root + "/.git/worktrees/w/logs", withIntermediateDirectories: true)
        defer { try? fm.removeItem(atPath: root) }
        let old = Date(timeIntervalSinceNow: -3600)
        fm.createFile(atPath: root + "/.git/logs/HEAD", contents: Data())
        try fm.setAttributes([.modificationDate: old], ofItemAtPath: root + "/.git/logs/HEAD")
        XCTAssertFalse(ReviewTargets.touched(repo: root, since: Date(timeIntervalSinceNow: -60)))
        fm.createFile(atPath: root + "/.git/worktrees/w/logs/HEAD", contents: Data())
        XCTAssertTrue(ReviewTargets.touched(repo: root, since: Date(timeIntervalSinceNow: -60)))
    }

    func test_ONR116_waitingNote_saysWhy() {
        XCTAssertTrue(ReviewTargets.waitingNote.contains("waiting"))
        XCTAssertTrue(ReviewTargets.waitingNote.contains("git repo"))
    }

    func test_ONR116_worktreeRoot_findsTheWorktreeNotTheMainCheckout() throws {
        let root = NSTemporaryDirectory() + "onr116w-\(UUID().uuidString)"
        let fm = FileManager.default
        try fm.createDirectory(atPath: root + "/repo/.git", withIntermediateDirectories: true)
        try fm.createDirectory(atPath: root + "/repo/.worktrees/unit/sub", withIntermediateDirectories: true)
        fm.createFile(atPath: root + "/repo/.worktrees/unit/.git", contents: Data("gitdir: x".utf8))
        defer { try? fm.removeItem(atPath: root) }
        let std = (root as NSString).standardizingPath
        XCTAssertEqual(ReviewTargets.worktreeRoot(of: root + "/repo/.worktrees/unit/sub"), std + "/repo/.worktrees/unit")
        XCTAssertNil(ReviewTargets.worktreeRoot(of: root + "/repo"))   // a main checkout is not a worktree
    }
}

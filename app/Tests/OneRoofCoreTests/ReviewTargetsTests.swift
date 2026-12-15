import XCTest
@testable import OneRoofCore

/// ONR-65 · the review covers every repo the session changed, wherever the session started.
final class ReviewTargetsTests: XCTestCase {
    // A tiny repo map: ~/P is the workspace root (not a repo).
    let repos = ["/P/veylan/veylan-onboarding", "/P/veylan/veylan-data/wt-atlas-nav", "/P/labs/oneroof"]
    func root(_ p: String) -> String? { repos.filter { p == $0 || p.hasPrefix($0 + "/") }.max { $0.count < $1.count } }

    /// The owner's 12-15 case: started at ~/Projects, no live work path, edits in a linked worktree outside the repo.
    func test_startedAtWorkspaceRoot_editsInLinkedWorktree_targetsTheWorktree() {
        let r = ReviewTargets.repos(startFolder: "/P", workRepo: nil, lastRepo: nil,
                                    writtenFiles: ["/P/veylan/veylan-data/wt-atlas-nav/veylan-onboarding-app/src/nav.ts"],
                                    repoRoot: root)
        XCTAssertEqual(r, ["/P/veylan/veylan-data/wt-atlas-nav"])
    }

    func test_twoRepos_bothTargeted_inOrder_noDuplicates() {
        let r = ReviewTargets.repos(startFolder: "/P/labs/oneroof", workRepo: "/P/labs/oneroof/app",
                                    lastRepo: "/P/veylan/veylan-onboarding",
                                    writtenFiles: ["/P/labs/oneroof/a.swift", "/P/veylan/veylan-onboarding/b.md", "/P/not-a-repo.txt"],
                                    repoRoot: root)
        XCTAssertEqual(r, ["/P/labs/oneroof", "/P/veylan/veylan-onboarding"])
    }

    func test_nothingKnown_noTargets() {
        XCTAssertEqual(ReviewTargets.repos(startFolder: "/P", workRepo: nil, lastRepo: nil, writtenFiles: [], repoRoot: root), [])
    }

    func test_changed_skipsCleanAndUnchangedSinceBaseline() {
        let a = ReviewTargets.Snapshot(repo: "/a", hasChanges: true, fingerprint: "fa", summary: "A")
        let b = ReviewTargets.Snapshot(repo: "/b", hasChanges: true, fingerprint: "fb", summary: "B")
        let c = ReviewTargets.Snapshot(repo: "/c", hasChanges: false, fingerprint: "fc", summary: "C")
        let base = ["/a": ReviewTargets.Baseline(head: "h", fingerprint: "fa"),   // dirt that was there before
                    "/b": ReviewTargets.Baseline(head: "h", fingerprint: nil)]    // found late: everything counts
        XCTAssertEqual(ReviewTargets.changed([a, b, c], baselines: base).map(\.repo), ["/b"])
    }

    func test_combined_namesEveryRepo_andIsOrderIndependent() {
        let a = ReviewTargets.Snapshot(repo: "/a", hasChanges: true, fingerprint: "fa", summary: "A")
        let b = ReviewTargets.Snapshot(repo: "/b", hasChanges: true, fingerprint: "fb", summary: "B")
        XCTAssertEqual(ReviewTargets.combined([a, b]).fingerprint, ReviewTargets.combined([b, a]).fingerprint)
        let s = ReviewTargets.combined([b, a]).summary
        XCTAssertTrue(s.contains("### Repo /a") && s.contains("### Repo /b") && s.contains("2 repositories"))
        XCTAssertEqual(ReviewTargets.combined([a]).summary, "A")
    }

    // MARK: review R1 #3

    func test_R1_cleanRepo_movedOnlyByOtherSessions_isNoDeliverable() {
        let others = ["abc1234 LAB-9 · [lab-x] someone else"]
        let own = ReviewDiff.deliverableCommits(others, keys: ["ONR-65", "[onr-review-sessions]"])
        XCTAssertEqual(own, [])
        XCTAssertFalse(ReviewDiff.hasDeliverable(dirty: false, own: own), "HEAD moved by others only: nothing to review")
        XCTAssertTrue(ReviewDiff.hasDeliverable(dirty: true, own: own))
    }

    func test_R1_keylessSession_ownsEveryNewCommit_notNone() {
        let log = ["9309d891 ONR-62 · [onr-review-sessions] reviewers end with parent", "e993b8bd ONR-56 · …"]
        XCTAssertEqual(ReviewDiff.deliverableCommits(log, keys: []), log)
        XCTAssertEqual(ReviewDiff.deliverableCommits(log, keys: ["  "]), log)
        XCTAssertTrue(ReviewDiff.hasDeliverable(dirty: false, own: ReviewDiff.deliverableCommits(log, keys: [])))
        XCTAssertEqual(ReviewDiff.deliverableCommits(log, keys: ["ONR-56"]), ["e993b8bd ONR-56 · …"])
    }
}

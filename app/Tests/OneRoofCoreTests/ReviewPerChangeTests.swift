import XCTest
@testable import OneRoofCore

/// ONR-83 · the review loop works per change and keeps watching: after a pass or a "Needs decision" the session's next
/// change gets its own rounds; a session that commits in a linked worktree is reviewed there; files that were already
/// lying around when the session started are never its work.
final class ReviewPerChangeTests: XCTestCase {
    private func armed() -> SessionOrchestration {
        SessionOrchestration(adversarialReviewEnabled: true, reviewerAgent: .codex, maxReviewRounds: 3)
    }

    func test_ONR83_passedChange_nextChangeStartsAtRoundOne() {
        var o = armed()
        XCTAssertTrue(o.canStartReviewRound)
        o.beginRound(); o.reviewPhase = .reviewing
        XCTAssertEqual(o.roundsThisChange, 1); XCTAssertEqual(o.changeCount, 1)
        XCTAssertFalse(o.canStartReviewRound, "never two rounds at once")
        o.reviewPhase = o.phaseAfter(.pass)
        XCTAssertEqual(o.reviewPhase, .passed)
        XCTAssertFalse(o.reviewPhase.isTerminal, "a passed change keeps the loop watching")
        XCTAssertTrue(o.canStartReviewRound, "the next change can be reviewed")
        o.beginRound()
        XCTAssertEqual(o.currentRound, 2); XCTAssertEqual(o.roundsThisChange, 1); XCTAssertEqual(o.changeCount, 2)
        o.reviewPhase = .reviewing
        XCTAssertTrue(o.statusLine.contains("change 2 · round 1/3"), o.statusLine)
    }

    func test_ONR83_findingsCapCountsThisChangeOnly() {
        var o = armed()
        for _ in 1...3 { o.beginRound(); o.reviewPhase = o.phaseAfter(.findings) }
        XCTAssertEqual(o.roundsThisChange, 3)
        XCTAssertEqual(o.reviewPhase, .needsDecision, "the third round with findings goes to the owner")
        XCTAssertTrue(o.canStartReviewRound, "the owner's call settles this change; the next change is still reviewed")
        o.beginRound()
        XCTAssertEqual(o.roundsThisChange, 1)
        o.reviewPhase = o.phaseAfter(.findings)
        XCTAssertEqual(o.reviewPhase, .fixing, "a new change gets its own three rounds")
    }

    func test_ONR83_fixingAtTheCap_noExtraRound() {
        var o = armed()
        for _ in 1...3 { o.beginRound() }
        o.reviewPhase = .fixing
        XCTAssertFalse(o.canStartReviewRound, "while a change is being fixed its cap still holds")
    }

    func test_ONR83_onlyOffIsTerminal() {
        XCTAssertTrue(ReviewLoopPhase.inactive.isTerminal)
        for p in [ReviewLoopPhase.passed, .needsDecision, .fixing, .awaitingDeliverable, .reviewing, .paused] {
            XCTAssertFalse(p.isTerminal, "\(p)")
        }
        XCTAssertTrue(ReviewLoopPhase.passed.isSettled && ReviewLoopPhase.needsDecision.isSettled)
    }

    func test_ONR83_sessionSavedBefore_continuesItsChange() throws {
        // Saved mid-way before ONR-83: round 1 of 3, fixing; no change fields.
        let json = #"{"autoRouted":false,"maxSubagents":0,"allowMeteredSubagents":false,"delegationRoster":[],"adversarialReviewEnabled":true,"maxReviewRounds":3,"reviewPhase":"fixing","currentRound":1,"rounds":[]}"#
        var o = try JSONDecoder().decode(SessionOrchestration.self, from: Data(json.utf8))
        XCTAssertEqual(o.roundsThisChange, 1)
        o.beginRound()
        XCTAssertEqual(o.roundsThisChange, 2, "round 2 of the same change")
        o.reviewPhase = .passed
        o.beginRound()
        XCTAssertEqual(o.roundsThisChange, 1); XCTAssertEqual(o.changeCount, 2)
    }

    func test_ONR83_linkedWorktrees_leaveOutTheMainCheckout() {
        let listing = """
        worktree /Users/x/Projects/labs/oneroof
        HEAD 1b1e08b5
        branch refs/heads/ganarasi/live

        worktree /Users/x/Projects/labs/oneroof/.worktrees/onr-bugs
        HEAD 616e461a
        branch refs/heads/wt/onr-bugs

        worktree /Users/x/Projects/labs/labs-data/oneroof/lane2-work
        HEAD 439a0f97
        detached
        """
        XCTAssertEqual(ReviewTargets.linkedWorktrees(porcelain: listing, main: "/Users/x/Projects/labs/oneroof"),
                       ["/Users/x/Projects/labs/oneroof/.worktrees/onr-bugs", "/Users/x/Projects/labs/labs-data/oneroof/lane2-work"])
        XCTAssertEqual(ReviewTargets.linkedWorktrees(porcelain: listing, main: "/Users/x/Projects/labs/oneroof/.worktrees/onr-bugs"),
                       ["/Users/x/Projects/labs/labs-data/oneroof/lane2-work"], "seen from a worktree: neither the main checkout nor itself")
    }

    func test_ONR83_filesFromBeforeTheSessionAreNotItsWork() {
        let launched = Date(timeIntervalSince1970: 1_000_000)
        let entries: [(path: String, modified: Date?)] = [
            ("docs/strategy/old-notes.md", launched.addingTimeInterval(-86_400)),
            ("app/Sources/New.swift", launched.addingTimeInterval(60)),
            ("removed.txt", nil),
        ]
        XCTAssertEqual(ReviewTargets.sessionPaths(entries, since: launched), ["app/Sources/New.swift", "removed.txt"])
        XCTAssertEqual(ReviewTargets.sessionPaths(entries, since: nil).count, 3, "no start time: everything counts, as before")
    }

    // MARK: review R2

    func test_ONR83_R2_2_worktreeClaimedByTicketWhenTheSessionHasOne() {
        XCTAssertEqual(ReviewDiff.worktreeKeys(ticket: "ONR-78", workstream: "ONR-BUGS-AND-ASKS"), ["ONR-78"])
        XCTAssertEqual(ReviewDiff.worktreeKeys(ticket: nil, workstream: "ONR-BUGS-AND-ASKS"), ["[onr-bugs-and-asks]"])
        let other = ["616e461a ONR-83 · [onr-bugs-and-asks] review loop"]
        XCTAssertTrue(ReviewDiff.ownCommits(other, keys: ReviewDiff.worktreeKeys(ticket: "ONR-78", workstream: "ONR-BUGS-AND-ASKS")).isEmpty,
                      "a sibling session's ONR-83 worktree is not the ONR-78 session's")
    }

    func test_ONR83_R2_3_sendFindingsAtTheCap_nextFixIsReviewed() {
        var o = armed()
        for _ in 1...3 { o.beginRound(); o.reviewPhase = o.phaseAfter(.findings) }
        XCTAssertEqual(o.reviewPhase, .needsDecision)
        o.ownerSendsFindingsOn()
        XCTAssertEqual(o.reviewPhase, .fixing)
        XCTAssertTrue(o.canStartReviewRound, "the owner's decision opens a new cycle")
        o.beginRound()
        XCTAssertEqual(o.roundsThisChange, 1)
        // Before the cap the button only moves to fixing (same change).
        var p = armed(); p.beginRound(); p.reviewPhase = p.phaseAfter(.findings); p.ownerSendsFindingsOn()
        XCTAssertEqual(p.roundsThisChange, 1); XCTAssertEqual(p.changeCount, 1)
    }

    func test_ONR83_R2_4_manualRerunOfTheSameContentCountsAgainstThatChange() {
        var o = armed()
        o.beginRound(); o.lastReviewedFingerprint = "A"; o.reviewPhase = o.phaseAfter(.pass)
        XCTAssertEqual(o.manualRound(fingerprint: "B"), .newChange, "new content after a pass")
        XCTAssertEqual(o.manualRound(fingerprint: "A"), .sameChange, "the same content again is a re-run")
        o.beginRound(sameChange: true); o.reviewPhase = .passed
        XCTAssertEqual(o.roundsThisChange, 2); XCTAssertEqual(o.changeCount, 1)
        o.beginRound(sameChange: true); o.reviewPhase = .passed
        XCTAssertEqual(o.manualRound(fingerprint: "A"), .refused, "three runs of one change: no fourth")
        XCTAssertEqual(o.manualRound(fingerprint: "C"), .newChange)
        o.reviewPhase = .reviewing
        XCTAssertEqual(o.manualRound(fingerprint: "C"), .refused, "never while a round runs")
    }

    func test_ONR83_R2_5_preLaunchDeletionIsNotTheSessionsWork() {
        let launched = Date(timeIntervalSince1970: 1_000_000)
        let dates: [String: Date] = ["/r/docs": launched.addingTimeInterval(-3600), "/r/app/new": launched.addingTimeInterval(30), "/r": launched.addingTimeInterval(-60)]
        let look = { (p: String) in dates[p] }
        let old = ReviewTargets.evidenceDate("docs/gone.md", in: "/r", modified: look)
        let fresh = ReviewTargets.evidenceDate("app/new/gone.swift", in: "/r", modified: look)
        let deep = ReviewTargets.evidenceDate("x/y/z.txt", in: "/r", modified: look)
        XCTAssertEqual(old, launched.addingTimeInterval(-3600))
        XCTAssertEqual(ReviewTargets.sessionPaths([("docs/gone.md", old), ("app/new/gone.swift", fresh), ("x/y/z.txt", deep)], since: launched),
                       ["app/new/gone.swift"], "a deletion counts only when its folder changed after launch")
    }

    func test_ONR78_R2_1_knownKeyFiles_coverConnectionsAndEvals() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("evals-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try Data(#"{"openai":{"key_file":"/w/_common/creds/openai.txt"},"fireworks":{"key_file":"/w/keys/fw.txt"}}"#.utf8)
            .write(to: dir.appendingPathComponent("providers.json"))
        let c = HostedConnection(name: "x", provider: .fireworks, model: "m", keyFile: "/w/keys/fw.txt")
        XCTAssertEqual(HostedKeyAdoption.knownKeyFiles(connections: [c], evalsDirectory: dir.path),
                       ["/w/keys/fw.txt", "/w/_common/creds/openai.txt"], "the loop path sees Evals' other credential folders too")
    }

    // MARK: review R3

    func test_ONR83_R3_3_resumeKeepsPollingARoundStillOut() {
        var o = armed()
        XCTAssertEqual(o.phaseOnResume, .awaitingDeliverable)
        o.beginRound(); o.rounds.append(ReviewRoundRecord(round: 1, reviewerAgent: .codex, verdict: .pending))
        XCTAssertEqual(o.phaseOnResume, .reviewing, "paused mid-round: its verdict is still collected")
        o.rounds[0].verdict = .pass
        XCTAssertEqual(o.phaseOnResume, .passed)
        o.rounds[0].verdict = .findings
        XCTAssertEqual(o.phaseOnResume, .fixing)
        o.beginRound(); o.beginRound()
        XCTAssertEqual(o.phaseOnResume, .needsDecision)
    }

    func test_ONR83_R3_5_baselineRemembersPreexistingDeletions() throws {
        let old = try JSONDecoder().decode(ReviewTargets.Baseline.self, from: Data(#"{"head":"1b1e08b5"}"#.utf8))
        XCTAssertNil(old.deletedBefore, "baselines saved before decode unchanged")
        let b = ReviewTargets.Baseline(head: "x", fingerprint: nil, deletedBefore: ["docs/gone.md"])
        let back = try JSONDecoder().decode(ReviewTargets.Baseline.self, from: JSONEncoder().encode(b))
        XCTAssertEqual(back.deletedBefore, ["docs/gone.md"])
    }

    func test_ONR78_R3_1_hostedLoopCarriesEverySavedKeyFile() throws {
        var l = Loop(id: "x", name: "x", goal: "g", check: "c", repoPath: "/r", agent: .opencode)
        l.hostedKeyFiles = ["/w/keys/a.txt", "/w/creds/b.txt"]
        let back = try JSONDecoder().decode(Loop.self, from: JSONEncoder().encode(l))
        XCTAssertEqual(back.hostedKeyFiles, ["/w/keys/a.txt", "/w/creds/b.txt"])
    }
}

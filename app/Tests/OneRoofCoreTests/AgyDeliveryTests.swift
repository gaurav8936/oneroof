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

/// ONR-166: a reviewer out of usage is named as such, the lead is told the review could not finish (not "findings"),
/// and no new round starts before the reviewer can try again.
final class ReviewerOutageTests: XCTestCase {
    let codexScreen = """
    ■ You’ve hit your usage limit. Upgrade to Pro (https://chatgpt.com/explore/pro), visit https://chatgpt.com/settings/usage to purchase more
    credits or try again at 10:28 PM.
    › Ask Codex to do anything
    """

    func test_ONR166_usageLimitIsNamedWithItsRetryTime() {
        XCTAssertEqual(ReviewerOutage.reason(screen: codexScreen, agent: .codex), "Codex hit its usage limit (try again at 10:28 PM)")
        XCTAssertNil(ReviewerOutage.reason(screen: "VERDICT: PASS\nSUMMARY: fine", agent: .codex))
        let now = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 21, minute: 40))!
        let until = ReviewerOutage.until(screen: codexScreen, now: now)
        XCTAssertEqual(Calendar.current.dateComponents([.hour, .minute], from: until), DateComponents(hour: 22, minute: 28))
        XCTAssertEqual(ReviewerOutage.until(screen: "", now: now), now.addingTimeInterval(3600))
    }

    func test_ONR166_aFailedReviewIsNotCalledFindings() {
        let m = OrchestrationPlanner.coderSettledMessage(round: 1, maxRounds: 3, passed: false,
                                                         summary: "Codex hit its usage limit (try again at 10:28 PM)", failed: true)
        XCTAssertTrue(m.contains("REVIEW COULD NOT FINISH"))
        XCTAssertFalse(m.contains("FINDINGS") || m.contains("round limit reached"))
        XCTAssertTrue(m.contains("Codex hit its usage limit"))
    }

    func test_ONR166_outageFieldRoundTrips() throws {
        var o = SessionOrchestration(); o.reviewerOutUntil = Date(timeIntervalSince1970: 1_800_000_000)
        let back = try JSONDecoder().decode(SessionOrchestration.self, from: JSONEncoder().encode(o))
        XCTAssertEqual(back.reviewerOutUntil, o.reviewerOutUntil)
        XCTAssertNil(try JSONDecoder().decode(SessionOrchestration.self, from: JSONEncoder().encode(SessionOrchestration())).reviewerOutUntil)
    }
}

/// Claude review 2026-12-17 (findings 1, 2, 4, 5).
final class ClaudeReviewFixTests: XCTestCase {
    let cal = Calendar.current
    func at(_ h: Int, _ m: Int) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: h, minute: m))! }

    func test_1_aRetryTimeJustPassedMeansNowNotTomorrow() {
        XCTAssertEqual(ReviewerOutage.until(screen: "You've hit your usage limit … try again at 9:39 PM.", now: at(21, 40)), at(21, 40))
        XCTAssertEqual(ReviewerOutage.until(screen: "You've hit your usage limit … try again at 10:28 PM.", now: at(21, 40)), at(22, 28))
    }

    func test_2_matchingIsCaseFree_coversResetStyles_andIgnoresTheDiff() {
        XCTAssertEqual(ReviewerOutage.retryTime("Try again at 10:28 PM"), "10:28 PM")
        XCTAssertEqual(ReviewerOutage.retryTime("5-hour limit reached ∙ resets 3am"), "3am")
        XCTAssertEqual(ReviewerOutage.reason(screen: "5-hour limit reached ∙ resets 3am", agent: .claude),
                       "Claude hit its usage limit (try again at 3am)")
        let diff = "+        #\"hit your usage limit\"#, #\"usage limit reached\"#,\n-    old line\n@@ -1 +1 @@\n> Ask anything"
        XCTAssertNil(ReviewerOutage.reason(screen: diff, agent: .codex), "text inside the diff under review is no outage")
    }

    func test_4_savedSecondReviewerAndPickerRespectTheFence() {
        XCTAssertEqual(ReviewMerge.savedOrPicked(.kimi, coder: .claude, first: .codex, enabled: [.claude, .codex, .agy, .kimi], fenced: true),
                       AgentKind.agy, "a saved Kimi is replaced under No waiting")
        XCTAssertEqual(ReviewMerge.savedOrPicked(.kimi, coder: .claude, first: .codex, enabled: [.claude, .codex, .agy, .kimi], fenced: false),
                       AgentKind.kimi)
        let fenced = CrewPicker.groups(enabled: [.kimi, .codex], models: [], fencedCompanion: true).flatMap(\.picks).map(\.agent)
        XCTAssertFalse(fenced.contains(.kimi)); XCTAssertTrue(fenced.contains(.codex))
        XCTAssertTrue(CrewPicker.groups(enabled: [.kimi, .codex], models: []).flatMap(\.picks).map(\.agent).contains(.kimi))
    }

    func test_5_aBusyAntigravityScreenIsNeverTypedInto() {
        let now = Date(), quiet = now.addingTimeInterval(-120)
        let busy = "⣽  3/5 steps · Running command... 2s\n  ⎿  ✓ Create lead"
        let idle = "  Ready.\n────────\n>\n────────\n[Gemini] not-logged-in"
        XCTAssertFalse(Session.canDeliver(.running, agent: .agy, ready: true, lastOutput: quiet, now: now, screen: busy))
        XCTAssertTrue(Session.canDeliver(.running, agent: .agy, ready: true, lastOutput: quiet, now: now, screen: idle))
        XCTAssertTrue(Session.agyBusy(busy)); XCTAssertFalse(Session.agyBusy(idle))
    }
}

/// ONR-171: a reviewer reused for a later round could not write its verdict when its fence named one round's folder.
final class VerdictFenceTests: XCTestCase {
    func test_ONR171_roundOnlyFenceIsRecognised_sessionFolderIsNot() {
        let base = "/w/labs/oneroof/scratchpad/review-loops/B2E26436-B9AE"
        XCTAssertTrue(RoleProfile.roundOnlyFence(args: ["--add-dir", base + "/companions/reviewer-2", "--add-dir", base + "/round-3"], writable: []))
        XCTAssertTrue(RoleProfile.roundOnlyFence(args: [], writable: [base + "/round-12/"]))
        XCTAssertFalse(RoleProfile.roundOnlyFence(args: ["--add-dir", base + "/companions/reviewer-2", "--add-dir", base], writable: []))
        XCTAssertFalse(RoleProfile.roundOnlyFence(args: [], writable: []))
    }

    func test_ONR171_theSessionFolderFenceCoversEveryRound() {
        let base = "/w/scratchpad/review-loops/S1"
        let f = RoleProfile.companion(agent: .agy, leadTree: "/w", scratch: base + "/companions/c", verdictFolder: base)
        XCTAssertTrue(f.writable.contains(base), "every round-N folder lies inside the session folder")
    }

    /// The live case of 2026-12-19: an Antigravity reviewer started on dev.23 (before ONR-199) with a deny over the whole
    /// workspace; its verdict folder sits inside it, so Antigravity refused every later verdict and it was still reused.
    func test_ONR171_agyReviewerWhoseDenyCoversItsOwnFoldersIsReplaced() {
        let base = "/Users/x/Projects/labs/oneroof/scratchpad/review-loops/AAC8B084"
        let stale = ["--dangerously-skip-permissions", "--sandbox", "--add-dir", base + "/companions/reviewer-2", "--add-dir", base,
                     "--settings", #"{"permissions":{"deny":["write_file(/Users/x/Projects)"]}}"#]
        XCTAssertFalse(RoleProfile.roundOnlyFence(args: stale, writable: []), "the old check missed it: why it was reused")
        XCTAssertTrue(RoleProfile.agyDenyBlocksOwnFolders(args: stale))
        XCTAssertTrue(RoleProfile.cannotWriteLaterVerdicts(agent: .agy, args: stale, writable: []))
        // Today's fence (ONR-199) denies the lead tree's other entries, never a folder holding its own: kept.
        let fresh = RoleProfile.companion(agent: .agy, leadTree: "/Users/x/Projects", scratch: base + "/companions/reviewer-2",
                                          verdictFolder: base)
        XCTAssertFalse(RoleProfile.agyDenyBlocksOwnFolders(args: fresh.args), "\(fresh.args)")
        // A deny on an unrelated tree, a trailing slash, and an exact match.
        XCTAssertFalse(RoleProfile.agyDenyBlocksOwnFolders(args: ["--add-dir", base, "--settings", #"{"permissions":{"deny":["write_file(/Users/x/Other)"]}}"#]))
        XCTAssertTrue(RoleProfile.agyDenyBlocksOwnFolders(args: ["--add-dir", base + "/", "--settings", #"{"permissions":{"deny":["write_file(/Users/x/Projects/)"]}}"#]))
        XCTAssertTrue(RoleProfile.agyDenyBlocksOwnFolders(args: ["--add-dir", base, "--settings", "{\"permissions\":{\"deny\":[\"write_file(\(base))\"]}}"]))
        // Other agents are judged by their own rules only; garbage settings never crash.
        XCTAssertFalse(RoleProfile.cannotWriteLaterVerdicts(agent: .codex, args: stale, writable: []))
        XCTAssertFalse(RoleProfile.agyDenyBlocksOwnFolders(args: ["--add-dir", base, "--settings", "not json"]))
        XCTAssertFalse(RoleProfile.agyDenyBlocksOwnFolders(args: ["--settings"]))
    }

    func test_ONR171_aReviewerThatCannotWriteItsVerdictIsNotReused() {
        let i = ReviewSessionPolicy.Input(reviewerSessionId: "agy-1", reviewerAlive: true, reviewerAgent: .agy, wantedAgent: .agy,
                                          roundsWithReviewer: 3, cannotWriteVerdict: true)
        XCTAssertEqual(ReviewSessionPolicy.decide(i), .newSession(.cannotWriteVerdict))
        var ok = i; ok.cannotWriteVerdict = false
        XCTAssertEqual(ReviewSessionPolicy.decide(ok), .reuse(sessionId: "agy-1"), "a reviewer that can write is still kept")
        XCTAssertTrue(ReviewSessionDecision.newSession(.cannotWriteVerdict).note.contains("could not write its verdict"))
    }

    /// Any future cause: a round whose reviewer finished without its verdict file makes the next round start fresh.
    func test_ONR171_aLostVerdictLastRoundMeansAFreshReviewerNextRound() throws {
        var lost = ReviewerVerdict(agent: .agy, sessionId: "agy-1", verdictPath: "/r/round-3/verdict-agy.md", verdict: .error)
        lost.lostVerdict = true
        let codex = ReviewerVerdict(agent: .codex, sessionId: "cx-1", verdictPath: "/r/round-3/verdict-codex.md", verdict: .pass)
        let r3 = ReviewRoundRecord(round: 3, reviewerAgent: .codex, reviewerSessionId: "cx-1", reviewers: [codex, lost])
        XCTAssertTrue(ReviewSessionPolicy.lostLastVerdict(by: "agy-1", in: [r3]))
        XCTAssertFalse(ReviewSessionPolicy.lostLastVerdict(by: "cx-1", in: [r3]))
        // A later round it wrote fine clears it; a usage-limit error (no lostVerdict) never counts.
        let wrote = ReviewerVerdict(agent: .agy, sessionId: "agy-1", verdictPath: "/r/round-4/verdict-agy.md", verdict: .pass)
        XCTAssertFalse(ReviewSessionPolicy.lostLastVerdict(by: "agy-1", in: [r3, ReviewRoundRecord(round: 4, reviewerAgent: .agy, reviewers: [wrote])]))
        let outage = ReviewerVerdict(agent: .agy, sessionId: "agy-1", verdictPath: "/r/round-5/verdict-agy.md", verdict: .error, summary: "usage limit")
        XCTAssertFalse(ReviewSessionPolicy.lostLastVerdict(by: "agy-1", in: [ReviewRoundRecord(round: 5, reviewerAgent: .agy, reviewers: [outage])]))
        // Round records saved before this field still decode (lostVerdict = nil).
        let old = try JSONDecoder().decode(ReviewerVerdict.self, from: Data(#"{"agent":"agy","sessionId":"s","verdictPath":"/p","verdict":"error","summary":"","details":""}"#.utf8))
        XCTAssertNil(old.lostVerdict)
        let reason = try JSONDecoder().decode(ReviewSessionReason.self, from: JSONEncoder().encode(ReviewSessionReason.cannotWriteVerdict))
        XCTAssertEqual(reason, .cannotWriteVerdict)
    }
}

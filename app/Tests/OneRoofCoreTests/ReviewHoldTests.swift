import XCTest
@testable import OneRoofCore

/// ONR-67 · the parent waits for its review; a slow reviewer stops holding the round after the limit.
final class ReviewHoldTests: XCTestCase {
    func orch(_ parts: [ReviewerVerdict], started: Date) -> SessionOrchestration {
        var o = SessionOrchestration(adversarialReviewEnabled: true)
        o.reviewPhase = .reviewing   // a round in progress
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

    // MARK: review R2

    /// R2 #1: a partial or unsettled verdict file never holds the round past the limit or a "Go on".
    func test_R2_partialVerdict_stillTimesOut_andGoesOn() {
        // Partial text ("VERDICT:"), not settled, reviewer still live.
        XCTAssertEqual(ReviewHold.decide(hasText: true, settled: false, parsedIsError: false, finished: false, age: 60, limit: 900, goOn: false), .keepWaiting)
        XCTAssertEqual(ReviewHold.decide(hasText: true, settled: false, parsedIsError: false, finished: false, age: 900, limit: 900, goOn: false), .stopWaiting)
        XCTAssertEqual(ReviewHold.decide(hasText: true, settled: false, parsedIsError: false, finished: false, age: 30, limit: 900, goOn: true), .stopWaiting)
        // Settled but malformed while the reviewer still runs: not taken, and still subject to the limit.
        XCTAssertEqual(ReviewHold.decide(hasText: true, settled: true, parsedIsError: true, finished: false, age: 901, limit: 900, goOn: false), .stopWaiting)
        // A settled valid verdict is taken even past the limit; no file + finished is reported as such.
        XCTAssertEqual(ReviewHold.decide(hasText: true, settled: true, parsedIsError: false, finished: false, age: 5000, limit: 900, goOn: true), .take)
        XCTAssertEqual(ReviewHold.decide(hasText: false, settled: false, parsedIsError: false, finished: true, age: 100, limit: 900, goOn: false), .finishedWithoutVerdict)
    }

    /// R2 (Antigravity #2): a stopped loop never shows a reviewer as still at work.
    func test_R2_stoppedLoop_neverShowsWorking() {
        let t0 = Date(timeIntervalSince1970: 1_000)
        var o = orch([ReviewerVerdict(agent: .agy, sessionId: "ag", verdictPath: "/v")], started: t0)
        o.reviewPhase = .reviewing
        XCTAssertEqual(ReviewHold.state(of: "ag", in: o, now: t0.addingTimeInterval(60)), .working(seconds: 60))
        o.reviewPhase = .inactive; o.adversarialReviewEnabled = false
        XCTAssertEqual(ReviewHold.state(of: "ag", in: o, now: t0.addingTimeInterval(7200)), .idle)
    }

    /// R2 (Antigravity #1): the bar shows only over the session while its review runs.
    func test_R2_holdBar_onlyOverTheSession() {
        XCTAssertTrue(ReviewHold.showsBar(sessionViewShown: true, enabled: true, phase: .reviewing))
        XCTAssertFalse(ReviewHold.showsBar(sessionViewShown: false, enabled: true, phase: .reviewing), "Loops, Projects, Needs you …")
        XCTAssertFalse(ReviewHold.showsBar(sessionViewShown: true, enabled: true, phase: .fixing))
        XCTAssertFalse(ReviewHold.showsBar(sessionViewShown: true, enabled: false, phase: .reviewing))
    }

    /// R2 #2 (Codex): ticket keys match whole tokens. The real log 19515607..c032d42c holds ONR-52…ONR-69, never ONR-5.
    func test_R2_ticketKey_matchesWholeTokensOnly() {
        let log = [
            "c032d42c ONR-69 · [onr-iphone] loop rounds leave the phone's session list (as on the Mac); turn previews return on a drag from a 12 pt rail strip; battery --turns/--visible and rail-preview checks",
            "88677f73 ONR-66 ONR-67 · [onr-review-sessions] reviewers as a tree under their parent with a REVIEWER tag and their state (option D, owner 12-15); the parent is on hold while its review runs, with a time limit per reviewer",
            "590527b4 ONR-58 ONR-54 ONR-65 ONR-55 ONR-62 · [onr-review-sessions] review R1 fixes: catalogue prices reach the launcher as today; band colours per pane; no cross-repo base or other-session-only triggers; indent only under a parent in the same section; an ended parent's review loop stops",
            "a383a1ce ONR-57 · [onr-iphone] scrolling near the right edge is a scroll, never the turn rail (rail needs a 0.3 s hold); the history reader never shows a blank screen; a swipe never scrolls the Mac",
            "c9360a67 ONR-54 · [onr-review-sessions] the Sessions column resizes again on macOS 27.2: the v2 split drops the folded classic Files item; G9 opens Loops' Library first (ONR-51); new G17 drags the column both ways",
            "7b2fb18a ONR-65 · [onr-review-sessions] adversarial review covers every repo the session changed, wherever it started (sessions at ~/Projects were never reviewed)",
            "5707f7b5 ONR-58 · [onr-review-sessions] open-weight sessions start: New Session uses the keys saved in Evals, catalogue prices need no daily check, the installed hosted runtime is found by itself",
            "e993b8bd ONR-56 · [onr-review-sessions] one reviewer session per (primary, agent) across every review run; no automatic 3-round or deadlock respawn",
            "9309d891 ONR-62 · [onr-review-sessions] reviewers and helpers end with their parent, however it ended; orphans no longer indent under an unrelated row (ONR-55)"
        ]
        let own = ReviewDiff.deliverableCommits(log, keys: ["ONR-5"])
        XCTAssertEqual(own, [], "ONR-5 must not match ONR-56/ONR-58/…")
        XCTAssertFalse(ReviewDiff.hasDeliverable(dirty: false, own: own))
        let mixed = log + ["abc1234 ONR-5 ONR-62 · [x] the real one"]
        XCTAssertEqual(ReviewDiff.deliverableCommits(mixed, keys: ["ONR-5"]), ["abc1234 ONR-5 ONR-62 · [x] the real one"])
        // Bracketed workstream tags still match as written.
        XCTAssertEqual(ReviewDiff.deliverableCommits(log, keys: ["[onr-iphone]"]).count, log.filter { $0.contains("[onr-iphone]") }.count)
    }

    /// Review R3: the pill counts the reviewers shown in this section: one visible PASS reviewer, the FINDINGS one
    /// filtered out → "1 reviewer", no findings; with the filter removed → both, and folded it says 1 with findings.
    func test_R3_pill_countsOnlyTheSectionsReviewers() {
        let t0 = Date(timeIntervalSince1970: 1_000)
        var cx = ReviewerVerdict(agent: .codex, sessionId: "cx", verdictPath: "/v1"); cx.verdict = .pass
        var ag = ReviewerVerdict(agent: .agy, sessionId: "ag", verdictPath: "/v2"); ag.verdict = .findings; ag.details = "1. a\n2. b"
        let o = orch([cx, ag], started: t0)
        XCTAssertEqual(ReviewHold.pillLabel(reviewers: ["cx"], in: o, open: false, now: t0), "1 reviewer")
        XCTAssertEqual(ReviewHold.pillLabel(reviewers: ["cx"], in: o, open: true, now: t0), "1 reviewer")
        XCTAssertEqual(ReviewHold.pillLabel(reviewers: ["cx", "ag"], in: o, open: false, now: t0), "2 reviewers · 1 with findings")
        XCTAssertEqual(ReviewHold.pillLabel(reviewers: ["cx", "ag"], in: o, open: true, now: t0), "2 reviewers")
    }
}

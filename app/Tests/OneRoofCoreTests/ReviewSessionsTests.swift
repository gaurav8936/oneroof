import XCTest
@testable import OneRoofCore

/// ONR-REVIEW-SESSIONS · cascade close tree (ONR-47), review-session rules (ONR-44), two reviewers (ONR-48),
/// folding reviews in the list (ONR-45) and the Agent Analysis trace (ONR-46).
final class ReviewSessionsTests: XCTestCase {

    private func item(_ id: String, parent: String? = nil, agent: AgentKind = .claude, review: Bool = false,
                      status: SessionStatus = .running, created: TimeInterval = 0) -> BoardItem {
        var s = Session(id: id, name: id, agent: agent, repoPath: "/p", tags: review ? ["review", "adversarial"] : [])
        s.parentSessionId = parent
        s.createdAt = Date(timeIntervalSince1970: created)
        return BoardItem(id: id, session: s, status: status, adopted: false)
    }

    // MARK: ONR-47 cascade close

    func test_ONR47_descendants_nearestFirst_andGrandchildren() {
        let d = SessionTree.descendants(of: "p", parents: [("p", nil), ("r1", "p"), ("r2", "p"), ("h", "p"), ("hh", "h"), ("x", nil)])
        XCTAssertEqual(Set(d.prefix(3)), ["r1", "r2", "h"])
        XCTAssertEqual(d.last, "hh")
        XCTAssertFalse(d.contains("p")); XCTAssertFalse(d.contains("x"))
    }

    func test_ONR47_descendants_cycleSafe() {
        let d = SessionTree.descendants(of: "a", parents: [("a", "b"), ("b", "a"), ("c", "c")])
        XCTAssertEqual(d, ["b"])
    }

    func test_ONR47_root_walksUp_andStopsOnCycle() {
        XCTAssertEqual(SessionTree.root(of: "hh", parentOf: ["hh": "h", "h": "p"]), "p")
        XCTAssertEqual(SessionTree.root(of: "a", parentOf: ["a": "b", "b": "a"]), "b")
    }

    // MARK: ONR-44 rules

    private func input(id: String? = "r1", alive: Bool = true, agent: AgentKind? = .codex, wanted: AgentKind = .codex,
                       rounds: Int = 1, deadlocked: Bool = false, fresh: Bool = false) -> ReviewSessionPolicy.Input {
        .init(reviewerSessionId: id, reviewerAlive: alive, reviewerAgent: agent, wantedAgent: wanted,
              roundsWithReviewer: rounds, deadlocked: deadlocked, ownerAskedFresh: fresh)
    }

    func test_ONR44_sameReviewerContinues_byDefault() {
        XCTAssertEqual(ReviewSessionPolicy.decide(input()), .reuse(sessionId: "r1"))
    }

    func test_ONR44_newSession_onlyForAReason() {
        XCTAssertEqual(ReviewSessionPolicy.decide(input(id: nil)), .newSession(.firstRound))
        XCTAssertEqual(ReviewSessionPolicy.decide(input(alive: false)), .newSession(.reviewerGone))
        XCTAssertEqual(ReviewSessionPolicy.decide(input(wanted: .claude)), .newSession(.differentVendor))
        XCTAssertEqual(ReviewSessionPolicy.decide(input(fresh: true)), .newSession(.ownerAsked))
    }

    // MARK: ONR-56 reviewers stay with the conversation

    func test_ONR56_manyRoundsOrRepeatedFindings_keepTheSameReviewer() {
        XCTAssertEqual(ReviewSessionPolicy.decide(input(rounds: 12)), .reuse(sessionId: "r1"))
        XCTAssertEqual(ReviewSessionPolicy.decide(input(deadlocked: true)), .reuse(sessionId: "r1"))
    }

    func test_ONR56_standingReviewer_foundAcrossRuns_whenThisRunHasNoRounds() {
        // A new review run starts with no rounds; the Codex reviewer from the earlier run is still live under the primary.
        let kids = [ReviewSessionPolicy.Child(id: "codexA", agent: .codex, isReview: true, alive: true),
                    ReviewSessionPolicy.Child(id: "agyA", agent: .agy, isReview: true, alive: true),
                    ReviewSessionPolicy.Child(id: "helper", agent: .codex, isReview: false, alive: true)]
        XCTAssertEqual(ReviewSessionPolicy.standingReviewer(for: .codex, rounds: [], children: kids), "codexA")
        XCTAssertEqual(ReviewSessionPolicy.standingReviewer(for: .agy, rounds: [], children: kids), "agyA")
        XCTAssertNil(ReviewSessionPolicy.standingReviewer(for: .claude, rounds: [], children: kids))
    }

    func test_ONR56_standingReviewer_prefersTheLiveOneOnRecord_newestFirst() {
        let r1 = ReviewRoundRecord(round: 1, reviewerAgent: .codex, reviewerSessionId: "old")
        let r2 = ReviewRoundRecord(round: 2, reviewerAgent: .codex, reviewerSessionId: "new")
        let kids = [ReviewSessionPolicy.Child(id: "old", agent: .codex, isReview: true, alive: true),
                    ReviewSessionPolicy.Child(id: "new", agent: .codex, isReview: true, alive: true)]
        XCTAssertEqual(ReviewSessionPolicy.standingReviewer(for: .codex, rounds: [r1, r2], children: kids), "new")
        let newGone = [kids[0], ReviewSessionPolicy.Child(id: "new", agent: .codex, isReview: true, alive: false)]
        XCTAssertEqual(ReviewSessionPolicy.standingReviewer(for: .codex, rounds: [r1, r2], children: newGone), "old")
    }

    func test_ONR56_standingReviewer_allGone_returnsNewestOnRecord_soTheReasonIsReviewerGone() {
        let r1 = ReviewRoundRecord(round: 1, reviewerAgent: .codex, reviewerSessionId: "dead")
        let id = ReviewSessionPolicy.standingReviewer(for: .codex, rounds: [r1], children: [])
        XCTAssertEqual(id, "dead")
        XCTAssertEqual(ReviewSessionPolicy.decide(input(id: id, alive: false)), .newSession(.reviewerGone))
    }

    func test_ONR44_deadlock_isTheSameFindingsTwice() {
        let a = ReviewRoundRecord(round: 1, reviewerAgent: .codex, verdict: .findings, summary: "Missing test for X")
        let b = ReviewRoundRecord(round: 2, reviewerAgent: .codex, verdict: .findings, summary: " missing test for x ")
        let c = ReviewRoundRecord(round: 2, reviewerAgent: .codex, verdict: .findings, summary: "Another problem")
        XCTAssertTrue(ReviewSessionPolicy.isDeadlocked([a, b], reviewer: .codex))
        XCTAssertFalse(ReviewSessionPolicy.isDeadlocked([a, c], reviewer: .codex))
        XCTAssertFalse(ReviewSessionPolicy.isDeadlocked([a, b], reviewer: .claude))
    }

    func test_ONR44_roundsReviewed_countsBothShapes() {
        let old = ReviewRoundRecord(round: 1, reviewerAgent: .codex, reviewerSessionId: "r1")
        let dual = ReviewRoundRecord(round: 2, reviewerAgent: .codex, reviewers: [
            ReviewerVerdict(agent: .codex, sessionId: "r1", verdictPath: "/a"), ReviewerVerdict(agent: .agy, sessionId: "r2", verdictPath: "/b")])
        XCTAssertEqual(ReviewSessionPolicy.roundsReviewed(by: "r1", in: [old, dual]), 2)
        XCTAssertEqual(ReviewSessionPolicy.roundsReviewed(by: "r2", in: [old, dual]), 1)
    }

    // MARK: ONR-48 two reviewers

    func test_ONR48_secondReviewer_isAThirdVendor() {
        XCTAssertEqual(ReviewMerge.secondReviewer(coder: .claude, first: .codex, enabled: [.claude, .codex, .agy, .kimi]), .agy)
        XCTAssertEqual(ReviewMerge.secondReviewer(coder: .claude, first: .codex, enabled: [.claude, .codex]), nil)
    }

    func test_ONR48_combine_passOnlyWhenAllPass() {
        let p = { (a: AgentKind, k: ReviewVerdictKind, body: String) in
            ReviewerVerdict(agent: a, sessionId: nil, verdictPath: "/\(a.rawValue)", verdict: k, summary: "\(k)", details: body) }
        XCTAssertEqual(ReviewMerge.combine([p(.codex, .pass, ""), p(.agy, .pass, "")]).kind, .pass)
        XCTAssertEqual(ReviewMerge.combine([p(.codex, .pass, ""), p(.agy, .findings, "1. a.swift:3 bad")]).kind, .findings)
        XCTAssertEqual(ReviewMerge.combine([p(.codex, .pass, ""), p(.agy, .error, "")]).kind, .error)
        XCTAssertEqual(ReviewMerge.combine([p(.codex, .pending, ""), p(.agy, .findings, "")]).kind, .pending)
    }

    func test_ONR48_combine_namesSharedFindings_andKeepsEachReviewer() {
        let a = ReviewerVerdict(agent: .codex, sessionId: nil, verdictPath: "/a", verdict: .findings, summary: "s",
                                details: "VERDICT: FINDINGS\n1. Sources/A.swift:12 nil crash\n2. B.swift:4 typo")
        let b = ReviewerVerdict(agent: .agy, sessionId: nil, verdictPath: "/b", verdict: .findings, summary: "s",
                                details: "VERDICT: FINDINGS\n1. Sources/A.swift:12 force unwrap")
        let m = ReviewMerge.combine([a, b])
        XCTAssertTrue(m.body.contains("Raised by more than one reviewer: Sources/A.swift:12"))
        XCTAssertTrue(m.body.contains("### Codex"))
        XCTAssertTrue(m.body.contains("### \(AgentKind.agy.displayName)"))
    }

    func test_ONR48_roundRecord_decodesWithoutReviewers() throws {
        let r = ReviewRoundRecord(round: 1, reviewerAgent: .codex)
        var obj = try JSONSerialization.jsonObject(with: JSONEncoder().encode(r)) as! [String: Any]
        obj.removeValue(forKey: "reviewers")
        let back = try JSONDecoder().decode(ReviewRoundRecord.self, from: JSONSerialization.data(withJSONObject: obj))
        XCTAssertNil(back.reviewers)
        var o = SessionOrchestration(adversarialReviewEnabled: true, reviewerAgent: .codex)
        var oobj = try JSONSerialization.jsonObject(with: JSONEncoder().encode(o)) as! [String: Any]
        oobj.removeValue(forKey: "dualReview")
        o = try JSONDecoder().decode(SessionOrchestration.self, from: JSONSerialization.data(withJSONObject: oobj))
        XCTAssertNil(o.dualReview)
    }

    // MARK: ONR-45 fold

    func test_ONR45_reviewsFoldUnderTheirParent() {
        let rows = [item("p"), item("r1", parent: "p", review: true), item("h", parent: "p"), item("r2", parent: "p", review: true), item("q")]
        let folded = ReviewFold.entries(rows, expanded: [])
        XCTAssertEqual(folded.map(\.id), ["p", "reviews:p", "h", "q"])
        let open = ReviewFold.entries(rows, expanded: ["p"])
        XCTAssertEqual(open.map(\.id), ["p", "reviews:p", "r1", "r2", "h", "q"])
    }

    func test_ONR45_orphanReviewStaysARow() {
        let rows = [item("r1", parent: "gone", review: true), item("q")]
        XCTAssertEqual(ReviewFold.entries(rows, expanded: []).map(\.id), ["r1", "q"])
    }

    func test_ONR45_summary() {
        var o = SessionOrchestration(adversarialReviewEnabled: true, reviewerAgent: .codex, maxReviewRounds: 3, currentRound: 2)
        o.rounds = [ReviewRoundRecord(round: 1, reviewerAgent: .codex, verdict: .findings),
                    ReviewRoundRecord(round: 2, reviewerAgent: .codex, verdict: .pending)]
        let s = ReviewFold.summary(items: [item("r1", review: true), item("r2", review: true, status: .idle)], orchestration: o)
        XCTAssertEqual(s, "Reviews · 2 sessions · 1 working · round 2/3 · PENDING")
    }

    // MARK: ONR-46 Agent Analysis

    func test_ONR46_traceFromAnyNode_findsTheRoot_andRoles() {
        var p = item("p", created: 0)
        var o = SessionOrchestration(adversarialReviewEnabled: true, reviewerAgent: .codex, maxReviewRounds: 3)
        o.rounds = [ReviewRoundRecord(round: 1, reviewerAgent: .codex, reviewerSessionId: "r1", verdict: .findings, summary: "bug",
                                      startedAt: Date(timeIntervalSince1970: 10), finishedAt: Date(timeIntervalSince1970: 20))]
        p.session.orchestration = o
        let items = [p, item("r1", parent: "p", agent: .codex, review: true, created: 10), item("h", parent: "p", agent: .kimi, created: 5),
                     item("t", parent: "p", agent: .shell, created: 6)]
        let rep = AgentTrace.build(around: "r1", items: items)
        XCTAssertEqual(rep.rootId, "p")
        XCTAssertEqual(rep.nodes.map(\.id), ["p", "h", "r1"])
        XCTAssertEqual(rep.nodes.map(\.role), [.primary, .subagent, .reviewer])
        XCTAssertEqual(rep.nodes.last?.rounds, "R1 FINDINGS")
        XCTAssertEqual(rep.events.map(\.kind), [.started, .started, .reviewAsked, .verdict, .findingsSent])
        XCTAssertEqual(rep.reviewerSessions, 1); XCTAssertEqual(rep.findingsRounds, 1)
    }

    /// ONR-55 review R1 #4: indented only under a parent listed in the same section.
    func test_R1_isIndented_onlyUnderAParentInTheSameSection() {
        XCTAssertTrue(ReviewFold.isIndented(parentId: "p", listed: ["p", "c"]))
        XCTAssertFalse(ReviewFold.isIndented(parentId: "p", listed: ["c"]), "parent exists elsewhere (Exited, another window)")
        XCTAssertFalse(ReviewFold.isIndented(parentId: nil, listed: ["p"]))
    }

    /// Review R3: only the reviewers listed in this section count (a filtered-out reviewer is not one of them).
    func test_R3_sectionReviewers_onlyThoseInTheRows() {
        let rows = [item("p"), item("r1", parent: "p", review: true), item("h", parent: "p"), item("x")]
        XCTAssertEqual(ReviewFold.sectionReviewers(of: "p", in: rows).map(\.id), ["r1"])
        let all = rows + [item("r2", parent: "p", review: true)]
        XCTAssertEqual(ReviewFold.sectionReviewers(of: "p", in: all).map(\.id), ["r1", "r2"])
    }
}

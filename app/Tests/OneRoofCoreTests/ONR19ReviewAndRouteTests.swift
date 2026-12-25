import XCTest
@testable import OneRoofCore

/// ONR-19 · Adversarial review round 1 findings: strict verdicts, completed-only verdicts, round cap, stable content
/// fingerprint with a pre-work baseline, and open-weight routes that are ready only when they can start now.
final class ONR19ReviewAndRouteTests: XCTestCase {

    // MARK: Finding 5 · malformed verdicts never PASS

    func test_parseVerdict_rejectsPrefixAndQuotedPass() {
        XCTAssertEqual(OrchestrationPlanner.parseVerdict("VERDICT: PASSING\nSUMMARY: x").kind, .error)
        XCTAssertEqual(OrchestrationPlanner.parseVerdict("Notes first.\nExample: VERDICT: PASS\nSUMMARY: x").kind, .error)
        XCTAssertEqual(OrchestrationPlanner.parseVerdict("VERDICT: OK\nSUMMARY: x").kind, .error)
        // Half-written file: the VERDICT line is there but SUMMARY is not yet.
        XCTAssertEqual(OrchestrationPlanner.parseVerdict("VERDICT: PASS").kind, .error)
    }

    func test_parseVerdict_acceptsExactHeaders() {
        let pass = OrchestrationPlanner.parseVerdict("**VERDICT:** PASS\nSUMMARY: Clean.\n- checked a.swift")
        XCTAssertEqual(pass.kind, .pass)
        XCTAssertEqual(pass.summary, "Clean.")
        let findings = OrchestrationPlanner.parseVerdict("\n\nVERDICT: FINDINGS\n\nSUMMARY: Two bugs.\n1. a.swift:3")
        XCTAssertEqual(findings.kind, .findings)
        XCTAssertEqual(findings.summary, "Two bugs.")
    }

    func test_verdictReady_onlyWhenReviewerFinishedOrFileSettled() {
        let now = Date()
        XCTAssertTrue(OrchestrationPlanner.verdictReady(reviewerFinished: true, modifiedAt: now, now: now))
        XCTAssertFalse(OrchestrationPlanner.verdictReady(reviewerFinished: false, modifiedAt: now.addingTimeInterval(-2), now: now))
        XCTAssertTrue(OrchestrationPlanner.verdictReady(reviewerFinished: false, modifiedAt: now.addingTimeInterval(-11), now: now))
        XCTAssertFalse(OrchestrationPlanner.verdictReady(reviewerFinished: false, modifiedAt: nil, now: now))
    }

    // MARK: Finding 6 · round cap on every entry point

    func test_canStartReviewRound_stopsAtMaxAndWhileReviewing() {
        var o = SessionOrchestration(adversarialReviewEnabled: true, maxReviewRounds: 3)
        XCTAssertTrue(o.canStartReviewRound)
        o.currentRound = 3; o.reviewPhase = .fixing
        XCTAssertFalse(o.canStartReviewRound, "after round 3 no 4th round, manual or automatic")
        o.currentRound = 1; o.reviewPhase = .reviewing
        XCTAssertFalse(o.canStartReviewRound)
        o.reviewPhase = .fixing
        XCTAssertTrue(o.canStartReviewRound)
        XCTAssertFalse(SessionOrchestration(adversarialReviewEnabled: false).canStartReviewRound)
    }

    // MARK: Findings 3 + 4 · baseline and stable content fingerprint

    func test_fingerprint_isContentDigest_stableAndSensitiveToSameStatEdits() {
        let a = ReviewDiff.fingerprint(head: "abc", trackedPatch: "-let x = 1\n+let x = 2\n", untracked: ["h1 new.txt"])
        let again = ReviewDiff.fingerprint(head: "abc", trackedPatch: "-let x = 1\n+let x = 2\n", untracked: ["h1 new.txt"])
        // Same --stat (1 insertion, 1 deletion) but different content.
        let b = ReviewDiff.fingerprint(head: "abc", trackedPatch: "-let x = 1\n+let x = 3\n", untracked: ["h1 new.txt"])
        let untrackedEdit = ReviewDiff.fingerprint(head: "abc", trackedPatch: "-let x = 1\n+let x = 2\n", untracked: ["h2 new.txt"])
        XCTAssertEqual(a, again)
        XCTAssertEqual(a.count, 64, "SHA-256 hex, not a per-launch hashValue")
        XCTAssertNotEqual(a, b)
        XCTAssertNotEqual(a, untrackedEdit)
        XCTAssertEqual(ReviewDiff.fingerprint(head: "h", trackedPatch: "", untracked: ["2 b", "1 a"]),
                       ReviewDiff.fingerprint(head: "h", trackedPatch: "", untracked: ["1 a", "2 b"]))
    }

    func test_isNewDeliverable_ignoresPreExistingDirtAndRepeats() {
        let dirt = ReviewDiff.fingerprint(head: "d285", trackedPatch: "", untracked: ["h .claude/x", "h docs/a.pdf"])
        XCTAssertFalse(ReviewDiff.isNewDeliverable(current: dirt, baseline: dirt, lastReviewed: nil),
                       "an explanation-only turn on a dirty repo stays idle")
        let coderEdit = ReviewDiff.fingerprint(head: "d285", trackedPatch: "+fix\n", untracked: ["h .claude/x", "h docs/a.pdf"])
        XCTAssertTrue(ReviewDiff.isNewDeliverable(current: coderEdit, baseline: dirt, lastReviewed: nil))
        XCTAssertFalse(ReviewDiff.isNewDeliverable(current: coderEdit, baseline: dirt, lastReviewed: coderEdit),
                       "same content after a restart is not reviewed again")
        XCTAssertFalse(ReviewDiff.isNewDeliverable(current: "", baseline: nil, lastReviewed: nil))
    }

    func test_orchestrationDecodesWithoutBaseline() throws {
        let old = #"{"autoRouted":false,"maxSubagents":0,"allowMeteredSubagents":false,"delegationRoster":[],"adversarialReviewEnabled":true,"maxReviewRounds":3,"reviewPhase":"awaitingDeliverable","currentRound":0,"rounds":[]}"#
        let o = try JSONDecoder().decode(SessionOrchestration.self, from: Data(old.utf8))
        XCTAssertNil(o.baselineFingerprint)
        XCTAssertNil(o.baselineRepo)
    }

    // MARK: Finding 1 · open-weight route readiness

    private func conn(_ p: HostedProvider, checked: String) -> HostedConnection {
        let model = p.verifiedModels.first!.id
        var c = HostedConnection(name: "\(p.displayName) fixture", provider: p, model: model, keyFile: "/tmp/onr19-key.txt")
        c.inputPerMillion = 0.1; c.outputPerMillion = 0.2; c.priceChecked = checked
        return c
    }

    /// ONR-58: a route whose session prices are not the catalogue's (owner-entered rates) still needs today's check.
    private func offCatalogue(_ routes: [HostedModel]) -> [HostedModel] {
        routes.map { HostedModel(provider: $0.provider, id: $0.id + "-custom", displayName: $0.displayName,
                                 inputPerMillion: $0.inputPerMillion, outputPerMillion: $0.outputPerMillion,
                                 verified: $0.verified, priceSource: $0.priceSource) }
    }

    func test_routePicker_prefersFreshRouteOverCheaperStaleOne() {
        let now = Date(), today = HostedConnection.today(now)
        let glm = offCatalogue(HostedModel.verified.filter { $0.displayName == "GLM-5.3-Flash" })
        let stale = conn(.openrouter, checked: "2026-10-31")      // cheapest GLM route, stale
        let fresh = conn(.together, checked: today)                // dearer, checked today
        let pick = HostedRoutePicker.best(glm, in: [stale, fresh], now: now)
        XCTAssertEqual(pick?.provider, .together)
        XCTAssertTrue(HostedRoutePicker.isLaunchable(pick!, in: [stale, fresh], now: now))
    }

    func test_routePicker_staleOnlyFamilyExplainsWhy() {
        let now = Date()
        let qwen = offCatalogue(HostedModel.verified.filter { $0.displayName == "Qwen3-Coder-Next" })
        let stale = conn(.openrouter, checked: "2026-10-31")
        let pick = HostedRoutePicker.best(qwen, in: [stale], now: now)!
        XCTAssertEqual(pick.provider, .openrouter)
        XCTAssertFalse(HostedRoutePicker.isLaunchable(pick, in: [stale], now: now))
        XCTAssertEqual(HostedRoutePicker.blockReason(pick, in: [stale], now: now),
                       "Verify this model's prices today before starting paid work.")
        XCTAssertNotNil(HostedRoutePicker.blockReason(pick, in: [], now: now)?.range(of: "No saved"))
    }

    func test_routePicker_freshConnectionStartsEveryVerifiedOpenWeightModel() {
        let now = Date(), today = HostedConnection.today(now)
        let conns = [conn(.openrouter, checked: today), conn(.together, checked: today), conn(.fireworks, checked: today)]
        for name in Set(HostedModel.verified.map(\.displayName)) {
            let routes = HostedModel.verified.filter { $0.displayName == name }
            let pick = HostedRoutePicker.best(routes, in: conns, now: now)
            XCTAssertNotNil(pick, name)
            XCTAssertNil(HostedRoutePicker.blockReason(pick!, in: conns, now: now), name)
        }
    }
}

/// ONR-19 round 2 field test: another session's commit on the shared branch started a review.
final class ONR19OwnCommitTests: XCTestCase {
    func test_ownCommits_keepsOnlyThisSessionsKeys() {
        let log = ["9b5ef238 ONR-20 · [onr-hermes-poc] Shell cards for coding sessions",
                   "ae162f68 ONR-19 · [lab-oneroof-bugs] Review loop fixes",
                   "1234abcd LAB-3127 · [lab-oneroof-bugs] tagged by workstream only"]
        let keys = ReviewDiff.commitKeys(ticket: "ONR-19", workstream: "LAB-ONEROOF-BUGS")
        XCTAssertEqual(keys, ["ONR-19", "[lab-oneroof-bugs]"])
        XCTAssertEqual(ReviewDiff.ownCommits(log, keys: keys), Array(log.dropFirst()))
        XCTAssertEqual(ReviewDiff.ownCommits(log, keys: []), [], "no keys: no commit can be attributed")
    }

    func test_otherSessionsCommitIsNotADeliverable() {
        let keys = ReviewDiff.commitKeys(ticket: "ONR-19", workstream: nil)
        let baseline = ReviewDiff.fingerprint(head: "", trackedPatch: "", untracked: ["h .claude/x"])
        let afterHermes = ReviewDiff.fingerprint(
            head: ReviewDiff.ownCommits(["9b5ef238 ONR-20 · [onr-hermes-poc] Shell cards"], keys: keys).joined(separator: "\n"),
            trackedPatch: "", untracked: ["h .claude/x"])
        XCTAssertFalse(ReviewDiff.isNewDeliverable(current: afterHermes, baseline: baseline, lastReviewed: nil))
        let afterMine = ReviewDiff.fingerprint(
            head: ReviewDiff.ownCommits(["ae162f68 ONR-19 · fix"], keys: keys).joined(separator: "\n"),
            trackedPatch: "", untracked: ["h .claude/x"])
        XCTAssertTrue(ReviewDiff.isNewDeliverable(current: afterMine, baseline: baseline, lastReviewed: nil))
    }
}

import XCTest
@testable import OneRoofCore

/// ONR-85 · one Crew setup per session: companions with roles from config, rounds per change, the subagent policy;
/// sessions saved before convert without changing what they do.
final class CrewTests: XCTestCase {
    private var shipped: String {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Resources/agent-routing/companions.json")
            .standardized.path
    }

    func test_ONR85_rolesComeFromConfigWithTheReviewerAlwaysThere() throws {
        let roles = CompanionRoles.load(path: shipped)
        XCTAssertEqual(roles.map(\.id), ["reviewer", "verifier", "test-writer", "security", "plan-reviewer",
                                         "qa-tester", "docs", "performance", "ux", "wrap-up"])
        XCTAssertTrue(roles.allSatisfy { !($0.about ?? "").isEmpty }, "every role card says what it checks")
        XCTAssertEqual(CompanionRoles.role("wrap-up", in: roles).trigger, .end)
        XCTAssertTrue(roles.allSatisfy { !$0.title.isEmpty && !$0.instructions.isEmpty })
        XCTAssertEqual(CompanionRoles.role("plan-reviewer", in: roles).trigger, .plan)
        XCTAssertFalse(CompanionTrigger.plan.isRunNow, "plan and end are recorded, not run yet")
        // A file without the reviewer, or no file: the reviewer is still there.
        XCTAssertEqual(CompanionRoles.load(path: nil).map(\.id), ["reviewer"])
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("roles-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let mine = dir.appendingPathComponent("companions.json")
        try Data(#"{"roles":[{"id":"docs","title":"Docs checker","instructions":"Check the docs match.","trigger":"eachChange"}]}"#.utf8).write(to: mine)
        XCTAssertEqual(CompanionRoles.load(path: mine.path).map(\.id), ["reviewer", "docs"], "a new role needs no code")
    }

    func test_ONR85_sessionsSavedBeforeConvertUnchanged() throws {
        let json = #"{"autoRouted":false,"maxSubagents":3,"allowMeteredSubagents":false,"delegationRoster":[{"id":"sub-codex","agent":"codex","label":"Codex","roleHint":"x","meteredAPI":false}],"adversarialReviewEnabled":true,"reviewerAgent":"codex","maxReviewRounds":2,"reviewPhase":"fixing","currentRound":1,"rounds":[],"dualReview":true,"secondReviewerAgent":"agy"}"#
        let o = try JSONDecoder().decode(SessionOrchestration.self, from: Data(json.utf8))
        XCTAssertNil(o.crew)
        let c = o.crewSetup
        XCTAssertEqual(c.companions.map(\.agent), [.codex, .agy])
        XCTAssertEqual(c.companions.map(\.role), ["reviewer", "reviewer"])
        XCTAssertEqual(c.roundsPerChange, 2)
        XCTAssertEqual(c.subagents.cap, 3); XCTAssertEqual(c.subagents.mode, .off, "the old count was advice: nothing is enforced yet")
        XCTAssertEqual(c.subagents.allowed, [.codex])
        // Review off: no companions.
        var off = o; off.adversarialReviewEnabled = false
        XCTAssertTrue(off.crewSetup.companions.isEmpty)
    }

    func test_ONR85_eachChangeCompanionsOnePerAgentAndRoleShapesThePrompt() {
        let roles = CompanionRoles.load(path: shipped)
        let crew = CrewSetup(companions: [
            Companion(role: "reviewer", agent: .codex), Companion(role: "verifier", agent: .kimi),
            Companion(role: "security", agent: .codex), Companion(role: "plan-reviewer", agent: .agy)])
        XCTAssertEqual(crew.eachChange(roles: roles).map(\.agent), [.codex, .kimi], "one per agent; the plan reviewer is not per change")
        XCTAssertEqual(crew.summary(roles: roles), "Reviewer · Codex + Verifier · Kimi + Security reviewer · Codex + Plan reviewer · Antigravity")
        let verifier = CompanionRoles.role("verifier", in: roles)
        let p = OrchestrationPlanner.reviewerPrompt(coderName: "S", coderAgent: .claude, repoPath: "/r", objective: "o", doneWhen: "",
                                                    round: 1, maxRounds: 3, verdictPath: "/v.md", diffSummary: "", role: verifier)
        XCTAssertTrue(p.hasPrefix("VERIFIER — ROUND 1 OF 3 (READ-ONLY)"), String(p.prefix(60)))
        XCTAssertTrue(p.contains("You are the verifier."))
        XCTAssertTrue(p.contains("VERDICT: PASS"), "every role writes the same verdict format")
        let reviewer = OrchestrationPlanner.reviewerPrompt(coderName: "S", coderAgent: .claude, repoPath: "/r", objective: "o", doneWhen: "",
                                                           round: 1, maxRounds: 3, verdictPath: "/v.md", diffSummary: "")
        XCTAssertTrue(reviewer.hasPrefix("ADVERSARIAL REVIEW — ROUND 1 OF 3"), "the default reviewer reads as before")
    }

    func test_ONR85_crewRoundTripsAndClampsRounds() throws {
        var o = SessionOrchestration(adversarialReviewEnabled: true, reviewerAgent: .codex)
        o.crew = CrewSetup(companions: [Companion(id: "c1", role: "verifier", agent: .kimi, model: "k2")], roundsPerChange: 9,
                           subagents: SubagentPolicy(mode: .managed, cap: 2, allowed: [.codex, .claude]))
        let back = try JSONDecoder().decode(SessionOrchestration.self, from: JSONEncoder().encode(o))
        XCTAssertEqual(back.crew, o.crew)
        XCTAssertEqual(back.crew?.roundsPerChange, 5, "1–5")
        XCTAssertEqual(back.crewSetup.subagents.mode, .managed)
    }

    func test_R5_aSavedCrewDrivesTheRoundLimitAndPlanOnlyChecksNothingPerChange() {
        var o = SessionOrchestration(adversarialReviewEnabled: true, reviewerAgent: .codex, maxReviewRounds: 3)
        o.crew = CrewSetup(companions: [Companion(role: "verifier", agent: .kimi, model: "kimi-k3")], roundsPerChange: 1)
        XCTAssertEqual(o.maxReviewRounds, 1, "the Crew's rounds per change is the limit")
        o.beginRound(); o.reviewPhase = o.phaseAfter(.findings)
        XCTAssertEqual(o.reviewPhase, .needsDecision, "one round with findings goes to the owner")
        let roles = CompanionRoles.load(path: shipped)
        XCTAssertTrue(CrewSetup(companions: [Companion(role: "plan-reviewer", agent: .agy)]).eachChange(roles: roles).isEmpty,
                      "a plan-only Crew has nobody per change, so no round starts")
        XCTAssertTrue(CrewSetup(companions: []).eachChange(roles: roles).isEmpty)
    }

    func test_R6_2_aDecodedCrewLimitWinsOverTheLegacyOne() throws {
        // A record as saved: legacy limit 3, Crew 1 (decoding never runs didSet).
        var o = SessionOrchestration(adversarialReviewEnabled: true, reviewerAgent: .codex, maxReviewRounds: 3)
        var data = try JSONSerialization.jsonObject(with: JSONEncoder().encode(o)) as! [String: Any]
        data["maxReviewRounds"] = 3
        data["crew"] = ["companions": [["id": "c", "role": "reviewer", "agent": "codex"]], "roundsPerChange": 1,
                        "subagents": ["mode": "off", "cap": 0, "allowed": [], "auto": false]]
        o = try JSONDecoder().decode(SessionOrchestration.self, from: JSONSerialization.data(withJSONObject: data))
        XCTAssertEqual(o.maxReviewRounds, 3, "the stored field as decoded")
        XCTAssertEqual(o.roundLimit, 1, "the effective limit is the Crew's")
        o.beginRound(); o.reviewPhase = o.phaseAfter(.findings)
        XCTAssertEqual(o.reviewPhase, .needsDecision, "first findings come to the owner")
        XCTAssertTrue(o.statusLine.contains("/1"), o.statusLine)
        // No Crew: the legacy limit stays.
        XCTAssertEqual(SessionOrchestration(adversarialReviewEnabled: true, maxReviewRounds: 3).roundLimit, 3)
        // A decoded Crew out of range is clamped.
        data["crew"] = ["companions": [], "roundsPerChange": 9, "subagents": ["mode": "off", "cap": 0, "allowed": [], "auto": false]]
        XCTAssertEqual(try JSONDecoder().decode(SessionOrchestration.self, from: JSONSerialization.data(withJSONObject: data)).roundLimit, 5)
    }

    func test_R6_3_aModelChangeStartsAFreshReviewerAnUnchangedOneIsReused() {
        func decide(running: String?, wanted: String?) -> ReviewSessionDecision {
            ReviewSessionPolicy.decide(.init(reviewerSessionId: "r1", reviewerAlive: true, reviewerAgent: .codex, wantedAgent: .codex,
                                             roundsWithReviewer: 1, reviewerModel: running, wantedModel: wanted))
        }
        XCTAssertEqual(decide(running: "gpt-a", wanted: "gpt-b"), .newSession(.differentModel))
        XCTAssertEqual(decide(running: "gpt-b", wanted: "gpt-b"), .reuse(sessionId: "r1"))
        XCTAssertEqual(decide(running: "gpt-a", wanted: nil), .reuse(sessionId: "r1"), "no model asked: the live reviewer stays")
    }

    func test_R6_ONR131_terminalsOperatorsAndGooseAreNeverCompanionsOpenCodeIs() {
        let roles = CompanionRoles.load(path: shipped)
        let crew = CrewSetup(companions: [Companion(role: "reviewer", agent: .shell), Companion(role: "reviewer", agent: .opencode),
                                          Companion(role: "reviewer", agent: .hermes), Companion(role: "reviewer", agent: .goose),
                                          Companion(role: "reviewer", agent: .codex)])
        XCTAssertEqual(crew.eachChange(roles: roles).map(\.agent), [.opencode, .codex],
                       "ONR-131: an open-weight model on OpenCode checks each change; Hermes (an Operator), Goose and a terminal never do")
    }

    func test_ONR87_crewTabSummaryShowsLeadCountersAndEachCompanion() {
        let roles = CompanionRoles.load(path: shipped)
        var o = SessionOrchestration(adversarialReviewEnabled: true, reviewerAgent: .codex)
        o.crew = CrewSetup(companions: [Companion(role: "reviewer", agent: .codex), Companion(role: "verifier", agent: .kimi),
                                        Companion(role: "plan-reviewer", agent: .agy)],
                           roundsPerChange: 2, subagents: SubagentPolicy(mode: .managed, cap: 3, allowed: [.codex]))
        var s = CrewSummary.of(o, roles: roles, delegated: 1)
        XCTAssertEqual(s.subagents, "Subagents 1 of 3 (manual)")
        XCTAssertNil(s.rounds, "before the first round")
        XCTAssertEqual(s.companions.map(\.title), ["Reviewer", "Verifier", "Plan reviewer"])
        XCTAssertEqual(s.companions[2].now, "not run yet (on the plan)")
        XCTAssertEqual(s.companions[0].now, "waiting for the next change")
        o.beginRound(); o.reviewPhase = .reviewing
        o.rounds = [ReviewRoundRecord(round: 1, reviewerAgent: .codex, verdict: .pending, reviewers: [
            ReviewerVerdict(agent: .codex, sessionId: "a", verdictPath: "", verdict: .findings),
            ReviewerVerdict(agent: .kimi, sessionId: "b", verdictPath: "", verdict: .pending)])]
        s = CrewSummary.of(o, roles: roles, delegated: 1)
        XCTAssertEqual(s.rounds, "Change 1 · round 1 of 2")
        XCTAssertEqual(s.companions[0].verdict, "FINDINGS")
        XCTAssertEqual(s.companions[1].now, "checking change 1")
        o.crew?.subagents.mode = .off
        XCTAssertEqual(CrewSummary.of(o, roles: roles, delegated: 0).subagents, "Subagents: the model's own (unlimited)")
    }

    func test_ONR87_thePillSaysCompanionsForACrew() {
        var o = SessionOrchestration(adversarialReviewEnabled: true, reviewerAgent: .codex)
        XCTAssertEqual(ReviewHold.pillLabel(reviewers: ["a", "b"], in: o, open: true), "2 reviewers", "sessions saved before keep their word")
        o.crew = CrewSetup(companions: [Companion(role: "reviewer", agent: .codex)])
        XCTAssertEqual(ReviewHold.pillLabel(reviewers: ["a"], in: o, open: true), "1 companion")
    }

    func test_R7_aRoleThatDidNotRunNeverShowsAVerdict() {
        let roles = CompanionRoles.load(path: shipped)
        var o = SessionOrchestration(adversarialReviewEnabled: true, reviewerAgent: .codex)
        o.crew = CrewSetup(companions: [Companion(id: "r", role: "reviewer", agent: .codex), Companion(id: "s", role: "security", agent: .codex),
                                        Companion(id: "p", role: "plan-reviewer", agent: .codex)])
        o.beginRound(); o.reviewPhase = .passed
        o.rounds = [ReviewRoundRecord(round: 1, reviewerAgent: .codex, verdict: .pass, reviewers: [
            ReviewerVerdict(agent: .codex, sessionId: "a", verdictPath: "", verdict: .pass)])]
        let s = CrewSummary.of(o, roles: roles, delegated: 0)
        XCTAssertEqual(s.companions[0].verdict, "PASSED")
        XCTAssertNil(s.companions[1].verdict, "the security role never ran: no borrowed PASS")
        XCTAssertTrue(s.companions[1].now.contains("already checks each change"))
        XCTAssertNil(s.companions[2].verdict, "the plan reviewer never ran")
        XCTAssertEqual(CrewSetup(companions: [Companion(role: "reviewer", agent: .codex)]).active(lead: .codex, enabled: { _ in true }, roles: roles).count, 0,
                       "a companion on the lead's own agent never checks")
        XCTAssertEqual(CrewSetup(companions: [Companion(role: "reviewer", agent: .kimi)]).active(lead: .codex, enabled: { $0 != .kimi }, roles: roles).count, 0,
                       "a switched-off agent never checks (and the loop stops polling)")
    }
}

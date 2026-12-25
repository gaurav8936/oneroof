import XCTest
@testable import OneRoofCore

/// Review R11 · presets, worked out once for the line and the saved crew; a helper's slot after a failed start.
final class CrewPresetPlanTests: XCTestCase {
    private let roles = [CompanionRole.reviewer, CompanionRole(id: "verifier", title: "Verifier", instructions: "v", trigger: .eachChange)]

    func testTheVerifierIsNeverTheSecondReviewer() {
        // Claude leads, Codex reviews, two reviewers on, only Kimi also switched on: Kimi is the second reviewer, so
        // there is no verifier (never "Kimi" twice).
        let c = CrewPresetPlan.companions(verified: true, lead: .claude, reviewer: .codex, reviewerModel: nil,
                                          twoReviewers: true, enabled: [.claude, .codex, .kimi])
        XCTAssertEqual(Set(c.map(\.agent)).count, c.count, "one companion per agent")
        XCTAssertFalse(c.contains { $0.role == "verifier" && c.contains(where: { $0.role == "reviewer" && $0.agent == .kimi }) && $0.agent == .kimi })
        XCTAssertEqual(CrewPresetPlan.line(c, roles: roles).components(separatedBy: "Kimi").count - 1, c.contains { $0.agent == .kimi } ? 1 : 0)
    }

    func testFourAgentsGiveTwoReviewersAndADistinctVerifier() {
        let c = CrewPresetPlan.companions(verified: true, lead: .claude, reviewer: .codex, reviewerModel: nil,
                                          twoReviewers: true, enabled: [.claude, .codex, .kimi, .agy])
        XCTAssertEqual(c.filter { $0.role == "reviewer" }.count, 2)
        let v = try? XCTUnwrap(c.first { $0.role == "verifier" })
        XCTAssertNotNil(v)
        XCTAssertFalse([AgentKind.claude, .codex].contains(v!.agent))
        XCTAssertEqual(Set(c.map(\.agent)).count, c.count)
        XCTAssertTrue(CrewPresetPlan.line(c, roles: roles).contains("Verifier · \(v!.agent.displayName)"))
    }

    func testThreeAgentsWithOneReviewerGiveAVerifier() {
        let c = CrewPresetPlan.companions(verified: true, lead: .claude, reviewer: .codex, reviewerModel: nil,
                                          twoReviewers: false, enabled: [.claude, .codex, .kimi])
        XCTAssertEqual(c.map(\.agent), [.codex, .kimi])
        XCTAssertEqual(CrewPresetPlan.line(c, roles: roles), "Reviewer · Codex · Verifier · Kimi")
    }

    func testChangingTheLeadMovesTheVerifierOffIt() {
        let enabled: [AgentKind] = [.claude, .codex, .kimi, .agy]
        let before = CrewPresetPlan.companions(verified: true, lead: .claude, reviewer: .codex, reviewerModel: nil, twoReviewers: false, enabled: enabled)
        XCTAssertEqual(before.last?.agent, .kimi)
        let after = CrewPresetPlan.companions(verified: true, lead: .kimi, reviewer: .codex, reviewerModel: nil, twoReviewers: false, enabled: enabled)
        XCTAssertFalse(after.contains { $0.agent == .kimi }, "nothing on the new lead's agent")
        XCTAssertNotNil(after.first { $0.role == "verifier" }, "the verifier moved, not dropped")
    }

    func testNoCompanionOnTheLead() {
        let c = CrewPresetPlan.companions(verified: false, lead: .codex, reviewer: .codex, reviewerModel: nil, twoReviewers: false, enabled: [.codex])
        XCTAssertTrue(c.isEmpty)
        XCTAssertEqual(CrewPresetPlan.line(c, roles: roles), "nobody checks the work")
    }

    func testTeamNeverSavesAnEmptyHelperList() {
        XCTAssertEqual(CrewPresetPlan.teamHelpers(allowed: [.claude, .codex], enabled: [.agy, .gemini]), [.agy, .gemini])
        XCTAssertEqual(CrewPresetPlan.teamHelpers(allowed: [.codex], enabled: [.codex, .kimi]), [.codex])
        XCTAssertEqual(CrewPresetPlan.teamHelpers(allowed: [], enabled: [.kimi]), [.kimi])
    }

    // MARK: delegation slot after a failed start

    func testASlotIsKeptUnlessTheHelperCertainlyNeverStarted() {
        let id = "roof-x-delegate-codex-1"
        // The reply was lost but it is listed: started.
        XCTAssertEqual(Delegation.afterFailedStart(id: id, preSpawn: false, listed: [id], socketExists: true), .started)
        // Lost reply, then the daemon went away (list fails): not known, the slot stays.
        XCTAssertEqual(Delegation.afterFailedStart(id: id, preSpawn: false, listed: nil, socketExists: false), .unknown)
        // Spawned, not answering yet (its socket is there, the list leaves it out): not known.
        XCTAssertEqual(Delegation.afterFailedStart(id: id, preSpawn: false, listed: [], socketExists: true), .unknown)
        // Listed without it and no socket: never started.
        XCTAssertEqual(Delegation.afterFailedStart(id: id, preSpawn: false, listed: [], socketExists: false), .neverStarted)
        // Refused before any spawn (daemon not running, bad id): never started, even if the list fails too.
        XCTAssertEqual(Delegation.afterFailedStart(id: id, preSpawn: true, listed: nil, socketExists: false), .neverStarted)
    }

    func testAKeptSlotStillCountsAfterARestart() throws {
        let dir = NSTemporaryDirectory() + "deleg-\(UUID().uuidString)"
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let policy = SubagentPolicy(mode: .managed, cap: 1, allowed: [.codex])
        let first = try DelegationLedger(dir: dir).reserve(lead: "L", agent: .codex, policy: policy, runtime: { "r\($0)" })
        guard case .success = first else { return XCTFail("the first helper gets the slot") }
        // Not confirmed, not released (outcome unknown); a new ledger (a restart) still refuses a second one.
        let second = try DelegationLedger(dir: dir).reserve(lead: "L", agent: .codex, policy: policy, runtime: { "r\($0)" })
        guard case .failure = second else { return XCTFail("the cap holds across a restart") }
    }
}

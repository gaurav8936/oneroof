import XCTest
@testable import OneRoofCore

/// LAB-3139 · Unit tests for Auto-Routing, Multi-Model Delegation Roster (billing guard), and Closed-Loop Adversarial Review.
final class SessionOrchestrationTests: XCTestCase {

    func test_sessionDecode_withoutOrchestration_isNil_andRoundTrips() throws {
        var s = Session(name: "Test task", agent: .claude, repoPath: "/tmp/repo")
        let oldData = try JSONEncoder().encode(s)
        var obj = try JSONSerialization.jsonObject(with: oldData) as! [String: Any]
        obj.removeValue(forKey: "orchestration")
        let decodedOld = try JSONDecoder().decode(Session.self, from: JSONSerialization.data(withJSONObject: obj))
        XCTAssertNil(decodedOld.orchestration)

        s.orchestration = SessionOrchestration(
            autoRouted: true,
            routingReason: "code → Claude on Claude1",
            maxSubagents: 3,
            allowMeteredSubagents: false,
            adversarialReviewEnabled: true,
            reviewerAgent: .codex,
            maxReviewRounds: 3,
            initialCommit: "abc1234"
        )
        let roundTripped = try JSONDecoder().decode(Session.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(roundTripped.orchestration?.autoRouted, true)
        XCTAssertEqual(roundTripped.orchestration?.reviewerAgent, .codex)
        XCTAssertEqual(roundTripped.orchestration?.reviewPhase, .awaitingDeliverable)
        XCTAssertEqual(roundTripped.orchestration?.initialCommit, "abc1234")
    }

    func test_pickAdversarialReviewer_alwaysDifferentVendorFamily_andRespectsGeminiOff() {
        let settings = AppSettings() // enableGeminiCLI == false
        for coder in [AgentKind.claude, .codex, .agy, .kimi] {
            let pick = OrchestrationPlanner.pickAdversarialReviewer(
                coder: coder,
                policy: .builtIn,
                usage: [],
                settings: settings,
                claudeSeats: ["Claude1"]
            )
            XCTAssertNotEqual(pick.agent.vendorFamily, coder.vendorFamily,
                              "reviewer \(pick.agent) must not share vendor family with coder \(coder)")
            XCTAssertNotEqual(pick.agent, .gemini, "Gemini CLI is off by default")
        }
    }

    func test_delegationRoster_billingGuardBlocksMeteredAPIByDefault() {
        var settings = AppSettings()
        settings.hostedConnections = [
            HostedConnection(name: "OR", provider: .openrouter, model: "z-ai/glm-5.3-flash", keyFile: "/tmp/key")
        ]

        // Default billing guard (allowMeteredAPI: false): subscriptions ONLY, even when cap=5
        let subOnly = OrchestrationPlanner.buildDelegationRoster(
            lead: .claude,
            maxSubagents: 5,
            allowMeteredAPI: false,
            settings: settings,
            usage: []
        )
        XCTAssertFalse(subOnly.isEmpty)
        XCTAssertTrue(subOnly.allSatisfy { !$0.meteredAPI }, "billing guard must exclude metered API models when opted out")
        XCTAssertFalse(subOnly.contains { $0.agent == .gemini }, "Gemini must stay out when disabled")

        // Opted in (allowMeteredAPI: true): fills remaining slots with lowest-cost verified open-weight model
        let withAPI = OrchestrationPlanner.buildDelegationRoster(
            lead: .claude,
            maxSubagents: 5,
            allowMeteredAPI: true,
            settings: settings,
            usage: []
        )
        XCTAssertEqual(withAPI.count, 5)
        // ONR-79: the catalogue grew (Fireworks lab models); the rule is "the lowest-cost verified model", not a name.
        let cheapest = HostedModel.verified.min { $0.inputPerMillion < $1.inputPerMillion }!.inputPerMillion
        let cheapestNames = Set(HostedModel.verified.filter { $0.inputPerMillion == cheapest }.map(\.displayName))
        XCTAssertTrue(withAPI.contains { s in s.meteredAPI && cheapestNames.contains { s.label.contains($0) } }, "\(withAPI.map(\.label))")
    }

    func test_parseVerdict_handlesPassFindingsMarkdownAndEmpty() {
        let pass = OrchestrationPlanner.parseVerdict("""
        **VERDICT:** PASS
        SUMMARY: All invariants and tests verified cleanly.
        - Checked SessionOrchestration.swift
        """)
        XCTAssertEqual(pass.kind, .pass)
        XCTAssertEqual(pass.summary, "All invariants and tests verified cleanly.")

        let findings = OrchestrationPlanner.parseVerdict("""
        VERDICT: FINDINGS
        SUMMARY: Missing nil check on verdictPath reload.
        1. AppModel+ReviewOrchestrator.swift:120 — handle deleted file cleanly.
        """)
        XCTAssertEqual(findings.kind, .findings)
        XCTAssertTrue(findings.summary.contains("Missing nil check"))

        let empty = OrchestrationPlanner.parseVerdict("   \n ")
        XCTAssertEqual(empty.kind, .error)
    }

    func test_promptBlocks_includeBillingGuardAndNoAutoPush() {
        let settings = AppSettings()
        let roster = OrchestrationPlanner.buildDelegationRoster(
            lead: .claude, maxSubagents: 3, allowMeteredAPI: false, settings: settings, usage: []
        )
        let orch = SessionOrchestration(
            autoRouted: true, maxSubagents: 3, allowMeteredSubagents: false,
            delegationRoster: roster, adversarialReviewEnabled: true, reviewerAgent: .codex, maxReviewRounds: 3
        )
        let block = OrchestrationPlanner.delegationPromptBlock(for: orch)
        XCTAssertTrue(block.contains("Subscription seats ONLY"))
        XCTAssertTrue(block.contains("up to 3 rounds"))
        XCTAssertTrue(block.contains("Never push or merge"))

        let fix = OrchestrationPlanner.coderFixPrompt(round: 1, maxRounds: 3, reviewerAgent: .codex, verdictBody: "VERDICT: FINDINGS\n1. bug")
        XCTAssertTrue(fix.contains("Round 1/3"))
        XCTAssertTrue(fix.contains("Round 2/3"))
        XCTAssertTrue(fix.contains("Do not push or merge"))
    }
}

import XCTest
@testable import OneRoofCore

/// ONR-86 · managed delegation: one door (`roof session delegate`), allowed agents, an enforced cap, the lead's own
/// subagent tool off where its CLI allows.
final class DelegationTests: XCTestCase {
    private let managed = SubagentPolicy(mode: .managed, cap: 2, allowed: [.codex, .kimi, .claude])

    func test_ONR86_theDoorRefusesWhatThePolicyDoesNotAllow() {
        XCTAssertNil(Delegation.refusal(policy: managed, agent: .codex, started: 0))
        XCTAssertNil(Delegation.refusal(policy: managed, agent: .claude, started: 1), "Claude models are helpers too")
        XCTAssertTrue(Delegation.refusal(policy: managed, agent: .codex, started: 2)?.contains("at most 2 helpers") == true, "the cap holds")
        XCTAssertTrue(Delegation.refusal(policy: managed, agent: .gemini, started: 0)?.contains("not one of this session's allowed") == true)
        XCTAssertTrue(Delegation.refusal(policy: SubagentPolicy(mode: .off, cap: 5), agent: .codex, started: 0)?.contains("not managed") == true)
        XCTAssertNotNil(Delegation.refusal(policy: nil, agent: .codex, started: 0))
        XCTAssertNotNil(Delegation.refusal(policy: SubagentPolicy(mode: .managed, cap: 3), agent: .shell, started: 0))
        XCTAssertNil(Delegation.refusal(policy: SubagentPolicy(mode: .managed, cap: 3), agent: .agy, started: 0), "empty allowed list: any coding agent")
    }

    func test_ONR86_eachAgentRunsHeadlessOnTheTask() {
        XCTAssertEqual(Delegation.command(agent: .claude, model: "haiku", task: "t"), ["claude", "-p", "t", "--permission-mode", "acceptEdits", "--model", "haiku"])
        XCTAssertEqual(Delegation.command(agent: .codex, model: nil, task: "t"), ["codex", "exec", "--sandbox", "workspace-write", "t"])
        XCTAssertEqual(Delegation.command(agent: .kimi, model: "k3", task: "t"), ["kimi", "--yolo", "-m", "k3", "-p", "t"])
        XCTAssertEqual(Delegation.command(agent: .gemini, model: nil, task: "t"), ["gemini", "--approval-mode", "auto_edit", "-p", "t"])
        XCTAssertEqual(Delegation.command(agent: .agy, model: nil, task: "t"), ["agy", "--mode", "accept-edits", "-p", "t"])
        XCTAssertNil(Delegation.command(agent: .shell, model: nil, task: "t"))
    }

    func test_ONR86_managedSwitchesClaudesOwnSubagentToolOffAndTellsTheLead() {
        var s = Session(name: "lead", agent: .claude, repoPath: "/p", lifecycle: .idle)
        var o = SessionOrchestration()
        o.crew = CrewSetup(companions: [], subagents: managed)
        s.orchestration = o
        XCTAssertTrue(s.launchArgs.suffix(3) == ["--disallowedTools", "Task", "Agent"], "\(s.launchArgs)")
        o.crew?.subagents.mode = .off; s.orchestration = o
        XCTAssertFalse(s.launchArgs.contains("--disallowedTools"), "Off: the agent keeps its own helpers")
        var k = Session(name: "lead", agent: .kimi, repoPath: "/p", lifecycle: .idle)
        o.crew?.subagents.mode = .managed; k.orchestration = o
        XCTAssertFalse(k.launchArgs.contains("--disallowedTools"), "no off switch in Kimi's CLI: the brief says so instead")
        let brief = OrchestrationPlanner.delegationPromptBlock(for: o)
        XCTAssertTrue(brief.contains("roof session delegate --agent"))
        XCTAssertTrue(brief.contains("at most 2 helpers"))
    }

    func test_ONR86_theCallerIsFoundByItsRuntimeId() {
        let s = Session(name: "lead", agent: .claude, repoPath: "/p", lifecycle: .idle)
        XCTAssertEqual(Delegation.session(runtime: Session.runtimeName(for: s.id), in: [s])?.id, s.id)
        XCTAssertNil(Delegation.session(runtime: "roof-nobody", in: [s]))
        XCTAssertEqual(Delegation.label(agent: .codex, n: 2), "delegate-codex-2")
        XCTAssertTrue(Delegation.isDelegated(label: "delegate-codex-2")); XCTAssertFalse(Delegation.isDelegated(label: "dev"))
    }
}

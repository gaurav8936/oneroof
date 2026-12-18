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
        XCTAssertTrue(Delegation.refusal(policy: SubagentPolicy(mode: .off, cap: 5), agent: .codex, started: 0)?.contains("Subagents: Model") == true)
        XCTAssertNotNil(Delegation.refusal(policy: nil, agent: .codex, started: 0))
        XCTAssertNotNil(Delegation.refusal(policy: SubagentPolicy(mode: .managed, cap: 3), agent: .shell, started: 0))
        XCTAssertNotNil(Delegation.refusal(policy: SubagentPolicy(mode: .managed, cap: 3), agent: .agy, started: 0),
                        "review R7: an empty allowed list allows nobody")
    }

    func test_ONR86_eachAgentRunsHeadlessOnTheTask() {
        XCTAssertEqual(Delegation.command(agent: .claude, model: "haiku", task: "t"), ["claude", "-p", "t", "--permission-mode", "auto", "--model", "haiku"])
        XCTAssertEqual(Delegation.command(agent: .codex, model: nil, task: "t"), ["codex", "exec", "--sandbox", "workspace-write", "t"])
        XCTAssertEqual(Delegation.command(agent: .kimi, model: "k3", task: "t"), ["kimi", "--yolo", "-m", "k3", "-p", "t"])
        XCTAssertEqual(Delegation.command(agent: .gemini, model: nil, task: "t"), ["gemini", "--approval-mode", "auto_edit", "-p", "t"])
        XCTAssertEqual(Delegation.command(agent: .agy, model: nil, task: "t"), ["agy", "--mode", "auto", "-p", "t"])   // ONR-146
        XCTAssertFalse((Delegation.command(agent: .claude, model: nil, task: "t") ?? []).contains("acceptEdits"), "ONR-146: a helper must be able to run tests")
        XCTAssertNil(Delegation.command(agent: .shell, model: nil, task: "t"))
    }

    func test_ONR86_managedSwitchesClaudesOwnSubagentToolOffAndTellsTheLead() {
        var s = Session(name: "lead", agent: .claude, repoPath: "/p", lifecycle: .idle)
        var o = SessionOrchestration()
        o.crew = CrewSetup(companions: [], subagents: managed)
        s.orchestration = o
        XCTAssertTrue(s.launchArgs.suffix(3) == ["--disallowedTools", "Task", "Agent"], "\(s.launchArgs)")
        // Review R7: the owner's own --disallowedTools list gets Task and Agent added, never a second, broken flag.
        s.agentArgs = ["--disallowedTools", "WebFetch", "--verbose"]
        let args = s.launchArgs
        XCTAssertEqual(args.filter { $0 == "--disallowedTools" }.count, 1, "\(args)")
        let i = args.firstIndex(of: "--disallowedTools")!
        XCTAssertEqual(Array(args[(i + 1)...(i + 3)]), ["WebFetch", "Task", "Agent"])
        XCTAssertTrue(args.contains("--verbose"))
        s.agentArgs = []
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

    // MARK: One Roof review R7

    private func ledger() -> DelegationLedger {
        DelegationLedger(dir: FileManager.default.temporaryDirectory.appendingPathComponent("deleg-" + UUID().uuidString).path)
    }

    func test_R7_theCapIsForLifeAndRaceFree() throws {
        let l = ledger(); defer { try? FileManager.default.removeItem(atPath: l.dir) }
        let one = SubagentPolicy(mode: .managed, cap: 1, allowed: [.codex, .kimi])
        // Two requests at the same moment for different allowed agents: exactly one gets the slot.
        let group = DispatchGroup(); let lock = NSLock(); var won = 0
        for a in [AgentKind.codex, .kimi] {
            group.enter()
            DispatchQueue.global().async {
                if case .success? = try? l.reserve(lead: "lead-1", agent: a, policy: one) { lock.lock(); won += 1; lock.unlock() }
                group.leave()
            }
        }
        group.wait()
        XCTAssertEqual(won, 1)
        let n = try XCTUnwrap(l.entries(lead: "lead-1").first?.n)
        try l.confirm(lead: "lead-1", n: n, runtime: "roof-x-delegate-codex-1")
        // The helper closing frees nothing; a fresh ledger object (a restart) still sees the count.
        if case .success = try DelegationLedger(dir: l.dir).reserve(lead: "lead-1", agent: .codex, policy: one) { XCTFail("cap 1 reached for life") }
        // A start that failed gives its slot back.
        let two = SubagentPolicy(mode: .managed, cap: 2, allowed: [.codex])
        guard case .success(let m) = try l.reserve(lead: "lead-1", agent: .codex, policy: two) else { return XCTFail() }
        try l.release(lead: "lead-1", n: m)
        XCTAssertEqual(l.entries(lead: "lead-1").count, 1)
        try l.release(lead: "lead-1", n: n)
        XCTAssertEqual(l.entries(lead: "lead-1").count, 1, "a confirmed helper is never released")
    }

    func test_R7_agentSpecAndFolderRules() {
        XCTAssertNil(Delegation.parseAgent("")); XCTAssertNil(Delegation.parseAgent(":")); XCTAssertNil(Delegation.parseAgent(":codex"))
        XCTAssertNil(Delegation.parseAgent("codex:")); XCTAssertNil(Delegation.parseAgent("codxe"))
        XCTAssertEqual(Delegation.parseAgent("codex")?.agent, .codex)
        XCTAssertEqual(Delegation.parseAgent("claude:haiku")?.model, "haiku")
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("r7-" + UUID().uuidString)
        let ws = base.appendingPathComponent("p"), sib = base.appendingPathComponent("projects-other")
        try? FileManager.default.createDirectory(at: ws.appendingPathComponent("repo"), withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: sib, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        XCTAssertTrue(Delegation.allowedFolder(ws.appendingPathComponent("repo").path, workspace: ws.path))
        XCTAssertTrue(Delegation.allowedFolder(ws.path, workspace: ws.path))
        XCTAssertFalse(Delegation.allowedFolder(sib.path, workspace: ws.path), "a sibling whose name starts the same")
        XCTAssertFalse(Delegation.allowedFolder("/tmp", workspace: ws.path))
    }

    // MARK: One Roof review R8

    func test_R8_foldersAreResolvedLinksAndAll() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("r8-" + UUID().uuidString)
        let ws = base.appendingPathComponent("ws"), outside = base.appendingPathComponent("outside")
        try fm.createDirectory(at: ws.appendingPathComponent("repo"), withIntermediateDirectories: true)
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: ws.appendingPathComponent("escape"), withDestinationURL: outside)
        defer { try? fm.removeItem(at: base) }
        XCTAssertNil(Delegation.resolvedFolder(ws.appendingPathComponent("escape").path, workspace: ws.path), "a link out of the workspace")
        XCTAssertNotNil(Delegation.resolvedFolder("repo", workspace: ws.path, base: ws.path), "a relative folder inside works")
        XCTAssertNil(Delegation.resolvedFolder(ws.appendingPathComponent("gone").path, workspace: ws.path), "a folder that is not there")
    }

    func test_R8_anUnreadableLedgerRefusesAndKeepsItsBytes() throws {
        let l = ledger(); defer { try? FileManager.default.removeItem(atPath: l.dir) }
        let p = SubagentPolicy(mode: .managed, cap: 5, allowed: [.codex])
        guard case .success = try l.reserve(lead: "a", agent: .codex, policy: p) else { return XCTFail() }
        let file = l.dir + "/a.json"
        try Data("{broken".utf8).write(to: URL(fileURLWithPath: file))
        XCTAssertThrowsError(try l.reserve(lead: "a", agent: .codex, policy: p))
        XCTAssertEqual(try String(contentsOfFile: file, encoding: .utf8), "{broken", "kept as it is")
        guard case .success(1) = try l.reserve(lead: "new-lead", agent: .codex, policy: p) else { return XCTFail("a new lead still starts") }
        guard case .success(let n) = try l.reserve(lead: "b", agent: .codex, policy: p, runtime: { "roof-b-delegate-codex-\($0)" }) else { return XCTFail() }
        XCTAssertEqual(l.intended(lead: "b", n: n), "roof-b-delegate-codex-1", "the id is recorded before the launch")
        XCTAssertFalse(DelegationLedger.defaultDir.contains("ONEROOF"), "never from the environment")
    }
}

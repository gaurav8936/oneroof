import XCTest
@testable import OneRoofCore

/// ONR-144/145 (owner 2026-12-17): two managed helpers started; one vanished when it finished, the other showed a shell
/// icon, "delegate-codex-2" and "Idle", and the count said 1 of 3. Every helper in the lead's record stays, named by its
/// agent with its task and badge, and the count comes from the record.
final class ManagedHelperRowsTests: XCTestCase {
    private func lead() -> BoardItem {
        var s = Session(name: "Lead", agent: .agy, repoPath: "/tmp")
        var o = SessionOrchestration()
        o.crew = CrewSetup(companions: [], subagents: SubagentPolicy(mode: .managed, cap: 3, allowed: [.claude, .codex]))
        s.orchestration = o
        return BoardItem(id: s.id, session: s, status: .idle, adopted: false, title: nil)
    }
    private func helper(_ lead: BoardItem, _ id: String, _ label: String, _ status: SessionStatus) -> BoardItem {
        var s = Session(name: label, agent: .shell, repoPath: "/tmp")
        s.parentSessionId = lead.id; s.runtimeId = id; s.launchedAt = Date()
        return BoardItem(id: id, session: s, status: status, adopted: true, title: nil)
    }

    func test_ONR144_aFinishedHelperTheRuntimeDroppedStaysUnderItsLead() {
        let l = lead()
        let codex = helper(l, "roof-x-delegate-codex-2", "delegate-codex-2", .idle)
        let entries = [DelegationLedger.Entry(n: 1, agent: .claude, runtime: "roof-x-delegate-claude-1", at: Date(), intended: nil, task: "Fix Delegation.swift"),
                       DelegationLedger.Entry(n: 2, agent: .codex, runtime: "roof-x-delegate-codex-2", at: Date(), intended: nil, task: "Fix Board.swift")]
        let g = SessionAgentGroups.build(lead: l, companions: [], items: [l, codex], subagents: [], delegated: entries)
        let subs = try! XCTUnwrap(g.first { $0.kind == .subagents })
        XCTAssertEqual(subs.members.map(\.title), ["Subagent · Claude", "Subagent · Codex"])
        XCTAssertEqual(subs.members.map(\.detail), ["Fix Delegation.swift", "Fix Board.swift"])
        XCTAssertEqual(subs.members.map(\.state), ["done", "done"], "a one-shot helper at rest has finished")
        XCTAssertEqual(subs.members.map(\.agent), [.claude, .codex], "the agent's badge, not a shell icon")
        XCTAssertTrue(subs.summary.contains("2 of 3"), subs.summary)
    }

    func test_ONR145_aWorkingHelperWithoutARecordIsStillNamedByItsAgent() {
        let l = lead()
        let g = SessionAgentGroups.build(lead: l, companions: [], items: [l, helper(l, "roof-x-delegate-codex-1", "delegate-codex-1", .running)], subagents: [])
        let m = try! XCTUnwrap(g.first { $0.kind == .subagents }?.members.first)
        XCTAssertEqual(m.title, "Subagent · Codex"); XCTAssertEqual(m.state, "working"); XCTAssertEqual(m.agent, .codex)
    }

    func test_ONR145_ledgerKeepsTheTaskShortAndOldRecordsStillRead() throws {
        XCTAssertEqual(Delegation.shortTask("\n  Fix the tree\nmore"), "Fix the tree")
        XCTAssertEqual(Delegation.agent(ofLabel: "delegate-claude-3"), .claude)
        let old = #"[{"n":1,"agent":"claude","runtime":"r","at":"2026-12-18T01:34:06Z","intended":"r"}]"#
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        XCTAssertNil(try dec.decode([DelegationLedger.Entry].self, from: Data(old.utf8))[0].task)
    }
}

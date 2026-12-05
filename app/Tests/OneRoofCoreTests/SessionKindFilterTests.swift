import XCTest
@testable import OneRoofCore

/// LAB-2517 · plain terminals (no agent in them) sat between the agent sessions in Active › Now and inflated the
/// counts (All 56 · Active 10). The list shows agent sessions by default; the Terminals chip shows the terminals
/// instead, one click away. The counts are taken from the same rows the list shows.
final class SessionKindFilterTests: XCTestCase {
    private func row(_ name: String, _ agent: AgentKind, status: SessionStatus = .idle, agentInTerminal: Bool = false,
                     parent: String? = nil) -> BoardItem {
        var s = Session(name: name, agent: agent, repoPath: "/tmp/repo")
        s.parentSessionId = parent
        var i = BoardItem(id: s.id, session: s, status: status, adopted: false)
        i.agentInTerminal = agentInTerminal
        return i
    }

    func test_LAB2517_plainTerminalsLeaveTheAgentList() {
        let claude = row("Claude work", .claude, status: .needsYou)
        let codex = row("Codex work", .codex, status: .running)
        let t28 = row("Terminal 28", .shell)
        let t31 = row("Terminal 31", .shell)
        let items = [claude, t28, codex, t31]

        XCTAssertEqual(KindFilter.shown(items, kind: .agents).map(\.session.name), ["Claude work", "Codex work"])
        XCTAssertEqual(KindFilter.shown(items, kind: .terminals).map(\.session.name), ["Terminal 28", "Terminal 31"])
        // Counts match the rows: 2 agents, 2 terminals, none counted twice or left out.
        XCTAssertEqual(KindFilter.count(items, .agents), 2)
        XCTAssertEqual(KindFilter.count(items, .terminals), 2)
    }

    func test_LAB2517_terminalRunningAnAgentStaysWithTheAgents() {
        // Typed `claude` in a plain terminal: the row shows that agent while it runs (idea 4, auto-promote).
        let promoted = row("Terminal 5", .shell, status: .running, agentInTerminal: true)
        XCTAssertFalse(promoted.isPlainTerminal)
        XCTAssertEqual(KindFilter.shown([promoted], kind: .agents).count, 1)
        // When the agent exits the row is a plain terminal again.
        var back = promoted; back.agentInTerminal = false
        XCTAssertTrue(back.isPlainTerminal)
        XCTAssertEqual(KindFilter.shown([back], kind: .agents).count, 0)
    }

    func test_LAB2517_runTerminalStaysNestedUnderItsAgent() {
        // A run terminal (its parent is an agent session) is part of that agent's row, not a stray terminal.
        let agent = row("Claude work", .claude)
        let run = row("swift test", .shell, parent: agent.id)
        XCTAssertFalse(run.isPlainTerminal)
        XCTAssertEqual(KindFilter.shown([agent, run], kind: .agents).count, 2)
    }

    func test_LAB2517_selectedTerminalStaysVisible() {
        // ⌘N Terminal selects the new terminal: it must not vanish from the list it was just opened in.
        let claude = row("Claude work", .claude)
        let t = row("Terminal 32", .shell)
        XCTAssertEqual(KindFilter.shown([claude, t], kind: .agents, keep: t.id).map(\.session.name), ["Claude work", "Terminal 32"])
    }
}

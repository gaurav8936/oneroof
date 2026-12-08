import XCTest
@testable import OneRoofCore

/// LAB-2517 (owner 7 Dec 2026, A + B): plain terminals leave the session list. A terminal opened from a session is that
/// session's tab; one opened on its own is in the Terminals tray; an exited one is shown nowhere.
final class TerminalSplitTests: XCTestCase {
    private func item(_ s: Session, _ status: SessionStatus = .idle) -> BoardItem {
        BoardItem(id: s.id, session: s, status: status, adopted: false)
    }
    private func shell(_ id: String, parent: String? = nil) -> Session {
        var s = Session(id: id, name: "Terminal \(id)", agent: .shell, repoPath: "/p/r", lifecycle: .idle)
        s.parentSessionId = parent
        return s
    }

    func testTerminalsLeaveTheSessionList() {
        let agent = Session(id: "a", name: "Fix login", repoPath: "/p/r", lifecycle: .idle)
        let split = Board.splitTerminals([item(agent), item(shell("t1")), item(shell("t2", parent: "a"))])
        XCTAssertEqual(split.sessions.map(\.id), ["a"], "only agent sessions are listed and counted")
        XCTAssertEqual(split.tray.map(\.id), ["t1"], "a terminal opened on its own goes to the tray")
        XCTAssertEqual(split.tabs["a"]?.map(\.id), ["t2"], "a terminal opened from a session is that session's tab")
    }

    func testExitedTerminalsDisappear() {
        let agent = Session(id: "a", name: "Fix login", repoPath: "/p/r", lifecycle: .idle)
        let split = Board.splitTerminals([item(agent), item(shell("t1"), .exited), item(shell("t2", parent: "a"), .exited)])
        XCTAssertTrue(split.tray.isEmpty)
        XCTAssertNil(split.tabs["a"])
        XCTAssertEqual(split.sessions.map(\.id), ["a"], "and they are not under Exited either")
    }

    func testATabWhoseSessionLeftTheWindowFallsBackToTheTray() {
        let split = Board.splitTerminals([item(shell("t2", parent: "gone"))])
        XCTAssertEqual(split.tray.map(\.id), ["t2"], "never unreachable")
    }

    func testAShellRunningAnAgentStaysASession() {
        let s = Session(id: "x", name: "Terminal 3", agent: .claude, repoPath: "/p/r", lifecycle: .idle)   // Board.merge sets the agent
        XCTAssertEqual(Board.splitTerminals([item(s)]).sessions.map(\.id), ["x"])
    }

    func testOwnerOfANewTerminal() {
        let agent = item(Session(id: "a", name: "Fix login", repoPath: "/p/r", lifecycle: .idle))
        XCTAssertEqual(Board.terminalOwner(of: agent), "a", "from a session: that session")
        XCTAssertEqual(Board.terminalOwner(of: item(shell("t2", parent: "a"))), "a", "from a session's tab: the same session")
        XCTAssertNil(Board.terminalOwner(of: item(shell("t1"))), "from a tray terminal: on its own")
        XCTAssertNil(Board.terminalOwner(of: nil))
    }
}

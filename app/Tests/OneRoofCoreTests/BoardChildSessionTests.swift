import XCTest
@testable import OneRoofCore

/// LAB-2920 · sessions an agent starts with `roof session run` show under the agent's row; other unknown shells stay
/// hidden as before.
final class BoardChildSessionTests: XCTestCase {
    func testAChildShellIsAdoptedUnderItsParentAndAStrangerShellIsNot() {
        var parent = Session(name: "builder", agent: .claude, repoPath: "/r/app")
        parent.runtimeId = "builder"
        parent.lifecycle = .idle
        var agent = RuntimeSessionState(id: "builder", isAgent: true, agentName: "claude", status: .working, pane: "builder")
        agent.label = "builder"
        var child = RuntimeSessionState(id: "builder-dev", isAgent: false, cwd: "/r/app", pane: "builder-dev")
        child.label = "dev"
        child.parent = "builder"
        let stranger = RuntimeSessionState(id: "loose", isAgent: false, pane: "loose")
        let items = Board.merge(stored: [parent], snapshot: RuntimeSnapshot(sessions: [agent, child, stranger]))
        let adopted = items.first { $0.session.runtimeId == "builder-dev" }
        XCTAssertNotNil(adopted)
        XCTAssertEqual(adopted?.session.parentSessionId, parent.id)
        XCTAssertEqual(adopted?.session.name, "dev")
        XCTAssertNil(items.first { $0.session.runtimeId == "loose" }, "a shell nobody started through roof session stays hidden")
    }

    func testAChildReportingItsStatusShowsIt() {
        var child = RuntimeSessionState(id: "c", isAgent: false, status: .working, pane: "c")
        child.parent = "p"
        child.program = ProgramStatusRecord(state: .working, progress: 10)
        let items = Board.merge(stored: [], snapshot: RuntimeSnapshot(sessions: [child]))
        XCTAssertEqual(items.first?.status, .running)
        XCTAssertEqual(items.first?.session.parentSessionId, Session.adoptedPrefix + "p")
    }
}

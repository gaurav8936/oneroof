import XCTest
@testable import OneRoofCore

/// ONR-62 · reviewers and helpers end with their parent, however the parent ended.
final class ParentEndedSweepTests: XCTestCase {
    typealias Row = ParentEndedSweep.Row
    let t0 = Date(timeIntervalSince1970: 1_000_000)

    func agent(_ id: String, parent: String? = nil, live: Bool = true, runtime: Bool = true) -> Row {
        Row(id: id, parentId: parent, isAgent: true, agentLive: live, hasRuntime: runtime)
    }

    /// The owner's 12-15 case: the coder's agent exited (shell left open), its four reviewers kept running.
    func test_parentAgentExited_reviewersCloseAfterGrace() {
        let rows = [agent("coder", live: false, runtime: true),
                    agent("r1", parent: "coder"), agent("r2", parent: "coder"),
                    agent("r3", parent: "coder"), agent("r4", parent: "coder")]
        var since: [String: Date] = [:]
        XCTAssertEqual(ParentEndedSweep.due(rows: rows, endedSince: &since, now: t0), [], "never on first sight")
        XCTAssertEqual(ParentEndedSweep.due(rows: rows, endedSince: &since, now: t0.addingTimeInterval(30)), [])
        XCTAssertEqual(Set(ParentEndedSweep.due(rows: rows, endedSince: &since, now: t0.addingTimeInterval(60))),
                       ["r1", "r2", "r3", "r4"])
    }

    /// Closed from the iPhone or the bridge: the parent's row is gone from the list entirely.
    func test_parentMissing_countsAsEnded() {
        let rows = [agent("r1", parent: "gone")]
        var since: [String: Date] = [:]
        _ = ParentEndedSweep.due(rows: rows, endedSince: &since, now: t0)
        XCTAssertEqual(ParentEndedSweep.due(rows: rows, endedSince: &since, now: t0.addingTimeInterval(61)), ["r1"])
    }

    /// Idle is not ended: a reviewer still working after its coder went quiet is left alone (ONR-47 quiet rule).
    func test_parentIdleButLive_nothingCloses() {
        let rows = [agent("coder", live: true), agent("r1", parent: "coder")]
        var since: [String: Date] = [:]
        _ = ParentEndedSweep.due(rows: rows, endedSince: &since, now: t0)
        XCTAssertEqual(ParentEndedSweep.due(rows: rows, endedSince: &since, now: t0.addingTimeInterval(3600)), [])
        XCTAssertTrue(since.isEmpty)
    }

    /// `claude --resume` in place: the agent is gone for a few seconds and comes back; the clock resets.
    func test_parentComesBackWithinGrace_clockResets() {
        var since: [String: Date] = [:]
        let gone = [agent("coder", live: false), agent("r1", parent: "coder")]
        let back = [agent("coder", live: true), agent("r1", parent: "coder")]
        _ = ParentEndedSweep.due(rows: gone, endedSince: &since, now: t0)
        _ = ParentEndedSweep.due(rows: back, endedSince: &since, now: t0.addingTimeInterval(20))
        XCTAssertNil(since["coder"])
        _ = ParentEndedSweep.due(rows: gone, endedSince: &since, now: t0.addingTimeInterval(40))
        XCTAssertEqual(ParentEndedSweep.due(rows: gone, endedSince: &since, now: t0.addingTimeInterval(90)), [],
                       "only 50 s since it ended again")
        XCTAssertEqual(ParentEndedSweep.due(rows: gone, endedSince: &since, now: t0.addingTimeInterval(100)), ["r1"])
    }

    /// The whole tree goes: a reviewer's own helper too, nearest first.
    func test_grandchildrenClose_nearestFirst() {
        let rows = [agent("coder", live: false), agent("r1", parent: "coder"), agent("h1", parent: "r1")]
        var since: [String: Date] = [:]
        _ = ParentEndedSweep.due(rows: rows, endedSince: &since, now: t0)
        XCTAssertEqual(ParentEndedSweep.due(rows: rows, endedSince: &since, now: t0.addingTimeInterval(60)), ["r1", "h1"])
    }

    /// Plain terminals are the owner's shells: never swept; and what a plain terminal started is not swept either.
    func test_terminalsNeverSwept() {
        let shell = Row(id: "t1", parentId: "coder", isAgent: false, agentLive: false, hasRuntime: true)
        let term = Row(id: "term", parentId: nil, isAgent: false, agentLive: false, hasRuntime: true)
        let rows = [agent("coder", live: false), shell, term, agent("a1", parent: "term")]
        var since: [String: Date] = [:]
        _ = ParentEndedSweep.due(rows: rows, endedSince: &since, now: t0)
        XCTAssertEqual(ParentEndedSweep.due(rows: rows, endedSince: &since, now: t0.addingTimeInterval(120)), [])
    }

    /// Children already closed (no runtime) are not asked again.
    func test_alreadyClosedChildrenSkipped() {
        let rows = [agent("coder", live: false), agent("r1", parent: "coder", live: false, runtime: false)]
        var since: [String: Date] = [:]
        _ = ParentEndedSweep.due(rows: rows, endedSince: &since, now: t0)
        XCTAssertEqual(ParentEndedSweep.due(rows: rows, endedSince: &since, now: t0.addingTimeInterval(120)), [])
    }

    /// Review R1 #5: the ended parent is reported once its grace is over, so its own review loop is stopped too.
    func test_R1_endedParentPastGrace_isReported_liveParentNot() {
        var since: [String: Date] = [:]
        let rows = [agent("coder", live: false), agent("r1", parent: "coder"), agent("live", live: true), agent("r2", parent: "live")]
        _ = ParentEndedSweep.due(rows: rows, endedSince: &since, now: t0)
        XCTAssertEqual(ParentEndedSweep.endedPastGrace(endedSince: since, now: t0.addingTimeInterval(30)), [])
        _ = ParentEndedSweep.due(rows: rows, endedSince: &since, now: t0.addingTimeInterval(61))
        XCTAssertEqual(ParentEndedSweep.endedPastGrace(endedSince: since, now: t0.addingTimeInterval(61)), ["coder"])
    }

    /// ONR-117 (owner 2026-12-17): a helper the lead started with `roof session run` (a plain session adopted under
    /// it) kept running for hours after the lead exited. It now ends with its parent like the companions.
    func test_ONR117_runChildOfEndedParent_closesWithIt() {
        let rows = [agent("lead", live: false, runtime: true), agent("reviewer", parent: "lead"),
                    Row(id: "vln178-atlas", parentId: "lead", isAgent: false, agentLive: true, hasRuntime: true, startedByAgent: true)]
        var since: [String: Date] = [:]
        _ = ParentEndedSweep.due(rows: rows, endedSince: &since, now: t0)
        XCTAssertEqual(Set(ParentEndedSweep.due(rows: rows, endedSince: &since, now: t0.addingTimeInterval(60))),
                       ["reviewer", "vln178-atlas"])
    }

    /// ONR-117: a terminal the owner opened (not started by an agent) is never swept, even under an ended parent.
    func test_ONR117_ownersTerminal_neverSwept() {
        let rows = [agent("lead", live: false, runtime: true),
                    Row(id: "my-shell", parentId: "lead", isAgent: false, agentLive: true, hasRuntime: true)]
        var since: [String: Date] = [:]
        _ = ParentEndedSweep.due(rows: rows, endedSince: &since, now: t0)
        XCTAssertEqual(ParentEndedSweep.due(rows: rows, endedSince: &since, now: t0.addingTimeInterval(120)), [])
    }

    /// ONR-117: a run child of a LIVE parent stays (only an ended parent takes its crew with it).
    func test_ONR117_runChildOfLiveParent_stays() {
        let rows = [agent("lead"), Row(id: "dev", parentId: "lead", isAgent: false, agentLive: true, hasRuntime: true, startedByAgent: true)]
        var since: [String: Date] = [:]
        _ = ParentEndedSweep.due(rows: rows, endedSince: &since, now: t0)
        XCTAssertEqual(ParentEndedSweep.due(rows: rows, endedSince: &since, now: t0.addingTimeInterval(600)), [])
    }
}

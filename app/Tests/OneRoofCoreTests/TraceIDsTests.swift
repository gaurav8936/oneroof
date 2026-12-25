import XCTest
@testable import OneRoofCore

/// ONR-151 (owner 2026-12-17): IDs at every level, LangSmith naming, visible for debugging.
final class TraceIDsTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    func test_ONR151_idsAreStableUUIDsAndDifferPerPart() {
        let a = TraceIDs.runId(thread: "t", member: "roof-1"), b = TraceIDs.runId(thread: "t", member: "roof-1")
        XCTAssertEqual(a, b, "the app and roofd compute the same id")
        XCTAssertNotEqual(a, TraceIDs.runId(thread: "t", member: "roof-2"))
        XCTAssertNotEqual(TraceIDs.traceId(thread: "t", turn: 1), TraceIDs.traceId(thread: "t", turn: 2))
        XCTAssertNotNil(UUID(uuidString: a), "a valid UUID (LangSmith run ids are UUIDs)")
        XCTAssertEqual(Array(a)[14], "5")
        XCTAssertEqual(TraceIDs.threadId(session: "11880A45-BED5"), "11880a45-bed5")
        // ONR-147: the live crew test (tools/crew-live-test.py) computes the same id in Python.
        XCTAssertEqual(TraceIDs.runId(thread: "t", member: "roof-1"), "dcae3a1b-41c5-54cc-b5d6-43b4f70d2d7b")
        XCTAssertEqual(TraceIDs.project(version: "2.2.6-dev.15+abc"), "oneroof-local")
        XCTAssertEqual(TraceIDs.project(version: "2.2.6"), "oneroof")
    }

    func test_ONR151_aTurnRunsFromWorkToRest_twoAnswersAreTwoTurns() {
        var t = TraceTurns(thread: "th")
        XCTAssertNil(t.current)
        t.observe(.running, at: t0)
        XCTAssertEqual(t.open?.n, 1)
        t.observe(.idle, at: t0.addingTimeInterval(10))
        t.observe(.running, at: t0.addingTimeInterval(12))   // a flicker between tool calls: same turn
        t.observe(.done, at: t0.addingTimeInterval(20))
        t.observe(.done, at: t0.addingTimeInterval(26))      // at rest 6 s: the turn ends where rest began
        XCTAssertNil(t.open)
        XCTAssertEqual(t.turns.count, 1)
        XCTAssertEqual(t.turns[0].endedAt, t0.addingTimeInterval(20))
        t.observe(.running, at: t0.addingTimeInterval(60))  // the owner answers: turn 2
        XCTAssertEqual(t.turns.map(\.n), [1, 2])
        XCTAssertEqual(t.current?.traceId, TraceIDs.traceId(thread: "th", turn: 2))
        XCTAssertEqual(t.turn(at: t0.addingTimeInterval(30))?.n, 1, "a helper started in turn 1 stays in turn 1")
        XCTAssertEqual(t.turn(at: t0.addingTimeInterval(-100))?.n, 1, "a standby companion belongs to the first turn")
    }

    func test_ONR151_childEnv_leadChildHangsUnderTheTurn_subagentChildUnderTheSubagent() {
        var turns = TraceTurns(thread: "th"); turns.observe(.running, at: t0)
        let trace = TraceIDs.traceId(thread: "th", turn: 1)
        let lead = TraceEnv.child(parentEnv: [TraceIDs.threadEnv: "th"], childId: "roof-a-delegate-codex-1", turns: { _ in turns })
        XCTAssertEqual(lead[TraceIDs.traceEnv], trace)
        XCTAssertEqual(lead[TraceIDs.parentRunEnv], trace, "the lead's run in the turn is the trace's root run")
        XCTAssertEqual(lead[TraceIDs.runEnv], TraceIDs.runId(thread: "th", member: "roof-a-delegate-codex-1"))
        let grand = TraceEnv.child(parentEnv: lead, childId: "roof-a-delegate-codex-1-delegate-claude-1", turns: { _ in turns })
        XCTAssertEqual(grand[TraceIDs.parentRunEnv], lead[TraceIDs.runEnv])
        XCTAssertEqual(grand[TraceIDs.traceEnv], trace)
        XCTAssertTrue(TraceEnv.child(parentEnv: [:], childId: "x", turns: { _ in turns }).isEmpty, "outside One Roof: nothing")
    }

    func test_ONR151_popoverLines_leadAndMember() {
        var turns = TraceTurns(thread: "s1"); turns.observe(.running, at: t0)
        let lead = TraceInfo.lead(sessionId: "S1", name: "Test", agent: "Antigravity", model: nil, runtime: "roof-1",
                                  agentSessionId: "conv-9", turns: turns, project: "oneroof-local")
        let v = Dictionary(uniqueKeysWithValues: lead.lines.map { ($0.label, $0.value) })
        XCTAssertEqual(v["Session (thread_id)"], "s1")
        XCTAssertEqual(v["Turn (trace_id)"], v["Lead (run_id)"])
        XCTAssertEqual(v["Parent (parent_run_id)"], "none")
        XCTAssertEqual(v["Agent's own session"], "conv-9")
        let m = TraceInfo.member(leadSessionId: "S1", member: "roof-1-delegate-codex-2", title: "Subagent · Codex", role: "subagent",
                                 agent: "Codex", model: nil, runtime: "roof-1-delegate-codex-2", agentSessionId: nil,
                                 startedAt: t0.addingTimeInterval(5), turns: turns, project: "oneroof-local")
        let w = Dictionary(uniqueKeysWithValues: m.lines.map { ($0.label, $0.value) })
        XCTAssertEqual(w["Started by (parent_run_id)"], v["Lead (run_id)"])
        XCTAssertEqual(w["This agent (run_id)"], TraceIDs.runId(thread: "s1", member: "roof-1-delegate-codex-2"),
                       "the same run id roofd put in the helper's environment")
        XCTAssertTrue(w["dotted_order"]!.hasPrefix(v["dotted_order"]! + "."), "nested under the lead's path")
        XCTAssertTrue(m.text.contains("Runtime (roof id): roof-1-delegate-codex-2"))
    }
}

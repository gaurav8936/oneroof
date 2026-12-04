import XCTest
@testable import OneRoofCore

/// LAB-2361 · Agents v0: work records from Claude and Codex transcripts, kinds, and the kind × agent matrix.
final class AgentRecordsTests: XCTestCase {
    private func jsonl(_ rows: [[String: Any]]) -> Data {
        Data(rows.map { String(data: try! JSONSerialization.data(withJSONObject: $0), encoding: .utf8)! }.joined(separator: "\n").utf8)
    }

    private func claudeFixture() -> Data {
        let usage: [String: Any] = ["input_tokens": 10, "cache_read_input_tokens": 1000, "cache_creation_input_tokens": 200, "output_tokens": 50]
        return jsonl([
            ["type": "user", "timestamp": "2026-12-03T10:00:00.000Z", "cwd": "/p/labs/oneroof", "message": ["role": "user", "content": "Fix LAB-2364: New session hides shared projects"]],
            ["type": "assistant", "timestamp": "2026-12-03T10:01:00.000Z", "message": ["id": "m1", "model": "claude-opus-5-5", "usage": usage,
                "content": [["type": "tool_use", "name": "Read"]]]],
            // the same message streamed twice: counted once
            ["type": "assistant", "timestamp": "2026-12-03T10:01:01.000Z", "message": ["id": "m1", "model": "claude-opus-5-5", "usage": usage,
                "content": [["type": "tool_use", "name": "Read"]]]],
            ["type": "user", "timestamp": "2026-12-03T10:02:00.000Z", "message": ["role": "user", "content": [["type": "tool_result", "content": "ok"]]]],
            ["type": "user", "timestamp": "2026-12-03T10:03:00.000Z", "message": ["role": "user", "content": "<system-reminder>noise</system-reminder>"]],
            ["type": "user", "timestamp": "2026-12-03T11:00:00.000Z", "message": ["role": "user", "content": [["type": "text", "text": "also check OPS-12"]]]],
            ["type": "assistant", "timestamp": "2026-12-03T11:02:00.000Z", "message": ["id": "m2", "model": "claude-opus-5-5", "usage": usage,
                "content": [["type": "text", "text": "Done; see LAB-2364."]]]],
            ["type": "assistant", "isSidechain": true, "timestamp": "2026-12-03T11:03:00.000Z", "message": ["id": "s1", "model": "claude-haiku-4-5", "usage": usage, "content": []]],
        ])
    }

    func testClaudeTranscript() throws {
        let r = try XCTUnwrap(TranscriptReader.claude(claudeFixture(), sessionId: "abc", account: ".claude-2"))
        XCTAssertEqual(r.id, "claude:abc")
        XCTAssertEqual(r.account, ".claude-2")
        XCTAssertEqual(r.model, "claude-opus-5-5")
        XCTAssertEqual(r.tokens["claude-opus-5-5"], TokenCount(input: 20, cacheRead: 2000, cacheWrite: 400, output: 100), "streamed duplicates count once")
        XCTAssertNil(r.tokens["claude-haiku-4-5"], "sub-agent side turns are not this session's")
        XCTAssertEqual(r.ownerTurns, 2, "tool results and harness notes are not owner turns")
        XCTAssertEqual(r.tickets, ["LAB-2364", "OPS-12"])
        XCTAssertEqual(r.toolCalls, 2)
        XCTAssertTrue(r.endedOnAnswer)
        XCTAssertEqual(r.kind, .fix)
        XCTAssertEqual(r.activeMinutes, 5, accuracy: 0.01, "the hour-long gap does not count")
        XCTAssertEqual(r.cwd, "/p/labs/oneroof")
    }

    func testCodexTranscript() throws {
        let data = jsonl([
            ["timestamp": "2026-12-03T05:54:00.000Z", "type": "session_meta", "payload": ["id": "s-9", "cwd": "/p"]],
            ["timestamp": "2026-12-03T05:54:01.000Z", "type": "turn_context", "payload": ["model": ["model": "gpt-6-codex"]]],
            ["timestamp": "2026-12-03T05:54:02.000Z", "type": "event_msg", "payload": ["type": "user_message", "message": "Review the diff for LAB-2362"]],
            ["timestamp": "2026-12-03T05:54:10.000Z", "type": "response_item", "payload": ["type": "custom_tool_call"]],
            ["timestamp": "2026-12-03T05:54:20.000Z", "type": "event_msg", "payload": ["type": "token_count", "info": ["total_token_usage":
                ["input_tokens": 30000, "cached_input_tokens": 20000, "output_tokens": 500]]]],
            ["timestamp": "2026-12-03T05:55:00.000Z", "type": "event_msg", "payload": ["type": "task_complete"]],
        ])
        let r = try XCTUnwrap(TranscriptReader.codex(data, account: ".codex-account1"))
        XCTAssertEqual(r.id, "codex:s-9")
        XCTAssertEqual(r.model, "gpt-6-codex")
        XCTAssertEqual(r.tokens["gpt-6-codex"], TokenCount(input: 10000, cacheRead: 20000, output: 500))
        XCTAssertEqual(r.kind, .review)
        XCTAssertEqual(r.tickets, ["LAB-2362"])
        XCTAssertTrue(r.endedOnAnswer)
        XCTAssertEqual(r.toolCalls, 1)
    }

    func testASyntheticReplyIsNotAnAnswer() throws {
        let data = jsonl([
            ["type": "user", "timestamp": "2026-12-03T10:00:00.000Z", "message": ["role": "user", "content": "Plan the week"]],
            ["type": "assistant", "timestamp": "2026-12-03T10:00:05.000Z", "message": ["id": "e", "model": "<synthetic>", "content": [["type": "text", "text": "API Error"]]]],
        ])
        let r = try XCTUnwrap(TranscriptReader.claude(data, sessionId: "s", account: ".claude"))
        XCTAssertFalse(r.endedOnAnswer)
        XCTAssertEqual(r.model, "no reply")
    }

    func testNoOwnerAskIsNotWork() {
        XCTAssertNil(TranscriptReader.claude(jsonl([["type": "assistant", "timestamp": "2026-12-03T10:00:00Z", "message": ["id": "x", "content": []]]]), sessionId: "a", account: ".claude"))
    }

    func testTicketKeys() {
        XCTAssertEqual(TranscriptReader.tickets(in: "LAB-1 and OPS-12, not UTF-8, ISO-8601, GPT-6 or SHA-256; LAB-1 again"), ["LAB-1", "OPS-12"])
    }

    func testKinds() {
        XCTAssertEqual(TaskKind.allCases.count, 11)
        XCTAssertEqual(TaskKind.guess(ask: "anything", linearType: "Bug"), .fix)
        XCTAssertEqual(TaskKind.guess(ask: "deploy the site to prod"), .ops)
        XCTAssertEqual(TaskKind.guess(ask: "Write the blog post on agents"), .write)
        XCTAssertEqual(TaskKind.guess(ask: "Add a Factory page"), .build)
        XCTAssertEqual(TaskKind.data.title, "Data and ML")
    }

    func testCollectorReadsOnlyChangedFiles() throws {
        let home = NSTemporaryDirectory() + "agents-" + UUID().uuidString.prefix(6)
        let dir = home + "/.claude-2/projects/-p"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try claudeFixture().write(to: URL(fileURLWithPath: dir + "/abc.jsonl"))
        defer { try? FileManager.default.removeItem(atPath: home) }
        let c = AgentCollector(home: home, cacheFile: home + "/cache.json")
        let now = TranscriptReader.date("2026-12-04T00:00:00.000Z")!
        XCTAssertEqual(c.collect(days: 30, now: now).map(\.id), ["claude:abc"])
        try Data("garbage".utf8).write(to: URL(fileURLWithPath: dir + "/abc.jsonl.bak"))
        XCTAssertEqual(c.loadCache().files.count, 1)
        XCTAssertEqual(c.collect(days: 30, now: now).count, 1, "unchanged file: served from the cache")
        XCTAssertEqual(c.collect(days: 1, now: now.addingTimeInterval(86_400 * 40)).count, 0, "outside the window")
    }

    private func rec(_ id: String, _ agent: String, _ model: String, _ kind: TaskKind, ok: Bool, ticket: String? = nil, tokens: Int = 100) -> WorkRecord {
        WorkRecord(id: id, agent: agent, account: ".x", model: model, start: Date(), end: Date(), activeMinutes: 10, cwd: "/p",
                   ask: "a", tickets: ticket.map { [$0] } ?? [], ownerTurns: 2, toolCalls: 1,
                   tokens: [model: TokenCount(output: tokens)], endedOnAnswer: ok, kind: kind)
    }

    func testMatrixShowsSampleSizeAndMarksBestOnlyWithEnoughData() {
        var rs: [WorkRecord] = []
        for i in 0..<6 { rs.append(rec("c\(i)", "claude", "opus", .fix, ok: i < 5, ticket: "LAB-\(10 + i)")) }
        for i in 0..<5 { rs.append(rec("x\(i)", "codex", "gpt", .fix, ok: i < 2)) }
        for i in 0..<2 { rs.append(rec("w\(i)", "claude", "opus", .write, ok: true)) }
        let m = AgentMatrix.build(rs, ticketState: ["LAB-10": "Shipped", "LAB-11": "QA", "LAB-12": "Canceled", "LAB-13": "In Progress"])
        XCTAssertEqual(m.columns, ["claude · opus", "codex · gpt"])
        XCTAssertEqual(m.rows, [.fix, .write])
        let c = m.cells[.fix]!["claude · opus"]!
        XCTAssertEqual(c.records, 6); XCTAssertEqual(c.finished, 5)
        XCTAssertEqual(c.judged, 3, "open tickets are not judged yet"); XCTAssertEqual(c.accepted, 2)
        XCTAssertEqual(m.best(in: .fix), "claude · opus")
        XCTAssertNil(m.best(in: .write), "2 records is not enough to rank")
        XCTAssertFalse(m.cells[.write]!["claude · opus"]!.enough)
    }
}

/// LAB-2388 · Kimi Code transcripts.
extension AgentRecordsTests {
    func testKimiTranscriptAndCollector() throws {
        let wire = jsonl([
            ["type": "metadata", "created_at": 1796275330077],
            ["type": "turn.prompt", "time": 1796275331000.0, "input": [["type": "text", "text": "<hook_result hook_event=\"UserPromptSubmit\">read the rules</hook_result>\nFix the flaky login test LAB-77"]]],
            ["type": "context.append_loop_event", "time": 1796275332000.0, "event": ["type": "tool.call"]],
            ["type": "usage.record", "time": 1796275333000.0, "model": "kimi-code/kimi-for-coding", "usage": ["inputOther": 100, "output": 20, "inputCacheRead": 900, "inputCacheCreation": 0]],
            ["type": "usage.record", "time": 1796275334000.0, "model": "kimi-code/kimi-for-coding", "usage": ["inputOther": 50, "output": 10, "inputCacheRead": 1000, "inputCacheCreation": 0]],
            ["type": "turn.ended", "time": 1796275390000.0, "reason": "completed"],
        ])
        let r = try XCTUnwrap(TranscriptReader.kimi(wire, sessionId: "session_x", account: ".kimi-code", cwd: "/p/app"))
        XCTAssertEqual(r.id, "kimi:session_x")
        XCTAssertEqual(r.ask, "Fix the flaky login test LAB-77", "the hook's text is not the owner's ask")
        XCTAssertEqual(r.tokens["kimi-for-coding"], TokenCount(input: 150, cacheRead: 1900, output: 30))
        XCTAssertEqual(r.kind, .fix); XCTAssertEqual(r.tickets, ["LAB-77"]); XCTAssertEqual(r.toolCalls, 1); XCTAssertTrue(r.endedOnAnswer)

        let home = NSTemporaryDirectory() + "kimi-" + UUID().uuidString.prefix(6)
        let session = home + "/.kimi-code/sessions/wd_p/session_x"
        try FileManager.default.createDirectory(atPath: session + "/agents/main", withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: home) }
        try wire.write(to: URL(fileURLWithPath: session + "/agents/main/wire.jsonl"))
        try Data("{\"other\":1}\n".utf8).write(to: URL(fileURLWithPath: session + "/agents/main/telemetry.jsonl"))
        try JSONSerialization.data(withJSONObject: ["sessionDir": session, "workDir": "/p/app"]).write(to: URL(fileURLWithPath: home + "/.kimi-code/session_index.jsonl"))
        let got = AgentCollector(home: home, cacheFile: home + "/c.json").collect(days: 30, now: Date(timeIntervalSince1970: 1796300000))
        XCTAssertEqual(got.map(\.id), ["kimi:session_x"], "only wire.jsonl is a transcript")
        XCTAssertEqual(got.first?.cwd, "/p/app")
    }
}

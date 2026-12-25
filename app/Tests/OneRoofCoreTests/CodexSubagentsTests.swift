import XCTest
@testable import OneRoofCore

/// ONR-186 (2026-12-18): a Codex lead showed no subagents of its own. Codex writes each agent it starts to its own
/// rollout whose session_meta names the lead's thread (`parent_thread_id`) and `source: {"subagent": …}`.
final class CodexSubagentsTests: XCTestCase {
    private func meta(_ id: String, parent: String?, source: String, at: String) -> String {
        let p = parent.map { "\"parent_thread_id\":\"\($0)\"," } ?? ""
        return "{\"timestamp\":\"\(at)\",\"type\":\"session_meta\",\"payload\":{\"id\":\"\(id)\",\"session_id\":\"\(id)\",\(p)\"timestamp\":\"\(at)\",\"cwd\":\"/r\",\"source\":\(source)}}"
    }
    private func line(_ type: String, _ payload: String, at: String = "2026-12-18T20:00:05.000Z") -> String {
        "{\"timestamp\":\"\(at)\",\"type\":\"\(type)\",\"payload\":\(payload)}"
    }

    private var workerRollout: String {
        [
            meta("T-W", parent: "T-LEAD", source: "{\"subagent\":{\"thread_spawn\":{\"agent_role\":\"worker\"}}}", at: "2026-12-18T20:00:01.000Z"),
            line("turn_context", "{\"model\":\"gpt-6.3\",\"cwd\":\"/r\"}"),
            line("response_item", "{\"type\":\"message\",\"role\":\"developer\",\"content\":[{\"type\":\"input_text\",\"text\":\"You are Codex\"}]}"),
            line("response_item", "{\"type\":\"message\",\"role\":\"user\",\"content\":[{\"type\":\"input_text\",\"text\":\"<environment_context>cwd</environment_context>\"}]}"),
            line("response_item", "{\"type\":\"message\",\"role\":\"user\",\"content\":[{\"type\":\"input_text\",\"text\":\"Count the Swift files in app/\"}]}"),
            line("response_item", "{\"type\":\"message\",\"role\":\"assistant\",\"content\":[{\"type\":\"output_text\",\"text\":\"Counting them.\"}]}"),
            line("response_item", "{\"type\":\"function_call\",\"name\":\"shell\",\"arguments\":\"{\\\"command\\\":[\\\"bash\\\",\\\"-lc\\\",\\\"find app -name '*.swift' | wc -l\\\"]}\",\"call_id\":\"c1\"}"),
            line("response_item", "{\"type\":\"function_call_output\",\"call_id\":\"c1\",\"output\":\"{\\\"output\\\":\\\"2055\\\\n\\\",\\\"metadata\\\":{\\\"exit_code\\\":0}}\"}"),
            line("response_item", "{\"type\":\"reasoning\",\"summary\":[{\"text\":\"secret thoughts\"}]}"),
            line("event_msg", "{\"type\":\"token_count\",\"info\":{\"total_token_usage\":{\"total_tokens\":1234}}}"),
            line("event_msg", "{\"type\":\"task_complete\",\"last_agent_message\":\"2055 Swift files.\"}", at: "2026-12-18T20:01:00.000Z"),
        ].joined(separator: "\n")
    }

    func test_ONR186_metaNamesTheParentAndRole() {
        let m = CodexSubagents.meta(firstLine: meta("T-G", parent: "T-LEAD", source: "{\"subagent\":{\"other\":\"guardian\"}}", at: "2026-12-18T20:00:00.000Z"), path: "/g.jsonl")
        XCTAssertEqual(m?.parent, "T-LEAD"); XCTAssertEqual(m?.role, "guardian")
        let top = CodexSubagents.meta(firstLine: meta("T-LEAD", parent: nil, source: "\"cli\"", at: "2026-12-18T19:59:00.000Z"), path: "/l.jsonl")
        XCTAssertNil(top?.parent); XCTAssertNil(top?.role)
        XCTAssertEqual(CodexSubagents.meta(firstLine: meta("T-W", parent: "T-LEAD", source: "{\"subagent\":{\"thread_spawn\":{\"agent_role\":\"worker\"}}}", at: "2026-12-18T20:00:01.000Z"), path: "/w")?.role, "worker")
        XCTAssertNil(CodexSubagents.meta(firstLine: "{\"type\":\"response_item\",\"payload\":{}}", path: "/x"))
    }

    func test_ONR186_theLeadsChildrenAndGrandchildrenAreItsSubagents() {
        let metas = [
            CodexSubagents.meta(firstLine: meta("T-G", parent: "T-LEAD", source: "{\"subagent\":{\"other\":\"guardian\"}}", at: "2026-12-18T20:00:00.000Z"), path: "/g")!,
            CodexSubagents.meta(firstLine: meta("T-W", parent: "T-LEAD", source: "{\"subagent\":{\"thread_spawn\":{\"agent_role\":\"worker\"}}}", at: "2026-12-18T20:00:01.000Z"), path: "/w")!,
            CodexSubagents.meta(firstLine: meta("T-WW", parent: "T-W", source: "{\"subagent\":\"explorer\"}", at: "2026-12-18T20:00:02.000Z"), path: "/ww")!,
            CodexSubagents.meta(firstLine: meta("T-OTHER", parent: "SOMEONE-ELSE", source: "{\"subagent\":\"explorer\"}", at: "2026-12-18T20:00:03.000Z"), path: "/o")!,
        ]
        let now = ClaudeTranscript.date("2026-12-18T20:02:00.000Z")!
        let tails = ["/w": workerRollout]
        let subs = CodexSubagents.subagents(lead: "T-LEAD", metas: metas, sessionId: "s1", now: now,
                                            tail: { tails[$0] ?? "" }, modified: { _ in now })
        XCTAssertEqual(subs.map(\.id), ["codex:T-G", "codex:T-W", "codex:T-WW"], "another lead's child is not ours")
        XCTAssertEqual(subs.map(\.depth), [1, 1, 2])
        XCTAssertEqual(subs[2].parentId, "codex:T-W")
        XCTAssertEqual(subs[0].name, "Guardian (Codex's automatic reviewer)")
        let w = subs[1]
        XCTAssertEqual(w.name, "Codex worker")
        XCTAssertEqual(w.asked, "Count the Swift files in app/", "the request, not the context Codex prepends")
        XCTAssertEqual(w.model, "gpt-6.3"); XCTAssertEqual(w.tokens, 1234)
        XCTAssertEqual(w.ended, ClaudeTranscript.date("2026-12-18T20:01:00.000Z"), "task_complete ends it")
        XCTAssertEqual(w.status, .done); XCTAssertEqual(w.lastText, "2055 Swift files.")
        XCTAssertEqual(w.transcript, "/w", "its own rollout feeds the session panel")
        XCTAssertEqual(subs[0].status, .running, "no task_complete and the file is fresh: still running")
    }

    func test_ONR186_aQuietChildWhoseLastEntryIsItsWordsIsDone() {
        let m = CodexSubagents.meta(firstLine: meta("T-Q", parent: "T-LEAD", source: "{\"subagent\":\"explorer\"}", at: "2026-12-18T20:00:00.000Z"), path: "/q")!
        let tail = line("response_item", "{\"type\":\"message\",\"role\":\"assistant\",\"content\":[{\"type\":\"output_text\",\"text\":\"Done.\"}]}")
        let mod = ClaudeTranscript.date("2026-12-18T20:00:10.000Z")!
        let subs = CodexSubagents.subagents(lead: "T-LEAD", metas: [m], sessionId: "s1", now: mod.addingTimeInterval(ClaudeTranscript.quietDone + 1),
                                            tail: { _ in tail }, modified: { _ in mod })
        XCTAssertEqual(subs.first?.ended, mod)
    }

    func test_ONR186_streamReadsACodexRollout() {
        let lines = SubagentStream.lines(jsonl: workerRollout)
        XCTAssertEqual(lines.map(\.kind), [.asked, .said, .tool, .result, .handback])
        XCTAssertEqual(lines[0].text, "Count the Swift files in app/")
        XCTAssertEqual(lines[2].text, "shell(bash -lc find app -name '*.swift' | wc -l)")
        XCTAssertEqual(lines[3].text, "2055")
        XCTAssertEqual(lines[4].text, "2055 Swift files.")
        XCTAssertFalse(lines.contains { $0.text.contains("secret") || $0.text.contains("You are Codex") })
    }

    func test_ONR186_aFailedCommandIsAnError() {
        let out = line("response_item", "{\"type\":\"function_call_output\",\"call_id\":\"c\",\"output\":\"{\\\"output\\\":\\\"no such file\\\",\\\"metadata\\\":{\\\"exit_code\\\":1}}\"}")
        XCTAssertEqual(SubagentStream.lines(jsonl: out).map(\.kind), [.error])
    }
}

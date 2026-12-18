import XCTest
@testable import OneRoofCore

/// ONR-182: a selected subagent shows its own stream in the session panel, like a companion shows its terminal.
final class SubagentStreamTests: XCTestCase {
    private func line(_ role: String, _ content: String, at: String = "2026-12-18T18:00:00.000Z") -> String {
        "{\"type\":\"\(role)\",\"isSidechain\":true,\"timestamp\":\"\(at)\",\"message\":{\"role\":\"\(role)\",\"content\":\(content)}}"
    }

    private var transcript: String {
        [
            line("user", "\"Read your brief at /b/brief.md and do it.\""),
            line("assistant", "[{\"type\":\"text\",\"text\":\"Reading the brief.\"},{\"type\":\"tool_use\",\"id\":\"t1\",\"name\":\"Bash\",\"input\":{\"command\":\"cat /b/brief.md\\nwc -l /b/brief.md\"}}]"),
            line("user", "[{\"type\":\"tool_result\",\"tool_use_id\":\"t1\",\"content\":\"1\\n2\\n3\\n4\\n5\\n6\\n7\\n8\"}]"),
            line("assistant", "[{\"type\":\"thinking\",\"thinking\":\"hidden\"},{\"type\":\"tool_use\",\"id\":\"t2\",\"name\":\"Read\",\"input\":{\"file_path\":\"/r/a.swift\"}}]"),
            line("user", "[{\"type\":\"tool_result\",\"tool_use_id\":\"t2\",\"is_error\":true,\"content\":[{\"type\":\"text\",\"text\":\"File does not exist.\"}]}]"),
            line("assistant", "[{\"type\":\"tool_use\",\"id\":\"t3\",\"name\":\"SubagentHandback\",\"input\":{\"message\":\"Done: wrote the doc.\"}}]"),
        ].joined(separator: "\n")
    }

    func test_ONR182_streamShowsTheSubagentsOwnWork() {
        let lines = SubagentStream.lines(jsonl: transcript)
        XCTAssertEqual(lines.map(\.kind), [.asked, .said, .tool, .result, .tool, .error, .handback])
        XCTAssertEqual(lines[0].text, "Read your brief at /b/brief.md and do it.")
        XCTAssertEqual(lines[2].text, "Bash(cat /b/brief.md)")          // first line of a multi-line command
        XCTAssertEqual(lines[3].text, "1\n2\n3\n4\n5\n6\n… 2 more lines") // a long result is clipped
        XCTAssertEqual(lines[4].text, "Read(/r/a.swift)")
        XCTAssertEqual(lines[5].text, "File does not exist.")
        XCTAssertEqual(lines[6].text, "Done: wrote the doc.")
        XCTAssertEqual(lines.map(\.id), Array(0..<7))                    // stable ids for the list
        XCTAssertFalse(lines.contains { $0.text.contains("hidden") })    // thinking is not shown
    }

    func test_ONR182_partialAndBadLinesAreSkipped() {
        let lines = SubagentStream.lines(jsonl: "{\"message\":{\"role\":\"assi\n" + transcript + "\nnot json")
        XCTAssertEqual(lines.count, 7)
    }

    func test_ONR182_longToolArgumentIsCut() {
        let s = SubagentStream.toolLine(name: "Bash", input: ["command": String(repeating: "x", count: 400)])
        XCTAssertEqual(s.count, "Bash()".count + SubagentStream.toolWidth)
        XCTAssertTrue(s.hasSuffix("…)"))
        XCTAssertEqual(SubagentStream.toolLine(name: "TodoWrite", input: [:]), "TodoWrite")
    }

    // MARK: transcript path on the subagent

    func test_ONR182_subagentCarriesItsTranscriptPath() {
        let meta = SubagentMeta(toolUseId: "toolu_X", description: "VLN-211 research")
        let file = SubagentFile(meta: meta, tail: line("user", "\"Do it.\""), modified: Date(), path: "/c/s/subagents/agent-x.jsonl")
        let subs = ClaudeTranscript.subagents(main: "", files: [file], sessionId: "s1", now: Date())
        XCTAssertEqual(subs.first?.transcript, "/c/s/subagents/agent-x.jsonl")
        XCTAssertEqual(subs.first?.name, "VLN-211 research")
    }

    // MARK: files written through the shell count as touched

    func test_ONR182_shellWritesAreFound() {
        XCTAssertEqual(ClaudeTranscript.shellWrites("cat > /r/out.md <<'EOF'"), ["/r/out.md"])
        XCTAssertEqual(ClaudeTranscript.shellWrites("echo hi >> notes.txt"), ["notes.txt"])
        XCTAssertEqual(ClaudeTranscript.shellWrites("echo hi >/r/a.txt; ls | tee -a /r/log.txt"), ["/r/a.txt", "/r/log.txt"])
        XCTAssertEqual(ClaudeTranscript.shellWrites("sed -i '' 's/a/b/' /r/f.swift"), ["/r/f.swift"])
        XCTAssertEqual(ClaudeTranscript.shellWrites("ls 2>/dev/null; cmd > $OUT; cat x >&2"), [])
        XCTAssertEqual(ClaudeTranscript.shellWrites("grep -n foo bar.swift"), [])
    }

    func test_ONR182_shellWriteMarksTheSubagentsFiles() {
        let meta = SubagentMeta(toolUseId: "toolu_W", description: "writer")
        let tail = [
            line("user", "\"Write it.\""),
            line("assistant", "[{\"type\":\"tool_use\",\"id\":\"b1\",\"name\":\"Bash\",\"input\":{\"command\":\"cat > /r/doc.md <<'EOF'\\nhi\\nEOF\"}}]"),
        ].joined(separator: "\n")
        let subs = ClaudeTranscript.subagents(main: "", files: [SubagentFile(meta: meta, tail: tail, modified: Date())], sessionId: "s1", now: Date())
        XCTAssertEqual(subs.first?.touched.map(\.path), ["/r/doc.md"])
    }
}

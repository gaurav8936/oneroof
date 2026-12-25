import XCTest
@testable import OneRoofCore

/// ONR-187 (2026-12-18): Gemini and Kimi leads listed no subagents of their own. Both CLIs write each subagent to its own
/// record (formats read from the installed Gemini CLI 0.73 code and real Kimi 2.10 sessions on this Mac).
final class GeminiKimiSubagentsTests: XCTestCase {
    private var root: String!
    override func setUp() { root = NSTemporaryDirectory() + "onr187-" + UUID().uuidString }
    override func tearDown() { try? FileManager.default.removeItem(atPath: root) }

    private func write(_ path: String, _ text: String) {
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try? text.write(toFile: path, atomically: true, encoding: .utf8)
    }
    private func read(_ p: String) -> String { (try? String(contentsOfFile: p, encoding: .utf8)) ?? "" }

    // MARK: Gemini

    private var geminiSub: String {
        [
            #"{"sessionId":"SUB-1","projectHash":"h","startTime":"2026-12-18T20:00:01.000Z","lastUpdated":"2026-12-18T20:00:01.000Z","kind":"subagent"}"#,
            #"{"id":"m1","timestamp":"2026-12-18T20:00:01.000Z","type":"user","content":[{"text":"<session_context>env</session_context>"}]}"#,
            #"{"id":"m2","timestamp":"2026-12-18T20:00:02.000Z","type":"user","content":[{"text":"Check the Node version in package.json"}]}"#,
            #"{"id":"m3","timestamp":"2026-12-18T20:00:03.000Z","type":"gemini","content":"","model":"gemini-3-pro","toolCalls":[{"name":"read_file","args":{"path":"package.json"},"status":"executing"}]}"#,
            #"{"id":"m3","timestamp":"2026-12-18T20:00:03.000Z","type":"gemini","content":"","model":"gemini-3-pro","tokens":{"total":900},"toolCalls":[{"name":"read_file","args":{"path":"package.json"},"status":"success","resultDisplay":"{\"engines\":{\"node\":\">=22\"}}"}]}"#,
            #"{"id":"m4","timestamp":"2026-12-18T20:00:04.000Z","type":"gemini","content":[{"text":"Node 22 or newer."}],"model":"gemini-3-pro","tokens":{"total":100}}"#,
        ].joined(separator: "\n")
    }

    func test_ONR187_geminiLeadAndItsSubagentsAreFound() {
        let project = root + "/tmp/myrepo"
        write(project + "/.project_root", "/Users/x/Projects/myrepo\n")
        let chats = project + "/chats"
        write(chats + "/session-2026-12-18T19-59-LEAD0001.jsonl",
              #"{"sessionId":"LEAD-1","projectHash":"h","startTime":"2026-12-18T19:59:30.000Z","lastUpdated":"x","kind":"main"}"#)
        write(chats + "/session-2026-12-17T10-00-OLD00001.jsonl",
              #"{"sessionId":"OLD-1","projectHash":"h","startTime":"2026-12-17T10:00:00.000Z","lastUpdated":"x","kind":"main"}"#)
        write(chats + "/LEAD-1/SUB-1.jsonl", geminiSub)

        XCTAssertEqual(GeminiSubagents.projectDir(for: "/Users/x/Projects/myrepo/", tmp: root + "/tmp"), project)
        let launched = ClaudeTranscript.date("2026-12-18T19:59:28.000Z")!
        XCTAssertEqual(GeminiSubagents.leadSession(chats: chats, launchedAt: launched), "LEAD-1", "the chat that started with this launch")

        let now = ClaudeTranscript.date("2026-12-18T20:00:30.000Z")!
        let subs = GeminiSubagents.subagents(chats: chats, lead: "LEAD-1", sessionId: "s1", now: now, read: read, modified: { _ in now })
        XCTAssertEqual(subs.map(\.id), ["gemini:SUB-1"])
        let s = subs[0]
        XCTAssertEqual(s.asked, "Check the Node version in package.json")
        XCTAssertEqual(s.model, "gemini-3-pro")
        XCTAssertEqual(s.tokens, 1000, "a rewritten message counts once, at its latest version")
        XCTAssertEqual(s.lastText, "Node 22 or newer.")
        XCTAssertEqual(s.transcript, chats + "/LEAD-1/SUB-1.jsonl")
        XCTAssertEqual(s.status, .running, "fresh file")
    }

    func test_ONR187_geminiStreamShowsEachMessageOnce() {
        let lines = SubagentStream.lines(jsonl: geminiSub)
        XCTAssertEqual(lines.map(\.kind), [.asked, .tool, .result, .said])
        XCTAssertEqual(lines[1].text, "read_file(package.json)")
        XCTAssertEqual(lines[2].text, #"{"engines":{"node":">=22"}}"#)
        XCTAssertEqual(lines[3].text, "Node 22 or newer.")
    }

    // MARK: Kimi

    private var kimiWire: String {
        [
            #"{"type":"metadata","protocol_version":"1.5","created_at":1797624000000}"#,
            #"{"type":"profile.bind","agentId":"agent-1","modelAlias":"kimi-code/k3.1-pro","profileName":"explore","time":1797624000100}"#,
            #"{"type":"turn.prompt","agentId":"agent-1","input":[{"type":"text","text":"List the test folders"}],"time":1797624000200}"#,
            #"{"type":"context.append_message","agentId":"agent-1","message":{"role":"user","content":[{"type":"text","text":"List the test folders"}]},"time":1797624000201}"#,
            #"{"type":"context.append_loop_event","agentId":"agent-1","event":{"type":"content.part","part":{"type":"think","think":"secret"}},"time":1797624000300}"#,
            #"{"type":"context.append_loop_event","agentId":"agent-1","event":{"type":"tool.call","name":"Glob","args":{"pattern":"**/tests"}},"time":1797624000400}"#,
            #"{"type":"context.append_loop_event","agentId":"agent-1","event":{"type":"tool.result","result":{"output":"app/Tests\nui/tests"}},"time":1797624000500}"#,
            #"{"type":"usage.record","agentId":"agent-1","usage":{"inputOther":1000,"output":50,"inputCacheCreation":0},"time":1797624000600}"#,
            #"{"type":"context.append_loop_event","agentId":"agent-1","event":{"type":"content.part","part":{"type":"text","text":"Two: app/Tests and ui/tests."}},"time":1797624000700}"#,
            #"{"type":"turn.ended","agentId":"agent-1","reason":"completed","time":1797624000800}"#,
        ].joined(separator: "\n")
    }

    func test_ONR187_kimiSubagentsAreTheAgentsBesideMain() {
        let dir = root + "/sessions/wd_x/session_1"
        write(root + "/session_index.jsonl",
              #"{"sessionId":"session_1","sessionDir":"\#(dir)","workDir":"/x"}"#)
        write(dir + "/agents/main/wire.jsonl", #"{"type":"metadata","created_at":1797623990000}"#)
        write(dir + "/agents/agent-1/wire.jsonl", kimiWire)
        XCTAssertEqual(KimiSubagents.sessionDir(index: root + "/session_index.jsonl", sessionId: "session_1"), dir)

        let now = Date(timeIntervalSince1970: 1797624100)
        let subs = KimiSubagents.subagents(sessionDir: dir, sessionId: "s1", now: now, read: read, modified: { _ in now })
        XCTAssertEqual(subs.map(\.id), ["kimi:agent-1"], "main is the lead, not a subagent")
        let s = subs[0]
        XCTAssertEqual(s.name, "Kimi explore"); XCTAssertEqual(s.model, "kimi-code/k3.1-pro")
        XCTAssertEqual(s.asked, "List the test folders"); XCTAssertEqual(s.tokens, 1050)
        XCTAssertEqual(s.lastText, "Two: app/Tests and ui/tests.")
        XCTAssertEqual(s.ended, Date(timeIntervalSince1970: 1797624000.8)); XCTAssertEqual(s.status, .done)
    }

    func test_ONR187_kimiStream() {
        let lines = SubagentStream.lines(jsonl: kimiWire)
        XCTAssertEqual(lines.map(\.kind), [.asked, .tool, .result, .said])
        XCTAssertEqual(lines[1].text, "Glob(**/tests)")
        XCTAssertFalse(lines.contains { $0.text.contains("secret") }, "thinking is not shown")
    }

    /// A real Kimi subagent on this Mac, when there is one: it parses into a named, finished subagent with its own lines.
    func test_ONR187_aRealKimiSubagentParses() throws {
        let sessions = NSHomeDirectory() + "/.kimi-code/sessions"
        let fm = FileManager.default
        guard let e = fm.enumerator(atPath: sessions) else { throw XCTSkip("no Kimi sessions on this machine") }
        var found: String?
        for case let p as String in e where p.hasSuffix("agents/agent-1/wire.jsonl") { found = sessions + "/" + p; break }
        guard let wire = found else { throw XCTSkip("no Kimi subagent on this machine") }
        let sessionDir = ((wire as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent
        let dir = (sessionDir as NSString).deletingLastPathComponent
        let subs = KimiSubagents.subagents(sessionDir: dir, sessionId: "real", now: Date(), read: read,
                                           modified: { (try? fm.attributesOfItem(atPath: $0))?[.modificationDate] as? Date })
        XCTAssertFalse(subs.isEmpty)
        XCTAssertTrue(subs.allSatisfy { !$0.asked.isEmpty && $0.transcript != nil }, subs.map(\.name).joined(separator: ", "))
        XCTAssertGreaterThan(SubagentStream.lines(jsonl: read(subs[0].transcript!)).count, 3)
    }

    func test_ONR187_claudeLinesAreNotMistakenForKimi() {
        let claude = #"{"type":"assistant","agentId":"a1","isSidechain":true,"timestamp":"2026-12-18T18:00:00.000Z","message":{"role":"assistant","content":[{"type":"text","text":"hello"}]}}"#
        XCTAssertEqual(SubagentStream.lines(jsonl: claude).map(\.kind), [.said])
    }
}

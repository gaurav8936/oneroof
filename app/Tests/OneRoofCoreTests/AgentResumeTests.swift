import XCTest
@testable import OneRoofCore

/// ONR-80 · Resume for every agent: an older session of any agent that can continue a conversation is resumed, the
/// conversation found in the agent's own records by folder and start time.
final class AgentResumeTests: XCTestCase {
    private let launched = Date(timeIntervalSince1970: 1_800_000_000)
    private func rec(_ id: String, _ folder: String?, _ dt: TimeInterval) -> AgentResume.Record {
        .init(id: id, folder: folder, started: launched.addingTimeInterval(dt))
    }

    func test_ONR80_match_sameFolderClosestAfterLaunch() {
        let rs = [rec("before", "/p", -120), rec("other-folder", "/q", 5), rec("mine", "/p", 8), rec("later", "/p", 400), rec("too-late", "/p", 900)]
        XCTAssertEqual(AgentResume.match(rs, folder: "/p", launchedAt: launched), "mine")
        XCTAssertNil(AgentResume.match([rec("x", "/p", 700)], folder: "/p", launchedAt: launched), "outside 10 minutes")
        XCTAssertEqual(AgentResume.match([rec("agy", nil, 30)], folder: "/p", launchedAt: launched), "agy", "no folder recorded: time decides")
        XCTAssertNil(AgentResume.match([], folder: "/p", launchedAt: launched))
    }

    func test_ONR80_args_perAgent() {
        XCTAssertEqual(AgentResume.args(.codex, id: "c1", existing: ["--yolo"]), ["resume", "c1", "--yolo"])
        XCTAssertEqual(AgentResume.args(.kimi, id: "session_k", existing: ["--continue", "--yolo"]), ["--session", "session_k", "--yolo"])
        XCTAssertEqual(AgentResume.args(.agy, id: "a1", existing: ["--conversation", "old", "--mode", "auto"]), ["--conversation", "a1", "--mode", "auto"])
        XCTAssertEqual(AgentResume.args(.gemini, id: nil, existing: ["-r", "3", "--yolo"]), ["--resume", "latest", "--yolo"])
        XCTAssertNil(AgentResume.args(.codex, id: nil, existing: []), "no conversation found: nothing to resume")
        XCTAssertNil(AgentResume.args(.opencode, id: "x", existing: []))
        XCTAssertEqual(AgentResume.args(.claude, id: "u", existing: []), ClaudeResume.args([], sessionId: "u"))
    }

    func test_ONR80_catalog_everyAgentThatCanResumeOffersResume() {
        func row(_ a: AgentKind, conversation: String? = nil) -> Session {
            var s = Session(name: "x", agent: a, repoPath: "/p", lifecycle: .idle)
            s.launchedAt = launched; s.conversationId = conversation
            return s
        }
        for a in [AgentKind.codex, .kimi, .agy, .gemini] {
            let r = SessionCatalog.resume(for: row(a), state: .history)
            XCTAssertEqual(r, .agent(a.displayName), "\(a)")
            XCTAssertEqual(r.buttonTitle, "Resume")
        }
        XCTAssertEqual(SessionCatalog.resume(for: row(.claude, conversation: "u"), state: .history), .claude(id: "u"))
        XCTAssertEqual(SessionCatalog.resume(for: row(.claude), state: .history), .agent("Claude"),
                       "a Claude row with no saved id looks for its conversation instead of saying it can't")
        for a in [AgentKind.opencode, .goose] {
            let r = SessionCatalog.resume(for: row(a), state: .history)
            XCTAssertEqual(r, .unsupported(agent: a.displayName))
            XCTAssertTrue(r.why?.contains("start fresh") == true, r.why ?? "")
        }
        XCTAssertEqual(SessionCatalog.resume(for: row(.shell), state: .history), .terminal)
    }

    func test_ONR80_records_readFromEachCLIsFiles() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("home-" + UUID().uuidString).path
        defer { try? FileManager.default.removeItem(atPath: home) }
        let fm = FileManager.default
        // Claude: <home>/.claude/projects/<mangled folder>/<id>.jsonl
        let proj = home + "/.claude/projects/" + Workspace.mangle("/w/repo")
        try fm.createDirectory(atPath: proj, withIntermediateDirectories: true)
        fm.createFile(atPath: proj + "/aaaa-1111.jsonl", contents: Data("{}\n".utf8))
        XCTAssertEqual(AgentResume.claudeRecords(folder: "/w/repo", homes: AgentResume.claudeHomes(home: home)).map(\.id), ["aaaa-1111"])
        // Kimi: session_index.jsonl
        let kimi = home + "/.kimi-code"; let sdir = kimi + "/sessions/wd/session_k1"
        try fm.createDirectory(atPath: sdir, withIntermediateDirectories: true)
        try Data((#"{"sessionId":"session_k1","sessionDir":"\#(sdir)","workDir":"/w/repo"}"# + "\n").utf8).write(to: URL(fileURLWithPath: kimi + "/session_index.jsonl"))
        let k = AgentResume.kimiRecords(index: kimi + "/session_index.jsonl")
        XCTAssertEqual(k.map(\.id), ["session_k1"]); XCTAssertEqual(k.first?.folder, "/w/repo")
        // Antigravity: <id>.db
        let conv = home + "/.gemini/antigravity-cli/conversations"
        try fm.createDirectory(atPath: conv, withIntermediateDirectories: true)
        fm.createFile(atPath: conv + "/bbbb-2222.db", contents: Data())
        XCTAssertEqual(AgentResume.agyRecords(home: home).map(\.id), ["bbbb-2222"])
        // All found for a session launched just now in that folder.
        let now = Date().addingTimeInterval(-2)
        XCTAssertEqual(AgentResume.find(.claude, folder: "/w/repo", launchedAt: now, home: home), "aaaa-1111")
        XCTAssertEqual(AgentResume.find(.kimi, folder: "/w/repo", launchedAt: now, home: home), "session_k1")
        XCTAssertEqual(AgentResume.find(.agy, folder: "/w/repo", launchedAt: now, home: home), "bbbb-2222")
        XCTAssertNil(AgentResume.find(.kimi, folder: "/elsewhere", launchedAt: now, home: home))
    }

    // MARK: review R1

    func test_ONR80_R1_2_4_aConversationGoesToTheSessionClosestToIt() {
        let rs = [rec("first", "/p", 3), rec("second", "/p", 305)]
        let other = AgentResume.Launch(folder: "/p", at: launched.addingTimeInterval(300))
        XCTAssertEqual(AgentResume.pick(rs, folder: "/p", launchedAt: launched, others: [other]), "first")
        XCTAssertEqual(AgentResume.pick(rs, folder: "/p", launchedAt: launched.addingTimeInterval(300), others: [.init(folder: "/p", at: launched)]),
                       "second", "the 10:05 session gets the 10:05 conversation, not the 10:00 one")
        // A record that names no folder (Antigravity) is claimed by whichever session, anywhere, is closest.
        let agy = [rec("a", nil, 50)]
        XCTAssertNil(AgentResume.pick(agy, folder: "/p", launchedAt: launched, others: [.init(folder: "/elsewhere", at: launched.addingTimeInterval(45))]))
        XCTAssertNil(AgentResume.pick([rec("late", nil, 200)], folder: "/p", launchedAt: launched, others: [], window: 120), "2-minute window")
        XCTAssertEqual(AgentResume.pick(agy, folder: "/p", launchedAt: launched, others: [], window: 120), "a")
    }

    func test_ONR80_R1_5_codexResumeReplacesTheOldPair() {
        XCTAssertEqual(AgentResume.args(.codex, id: "new", existing: ["resume", "old", "--yolo"]), ["resume", "new", "--yolo"])
        XCTAssertEqual(AgentResume.args(.codex, id: "new", existing: ["resume", "--yolo"]), ["resume", "new", "--yolo"])
    }

    func test_ONR80_R1_3_onlyTheSeatsOwnHome() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("home-" + UUID().uuidString).path
        defer { try? FileManager.default.removeItem(atPath: home) }
        let proj = home + "/.claude-2/projects/" + Workspace.mangle("/w/repo")
        try FileManager.default.createDirectory(atPath: proj, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: proj + "/seat2-conv.jsonl", contents: Data("{}\n".utf8))
        let now = Date().addingTimeInterval(-2)
        XCTAssertNil(AgentResume.find(.claude, folder: "/w/repo", launchedAt: now, number: 1, home: home), "seat 1 never sees seat 2's")
        XCTAssertEqual(AgentResume.find(.claude, folder: "/w/repo", launchedAt: now, number: 2, home: home), "seat2-conv")
    }

    // MARK: review R2

    func test_ONR80_R2_1_codexHeaderLongerThan16KB() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("cx-" + UUID().uuidString).path
        defer { try? FileManager.default.removeItem(atPath: home) }
        let at = Date(timeIntervalSince1970: 1_800_000_000)
        let c = Calendar(identifier: .gregorian).dateComponents(in: .current, from: at)
        let dir = home + String(format: "/sessions/%04d/%02d/%02d", c.year!, c.month!, c.day!)
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let meta = #"{"type":"session_meta","payload":{"id":"big-1","cwd":"/p","timestamp":"\#(f.string(from: at.addingTimeInterval(4)))","instructions":"\#(String(repeating: "x", count: 30_000))"}}"#
        try Data((meta + "\n{}\n").utf8).write(to: URL(fileURLWithPath: dir + "/rollout-1.jsonl"))
        XCTAssertEqual(AgentResume.codexRecords(home: home, around: at).map(\.id), ["big-1"], "a 30 KB first line still parses")
    }

    func test_ONR80_R2_3_tiesAreNotOwnership() {
        let r = [rec("x", "/p", 10)]
        XCTAssertNil(AgentResume.pick(r, folder: "/p", launchedAt: launched, others: [.init(folder: "/p", at: launched.addingTimeInterval(20))]),
                     "another launch exactly as close")
        XCTAssertNil(AgentResume.pick([rec("a", "/p", 10), rec("b", "/p", -5 + 15 - 10 + 10)], folder: "/p", launchedAt: launched, others: []),
                     "two records equally close")
    }

    func test_ONR80_R3_2_sameAnswerWhateverTheOrder() {
        let rs = [rec("minus", "/p", -2), rec("plus", "/p", 2)]
        let rival = [AgentResume.Launch(folder: "/p", at: launched.addingTimeInterval(-3))]
        let a = AgentResume.pick(rs, folder: "/p", launchedAt: launched, others: rival)
        let b = AgentResume.pick(rs.reversed(), folder: "/p", launchedAt: launched, others: rival)
        XCTAssertEqual(a, b); XCTAssertEqual(a, "plus", "the -2 s record is the rival's; +2 s is this launch's")
    }

    // MARK: One Roof review R3

    func test_R3_2_aContradictingClaudeTranscriptIsNeverTaken() {
        var s = Session(name: "A", agent: .claude, repoPath: "/p", openingMessage: "Fix the login page please", lifecycle: .idle)
        s.launchedAt = launched
        let other = ConversationBackfill.Candidate(id: "B-conv", path: "/x/B.jsonl", firstAt: launched.addingTimeInterval(5), firstAsked: "Write a poem")
        XCTAssertEqual(ConversationBackfill.match(s, [other]), .none, "another session's transcript, five seconds later")
        let mine = ConversationBackfill.Candidate(id: "A-conv", path: "/x/A.jsonl", firstAt: launched.addingTimeInterval(5), firstAsked: "Fix the login page please")
        XCTAssertEqual(ConversationBackfill.match(s, [other, mine]), .found(mine))
    }

    func test_R3_4_backfillLooksOnlyInTheRowsAccount() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("h-" + UUID().uuidString).path
        defer { try? FileManager.default.removeItem(atPath: home) }
        for d in [".claude/projects", ".claude-2/projects"] { try FileManager.default.createDirectory(atPath: home + "/" + d, withIntermediateDirectories: true) }
        var s1 = Session(name: "x", agent: .claude, account: "Claude1", repoPath: "/p", lifecycle: .idle); s1.launchedAt = launched
        var s2 = s1; s2.account = "Claude2"
        XCTAssertEqual(ConversationBackfill.accountDirs(for: s1, home: home), [home + "/.claude"])
        XCTAssertEqual(ConversationBackfill.accountDirs(for: s2, home: home), [home + "/.claude-2"])
    }

    func test_R6_1_geminiMatchesOnlyInItsOwnProject() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("g-" + UUID().uuidString).path
        defer { try? FileManager.default.removeItem(atPath: home) }
        let g = home + "/.gemini"
        try FileManager.default.createDirectory(atPath: g + "/tmp/mine/chats", withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: g + "/tmp/other/chats", withIntermediateDirectories: true)
        try Data(#"{"projects":{"/w/mine":"mine","/w/other":"other"}}"#.utf8).write(to: URL(fileURLWithPath: g + "/projects.json"))
        let now = Date()
        func refuses(_ after: TimeInterval, _ folder: String = "/w/mine") -> Bool {
            AgentResume.geminiNewerConversation(after: now.addingTimeInterval(after), number: 1, folder: folder, home: home)
        }
        // Another project's chat alone never authorizes resume.
        FileManager.default.createFile(atPath: g + "/tmp/other/chats/o1.json", contents: Data("{}".utf8))
        XCTAssertTrue(refuses(-20), "no chat in the selected project")
        // A valid sole match in the selected project resumes, whatever other projects hold.
        FileManager.default.createFile(atPath: g + "/tmp/mine/chats/m1.json", contents: Data("{}".utf8))
        XCTAssertFalse(refuses(-20))
        XCTAssertTrue(refuses(-3600), "a sole chat begun an hour after the launch is not this session's")
        // A newer competing chat in the selected project blocks it.
        FileManager.default.createFile(atPath: g + "/tmp/mine/chats/m2.json", contents: Data("{}".utf8))
        XCTAssertTrue(refuses(-20))
        XCTAssertTrue(refuses(-20, "/w/unknown"), "a folder Gemini has no project for")
    }
}

import XCTest
@testable import OneRoofCore

/// LAB-2921 · resume after a restart: who is offered, how each comes back, Full → Manual, Codex conversation lookup.
final class RebootResumeTests: XCTestCase {
    private func session(_ name: String, agent: AgentKind, runtime: String?, mode: PermissionMode? = .manual,
                         args: [String] = [], conversation: String? = nil) -> Session {
        var s = Session(name: name, agent: agent, repoPath: "/r/" + name)
        s.runtimeId = runtime
        s.permissionMode = mode
        s.agentArgs = args
        s.conversationId = conversation
        s.lifecycle = .idle
        return s
    }

    func testOnlySessionsLiveBeforeAnEarlierBootAreOffered() {
        let a = session("a", agent: .claude, runtime: "a1", conversation: "c-a")
        let b = session("b", agent: .codex, runtime: "b1")
        let closed = session("closed", agent: .claude, runtime: "z9", conversation: "c-z")   // not in the snapshot
        let shell = session("sh", agent: .shell, runtime: "s1")
        let snap = RebootResume.LiveSnapshot(bootTime: 100, ids: ["a1", "b1", "s1"])
        let found = RebootResume.candidates(snapshot: snap, bootTime: 200, sessions: [a, b, closed, shell], liveIds: [],
                                            codexConversation: { _ in "x-b" })
        XCTAssertEqual(Set(found.map(\.name)), ["a", "b"], "a closed session and a plain shell are not offered")
        XCTAssertEqual(found.first { $0.name == "a" }?.how, .claude(conversation: "c-a"))
        XCTAssertEqual(found.first { $0.name == "b" }?.how, .codex(conversation: "x-b"))
    }

    func testSameBootOffersNothingAndAStillLiveSessionIsSkipped() {
        let a = session("a", agent: .claude, runtime: "a1", conversation: "c")
        let snap = RebootResume.LiveSnapshot(bootTime: 100, ids: ["a1"])
        XCTAssertTrue(RebootResume.candidates(snapshot: snap, bootTime: 100.4, sessions: [a], liveIds: []).isEmpty,
                      "roofd restarting keeps sessions; only a restart of the Mac offers")
        XCTAssertTrue(RebootResume.candidates(snapshot: snap, bootTime: 500, sessions: [a], liveIds: ["a1"]).isEmpty)
        XCTAssertTrue(RebootResume.candidates(snapshot: nil, bootTime: 500, sessions: [a], liveIds: []).isEmpty)
    }

    func testFullComesBackInManualUnlessKept() {
        let s = session("f", agent: .claude, runtime: "f1", mode: .full, args: ["--model", "opus"], conversation: "c-f")
        XCTAssertTrue(RebootResume.wasFull(s))
        let manual = RebootResume.resumed(s, how: .claude(conversation: "c-f"), keepFull: false)
        XCTAssertEqual(manual.permissionMode, .manual)
        XCTAssertFalse(manual.launchArgs.contains("--dangerously-skip-permissions"))
        XCTAssertEqual(Array(manual.agentArgs.suffix(2)), ["--resume", "c-f"])
        XCTAssertTrue(manual.agentArgs.contains("opus"), "other arguments are kept")
        let kept = RebootResume.resumed(s, how: .claude(conversation: "c-f"), keepFull: true)
        XCTAssertTrue(kept.launchArgs.contains("--dangerously-skip-permissions"))
    }

    func testExplicitSkipFlagsCountAsFullAndAreDropped() {
        let s = session("x", agent: .codex, runtime: "x1", mode: nil, args: ["--dangerously-bypass-approvals-and-sandbox", "-m", "gpt"])
        XCTAssertTrue(RebootResume.wasFull(s))
        let r = RebootResume.resumed(s, how: .codex(conversation: "id1"), keepFull: false)
        XCTAssertEqual(r.agentArgs, ["resume", "id1", "-m", "gpt"])
        XCTAssertEqual(r.permissionMode, .manual)
        XCTAssertTrue(r.launchArgs.contains("on-request"), "Manual's flags are added at launch")
    }

    func testOpeningMessageIsNeverSentAgain() {
        var s = session("o", agent: .claude, runtime: "o1", conversation: "c")
        s.openingMessage = "do the thing"
        XCTAssertEqual(RebootResume.resumed(s, how: .fresh, keepFull: false).openingMessage, "")
    }

    func testCodexConversationIsFoundByFolderAndStart() throws {
        let home = NSTemporaryDirectory() + "codex-home-\(UUID().uuidString.prefix(6))"
        let day = home + "/sessions/2026/12/09"
        try FileManager.default.createDirectory(atPath: day, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: home) }
        func write(_ name: String, id: String, ts: String, cwd: String) throws {
            let line = #"{"timestamp":"x","type":"session_meta","payload":{"id":"\#(id)","timestamp":"\#(ts)","cwd":"\#(cwd)"}}"#
            try (line + "\n{}\n").write(toFile: day + "/rollout-" + name + ".jsonl", atomically: true, encoding: .utf8)
        }
        try write("a", id: "right", ts: "2026-12-09T18:00:10.000Z", cwd: "/r/x")
        try write("b", id: "other-folder", ts: "2026-12-09T18:00:12.000Z", cwd: "/r/y")
        try write("c", id: "too-late", ts: "2026-12-09T19:30:00.000Z", cwd: "/r/x")
        let launched = ISO8601DateFormatter().date(from: "2026-12-09T18:00:05Z")!
        XCTAssertEqual(RebootResume.codexConversation(cwd: "/r/x", launchedAt: launched, homes: [home]), "right")
    }

    func testSnapshotRoundTrips() {
        let url = URL(fileURLWithPath: NSTemporaryDirectory() + "live-\(UUID().uuidString.prefix(6)).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let s = RebootResume.LiveSnapshot(bootTime: 42.5, ids: ["b", "a"])
        RebootResume.save(s, to: url)
        XCTAssertEqual(RebootResume.load(url), s)
        XCTAssertGreaterThan(RebootResume.bootTime(), 0)
    }
}

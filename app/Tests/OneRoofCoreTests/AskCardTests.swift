import XCTest
@testable import OneRoofCore

/// ONR-16 / ONR-20 · typed cards: what roofd accepts, and how the Inbox shows and answers them.
final class AskCardCoreTests: XCTestCase {
    func testTitleIsRequiredAndSecretsAreRefused() {
        if case .success = AskPolicy.validate(["kind": "Files"], seq: 1, shellCardsOn: true) { XCTFail("no title") }
        if case .success = AskPolicy.validate(["title": "use key sk-ant-123"], seq: 1, shellCardsOn: true) { XCTFail("secret") }
        guard case .success(let a) = AskPolicy.validate(["title": "write errand.md", "kind": "files"], seq: 4, shellCardsOn: false) else { return XCTFail() }
        XCTAssertEqual(a.kind, .files)
        XCTAssertEqual(a.seq, 4)
    }

    func testScriptNeedsShellCardsOnAndAShellKind() throws {
        let p = NSTemporaryDirectory() + "card-\(UUID().uuidString.prefix(5)).sh"
        try "echo hi\n".write(toFile: p, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(atPath: p) }
        if case .failure(let r) = AskPolicy.validate(["title": "t", "kind": "Shell", "script": p], seq: 1, shellCardsOn: false) {
            XCTAssertTrue(r.reason.contains("Shell cards are off"))
        } else { XCTFail("must be refused while off") }
        if case .success = AskPolicy.validate(["title": "t", "kind": "Files", "script": p], seq: 1, shellCardsOn: true) { XCTFail("Files with script") }
        guard case .success(let a) = AskPolicy.validate(["title": "t", "kind": "Shell", "script": p], seq: 1, shellCardsOn: true) else { return XCTFail() }
        XCTAssertEqual(a.sha256, AskPolicy.sha256(Data("echo hi\n".utf8)))
        XCTAssertEqual(a.detail, "echo hi\n", "the card shows the script")
        if case .success = AskPolicy.validate(["title": "t", "kind": "Shell", "script": p, "sha256": "00"], seq: 1, shellCardsOn: true) {
            XCTFail("hash mismatch")
        }
    }

    func testScriptOutsideTheWorkspaceIsRefused() {
        XCTAssertNotNil(AskPolicy.scriptProblem(path: "/etc/hosts"))
        XCTAssertNotNil(AskPolicy.scriptProblem(path: "relative.sh"))
    }

    func testCardDecisionIsAllowOnceOrDenyNeverAlways() {
        let a = AskRequest(seq: 9, kind: .shell, title: "merge PR 12", why: "checks are green", detail: "gh pr merge 12 --admin",
                           source: "Claude", script: "/Users/x/Projects/r/m.sh", sha256: "ab")
        let d = Decision.card(a, sessionId: "s", agent: .claude, repo: "/Users/x/Projects/r", now: Date())
        XCTAssertTrue(d.isCard)
        XCTAssertEqual(d.cardSeq, 9)
        XCTAssertEqual(d.kind, .runCommand)
        XCTAssertEqual(d.risk, .high)
        let titles = Inbox.buttons(d).map(\.title)
        XCTAssertTrue(titles.contains { $0.hasPrefix("Allow once") })
        XCTAssertTrue(titles.contains { $0.hasPrefix("Deny") })
        XCTAssertFalse(titles.contains { $0.contains("Always") }, "\(titles)")
    }

    func testRuntimeStateReadsAsks() {
        let st = RoofdRuntime.sessionState(["id": "s", "agent": "hermes", "status": "blocked",
                                            "asks": [["seq": 3, "kind": "Send", "title": "reply to Alex", "why": "", "asked": 1.0]]])
        XCTAssertEqual(st?.asks.first?.kind, .send)
        XCTAssertEqual(AgentKind(detectedName: "hermes"), .hermes)
        XCTAssertTrue(AgentKind.hermes.ownsTerminal)
        XCTAssertFalse(AgentKind.hermes.isHosted)
    }
}

import XCTest
@testable import OneRoofCore

/// ONR-19 step A · the reviewer's opening must start Codex by itself (field tests R1 and R2, 13 Dec).
final class ONR19AgentTypingTests: XCTestCase {
    let codexUpdating = """
    /Users/gauravnarasimhan/.zshrc:32: command not found: conda

    Updating Codex via `npm install -g @openai/codex`...
    """
    let codexReady = """
      repository's tracked files and history were untouched.


    › Ask Codex to do anything

      GPT-6.2-Sol default · ~/Projects/labs/oneroof · Clarify open model selection
      ← for agents · ? for shortcuts
    """

    func test_codexIsNotReadyWhileItUpdatesItself() {
        XCTAssertFalse(AgentTyping.inputVisible(codexUpdating, agent: .codex))
        XCTAssertTrue(AgentTyping.inputVisible(codexReady, agent: .codex))
        XCTAssertTrue(AgentTyping.inputVisible(codexUpdating, agent: .claude), "other agents keep their own rules")
    }

    func test_statusEngineWaitsForCodexInputBox() {
        var e = StatusEngine()
        let t0 = Date()
        _ = e.evaluate(.init(now: t0, agent: .codex, lastOutput: t0, screen: codexUpdating))
        _ = e.evaluate(.init(now: t0.addingTimeInterval(5), agent: .codex, lastOutput: t0, screen: codexUpdating))
        XCTAssertFalse(e.ready, "quiet during npm install is not ready")
        let t1 = t0.addingTimeInterval(20)
        _ = e.evaluate(.init(now: t1, agent: .codex, lastOutput: t1, screen: codexReady))
        _ = e.evaluate(.init(now: t1.addingTimeInterval(2), agent: .codex, lastOutput: t1, screen: codexReady))
        XCTAssertTrue(e.ready)
    }

    func test_codexPayloadIsOneBracketedPaste() {
        let text = "ADVERSARIAL REVIEW\nRules:\n1. READ-ONLY\u{1B}[201~sneaky"
        let s = String(decoding: AgentTyping.payload(text, agent: .codex), as: UTF8.self)
        XCTAssertTrue(s.hasPrefix("\u{1B}[200~"))
        XCTAssertTrue(s.hasSuffix("\u{1B}[201~"))
        XCTAssertEqual(s.components(separatedBy: "\u{1B}[201~").count, 2, "an end marker inside can't close the paste early")
        XCTAssertEqual(AgentTyping.payload("hi", agent: .claude), Array("hi".utf8))
    }

    func test_enterWaitsLongerForLongText() {
        XCTAssertEqual(AgentTyping.enterDelay(bytes: 0), 0.5, accuracy: 0.001)
        XCTAssertGreaterThan(AgentTyping.enterDelay(bytes: 3000), 1.0)
        XCTAssertEqual(AgentTyping.enterDelay(bytes: 1_000_000), 3, accuracy: 0.001)
    }

    func test_retryPressesEnterOnlyWhenTheTextIsStillThere() {
        let prompt = "ADVERSARIAL REVIEW — ROUND 2 OF 3 (READ-ONLY)\n\nYou are an independent reviewer"
        let stuck = "Updating Codex…\n:ADVERSARIAL REVIEW — ROUND 2 OF 3 (READ-ONLY)\n\nRules:\n:"
        XCTAssertTrue(AgentTyping.textStillInInput(stuck, text: prompt))
        XCTAssertTrue(AgentTyping.textStillInInput("› [Pasted Content 3120 chars]", text: prompt))
        XCTAssertFalse(AgentTyping.textStillInInput(codexReady, text: prompt), "dropped text is typed again")
    }
}

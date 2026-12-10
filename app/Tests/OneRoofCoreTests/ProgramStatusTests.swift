import XCTest
@testable import OneRoofCore

/// LAB-2922 · OSC 7501 (Program Status Protocol rev 0.4): parse, limits, streaming scan, records, StatusEngine.
final class ProgramStatusTests: XCTestCase {
    private func b64(_ s: String) -> String { Data(s.utf8).base64EncodedString() }
    private func report(_ body: String) -> ProgramStatusRecord? {
        if case .report(let r)? = ProgramStatus.parse(body) { return r }
        return nil
    }

    // MARK: Parse

    func testSpecExampleIsBlockedOnPermissionWithMessage() {
        let r = report("state=blocked:kind=permission:app=terraform:msg=QXBwbHkgMyB0byBhZGQsIDEgdG8gY2hhbmdlLCAwIHRvIGRlc3Ryb3k/")
        XCTAssertEqual(r?.state, .blocked)
        XCTAssertEqual(r?.kind, .permission)
        XCTAssertEqual(r?.app, "terraform")
        XCTAssertEqual(r?.message, "Apply 3 to add, 1 to change, 0 to destroy?")
    }

    func testQueryAndClear() {
        XCTAssertEqual(ProgramStatus.parse("?"), .query)
        XCTAssertEqual(ProgramStatus.parse("state=clear"), .clear(id: nil))
        XCTAssertEqual(ProgramStatus.parse("state=clear:id=build"), .clear(id: "build"))
    }

    func testStateIsRequiredAndUnknownStatesAreIgnored() {
        XCTAssertNil(ProgramStatus.parse("app=x"))
        XCTAssertNil(ProgramStatus.parse("state=sleeping"), "a later state never turns into idle")
    }

    func testMalformedPairsAreSkippedAndLastValueWins() {
        let r = report("state=working:nonsense:=x:progress=10:progress=42:future=ok")
        XCTAssertEqual(r?.state, .working)
        XCTAssertEqual(r?.progress, 42)
    }

    func testKindOnlyWithBlockedAndProgressOnlyWithWorkingOrBlocked() {
        XCTAssertNil(report("state=idle:kind=permission:progress=50")?.kind)
        XCTAssertNil(report("state=done:progress=50")?.progress)
        XCTAssertNil(report("state=working:progress=101")?.progress)
        XCTAssertEqual(report("state=blocked:kind=auth:progress=7")?.progress, 7)
    }

    func testCodexShape() {
        // From the Codex binary's strings (R0): `]7501;state=` `:app=codex` `:kind=`.
        let r = report("state=blocked:app=codex:kind=question:msg=" + b64("Which branch?"))
        XCTAssertEqual(r?.app, "codex")
        XCTAssertEqual(r?.kind, .question)
        XCTAssertEqual(r?.message, "Which branch?")
    }

    func testLimitsDiscardTheWholeReport() {
        XCTAssertNil(ProgramStatus.parse("state=working:msg=" + b64(String(repeating: "x", count: 2100))), "msg over 2048 decoded")
        XCTAssertNil(ProgramStatus.parse("state=working:app=" + String(repeating: "a", count: 33)))
        XCTAssertNil(ProgramStatus.parse("state=working:msg=" + b64("two\nlines")), "control characters discard it")
        XCTAssertNil(report("state=working:msg=%%%")?.message, "a byte outside the value set: that pair is skipped")
        XCTAssertNil(ProgramStatus.parse("state=working:id=a//b"), "a bad id never falls back to the root record")
        XCTAssertNil(ProgramStatus.parse("state=working:id=" + Array(repeating: "a", count: 9).joined(separator: "/")))
    }

    func testBase64PaddingIsOptional() {
        let full = b64("ok!"), bare = full.replacingOccurrences(of: "=", with: "")
        XCTAssertEqual(report("state=done:msg=" + bare)?.message, "ok!")
    }

    // MARK: Scanner

    func testScannerFindsReportsSplitAcrossReadsWithEitherTerminator() {
        var s = ProgramStatusScanner()
        let seq = Array("text\u{1B}]7501;state=working:progress=5\u{07}more\u{1B}]7501;state=done\u{1B}\\".utf8)
        var events: [ProgramStatusScanner.Event] = []
        for chunk in stride(from: 0, to: seq.count, by: 3) { events += s.feed(seq[chunk..<min(chunk + 3, seq.count)]) }
        XCTAssertEqual(events, [.status("state=working:progress=5"), .status("state=done")])
    }

    func testScannerIgnoresOtherOSCsAndSeesPromptStartAndReset() {
        var s = ProgramStatusScanner()
        let e = s.feed(Array("\u{1B}]0;title\u{07}\u{1B}]7;file:///tmp\u{07}\u{1B}]133;A\u{07}\u{1B}]133;B\u{07}\u{1B}c\u{1B}]750;x\u{07}".utf8))
        XCTAssertEqual(e, [.promptStart, .reset])
    }

    func testScannerDropsAnOversizedBodyAndRecovers() {
        var s = ProgramStatusScanner()
        let big = "\u{1B}]7501;state=working:msg=" + String(repeating: "A", count: 5000) + "\u{07}"
        XCTAssertEqual(s.feed(Array(big.utf8)), [])
        XCTAssertEqual(s.feed(Array("\u{1B}]7501;state=idle\u{07}".utf8)), [.status("state=idle")])
    }

    // MARK: Records

    func testEachReportReplacesItsRecordAndClearRemovesChildren() {
        var r = ProgramStatusRecords()
        r.apply(ProgramStatus.parse("state=working:app=cargo")!)
        r.apply(ProgramStatus.parse("state=working:id=build")!)
        r.apply(ProgramStatus.parse("state=working:id=build/test")!)
        XCTAssertEqual(r.count, 3)
        r.apply(ProgramStatus.parse("state=idle")!)
        XCTAssertNil(r.root?.app, "a key missing from the report is missing from the record")
        r.apply(ProgramStatus.parse("state=clear:id=build")!)
        XCTAssertEqual(r.count, 1)
        r.apply(ProgramStatus.parse("state=clear")!)
        XCTAssertTrue(r.isEmpty)
    }

    func testBlockedChildWinsOverIdleRoot() {
        var r = ProgramStatusRecords()
        r.apply(ProgramStatus.parse("state=idle")!)
        r.apply(ProgramStatus.parse("state=blocked:id=worker:kind=permission")!)
        XCTAssertEqual(r.effective?.state, .blocked)
    }

    func testPromptOrExitDropsWorkingAndBlockedButKeepsDone() {
        var r = ProgramStatusRecords()
        r.apply(ProgramStatus.parse("state=working:id=a")!)
        r.apply(ProgramStatus.parse("state=done:id=b")!)
        r.dropTransient()
        XCTAssertEqual(r.effective?.state, .done)
        r.dropFinished()
        XCTAssertTrue(r.isEmpty)
    }

    func testRecordCapEvictsTheLeastRecentlyUpdated() {
        var r = ProgramStatusRecords()
        for i in 0..<ProgramStatusRecords.capacity { r.apply(ProgramStatus.parse("state=idle:id=r\(i)")!) }
        r.apply(ProgramStatus.parse("state=idle:id=r0")!)        // r0 touched again; r1 is now the oldest
        r.apply(ProgramStatus.parse("state=working:id=new")!)
        XCTAssertEqual(r.count, ProgramStatusRecords.capacity)
    }

    // MARK: StatusEngine

    func testProgramReportBeatsTheScreenAndClearingHandsBack() {
        var e = StatusEngine()
        let t0 = Date(timeIntervalSince1970: 1_000)
        e.evaluate(.init(now: t0, agent: .codex, lastOutput: t0, screen: ""))
        e.setProgram(ProgramStatusRecord(state: .blocked, kind: .question, message: "Which branch?"), at: t0)
        XCTAssertEqual(e.evaluate(.init(now: t0.addingTimeInterval(5), agent: .codex, lastOutput: t0, screen: "")), .blocked)
        XCTAssertEqual(e.question, "Which branch?")
        e.setProgram(ProgramStatusRecord(state: .working, progress: 40), at: t0)
        XCTAssertEqual(e.evaluate(.init(now: t0.addingTimeInterval(60), agent: .codex, lastOutput: t0, screen: "")), .working,
                       "quiet for a minute, but the program says it is working")
        XCTAssertNil(e.question)
        e.setProgram(nil, at: t0)
        XCTAssertNotEqual(e.evaluate(.init(now: t0.addingTimeInterval(61), agent: .codex, lastOutput: t0, screen: "")), .blocked)
    }

    func testAPlainShellGetsAStatusOnlyWhenItsProgramReports() {
        var e = StatusEngine()
        let t0 = Date(timeIntervalSince1970: 1_000)
        XCTAssertEqual(e.evaluate(.init(now: t0, agent: nil, lastOutput: t0, screen: "")), .unknown)
        e.setProgram(ProgramStatusRecord(state: .error, app: "make"), at: t0)
        XCTAssertEqual(e.evaluate(.init(now: t0, agent: nil, lastOutput: t0, screen: "")), .done)
    }

    // MARK: The app reads it

    func testRoofdInfoCarriesTheRecordForAgentsAndShells() {
        let program: [String: Any] = ["state": "working", "progress": 42, "app": "cargo", "msg": "Building"]
        let shell = RoofdRuntime.sessionState(["id": "s", "status": "working", "program": program])
        XCTAssertEqual(shell?.status, .working)
        XCTAssertEqual(shell?.program?.progress, 42)
        let plain = RoofdRuntime.sessionState(["id": "p", "status": "working"])
        XCTAssertEqual(plain?.status, .unknown, "a shell without a report keeps no status, as before")
        let agent = RoofdRuntime.sessionState(["id": "a", "agent": "codex", "status": "blocked",
                                               "program": ["state": "blocked", "kind": "question"]])
        XCTAssertEqual(agent?.program?.kind, .question)
    }
}

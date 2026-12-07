import XCTest
@testable import OneRoofCore

/// LAB-2501 · plug-in slots: a real model in place of a recording, off by default, labelled real.
final class EmulatorSlotsTests: XCTestCase {
    /// A fake model: a shell script that reads one JSON request and prints one JSON answer.
    func fakeModel(_ answer: String) throws -> String {
        let p = (NSTemporaryDirectory() as NSString).appendingPathComponent("fake-model-\(UUID().uuidString).sh")
        try "#!/bin/sh\nread line\necho '\(answer)'\n".write(toFile: p, atomically: true, encoding: .utf8)
        chmod(p, 0o755)
        return p
    }

    func testOffByDefaultAndChecksBeforeRunning() {
        XCTAssertEqual(Slot.off.kind, .off)
        XCTAssertFalse(Slot(kind: .command).problems(dataClasses: []).isEmpty)
        XCTAssertFalse(Slot(kind: .localFile, path: "/nope.gguf").problems(dataClasses: []).isEmpty)
        let hosted = Slot(kind: .hosted, provider: "anthropic", keyName: "k")
        XCTAssertTrue(hosted.problems(dataClasses: ["public"]).isEmpty)
        XCTAssertTrue(hosted.problems(dataClasses: ["confidential"]).first?.contains("may not") ?? false, "a hosted model never sees confidential data")
        XCTAssertFalse(hosted.problems(dataClasses: ["restricted"]).isEmpty)
    }

    func testACommandSlotAnswers() throws {
        let exe = try fakeModel(#"{"label":"material","score":0.9}"#)
        let r = SlotRunner().run(Slot(kind: .command, command: [exe]), role: "matcher", input: .object(["x": 1]))
        XCTAssertEqual(try r.get()["label"], "material")
    }

    func testACommandThatFailsSaysWhy() throws {
        let p = (NSTemporaryDirectory() as NSString).appendingPathComponent("bad-\(UUID().uuidString).sh")
        try "#!/bin/sh\necho oops >&2\nexit 3\n".write(toFile: p, atomically: true, encoding: .utf8)
        chmod(p, 0o755)
        guard case .failure(let e) = SlotRunner().run(Slot(kind: .command, command: [p]), role: "r", input: .null) else { return XCTFail() }
        XCTAssertTrue(e.message.contains("exited 3"), e.message)
        let slow = (NSTemporaryDirectory() as NSString).appendingPathComponent("slow-\(UUID().uuidString).sh")
        try "#!/bin/sh\nsleep 5\n".write(toFile: slow, atomically: true, encoding: .utf8)
        chmod(slow, 0o755)
        guard case .failure(let t) = SlotRunner().run(Slot(kind: .command, command: [slow], timeout: 0.5), role: "r", input: .null) else { return XCTFail() }
        XCTAssertTrue(t.message.contains("did not answer"), t.message)
    }

    func testAHostedSlotCallsTheProviderWithTheKeychainKey() throws {
        let runner = SlotRunner()
        runner.keyLookup = { $0 == "test-key" ? "sk-test" : nil }
        var sent: URLRequest?
        runner.transport = { req in
            sent = req
            return (200, Data(#"{"content":[{"type":"text","text":"Here: {\"text\": \"Three sentences.\"}"}]}"#.utf8))
        }
        let r = runner.run(Slot(kind: .hosted, provider: "anthropic", keyName: "test-key", model: "claude-haiku-4-5"), role: "interpreter", input: .object(["what": "x"]))
        XCTAssertEqual(try r.get()["text"], "Three sentences.")
        XCTAssertEqual(sent?.value(forHTTPHeaderField: "x-api-key"), "sk-test")
        XCTAssertEqual(sent?.url?.host, "api.anthropic.com")
        runner.keyLookup = { _ in nil }
        guard case .failure = runner.run(Slot(kind: .hosted, provider: "anthropic", keyName: "missing"), role: "r", input: .null) else { return XCTFail("no key, no call") }
    }

    func testALocalFileWithoutARunnerSaysSo() throws {
        let f = (NSTemporaryDirectory() as NSString).appendingPathComponent("m-\(UUID().uuidString).onnx")
        FileManager.default.createFile(atPath: f, contents: Data([1]))
        guard case .failure(let e) = SlotRunner().run(Slot(kind: .localFile, path: f), role: "matcher", input: .null) else { return XCTFail() }
        XCTAssertTrue(e.message.contains("runner not available"), e.message)
    }

    func testTheEmulatorUsesASlotAndLabelsItReal() throws {
        let p = try EmuMini.make()
        let e = EmulatorEngine(project: p)
        let exe = try fakeModel(#"{"text":"A real model wrote this."}"#)
        let put = e.handle(method: "PUT", path: "/emulator/slots/interpreter", body: .object(["kind": "command", "command": .array([.string(exe)]), "record": true]))
        XCTAssertEqual(put.status, 200)
        XCTAssertEqual(e.call("GET", "/emulator/status")["modes"]?["interpreter"], "plug-in · command")
        let r = e.call("POST", "/intake", .object(["channel": "rest", "text": "Compare the mini order", "attachments": .array([.object(["kind": "docket_pair", "ref": "mini"])])]))
        let c = e.call("POST", "/cases/\(r["case_id"]!.string!)/run")
        let interp = c["steps"]?.array.first { $0["role"] == "interpreter" }
        XCTAssertEqual(interp?["mode"], "real")
        XCTAssertEqual(c["warrant"]?["text"], "A real model wrote this.")
        // record: true kept it as a recording in the project.
        XCTAssertTrue((p.text("data/recordings/interpreter.jsonl") ?? "").contains("A real model wrote this."))
        // Off again: the next run is back on the template (no recording made before this one? there is one now: mock).
        _ = e.call("PUT", "/emulator/slots/interpreter", .object(["kind": "off"]))
        XCTAssertEqual(e.call("GET", "/emulator/status")["modes"]?["interpreter"], "mock")
    }

    func testAHostedSlotIsRefusedForAConfidentialRole() throws {
        let e = EmulatorEngine(project: try EmuMini.make())
        let r = e.handle(method: "PUT", path: "/emulator/slots/extractor", body: .object(["kind": "hosted", "provider": "anthropic", "keyName": "k"]))
        XCTAssertEqual(r.status, 422)
        XCTAssertTrue(r.json?["detail"]?.string?.contains("confidential") ?? false)
    }
}

/// LAB-2831 · A stopped persistent slot must leave nothing running behind it. Its stdout/stderr readability handlers
/// were left set when the LineProcess was already gone, so at EOF each one fired again and again on a GCD worker; with
/// enough of them the global pool was saturated and the next one-shot command slot (whose stdout was read on
/// DispatchQueue.global) never got a worker: "matcher-material.sh did not answer in 60 s" in the full suite only.
final class SlotStoppedProcessTests: XCTestCase {
    static func cpuSeconds() -> Double {
        var u = rusage(); getrusage(RUSAGE_SELF, &u)
        return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6
    }

    func testStoppedPersistentSlotsLeaveNothingSpinningAndAOneShotSlotStillAnswers() throws {
        let dir = NSTemporaryDirectory() + "lab2831-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let echo = dir + "/echo.sh"
        try "#!/bin/sh\nwhile read line; do echo '{\"ok\":1}'; done\n".write(toFile: echo, atomically: true, encoding: .utf8)
        chmod(echo, 0o755)
        // Enough stopped processes (two pipes each) to cover every CPU, as the MatcherV2 tests did before MixedModeTests.
        let n = max(4, ProcessInfo.processInfo.activeProcessorCount)
        for i in 0..<n {
            let runner = SlotRunner()
            var s = Slot(kind: .command, command: [echo, String(i)], timeout: 30)
            s.persistent = true
            XCTAssertEqual(try runner.run(s, role: "r", input: .object([:])).get()["ok"]?.double, 1)
        } // each runner's deinit stops its process; the pipes reach EOF with the LineProcess gone
        Thread.sleep(forTimeInterval: 1.0)
        let c0 = Self.cpuSeconds()
        Thread.sleep(forTimeInterval: 2.0)
        let idle = Self.cpuSeconds() - c0
        XCTAssertLessThan(idle, 1.0, "idle for 2 s after stopping \(n) persistent slots, the process used \(idle) s of CPU: handlers are spinning at EOF")

        let matcher = dir + "/matcher.sh"
        try "#!/bin/sh\ncat >/dev/null\necho '{\"a\":1}'\n".write(toFile: matcher, atomically: true, encoding: .utf8)
        chmod(matcher, 0o755)
        let t0 = Date()
        for _ in 0..<3 {
            let r = SlotRunner().run(Slot(kind: .command, command: [matcher], timeout: 20), role: "matcher", input: .object(["x": 1]))
            XCTAssertEqual(try r.get()["a"]?.double, 1)
        }
        XCTAssertLessThan(Date().timeIntervalSince(t0), 20, "three one-shot answers")
    }

    /// A one-shot command's answer must not depend on a free GCD worker: with the global pool held busy it still answers.
    func testAOneShotCommandAnswersWhileTheGlobalQueueIsSaturated() throws {
        let dir = NSTemporaryDirectory() + "lab2831b-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let matcher = dir + "/matcher.sh"
        try "#!/bin/sh\ncat >/dev/null\necho '{\"a\":1}'\n".write(toFile: matcher, atomically: true, encoding: .utf8)
        chmod(matcher, 0o755)
        // Hold far more blocked global workers than the pool will create (its limit is 64): queued work waits.
        let release = DispatchSemaphore(value: 0)
        let hold = 160
        for _ in 0..<hold { DispatchQueue.global().async { release.wait(); release.signal() } }
        defer { release.signal() }
        Thread.sleep(forTimeInterval: 0.5)
        let r = SlotRunner().run(Slot(kind: .command, command: [matcher], timeout: 15), role: "matcher", input: .object(["x": 1]))
        XCTAssertEqual(try r.get()["a"]?.double, 1, "\(r)")
    }
}

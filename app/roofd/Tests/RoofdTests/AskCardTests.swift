import Darwin
import OneRoofCore
import XCTest
@testable import roofd

/// ONR-16 / ONR-20 · `roofd ask`: a typed card waits in the holder (status blocked) until the owner answers it through
/// roofd; a Shell card's script runs only when Shell cards are on, only after Allow, and only if it is unchanged.
final class AskCardTests: XCTestCase {
    var dir = ""
    var daemon: Process?

    var roofd: String {
        Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("roofd").path
    }

    override func setUpWithError() throws {
        dir = "/tmp/roofd-ask-\(UUID().uuidString.prefix(6))"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        setenv("ROOFD_DIR", dir, 1)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: roofd)
        p.arguments = ["daemon"]
        p.environment = ProcessInfo.processInfo.environment.merging(["ROOFD_DIR": dir, "ROOFD_LINGER": "1"]) { $1 }
        try p.run()
        daemon = p
        for _ in 0..<50 where (try? Sock.request(Paths.control, ["method": "hello"], timeout: 1)) == nil { usleep(50_000) }
    }

    override func tearDown() {
        if let ids = try? Sock.request(Paths.control, ["method": "list"])["sessions"] as? [[String: Any]] {
            for s in ids { _ = try? Sock.request(Paths.control, ["method": "close", "params": ["id": s["id"] as? String ?? ""]]) }
        }
        daemon?.terminate()
        try? FileManager.default.removeItem(atPath: dir)
    }

    func call(_ m: String, _ p: [String: Any] = [:]) throws -> [String: Any] {
        try Sock.request(Paths.control, ["method": m, "params": p])
    }

    /// Starts a session that runs `roofd ask <args>` and prints RC=<exit code>; returns the queued card.
    func start(_ id: String, ask: String, env: [String: String] = [:]) throws -> [String: Any] {
        _ = try call("create", ["id": id, "cwd": dir, "env": ["PATH": "/usr/bin:/bin"].merging(env) { $1 },
                                "argv": ["/bin/sh", "-c", "\"$ONEROOF_ROOFD_BIN\" ask \(ask); echo RC=$?; sleep 30"]])
        var asks: [[String: Any]] = []
        for _ in 0..<40 where asks.isEmpty {
            usleep(100_000)
            asks = (try call("info", ["id": id]))["asks"] as? [[String: Any]] ?? []
        }
        return try XCTUnwrap(asks.first, "no card queued")
    }

    func screen(_ id: String, until needle: String) throws -> String {
        var text = ""
        for _ in 0..<60 where !text.contains(needle) {
            usleep(150_000)
            text = try call("read", ["id": id, "lines": 20])["text"] as? String ?? ""
        }
        return text
    }

    func testCardBlocksTheSessionUntilAllowedOnce() throws {
        let card = try start("a1", ask: "--title 'write errand.md' --kind Files --why 'the errand needs it' --source Hermes")
        XCTAssertEqual(card["kind"] as? String, "Files")
        XCTAssertEqual(try call("info", ["id": "a1"])["status"] as? String, "blocked", "a waiting card is Needs you")
        _ = try call("askDone", ["id": "a1", "seq": try XCTUnwrap(card["seq"] as? Int), "answer": "allow_once", "by": "mac"])
        XCTAssertTrue(try screen("a1", until: "RC=").contains("RC=0"))
        XCTAssertTrue((try call("info", ["id": "a1"])["asks"] as? [Any] ?? [1]).isEmpty)
    }

    func testDenyIsExitThree() throws {
        let card = try start("a2", ask: "--title 'send the reply' --kind Send")
        _ = try call("askDone", ["id": "a2", "seq": try XCTUnwrap(card["seq"] as? Int), "answer": "deny"])
        XCTAssertTrue(try screen("a2", until: "RC=").contains("RC=3"))
    }

    func testShellScriptRefusedWhenShellCardsAreOff() throws {
        let script = dir + "/s.sh"
        try "echo hi\n".write(toFile: script, atomically: true, encoding: .utf8)
        _ = try call("create", ["id": "a3", "cwd": dir, "env": ["PATH": "/usr/bin:/bin"],
                                "argv": ["/bin/sh", "-c", "\"$ONEROOF_ROOFD_BIN\" ask --title merge --script \(script); echo RC=$?; sleep 30"]])
        let text = try screen("a3", until: "RC=")
        XCTAssertTrue(text.contains("RC=5"), text)
        XCTAssertTrue(text.contains("Shell cards are off"), text)
    }

    func testShellScriptRunsOnceAfterAllowWhenOn() throws {
        let script = dir + "/s.sh"
        try "echo hello-from-card; exit 7\n".write(toFile: script, atomically: true, encoding: .utf8)
        let card = try start("a4", ask: "--title merge --why green --script \(script)", env: [AskPolicy.shellCardsEnv: "1"])
        XCTAssertEqual(card["kind"] as? String, "Shell")
        XCTAssertNotNil(card["sha256"])
        _ = try call("askDone", ["id": "a4", "seq": try XCTUnwrap(card["seq"] as? Int), "answer": "allow_once"])
        let text = try screen("a4", until: "RC=")
        XCTAssertTrue(text.contains("hello-from-card"), text)
        XCTAssertTrue(text.contains("RC=7"), "the script's own exit code comes back: \(text)")
    }

    func testChangedScriptNeverRuns() throws {
        let script = dir + "/s.sh"
        try "echo original\n".write(toFile: script, atomically: true, encoding: .utf8)
        let card = try start("a5", ask: "--title merge --script \(script)", env: [AskPolicy.shellCardsEnv: "1"])
        try "echo SWAPPED\n".write(toFile: script, atomically: true, encoding: .utf8)
        _ = try call("askDone", ["id": "a5", "seq": try XCTUnwrap(card["seq"] as? Int), "answer": "allow_once"])
        let text = try screen("a5", until: "RC=")
        XCTAssertFalse(text.contains("SWAPPED"), text)
        XCTAssertTrue(text.contains("RC=5"), text)
    }

    func testAskOutsideASessionIsRefused() throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: roofd)
        p.arguments = ["ask", "--title", "x"]
        p.environment = ["PATH": "/usr/bin:/bin"]
        try p.run(); p.waitUntilExit()
        XCTAssertEqual(p.terminationStatus, 5)
    }
}

import Darwin
import OneRoofCore
import XCTest
@testable import roofd

/// LAB-2920 · `roofd ctl` (= `roof session`): run, wait, capture, send, kill; children carry their parent; an agent
/// inside a session may change only its own session and the ones it started (exit 5 otherwise).
final class SessionCtlTests: XCTestCase {
    var dir = ""
    var daemon: Process?

    var roofd: String {
        Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("roofd").path
    }

    override func setUpWithError() throws {
        dir = "/tmp/roofd-ctl-\(UUID().uuidString.prefix(6))"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        setenv("ROOFD_DIR", dir, 1)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: roofd)
        p.arguments = ["daemon"]
        p.environment = ProcessInfo.processInfo.environment.merging(["ROOFD_DIR": dir, "ROOFD_LINGER": "3"]) { $1 }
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

    /// Runs `roofd ctl <args>` as `session` (nil = from outside One Roof). Returns (exit code, stdout).
    @discardableResult
    func ctl(_ args: [String], as session: String? = nil) throws -> (Int32, String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: roofd)
        p.arguments = ["ctl"] + args
        var env = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("ONEROOF_") }
        env["ROOFD_DIR"] = dir
        if let session { env["ONEROOF_SESSION"] = session }
        p.environment = env
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        try p.run()
        let d = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: d, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    func testRunWaitCaptureSendKill() throws {
        let (rc, id) = try ctl(["run", "--label", "echoer", "--cwd", "/tmp", "--", "/bin/sh", "-c",
                                "echo READY; while read l; do echo got:$l; done"])
        XCTAssertEqual(rc, 0)
        XCTAssertEqual(id, "echoer")
        XCTAssertEqual(try ctl(["wait", "echoer", "--for-text", "READY", "--timeout", "10"]).0, 0)
        XCTAssertEqual(try ctl(["send", "echoer", "ping", "--submit"]).0, 0)
        XCTAssertEqual(try ctl(["wait", id, "--for-text", "got:ping", "--timeout", "10"]).1, "got:ping")
        let (_, cap) = try ctl(["capture", id, "--lines", "5", "--json"])
        XCTAssertTrue(cap.contains("got:ping"), cap)
        let (_, ls) = try ctl(["ls", "--json"])
        XCTAssertTrue(ls.contains("\"echoer\""), ls)
        XCTAssertEqual(try ctl(["kill", id]).0, 0)
        XCTAssertEqual(try ctl(["wait", id, "--for-exit", "--timeout", "10"]).0, 0)
    }

    func testAChildCarriesItsParentAndOnlyItsOwnerMayChangeIt() throws {
        _ = try ctl(["run", "--label", "owner", "--", "/bin/sh", "-c", "sleep 30"])
        _ = try ctl(["run", "--label", "stranger", "--", "/bin/sh", "-c", "sleep 30"])
        // From inside "owner": its child is its to change; "stranger" is not.
        let (rc, child) = try ctl(["run", "--label", "dev", "--", "/bin/sh", "-c", "sleep 30"], as: "owner")
        XCTAssertEqual(rc, 0)
        XCTAssertEqual(child, "owner-dev", "a child's id starts with its parent's")
        let (_, info) = try ctl(["info", child])
        XCTAssertTrue(info.contains("\"parent\" : \"owner\""), info)
        XCTAssertEqual(try ctl(["send", child, "x"], as: "owner").0, 0)
        XCTAssertEqual(try ctl(["send", "stranger", "x"], as: "owner").0, 5, "not yours: refused, never done quietly")
        XCTAssertEqual(try ctl(["kill", "stranger"], as: "owner").0, 5)
        XCTAssertEqual(try ctl(["capture", "stranger"], as: "owner").0, 0, "reading is always allowed")
        XCTAssertEqual(try ctl(["kill", "self"], as: "owner").0, 0)
    }

    func testWaitForPortFindsADevServer() throws {
        let port = 39_000 + Int.random(in: 0..<900)
        _ = try ctl(["run", "--label", "web", "--", "/usr/bin/python3", "-m", "http.server", "\(port)", "--bind", "127.0.0.1"])
        let (rc, out) = try ctl(["wait", "web", "--for-port", "--timeout", "15"])
        XCTAssertEqual(rc, 0)
        XCTAssertEqual(out, "\(port)")
    }

    func testErrorsHaveTheirOwnExitCodes() throws {
        XCTAssertEqual(try ctl(["info", "nobody"]).0, 3)
        XCTAssertEqual(try ctl(["frobnicate"]).0, 2)
        _ = try ctl(["run", "--label", "slow", "--", "/bin/sh", "-c", "sleep 30"])
        XCTAssertEqual(try ctl(["wait", "slow", "--for-text", "never", "--timeout", "1"]).0, 124)
    }
}

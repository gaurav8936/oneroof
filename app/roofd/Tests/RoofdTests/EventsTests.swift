import Darwin
import OneRoofCore
import XCTest
@testable import roofd

/// LAB-2923 · the event stream: holders write started/status/exited, the daemon writes ports while someone follows,
/// `roofd ctl events` follows it, and loop events are written only while scheduled runs are on.
final class EventsTests: XCTestCase {
    var dir = ""
    var daemon: Process?

    var roofd: String {
        Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("roofd").path
    }

    func startDaemon() throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: roofd)
        p.arguments = ["daemon"]
        p.environment = ProcessInfo.processInfo.environment.merging(["ROOFD_DIR": dir, "ROOFD_LINGER": "2", "ROOFD_EVENTS_SECONDS": "1"]) { $1 }
        try p.run()
        daemon = p
        for _ in 0..<50 where (try? Sock.request(Paths.control, ["method": "hello"], timeout: 1)) == nil { usleep(50_000) }
    }

    override func setUpWithError() throws {
        dir = "/tmp/roofd-ev-\(UUID().uuidString.prefix(6))"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        setenv("ROOFD_DIR", dir, 1)
    }

    override func tearDown() {
        if let ids = try? Sock.request(Paths.control, ["method": "list"])["sessions"] as? [[String: Any]] {
            for s in ids { _ = try? Sock.request(Paths.control, ["method": "close", "params": ["id": s["id"] as? String ?? ""]]) }
        }
        daemon?.terminate()
        try? FileManager.default.removeItem(atPath: dir)
    }

    func ctlProcess(_ args: [String]) -> (Process, Pipe) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: roofd)
        p.arguments = ["ctl"] + args
        var env = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("ONEROOF_") }
        env["ROOFD_DIR"] = dir
        p.environment = env
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        return (p, out)
    }

    @discardableResult
    func ctl(_ args: [String]) throws -> Int32 {
        let (p, _) = ctlProcess(args)
        try p.run()
        p.waitUntilExit()
        return p.terminationStatus
    }

    func testStreamCarriesStartedPortAndExited() throws {
        try startDaemon()
        let (follow, out) = ctlProcess(["events", "--json", "--kind", "session.", "--count", "40", "--timeout", "25"])
        try follow.run()
        usleep(400_000)
        let port = 39_000 + Int.random(in: 0..<900)
        try ctl(["run", "--label", "web", "--", "/usr/bin/python3", "-m", "http.server", "\(port)", "--bind", "127.0.0.1"])
        XCTAssertEqual(try ctl(["wait", "web", "--for-port", "--timeout", "15"]), 0)
        // The daemon scans every second while the follower is there.
        var lines: [[String: Any]] = []
        for _ in 0..<40 {
            usleep(250_000)
            let text = (try? String(contentsOfFile: Events.path, encoding: .utf8)) ?? ""
            lines = text.split(separator: "\n").compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
            if lines.contains(where: { $0["kind"] as? String == "session.port" }) { break }
        }
        try ctl(["kill", "web"])
        XCTAssertEqual(try ctl(["wait", "web", "--for-exit", "--timeout", "10"]), 0)
        usleep(300_000)
        follow.terminate()
        let streamed = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        let kinds = streamed.split(separator: "\n").compactMap { (try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any])?["kind"] as? String }
        XCTAssertTrue(kinds.contains("session.started"), streamed)
        XCTAssertTrue(kinds.contains("session.port"), streamed)
        XCTAssertTrue(kinds.contains("session.exited"), streamed)
        let portEvent = lines.first { $0["kind"] as? String == "session.port" }
        XCTAssertEqual(portEvent?["port"] as? Int, port)
        XCTAssertEqual(portEvent?["session"] as? String, "web")
    }

    func testLoopEventsOnlyWhileScheduledRunsAreOn() throws {
        // Off (no scheduler config): nothing is written for loops.
        try startDaemon()
        try ctl(["run", "--label", "quick", "--", "/bin/sh", "-c", "exit 3"])
        XCTAssertEqual(try ctl(["wait", "quick", "--for-exit", "--timeout", "10"]), 0)
        let shared = dir + "/shared"
        XCTAssertFalse(FileManager.default.fileExists(atPath: shared + "/loops/.events"))
        // On: session.exited becomes a loop event naming the session. The daemon is stopped first, so no scheduler
        // ever runs loops in this test; the holder's call is made in-process.
        daemon?.terminate(); daemon = nil
        let (oldRoot, oldShared) = (Workspace.projectsRoot, Workspace.sharedRoot)
        defer { Workspace.configure(root: oldRoot, shared: oldShared) }   // Events.loopsRoot configures the workspace
        try FileManager.default.createDirectory(atPath: shared, withIntermediateDirectories: true)
        try Scheduler.save(.init(enabled: true, store: dir + "/sessions.sqlite", projects: dir, shared: shared))
        Events.emit("session.exited", session: "quick2", ["code": 4])
        Events.emit("session.status", session: "quick2", ["to": "done"])     // not a loop kind
        let fired = LoopEvents.read(root: shared + "/loops")
        let exited = fired.first { $0.event == "session.exited" }
        XCTAssertNotNil(exited, "a loop listening for session.exited would start")
        XCTAssertTrue(exited?.detail?.contains("quick2") ?? false)
        XCTAssertTrue(exited?.detail?.contains("\"code\":4") ?? false)
        XCTAssertFalse(fired.contains { $0.event == "session.status" })
    }
}

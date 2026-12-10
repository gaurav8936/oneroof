import Darwin
import OneRoofCore
import XCTest
@testable import roofd

/// LAB-2922: a program's OSC 7501 reports reach `info` through the holder's own scanner (Ghostty drops the OSC), the
/// feature query is answered, and exit ends a working record. Against the built roofd in a temp folder.
final class ProgramStatusHolderTests: XCTestCase {
    var dir = ""
    var daemon: Process?

    var roofd: String {
        Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("roofd").path
    }

    override func setUpWithError() throws {
        dir = "/tmp/roofd-ps-\(UUID().uuidString.prefix(6))"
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

    private func waitInfo(_ id: String, until ok: ([String: Any]) -> Bool) throws -> [String: Any] {
        var info: [String: Any] = [:]
        for _ in 0..<40 {
            info = try call("info", ["id": id])
            if ok(info) { return info }
            usleep(100_000)
        }
        return info
    }

    func testReportsReachInfoAndStatusAndTheQueryIsAnswered() throws {
        let script = "/tmp/roofd-ps-\(UUID().uuidString.prefix(6)).py"
        try """
        import os, sys, termios, tty, time, select, base64
        fd = sys.stdin.fileno(); old = termios.tcgetattr(fd); tty.setraw(fd)
        os.write(1, b"\\x1b]7501;?\\x1b\\\\\\x1b[c")
        got = b""; t0 = time.time()
        while time.time() - t0 < 3 and b"?62" not in got:
            r, _, _ = select.select([fd], [], [], 0.2)
            if r: got += os.read(fd, 1024)
        termios.tcsetattr(fd, termios.TCSADRAIN, old)
        print("QUERY", b"7501;?:states=" in got)
        msg = base64.b64encode(b"Running tests").decode()
        sys.stdout.write("\\x1b]7501;state=working:app=fixture:progress=42:msg=" + msg); sys.stdout.flush()
        time.sleep(0.05)
        sys.stdout.write("\\x07"); sys.stdout.flush()
        time.sleep(30)
        """.write(toFile: script, atomically: true, encoding: .utf8)
        defer { unlink(script) }
        _ = try call("create", ["id": "ps", "cwd": "/tmp", "env": ["PATH": "/usr/bin:/bin"], "argv": ["/usr/bin/python3", script]])
        let info = try waitInfo("ps") { ($0["program"] as? [String: Any]) != nil }
        let program = info["program"] as? [String: Any]
        XCTAssertEqual(program?["state"] as? String, "working")
        XCTAssertEqual(program?["progress"] as? Int, 42)
        XCTAssertEqual(program?["app"] as? String, "fixture")
        XCTAssertEqual(program?["msg"] as? String, "Running tests")
        XCTAssertEqual(info["status"] as? String, "working", "a plain shell program that reports gets a status")
        let text = try call("read", ["id": "ps", "lines": 5])["text"] as? String ?? ""
        XCTAssertTrue(text.contains("QUERY True"), "the holder answers OSC 7501 ; ? itself: \(text)")
    }

    func testExitEndsAWorkingRecordButKeepsDone() throws {
        _ = try call("create", ["id": "ex", "cwd": "/tmp", "env": ["PATH": "/usr/bin:/bin"],
                                "argv": ["/bin/sh", "-c", "printf '\\033]7501;state=working:id=a\\007\\033]7501;state=done:id=b\\007'; sleep 1"]])
        let info = try waitInfo("ex") { $0["exited"] != nil }
        XCTAssertNotNil(info["exited"])
        XCTAssertEqual((info["program"] as? [String: Any])?["state"] as? String, "done")
    }
}

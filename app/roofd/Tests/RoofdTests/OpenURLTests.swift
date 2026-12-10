import Darwin
import OneRoofCore
import XCTest
@testable import roofd

/// LAB-2926 · BROWSER in a session is roof-open; what it opens waits in the holder until the app claims it.
final class OpenURLTests: XCTestCase {
    var dir = ""
    var daemon: Process?

    var roofd: String {
        Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("roofd").path
    }

    override func setUpWithError() throws {
        dir = "/tmp/roofd-open-\(UUID().uuidString.prefix(6))"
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

    func testBrowserGoesToTheSessionsViewerOnceTheAppClaimsIt() throws {
        _ = try call("create", ["id": "web", "cwd": "/tmp", "env": ["PATH": "/usr/bin:/bin"],
                                "argv": ["/bin/sh", "-c", "echo B=$(basename \"$BROWSER\"); \"$BROWSER\" https://github.com/login/device; echo RC=$?; sleep 20"]])
        var info: [String: Any] = [:], queued: [[String: Any]] = []
        for _ in 0..<30 where queued.isEmpty {
            usleep(100_000)
            info = try call("info", ["id": "web"])
            queued = info["open"] as? [[String: Any]] ?? []
        }
        XCTAssertEqual(queued.first?["url"] as? String, "https://github.com/login/device")
        let seq = try XCTUnwrap(queued.first?["seq"] as? Int)
        _ = try call("openDone", ["id": "web", "seq": seq])       // what the app does once the Viewer shows it
        var text = ""
        for _ in 0..<30 where !text.contains("RC=") {
            usleep(150_000)
            text = try call("read", ["id": "web", "lines": 5])["text"] as? String ?? ""
        }
        XCTAssertTrue(text.contains("B=roof-open"), text)
        XCTAssertTrue(text.contains("RC=0"), "roof-open returns as soon as the app claims it: \(text)")
        XCTAssertTrue((try call("info", ["id": "web"])["open"] as? [Any] ?? [1]).isEmpty)
    }

    func testOwnerCanKeepTheirBrowser() throws {
        _ = try call("create", ["id": "keep", "cwd": "/tmp", "env": ["PATH": "/usr/bin:/bin", "BROWSER": "mine", "ONEROOF_KEEP_BROWSER": "1"],
                                "argv": ["/bin/sh", "-c", "echo B=$BROWSER; sleep 5"]])
        var text = ""
        for _ in 0..<30 where !text.contains("B=") { usleep(100_000); text = try call("read", ["id": "keep", "lines": 3])["text"] as? String ?? "" }
        XCTAssertTrue(text.contains("B=mine"), text)
    }
}

import XCTest
@testable import roofd

/// ONR-121 (found 2026-12-17): the delegation instructions name `roof session delegate`, but no `roof` existed.
final class RoofCommandTests: XCTestCase {
    func test_ONR121_route_sessionAndAsk() {
        XCTAssertEqual(RoofCommand.route(["session", "delegate", "--agent", "codex", "--", "t"]).args, ["delegate", "--agent", "codex", "--", "t"])
        XCTAssertFalse(RoofCommand.route(["session", "ls"]).ask)
        XCTAssertEqual(RoofCommand.route(["api", "list"]).args, ["api", "list"])
        let ask = RoofCommand.route(["ask", "--script", "x"])
        XCTAssertTrue(ask.ask); XCTAssertEqual(ask.args, ["--script", "x"])
    }

    /// ONR-HERMES-POC (owner 2026-12-22): `roof hermes` in a One Roof terminal said "unknown command hermes".
    func test_HERMES_route_startsAHermesSession() {
        let h = "/Users/x", host = "/A/Resources/acp_host/host.py", py = "/opt/homebrew/bin/python3"
        XCTAssertEqual(RoofCommand.hermes([], home: h, cwd: "/Users/x/Projects/trip", host: host, python: py),
                       ["run", "--label", "Hermes", "--kind", "hermes", "--cwd", "/Users/x/Projects/trip", "--", py, host, "--profile", "default"])
        XCTAssertEqual(RoofCommand.hermes(["--profile", "p2", "--cwd", "/Users/x/Projects/a"], home: h, cwd: "/", host: host, python: py).suffix(5),
                       ["--", py, host, "--profile", "p2"])
        // rule zero: a folder outside ~/Projects becomes ~/Projects (also ~/ProjectsX is outside)
        for outside in ["/tmp", "/Users/x", "/Users/x/ProjectsX"] {
            let a = RoofCommand.hermes([], home: h, cwd: outside, host: host, python: py)
            XCTAssertEqual(a[a.firstIndex(of: "--cwd")! + 1], "/Users/x/Projects")
        }
        XCTAssertEqual(RoofCommand.hermes(["--bogus"], home: h, cwd: "/", host: host, python: py), ["hermes-usage"])
        XCTAssertEqual(RoofCommand.route(["hermes"]).args.prefix(5), ["run", "--label", "Hermes", "--kind", "hermes"])
        XCTAssertTrue(RoofCommand.hostScript.hasSuffix("/Resources/acp_host/host.py"))
    }

    func test_ONR121_path_putsTheBinFolderFirstOnce() {
        let bin = RoofCommand.binDir
        XCTAssertEqual(RoofCommand.path("/usr/bin:/bin"), "\(bin):/usr/bin:/bin")
        XCTAssertEqual(RoofCommand.path("/usr/bin:\(bin):/bin"), "\(bin):/usr/bin:/bin")
        XCTAssertTrue(RoofCommand.path(nil).hasPrefix(bin + ":"))
    }

    func test_ONR121_ensureLink_pointsAtThisBinary() throws {
        let p = NSTemporaryDirectory() + "onr121-\(UUID().uuidString)/bin/roof"
        defer { try? FileManager.default.removeItem(atPath: (p as NSString).deletingLastPathComponent) }
        XCTAssertEqual(RoofCommand.ensureLink(p), p)
        XCTAssertNotNil(try FileManager.default.destinationOfSymbolicLink(atPath: p))
        XCTAssertEqual(RoofCommand.ensureLink(p), p)   // kept when it already points here
    }
}

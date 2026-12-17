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

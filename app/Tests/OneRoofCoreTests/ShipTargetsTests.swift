import XCTest
@testable import OneRoofCore

/// LAB-3019 · Ship › Targets reads `roof ship`'s state: the registry, each target's last health and its rollouts.
final class ShipTargetsTests: XCTestCase {
    func testLoadsTargetsHealthAndRolloutsNewestFirst() throws {
        let home = NSTemporaryDirectory() + "ship-targets-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: home + "/state", withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: home) }
        try Data(#"{"targets": {"t-dev": {"config": "/x/target.yaml", "kind": "gitops-argo", "title": "T (dev)", "serves": ["proposal-desk"]}}, "defaults": {}}"#.utf8)
            .write(to: URL(fileURLWithPath: home + "/targets.json"))
        try Data(#"""
        {"target": "t-dev", "health": {"healthy": true, "revision": "abcdef1234", "package": {"version": "1.1.0", "hash": "sha256:00ff"},
          "playbooks": ["services-sales-proposal@1.1.0"], "detail": "ok", "read_at": "2026-12-10T22:00:00Z"},
         "rollouts": [{"id": "r-1", "kind": "deploy", "at": "a", "status": "healthy", "package": {"version": "1.0.0"}, "revision": "1111111aaa", "pr": "93"},
                      {"id": "r-2", "kind": "deploy", "at": "b", "status": "healthy", "package": {"version": "1.1.0"}, "revision": "2222222bbb", "pr": 94}]}
        """#.utf8).write(to: URL(fileURLWithPath: home + "/state/t-dev.json"))

        let rows = ShipTargets.load(home: home)
        XCTAssertEqual(rows.count, 1)
        let r = try XCTUnwrap(rows.first)
        XCTAssertEqual(r.title, "T (dev)")
        XCTAssertEqual(r.kind, "gitops-argo")
        XCTAssertEqual(r.version, "1.1.0")
        XCTAssertEqual(r.healthy, true)
        XCTAssertEqual(r.healthWord, "healthy")
        XCTAssertEqual(r.playbooks, ["services-sales-proposal@1.1.0"])
        XCTAssertEqual(r.lastRollout?.id, "r-2")
        XCTAssertEqual(r.lastRollout?.line, "deploy 1.1.0 → healthy · 2222222 · PR #94")
        XCTAssertEqual(ShipTargets.serving("proposal-desk", in: rows).map(\.id), ["t-dev"])
        XCTAssertTrue(ShipTargets.serving("other", in: rows).isEmpty)
    }

    func testNoRegistryIsNoTargets() {
        XCTAssertTrue(ShipTargets.load(home: NSTemporaryDirectory() + "no-such-\(UUID().uuidString)").isEmpty)
        XCTAssertEqual(ShipTargets.home(env: ["ONEROOF_SHIP_HOME": "/a/b"]), "/a/b")
        XCTAssertEqual(ShipTargets.home(env: ["XDG_CONFIG_HOME": "/c"]), "/c/oneroof/ship")
    }
}

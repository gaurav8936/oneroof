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

    /// LAB-3082 · an http-upload target: its default workspace and the server's workspaces cached in its state.
    func testDecodesHttpUploadWorkspaces() throws {
        let home = NSTemporaryDirectory() + "ship-targets-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: home + "/state", withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: home) }
        try Data(#"{"targets": {"ws-srv": {"config": "/x/t.yaml", "kind": "http-upload", "title": "Workspace server", "serves": ["proposal-desk"], "workspace": "my-redo"}}}"#.utf8)
            .write(to: URL(fileURLWithPath: home + "/targets.json"))
        try Data(#"""
        {"target": "ws-srv", "rollouts": [], "health": null, "workspaces_error": null,
         "workspaces": [{"name": "my-redo", "created_at": "2026-12-11T00:00:00Z", "versions": 2,
                         "current": {"revision": "rev2", "package": {"id": "proposal-desk", "version": "1.1.0", "hash": "sha256:0123456789abcdef0123"}}},
                        {"name": "empty-one", "created_at": "2026-12-11T01:00:00Z", "versions": 0, "current": null},
                        {"created_at": "no name: skipped"}]}
        """#.utf8).write(to: URL(fileURLWithPath: home + "/state/ws-srv.json"))

        let r = try XCTUnwrap(ShipTargets.load(home: home).first)
        XCTAssertEqual(r.kind, "http-upload")
        XCTAssertEqual(r.workspace, "my-redo")
        XCTAssertNil(r.workspacesError)
        XCTAssertEqual(r.workspaces.map(\.name), ["my-redo", "empty-one"])
        let w = r.workspaces[0]
        XCTAssertEqual(w.revision, "rev2")
        XCTAssertEqual(w.version, "1.1.0")
        XCTAssertEqual(w.versions, 2)
        XCTAssertEqual(w.running, "1.1.0 · sha256:0123456789ab · rev2")
        XCTAssertEqual(r.workspaces[1].running, "empty")
        XCTAssertNotNil(ShipTargets.kinds["http-upload"])
        XCTAssertEqual(ShipTargets.deployCommand(project: "/p/proposal desk", target: "ws-srv", workspace: "my-redo"),
                       "roof ship deploy '/p/proposal desk' --target ws-srv --workspace my-redo")
    }

    /// LAB-3096 · the Atlas admin: workspaces → targets → what they run, the template catalog, and the commands.
    func testDecodesAtlasAdminStateAndBuildsCommands() throws {
        let home = NSTemporaryDirectory() + "ship-targets-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: home + "/state", withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: home) }
        try Data(#"{"targets": {"atlas-labs": {"config": "/x/t.yaml", "kind": "http-upload", "title": "Atlas", "serves": ["proposal-desk"], "space": "labs"}}}"#.utf8)
            .write(to: URL(fileURLWithPath: home + "/targets.json"))
        try Data(#"""
        {"target": "atlas-labs", "rollouts": [], "atlas": {"admin": true, "error": null, "read_at": "2026-12-11T23:00:00Z",
          "workspaces": [{"name": "labs", "title": "Labs", "targets": [
              {"name": "sales-east", "title": "Sales East", "template": {"id": "sales-proposals", "title": "Sales proposals"},
               "current": {"revision": "v-0123456789ab", "package": {"version": "1.0.0"}}},
              {"name": "sales-west", "title": "Sales West", "template": null, "current": null}]},
            {"name": "dev", "title": "Dev", "targets": []}, {"title": "no name: skipped"}],
          "templates": [{"id": "sales-proposals", "title": "Sales proposals", "version": "1.0.0"}, {"title": "skipped"}]}}
        """#.utf8).write(to: URL(fileURLWithPath: home + "/state/atlas-labs.json"))

        let r = try XCTUnwrap(ShipTargets.load(home: home).first)
        XCTAssertEqual(r.space, "labs")
        let a = try XCTUnwrap(r.atlas)
        XCTAssertTrue(a.admin)
        XCTAssertEqual(a.spaces.map(\.name), ["labs", "dev"])
        XCTAssertEqual(a.spaces[0].targets.map(\.name), ["sales-east", "sales-west"])
        XCTAssertEqual(a.spaces[0].targets[0].running, "Sales proposals · 1.0.0 · v-0123456789ab")
        XCTAssertEqual(a.spaces[0].targets[1].running, "nothing deployed")
        XCTAssertEqual(a.templates.map(\.id), ["sales-proposals"])
        XCTAssertNil(ShipTargets.atlas(nil))
        XCTAssertEqual(ShipTargets.atlasDeployCommand(target: "atlas-labs", space: "labs", to: "sales-west", template: "sales-proposals",
                                                      create: true, title: "Sales West"),
                       "roof ship atlas deploy --target atlas-labs --space labs --to sales-west --template sales-proposals --create --title 'Sales West'")
        XCTAssertEqual(ShipTargets.atlasCommand(target: "atlas-labs", ["create-workspace", "Dev's"]),
                       "roof ship atlas create-workspace 'Dev'\\''s' --target atlas-labs")
        XCTAssertEqual(ShipTargets.slug("Sales East!"), "sales-east")
        XCTAssertNil(ShipTargets.slug("!"))
        XCTAssertNotNil(ShipTargets.kinds["engine-direct"])
    }

    func testNoRegistryIsNoTargets() {
        XCTAssertTrue(ShipTargets.load(home: NSTemporaryDirectory() + "no-such-\(UUID().uuidString)").isEmpty)
        XCTAssertEqual(ShipTargets.home(env: ["ONEROOF_SHIP_HOME": "/a/b"]), "/a/b")
        XCTAssertEqual(ShipTargets.home(env: ["XDG_CONFIG_HOME": "/c"]), "/c/oneroof/ship")
    }
}

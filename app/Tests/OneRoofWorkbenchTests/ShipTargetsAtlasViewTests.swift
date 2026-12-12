import XCTest
import SwiftUI
import AppKit
@testable import OneRoofWorkbench
@testable import OneRoofCore

/// LAB-3096 · Ship › Targets with the Atlas admin panel (workspace → target → template → Deploy) and an engine-direct
/// target (LAB-3083), rendered to `app/build/test-artifacts/ship-targets/` (gitignored). The fixture is the shape
/// `roof ship atlas` caches; SHIP_TARGETS_RENDER_HOME renders a real ship home instead (e.g. after a live deploy).
@MainActor
final class ShipTargetsAtlasViewTests: XCTestCase {
    static var out: URL {
        let u = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("build/test-artifacts/ship-targets")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    func fixtureHome() throws -> String {
        let home = NSTemporaryDirectory() + "ship-view-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: home + "/state", withIntermediateDirectories: true)
        try Data(#"{"targets": {"atlas-labs": {"config": "~/.config/oneroof/ship/targets/atlas-labs.yaml", "kind": "http-upload", "title": "Atlas (dev) · workspaces → targets → labs", "serves": ["proposal-desk"], "space": "labs"}, "veylan-local": {"config": "~/.config/oneroof/ship/targets/veylan-local.yaml", "kind": "engine-direct", "title": "Veylan on this Mac · local proposals engine", "serves": ["proposal-desk"]}}}"#.utf8)
            .write(to: URL(fileURLWithPath: home + "/targets.json"))
        try Data(#"""
        {"rollouts": [{"id": "r-1", "kind": "atlas-deploy", "at": "2026-12-12T00:30:10Z", "status": "healthy", "package": {"version": "1.2.0", "hash": "sha256:d5a76c8afab6"}, "revision": "v-740bfb6b931c"}],
         "health": {"healthy": true, "revision": "v-740bfb6b931c", "package": {"version": "1.2.0", "hash": "sha256:d5a76c8afab6e35f"}, "detail": "serving proposal-desk 1.2.0 in workspace sales-west", "read_at": "2026-12-12T00:30:11Z"},
         "atlas": {"admin": true, "read_at": "2026-12-12T00:31:00Z", "workspaces": [{"name": "labs", "title": "Labs", "targets": [
            {"name": "sales-east", "title": "Sales East", "template": {"id": "sales-proposals", "title": "Sales proposals"}, "current": {"revision": "v-e578f20d5042", "package": {"version": "1.2.0"}}},
            {"name": "sales-west", "title": "Sales West", "template": {"id": "sales-proposals", "title": "Sales proposals"}, "current": {"revision": "v-740bfb6b931c", "package": {"version": "1.2.0"}}}]}],
          "templates": [{"id": "sales-proposals", "title": "Sales proposals", "version": "1.2.0"}]}}
        """#.utf8).write(to: URL(fileURLWithPath: home + "/state/atlas-labs.json"))
        try Data(#"{"rollouts": [{"id": "r-2", "kind": "deploy", "at": "2026-12-12T00:40:00Z", "status": "healthy", "package": {"version": "1.2.0", "hash": "sha256:779bf50dc244"}, "revision": "779bf50dc244"}], "health": {"healthy": true, "revision": "779bf50dc244", "package": {"version": "1.2.0", "hash": "sha256:779bf50dc244ca9e"}, "playbooks": ["services-sales-proposal@1.0.0", "services-sales-proposal@1.1.0"], "detail": "engine http://127.0.0.1:8090/v1 serves proposal-desk 1.2.0 in oneroof-local-desk", "read_at": "2026-12-12T00:40:01Z"}}"#.utf8)
            .write(to: URL(fileURLWithPath: home + "/state/veylan-local.json"))
        return home
    }

    func testRendersAtlasAdminAndEngineDirectTargets() throws {
        let real = ProcessInfo.processInfo.environment["SHIP_TARGETS_RENDER_HOME"]
        let home = try real ?? fixtureHome()
        let rows = ShipTargets.load(home: home)
        let atlas = try XCTUnwrap(rows.first { $0.id == "atlas-labs" }?.atlas)
        XCTAssertEqual(atlas.spaces.first?.targets.count, 2)
        for theme in [ThemeName.daylight, .midnight] {
            let t = theme.tokens      // the cards as Ship › Targets lays them out (ImageRenderer does not draw a ScrollView)
            let v = VStack(alignment: .leading, spacing: 14) {
                ForEach(rows) { row in ShipTargetCard(row: row, servesProject: true, publishTo: { _ in }, runCommand: { _, _ in }) }
            }
            .padding(18).frame(width: 820, alignment: .topLeading).background(t.window.color)
            .environment(\.wbTheme, t).environment(\.colorScheme, t.isDark ? .dark : .light)
            let r = ImageRenderer(content: v)
            r.scale = 2
            let img = try XCTUnwrap(r.cgImage)
            let rep = NSBitmapImageRep(cgImage: img)
            let png: Data = try XCTUnwrap(rep.representation(using: NSBitmapImageRep.FileType.png, properties: [:]))
            let name = "ship-targets-atlas-" + (theme == .daylight ? "light" : "dark") + (real == nil ? "" : "-live") + ".png"
            try png.write(to: ShipTargetsAtlasViewTests.out.appendingPathComponent(name))
        }
        if real == nil { try? FileManager.default.removeItem(atPath: home) }
    }
}

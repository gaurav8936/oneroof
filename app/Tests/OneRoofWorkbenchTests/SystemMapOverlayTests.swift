import XCTest
import SwiftUI
import AppKit
@testable import OneRoofWorkbench
@testable import OneRoofCore

/// LAB-2629 · V2 F7 · The emulator's system map: structure read-only on the canvas, a mock / real / command toggle that
/// round-trips to the emulator's slot file, a zone set on the map written to the owner's sidecar with every flow out
/// of a restricted zone drawn, case tokens at map ids, double-click opening the owning workbench (split, or the host),
/// and snapshots in light and dark (`app/build/test-artifacts/workbench/f7-map-*.png`, gitignored).
@MainActor
final class SystemMapOverlayTests: XCTestCase {
    static var reference: String { WorkbenchSnapshotTests.reference }
    private var tmp: String!
    override func setUp() {
        tmp = NSTemporaryDirectory() + "sysmap-" + UUID().uuidString.prefix(8)
        try? FileManager.default.createDirectory(atPath: tmp, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(atPath: tmp) }

    func writableCopy() throws -> String {
        let p = tmp + "/acme"
        try FileManager.default.copyItem(atPath: Self.reference, toPath: p)
        let sys = p + "/system.yaml"
        let text = try String(contentsOfFile: sys, encoding: .utf8).replacingOccurrences(of: "\"read_only\": true", with: "\"read_only\": false")
        try text.write(toFile: sys, atomically: true, encoding: .utf8)
        return p
    }

    func mapModel(root: String? = nil, stateDir: String? = nil) throws -> (SystemMapModel, EmulatorEngine) {
        let p = try SystemProject.load(root ?? Self.reference, readOnly: root == nil)
        let e = EmulatorEngine(project: p, stateDir: stateDir)
        let m = try SystemMapModel(project: p, engine: e)
        m.workbench.viewport = CGSize(width: 1180, height: 700)
        return (m, e)
    }

    static func intake(_ e: EmulatorEngine, _ id: String) -> String {
        var body = e.project.requests.first { $0["id"]?.string == id }!
        if case .object(var o) = body { o["expected"] = nil; o["teaches"] = nil; body = .object(o) }
        return e.call("POST", "/intake", body)["case_id"]?.string ?? ""
    }

    // MARK: Structure is read-only, settings are not

    func testStructureIsReadOnlyOnTheMapButBlocksMove() throws {
        let (m, _) = try mapModel()
        let wb = m.workbench
        let before = wb.graph
        wb.selection = .block("docket-change-to-action/guard")
        wb.deleteSelection()
        XCTAssertEqual(wb.graph, before, "delete is refused")
        let w = before.wires[0].id
        wb.selection = .wire(w)
        wb.deleteSelection()
        XCTAssertNotNil(wb.graph.wire(w), "deleting a wire is refused")
        XCTAssertTrue(wb.palette.isEmpty, "no palette: nothing to add")
        let p0 = wb.layout.positions["intake.decision"]!
        wb.editor.nudge(["intake.decision"], dx: 40, dy: 0)
        XCTAssertNotEqual(wb.layout.positions["intake.decision"], p0, "moving a block is layout, not structure")
        XCTAssertTrue(wb.problems.isEmpty, "the recipe checks do not run on the map")
    }

    func testAMockRealCommandToggleRoundTripsToTheSlotFile() throws {
        let state = tmp + "/state"
        let (m, _) = try mapModel(stateDir: state)
        let matcher = "docket-change-to-action/matcher"
        let b = try XCTUnwrap(m.workbench.graph.block(matcher))
        XCTAssertEqual(m.slotKey(b), "matcher")
        XCTAssertEqual(m.choice(for: b), .mock)
        XCTAssertEqual(m.workbench.graph.block(matcher)?.tag, .mock)
        XCTAssertNil(m.choice(for: m.workbench.graph.block("docket-change-to-action/guard")!), "real code has no slot")

        XCTAssertTrue(m.setSlot(matcher, .command, command: ["/bin/cat"]), m.message ?? "")
        let file = state + "/state.json"
        var saved = try JSONValue(data: Data(contentsOf: URL(fileURLWithPath: file)))
        XCTAssertEqual(saved["slots"]?["matcher"]?["kind"]?.string, "command")
        XCTAssertEqual(saved["slots"]?["matcher"]?["command"]?.strings, ["/bin/cat"])
        XCTAssertEqual(m.workbench.graph.block(matcher)?.tag, .plugIn, "the map redraws PLUG-IN")
        XCTAssertFalse(m.isAllMocks)

        // A fresh emulator on the same state reads the slot back, and so does a fresh map.
        let (m2, e2) = try mapModel(stateDir: state)
        XCTAssertEqual(e2.call("GET", "/emulator/status")["slots"]?["matcher"]?["kind"]?.string, "command")
        XCTAssertEqual(m2.choice(for: m2.workbench.graph.block(matcher)!), .command)

        // Real: a local model file (refused while the file does not exist).
        XCTAssertFalse(m2.setSlot(matcher, .real, path: tmp + "/missing.onnx"))
        XCTAssertTrue(m2.message?.contains("no file at") == true, m2.message ?? "")
        let model = tmp + "/matcher.onnx"
        FileManager.default.createFile(atPath: model, contents: Data([0]))
        XCTAssertTrue(m2.setSlot(matcher, .real, path: model))
        saved = try JSONValue(data: Data(contentsOf: URL(fileURLWithPath: file)))
        XCTAssertEqual(saved["slots"]?["matcher"]?["kind"]?.string, "local-file")
        XCTAssertEqual(m2.choice(for: m2.workbench.graph.block(matcher)!), .real)

        // Back to mock: the slot leaves the file.
        XCTAssertTrue(m2.setSlot(matcher, .mock))
        saved = try JSONValue(data: Data(contentsOf: URL(fileURLWithPath: file)))
        XCTAssertNil(saved["slots"]?["matcher"])
        XCTAssertTrue(m2.isAllMocks)
        XCTAssertEqual(m2.workbench.graph.block(matcher)?.tag, .mock)
    }

    func testARestrictedZoneSetOnTheMapShowsEveryFlowOutOfIt() throws {
        let root = try writableCopy()
        let (m, _) = try mapModel(root: root)
        XCTAssertTrue(m.workbench.boundaryFlows.isEmpty, "Acme has no zones")
        let inside = ["document-to-record/reader", "document-to-record/field_check"].filter { m.workbench.graph.block($0) != nil }
        let fallback = Array(m.workbench.graph.blocks.filter { SystemMap.split($0.id).recipe == "document-to-record" && $0.typeRef?.part == .role }.prefix(2).map(\.id))
        let zone = inside.count == 2 ? inside : fallback
        XCTAssertEqual(zone.count, 2)
        for id in zone { XCTAssertTrue(m.setZone(id, .restricted), m.message ?? "") }
        XCTAssertEqual(m.zoneFile(zone[0]), "recipes/document-to-record.layout.json")
        XCTAssertEqual(m.zoneClass(zone[0]), .restricted)
        let g = m.workbench.graph
        let expected = Set(g.wires.filter { zone.contains($0.from.block) && !zone.contains($0.to.block) }.map(\.id))
        XCTAssertFalse(expected.isEmpty)
        XCTAssertEqual(Set(m.workbench.boundaryFlows.map(\.wire)), expected, "every flow out of the restricted zone, and only those")
        XCTAssertEqual(m.flowsOut, expected.count)
        XCTAssertTrue(m.runLine.contains("leave a restricted zone"))
        m.setShowsBoundary(false)
        XCTAssertTrue(m.workbench.boundaryFlows.isEmpty)
        m.setShowsBoundary(true)
        XCTAssertEqual(m.workbench.boundaryFlows.count, expected.count)
        // Collapsing keeps the zone round the recipe's block.
        m.toggleCollapsed("document-to-record")
        XCTAssertEqual(m.zoneClass(SystemMap.collapsedId("document-to-record")), .restricted)
        XCTAssertNotNil(m.workbench.graph.block(SystemMap.collapsedId("document-to-record")))
        m.toggleCollapsed("document-to-record")
        XCTAssertNotNil(m.workbench.graph.block(zone[0]))
    }

    func testCaseTokensSitAtMapIdsAndAGateIsAnsweredOnTheMap() throws {
        let (m, e) = try mapModel()
        let a = Self.intake(e, "r01")
        _ = e.call("POST", "/cases/\(a)/run")
        _ = Self.intake(e, "r09")   // held for a person at intake
        let f = try XCTUnwrap(m.setShowsTokens(true, poll: false))
        f.reviewer = "rev-acme-gc-reg"
        XCTAssertEqual(m.workbench.tokens["docket-change-to-action/review"], InFlightFormat.caseLabel(a))
        XCTAssertNotNil(m.workbench.tokens[SystemMap.person])
        XCTAssertEqual(m.workbench.states["docket-change-to-action/review"], .wait)
        m.toggleCollapsed("docket-change-to-action")
        XCTAssertTrue(m.showsTokens, "the overlay follows a rebuild")
        XCTAssertEqual(m.workbench.tokens[SystemMap.collapsedId("docket-change-to-action")], InFlightFormat.caseLabel(a))
        m.toggleCollapsed("docket-change-to-action")
        let c = try XCTUnwrap(m.workbench.inFlight?.waiting.first)
        XCTAssertTrue(m.workbench.inFlight!.answer(c, "approve"))
        XCTAssertNil(m.workbench.tokens["docket-change-to-action/review"])
        m.setShowsTokens(false)
        XCTAssertFalse(m.showsTokens)
    }

    func testDoubleClickOpensTheOwningWorkbenchBesideTheMapOrInTheHost() throws {
        let (m, _) = try mapModel()
        m.workbench.onOpenBlock?("docket-change-to-action/matcher")   // what BlockView's double-click calls
        XCTAssertEqual(m.splitRecipe, "docket-change-to-action")
        XCTAssertEqual(m.split?.selection, .block("matcher"))
        XCTAssertEqual(m.split?.definitionURL?.lastPathComponent, "docket-change-to-action.yaml")
        m.closeSplit()
        XCTAssertNil(m.split)
        m.open("intake.decision")
        XCTAssertNil(m.split)
        XCTAssertTrue(m.message?.contains("Intake place") == true)

        var asked: [SystemMapOpenRequest] = []
        m.onOpenRecipe = { asked.append($0) }
        m.open("obligation-lookup/review")
        XCTAssertNil(m.split, "a host (F3's Factory) takes it instead")
        XCTAssertEqual(asked.first?.recipe, "obligation-lookup")
        XCTAssertEqual(asked.first?.block, "review")
    }

    // MARK: Snapshots

    func render(_ m: SystemMapModel, _ theme: ThemeName, _ name: String) throws {
        let size = CGSize(width: 1500, height: 940)
        m.workbench.viewport = CGSize(width: m.split == nil ? 1200 : 620, height: 940 - 46 - 92 - 34 - 44)
        m.workbench.fit()
        let r = ImageRenderer(content: SystemMapView(model: m, theme: theme, snapshot: true).frame(width: size.width, height: size.height))
        r.scale = 2
        let img = try XCTUnwrap(r.cgImage)
        let png = try XCTUnwrap(NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:]))
        try png.write(to: WorkbenchSnapshotTests.out.appendingPathComponent(name + ".png"))
        XCTAssertEqual(img.width, 3000)
    }

    func testSnapshotsInLightAndDark() throws {
        for theme in [ThemeName.daylight, .midnight] {
            let suffix = theme.isDark ? "dark" : "light"
            let root = try writableCopy()
            let (m, e) = try mapModel(root: root)
            for id in ["r01", "r05"] { let c = Self.intake(e, id); _ = e.call("POST", "/cases/\(c)/run") }
            _ = Self.intake(e, "r03")
            _ = Self.intake(e, "r09")
            m.setShowsTokens(true, poll: false)
            m.setZone("docket-change-to-action/interpreter", .restricted)
            m.workbench.selection = .block("docket-change-to-action/matcher")
            try render(m, theme, "f7-map-1-tokens-boundary-\(suffix)")
            m.toggleCollapsed("document-to-record"); m.toggleCollapsed("obligation-lookup")
            m.workbench.selection = .none
            try render(m, theme, "f7-map-2-collapsed-\(suffix)")
            m.expandAll()
            m.open("docket-change-to-action/matcher")
            try render(m, theme, "f7-map-3-split-\(suffix)")
            try? FileManager.default.removeItem(atPath: root)
        }
    }
}

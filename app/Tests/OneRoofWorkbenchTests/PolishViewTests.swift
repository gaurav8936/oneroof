import XCTest
import SwiftUI
import AppKit
@testable import OneRoofWorkbench
@testable import OneRoofCore

/// LAB-2802 · LAB-2803 · the polish lane as the person sees it: Draw this repo scanning off the main thread (progress,
/// Cancel), per-field zones over the canvas and the `fields:` editors on an intent and an agent, a port-type rename in
/// the type editor (one undo step), the board's X1 fix undone, the type editor's headings in the dark theme, connector
/// mappings per routed system, and a write block's route edited in the Factory inspector. Snapshots, light and dark, go
/// to `app/build/test-artifacts/polish/` (gitignored).
@MainActor
final class PolishViewTests: XCTestCase {
    static var out: URL {
        let u = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("build/test-artifacts/polish")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    static var reference: String { WorkbenchSnapshotTests.reference }

    var tmp = ""
    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("polishv-\(UUID().uuidString.prefix(8))").path
        try FileManager.default.createDirectory(atPath: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(atPath: tmp) }

    func acmeCopy(_ name: String = "acme-\(UUID().uuidString.prefix(6))") throws -> String {
        let p = tmp + "/" + name
        try FileManager.default.copyItem(atPath: Self.reference, toPath: p)
        try? FileManager.default.removeItem(atPath: p + "/emulator-state")
        if var sys = SystemProjectChecks.read(p, "system.yaml"), sys["read_only"] != nil {
            sys = sys.setting(["read_only": false]); try BuildPlaceFiles.write(sys, project: p, rel: "system.yaml")
            _ = try? ProjectManifest.refresh(project: p, paths: ["system.yaml"])
        }
        return p
    }

    @discardableResult
    func render<V: View>(_ v: V, _ size: CGSize, _ name: String) throws -> NSBitmapImageRep {
        let r = ImageRenderer(content: v.frame(width: size.width, height: size.height))
        r.scale = 2
        let img = try XCTUnwrap(r.cgImage, "rendered \(name)")
        let rep = NSBitmapImageRep(cgImage: img)
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: Self.out.appendingPathComponent(name + ".png"))
        var seen = Set<UInt32>()
        for y in stride(from: 0, to: rep.pixelsHigh, by: max(1, rep.pixelsHigh / 60)) {
            for x in stride(from: 0, to: rep.pixelsWide, by: max(1, rep.pixelsWide / 60)) {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                seen.insert(UInt32(c.redComponent * 31) << 10 | UInt32(c.greenComponent * 31) << 5 | UInt32(c.blueComponent * 31))
            }
        }
        XCTAssertGreaterThan(seen.count, 8, "\(name) is not blank")
        return rep
    }

    func themes(_ body: (ThemeName, String) throws -> Void) rethrows {
        for theme in [ThemeName.daylight, .midnight] { try body(theme, theme.isDark ? "dark" : "light") }
    }

    func designer(_ project: String, _ recipe: String = "docket-change-to-action") throws -> WorkbenchModel {
        let m = try WorkbenchModel.designer(recipe: URL(fileURLWithPath: project + "/recipes/\(recipe).yaml"))
        m.viewport = CGSize(width: 1440 - 232 - 300, height: 900 - 46 - 30 - 40)
        m.fit()
        return m
    }

    func inspector(_ m: WorkbenchModel, _ theme: ThemeName) -> some View {
        DesignerInspector(model: m, scrolls: false, interactive: false).environment(\.wbTheme, theme.tokens)
            .environment(\.colorScheme, theme.isDark ? .dark : .light)
            .background(theme.tokens.window.color)
    }

    // MARK: LAB-2802 · 2 · Draw this repo off the main thread

    func testDrawThisRepoScansOffTheMainThreadWithProgressAndCancel() throws {
        let p = try acmeCopy()
        let repo = tmp + "/repo"
        try FileManager.default.createDirectory(atPath: repo + "/pkg", withIntermediateDirectories: true)
        for i in 0..<400 { try "x = \(i)\n".write(toFile: repo + "/pkg/m\(i).py", atomically: true, encoding: .utf8) }
        try CodeImport.examples[.crew]!.write(toFile: repo + "/crew.yaml", atomically: true, encoding: .utf8)
        let m = try designer(p, "obligation-lookup")
        m.drawRepoPick = repo
        let before = m.graph, steps = m.undoSteps
        // Started: the call returns at once; the scan runs on another thread and the box shows the progress line.
        let done = expectation(description: "the run ended")
        m.startDrawThisRepo { done.fulfill() }
        let scan = try XCTUnwrap(m.drawRepoScan, "a scan is in progress")
        XCTAssertTrue(scan.line.hasPrefix("Reading "), scan.line)
        XCTAssertNil(m.drawn, "nothing proposed yet")
        m.startDrawThisRepo()   // a second press while it runs is ignored
        try themes { theme, mode in try render(inspector(m, theme), CGSize(width: 320, height: 1300), "polish-draw-repo-progress-\(mode)") }
        wait(for: [done], timeout: 60)
        XCTAssertNil(m.drawRepoScan)
        let prop = try XCTUnwrap(m.drawn?.proposal, m.drawn?.refusal ?? "")
        XCTAssertEqual(prop.scan.looked, 401)
        XCTAssertEqual(prop.scan.found.map(\.path), ["crew.yaml"])
        XCTAssertEqual(m.graph, before, "proposing changes nothing on the canvas")
        XCTAssertEqual(m.undoSteps, steps)
        // Cancel: the run ends with "cancelled", and nothing changes.
        m.dismissDrawnRepo()
        let cancelled = expectation(description: "cancelled")
        m.startDrawThisRepo { cancelled.fulfill() }
        m.cancelDrawThisRepo()
        XCTAssertTrue(m.drawRepoScan?.line.hasSuffix("cancelling") ?? false)
        wait(for: [cancelled], timeout: 60)
        XCTAssertNil(m.drawRepoScan)
        XCTAssertNil(m.drawn?.proposal)
        XCTAssertEqual(m.drawn?.refusal, DrawRepo.cancelled)
        XCTAssertEqual(m.graph, before)
        XCTAssertEqual(m.undoSteps, steps)
        try themes { theme, mode in try render(inspector(m, theme), CGSize(width: 320, height: 1300), "polish-draw-repo-cancelled-\(mode)") }
    }

    // MARK: LAB-2802 · 3 · per-field zones and the fields: editors

    func testFieldZonesOverlayTheCanvasAndFieldsAreEditedOnAnIntentAndAnAgent() throws {
        let p = try acmeCopy()
        // The agent builder: the matcher is given filer_ssn (restricted).
        let ab = try AgentBuilderModel(project: p, agent: "matcher")
        ab.selectedSlot = .permissions
        XCTAssertTrue(ab.setField("filer_ssn", class: "restricted"), ab.message ?? "")
        XCTAssertFalse(ab.setField("x", class: "secret"))
        XCTAssertTrue(ab.messageIsRefusal)
        XCTAssertEqual(ab.builder.fields, ["filer_ssn": "restricted"])
        let f5 = IntakeAgentsBuildViewTests()
        try themes { theme, mode in
            try render(f5.page(theme, place: "Agents", tabs: f5.agentTabs, tab: "builder") { AgentsBuildView(model: ab, interactive: false) }, f5.size, "polish-agent-fields-\(mode)")
        }
        XCTAssertTrue(ab.save(), ab.message ?? "")
        // The board: the request of reg_change_assess carries docket_number (public).
        let im = try IntakeBuildModel(project: p)
        im.select(card: "reg_change_assess")
        XCTAssertTrue(im.setField(intent: "reg_change_assess", "docket_number", class: "public"), im.message ?? "")
        XCTAssertTrue(im.setField(intent: "reg_change_assess", "filer_ssn", class: nil))
        XCTAssertTrue(im.removeField(intent: "reg_change_assess", "filer_ssn"))
        XCTAssertEqual(im.board.fields(ofIntent: "reg_change_assess"), ["docket_number": "public"])
        try themes { theme, mode in
            try render(f5.page(theme, place: "Intake", tabs: f5.intakeTabs, tab: "board") { IntakeBuildView(model: im, interactive: false) }, f5.size, "polish-intent-fields-\(mode)")
        }
        im.undo()
        XCTAssertEqual(im.board.fields(ofIntent: "reg_change_assess"), ["docket_number": "public", "filer_ssn": ""], "board undo steps back one field edit")
        XCTAssertTrue(im.save())
        // The Designer: the overlay traces filer_ssn from the matcher downstream.
        let m = try designer(p)
        let f = try XCTUnwrap(m.fieldTrace.field("filer_ssn"))
        XCTAssertEqual(f.entries, ["matcher"])
        XCTAssertTrue(f.reached.contains("interpreter"))
        XCTAssertFalse(m.showsFieldZones)
        m.toggleFieldZones()
        XCTAssertTrue(m.showsFieldZones)
        m.checkNow(announce: false)
        XCTAssertTrue(m.problems.contains { $0.check == "C2" && $0.message.contains("it enters at matcher") }, m.problems.map(\.message).joined(separator: "\n"))
        try themes { theme, mode in
            try render(WorkbenchView(model: m, theme: theme, snapshot: true), CGSize(width: 1440, height: 900), "polish-field-zones-\(mode)")
        }
        m.selection = .none
        try themes { theme, mode in try render(inspector(m, theme), CGSize(width: 320, height: 1500), "polish-field-zones-box-\(mode)") }
        m.toggleFieldZones()
        XCTAssertFalse(m.showsFieldZones)
    }

    // MARK: LAB-2802 · 4 · a port-type rename rewrites every reference, as one undo step

    func testRenamingAPortTypeInTheTypeEditorRewritesEveryReferenceAndUndoesInOneStep() throws {
        let p = try acmeCopy()
        let e = AgentTypeEditorModel(project: p)
        e.newPortId = "summary"; e.newPortCarries = "a summary"; e.addPortType()
        e.id = "summariser"; e.name = "Summariser"
        e.takes = [PortRow(name: "document", type: "document")]; e.gives = [PortRow(name: "summary", type: "summary")]
        XCTAssertTrue(e.save(), e.message ?? "")
        var ww = try XCTUnwrap(SystemProjectChecks.read(p, "agents/warrant-writer.yaml"))
        ww = ww.setting(["ports": .object(["outputs": .array([.object(["name": "summary", "type": "summary"])])])])
        try BuildPlaceFiles.write(ww, project: p, rel: "agents/warrant-writer.yaml")
        let wwBefore = FileManager.default.contents(atPath: p + "/agents/warrant-writer.yaml")
        e.new()   // the form no longer holds the type
        e.editPortType("summary")
        e.newPortId = "precis"
        e.addPortType()
        XCTAssertFalse(e.messageIsError, e.message ?? "")
        XCTAssertTrue(e.message?.contains("Renamed summary to precis in 2 places") ?? false, e.message ?? "")
        XCTAssertEqual(ProjectTypes.load(project: p).portTypes.map(\.id), ["precis"])
        XCTAssertEqual(ProjectTypes.load(project: p).agentTypes.first?.gives.first?.decl.type, PortType("precis"))
        XCTAssertEqual(SystemProjectChecks.read(p, "agents/warrant-writer.yaml")?["ports"]?["outputs"]?.array.first?["type"]?.string, "precis")
        XCTAssertTrue(e.canUndo)
        try themes { theme, mode in
            try render(AgentTypeEditorView(model: e, theme: theme, snapshot: true), CGSize(width: 1440, height: 860), "polish-port-rename-\(mode)")
        }
        // One ⌘Z: every file as it was.
        e.undo()
        XCTAssertFalse(e.canUndo)
        XCTAssertEqual(ProjectTypes.load(project: p).portTypes.map(\.id), ["summary"])
        XCTAssertEqual(FileManager.default.contents(atPath: p + "/agents/warrant-writer.yaml"), wwBefore)
        XCTAssertEqual(e.types.portTypes.map(\.id), ["summary"])
    }

    // MARK: LAB-2802 · 5 · the board's X1 fix is undoable

    func testTheBoardsX1FixIsUndoneByBoardUndo() throws {
        let f5 = IntakeAgentsBuildViewTests()
        let p = try acmeCopy()
        let m = try IntakeBuildModel(project: p)
        XCTAssertTrue(m.addUseCase("rate cases", title: "Rate cases", recipe: "docket-change-to-action", restricted: false))
        XCTAssertTrue(m.save())
        let recipe = p + "/recipes/docket-change-to-action.yaml"
        let before = try Data(contentsOf: URL(fileURLWithPath: recipe))
        m.select(lane: "rate_cases")
        XCTAssertTrue(m.applyRecipeFix("rate_cases"), m.message ?? "")
        XCTAssertTrue(m.message?.contains("Undo puts it back") ?? false)
        XCTAssertNil(m.board.recipeUseCaseFix("rate_cases"))
        XCTAssertTrue(m.canUndo)
        try themes { theme, mode in
            try render(f5.page(theme, place: "Intake", tabs: f5.intakeTabs, tab: "board") { IntakeBuildView(model: m, interactive: false) }, f5.size, "polish-board-x1-fixed-\(mode)")
        }
        m.undo()
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: recipe)), before, "the recipe's bytes are back")
        XCTAssertNotNil(m.board.recipeUseCaseFix("rate_cases"), "the fix is offered again")
        XCTAssertEqual(m.message, "undone: recipes/docket-change-to-action.yaml is as it was")
        XCTAssertEqual(CrossPlaceChecks.run(project: p).problems.filter { $0.check == "X1" }.map(\.message), ["use case rate_cases routes to docket-change-to-action, whose use_case is regulatory_dockets"])
        try themes { theme, mode in
            try render(f5.page(theme, place: "Intake", tabs: f5.intakeTabs, tab: "board") { IntakeBuildView(model: m, interactive: false) }, f5.size, "polish-board-x1-undone-\(mode)")
        }
    }

    // MARK: LAB-2802 · 6 · the type editor's headings read in the dark theme

    func testTheTypeEditorsHeadingsMeetContrastInBothThemes() throws {
        // The tokens the headings use, on the editor's window: headings text (≥ 4.5), sub-lines and labels ≥ 3.
        for theme in [ThemeName.daylight, .graphite, .midnight] {
            let t = theme.tokens
            XCTAssertGreaterThanOrEqual(RGB.contrast(t.text.over(t.window), t.window), 4.5, "\(theme) heading")
            XCTAssertGreaterThanOrEqual(RGB.contrast(t.text2.over(t.window), t.window), 3, "\(theme) sub-line")
            XCTAssertGreaterThanOrEqual(RGB.contrast(t.text3.over(t.window), t.window), 3, "\(theme) field label")
        }
        // As drawn: the "New agent type" heading's ink on the Midnight window, measured from the pixels.
        let e = AgentTypeEditorModel(project: try acmeCopy())
        for theme in [ThemeName.daylight, .midnight] {
            let rep = try render(AgentTypeEditorView(model: e, theme: theme, snapshot: true), CGSize(width: 1440, height: 860),
                                 "polish-type-editor-\(theme.isDark ? "dark" : "light")")
            let bg = theme.tokens.window
            var best = 1.0
            // The heading's line: 20 pt in, 20–40 pt down, at 2×.
            for y in stride(from: 44, to: 76, by: 1) {
                for x in stride(from: 40, to: 400, by: 2) {
                    guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                    let px = RGB(UInt32(c.redComponent * 255 + 0.5) << 16 | UInt32(c.greenComponent * 255 + 0.5) << 8 | UInt32(c.blueComponent * 255 + 0.5))
                    best = max(best, RGB.contrast(px, bg))
                }
            }
            XCTAssertGreaterThanOrEqual(best, 4.5, "\(theme): the heading's ink reads on the window (measured \(String(format: "%.2f", best)):1)")
        }
    }

    // MARK: LAB-2803 · 2 · connector mappings per routed system

    func testTheConnectorsInspectorMapsEachRoutedSystem() throws {
        let p = try acmeCopy()
        let m = ConnectorsModel(project: p, readOnly: false)
        let w = try XCTUnwrap(m.design.writes.first { $0.id == "document-to-record/record_write" })
        m.workbench.selection = .block(ConnectorDesign.writeBlock(w))
        XCTAssertEqual(m.palette.first?.1.first?.sub, "for contract-register", "the palette offers the first system with no connector")
        m.addConnector(system: "contract-register", kind: "records")
        m.workbench.selection = .block(ConnectorDesign.writeBlock(w))
        XCTAssertEqual(m.palette.first?.1.first?.sub, "for erp")
        m.addConnector(system: "erp", kind: "erp")
        m.map(w.id, "document", to: "document_ref", on: "contract-register")
        m.map(w.id, "reviewer", to: "approver", on: "erp")
        m.workbench.selection = .block(ConnectorDesign.writeBlock(w))
        XCTAssertEqual(m.headline.hasPrefix("0 of"), true, "vendor-risk is still a stand-in: not mapped")
        XCTAssertEqual(m.workbench.graph.wires.filter { $0.id.hasPrefix("maps:\(w.id)@") }.count, 3)
        let f9 = F9Batch2ViewTests()
        try themes { theme, mode in
            try render(f9.page("Ship", F9Batch2ViewTests.shipTabs, "Connectors", theme) { ConnectorsView(model: m, theme: theme, snapshot: true) },
                       F9Batch2ViewTests.size, "polish-connectors-routed-\(mode)")
        }
        let back = ConnectorDesign.load(project: p)
        XCTAssertEqual(back.connectors(serving: w).map { $0.mapping(for: w.id).count }, [1, 1, 0])
    }

    // MARK: LAB-2803 · 3 · the Factory write inspector edits routes

    func testTheWriteInspectorEditsARouteAsUndoSteps() throws {
        let p = try acmeCopy()
        let m = try designer(p, "document-to-record")
        m.selection = .block("record_write")
        let steps = m.undoSteps
        m.setWriteRouteSystem("record_write", value: "nda", system: "contract-register")
        XCTAssertEqual(m.undoSteps, steps + 1)
        XCTAssertEqual(GraphEditor.writeRoute(try XCTUnwrap(m.graph.block("record_write")))?.systems.map(\.value), ["contract", "invoice", "nda", "soc2"])
        m.setWriteRouteSystem("record_write", value: "soc2", system: " ")
        XCTAssertTrue(m.message?.contains("needs the system") ?? false, m.message ?? "")
        XCTAssertEqual(m.undoSteps, steps + 1, "a refusal is no step")
        try themes { theme, mode in try render(inspector(m, theme), CGSize(width: 320, height: 1200), "polish-write-route-\(mode)") }
        m.undo()
        XCTAssertEqual(GraphEditor.writeRoute(try XCTUnwrap(m.graph.block("record_write")))?.systems.map(\.value), ["contract", "invoice", "soc2"])
    }
}

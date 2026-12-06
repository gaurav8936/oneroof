import XCTest
import SwiftUI
import AppKit
@testable import OneRoofWorkbench
@testable import OneRoofCore

/// LAB-2644 · LAB-2638 · LAB-2640 · V2 F9 batch 3 · as the person sees them: Evals › Watch (a drift watch read on the
/// record, matcher v2 run as a shadow beside the matcher with its disagreements listed, a scheduled exam), the
/// capability overlay on the system map (Acme's coverage of the 85 as the legend) and on a recipe with the run bar's
/// projection, and a factory blueprint imported as a draft with its ghost. Snapshots, light and dark, go to
/// `app/build/test-artifacts/f9b3/` (gitignored).
@MainActor
final class F9Batch3ViewTests: XCTestCase {
    static var out: URL {
        let u = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("build/test-artifacts/f9b3")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    static var reference: String { WorkbenchSnapshotTests.reference }

    var tmp = ""
    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("f9b3v-\(UUID().uuidString.prefix(8))").path
        try FileManager.default.createDirectory(atPath: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(atPath: tmp) }

    func acmeCopy() throws -> String {
        let p = tmp + "/acme-\(UUID().uuidString.prefix(6))"
        try FileManager.default.copyItem(atPath: Self.reference, toPath: p)
        try? FileManager.default.removeItem(atPath: p + "/emulator-state")
        var sys = try XCTUnwrap(SystemProjectChecks.read(p, "system.yaml"))
        sys = sys.setting(["read_only": false])
        try BuildPlaceFiles.write(sys, project: p, rel: "system.yaml")
        _ = try? ProjectManifest.refresh(project: p, paths: ["system.yaml"])
        return p
    }

    @discardableResult
    func render<V: View>(_ v: V, _ size: CGSize, _ name: String) throws -> CGImage {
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
        return img
    }

    func page<C: View>(_ place: String, _ tabs: [String], _ tab: String, _ theme: ThemeName, @ViewBuilder _ content: () -> C) -> some View {
        let t = theme.tokens
        return VStack(spacing: 0) {
            BuildPlaceHeader(place: place, mode: .constant(.build), tabs: tabs, tab: .constant(tab), interactive: false) {
                HStack(spacing: 14) {
                    Text("DESIGNING  Acme 2015 · my copy ▾").wbFont(12, .semibold).foregroundStyle(t.text.color)
                    Text("RUNNING ON ● Emulator · 127.0.0.1:8115 ▾").wbFont(12, .semibold).foregroundStyle(t.text.color)
                }
            }
            content()
        }
        .environment(\.wbTheme, t)
        .background(t.window.color)
    }

    static let size = CGSize(width: 1440, height: 1000)
    func fit(_ wb: WorkbenchModel) {
        wb.viewport = CGSize(width: 1440 - 232 - 300, height: 1000 - 92 - 46 - 40 - 48)
        wb.fit()
    }
    func themes(_ body: (ThemeName, String) throws -> Void) rethrows {
        for theme in [ThemeName.daylight, .midnight] { try body(theme, theme.isDark ? "dark" : "light") }
    }
    static let evalsTabs = ["Golden set builder", "Exam runs", "Watch"]

    // MARK: Evals › Watch (LAB-2644)

    func testTheWatchWorkbenchReadsDriftRunsTheShadowAndSchedulesAnExamAndSnapshots() throws {
        let p = try acmeCopy()
        let throwaway = EmulatorEngine(project: try SystemProject.load(p), stateDir: nil)
        XCTAssertEqual(PipelineRunner.run(TrainingPipeline.load(project: p), project: p, engine: throwaway, python: "/usr/bin/true").registered?.version, 2)
        let e = EmulatorEngine(project: try SystemProject.load(p), stateDir: nil)
        let m = WatchModel(project: p, readOnly: false, engine: e)
        m.now = { ISO8601DateFormatter().date(from: "2026-12-07T02:00:30Z")! }
        XCTAssertEqual(m.design.shadows.map(\.candidate), ["matcher v2"])
        XCTAssertEqual(m.palette.flatMap(\.1).map(\.id), ["watch.drift", "watch.shadow", "watch.ondrift", "schedule.dockets", "schedule.documents", "schedule.intents"])
        // The record, a baseline, a reading.
        let r01 = try XCTUnwrap(e.project.requests.first { $0["id"]?.string == "r01" })
        for ref in e.dockets() {
            var body = r01
            if case .object(var o) = body { o["expected"] = nil; o["teaches"] = nil; o["id"] = nil; o["attachments"] = .array([.object(["kind": "docket_pair", "ref": .string(ref)])]); body = .object(o) }
            if let cid = e.call("POST", "/intake", body)["case_id"]?.string { _ = e.call("POST", "/cases/\(cid)/run") }
        }
        let w = try XCTUnwrap(m.design.watches.first)
        m.setBaseline(w.id)
        XCTAssertNil(m.message, m.message ?? "")
        XCTAssertNotNil(m.design.watch(w.id)?.baseline)
        XCTAssertEqual(m.readings[w.id]?.verdict, .holds)
        XCTAssertEqual(m.workbench.states[WatchDesign.watchBlock(w.id)], .lit)
        // The shadow beside the matcher: disagreements listed, the sink waits on a person, nothing written by the run.
        let files = RunStore.fileHashes(p)
        let s = try XCTUnwrap(m.design.shadows.first)
        let run = try XCTUnwrap(m.runShadow(s.id))
        XCTAssertFalse(run.disagreements.isEmpty)
        XCTAssertEqual(RunStore.fileHashes(p), files, "the shadow writes nothing")
        XCTAssertEqual(m.workbench.states[WatchDesign.sinkBlock(s.id)], .wait)
        XCTAssertEqual(m.workbench.graph.wire("d.\(s.id)")?.properties["chip"]?.string, run.chip)
        XCTAssertEqual(m.line, run.line)
        // A scheduled exam from the palette (a trigger in triggers.yaml) runs when due.
        let add = try XCTUnwrap(m.palette.flatMap(\.1).first { $0.id == "schedule.dockets" })
        add.action()
        XCTAssertNil(m.message, m.message ?? "")
        XCTAssertEqual(m.design.schedule.count, 1)
        XCTAssertNotNil(TriggerDesign.load(project: p).triggers.first { $0.starts == "exam:dockets" })
        let fires = m.runDueExams()
        XCTAssertEqual(fires.map(\.set), ["dockets"])
        XCTAssertNotNil(m.workbench.states[WatchDesign.examBlock("dockets")])
        m.workbench.selection = .block(WatchDesign.sinkBlock(s.id))
        try themes { theme, sfx in
            fit(m.workbench)
            try render(page("Evals", Self.evalsTabs, "Watch", theme) { WatchView(model: m, theme: theme, snapshot: true) }, Self.size, "f9b3-watch-shadow-\(sfx)")
        }
        m.workbench.selection = .block(WatchDesign.watchBlock(w.id))
        try render(page("Evals", Self.evalsTabs, "Watch", .daylight) { WatchView(model: m, theme: .daylight, snapshot: true) }, Self.size, "f9b3-watch-drift-light")
        // The reference: drawn, read-only.
        let ref = WatchModel(project: Self.reference)
        XCTAssertTrue(ref.readOnly)
        XCTAssertTrue(ref.palette.flatMap(\.1).allSatisfy { !$0.enabled })
    }

    // MARK: Capability overlay (LAB-2638)

    func testTheSystemMapShowsAcmesCoverageOfThe85AsTheLegendAndSnapshots() throws {
        let sp = try SystemProject.load(Self.reference)
        let map = try SystemMapModel(project: sp, engine: nil)
        let wb = map.workbench
        XCTAssertFalse(wb.showsCapabilities)
        XCTAssertNil(wb.capabilityLegend, "the project pass runs only when the overlay is switched on")
        wb.toggleCapabilities()
        XCTAssertTrue(wb.showsCapabilities)
        let legend = try XCTUnwrap(wb.capabilityLegend)
        XCTAssertEqual(legend, CapabilityOverlay.coverage(project: Self.reference))
        XCTAssertEqual(wb.legendCoverage.total, 85)
        XCTAssertTrue(wb.blockCapabilities["intake.input_gate"]?.contains("intake:Input safety gate") == true)
        try themes { theme, sfx in
            fit(wb)
            try render(page("Emulator", ["System map", "Dataset", "Triggers"], "System map", theme) { WorkbenchView(model: wb, theme: theme, snapshot: true) },
                       Self.size, "f9b3-capabilities-map-\(sfx)")
        }
    }

    func testARecipeCanvasLightsItsBlocksAndTheRunBarProjectsCostAndP50AndSnapshots() throws {
        let p = try acmeCopy()
        let m = try WorkbenchModel.designer(recipe: URL(fileURLWithPath: p + "/recipes/docket-change-to-action.yaml"))
        let e = EmulatorEngine(project: try SystemProject.load(p), stateDir: nil)
        let cid = try XCTUnwrap(e.call("POST", "/intake", e.project.requests.first { $0["id"]?.string == "r01" }!)["case_id"]?.string)
        _ = e.call("POST", "/cases/\(cid)/run")
        m.projection = CostProjection.load(project: p, recipe: "docket-change-to-action", graph: m.graph, engine: e, store: RunStore(base: tmp + "/runs", key: "acme"))
        XCTAssertTrue(m.projection?.runBarLine.hasPrefix("projected $") == true)
        m.toggleCapabilities()
        XCTAssertTrue(m.blockCapabilities["matcher"]?.contains("agents:Classic models") == true)
        XCTAssertEqual(m.legendCoverage, CapabilityOverlay.coverage(m.graph), "a recipe's legend is its own blocks")
        try themes { theme, sfx in
            fit(m)
            try render(VStack(spacing: 0) { WorkbenchView(model: m, theme: theme, snapshot: true) }.environment(\.wbTheme, theme.tokens),
                       Self.size, "f9b3-capabilities-recipe-\(sfx)")
        }
    }

    // MARK: factory import (LAB-2640)

    func testAnImportedBlueprintOpensAsADraftWithItsGhostAndSnapshots() throws {
        let imp = try FactoryBlueprintImport.read(FactoryBlueprintImport.example)
        let p = try acmeCopy()
        let rel = try imp.save(project: p)
        let m = try WorkbenchModel.designer(recipe: URL(fileURLWithPath: p + "/" + rel))
        XCTAssertEqual(m.graph.ghosts.map(\.id), ["reproduce"])
        XCTAssertNotNil(m.graph.block("spec_approval"))
        try themes { theme, sfx in
            fit(m)
            try render(VStack(spacing: 0) { WorkbenchView(model: m, theme: theme, snapshot: true) }.environment(\.wbTheme, theme.tokens),
                       Self.size, "f9b3-blueprint-draft-\(sfx)")
        }
    }
}

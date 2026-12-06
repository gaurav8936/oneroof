import XCTest
import SwiftUI
import AppKit
@testable import OneRoofWorkbench
@testable import OneRoofCore

/// LAB-2562 · Trials T2e · Trials › Scenarios as the person sees it: the tab is built, opens on r01 with its strip,
/// bands and inspector; a drop, an inspector edit and the keyboard all go through the page; save writes the story.
/// Snapshots, light and dark, go to `app/build/test-artifacts/trials/` (gitignored).
@MainActor
final class ScenarioWorkbenchPageTests: XCTestCase {
    var tmp = ""
    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("scn-page-\(UUID().uuidString)").path
        try FileManager.default.createDirectory(atPath: tmp, withIntermediateDirectories: true)
        try FileManager.default.copyItem(atPath: AcmeFacts.t5Reference, toPath: tmp + "/acme")
        let sys = tmp + "/acme/system.yaml"
        let text = try String(contentsOfFile: sys, encoding: .utf8)
        try text.replacingOccurrences(of: "\"read_only\": true", with: "\"read_only\": false").write(toFile: sys, atomically: true, encoding: .utf8)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(atPath: tmp) }

    func testTheScenariosTabOpensTheWorkbenchOnR01AndSnapshots() throws {
        let place = TrialsPlaceModel(projectRoot: tmp + "/acme", base: tmp + "/runs")
        place.load()
        place.tab = .scenarios
        XCTAssertEqual(place.mode, .build)
        let page = try XCTUnwrap(place.scenariosPageModel)
        let wb = try XCTUnwrap(page.workbench)
        XCTAssertEqual(wb.file, "trials/scenarios/r01-go166-rule-change.yaml")
        XCTAssertEqual(wb.probes.count, 6)
        try wb.perform(.selectProbe(5))   // writes, so the inspector shows the matchers
        for theme in [ThemeName.daylight, .midnight] {
            let v = TrialsPlaceView(model: place, theme: theme, snapshot: true)
            let r = ImageRenderer(content: v.frame(width: 1440, height: 1000))
            r.scale = 2
            let img = try XCTUnwrap(r.cgImage)
            let rep = NSBitmapImageRep(cgImage: img)
            try XCTUnwrap(rep.representation(using: .png, properties: [:]))
                .write(to: TrialsPlaceViewTests.out.appendingPathComponent("trials-2-scenario-workbench-\(theme == .daylight ? "light" : "dark").png"))
            XCTAssertEqual(rep.pixelsWide, 2880)
        }
    }

    func testDropsEditsKeysAndSaveGoThroughThePage() throws {
        let page = ScenarioWorkbenchPageModel(projectRoot: tmp + "/acme", base: tmp + "/runs")
        page.load()
        let first = try XCTUnwrap(page.workbench?.file)
        page.step(1)
        XCTAssertNotEqual(page.workbench?.file, first, "▶ opens the next story")
        page.step(-1)
        XCTAssertEqual(page.workbench?.file, first)
        // A new story, built with a drop and the keyboard; refusals become the message and change nothing.
        page.newStory()
        let wb = try XCTUnwrap(page.workbench)
        XCTAssertEqual(wb.scenario.id, "new-story-1")
        page.act { try $0.drop(.probe(.asks), on: .stop("matcher")) }
        XCTAssertNotNil(page.message)
        let r0 = page.revision
        page.act { try $0.drop(.sample("r11"), on: .given) }
        XCTAssertNil(page.message); XCTAssertGreaterThan(page.revision, r0)
        page.act { wb in
            try wb.perform(.palette(XCTUnwrap(wb.paletteIndex(.probe(.refused)))))
            try wb.perform(.target(XCTUnwrap(wb.targetIndex(.stop("intake")))))
            try wb.perform(.place)
        }
        XCTAssertEqual(wb.probes.map(\.kind), [.refused])
        XCTAssertTrue(page.yamlDraft.contains("refused:"), page.yamlDraft)
        // Graph | YAML: the text edited and applied is one undo step.
        page.yamlDraft = page.yamlDraft.replacingOccurrences(of: "id: new-story-1", with: "id: r11-refused-by-hand")
        page.applyYAML()
        XCTAssertEqual(wb.scenario.id, "r11-refused-by-hand")
        page.run()
        XCTAssertTrue(page.runLine.hasPrefix("Passed"), page.runLine)
        page.save()
        XCTAssertEqual(page.message, "Saved trials/scenarios/r11-refused-by-hand.yaml")
        XCTAssertTrue(page.files.contains("trials/scenarios/r11-refused-by-hand.yaml"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: tmp + "/acme/trials/scenarios/r11-refused-by-hand.yaml"))
    }
}

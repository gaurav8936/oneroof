import XCTest
import SwiftUI
import OneRoofCore
@testable import OneRoofWorkbench

@MainActor
final class ChartZoomTests: XCTestCase {
    func testZoomInOutFitAndActualSize() {
        let state = ChartZoomState()
        state.viewportSize = CGSize(width: 600, height: 300)
        state.contentSize = CGSize(width: 1200, height: 600)

        XCTAssertEqual(state.zoom, 1.0, accuracy: 0.0001)
        XCTAssertFalse(state.isTransformed)

        state.zoomIn()
        XCTAssertEqual(state.zoom, 1.25, accuracy: 0.0001)
        XCTAssertTrue(state.isTransformed)

        state.zoomIn()
        XCTAssertEqual(state.zoom, 1.5, accuracy: 0.0001)

        state.zoomOut()
        XCTAssertEqual(state.zoom, 1.25, accuracy: 0.0001)

        state.fit()
        // 576/1200 = 0.48, 276/600 = 0.46 -> 0.46, centered in 600x300
        XCTAssertEqual(state.zoom, 0.46, accuracy: 0.001)
        XCTAssertEqual(state.pan.width, (600 - 1200 * 0.46) / 2, accuracy: 0.5)
        XCTAssertEqual(state.pan.height, (300 - 600 * 0.46) / 2, accuracy: 0.5)

        state.actualSize()
        XCTAssertEqual(state.zoom, 1.0, accuracy: 0.0001)
        XCTAssertEqual(state.pan, .zero)
        XCTAssertFalse(state.isTransformed)
    }

    func testSetZoomAndCenteredActualSize() {
        let state = ChartZoomState()
        state.viewportSize = CGSize(width: 1000, height: 600)
        state.contentSize = CGSize(width: 400, height: 200)

        state.setZoom(1.25)
        XCTAssertEqual(state.zoom, 1.25, accuracy: 0.0001)

        state.setZoom(9.0)
        XCTAssertEqual(state.zoom, state.maxZoom, accuracy: 0.0001)

        state.setZoom(0.01)
        XCTAssertEqual(state.zoom, state.minZoom, accuracy: 0.0001)

        state.actualSize()
        XCTAssertEqual(state.zoom, 1.0, accuracy: 0.0001)
        // Content 400x200 in 1000x600 viewport should be centered at (300, 200), not pinned to (0, 0).
        XCTAssertEqual(state.pan.width, 300, accuracy: 0.5)
        XCTAssertEqual(state.pan.height, 200, accuracy: 0.5)
    }

    func testWorkbenchModelSetZoomAndCenteredActualSize() throws {
        let g = try RecipeCodec().graph(from: Data(RecipesV2.buildAndCheck.json.utf8))
        let model = WorkbenchModel(graph: g, title: "test")
        model.viewport = CGSize(width: 2400, height: 1400)

        model.setZoom(1.5)
        XCTAssertEqual(model.zoom, 1.5, accuracy: 0.0001)
        model.setZoom(10.0)
        XCTAssertEqual(model.zoom, WorkbenchModel.maxZoom, accuracy: 0.0001)

        model.actualSize()
        XCTAssertEqual(model.zoom, 1.0, accuracy: 0.0001)
        let b = model.scene.bounds
        if b.width < 2400 {
            let expectedX = (2400 - b.width) / 2 - b.x
            XCTAssertEqual(model.pan.width, expectedX, accuracy: 1.0)
        }
        if b.height < 1400 {
            let expectedY = (1400 - b.height) / 2 - b.y
            XCTAssertEqual(model.pan.height, expectedY, accuracy: 1.0)
        }
    }

    func testZoomClampsAndAnchorsAroundPointer() {
        let state = ChartZoomState()
        state.viewportSize = CGSize(width: 400, height: 200)
        state.contentSize = CGSize(width: 400, height: 200)

        // Zoom in 2x around (100, 50): point at (100, 50) should remain at (100, 50)
        state.zoom(by: 2.0, around: CGPoint(x: 100, y: 50))
        XCTAssertEqual(state.zoom, 2.0, accuracy: 0.0001)
        XCTAssertEqual(state.pan.width, -100, accuracy: 0.01)
        XCTAssertEqual(state.pan.height, -50, accuracy: 0.01)

        // Upper clamp
        state.zoom(by: 100.0, around: CGPoint(x: 200, y: 100))
        XCTAssertEqual(state.zoom, state.maxZoom, accuracy: 0.0001)

        // Lower clamp
        state.zoom(by: 0.001, around: CGPoint(x: 200, y: 100))
        XCTAssertEqual(state.zoom, state.minZoom, accuracy: 0.0001)
    }

    func testFitNeverExceedsFitMaxZoom() {
        let state = ChartZoomState(fitMaxZoom: 1.0)
        state.viewportSize = CGSize(width: 1000, height: 800)
        state.contentSize = CGSize(width: 300, height: 200)
        state.fit()
        XCTAssertEqual(state.zoom, 1.0, accuracy: 0.0001)
    }

    func testZoomControlsAndContainerRenderNonInteractiveSnapshot() {
        let state = ChartZoomState()
        let view = ZoomableContainer(id: "test.chart", state: state, contentSize: CGSize(width: 300, height: 150), interactive: false) {
            Rectangle().fill(Color.blue).frame(width: 300, height: 150)
        }
        .environment(\.wbTheme, ThemeName.daylight.tokens)
        let host = NSHostingView(rootView: view)
        let size = host.fittingSize
        XCTAssertGreaterThan(size.width, 0)
        XCTAssertGreaterThan(size.height, 0)
    }

    func testWorkbenchModelConformsToCanvasZoomable() {
        let state = ChartZoomState()
        let zoomable: any CanvasZoomable = state
        zoomable.zoomIn()
        XCTAssertGreaterThan(zoomable.zoom, 1.0)
        zoomable.actualSize()
        XCTAssertEqual(zoomable.zoom, 1.0, accuracy: 0.0001)
    }

    func testEvalsAndShipHaveOuterAndSectionBoundingBoxes() throws {
        let ref = WorkbenchSnapshotTests.reference
        let golden = try XCTUnwrap(GoldenSetDesign.load(project: ref, set: "dockets"))
        let gg = golden.graph()
        XCTAssertTrue(gg.frames.contains { $0.id == "budget" && $0.kind == .budget && $0.members.count == gg.blocks.count })
        XCTAssertTrue(gg.frames.contains { $0.id == "lane:sources" })
        XCTAssertTrue(gg.frames.contains { $0.id == "lane:bars" })

        let composer = PackageComposer.load(project: ref, evidence: [])
        let cg = composer.graph()
        XCTAssertTrue(cg.frames.contains { $0.id == "budget" && $0.kind == .budget && $0.members.count == cg.blocks.count })
        XCTAssertTrue(cg.frames.contains { $0.id == "lane:pinned" })
        XCTAssertTrue(cg.frames.contains { $0.id == "lane:gates" })
        XCTAssertTrue(cg.frames.contains { $0.id == "lane:targets" })
    }

    func testIntakeAndAgentsRunOnWorkbenchCanvasWithMarqueeGroupDragAndBoundingBoxes() throws {
        let ref = WorkbenchSnapshotTests.reference

        // Intake › Build on WorkbenchCanvas
        let intake = try IntakeBuildModel(project: ref, readOnly: true)
        let iwb = intake.workbench
        XCTAssertTrue(iwb.graph.frames.contains { $0.id == "budget" && $0.kind == .budget && $0.members.count == iwb.graph.blocks.count })
        XCTAssertGreaterThanOrEqual(iwb.graph.frames.filter { $0.id.hasPrefix("lane:") }.count, 2)
        // Marquee select multiple blocks and move them together
        let ib = iwb.scene.bounds
        iwb.select(in: CanvasRect(x: ib.x - 10, y: ib.y - 10, width: ib.width + 20, height: ib.height + 20), extend: false)
        XCTAssertGreaterThan(iwb.selection.blockIds.count, 4, "marquee selects all blocks inside Intake contract board")
        let reqBefore = try XCTUnwrap(iwb.layout.positions["request"])
        let gateBefore = try XCTUnwrap(iwb.layout.positions["gate"])
        iwb.moveFrame("budget", dx: 48, dy: 32)
        let reqAfter = try XCTUnwrap(iwb.layout.positions["request"])
        let gateAfter = try XCTUnwrap(iwb.layout.positions["gate"])
        XCTAssertEqual(reqAfter.x - reqBefore.x, 48, accuracy: 8.0)
        XCTAssertEqual(gateAfter.y - gateBefore.y, 32, accuracy: 8.0)
        XCTAssertEqual(reqAfter.x - reqBefore.x, gateAfter.x - gateBefore.x, accuracy: 8.0, "whole plot moves together")

        // Agents › Build on WorkbenchCanvas
        let sp = try SystemProject.load(ref, readOnly: true)
        let firstAgent = try XCTUnwrap(AgentBuilder.agents(sp).first)
        let agents = AgentBuilderModel(builder: try AgentBuilder(project: sp, agent: firstAgent))
        let awb = agents.workbench
        XCTAssertTrue(awb.graph.frames.contains { $0.id == "budget" && $0.kind == .budget && $0.members.count == awb.graph.blocks.count })
        XCTAssertTrue(awb.graph.frames.contains { $0.id == "lane:core" })
        XCTAssertTrue(awb.graph.frames.contains { $0.id == "lane:guardrails" })
        // Marquee select left-hand core slots and drag as a group
        let coreBounds = try XCTUnwrap(awb.scene.frames["lane:core"])
        awb.select(in: coreBounds, extend: false)
        XCTAssertEqual(awb.selection.blockIds.count, 3, "marquee selects all 3 core slots together")
        let mBefore = try XCTUnwrap(awb.layout.positions["slot:model"])
        let hBefore = try XCTUnwrap(awb.layout.positions["slot:harness"])
        awb.moveFrame("lane:core", dx: 32, dy: 24)
        let mAfter = try XCTUnwrap(awb.layout.positions["slot:model"])
        let hAfter = try XCTUnwrap(awb.layout.positions["slot:harness"])
        XCTAssertEqual(mAfter.x - mBefore.x, 32, accuracy: 8.0)
        XCTAssertEqual(hAfter.y - hBefore.y, 24, accuracy: 8.0)
        XCTAssertEqual(mAfter.x - mBefore.x, hAfter.x - hBefore.x, accuracy: 8.0, "section blocks move together")
    }

    @MainActor
    func testFactoryDesignerToolbarFitsInlineAt1440() throws {
        let wb = WorkbenchModel(graph: Graph(), title: "docket-change-to-action", kindTag: "SYSTEM CREW",
                                version: "v1 · draft · serves regulatory_dockets")
        wb.designer = true
        let toolbar = WorkbenchToolbar(model: wb, interactive: true, compact: false, inspectorOpen: .constant(false))
            .environment(\.wbTheme, ThemeName.daylight.tokens)
        let host = NSHostingView(rootView: toolbar)
        let available = 1440.0 - 70.0 - 220.0
        XCTAssertLessThanOrEqual(host.fittingSize.width, available,
            "Factory Designer full inline toolbar (\(host.fittingSize.width) pt) must fit within 1440 pt window (\(available) pt) so Zoom + Capabilities stay inline")
    }
}

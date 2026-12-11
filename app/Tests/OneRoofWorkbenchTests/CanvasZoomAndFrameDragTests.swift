import XCTest
@testable import OneRoofWorkbench
@testable import OneRoofCore

/// LAB-3086 · − / + zoom steps, Fit never above 100 %, a frame dragged by its body moves its members.
final class CanvasZoomAndFrameDragTests: XCTestCase {
    func canvas() throws -> WorkbenchModel {
        let g = try RecipeCodec().graph(from: Data(RecipesV2.buildAndCheck.json.utf8))
        let m = WorkbenchModel(graph: g, title: "build-and-check", kindTag: "BUILDER CREW", version: "v3 · live")
        m.editor.tidy()
        m.viewport = CGSize(width: 4000, height: 3000)   // big enough that an uncapped fit would pass 100 %
        return m
    }

    func testFitNeverZoomsPastActualSize() throws {
        let m = try canvas()
        m.fit()
        XCTAssertLessThanOrEqual(m.zoom, 1.0)
        XCTAssertLessThanOrEqual(m.fitZoom, 1.0)
    }

    func testZoomInAndOutStepAndStayInBounds() throws {
        let m = try canvas()
        m.actualSize()
        m.zoomIn(); XCTAssertEqual(m.zoom, 1.25, accuracy: 0.001)
        m.zoomIn(); XCTAssertEqual(m.zoom, 1.5, accuracy: 0.001)
        m.zoomOut(); m.zoomOut(); m.zoomOut(); XCTAssertEqual(m.zoom, 0.8, accuracy: 0.001)
        for _ in 0..<20 { m.zoomIn() }; XCTAssertEqual(m.zoom, WorkbenchModel.maxZoom, accuracy: 0.001)
        for _ in 0..<20 { m.zoomOut() }; XCTAssertEqual(m.zoom, WorkbenchModel.minZoom, accuracy: 0.001)
    }

    func testZoomKeepsTheCentreOfTheViewStill() throws {
        let m = try canvas()
        m.actualSize()
        let c = CGPoint(x: m.viewport.width / 2, y: m.viewport.height / 2)
        let before = m.toGraph(c)
        m.zoomIn()
        let after = m.toGraph(c)
        XCTAssertEqual(before.x, after.x, accuracy: 0.01); XCTAssertEqual(before.y, after.y, accuracy: 0.01)
    }

    func testDraggingAFrameMovesEveryMember() throws {
        let m = try canvas()
        let ids = Array(m.graph.blocks.prefix(2).map(\.id))
        XCTAssertEqual(ids.count, 2)
        m.selection = .of(Set(ids))
        m.frameSelection(.lane)
        let f = try XCTUnwrap(m.graph.frames.first { Set($0.members) == Set(ids) })
        let before = ids.map { m.layout.positions[$0]! }
        m.moveFrame(f.id, dx: 40, dy: -24)
        for (i, id) in ids.enumerated() {
            let p = try XCTUnwrap(m.layout.positions[id])
            XCTAssertEqual(p.x, before[i].x + 40, accuracy: 0.01); XCTAssertEqual(p.y, before[i].y - 24, accuracy: 0.01)
        }
    }
}

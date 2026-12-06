import XCTest
@testable import OneRoofCore

/// LAB-2590 · V2 F1 part 2 · The layout sidecar (committed), the per-person view state (ignored) and the notes
/// sidecar (D64, D67): stable bytes, sorted keys, nothing per-person in the committed file, and deleting the layout
/// loses only positions.
final class CanvasSidecarsTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("sidecars-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("recipes"), withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: dir) }

    private func copyDocket() throws -> URL {
        let src = GraphRoundTripTests.recipesDir.appendingPathComponent("docket-change-to-action.yaml")
        let dst = dir.appendingPathComponent("recipes/docket-change-to-action.yaml")
        try FileManager.default.copyItem(at: src, to: dst)
        return dst
    }

    func testTheLayoutSidecarIsStableSortedAndHoldsNothingPerPerson() throws {
        let url = try copyDocket()
        let g0 = try RecipeCodec().graph(from: Data(contentsOf: url))
        let e = GraphEditor(graph: g0, layout: TidyLayout().layout(g0))
        try e.addFrame(.zone, around: ["interpreter"], dataClass: .restricted)
        var l = e.layout
        l.zoom = 0.62; l.collapsed = ["pattern"]
        try CanvasSidecars.writeLayout(e.graph, l, definition: url)
        let side = LayoutSidecar.url(for: url)
        XCTAssertEqual(side.lastPathComponent, "docket-change-to-action.layout.json")
        let a = try Data(contentsOf: side)
        try CanvasSidecars.writeLayout(e.graph, l, definition: url)
        XCTAssertEqual(try Data(contentsOf: side), a, "the same layout writes the same bytes")
        // Written from a reordered graph (blocks and frames in another order) it is still the same bytes.
        var shuffled = e.graph; shuffled.blocks.reverse(); shuffled.frames.reverse()
        XCTAssertEqual(try CanvasSidecars.layoutData(shuffled, l), a)
        let text = String(decoding: a, as: UTF8.self)
        XCTAssertTrue(text.hasSuffix("}\n"))
        XCTAssertFalse(text.contains("\"zoom\""), "zoom is per person (view.json)")
        XCTAssertFalse(text.contains("\"collapsed\""))
        let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: a) as? [String: Any])
        XCTAssertEqual(Set(obj.keys), ["version", "positions", "frames", "canvas_frames"])
        // Keys in the file are in sorted order.
        let keys = ["\"canvas_frames\"", "\"frames\"", "\"positions\"", "\"version\""].map { text.range(of: $0)!.lowerBound }
        XCTAssertEqual(keys, keys.sorted())

        // Read back: positions, frame rectangles and the zone.
        let back = try CanvasSidecars.readLayout(definition: url)
        XCTAssertEqual(back.layout.positions, e.layout.positions)
        XCTAssertEqual(back.canvasFrames.map(\.id), ["zone:restricted"])
        let merged = CanvasSidecars.merging(back.canvasFrames, into: g0)
        XCTAssertEqual(merged.frame("zone:restricted")?.dataClass, .restricted)
    }

    func testDeletingTheLayoutSidecarLosesOnlyPositions() throws {
        let url = try copyDocket()
        let g = try RecipeCodec().graph(from: Data(contentsOf: url))
        let e = GraphEditor(graph: g, layout: TidyLayout().layout(g))
        e.nudge(["matcher"], dx: 400, dy: 400)
        try CanvasSidecars.writeLayout(e.graph, e.layout, definition: url)
        try FileManager.default.removeItem(at: LayoutSidecar.url(for: url))
        let (g2, l2) = try RecipeCodec().load(url)
        XCTAssertEqual(g2, g, "the graph is the file's; nothing but positions is lost")
        XCTAssertTrue(l2.positions.isEmpty)
        let placed = TidyLayout().layout(g2, existing: l2, scope: .unplaced)
        XCTAssertEqual(Set(placed.positions.keys), Set(g2.blocks.map(\.id)), "Tidy rebuilds every position")
        XCTAssertTrue(TidyLayout.overlaps(g2, placed).isEmpty)
    }

    func testViewStateIsPerPersonInAnIgnoredFolderAndMergesPerFile() throws {
        let url = try copyDocket()
        let other = dir.appendingPathComponent("recipes/obligation-lookup.yaml")
        XCTAssertEqual(ViewStateStore.project(for: url).standardizedFileURL, dir.standardizedFileURL)
        try ViewStateStore.write(CanvasViewState(zoom: 0.5, scrollX: 10, scrollY: -20, collapsed: ["b", "a"], selection: ["matcher"]), for: url)
        try ViewStateStore.write(CanvasViewState(zoom: 1.25), for: other)
        let file = ViewStateStore.url(project: dir)
        XCTAssertTrue(file.path.hasSuffix(".oneroof/view.json"))
        let ignore = try String(contentsOf: dir.appendingPathComponent(".oneroof/.gitignore"), encoding: .utf8)
        XCTAssertEqual(ignore, "*\n", "the folder ignores itself")
        let s = ViewStateStore.read(project: dir)
        XCTAssertEqual(Set(s.files.keys), ["recipes/docket-change-to-action.yaml", "recipes/obligation-lookup.yaml"])
        XCTAssertEqual(ViewStateStore.state(for: url)?.collapsed, ["a", "b"])
        XCTAssertEqual(ViewStateStore.state(for: url)?.selection, ["matcher"])
        let a = try Data(contentsOf: file)
        try ViewStateStore.write(CanvasViewState(zoom: 1.25), for: other)
        XCTAssertEqual(try Data(contentsOf: file), a, "stable bytes")
        let text = String(decoding: a, as: UTF8.self)
        XCTAssertLessThan(text.range(of: "docket-change")!.lowerBound, text.range(of: "obligation")!.lowerBound, "sorted keys")
    }

    func testNotesSidecar() throws {
        let url = try copyDocket()
        XCTAssertEqual(CanvasSidecars.notesURL(for: url).lastPathComponent, "docket-change-to-action.notes.json")
        XCTAssertEqual(try CanvasSidecars.readNotes(definition: url), [:])
        try CanvasSidecars.writeNotes(["router": "Ask Dana before changing queues.", "matcher": "v4 after the Feb retrain", "guard": "  "], definition: url)
        XCTAssertEqual(try CanvasSidecars.readNotes(definition: url), ["router": "Ask Dana before changing queues.", "matcher": "v4 after the Feb retrain"])
        let text = try String(contentsOf: CanvasSidecars.notesURL(for: url), encoding: .utf8)
        XCTAssertLessThan(text.range(of: "matcher")!.lowerBound, text.range(of: "router")!.lowerBound)
        try CanvasSidecars.writeNotes([:], definition: url)
        XCTAssertFalse(FileManager.default.fileExists(atPath: CanvasSidecars.notesURL(for: url).path), "no notes, no file")
    }
}

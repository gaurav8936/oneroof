import XCTest
@testable import OneRoofCore

/// LAB-2598 · V2 F1 · Tidy layout (§ 16; research § 4): deterministic, no overlaps, frames hold their members, the
/// recipe folds into a return row, and positions already in the sidecar win.
final class TidyLayoutTests: XCTestCase {
    private func encoded(_ l: GraphLayout) throws -> Data {
        let e = JSONEncoder(); e.outputFormatting = [.sortedKeys]
        return try e.encode(l)
    }

    func testTheSameGraphGivesByteIdenticalPositions() throws {
        for g in try CanvasFixtures.acmeNames.map(CanvasFixtures.acme) + [CanvasFixtures.synthetic()] {
            let a = TidyLayout().layout(g), b = TidyLayout().layout(g)
            XCTAssertEqual(try encoded(a), try encoded(b))
            // A decoded copy of the graph (fresh dictionaries, fresh hash seeds for their contents) lays out the same.
            let copy = try JSONDecoder().decode(Graph.self, from: JSONEncoder().encode(g))
            XCTAssertEqual(try encoded(TidyLayout().layout(copy)), try encoded(a))
        }
    }

    func testNoBlocksOverlapAndEveryBlockIsPlaced() throws {
        for g in try CanvasFixtures.acmeNames.map(CanvasFixtures.acme) + [CanvasFixtures.synthetic(), CanvasFixtures.synthetic(blocks: 60, wires: 90, frames: 4, seed: 7)] {
            let l = TidyLayout().layout(g)
            XCTAssertEqual(Set(l.positions.keys), Set(g.blocks.map(\.id)))
            let o = TidyLayout.overlaps(g, l)
            XCTAssertTrue(o.isEmpty, "overlaps: \(o.prefix(5))")
            for p in l.positions.values { XCTAssertEqual(p.x.truncatingRemainder(dividingBy: CanvasMetrics.grid), 0); XCTAssertEqual(p.y.truncatingRemainder(dividingBy: CanvasMetrics.grid), 0) }
        }
    }

    func testEveryFrameContainsItsMembers() throws {
        for g in try CanvasFixtures.acmeNames.map(CanvasFixtures.acme) + [CanvasFixtures.synthetic()] {
            let l = TidyLayout().layout(g)
            let s = CanvasScene.build(g, l)
            for f in g.frames where !f.members.isEmpty {
                let fr = try XCTUnwrap(s.frames[f.id], f.id)
                for m in f.members { XCTAssertTrue(fr.contains(try XCTUnwrap(s.placed(m)).rect), "\(f.id) holds \(m)") }
            }
        }
    }

    func testTheDocketReadsLeftToRightThenFoldsIntoAReturnRow() throws {
        let g = try CanvasFixtures.docket()
        let l = TidyLayout().layout(g)
        let s = CanvasScene.build(g, l)
        let p = { (id: String) in l.positions[id]! }
        // Row 1, left to right: cutter → shortlist → matcher → guard → mapper (5 layers, then the fold).
        let row1 = ["cutter", "shortlist", "matcher", "guard", "mapper"]
        for (a, b) in zip(row1, row1.dropFirst()) { XCTAssertLessThan(p(a).x, p(b).x, "\(a) left of \(b)"); XCTAssertEqual(p(a).y, p(b).y) }
        // The next layer sits under the last one of row 1 and the return row runs right to left.
        XCTAssertGreaterThan(p("checker").y, p("mapper").y)
        XCTAssertEqual(p("checker").x, p("mapper").x)
        XCTAssertGreaterThan(p("checker").x, p("interpreter").x)
        XCTAssertFalse(s.placed("matcher")!.flipped)
        XCTAssertTrue(s.placed("interpreter")!.flipped, "the return row faces backwards")
        // The wire into the return row goes down, and the return row's wires run right to left.
        XCTAssertEqual(s.curves["mapper>checker"]?.route, .down)
        XCTAssertEqual(s.curves["checker>interpreter"]?.route, .rev)
        XCTAssertEqual(s.curves["cutter>shortlist"]?.route, .forward)
        // checker → router skips interpreter: it dips under the return row instead of running through it.
        let skip = try XCTUnwrap(s.curves["checker>router"])
        XCTAssertFalse(skip.flattened(40).contains { s.placed("interpreter")!.rect.insetBy(2).contains($0) })
    }

    func testFoldAtIsAnOption() throws {
        let g = try CanvasFixtures.docket()
        let wide = TidyLayout(.init(foldAt: 20)).layout(g)
        XCTAssertEqual(Set(["cutter", "shortlist", "matcher", "guard", "mapper", "checker", "interpreter"].map { wide.positions[$0]!.y }).count, 1)
    }

    func testPositionsInTheSidecarWinAndNewBlocksAvoidThem() throws {
        var g = try CanvasFixtures.docket()
        var l = TidyLayout().layout(g)
        l.positions["matcher"] = GraphPoint(x: 1000, y: 1000)
        g.blocks.append(BlockTemplate.recipePalette[0].items[0].block(id: "new-step"))
        g.wires.append(GraphWire(id: "guard>new-step", from: PortRef("guard", "changes"), to: PortRef("new-step", "document")))
        let out = TidyLayout().layout(g, existing: l, scope: .unplaced)
        for (id, p) in l.positions { XCTAssertEqual(out.positions[id], p, id) }
        XCTAssertNotNil(out.positions["new-step"])
        XCTAssertTrue(TidyLayout.overlaps(g, out).isEmpty)
    }

    func testReadingOrderIsTopological() throws {
        let g = try CanvasFixtures.docket()
        let order = GraphOrder.topological(g)
        XCTAssertEqual(Set(order), Set(g.blocks.map(\.id)))
        let pos = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, $0) })
        for w in g.wires where !w.isSendBack && w.from.block != w.to.block { XCTAssertLessThan(pos[w.from.block]!, pos[w.to.block]!, w.id) }
        XCTAssertEqual(order.first, "cutter")
        let speech = GraphSpeech(g)
        let matcher = g.block("matcher")!
        XCTAssertEqual(speech.label(matcher), "Step 3 of \(order.count), matcher, small trained model")
        XCTAssertEqual(speech.inputs(matcher), "pairs from shortlist")
        XCTAssertEqual(speech.outputs(matcher), "changes to guard")
    }
}

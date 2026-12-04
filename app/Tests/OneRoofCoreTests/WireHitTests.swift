import XCTest
@testable import OneRoofCore

/// LAB-2594 · V2 F1 · Wires layer geometry and hit-testing (research § 3.5): the spatial index finds the wire under
/// the pointer, agrees with a brute-force search, keeps a stable answer on ties, and respects the tolerance.
final class WireHitTests: XCTestCase {
    private func two() -> (Graph, GraphLayout) {
        let t = BlockTemplate(id: "x", kind: .code, label: "x", inputs: ["changes"], outputs: ["changes"])
        var g = Graph(blocks: ["a", "b", "c"].map { t.block(id: $0) })
        g.wires = [GraphWire(id: "a>b", from: PortRef("a", "changes"), to: PortRef("b", "changes")),
                   GraphWire(id: "a>c", from: PortRef("a", "changes"), to: PortRef("c", "changes"))]
        let l = GraphLayout(positions: ["a": GraphPoint(x: 0, y: 0), "b": GraphPoint(x: 400, y: 0), "c": GraphPoint(x: 400, y: 300)])
        return (g, l)
    }

    func testAPointOnTheCurveHitsItsWireAndAFarPointHitsNothing() {
        let (g, l) = two()
        let s = CanvasScene.build(g, l)
        let ab = s.curves["a>b"]!, ac = s.curves["a>c"]!
        XCTAssertEqual(s.index.hit(ab.point(at: 0.6)), "a>b")
        XCTAssertEqual(s.index.hit(ac.point(at: 0.7)), "a>c")
        XCTAssertEqual(s.index.hit(ab.point(at: 0.6) + CanvasPoint(0, 4)), "a>b", "within 6 pt")
        XCTAssertNil(s.index.hit(ab.point(at: 0.6) + CanvasPoint(0, 30)))
        XCTAssertNil(s.index.hit(CanvasPoint(-500, -500)))
    }

    func testToleranceScalesWithZoom() {
        let (g, l) = two()
        let s = CanvasScene.build(g, l)
        let p = s.curves["a>b"]!.point(at: 0.6) + CanvasPoint(0, 10)
        XCTAssertNil(s.index.hit(p, tolerance: CanvasMetrics.wireHitTolerance / 1.0))
        // At 50 % a 6 pt screen tolerance is 12 graph points.
        XCTAssertEqual(s.index.hit(p, tolerance: CanvasMetrics.wireHitTolerance / 0.5), "a>b")
    }

    func testTheIndexAgreesWithBruteForceOnTheSyntheticGraph() {
        let g = CanvasFixtures.synthetic()
        let s = CanvasScene.build(g, TidyLayout().layout(g))
        XCTAssertEqual(s.wireOrder.count, 300)
        XCTAssertEqual(s.index.segmentCount, 300 * WireIndex.segmentsPerWire)
        var rng = CanvasFixtures.Seeded(42)
        var hits = 0
        for i in 0..<2000 {
            // Half the probes near a wire, half anywhere.
            let p: CanvasPoint
            if i % 2 == 0, let w = s.wireOrder.randomElement(using: &rng) {
                p = s.curves[w]!.point(at: .random(in: 0...1, using: &rng)) + CanvasPoint(.random(in: -8...8, using: &rng), .random(in: -8...8, using: &rng))
            } else {
                p = CanvasPoint(.random(in: s.bounds.minX...s.bounds.maxX, using: &rng), .random(in: s.bounds.minY...s.bounds.maxY, using: &rng))
            }
            let a = s.index.hit(p), b = s.index.bruteForceHit(p)
            XCTAssertEqual(a, b, "probe \(i) at \(p)")
            if a != nil { hits += 1 }
        }
        XCTAssertGreaterThan(hits, 500)
    }

    func testPortAnchorsSitOnTheEdgesAndSendBacksDipUnderTheBlocks() throws {
        let g = CanvasFixtures.synthetic()
        let s = CanvasScene.build(g, TidyLayout().layout(g))
        XCTAssertEqual(g.wires.filter(\.isSendBack).count, 10)
        for p in s.blocks {
            for a in p.inputs.values { XCTAssertEqual(a.point.x, p.flipped ? p.rect.maxX : p.rect.minX) }
            for a in p.outputs.values { XCTAssertEqual(a.point.x, p.flipped ? p.rect.minX : p.rect.maxX) }
        }
        for w in g.wires where w.isSendBack {
            let c = try XCTUnwrap(s.curves[w.id])
            XCTAssertEqual(c.route, .back)
            XCTAssertGreaterThan(c.c1.y, max(c.p0.y, c.p1.y))
        }
    }

    func testDropOnAPortSnapsToTheNearestCompatibleInput() throws {
        let g = try CanvasFixtures.docket()
        let s = CanvasScene.build(g, TidyLayout().layout(g))
        let guardIn = try XCTUnwrap(s.placed("guard")?.inputs["pair_scores"])
        // matcher.pair_scores (changes) → guard.pair_scores (changes): snaps from 15 pt away.
        XCTAssertEqual(s.nearestInput(to: guardIn.point + CanvasPoint(10, 11), from: PortRef("matcher", "pair_scores"), in: g), PortRef("guard", "pair_scores"))
        // cutter.provisions (document) cannot feed guard (changes): no snap.
        XCTAssertNil(s.nearestInput(to: guardIn.point, from: PortRef("cutter", "provisions"), in: g))
    }
}

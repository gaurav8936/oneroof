import XCTest
@testable import OneRoofCore

/// LAB-2599 · V2 F1 part 2 · Spike, research only: our Tidy against elk-swift (ELK Layered, EPL-2.0) on 11 fixture
/// graphs. This test lays out each fixture with Tidy, measures it (crossings of straight port-to-port segments, area of
/// the blocks' bounding box), and exports every fixture as plain JSON for the out-of-repo ELK harness in the
/// scratchpad (the app takes no new dependency). The harness measures both layouts with the same code; the table is in
/// the F1 notes. Files: `app/build/test-artifacts/canvas/spike/`.
final class LayoutSpikeTests: XCTestCase {
    /// The eleven fixtures: Acme 2015's three recipes, five recipe types of § 10 drawn as builder graphs, and three
    /// synthetic sizes (30, 60, 200 blocks).
    static func fixtures() throws -> [(String, Graph)] {
        var out: [(String, Graph)] = try CanvasFixtures.acmeNames.sorted().map { ($0.replacingOccurrences(of: ".yaml", with: ""), try CanvasFixtures.acme($0)) }
        func b(_ id: String, _ k: BlockKind, _ i: [String], _ o: [String]) -> Block { Block(id: id, kind: k, typeRef: TypeRef(.role, id, inputs: i, outputs: o), label: id) }
        func w(_ a: String, _ ap: String, _ c: String, _ cp: String, back: Bool = false) -> GraphWire {
            GraphWire(id: "\(a)>\(c)", from: PortRef(a, ap), to: PortRef(c, cp), isSendBack: back)
        }
        out.append(("two-answers-judge", Graph(blocks: [
            b("request", .data, [], ["request"]), b("answer-a", .agent, ["request"], ["handoff"]), b("answer-b", .agent, ["request"], ["handoff"]),
            b("judge", .lm, ["handoff", "handoff.b"], ["verdict"]), b("write", .write, ["verdict"], []),
        ], wires: [w("request", "request", "answer-a", "request"), w("request", "request", "answer-b", "request"),
                   w("answer-a", "handoff", "judge", "handoff"), w("answer-b", "handoff", "judge", "handoff.b"), w("judge", "verdict", "write", "verdict")])))
        out.append(("maker-checker", Graph(blocks: [
            b("scope", .data, [], ["scope"]), b("maker", .agent, ["scope", "verdict"], ["handoff"]), b("checker", .agent, ["handoff"], ["verdict"]),
            b("finish", .finish, ["verdict"], []),
        ], wires: [w("scope", "scope", "maker", "scope"), w("maker", "handoff", "checker", "handoff"), w("checker", "verdict", "finish", "verdict"),
                   w("checker", "verdict", "maker", "verdict", back: true)])))
        out.append(("plan-build-test", Graph(blocks: [
            b("lead", .agent, [], ["scope"]), b("spec-gate", .gate, ["scope"], ["scope.ok"]), b("maker", .agent, ["scope"], ["handoff"]),
            b("tests", .code, ["handoff"], ["verdict"]), b("qa", .person, ["verdict"], ["label"]), b("write-up", .lm, ["label"], ["record"]),
        ], wires: [w("lead", "scope", "spec-gate", "scope"), w("spec-gate", "scope.ok", "maker", "scope"), w("maker", "handoff", "tests", "handoff"),
                   w("tests", "verdict", "qa", "verdict"), w("qa", "label", "write-up", "label"), w("tests", "verdict", "maker", "scope", back: true)])))
        out.append(("fan-out-merge", Graph(blocks: [
            b("splitter", .agent, ["scope"], ["scope.a", "scope.b", "scope.c"]), b("lane-a", .agent, ["scope"], ["handoff"]), b("lane-b", .agent, ["scope"], ["handoff"]),
            b("lane-c", .agent, ["scope"], ["handoff"]), b("merger", .agent, ["handoff.a", "handoff.b", "handoff.c"], ["handoff"]), b("finish", .finish, ["handoff"], []),
        ], wires: [w("splitter", "scope.a", "lane-a", "scope"), w("splitter", "scope.b", "lane-b", "scope"), w("splitter", "scope.c", "lane-c", "scope"),
                   w("lane-a", "handoff", "merger", "handoff.a"), w("lane-b", "handoff", "merger", "handoff.b"), w("lane-c", "handoff", "merger", "handoff.c"),
                   w("merger", "handoff", "finish", "handoff")])))
        out.append(("fix-until-pass", Graph(blocks: [
            b("ticket", .data, [], ["request"]), b("fixer", .agent, ["request", "verdict"], ["handoff"]), b("tests", .finish, ["handoff"], ["verdict"]),
        ], wires: [w("ticket", "request", "fixer", "request"), w("fixer", "handoff", "tests", "handoff"), w("tests", "verdict", "fixer", "verdict", back: true)])))
        for n in [30, 60, 200] {
            out.append(("synthetic-\(n)", CanvasFixtures.synthetic(blocks: n, wires: n * 3 / 2, frames: max(1, n / 16), seed: UInt64(n))))
        }
        return out
    }

    /// Straight segments from each wire's output anchor to its input anchor, as drawn by the scene.
    static func segments(_ g: Graph, _ l: GraphLayout) -> [(WireID, CanvasPoint, CanvasPoint)] {
        let s = CanvasScene.build(g, l)
        return g.wires.compactMap { w in
            guard let c = s.curves[w.id] else { return nil }
            return (w.id, c.p0, c.p1)
        }
    }

    /// Pairs of segments that properly cross (shared ends do not count).
    static func crossings(_ segs: [(WireID, CanvasPoint, CanvasPoint)]) -> Int {
        func orient(_ a: CanvasPoint, _ b: CanvasPoint, _ c: CanvasPoint) -> Double { (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x) }
        var n = 0
        for i in 0..<segs.count {
            for j in (i + 1)..<segs.count {
                let (_, a, b) = segs[i], (_, c, d) = segs[j]
                if a == c || a == d || b == c || b == d { continue }
                let d1 = orient(c, d, a), d2 = orient(c, d, b), d3 = orient(a, b, c), d4 = orient(a, b, d)
                if ((d1 > 0 && d2 < 0) || (d1 < 0 && d2 > 0)) && ((d3 > 0 && d4 < 0) || (d3 < 0 && d4 > 0)) { n += 1 }
            }
        }
        return n
    }

    static func area(_ g: Graph, _ l: GraphLayout) -> (Double, Double) {
        var u: CanvasRect?
        for b in g.blocks + g.ghosts {
            guard let p = l.positions[b.id] else { continue }
            let r = CanvasRect(x: p.x, y: p.y, width: CanvasMetrics.blockWidth(b.kind), height: CanvasMetrics.blockHeight)
            u = u.map { $0.union(r) } ?? r
        }
        return (u?.width ?? 0, u?.height ?? 0)
    }

    func testTidyOnTheElevenFixturesAndExportForTheELKHarness() throws {
        let fx = try Self.fixtures()
        XCTAssertEqual(fx.count, 11)
        let dir = CanvasFixtures.artifacts.appendingPathComponent("spike")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var table: [[String: Any]] = []
        for (name, g) in fx {
            let t0 = DispatchTime.now().uptimeNanoseconds
            let l = TidyLayout().layout(g)
            let ms = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6
            XCTAssertTrue(TidyLayout.overlaps(g, l).isEmpty, name)
            let (w, h) = Self.area(g, l)
            let x = Self.crossings(Self.segments(g, l))
            table.append(["fixture": name, "blocks": g.blocks.count, "wires": g.wires.count, "tidy_crossings": x,
                          "tidy_width": w, "tidy_height": h, "tidy_area_kpt2": (w * h / 1000).rounded(), "tidy_ms": ms])
            // Export: nodes with sizes and ordered ports, edges port to port, frames as clusters, and Tidy's positions.
            let nodes: [[String: Any]] = (g.blocks + g.ghosts).map { b in
                ["id": b.id, "width": CanvasMetrics.blockWidth(b.kind), "height": CanvasMetrics.blockHeight,
                 "inputs": b.ports.inputs.map(\.name), "outputs": b.ports.outputs.map(\.name),
                 "tidy": ["x": l.positions[b.id]?.x ?? 0, "y": l.positions[b.id]?.y ?? 0]]
            }
            let edges: [[String: Any]] = g.wires.map { ["id": $0.id, "from": $0.from.block, "fromPort": $0.from.port, "to": $0.to.block, "toPort": $0.to.port, "sendBack": $0.isSendBack] }
            let frames: [[String: Any]] = g.frames.map { ["id": $0.id, "members": $0.members] }
            let doc: [String: Any] = ["name": name, "nodes": nodes, "edges": edges, "frames": frames,
                                      "tidy": ["crossings": x, "width": w, "height": h]]
            try JSONSerialization.data(withJSONObject: doc, options: [.prettyPrinted, .sortedKeys]).write(to: dir.appendingPathComponent("\(name).json"))
        }
        let d = try JSONSerialization.data(withJSONObject: table, options: [.prettyPrinted, .sortedKeys])
        try d.write(to: dir.appendingPathComponent("tidy-metrics.json"))
        print("LayoutSpike " + String(decoding: d, as: UTF8.self))
    }
}

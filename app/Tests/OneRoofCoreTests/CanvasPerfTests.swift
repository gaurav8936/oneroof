import XCTest
@testable import OneRoofCore

/// LAB-2602 · V2 F1 · The canvas perf gate's model half (§ 16: 200 blocks, 300 wires; research § 3.2): Tidy layout,
/// building every wire's curve and the spatial index, hit-testing, and 60 committed moves each followed by a scene
/// rebuild. Numbers are written to `app/build/test-artifacts/canvas/canvas-perf.json` and printed. Budgets are relaxed
/// (the owner's rule: document the numbers, stop only if exceedingly out of range); the frame-rate half is measured in
/// the workbench module's render test.
final class CanvasPerfTests: XCTestCase {
    private func ms(_ body: () -> Void) -> Double {
        let t = DispatchTime.now().uptimeNanoseconds
        body()
        return Double(DispatchTime.now().uptimeNanoseconds - t) / 1e6
    }
    private func median(_ xs: [Double]) -> Double { let s = xs.sorted(); return s[s.count / 2] }

    func testSyntheticTwoHundredBlocksThreeHundredWires() throws {
        let g = CanvasFixtures.synthetic()
        XCTAssertEqual(g.blocks.count, 200); XCTAssertEqual(g.wires.count, 300); XCTAssertEqual(g.frames.count, 12)

        var layout = GraphLayout()
        let layoutMs = median((0..<5).map { _ in ms { layout = TidyLayout().layout(g) } })
        var scene: CanvasScene!
        let sceneMs = median((0..<10).map { _ in ms { scene = CanvasScene.build(g, layout) } })

        var rng = CanvasFixtures.Seeded(7)
        let probes: [CanvasPoint] = (0..<10_000).map { _ in
            CanvasPoint(.random(in: scene.bounds.minX...scene.bounds.maxX, using: &rng), .random(in: scene.bounds.minY...scene.bounds.maxY, using: &rng))
        }
        var found = 0
        let hitTotal = ms { for p in probes where scene.index.hit(p) != nil { found += 1 } }
        let hitUs = hitTotal * 1000 / Double(probes.count)

        let e = GraphEditor(graph: g, layout: layout)
        var moveMs: [Double] = []
        for i in 0..<60 {
            let id = g.blocks[(i * 37) % g.blocks.count].id
            moveMs.append(ms {
                e.nudge([id], dx: 8, dy: 0)
                scene = CanvasScene.build(e.graph, e.layout)
            })
        }
        let undoMs = ms { for _ in 0..<60 { e.undo() } }
        XCTAssertEqual(e.layout, layout, "60 undos return to the tidy layout")

        let report: [String: Any] = [
            "graph": ["blocks": 200, "wires": 300, "frames": 12, "segments": scene.index.segmentCount],
            "tidy_layout_ms_median_of_5": layoutMs,
            "scene_build_ms_median_of_10": sceneMs,
            "wire_hit_test_us_avg_of_10000": hitUs,
            "wire_hits_found": found,
            "move_commit_plus_scene_ms_median_of_60": median(moveMs),
            "move_commit_plus_scene_ms_max_of_60": moveMs.max()!,
            "undo_60_ms_total": undoMs,
            "date": ISO8601DateFormatter().string(from: Date()),
        ]
        let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: CanvasFixtures.artifacts.appendingPathComponent("canvas-perf.json"))
        print("CanvasPerf " + String(decoding: data, as: UTF8.self))

        // Relaxed budgets: an order of magnitude above the design numbers, so machine load never fails the gate.
        XCTAssertLessThan(layoutMs, 1000, "Tidy layout")
        XCTAssertLessThan(sceneMs, 250, "wire paths + index")
        XCTAssertLessThan(hitUs, 1000, "hit-test")
        XCTAssertLessThan(median(moveMs), 250, "move + rebuild")
    }
}

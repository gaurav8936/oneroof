import XCTest
import SwiftUI
import AppKit
@testable import OneRoofWorkbench
@testable import OneRoofCore

/// LAB-2593 / LAB-2600 / LAB-2602 · V2 F1 · Offscreen snapshots of the workbench (ImageRenderer, no app launch, no
/// simulator): the Acme 2015 docket recipe at 25 / 100 / 200 % in light and dark, the whole workbench, and the shape
/// language sheet (9 kinds, the ghost, 5 states, badges). PNGs go to `app/build/test-artifacts/workbench/`
/// (gitignored). Images are checked for size and for not being blank; they are for review, not pixel comparison.
@MainActor
final class WorkbenchSnapshotTests: XCTestCase {
    static var out: URL {
        let u = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("build/test-artifacts/workbench")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    static var reference: String {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("references/acme-2015").path
    }

    @discardableResult
    func render<V: View>(_ v: V, _ size: CGSize, _ name: String, minColours: Int = 8) throws -> CGImage {
        let r = ImageRenderer(content: v.frame(width: size.width, height: size.height))
        r.scale = 2
        let img = try XCTUnwrap(r.cgImage, "rendered \(name)")
        XCTAssertEqual(img.width, Int(size.width * 2))
        let rep = NSBitmapImageRep(cgImage: img)
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        try png.write(to: Self.out.appendingPathComponent(name + ".png"))
        XCTAssertGreaterThan(distinctColours(rep), minColours, "\(name) is not blank")
        return img
    }

    private func distinctColours(_ rep: NSBitmapImageRep) -> Int {
        var seen = Set<UInt32>()
        let stepX = max(1, rep.pixelsWide / 60), stepY = max(1, rep.pixelsHigh / 60)
        for y in stride(from: 0, to: rep.pixelsHigh, by: stepY) {
            for x in stride(from: 0, to: rep.pixelsWide, by: stepX) {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                seen.insert(UInt32(c.redComponent * 31) << 10 | UInt32(c.greenComponent * 31) << 5 | UInt32(c.blueComponent * 31))
            }
        }
        return seen.count
    }

    private func docket() throws -> WorkbenchModel {
        let m = try WorkbenchPreview.acmeDocket(reference: Self.reference)
        m.editor.tidy()
        return m
    }

    func testDocketCanvasAtThreeZoomsLightAndDark() throws {
        for theme in [ThemeName.daylight, .midnight] {
            for zoom in [0.25, 1.0, 2.0] {
                let m = try docket()
                m.viewport = CGSize(width: 1200, height: 720)
                m.selection = .block("matcher")
                m.actualSize()
                m.zoom(by: zoom, around: CGPoint(x: 0, y: 0))
                if zoom == 0.25 { m.fit(); m.zoom = 0.25 }
                let t = theme.tokens
                let v = WorkbenchCanvas(model: m, interactive: false).environment(\.wbTheme, t)
                // Below 30 % blocks are bars only (part 2 level of detail), so fewer colours are expected.
                try render(v, CGSize(width: 1200, height: 720), "docket-canvas-\(Int(zoom * 100))-\(theme.isDark ? "dark" : "light")", minColours: zoom < 0.3 ? 3 : 8)
            }
        }
    }

    func testWholeWorkbenchLightAndDark() throws {
        for theme in [ThemeName.daylight, .midnight] {
            let m = try docket()
            m.viewport = CGSize(width: 1440 - 232 - 300 - 2, height: 900 - 46 - 30 - 44 - 1)
            m.fit()
            m.selection = .wire("guard>mapper")
            try render(WorkbenchView(model: m, theme: theme, snapshot: true), CGSize(width: 1440, height: 900), "workbench-\(theme.isDark ? "dark" : "light")")
        }
    }

    /// § 5.1 and § 5.2 on one sheet: the nine kinds and the ghost on the first row, the five states and the badges
    /// under them.
    func testShapeLanguageSheetLightAndDark() throws {
        var blocks: [Block] = []
        var pos: [BlockID: GraphPoint] = [:]
        for (i, k) in BlockKind.allCases.enumerated() {
            let t = BlockTemplate.recipePalette[0].items.first { $0.kind == k }!
            blocks.append(t.block(id: "kind-\(k.rawValue)"))
            pos["kind-\(k.rawValue)"] = GraphPoint(x: 40 + Double(i % 5) * 200, y: 40 + Double(i / 5) * 100)
        }
        let ghost = Block(id: "ghost", kind: .code, typeRef: nil, label: "Drop a block here", sub: "or ⌘K")
        pos["ghost"] = GraphPoint(x: 840, y: 140)
        let states: [(BlockState, BlockKind, RunTag?, String?)] = [(.selected, .code, nil, nil), (.error, .code, nil, nil), (.lit, .small, .mock, nil),
                                                                    (.wait, .gate, nil, "1"), (.dim, .lm, nil, nil), (.normal, .small, .real, "3")]
        for (i, s) in states.enumerated() {
            var b = BlockTemplate.recipePalette[0].items.first { $0.kind == s.1 }!.block(id: "state-\(i)")
            b.label = s.0.rawValue; b.tag = s.2
            blocks.append(b)
            pos[b.id] = GraphPoint(x: 40 + Double(i) * 170, y: 280)
        }
        let g = Graph(blocks: blocks, ghosts: [ghost])
        for theme in [ThemeName.daylight, .midnight] {
            let m = WorkbenchModel(graph: g, layout: GraphLayout(positions: pos))
            m.viewport = CGSize(width: 1100, height: 400)
            m.actualSize(); m.pan = .zero
            for (i, s) in states.enumerated() { m.states["state-\(i)"] = s.0; if let tok = s.3 { m.tokens["state-\(i)"] = tok } }
            let v = WorkbenchCanvas(model: m, interactive: false).environment(\.wbTheme, theme.tokens)
            try render(v, CGSize(width: 1100, height: 400), "shape-language-\(theme.isDark ? "dark" : "light")")
        }
    }

    /// The frame-time half of the perf gate (§ 16: 200 blocks, 300 wires at 60 fps): one full offscreen render of the
    /// synthetic graph at 100 %, which is an upper bound on a frame (a pan redraws only the wires Canvas and moves
    /// views). Numbers are recorded next to the model-side ones.
    func testRenderTimeOfTwoHundredBlocks() throws {
        let g = Self.synthetic()
        let m = WorkbenchModel(graph: g, layout: TidyLayout().layout(g))
        m.viewport = CGSize(width: 1600, height: 1000)
        var times: [Double] = []
        for i in 0..<5 {
            m.actualSize()
            m.pan.width -= Double(i) * 40
            let v = WorkbenchCanvas(model: m, interactive: false).environment(\.wbTheme, ThemeName.daylight.tokens)
            let t0 = DispatchTime.now().uptimeNanoseconds
            let r = ImageRenderer(content: v.frame(width: 1600, height: 1000)); r.scale = 1
            _ = try XCTUnwrap(r.cgImage)
            times.append(Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6)
        }
        let sorted = times.sorted()
        let report = ["render_200_blocks_300_wires_ms_median_of_5": sorted[2], "render_ms_min": sorted[0], "render_ms_max": sorted[4]]
        let d = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
        try d.write(to: Self.out.appendingPathComponent("render-perf.json"))
        print("WorkbenchRenderPerf " + String(decoding: d, as: UTF8.self))
        m.fit()
        try render(WorkbenchCanvas(model: m, interactive: false).environment(\.wbTheme, ThemeName.daylight.tokens), CGSize(width: 1600, height: 1000), "synthetic-200-fit-light")
        XCTAssertLessThan(sorted[2], 5000, "exceedingly out of range")
    }

    /// Reading order (§ 14): each block's sort priority follows topological order, blocks before wires before frames,
    /// and every block and wire is identified by its stable F0 id.
    func testAccessibilityOrderAndIdentifiers() throws {
        let m = try docket()
        let order = m.speech.order
        let pr = order.map { WorkbenchA11y.priority(m.speech.index($0), count: order.count) }
        XCTAssertEqual(pr, pr.sorted(by: >))
        XCTAssertEqual(Set(pr).count, pr.count)
        XCTAssertGreaterThan(pr.last!, 2, "after every block come the wires (2) and the frames (1)")
        XCTAssertEqual(Set(m.scene.blocks.map(\.block.id)), Set(m.graph.blocks.map(\.id)))
        XCTAssertEqual(m.scene.wireOrder, m.graph.wires.map(\.id))
        XCTAssertEqual(m.speech.sentence(m.graph.block("matcher")!), "Step 3 of 12, matcher, small trained model. In: pairs from shortlist. Out: changes to guard, changes to review.")
        XCTAssertEqual(m.speech.wire(m.graph.wire("matcher>review")!), "Wire from matcher to review, when result = escalate")
    }

    /// Model-level interactions the views call: a palette drop on empty canvas adds, on a wire inserts, and a
    /// mismatched drop is refused with a message; Fit keeps the graph inside the viewport.
    func testDropsAndFit() throws {
        let m = try docket()
        m.viewport = CGSize(width: 1000, height: 700)
        m.actualSize()
        let guardT = BlockTemplate.recipePalette[1].items.first { $0.id == "guard" }!
        let w = m.scene.curves["guard>mapper"]!
        XCTAssertTrue(m.drop(guardT, atScreen: m.toScreen(w.midpoint)))
        XCTAssertEqual(m.selection, .block("guard-2"))
        XCTAssertNil(m.graph.wire("guard>mapper"), "inserted into the wire")
        let write = BlockTemplate.recipePalette[0].items.first { $0.kind == .write }!
        let w2 = m.scene.curves["guard>guard-2"]!
        XCTAssertFalse(m.drop(write, atScreen: m.toScreen(w2.midpoint)))
        XCTAssertNotNil(m.message)
        XCTAssertTrue(m.drop(write, atScreen: CGPoint(x: 5, y: 690)))
        XCTAssertEqual(m.undoSteps, 2)
        m.undo(); m.undo()
        XCTAssertNotNil(m.graph.wire("guard>mapper"))
        m.fit()
        let b = m.scene.bounds
        let tl = m.toScreen(CanvasPoint(b.x, b.y)), br = m.toScreen(CanvasPoint(b.maxX, b.maxY))
        XCTAssertGreaterThanOrEqual(tl.x, 0); XCTAssertGreaterThanOrEqual(tl.y, 0)
        XCTAssertLessThanOrEqual(br.x, 1000); XCTAssertLessThanOrEqual(br.y, 700)
    }

    static func synthetic() -> Graph {
        // The same shape as OneRoofCoreTests' fixture: a 200-block chain, 300 wires, 12 frames.
        let kinds = BlockKind.allCases
        let bs = (0..<200).map { i in
            Block(id: String(format: "b%03d", i), kind: kinds[i % kinds.count], typeRef: TypeRef(.role, "r\(i)", inputs: ["changes"], outputs: ["changes"]),
                  label: "block \(i)", sub: "synthetic", tag: i % 7 == 0 ? .mock : nil)
        }
        var ws: [GraphWire] = (0..<199).map { GraphWire(id: "\(bs[$0].id)>\(bs[$0 + 1].id)", from: PortRef(bs[$0].id, "changes"), to: PortRef(bs[$0 + 1].id, "changes")) }
        var k = 0
        while ws.count < 300 {
            let a = (k * 13) % 190, b = a + 2 + (k % 5)
            let id = "\(bs[a].id)>\(bs[b].id)"
            if !ws.contains(where: { $0.id == id }) {
                ws.append(GraphWire(id: id, from: PortRef(bs[a].id, "changes"), to: PortRef(bs[b].id, "changes"), when: k % 3 == 0 ? .outputIn("changes", ["material"]) : nil))
            }
            k += 1
        }
        let fs = (0..<12).map { i in GraphFrame(id: "frame-\(i)", kind: i % 3 == 0 ? .budget : i % 3 == 1 ? .pattern : .lane, members: (i * 16..<(i + 1) * 16).map { bs[$0].id }) }
        return Graph(blocks: bs, wires: ws, frames: fs)
    }
}

import XCTest
@testable import OneRoofCore

/// LAB-2592 / LAB-2595 / LAB-2596 · V2 F1 · Every canvas edit goes through `GraphEditor` and one UndoManager: edits
/// are type-checked, named, and undo and redo to the exact snapshot.
final class GraphEditUndoTests: XCTestCase {
    private func editor() throws -> GraphEditor {
        let g = try CanvasFixtures.docket()
        return GraphEditor(graph: g, layout: TidyLayout().layout(g))
    }

    func testWiringIsTypeChecked() throws {
        let e = try editor()
        XCTAssertThrowsError(try e.connect(PortRef("cutter", "provisions"), PortRef("guard", "pair_scores"))) {
            XCTAssertEqual($0 as? GraphEditError, .typeMismatch(from: .document, to: .changes))
        }
        XCTAssertThrowsError(try e.connect(PortRef("guard", "changes"), PortRef("guard", "pair_scores"))) { XCTAssertEqual($0 as? GraphEditError, .sameBlock) }
        XCTAssertThrowsError(try e.connect(PortRef("guard", "pair_scores"), PortRef("mapper", "changes"))) { XCTAssertEqual($0 as? GraphEditError, .notAnOutput(PortRef("guard", "pair_scores"))) }
        XCTAssertFalse(e.undoManager.canUndo, "a refused edit registers nothing")
        XCTAssertThrowsError(try e.connect(PortRef("checker", "verified"), PortRef("interpreter", "verified"))) {
            XCTAssertEqual($0 as? GraphEditError, .duplicate("checker>interpreter"))
        }
        // verified → citations is a declared widening (§ 5.3).
        let id = try e.connect(PortRef("checker", "verified"), PortRef("interpreter", "affected"))
        XCTAssertEqual(id, "checker>interpreter#2")
        XCTAssertEqual(e.undoManager.undoActionName, "Wire checker → interpreter")
    }

    func testAWireBackUpstreamIsASendBack() throws {
        let e = try editor()
        let g2 = try e.add(BlockTemplate.recipePalette[1].items.first { $0.id == "guard" }!, at: GraphPoint(x: 0, y: 400))
        let id = try e.connect(PortRef("guard", "changes"), PortRef(g2, "pair_scores"))
        XCTAssertFalse(e.graph.wire(id)!.isSendBack)
        let t = BlockTemplate(id: "re", kind: .code, label: "re", inputs: ["warrant"], outputs: ["pairs"])
        let b = try e.add(t, at: GraphPoint(x: 0, y: 600))
        try e.connect(PortRef("interpreter", "warrant"), PortRef(b, "warrant"))
        let back = try e.connect(PortRef(b, "pairs"), PortRef("matcher", "candidates"))
        XCTAssertTrue(e.graph.wire(back)!.isSendBack)
    }

    func testDroppingOnAWireInsertsTheBlockAndKeepsTheConditionUpstream() throws {
        let e = try editor()
        let w = try XCTUnwrap(e.graph.wires.first { $0.from.block == "checker" && $0.to.block == "router" })
        let verifier = BlockTemplate.recipePalette[1].items.first { $0.id == "citation-verifier" }!
        // checker.escalate (untyped) feeds the verifier's citations input, but its `verified` output cannot feed
        // router.warrant: the insert checks both halves and refuses without changing anything.
        let before = e.snapshot
        XCTAssertThrowsError(try e.insert(verifier, into: w.id, at: GraphPoint(x: 500, y: 500)))
        XCTAssertEqual(e.snapshot, before, "a refused insert changes nothing")
        // A forward wire of type changes takes a guard (changes in, changes out).
        let gm = try XCTUnwrap(e.graph.wires.first { $0.from.block == "guard" && $0.to.block == "mapper" })
        let guardT = BlockTemplate.recipePalette[1].items.first { $0.id == "guard" }!
        let gid = try e.insert(guardT, into: gm.id, at: GraphPoint(x: 900, y: 0))
        XCTAssertEqual(gid, "guard-2")
        let up = try XCTUnwrap(e.graph.wires.first { $0.to.block == gid })
        let down = try XCTUnwrap(e.graph.wires.first { $0.from.block == gid })
        XCTAssertEqual(up.from, gm.from); XCTAssertEqual(up.when, gm.when); XCTAssertEqual(up.says, gm.says)
        XCTAssertEqual(down.to, gm.to); XCTAssertNil(down.when)
        XCTAssertNil(e.graph.wire(gm.id))
        XCTAssertEqual(e.undoManager.undoActionName, "Insert Guard")
        XCTAssertTrue(e.graph.frames.filter { $0.members.contains("guard") && $0.members.contains("mapper") }.allSatisfy { $0.members.contains(gid) })
        // A write (record in) cannot go on a changes → changes wire.
        let write = BlockTemplate.recipePalette[0].items.first { $0.kind == .write }!
        let mid = try XCTUnwrap(e.graph.wires.first { $0.to.block == "mapper" })
        XCTAssertThrowsError(try e.insert(write, into: mid.id, at: GraphPoint(x: 0, y: 0)))
    }

    func testAHundredRandomEditsUndoToTheStartAndRedoToTheEnd() throws {
        let e = try editor()
        let start = e.snapshot
        var rng = CanvasFixtures.Seeded(99)
        let palette = BlockTemplate.recipePalette.flatMap(\.items)
        var applied = 0
        var states = [start]
        while applied < 100 {
            let ids = e.graph.blocks.map(\.id)
            let rev = e.revision
            switch Int.random(in: 0..<6, using: &rng) {
            case 0: e.nudge([ids.randomElement(using: &rng)!], dx: 8, dy: Bool.random(using: &rng) ? 40 : -8)
            case 1: _ = try? e.add(palette.randomElement(using: &rng)!, at: GraphPoint(x: .random(in: 0...1200, using: &rng), y: .random(in: 0...800, using: &rng)))
            case 2:
                let a = e.graph.blocks.randomElement(using: &rng)!, b = e.graph.blocks.randomElement(using: &rng)!
                if let o = a.ports.outputs.randomElement(using: &rng), let i = b.ports.inputs.randomElement(using: &rng) {
                    _ = try? e.connect(PortRef(a.id, o.name), PortRef(b.id, i.name))
                }
            case 3: if let w = e.graph.wires.randomElement(using: &rng) { try? e.removeWire(w.id) }
            case 4: if e.graph.blocks.count > 4 { e.remove([ids.randomElement(using: &rng)!]) }
            default:
                if let w = e.graph.wires.randomElement(using: &rng) { _ = try? e.insert(palette.randomElement(using: &rng)!, into: w.id, at: GraphPoint(x: 64, y: 64)) }
            }
            if e.revision != rev { applied += 1; states.append(e.snapshot) }
        }
        let end = e.snapshot
        for i in stride(from: states.count - 2, through: 0, by: -1) { e.undo(); XCTAssertEqual(e.snapshot, states[i], "undo to state \(i)") }
        XCTAssertEqual(e.snapshot, start)
        XCTAssertFalse(e.undoManager.canUndo)
        for _ in 0..<100 { e.redo() }
        XCTAssertEqual(e.snapshot, end)
    }

    func testTidyIsOneUndoStepAndOnChangeFires() throws {
        let e = try editor()
        var changes = 0
        e.onChange = { changes += 1 }
        e.move(["matcher": GraphPoint(x: 3, y: 3)])
        XCTAssertEqual(e.layout.positions["matcher"], GraphPoint(x: 0, y: 0), "snapped to the 8 pt grid")
        e.tidy()
        XCTAssertEqual(e.undoManager.undoActionName, "Tidy layout")
        e.undo()
        XCTAssertEqual(e.layout.positions["matcher"], GraphPoint(x: 0, y: 0))
        XCTAssertEqual(changes, 3)
    }
}

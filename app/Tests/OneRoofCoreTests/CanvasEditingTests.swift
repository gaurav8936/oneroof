import XCTest
@testable import OneRoofCore

/// LAB-2519 / LAB-2596 / LAB-2597 / LAB-2601 / LAB-2652 · V2 F1 part 2 · The editor's part 2 edits (each one undo
/// step), frame membership by drag, ⌘K search, ⌥→ / ⌥↓ neighbours, slots, Finder model files, zones, the YAML
/// replace, the Edit-menu undo path, level of detail and the minimap's geometry.
final class CanvasEditingTests: XCTestCase {
    private func editor() throws -> GraphEditor {
        let g = try CanvasFixtures.docket()
        return GraphEditor(graph: g, layout: TidyLayout().layout(g))
    }
    private func template(_ id: String) -> BlockTemplate { BlockTemplate.recipePalette.flatMap(\.items).first { $0.id == id }! }

    // MARK: Frames (LAB-2597)

    func testDraggingABlockOutOfThePatternFrameLeavesItWithAWarningAndUndoPutsItBack() throws {
        let e = try editor()
        let pattern = try XCTUnwrap(e.graph.frames.first { $0.kind == .pattern })
        XCTAssertTrue(pattern.members.contains("matcher"))
        let before = e.snapshot
        let far = GraphPoint(x: (e.layout.frames[pattern.id]?.x ?? 0) - 600, y: -600)
        let changes = e.moveBlocks(["matcher": far], name: "Move matcher")
        XCTAssertTrue(changes.contains(FrameMembership.Change(frame: pattern.id, kind: .pattern, block: "matcher", joined: false)))
        XCTAssertTrue(changes.contains(where: \.isWarning))
        XCTAssertFalse(e.graph.frame(pattern.id)!.members.contains("matcher"))
        let s = try XCTUnwrap(FrameMembership.sentence(changes, in: e.graph))
        XCTAssertTrue(s.contains("the pattern's rule no longer applies"), s)
        // The frame refits round what is left: the far block is outside it.
        let r = CanvasRect(e.layout.frames[pattern.id]!)
        XCTAssertFalse(r.contains(CanvasPoint(far.x + 75, far.y + 29)))
        XCTAssertEqual(e.undoManager.undoActionName, "Move matcher")
        e.undo()
        XCTAssertEqual(e.snapshot, before, "one undo step restores the move and the membership")
    }

    func testDraggingIntoALaneJoinsItAndMovingAWholeFrameChangesNothing() throws {
        let e = try editor()
        let lane = try e.addFrame(.lane, around: ["cutter", "shortlist"], name: "intake")
        XCTAssertEqual(lane, "lane:intake")
        let r = CanvasRect(e.layout.frames[lane]!)
        // matcher dropped in the middle of the lane joins it.
        let changes = e.moveBlocks(["matcher": GraphPoint(x: r.mid.x - 75, y: r.mid.y - 29)])
        XCTAssertTrue(changes.contains(FrameMembership.Change(frame: lane, kind: .lane, block: "matcher", joined: true)))
        XCTAssertEqual(Set(e.graph.frame(lane)!.members), ["cutter", "shortlist", "matcher"])
        XCTAssertFalse(changes.contains(where: \.isWarning))
        // Moving every member of the lane together (far away) moves the lane; nobody leaves it.
        let members = e.graph.frame(lane)!.members
        var moves: [BlockID: GraphPoint] = [:]
        for m in members { let p = e.layout.positions[m]!; moves[m] = GraphPoint(x: p.x, y: p.y + 2000) }
        let c2 = e.moveBlocks(moves)
        XCTAssertFalse(c2.contains { $0.frame == lane }, "\(c2)")
        XCTAssertGreaterThan(e.layout.frames[lane]!.y, r.y + 1500, "the lane followed its members")
    }

    func testZonesAndLanesAreCanvasFramesTheRecipesOwnFramesAreNot() throws {
        let e = try editor()
        let z = try e.addFrame(.zone, around: ["interpreter", "router"], dataClass: .restricted)
        XCTAssertEqual(z, "zone:restricted")
        XCTAssertEqual(e.graph.frame(z)?.dataClass, .restricted)
        XCTAssertNotNil(e.layout.frames[z])
        XCTAssertEqual(try e.addFrame(.zone, around: ["matcher"], dataClass: .restricted), "zone:restricted-2")
        XCTAssertThrowsError(try e.addFrame(.zone, around: [], dataClass: .public))
        XCTAssertThrowsError(try e.addFrame(.budget, around: ["matcher"]))
        let budget = e.graph.frames.first { $0.kind == .budget || $0.kind == .pattern }!
        XCTAssertThrowsError(try e.removeFrame(budget.id))
        try e.removeFrame(z)
        XCTAssertNil(e.graph.frame(z)); XCTAssertNil(e.layout.frames[z])
        e.undo()
        XCTAssertNotNil(e.graph.frame(z))
    }

    // MARK: ⌘K, ⌥→ / ⌥↓, release on empty canvas (LAB-2519)

    func testAddingWiredIsOneUndoStepAndRefusesABlockThatTakesNothingFromThePort() throws {
        let e = try editor()
        let depth = e.undoDepth
        let id = try e.add(template("mapper"), at: GraphPoint(x: 0, y: 900), wiredFrom: PortRef("guard", "changes"))
        XCTAssertEqual(e.undoDepth, depth + 1)
        XCTAssertNotNil(e.graph.wires.first { $0.from == PortRef("guard", "changes") && $0.to == PortRef(id, "changes") })
        XCTAssertEqual(e.undoManager.undoActionName, "Add Mapper, wired")
        let before = e.snapshot
        XCTAssertThrowsError(try e.add(template("data"), at: GraphPoint(x: 0, y: 1000), wiredFrom: PortRef("guard", "changes")))
        XCTAssertEqual(e.snapshot, before)
        e.undo()
        XCTAssertNil(e.graph.block(id))
    }

    func testAddAfterPlacesTheBlockToTheRightWithoutOverlapAndWiresIt() throws {
        let e = try editor()
        let id = try e.add(template("mapper"), after: "guard")
        XCTAssertTrue(TidyLayout.overlaps(e.graph, e.layout).isEmpty, "\(TidyLayout.overlaps(e.graph, e.layout))")
        XCTAssertGreaterThan(e.layout.positions[id]!.x, e.layout.positions["guard"]!.x)
        XCTAssertTrue(e.graph.wires.contains { $0.from.block == "guard" && $0.to.block == id })
        // A block that takes nothing guard gives is still added, unwired.
        let d = try e.add(template("data"), after: "guard")
        XCTAssertFalse(e.graph.wires.contains { $0.to.block == d })
    }

    func testNeighboursAndConnectBlocks() throws {
        let g = Graph(blocks: [
            Block(id: "a", kind: .code, typeRef: TypeRef(.role, "a", outputs: ["changes"]), label: "a"),
            Block(id: "b", kind: .code, typeRef: TypeRef(.role, "b", inputs: ["changes"], outputs: ["changes"]), label: "b"),
            Block(id: "c", kind: .code, typeRef: TypeRef(.role, "c", inputs: ["changes"]), label: "c"),
            Block(id: "d", kind: .code, typeRef: TypeRef(.role, "d", inputs: ["document"]), label: "d"),
        ])
        let l = GraphLayout(positions: ["a": GraphPoint(x: 0, y: 0), "b": GraphPoint(x: 240, y: 16), "c": GraphPoint(x: 240, y: 200), "d": GraphPoint(x: 0, y: 160)])
        let s = CanvasScene.build(g, l)
        XCTAssertEqual(CanvasNavigation.neighbour(of: "a", .right, in: s), "b")
        XCTAssertEqual(CanvasNavigation.neighbour(of: "a", .down, in: s), "d")
        XCTAssertEqual(CanvasNavigation.neighbour(of: "b", .down, in: s), "c")
        XCTAssertNil(CanvasNavigation.neighbour(of: "b", .right, in: s))
        let e = GraphEditor(graph: g, layout: l)
        XCTAssertEqual(try e.connectBlocks("a", "b"), "a>b")
        XCTAssertThrowsError(try e.connectBlocks("a", "b"), "every fitting pair already wired")
        XCTAssertThrowsError(try e.connectBlocks("a", "d"), "document does not take changes")
        XCTAssertEqual(CanvasNavigation.blocks(in: CanvasRect(x: -10, y: -10, width: 300, height: 40), scene: s).sorted(), ["a", "b"])
    }

    func testBlockSearchMatchesInOrderAndFiltersByPortType() {
        let p = BlockTemplate.recipePalette
        XCTAssertEqual(BlockSearch.results("", in: p).count, p.flatMap(\.items).count)
        XCTAssertEqual(BlockSearch.results("guard", in: p).first?.id, "guard")
        XCTAssertEqual(BlockSearch.results("cv", in: p).first?.id, "citation-verifier", "word starts score higher")
        XCTAssertTrue(BlockSearch.results("zzzz", in: p).isEmpty)
        let takesChanges = BlockSearch.results("", in: p, filter: .takes(.changes))
        XCTAssertFalse(takesChanges.isEmpty)
        XCTAssertTrue(takesChanges.allSatisfy { BlockSearch.accepts($0, .takes(.changes)) })
        XCTAssertTrue(takesChanges.contains { $0.id == "mapper" })
        XCTAssertFalse(takesChanges.contains { $0.id == "data" })
        let fits = BlockSearch.results("", in: p, filter: .fits(from: .changes, to: .changes))
        XCTAssertTrue(fits.allSatisfy { BlockSearch.accepts($0, .fits(from: .changes, to: .changes)) })
        XCTAssertTrue(fits.contains { $0.id == "guard" })
        XCTAssertNil(BlockSearch.score("xy", "yx"))
    }

    // MARK: Slots and Finder (LAB-2596)

    func testFillingASlotKeepsItsWiresAndRefusesABlockThatDoesNotFit() throws {
        let src = Block(id: "src", kind: .code, typeRef: TypeRef(.role, "src", outputs: ["changes"]), label: "src")
        let ghost = Block(id: "slot", kind: .lm, typeRef: TypeRef(.role, "slot", inputs: ["changes"], outputs: ["warrant"]), label: "Choose a reader")
        let dst = Block(id: "dst", kind: .code, typeRef: TypeRef(.role, "dst", inputs: ["warrant"]), label: "dst")
        let g = Graph(blocks: [src, dst], wires: [GraphWire(id: "src>slot", from: PortRef("src", "changes"), to: PortRef("slot", "changes")),
                                                  GraphWire(id: "slot>dst", from: PortRef("slot", "warrant"), to: PortRef("dst", "warrant"))],
                      frames: [GraphFrame(id: "lane:x", kind: .lane, members: ["slot"])], ghosts: [ghost])
        let e = GraphEditor(graph: g, layout: GraphLayout(positions: ["src": GraphPoint(x: 0, y: 0), "slot": GraphPoint(x: 240, y: 0), "dst": GraphPoint(x: 480, y: 0)]))
        let before = e.snapshot
        XCTAssertThrowsError(try e.fill(slot: "slot", with: template("data")))
        XCTAssertEqual(e.snapshot, before)
        let reader = BlockTemplate(id: "reader", kind: .lm, label: "Reader", inputs: ["changes"], outputs: ["warrant"])
        let id = try e.fill(slot: "slot", with: reader)
        XCTAssertEqual(id, "reader")
        XCTAssertTrue(e.graph.ghosts.isEmpty)
        XCTAssertEqual(e.layout.positions[id], GraphPoint(x: 240, y: 0))
        XCTAssertNil(e.layout.positions["slot"])
        XCTAssertEqual(e.graph.wire("src>slot")?.to, PortRef(id, "changes"))
        XCTAssertEqual(e.graph.wire("slot>dst")?.from, PortRef(id, "warrant"))
        XCTAssertEqual(e.graph.frame("lane:x")?.members, [id])
        e.undo()
        XCTAssertEqual(e.snapshot, before)
    }

    func testModelFilesFromFinder() throws {
        let e = try editor()
        let root = URL(fileURLWithPath: "/tmp/acme")
        let onnx = URL(fileURLWithPath: "/tmp/acme/models/matcher-v4.onnx")
        XCTAssertEqual(try e.plugIn(file: onnx, on: "matcher", at: GraphPoint(x: 0, y: 0), relativeTo: root), "matcher")
        XCTAssertEqual(e.graph.block("matcher")?.tag, .plugIn)
        XCTAssertEqual(e.graph.block("matcher")?.properties["model_file"], .string("models/matcher-v4.onnx"))
        XCTAssertEqual(e.graph.role("matcher")?.model, "matcher-v4")
        XCTAssertThrowsError(try e.plugIn(file: onnx, on: "cutter", at: GraphPoint(x: 0, y: 0)), "a code step takes no model file")
        XCTAssertThrowsError(try e.plugIn(file: URL(fileURLWithPath: "/tmp/notes.txt"), on: nil, at: GraphPoint(x: 0, y: 0)))
        let n = try e.plugIn(file: URL(fileURLWithPath: "/elsewhere/qwen3.gguf"), on: nil, at: GraphPoint(x: 0, y: 1200), relativeTo: root)
        XCTAssertEqual(e.graph.block(n)?.kind, .lm)
        XCTAssertEqual(e.graph.block(n)?.properties["model_file"], .string("/elsewhere/qwen3.gguf"))
        XCTAssertEqual(GraphEditor.modelKind(forFile: URL(fileURLWithPath: "a.ONNX")), .small)
    }

    // MARK: YAML replace and the Edit menu (LAB-2601)

    func testReplacingTheGraphKeepsPositionsPlacesNewBlocksAndIsOneUndoStep() throws {
        let e = try editor()
        let z = try e.addFrame(.zone, around: ["router"], dataClass: .confidential)
        var g = e.graph
        g.frames.removeAll { $0.id == z }   // a file never holds zones
        g.blocks.append(Block(id: "extra", kind: .code, typeRef: TypeRef(.role, "extra", inputs: ["changes"]), label: "extra"))
        g.blocks.removeAll { $0.id == "mapper" }
        g.wires.removeAll { $0.from.block == "mapper" || $0.to.block == "mapper" }
        let routerAt = e.layout.positions["router"]
        let before = e.snapshot
        e.replace(with: g)
        XCTAssertEqual(e.undoManager.undoActionName, "Edit YAML")
        XCTAssertEqual(e.layout.positions["router"], routerAt, "blocks keep their places by stable id")
        XCTAssertNotNil(e.layout.positions["extra"], "new blocks are placed")
        XCTAssertNil(e.layout.positions["mapper"])
        XCTAssertNotNil(e.graph.frame(z), "a zone the file cannot hold is carried over")
        XCTAssertTrue(TidyLayout.overlaps(e.graph, e.layout).isEmpty)
        e.undo()
        XCTAssertEqual(e.snapshot, before)
    }

    func testTheEditMenusDirectUndoKeepsTheUndoCountRight() throws {
        let e = try editor()
        e.nudge(["matcher"], dx: 8, dy: 0)
        e.nudge(["guard"], dx: 8, dy: 0)
        XCTAssertEqual(e.undoDepth, 2)
        // The Edit menu sends undo: to the window, which calls the UndoManager itself, not GraphEditor.undo().
        e.undoManager.undo()
        XCTAssertEqual(e.undoDepth, 1)
        XCTAssertEqual(e.undoManager.redoActionName, "Move guard")
        e.undoManager.redo()
        XCTAssertEqual(e.undoDepth, 2)
        e.undo(); e.undo(); e.undo()
        XCTAssertEqual(e.undoDepth, 0)
    }

    func testOneHundredRandomPartTwoEditsUndoAndRedoToIdentity() throws {
        let e = try editor()
        var rng = CanvasFixtures.Seeded(42)
        let start = e.snapshot
        var states = [start]
        for i in 0..<100 {
            let ids = e.graph.blocks.map(\.id)
            switch Int.random(in: 0..<5, using: &rng) {
            case 0: e.moveBlocks([ids.randomElement(using: &rng)!: GraphPoint(x: .random(in: -400...1600, using: &rng), y: .random(in: -400...900, using: &rng))])
            case 1: _ = try? e.add(template("guard"), after: ids.randomElement(using: &rng)!)
            case 2: _ = try? e.addFrame(.zone, around: [ids.randomElement(using: &rng)!], dataClass: DataClass.allCases.randomElement(using: &rng)!)
            case 3: _ = try? e.connectBlocks(ids.randomElement(using: &rng)!, ids.randomElement(using: &rng)!)
            default: e.nudge([ids.randomElement(using: &rng)!], dx: 8, dy: Double(i % 3) * 8)
            }
            if e.snapshot != states.last! { states.append(e.snapshot) }
        }
        for s in states.reversed().dropFirst() { e.undo(); XCTAssertEqual(e.snapshot, s) }
        XCTAssertEqual(e.snapshot, start)
        for s in states.dropFirst() { e.redo(); XCTAssertEqual(e.snapshot, s) }
    }

    // MARK: Level of detail, fit, minimap (LAB-2652)

    func testLevelOfDetail() {
        XCTAssertEqual(CanvasDetail.level(1), .full)
        XCTAssertEqual(CanvasDetail.level(0.5), .full)
        XCTAssertEqual(CanvasDetail.level(0.49), .labels)
        XCTAssertEqual(CanvasDetail.level(0.3), .labels)
        XCTAssertEqual(CanvasDetail.level(0.25), .bars)
        XCTAssertTrue(CanvasDetail.showsChip(zoom: 0.3, red: true))
        XCTAssertFalse(CanvasDetail.showsChip(zoom: 0.5, red: false))
        XCTAssertTrue(CanvasDetail.showsChip(zoom: 0.6, red: false))
    }

    func testFitAndMinimapGeometry() {
        let r = CanvasRect(x: 100, y: 200, width: 400, height: 200)
        let f = CanvasNavigation.fit(r, viewport: (1000, 600), margin: 32, maxZoom: 1.5)
        XCTAssertEqual(f.zoom, 1.5, accuracy: 1e-9)
        XCTAssertEqual(r.mid.x * f.zoom + f.panX, 500, accuracy: 1e-6, "centred")
        XCTAssertEqual(r.mid.y * f.zoom + f.panY, 300, accuracy: 1e-6)
        XCTAssertEqual(CanvasNavigation.fit(CanvasRect(x: 0, y: 0, width: 100_000, height: 10), viewport: (1000, 600)).zoom, 0.25, "clamped")

        XCTAssertFalse(MinimapGeometry.shows(blockCount: 30))
        XCTAssertTrue(MinimapGeometry.shows(blockCount: 31))
        let bounds = CanvasRect(x: 0, y: 0, width: 4000, height: 1000)
        let m = MinimapGeometry(bounds: bounds, viewport: CanvasRect(x: 0, y: 0, width: 1000, height: 600))
        let p = CanvasPoint(1234, 567)
        let back = m.toGraph(m.toMap(p))
        XCTAssertEqual(back.x, p.x, accuracy: 1e-6); XCTAssertEqual(back.y, p.y, accuracy: 1e-6)
        let all = m.toMap(bounds)
        XCTAssertGreaterThanOrEqual(all.x, 0); XCTAssertLessThanOrEqual(all.maxX, MinimapGeometry.size.width + 1e-9)
        XCTAssertLessThanOrEqual(all.maxY, MinimapGeometry.size.height + 1e-9)
        // A click on the map centres the view on that graph point.
        let click = m.toMap(CanvasPoint(3000, 500))
        let pan = m.pan(centringOn: click, zoom: 0.5, viewport: (1000, 600))
        XCTAssertEqual(3000 * 0.5 + pan.x, 500, accuracy: 1e-6)
        XCTAssertEqual(500 * 0.5 + pan.y, 300, accuracy: 1e-6)
    }
}

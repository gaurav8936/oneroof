import XCTest
@testable import OneRoofCore

/// LAB-2672 · V2 F9 · "Bump all users": one action bumps every recipe pinned to an older part version, each recipe's
/// diff is shown first (nothing written by the plan), and each recipe is one undo step.
final class PartsBumpTests: XCTestCase {
    private var project: URL!
    private var lib: PartsLibrary { PartsLibrary(project: project) }
    private let codec = RecipeCodec()

    override func setUpWithError() throws {
        project = FileManager.default.temporaryDirectory.appendingPathComponent("f9-bump-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: project.appendingPathComponent("recipes"), withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: project) }

    private func url(_ name: String) -> URL { project.appendingPathComponent("recipes/\(name).yaml") }
    private func write(_ g: Graph, _ name: String) throws {
        try codec.file(from: g, preserving: try? Data(contentsOf: url(name))).write(to: url(name))
    }
    private func read(_ name: String) throws -> Graph { try codec.graph(from: Data(contentsOf: url(name))) }
    private func bytes(_ name: String) throws -> Data { try Data(contentsOf: url(name)) }

    /// Three users of `guard-check@v1` (the docket it came from, a small intake recipe, and a copy whose guard was
    /// edited by hand), then v2 saved: every user stays pinned to v1.
    private func threeUsersThenV2() throws {
        var docket = try CanvasFixtures.docket()
        docket.frames.append(GraphFrame(id: "group:guard_check", kind: .pattern, members: ["matcher", "guard"]))
        docket = try lib.save(frame: "group:guard_check", of: docket, as: "guard-check", name: "Guard check").graph
        try write(docket, "docket")
        var b = try GraphDiffTests.graph(GraphDiffTests.recipe("intake-check", roles: ["reader": ["by": "code", "agent": "bm25-shortlist"], "sink": ["by": "code"]],
            stages: [["id": "reader", "role": "reader", "inputs": [["name": "docket.new", "type": "document"]], "outputs": [["name": "candidates", "type": "pairs"]]],
                     ["id": "sink", "role": "sink", "inputs": [["name": "changes", "type": "changes"]], "outputs": [["name": "done", "type": "record"]]]]))
        _ = try Parts.insert(try XCTUnwrap(lib.part("guard-check")), version: 1, into: &b)
        b.wires.append(GraphWire(id: "reader>matcher", from: PortRef("reader", "candidates"), to: PortRef("matcher", "candidates")))
        b.wires.append(GraphWire(id: "guard>sink", from: PortRef("guard", "changes"), to: PortRef("sink", "changes")))
        try write(b, "intake")
        var edited = docket
        let gi = try XCTUnwrap(edited.blocks.firstIndex { $0.id == "guard" })
        edited.blocks[gi].properties["procedure"] = .string("hand-tuned")
        try write(edited, "zz-edited")
        var v2 = try XCTUnwrap(lib.part("guard-check")?.version(1)).body
        var stages = v2["stages"]!.array
        var g = stages[1].object; g["procedure"] = .string("durations, money and duty words; escalate only"); stages[1] = .object(g)
        v2["stages"] = .array(stages)
        XCTAssertEqual(try lib.save(body: v2, as: "guard-check", note: "guard procedure"), PartRef("guard-check", 2))
    }

    func testThePlanShowsEachRecipesDiffAndWritesNothing() throws {
        try threeUsersThenV2()
        let before = try ["docket", "intake", "zz-edited"].map(bytes)
        let plan = try PartsBump.plan(part: "guard-check", in: lib)
        XCTAssertEqual(try ["docket", "intake", "zz-edited"].map(bytes), before, "the preview writes nothing")
        XCTAssertEqual(plan.items.map(\.name), ["docket", "intake"])
        XCTAssertEqual(plan.items.map(\.from), [[1], [1]])
        XCTAssertEqual(plan.skipped.map { $0.recipe.lastPathComponent }, ["zz-edited.yaml"])
        XCTAssertTrue(plan.skipped[0].reason.contains("edited"), plan.skipped[0].reason)
        XCTAssertEqual(plan.summary.prefix(38), "Bump 2 recipes to guard-check@v2 · 1 s")
        for item in plan.items {
            XCTAssertFalse(item.diff.isEmpty)
            XCTAssertTrue(item.preview.hasPrefix("What changed in \(item.name): guard-check v1 → v2"), item.preview)
            XCTAssertTrue(item.preview.contains("~ guard"), item.preview)
            XCTAssertEqual(item.dropped, [], "the wires into and out of the part are kept")
            XCTAssertNotEqual(item.before, item.after)
        }
        XCTAssertThrowsError(try PartsBump.plan(part: "nope", in: lib))
    }

    func testOneActionBumpsAllUsersWithOneUndoPerRecipe() throws {
        try threeUsersThenV2()
        let docket0 = try bytes("docket"), intake0 = try bytes("intake"), edited0 = try bytes("zz-edited")
        let plan = try PartsBump.plan(part: "guard-check", in: lib)
        let session = PartsBump.Session()
        try session.apply(plan)
        for name in ["docket", "intake"] {
            let g = try read(name)
            XCTAssertEqual(g.partUses.map(\.ref.description), ["guard-check@v2"], name)
            XCTAssertEqual(lib.status(g.partUses[0], in: g), .current, name)
            XCTAssertEqual(g.block("guard")?.properties["procedure"]?.string, "durations, money and duty words; escalate only", name)
        }
        XCTAssertEqual(try bytes("zz-edited"), edited0, "an edited copy is never bumped over")
        XCTAssertEqual(try PartsBump.plan(part: "guard-check", in: lib).items, [], "nothing left behind")
        // One undo per recipe, newest first, each named; undo restores the exact bytes, redo the bump.
        XCTAssertEqual(session.undo.depth, 2)
        XCTAssertEqual(session.undo.undoName, "Bump guard-check in intake to v2")
        session.undo.undo()
        XCTAssertEqual(try bytes("intake"), intake0)
        XCTAssertNotEqual(try bytes("docket"), docket0, "the docket's bump is its own step")
        XCTAssertEqual(session.undo.undoName, "Bump guard-check in docket to v2")
        session.undo.undo()
        XCTAssertEqual(try bytes("docket"), docket0)
        session.undo.redo(); session.undo.redo()
        XCTAssertEqual(try bytes("docket"), plan.items[0].after)
        XCTAssertEqual(try bytes("intake"), plan.items[1].after)
    }

    func testARecipeChangedSinceThePreviewIsRefusedAndNothingIsWritten() throws {
        try threeUsersThenV2()
        let plan = try PartsBump.plan(part: "guard-check", in: lib)
        let docket0 = try bytes("docket")
        try (String(decoding: try bytes("intake"), as: UTF8.self) + "\n").write(to: url("intake"), atomically: true, encoding: .utf8)
        let session = PartsBump.Session()
        XCTAssertThrowsError(try session.apply(plan)) { XCTAssertEqual(($0 as? PartsBump.Refusal)?.message, "intake changed since the preview: look at the bump again") }
        XCTAssertEqual(try bytes("docket"), docket0)
        XCTAssertFalse(session.undo.canUndo)
    }
}

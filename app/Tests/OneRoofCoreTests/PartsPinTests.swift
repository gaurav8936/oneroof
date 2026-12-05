import XCTest
@testable import OneRoofCore

/// LAB-2631 · V2 F9 · Parts library (D62). A pattern frame of Acme's docket saves as `parts/guard-check.yaml` v1; two
/// recipes use it linked; bumping to v2 leaves both on v1 until each updates; detach makes an independent copy; part
/// references load and save without loss, and files without parts still round-trip byte for byte.
final class PartsPinTests: XCTestCase {
    private var project: URL!
    private var lib: PartsLibrary { PartsLibrary(project: project) }
    private let codec = RecipeCodec()

    override func setUpWithError() throws {
        project = FileManager.default.temporaryDirectory.appendingPathComponent("f9-parts-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: project.appendingPathComponent("recipes"), withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: project) }

    private func url(_ name: String) -> URL { project.appendingPathComponent("recipes/\(name).yaml") }
    private func write(_ g: Graph, _ name: String) throws {
        let u = url(name)
        let original = try? Data(contentsOf: u)
        try codec.file(from: g, preserving: original).write(to: u)
    }
    private func read(_ name: String) throws -> Graph { try codec.graph(from: Data(contentsOf: url(name))) }

    /// The docket with a pattern frame round the matcher and the guard, saved as the part `guard-check`.
    private func docketWithPart() throws -> Graph {
        var g = try CanvasFixtures.docket()
        g.frames.append(GraphFrame(id: "group:guard_check", kind: .pattern, members: ["matcher", "guard"]))
        let (linked, ref) = try lib.save(frame: "group:guard_check", of: g, as: "guard-check", name: "Guard check", note: "matcher + numbers guard")
        XCTAssertEqual(ref, PartRef("guard-check", 1))
        return linked
    }

    /// A second, small recipe that feeds candidates into the part and takes its changes out.
    private func intake() throws -> Graph {
        try GraphDiffTests.graph(GraphDiffTests.recipe("intake-check", roles: ["reader": ["by": "code", "agent": "bm25-shortlist"], "sink": ["by": "code"]],
            stages: [["id": "reader", "role": "reader", "inputs": [["name": "docket.new", "type": "document"]], "outputs": [["name": "candidates", "type": "pairs"]]],
                     ["id": "sink", "role": "sink", "inputs": [["name": "changes", "type": "changes"]], "outputs": [["name": "done", "type": "record"]]]]))
    }

    func testPartRefSyntax() {
        XCTAssertEqual(PartRef("guard-check@v2"), PartRef("guard-check", 2))
        XCTAssertEqual(PartRef("guard-check@2"), PartRef("guard-check", 2))
        XCTAssertNil(PartRef("guard-check")); XCTAssertNil(PartRef("@v1")); XCTAssertNil(PartRef("x@v0"))
        XCTAssertEqual(PartRef("a", 3).description, "a@v3")
        XCTAssertTrue(Parts.isValidId("guard-check_2")); XCTAssertFalse(Parts.isValidId("Guard check"))
    }

    func testSaveAFrameAsAPartAndTheFileReadsBack() throws {
        let g = try docketWithPart()
        let part = try XCTUnwrap(lib.part("guard-check"))
        XCTAssertEqual(part.name, "Guard check")
        XCTAssertEqual(part.latest, 1)
        let v1 = try XCTUnwrap(part.version(1))
        XCTAssertEqual(v1.note, "matcher + numbers guard")
        XCTAssertEqual(v1.body["stages"]?.array.compactMap { $0["id"]?.string }, ["matcher", "guard"])
        XCTAssertEqual(v1.body["transitions"]?.array.compactMap { $0["id"]?.string }, ["matcher>guard"], "only the wire inside the frame")
        XCTAssertEqual(Set(v1.body["roles"]?.object.keys.map { $0 } ?? []), ["matcher", "guard"])
        // The frame is now linked.
        XCTAssertEqual(g.partUses.map(\.ref), [PartRef("guard-check", 1)])
        XCTAssertEqual(lib.status(g.partUses[0], in: g), .current)
        // The file is JSON in .yaml with sorted keys, and writes the same bytes again.
        let bytes = try Data(contentsOf: lib.url(for: "guard-check"))
        XCTAssertEqual(try part.data(), bytes)
        XCTAssertNoThrow(try JSONValue(data: bytes))
        // Saving the same frame again is not a new version.
        XCTAssertEqual(try lib.save(frame: "group:guard_check", of: g, as: "guard-check").ref, PartRef("guard-check", 1))
        XCTAssertEqual(lib.part("guard-check")?.latest, 1)
        // A zone or the finish line is not a part.
        XCTAssertThrowsError(try Parts.body(of: "budget", in: g))
        XCTAssertThrowsError(try Parts.body(of: ["finish"], in: g))
    }

    func testTwoRecipesPinnedBumpUpdateAndDetach() throws {
        // Recipe 1: the docket the part came from. Recipe 2: a new recipe that uses it, wired in and out.
        try write(try docketWithPart(), "docket")
        var b = try intake()
        let use = try Parts.insert(try XCTUnwrap(lib.part("guard-check")), version: 1, into: &b)
        XCTAssertEqual(use.prefix, "", "no clash, so the copy keeps the part's ids")
        XCTAssertEqual(use.members, ["matcher", "guard"])
        b.wires.append(GraphWire(id: "reader>matcher", from: PortRef("reader", "candidates"), to: PortRef("matcher", "candidates")))
        b.wires.append(GraphWire(id: "guard>sink", from: PortRef("guard", "changes"), to: PortRef("sink", "changes")))
        try write(b, "intake")
        XCTAssertEqual(lib.users(of: "guard-check").map { $0.recipe.lastPathComponent }, ["docket.yaml", "intake.yaml"])
        for name in ["docket", "intake"] {
            let g = try read(name)
            XCTAssertEqual(g.partUses.map(\.ref.description), ["guard-check@v1"], name)
            XCTAssertEqual(lib.status(g.partUses[0], in: g), .current, name)
        }

        // Bump: v2 gives the guard a procedure and the matcher a newer model.
        var v2 = try XCTUnwrap(lib.part("guard-check")?.version(1)).body
        var stages = v2["stages"]!.array
        var guardStage = stages[1].object; guardStage["procedure"] = .string("durations, money and duty words; escalate only")
        stages[1] = .object(guardStage); v2["stages"] = .array(stages)
        var roles = v2["roles"]!.object
        var matcher = roles["matcher"]!.object; matcher["model"] = .string("ed-minilm-l6-3way-v6"); roles["matcher"] = .object(matcher)
        v2["roles"] = .object(roles)
        let docketBytes = try Data(contentsOf: url("docket")), intakeBytes = try Data(contentsOf: url("intake"))
        XCTAssertEqual(try lib.save(body: v2, as: "guard-check", note: "guard procedure"), PartRef("guard-check", 2))

        // Pinned users stay on v1: no file changed, both read as behind, their content is still v1's.
        XCTAssertEqual(try Data(contentsOf: url("docket")), docketBytes)
        XCTAssertEqual(try Data(contentsOf: url("intake")), intakeBytes)
        for name in ["docket", "intake"] {
            let g = try read(name)
            XCTAssertEqual(lib.status(g.partUses[0], in: g), .behind(latest: 2), name)
            XCTAssertNil(g.block("guard")?.properties["procedure"], name)
            XCTAssertEqual(g.role("matcher")?.model, "ed-minilm-l6-3way", name)
        }

        // Update the intake recipe only.
        var bi = try read("intake")
        let dropped = try Parts.update(bi.partUses[0], to: 2, part: try XCTUnwrap(lib.part("guard-check")), in: &bi)
        XCTAssertEqual(dropped, [], "the wires into and out of the part are kept")
        XCTAssertEqual(bi.partUses.map(\.ref.description), ["guard-check@v2"])
        XCTAssertEqual(bi.block("guard")?.properties["procedure"]?.string, "durations, money and duty words; escalate only")
        XCTAssertEqual(bi.role("matcher")?.model, "ed-minilm-l6-3way-v6")
        XCTAssertNotNil(bi.wire("reader>matcher")); XCTAssertNotNil(bi.wire("guard>sink"))
        try write(bi, "intake")
        let bi2 = try read("intake")
        XCTAssertEqual(lib.status(bi2.partUses[0], in: bi2), .current)
        let docket = try read("docket")
        XCTAssertEqual(lib.status(docket.partUses[0], in: docket), .behind(latest: 2), "the docket is still pinned to v1")
        XCTAssertNoThrow(try RecipeCodec.recipe(from: bi2), "the runner still reads a recipe with a part")

        // Detach the docket: an independent copy no later version reaches.
        var dk = docket
        Parts.detach(dk.partUses[0], in: &dk)
        XCTAssertTrue(dk.partUses.isEmpty)
        XCTAssertEqual(dk.frame("group:guard_check")?.members, ["matcher", "guard"], "the copy stays, as the recipe's own group")
        try write(dk, "docket")
        XCTAssertEqual(lib.users(of: "guard-check").map { $0.recipe.lastPathComponent }, ["intake.yaml"])
        var v3 = v2; v3["format"] = .number(3); v3["kind"] = .string("system")
        var s3 = v3["stages"]!.array; var g3 = s3[1].object; g3["procedure"] = .string("v3"); s3[1] = .object(g3); v3["stages"] = .array(s3)
        XCTAssertEqual(try lib.save(body: v3, as: "guard-check"), PartRef("guard-check", 3))
        let after = try read("docket")
        XCTAssertNil(after.block("guard")?.properties["procedure"], "detached: v3 does not reach it")
        let bi3 = try read("intake")
        XCTAssertEqual(lib.status(bi3.partUses[0], in: bi3), .behind(latest: 3))

        // Editing a linked copy shows as edited (an update would replace it; detach keeps it).
        var edited = bi3
        edited.blocks[edited.blocks.firstIndex { $0.id == "guard" }!].properties["procedure"] = .string("by hand")
        guard case .edited(let why) = lib.status(edited.partUses[0], in: edited) else { return XCTFail("\(lib.status(edited.partUses[0], in: edited))") }
        XCTAssertEqual(why, "1 block changed")
    }

    func testASecondCopyInTheSameRecipeIsPrefixedAndRoundTrips() throws {
        var g = try docketWithPart()
        let use = try Parts.insert(try XCTUnwrap(lib.part("guard-check")), version: 1, into: &g)
        XCTAssertEqual(use.frame, "group:guard_check_2")
        XCTAssertEqual(use.prefix, "guard_check_2_")
        XCTAssertEqual(use.members, ["guard_check_2_matcher", "guard_check_2_guard"])
        XCTAssertNotNil(g.wire("guard_check_2_matcher>guard_check_2_guard"))
        XCTAssertEqual(g.block("guard_check_2_guard")?.typeRef?.name, "guard_check_2_guard", "its role is prefixed too")
        XCTAssertEqual(g.role("guard_check_2_guard")?.agent, "numbers-guard")
        try write(g, "docket")
        let back = try read("docket")
        XCTAssertEqual(back.partUses.map(\.prefix), ["", "guard_check_2_"])
        XCTAssertFalse(back.unmodelled.contains { $0.contains("part") }, "part keys are modelled: \(back.unmodelled)")
        for u in back.partUses { XCTAssertEqual(lib.status(u, in: back), .current, u.frame) }
        // Unchanged graph, saved with the original: the same bytes.
        let bytes = try Data(contentsOf: url("docket"))
        XCTAssertEqual(try codec.file(from: back, preserving: bytes), bytes)
        // A new file (no original) keeps the links too.
        let fresh = try codec.graph(from: codec.file(from: back, preserving: nil))
        XCTAssertEqual(fresh.partUses, back.partUses)
    }

    func testFilesWithoutPartsRoundTripByteForByte() throws {
        for f in GraphRoundTripTests.recipeFiles {
            let data = try Data(contentsOf: f)
            let g = try codec.graph(from: data)
            XCTAssertTrue(g.partUses.isEmpty)
            XCTAssertEqual(try codec.file(from: g, preserving: data), data, f.lastPathComponent)
        }
        // A plain group (no link) still reads as a group, not a part.
        let g = try GraphDiffTests.graph(GraphDiffTests.recipe(roles: GraphDiffTests.threeRoles, stages: GraphDiffTests.threeStages,
                                                               extra: ["groups": ["g1": ["stages": ["a", "b"]]]]))
        XCTAssertTrue(g.partUses.isEmpty)
    }

    func testUpdateDropsAWireWhosePortIsGone() throws {
        try write(try docketWithPart(), "docket")
        var b = try intake()
        let use = try Parts.insert(try XCTUnwrap(lib.part("guard-check")), version: 1, into: &b)
        b.wires.append(GraphWire(id: "guard>sink", from: PortRef("guard", "changes"), to: PortRef("sink", "changes")))
        // v2 drops the guard stage's `changes` output and leaves only `result`.
        var v2 = try XCTUnwrap(lib.part("guard-check")?.version(1)).body
        var stages = v2["stages"]!.array
        var gs = stages[1].object
        gs["outputs"] = .array(gs["outputs"]!.array.filter { $0["name"]?.string == "result" })
        stages[1] = .object(gs); v2["stages"] = .array(stages)
        try lib.save(body: v2, as: "guard-check")
        let dropped = try Parts.update(use, to: 2, part: try XCTUnwrap(lib.part("guard-check")), in: &b)
        XCTAssertEqual(dropped.map(\.id), ["guard>sink"])
        XCTAssertNil(b.wire("guard>sink"))
        XCTAssertThrowsError(try Parts.update(b.partUses[0], to: 9, part: try XCTUnwrap(lib.part("guard-check")), in: &b))
        XCTAssertEqual(Parts.status(b.partUses[0], in: b, part: nil), .missing)
    }
}

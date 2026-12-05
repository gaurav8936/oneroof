import XCTest
@testable import OneRoofCore

/// LAB-2632 · V2 F9 · Project-wide block search over Acme 2015: "where is the guard used", "every block on a hosted
/// model", "every unpinned model" (none on Acme, whose registry ids are their own pins; a copy with a versioned
/// registry finds the blocks C11 would flag), key:value predicates and text.
final class BlockSearchTests: XCTestCase {
    static var acme: URL { URL(fileURLWithPath: ReferenceManifestTests.reference) }
    private func ids(_ hits: [BlockHit]) -> [String] { hits.map(\.id) }

    func testWhereIsTheGuardUsed() {
        let ix = ProjectIndex.load(project: Self.acme)
        XCTAssertEqual(ix.recipes.map(\.id), ["docket-change-to-action", "document-to-record", "obligation-lookup"])
        XCTAssertTrue(ix.unreadable.isEmpty)
        for q in ["where is guard used", "Where is the guard used?", "uses:guard", "who uses guard"] {
            let hits = ProjectBlockSearch.search(q, in: ix)
            XCTAssertEqual(ids(hits), ["docket-change-to-action/guard"], q)
        }
        let hit = ProjectBlockSearch.search("where is guard used", in: ix)[0]
        XCTAssertEqual(hit.url.lastPathComponent, "docket-change-to-action.yaml")
        XCTAssertEqual(hit.why, "block guard")
        // By the agent's name, as a word of `numbers-guard`.
        XCTAssertEqual(ids(ProjectBlockSearch.search("where is numbers-guard used", in: ix)), ["docket-change-to-action/guard"])
        XCTAssertEqual(ProjectBlockSearch.search("where is numbers-guard used", in: ix)[0].why, "agent numbers-guard")
        // The router agent is shared by two recipes.
        XCTAssertEqual(ids(ProjectBlockSearch.search("where is reviewer-router used", in: ix)),
                       ["docket-change-to-action/router", "obligation-lookup/router"])
    }

    func testEveryBlockOnAHostedModel() {
        let ix = ProjectIndex.load(project: Self.acme)
        let hits = ProjectBlockSearch.search("every block on a hosted model", in: ix)
        XCTAssertEqual(ids(hits), ["docket-change-to-action/interpreter", "document-to-record/fast_reader", "document-to-record/strong_reader"])
        XCTAssertEqual(hits[0].why, "on claude-haiku-4-5 (gateway)")
        XCTAssertEqual(BlockQuery.parse("every block on a hosted model"), .hosted)
        XCTAssertEqual(BlockQuery.parse("hosted"), .hosted)
    }

    func testEveryUnpinnedModel() throws {
        // Acme's package pins every model it names (Scenarios H3), so nothing floats (as C11 and X3 say of Acme).
        let acme = ProjectIndex.load(project: Self.acme)
        XCTAssertEqual(BlockQuery.parse("every unpinned model"), .unpinned)
        XCTAssertEqual(ids(ProjectBlockSearch.search("every unpinned model", in: acme)), [])

        // A copy whose registry versions the Haiku model: the blocks that name it bare now float; one pinned with
        // `@<version>` does not; a model block naming no model is unpinned too.
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("f9-search-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let fm = FileManager.default
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        for sub in ["recipes", "agents"] { try fm.copyItem(at: Self.acme.appendingPathComponent(sub), to: dir.appendingPathComponent(sub)) }
        var models = try JSONValue(data: Data(contentsOf: Self.acme.appendingPathComponent("models.yaml"))).object
        models["models"] = .array(models["models"]!.array.map { m in
            // Scenarios H3 gave every Acme model a version (pinned by the package, which this copy leaves out): only Haiku keeps one here.
            guard m["id"]?.string == "claude-haiku-4-5" else { var o = m.object; o["versions"] = nil; return .object(o) }
            var o = m.object; o["versions"] = .array([.string("20251001")]); return .object(o)
        })
        try JSONSerialization.data(withJSONObject: JSONValue.object(models).any).write(to: dir.appendingPathComponent("models.yaml"))
        // document-to-record pins its fast reader.
        let dtr = dir.appendingPathComponent("recipes/document-to-record.yaml")
        let text = try String(contentsOf: dtr, encoding: .utf8)
        try text.replacingOccurrences(of: "\"model\": \"claude-haiku-4-5\"", with: "\"model\": \"claude-haiku-4-5@20251001\"").write(to: dtr, atomically: true, encoding: .utf8)
        let ix = ProjectIndex.load(project: dir)
        let hits = ProjectBlockSearch.search("every unpinned model", in: ix)
        XCTAssertEqual(ids(hits), ["docket-change-to-action/interpreter"])
        XCTAssertEqual(hits[0].why, "interpreter runs claude-haiku-4-5, which floats; pin it to a registry version", "C11's own sentence")
        let c11 = C11EveryModelIsPinned().run(ix.recipes[0].graph, ix.context).flatMap(\.blocks)
        XCTAssertEqual(c11, ["interpreter"], "search and C11 agree")
        // Hosted and unpinned together.
        XCTAssertEqual(ids(ProjectBlockSearch.search("hosted unpinned", in: ix)), ["docket-change-to-action/interpreter"])
    }

    func testKeyValuePredicatesAndText() {
        let ix = ProjectIndex.load(project: Self.acme)
        XCTAssertEqual(ids(ProjectBlockSearch.search("kind:gate", in: ix)),
                       ["docket-change-to-action/review", "document-to-record/review", "obligation-lookup/review"])
        XCTAssertEqual(ids(ProjectBlockSearch.search("kind:gate recipe:docket", in: ix)), ["docket-change-to-action/review"])
        XCTAssertEqual(ids(ProjectBlockSearch.search("kind:small", in: ix)), ["docket-change-to-action/matcher"])
        XCTAssertEqual(ids(ProjectBlockSearch.search("model:sonnet", in: ix)), ["document-to-record/strong_reader"])
        XCTAssertEqual(ids(ProjectBlockSearch.search("agent:warrant", in: ix)), ["docket-change-to-action/interpreter"])
        let takes = ProjectBlockSearch.search("takes:pairs", in: ix)
        XCTAssertEqual(ids(takes), ["docket-change-to-action/matcher"])
        XCTAssertEqual(takes[0].why, "takes candidates: pairs")
        XCTAssertTrue(ids(ProjectBlockSearch.search("gives:changes", in: ix)).contains("docket-change-to-action/guard"))
        XCTAssertEqual(ProjectBlockSearch.search("match", in: ix).first?.id, "docket-change-to-action/matcher")
        XCTAssertEqual(BlockQuery.parse("kind:gate model:haiku hello"), .all([.kind(.gate), .model("haiku"), .text("hello")]))
        XCTAssertEqual(ProjectBlockSearch.search("", in: ix).count, ix.recipes.reduce(0) { $0 + $1.graph.blocks.filter { $0.typeRef?.part != .end }.count })
        XCTAssertTrue(ProjectBlockSearch.search("zzzqqq", in: ix).isEmpty)
    }

    func testPartsAreSearchable() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("f9-search-parts-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("recipes"), withIntermediateDirectories: true)
        var g = try CanvasFixtures.docket()
        g.frames.append(GraphFrame(id: "group:g", kind: .pattern, members: ["matcher", "guard"]))
        let (linked, _) = try PartsLibrary(project: dir).save(frame: "group:g", of: g, as: "guard-check")
        try RecipeCodec().file(from: linked, preserving: nil).write(to: dir.appendingPathComponent("recipes/docket.yaml"))
        let ix = ProjectIndex.load(project: dir)
        XCTAssertEqual(ids(ProjectBlockSearch.search("part:guard-check", in: ix)), ["docket-change-to-action/matcher", "docket-change-to-action/guard"])
        let used = ProjectBlockSearch.search("where is guard-check used", in: ix)
        XCTAssertEqual(ids(used), ["docket-change-to-action/matcher", "docket-change-to-action/guard"])
        XCTAssertEqual(used[0].why, "part guard-check@v1")
    }
}

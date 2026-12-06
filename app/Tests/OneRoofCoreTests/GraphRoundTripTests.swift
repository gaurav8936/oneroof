import XCTest
@testable import OneRoofCore

/// LAB-2478 · V2 F0 · Graph core: every Acme 2015 recipe loads into a graph and saves back (design reference V2 § 19).
///
/// "Byte-identical apart from formatting", made precise:
/// 1. **Unchanged → same bytes.** load → graph → save with the original gives the original bytes.
/// 2. **The writer is faithful.** Re-emitting a file's tree, with no shortcut, gives the same bytes (the JSON writer
///    reproduces the exporter's `json.dumps(indent=2)`; the YAML writer keeps comments and untouched lines).
/// 3. **Without the original** (a new file) the JSON value equals the original's (only key order and number spelling,
///    e.g. `0.0` → `0`, may differ) and loads back into the same graph.
/// 4. **Same meaning for the runtime.** The recipe read from the graph equals the recipe read from the file.
/// 5. **An edit touches only its lines**; key order, comments and keys the canvas does not model stay as written.
final class GraphRoundTripTests: XCTestCase {
    static var recipesDir: URL { URL(fileURLWithPath: ReferenceManifestTests.reference).appendingPathComponent("recipes") }
    static var recipeFiles: [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: recipesDir, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "yaml" && !$0.lastPathComponent.contains(".layout.") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
    let codec = RecipeCodec()

    private var tmp: URL!
    override func setUp() {
        tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("graph-f0-" + UUID().uuidString.prefix(8))
        try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: tmp) }

    private func load(_ name: String) throws -> (Data, Graph) {
        let d = try Data(contentsOf: Self.recipesDir.appendingPathComponent(name))
        return (d, try codec.graph(from: d))
    }

    private func lines(_ d: Data) -> [String] { String(decoding: d, as: UTF8.self).components(separatedBy: "\n") }

    /// The lines of `b` that differ from `a`, position by position (both the same length).
    private func changedLines(_ a: Data, _ b: Data) -> [String] {
        let x = lines(a), y = lines(b)
        XCTAssertEqual(x.count, y.count, "same number of lines")
        return zip(x, y).filter { $0 != $1 }.map(\.1)
    }

    /// Every line of `small` appears in `big`, in order (a trailing comma, which JSON adds before a new item, aside).
    private func isSubsequence(_ small: [String], of big: [String]) -> Bool {
        func bare(_ s: String) -> String { s.hasSuffix(",") ? String(s.dropLast()) : s }
        var i = 0
        for l in big where i < small.count && bare(l) == bare(small[i]) { i += 1 }
        return i == small.count
    }

    // MARK: 1–4 · every Acme 2015 recipe

    func testEveryAcme2015RecipeLoadsIntoAGraph() throws {
        XCTAssertEqual(Self.recipeFiles.map(\.lastPathComponent), ["docket-change-to-action.yaml", "document-to-record.yaml", "obligation-lookup.yaml"])
        for f in Self.recipeFiles {
            let data = try Data(contentsOf: f)
            let tree = try JSONValue(data: data)
            let g = try codec.graph(from: data)
            let stages = tree["stages"]!.array.compactMap { $0["id"]?.string }
            XCTAssertEqual(g.blocks.filter { $0.typeRef?.part == .role }.map(\.id), stages, f.lastPathComponent)
            XCTAssertEqual(g.wires.filter { $0.source == .transition }.count, tree["transitions"]!.array.count, f.lastPathComponent)
            let gateWires = tree["gates"]!.array.reduce(0) { n, gt in n + gt.object.keys.filter { $0.hasPrefix("on_") || $0 == "next" }.count }
            XCTAssertEqual(g.wires.filter { $0.source == .gateAnswer || $0.source == .gateNext }.count, gateWires)
            XCTAssertEqual(g.blocks.filter { $0.kind == .gate }.map(\.id), ["review"])
            XCTAssertNotNil(g.block("finish"), "finish_line is the finish block")
            XCTAssertEqual(g.roles.count, tree["roles"]!.object.count)
            XCTAssertEqual(g.frame("budget")?.kind, .budget)
            XCTAssertEqual(g.frame("pattern")?.pattern, tree["pattern"]?.string)
            XCTAssertEqual(Set(g.wires.map(\.id)).count, g.wires.count, "wire ids are unique")
            XCTAssertEqual(Set(g.blocks.map(\.id)).count, g.blocks.count, "block ids are unique")
            for w in g.wires {
                XCTAssertNotNil(g.block(w.from.block), "\(w.id) starts at a block")
                XCTAssertNotNil(g.block(w.to.block), "\(w.id) ends at a block")
            }
        }

        let (_, g) = try load("docket-change-to-action.yaml")
        XCTAssertEqual(g.block("cutter")?.kind, .code)
        XCTAssertEqual(g.block("matcher")?.kind, .small)
        XCTAssertEqual(g.block("interpreter")?.kind, .lm, "a system recipe's model role is a language model, not a builder agent")
        XCTAssertEqual(g.block("matcher")?.sub, "matcher · ed-minilm-l6-3way")
        XCTAssertEqual(g.settings["use_case"], .string("regulatory_dockets"))
        XCTAssertEqual(g.settings["lead"], .string("router"))
        XCTAssertEqual(g.frame("budget")?.budget?.perCaseDollars, 0.05)
        XCTAssertEqual(g.frame("budget")?.budget?.minutes, 2)
        // Format v3 (F0a): real conditions on the step's result, typed ports, stable ids from the file.
        XCTAssertEqual(g.settings["format"], .number(3))
        let fwd = try XCTUnwrap(g.wire("cutter>shortlist"))
        XCTAssertEqual(fwd.when, .outputIn("result", ["ok"]))
        XCTAssertNil(fwd.properties["when"], "no condition key is left unmodelled")
        XCTAssertEqual(fwd.says, "cutter finished")
        XCTAssertEqual(fwd.from, PortRef("cutter", "provisions"), "the wire leaves from the data the next block takes, not from `result`")
        XCTAssertEqual(g.wire("guard>mapper")?.when, .outputIn("result", ["ok", "escalate"]))
        XCTAssertEqual(g.wire("matcher>review")?.when, .outputIn("result", ["escalate"]))
        XCTAssertNil(g.wire("checker>router"), "the lab always writes the warrant: the escalation is the router's choice of reviewer")
        XCTAssertEqual(g.wire("review.on_reject")?.to.block, "end")
        XCTAssertEqual(g.wire("review.on_approve")?.to.block, "tracker_task", "Trials T0j: approve writes the tracker task first")
        XCTAssertEqual(g.wire("tracker_task>finish")?.to.block, "finish")
        XCTAssertEqual(g.wire("review.on_escalate")?.to.block, "review", "escalate asks again, of the root reviewer")
        XCTAssertEqual(g.block("guard")?.ports.output("changes")?.values, EngineParts.changeLabels)
        XCTAssertEqual(g.block("guard")?.ports.output("changes")?.origin, .declared)
        XCTAssertEqual(g.wire("review.on_reject")?.when, .gateAnswer("reject"))
        XCTAssertNotNil(g.block("end"), "a wire goes to end, so the end block is drawn")
        XCTAssertFalse(g.wires.contains { $0.isSendBack }, "the docket recipe runs straight through")
        // Keys the canvas does not model are listed for the YAML-view banner (§ 13.3 rule 4), never dropped.
        for path in ["use_case", "roles.guard.can_only", "budget.per_case_usd"] {
            XCTAssertTrue(g.unmodelled.contains(path), path)
        }
        XCTAssertTrue(try load("document-to-record.yaml").1.unmodelled.contains("roles.strong_reader.per"))
    }

    func testEveryAcme2015RecipeSavesBackByteIdentical() throws {
        for f in Self.recipeFiles {
            let original = try Data(contentsOf: f)
            let g = try codec.graph(from: original)
            XCTAssertEqual(try codec.file(from: g, preserving: original), original, f.lastPathComponent)
        }
    }

    func testTheWriterReproducesEveryAcme2015FileByteForByte() throws {
        for f in Self.recipeFiles {
            let text = try String(contentsOf: f, encoding: .utf8)
            let doc = try DocFile.parse(text)
            XCTAssertEqual(doc.syntax, .json(indent: 2), "the reference writes JSON syntax with an indent of 2")
            XCTAssertEqual(doc.text, text, "\(f.lastPathComponent): the tree as read writes back the same")
            // Through the merge, with no "nothing changed" shortcut: the graph's tree laid over the file's.
            var merged = doc
            merged.root = DocTree.merge(doc.root, try RecipeCodec.tree(from: codec.graph(from: Data(text.utf8))))
            XCTAssertEqual(merged.text, text, "\(f.lastPathComponent): the graph's tree, merged, writes back the same")
        }
    }

    func testAFreshFileHasTheSameValueAndLoadsIntoTheSameGraph() throws {
        for f in Self.recipeFiles {
            let original = try Data(contentsOf: f)
            let g = try codec.graph(from: original)
            let fresh = try codec.file(from: g, preserving: nil)
            XCTAssertEqual(try JSONValue(data: fresh), try JSONValue(data: original), f.lastPathComponent)
            XCTAssertEqual(try codec.graph(from: fresh), g, "\(f.lastPathComponent): graph → file → graph is a fixed point")
            let yaml = try RecipeCodec(newFileSyntax: .yaml).file(from: g, preserving: nil)
            XCTAssertEqual(try codec.graph(from: yaml), g, "\(f.lastPathComponent): the same, written as YAML")
        }
    }

    func testTheRuntimeReadsTheSameRecipeFromTheGraph() throws {
        for f in Self.recipeFiles {
            let text = try String(contentsOf: f, encoding: .utf8)
            let g = try codec.graph(from: Data(text.utf8))
            XCTAssertEqual(try RecipeCodec.recipe(from: g), try RecipeV2.parse(text), f.lastPathComponent)
        }
    }

    func testTheGraphIsCodable() throws {
        let (_, g) = try load("docket-change-to-action.yaml")
        let back = try JSONDecoder().decode(Graph.self, from: JSONEncoder().encode(g))
        XCTAssertEqual(back, g)
    }

    // MARK: 5 · edits

    func testAnEditedSentenceChangesOneLine() throws {
        var (original, g) = try load("docket-change-to-action.yaml")
        let i = try XCTUnwrap(g.wires.firstIndex { $0.id == "router>review" })
        g.wires[i].says = "A drifted citation goes to GC-Regulatory first."
        let saved = try codec.file(from: g, preserving: original)
        XCTAssertEqual(changedLines(original, saved), ["      \"says\": \"A drifted citation goes to GC-Regulatory first.\""])
    }

    func testAnEditedConditionChangesOnlyItsWhen() throws {
        var (original, g) = try load("document-to-record.yaml")
        let i = try XCTUnwrap(g.wires.firstIndex { $0.id == "rules>strong_reader" })
        g.wires[i].when = .outputIn("failing", ["amount", "date"])
        let saved = try codec.file(from: g, preserving: original)
        let after = lines(saved), before = lines(original)
        XCTAssertEqual(after.count, before.count + 3, "`present: true` becomes a four-line `in` list")
        XCTAssertTrue(isSubsequence(before.filter { !$0.contains("\"present\": true") }, of: after))
        XCTAssertEqual(try codec.graph(from: saved).wire("rules>strong_reader")?.when, .outputIn("failing", ["amount", "date"]))
    }

    func testARemovedWireTakesOnlyItsLines() throws {
        var (original, g) = try load("docket-change-to-action.yaml")
        g.wires.removeAll { $0.id == "interpreter>router" }
        let saved = try codec.file(from: g, preserving: original)
        let after = lines(saved), before = lines(original)
        XCTAssertEqual(after.count, before.count - 10, "the transition's 10 lines (id, from, to, the when map, says)")
        XCTAssertTrue(isSubsequence(after, of: before), "every line left is an original line, in order")
        XCTAssertNil(try codec.graph(from: saved).wire("interpreter>router"))
    }

    func testAnAddedBlockKeepsEverythingElseAsWritten() throws {
        var (original, g) = try load("docket-change-to-action.yaml")
        g.blocks.insert(Block(id: "dedupe", kind: .code, typeRef: TypeRef(.role, "mapper", inputs: ["changes"], outputs: ["changes"]), label: "dedupe"),
                        at: 4)
        g.wires.append(GraphWire(id: "dedupe>mapper", from: PortRef("dedupe", "changes"), to: PortRef("mapper", "changes"), says: "deduplicated"))
        let saved = try codec.file(from: g, preserving: original)
        let text = String(decoding: saved, as: UTF8.self)
        for kept in ["\"use_case\": \"regulatory_dockets\"", "\"can_only\": \"escalate\"", "\"per_case_usd\": 0.05"] {
            XCTAssertTrue(text.contains(kept), kept)
        }
        XCTAssertEqual(text.components(separatedBy: "\"output\": \"result\"").count - 1, 11, "every condition kept (10, and the tracker write's own)")
        XCTAssertTrue(isSubsequence(lines(original), of: lines(saved)), "nothing written before is lost or reordered")
        let back = try codec.graph(from: saved)
        XCTAssertEqual(back.blocks.filter { $0.typeRef?.part == .role }.map(\.id),
                       ["cutter", "shortlist", "matcher", "guard", "dedupe", "mapper", "checker", "interpreter", "router"])
        XCTAssertEqual(back.wire("dedupe>mapper")?.says, "deduplicated")
        XCTAssertEqual(try RecipeV2.parse(text).stage("dedupe")?.role, "mapper", "the runtime reads the new stage")
    }

    func testRolesAndSettingsEditsLandInPlace() throws {
        var (original, g) = try load("obligation-lookup.yaml")
        let r = try XCTUnwrap(g.roles.firstIndex { $0.id == "lookup" })
        g.roles[r].model = "bm25"
        g.settings["name"] = .string("Obligation lookup")
        let saved = String(decoding: try codec.file(from: g, preserving: original), as: UTF8.self)
        XCTAssertTrue(saved.contains("\"agent\": \"register-lookup\",\n      \"model\": \"bm25\""), "a new key goes after the role's keys")
        XCTAssertTrue(saved.hasSuffix("\"rehearse\": \"emulator\",\n  \"name\": \"Obligation lookup\"\n}\n"), "a new setting goes last")
        XCTAssertEqual(try RecipeV2.parse(saved).role("lookup")?.model, "bm25")
    }

    // MARK: YAML syntax: comments and untouched lines

    func testYAMLSyntaxKeepsCommentsKeyOrderAndUntouchedLines() throws {
        let text = RecipeV2Tests.yaml + "\n"
        let original = Data(text.utf8)
        let doc = try DocFile.parse(text)
        XCTAssertEqual(doc.syntax, .yaml)
        XCTAssertEqual(doc.text, text, "the YAML writer gives back the file as read")

        var g = try codec.graph(from: original)
        XCTAssertEqual(try codec.file(from: g, preserving: original), original)
        XCTAssertEqual(try RecipeCodec.recipe(from: g), try RecipeV2.parse(text))

        let i = try XCTUnwrap(g.wires.firstIndex { $0.id == "triage>build" })
        g.wires[i].says = "Done-when is written down."
        let saved = try codec.file(from: g, preserving: original)
        XCTAssertEqual(changedLines(original, saved), ["    says: \"Done-when is written down.\""])
        let out = String(decoding: saved, as: UTF8.self)
        XCTAssertTrue(out.contains("version: 3                       # a run keeps the version it started with"))
        XCTAssertTrue(out.contains("- from: build              # not in the § 9.2 excerpt; without it nothing starts the check"))
    }

    func testYAMLEditKeepsTheCommentOfAChangedLine() throws {
        let text = RecipeV2Tests.yaml + "\n"
        var g = try codec.graph(from: Data(text.utf8))
        g.settings["version"] = .number(4)
        let saved = String(decoding: try codec.file(from: g, preserving: Data(text.utf8)), as: UTF8.self)
        XCTAssertTrue(saved.contains("version: 4  # a run keeps the version it started with"), saved)
        XCTAssertEqual(try RecipeV2.parse(saved).version, 4)
    }

    // MARK: Layout sidecar

    func testTheLayoutSidecarHoldsOnlyPositionsAndGhosts() throws {
        let src = Self.recipesDir.appendingPathComponent("obligation-lookup.yaml")
        let url = tmp.appendingPathComponent("obligation-lookup.yaml")
        try FileManager.default.copyItem(at: src, to: url)
        XCTAssertEqual(LayoutSidecar.url(for: url).lastPathComponent, "obligation-lookup.layout.json")

        var (g, layout) = try codec.load(url)
        XCTAssertEqual(layout, GraphLayout(), "no sidecar yet: an empty layout")
        XCTAssertEqual(layout.unplaced(in: g), g.blocks.map(\.id), "Tidy places every block")
        let ghost = Block(id: "ghost-reader", kind: .lm, typeRef: TypeRef(.role, "", inputs: ["question"]), label: "a reader?")
        g.ghosts = [ghost]
        layout.positions = ["lookup": GraphPoint(x: 40, y: 80), "gone": GraphPoint(x: 1, y: 1)]
        layout.frames = ["budget": GraphRect(x: 0, y: 0, width: 400, height: 120)]
        layout.zoom = 1.25
        layout.collapsed = ["budget"]
        try codec.save(g, layout: layout, to: url)

        XCTAssertEqual(try Data(contentsOf: url), try Data(contentsOf: src), "positions and ghosts never touch the recipe")
        let (g2, l2) = try codec.load(url)
        XCTAssertEqual(g2.ghosts, [ghost])
        XCTAssertEqual(l2.positions, ["lookup": GraphPoint(x: 40, y: 80)], "a block that is gone loses its position")
        XCTAssertEqual(l2.zoom, 1.25)
        XCTAssertEqual(l2.collapsed, ["budget"])
        XCTAssertEqual(l2.unplaced(in: g2), ["router", "review", "finish", "end", "ghost-reader"])
        let sidecar = try Data(contentsOf: LayoutSidecar.url(for: url))
        XCTAssertEqual(try LayoutSidecar.data(l2), sidecar, "the same layout writes the same bytes")

        // Deleting the sidecar loses nothing but positions (and the unconfirmed ghosts).
        try FileManager.default.removeItem(at: LayoutSidecar.url(for: url))
        let reloaded = try codec.load(url)
        XCTAssertEqual(reloaded.layout, GraphLayout())
        var g3 = reloaded.graph
        XCTAssertEqual(g3.ghosts, [])
        g3.ghosts = g2.ghosts
        XCTAssertEqual(g3, g2)
    }

    func testAnUnreadableOriginalIsNeverOverwritten() throws {
        let (_, g) = try load("obligation-lookup.yaml")
        XCTAssertThrowsError(try codec.file(from: g, preserving: Data("{ \"recipe\": ".utf8)))
        XCTAssertThrowsError(try codec.graph(from: Data("name: no stages\n".utf8)), "a file with no stages is not a v2 recipe")
    }
}

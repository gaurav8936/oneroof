import XCTest
@testable import OneRoofCore

/// LAB-2683 · V2 F3+ · The F3 leftovers, the pure half: request and write blocks have a file form (format 3, additive)
/// that round-trips byte for byte, types its ports, passes the validator and the schema (X9), runs through the
/// transition engine, and is checked by C5; retrieval settings; the palette's Patterns, Models and Data-and-ends;
/// LAB-2673 (builder recipes keep group part links); LAB-2687 (chips clear of blocks).
final class F3LeftoversTests: XCTestCase {
    static var reference: String { ReferenceManifestTests.reference }

    /// A system recipe that starts from a request, reads with a language model, proves the value, asks a person and
    /// writes the approved warrant to the compliance tracker.
    static let fixture = """
    {
      "recipe": "tracker-fixture",
      "format": 3,
      "name": "Fixture: request to tracker write",
      "version": 1,
      "kind": "system",
      "sources": [
        "intake"
      ],
      "requests": [
        {
          "id": "request",
          "from": "intake"
        }
      ],
      "roles": {
        "reader": {"by": "model", "model": "claude-haiku-4-5"},
        "verifier": {"by": "code"}
      },
      "stages": [
        {
          "id": "reader",
          "role": "reader",
          "inputs": [{"name": "request", "type": "request"}],
          "outputs": [{"name": "warrant", "type": "warrant"}]
        },
        {
          "id": "verifier",
          "role": "verifier",
          "inputs": [{"name": "warrant", "type": "warrant"}],
          "outputs": [{"name": "warrant", "type": "warrant"}]
        }
      ],
      "transitions": [
        {"id": "request>reader", "from": "request", "to": "reader"},
        {"id": "reader>verifier", "from": "reader", "to": "verifier"},
        {"id": "verifier>review", "from": "verifier", "to": "review"},
        {"id": "tracker_task>finish", "from": "tracker_task", "to": "finish"}
      ],
      "gates": [
        {
          "id": "review",
          "asks": "the owning reviewer",
          "answers": ["approve", "reject"],
          "on_approve": "tracker_task",
          "on_reject": "end"
        }
      ],
      "writes": [
        {
          "id": "tracker_task",
          "system": "compliance-tracker",
          "inputs": [{"name": "warrant", "type": "warrant"}],
          "fields": {"owner": "queue.owner", "title": "warrant.title"},
          "key": "{case.id}:tracker",
          "after": "review.approve"
        }
      ],
      "finish_line": {
        "check": "the tracker holds one task per approved case",
        "result": "record"
      },
      "budget": {"minutes": 2, "dollars": 0.05, "rounds": 1}
    }

    """

    func graph(_ text: String = fixture) throws -> Graph { try RecipeCodec().graph(from: Data(text.utf8)) }

    // MARK: File form (LAB-2683 item 1)

    func testARecipeWithARequestAndAWriteRoundTripsByteForByte() throws {
        let original = Data(Self.fixture.utf8)
        let g = try graph()
        XCTAssertEqual(try RecipeCodec().file(from: g, preserving: original), original, "an unchanged graph gives the same bytes")
        XCTAssertEqual(g.unmodelled, [], "the codec models every key of both blocks")

        // Written fresh (no original), then read and written again: the same bytes (canonical form is stable).
        let fresh = try RecipeCodec().file(from: g, preserving: nil)
        let again = try RecipeCodec().file(from: try RecipeCodec().graph(from: fresh), preserving: nil)
        XCTAssertEqual(String(decoding: again, as: UTF8.self), String(decoding: fresh, as: UTF8.self))
        let back = try RecipeCodec().graph(from: fresh)
        XCTAssertEqual(back.blocks.map(\.id), g.blocks.map(\.id))
        XCTAssertEqual(back.wires.map(\.id), g.wires.map(\.id))
        XCTAssertEqual(back.blocks.map(\.properties), g.blocks.map(\.properties))
        // The minimal entry stays minimal: default ports are not written.
        let text = String(decoding: fresh, as: UTF8.self)
        XCTAssertTrue(text.contains("\"requests\""), text)
        XCTAssertFalse(text.contains("\"outputs\": [\n            {\n              \"name\": \"result\""), "a write's default result is not written")
    }

    func testRequestAndWriteBlocksAreTypedAndShaped() throws {
        let g = try graph()
        let req = try XCTUnwrap(g.block("request")), write = try XCTUnwrap(g.block("tracker_task"))
        XCTAssertEqual(req.kind, .data, "a request keeps the data block's tab shape")
        XCTAssertEqual(req.typeRef?.part, .data)
        XCTAssertEqual(req.ports.outputs.map(\.type), [.request])
        XCTAssertEqual(req.sub, "from intake")
        XCTAssertEqual(write.kind, .write, "a write is the black write block")
        XCTAssertEqual(write.typeRef?.part, .write)
        XCTAssertEqual(write.ports.inputs.map(\.type), [.warrant])
        XCTAssertEqual(write.ports.outputs.first?.type, .result)
        XCTAssertEqual(write.ports.outputs.first?.values, ["ok"])
        XCTAssertEqual(write.sub, "compliance-tracker")
        XCTAssertEqual(g.blocks.first?.id, "request", "requests come first")
        XCTAssertEqual(g.wire("review.on_approve")?.to.block, "tracker_task", "a gate answer wires into the write")
        // Ports from the defaults when the entry names none.
        let minimal = try graph(Self.fixture.replacingOccurrences(of: "\"inputs\": [{\"name\": \"warrant\", \"type\": \"warrant\"}],\n      \"fields\"", with: "\"fields\""))
        XCTAssertEqual(minimal.block("tracker_task")?.ports.inputs.map(\.type), [.record])
        XCTAssertTrue(EndBlockPorts.isDefault(["record"], ["record": PortDecl(.record)], EndBlockPorts.writeInputs))
    }

    func testTheRecipeReaderAndValidatorKnowBothBlocks() throws {
        let r = try RecipeV2.parse(Self.fixture)
        XCTAssertEqual(r.requests, [RecipeRequestV2(id: "request", from: "intake")])
        let w = try XCTUnwrap(r.write("tracker_task"))
        XCTAssertEqual(w.system, "compliance-tracker")
        XCTAssertEqual(w.key, "{case.id}:tracker")
        XCTAssertEqual(w.after, "review.approve")
        XCTAssertEqual(w.afterGateAnswer?.gate, "review")
        XCTAssertEqual(w.fields, [RecipeWriteField("owner", "queue.owner"), RecipeWriteField("title", "warrant.title")])
        XCTAssertEqual(r.problems, [], "the fixture is a valid recipe")
        // The reader's own tree writes them back.
        let again = try RecipeV2.from(tree: r.tree)
        XCTAssertEqual(again.requests, r.requests)
        XCTAssertEqual(again.writes, r.writes)

        func problems(_ edit: (inout String) -> Void) throws -> [String] {
            var t = Self.fixture; edit(&t); return try RecipeV2.parse(t).problems
        }
        XCTAssertTrue(try problems { $0 = $0.replacingOccurrences(of: "\"key\": \"{case.id}:tracker\",", with: "\"key\": \"\",") }
            .contains("write tracker_task has no idempotency key (key), so a retry could write twice"))
        XCTAssertTrue(try problems { $0 = $0.replacingOccurrences(of: "\"system\": \"compliance-tracker\"", with: "\"system\": \" \"") }
            .contains("write tracker_task names no system (a stand-in or connector id)"))
        XCTAssertTrue(try problems { $0 = $0.replacingOccurrences(of: "\"after\": \"review.approve\"", with: "\"after\": \"review.maybe\"") }
            .contains("write tracker_task comes after review.maybe, but review has no answer maybe (approve, reject)"))
        XCTAssertTrue(try problems { $0 = $0.replacingOccurrences(of: "\"from\": \"intake\"\n", with: "\"from\": \"fax\"\n") }
            .contains { $0.hasPrefix("request request: work cannot come from fax") })
        XCTAssertTrue(try problems { $0 = $0.replacingOccurrences(of: "{\"id\": \"tracker_task>finish\", \"from\": \"tracker_task\", \"to\": \"finish\"}", with: "{\"id\": \"x\", \"from\": \"verifier\", \"to\": \"request\"}") }
            .contains("write tracker_task leads nowhere (add a transition from it to finish or end)"))
        // An older file without either key reads as before.
        XCTAssertEqual(try RecipeV2.parse(String(contentsOfFile: Self.reference + "/recipes/obligation-lookup.yaml", encoding: .utf8)).writes, [])
    }

    func testTheEngineHandsAWriteToTheOutboxAndGoesOn() throws {
        let r = try RecipeV2.parse(Self.fixture)
        var s = RecipeRunState()
        XCTAssertEqual(TransitionEngine.start(r, state: &s), .start(["reader"]), "the stage the request feeds starts")
        XCTAssertEqual(TransitionEngine.after(r, state: &s, finished: "reader"), .start(["verifier"]))
        XCTAssertEqual(TransitionEngine.after(r, state: &s, finished: "verifier"), .gate("review"))
        XCTAssertEqual(TransitionEngine.answer(r, state: &s, gate: "review", answer: "approve"), .finish)
        XCTAssertEqual(s.completed.last, "tracker_task", "the write ran once, after the approval")
        XCTAssertEqual(s.outputs["tracker_task.result"], "ok")
        var s2 = RecipeRunState()
        _ = TransitionEngine.start(r, state: &s2)
        _ = TransitionEngine.after(r, state: &s2, finished: "reader"); _ = TransitionEngine.after(r, state: &s2, finished: "verifier")
        guard case .end = TransitionEngine.answer(r, state: &s2, gate: "review", answer: "reject") else { return XCTFail("reject ends the case") }
        XCTAssertFalse(s2.completed.contains("tracker_task"), "a rejected case writes nothing")
    }

    func testTheSchemaDescribesBothBlocks() throws {
        let store = try XCTUnwrap(SchemaStore.shared)
        let recipe = try XCTUnwrap(store.entry("recipe"))
        XCTAssertEqual(recipe.validator.validate(try JSONValue(data: Data(Self.fixture.utf8))), [])
        var bad = try JSONValue(data: Data(Self.fixture.replacingOccurrences(of: "\"key\": \"{case.id}:tracker\",", with: "").utf8))
        XCTAssertTrue(recipe.validator.validate(bad).contains { $0.description.contains("key is required") }, "\(recipe.validator.validate(bad))")
        bad = try JSONValue(data: Data(Self.fixture.replacingOccurrences(of: "\"from\": \"intake\"\n", with: "\"from\": \"fax\"\n").utf8))
        XCTAssertFalse(recipe.validator.validate(bad).isEmpty, "an unknown source is refused")
        XCTAssertEqual(recipe.validator.unsupportedKeywords(), [])
        // The exporter's sources and the reader's stay one list.
        let exporter = try String(contentsOfFile: Self.reference + "/../../tools/export-reference.py", encoding: .utf8)
        for s in RecipeV2.requestSources { XCTAssertTrue(exporter.contains("\"\(s)\""), s) }
    }

    func testCrossPlaceChecksKnowRequestAndWriteBlocks() throws {
        let f = CrossPlaceFacts.Recipe(file: "recipes/tracker-fixture.yaml", id: "tracker-fixture", json: try JSONValue(data: Data(Self.fixture.utf8)))
        XCTAssertTrue(f.blockNames.isSuperset(of: ["request", "tracker_task", "reader", "review"]), "X8 sees a gate answer into a write as a path")
    }

    // MARK: C5 on write blocks

    func c5(_ g: Graph) -> [CanvasProblem] { C5LMValueReachesAWriteOnlyThroughAVerifier().run(g, CheckContext()) }

    func testC5FiresOnALanguageModelToWritePathWithoutAVerifier() throws {
        // As written: reader → verifier → review → write: clean.
        XCTAssertEqual(c5(try graph()), [])
        XCTAssertEqual(CanvasChecks.run(try graph(), CheckContext()).filter { $0.severity == .error }.map { "\($0.check) \($0.message)" }, [])
        // The reader wired straight to the write: C5 fires on that wire, with the insert-a-verifier fix.
        var g = try graph()
        g.wires.append(GraphWire(id: "reader>tracker_task", from: PortRef("reader", "warrant"), to: PortRef("tracker_task", "warrant")))
        let ps = c5(g)
        XCTAssertEqual(ps.count, 1)
        XCTAssertEqual(ps.first?.wires, ["reader>tracker_task"])
        XCTAssertEqual(ps.first?.message, "reader's value reaches tracker task without a verifier or a gate in between")
        let fix = try XCTUnwrap(ps.first?.fixes.first { $0.title.hasPrefix("Insert a verifier") })
        guard case .graph(let apply) = fix.action else { return XCTFail("a graph fix") }
        apply(&g)
        XCTAssertEqual(c5(g), [], "the fix clears it")
        // Through the canvas codec: a file with the bad wire is refused the same way.
        var text = Self.fixture.replacingOccurrences(of: "\"to\": \"verifier\"}", with: "\"to\": \"tracker_task\"}")
        text = text.replacingOccurrences(of: "{\"id\": \"verifier>review\", \"from\": \"verifier\", \"to\": \"review\"},", with: "")
        XCTAssertEqual(c5(try graph(text)).count, 1)
    }

    // MARK: The empty recipe and a filled write slot

    func testTheEmptyRecipeStartsFromARequestAndItsWriteSlotFillsAsAWriteBlock() throws {
        let g = RecipeTypes.empty(id: "untitled")
        XCTAssertEqual(g.blocks.first?.id, "request")
        XCTAssertEqual(g.blocks.first?.kind, .data)
        let slot = try XCTUnwrap(g.ghosts.first { $0.id == "write" })
        XCTAssertEqual(slot.kind, .write)
        let e = GraphEditor(graph: g, layout: TidyLayout().layout(g))
        let id = try e.fillSlot("write", as: .write)
        let b = try XCTUnwrap(e.graph.block(id))
        XCTAssertEqual(b.kind, .write, "a filled write slot is the black write block")
        XCTAssertEqual(b.typeRef?.part, .write)
        XCTAssertEqual(b.properties["system"]?.string, GraphEditor.defaultWriteSystem)
        XCTAssertNil(e.graph.role(id), "a write has no role")
        try e.fillSlot("reader", as: .lm, model: "claude-haiku-4-5")
        try e.fillSlot("field_check", as: .code)
        let file = String(decoding: try RecipeCodec().file(from: e.graph, preserving: nil), as: UTF8.self)
        let r = try RecipeV2.parse(file)
        XCTAssertEqual(r.writes.map(\.id), ["write"])
        XCTAssertEqual(r.requests.map(\.id), ["request"])
        XCTAssertEqual(r.problems, [], file)
        XCTAssertFalse(RecipeTypes.readiness(e.graph).contains("nothing writes the result"))
        // Filling it as code keeps F3's old way (a code step whose role writes to the outbox).
        let e2 = GraphEditor(graph: g, layout: TidyLayout().layout(g))
        let c = try e2.fillSlot("write", as: .code)
        XCTAssertEqual(e2.graph.block(c)?.typeRef?.part, .role)
    }

    func testEditingAWriteBlockIsOneUndoStepPerEdit() throws {
        let e = GraphEditor(graph: try graph())
        try e.setWriteSystem("tracker_task", "records")
        XCTAssertEqual(e.graph.block("tracker_task")?.sub, "records")
        try e.setWriteKey("tracker_task", "{case.id}")
        try e.setWriteAfter("tracker_task", nil)
        try e.setWriteField("tracker_task", "due", from: "warrant.due")
        try e.setWriteField("tracker_task", "owner", from: nil)
        XCTAssertEqual(e.undoDepth, 5)
        XCTAssertThrowsError(try e.setWriteKey("tracker_task", "  "))
        XCTAssertThrowsError(try e.setWriteSystem("reader", "x"), "only a write block")
        let r = try RecipeCodec.recipe(from: e.graph)
        XCTAssertEqual(r.write("tracker_task")?.fields, [RecipeWriteField("due", "warrant.due"), RecipeWriteField("title", "warrant.title")])
        XCTAssertNil(r.write("tracker_task")?.after)
        XCTAssertEqual(GraphEditor.impliedAfter("tracker_task", in: e.graph), "review.approve")
        XCTAssertTrue(GraphEditor.writeEvents(in: e.graph).contains("review.reject"))
        try e.setRequestFrom("request", "schedule")
        XCTAssertEqual(e.graph.block("request")?.sub, "from schedule")
        XCTAssertThrowsError(try e.setRequestFrom("request", "fax"))
        e.undo()
        XCTAssertEqual(e.graph.block("request")?.sub, "from intake")
    }

    func testAddingAWriteToACopyOfTheDocketChangesOnlyWhatWasAdded() throws {
        let url = URL(fileURLWithPath: Self.reference).appendingPathComponent("recipes/docket-change-to-action.yaml")
        let original = try Data(contentsOf: url)
        let e = GraphEditor(graph: try RecipeCodec().graph(from: original))
        let t = try XCTUnwrap(BlockTemplate.designerPalette().flatMap(\.items).first { $0.id == "write" })
        let w = try e.add(t, at: GraphPoint(x: 0, y: 600))
        try e.setAnswerTarget("review", answer: "approve", to: w)
        try e.connect(PortRef(w, "result"), PortRef("finish", "in"))
        let saved = String(decoding: try RecipeCodec().file(from: e.graph, preserving: original), as: UTF8.self)
        let before = String(decoding: original, as: UTF8.self)
        XCTAssertTrue(saved.contains("\"on_approve\": \"\(w)\""))
        XCTAssertTrue(saved.contains("\"writes\""))
        let r = try RecipeV2.parse(saved)
        XCTAssertEqual(r.write(w)?.system, GraphEditor.defaultWriteSystem)
        // Every original line but the approval's target is kept.
        let kept = before.split(separator: "\n").filter { !$0.contains("on_approve") }
        for l in kept { XCTAssertTrue(saved.contains(l), String(l)) }
        // The reference itself was never touched: the original saves to the same bytes.
        XCTAssertEqual(try RecipeCodec().file(from: try RecipeCodec().graph(from: original), preserving: original), original)
    }

    // MARK: Retrieval (LAB-2683 item 2)

    func testRetrievalSettingsOnTheShortlist() throws {
        let url = URL(fileURLWithPath: Self.reference).appendingPathComponent("recipes/docket-change-to-action.yaml")
        let original = try Data(contentsOf: url)
        let e = GraphEditor(graph: try RecipeCodec().graph(from: original))
        let sl = try XCTUnwrap(e.graph.block("shortlist"))
        XCTAssertTrue(RetrievalSettings.isRetrieval(sl, in: e.graph), "bm25-shortlist is a retrieval part")
        XCTAssertFalse(RetrievalSettings.isRetrieval(try XCTUnwrap(e.graph.block("guard")), in: e.graph))
        XCTAssertEqual(RetrievalSettings.of(sl), RetrievalSettings(), "absent = BM25, top 4 (the runtime's own k, LAB-2740)")
        XCTAssertEqual(RetrievalSettings.of(sl).line, "BM25 · top 4")
        XCTAssertThrowsError(try e.setRetrieval("shortlist", RetrievalSettings(method: .vector, k: 5)), "vector needs an index")
        XCTAssertThrowsError(try e.setRetrieval("shortlist", RetrievalSettings(k: 0)))
        try e.setRetrieval("shortlist", RetrievalSettings(method: .hybrid, k: 8, index: "provisions"))
        let g = try RecipeCodec().graph(from: try RecipeCodec().file(from: e.graph, preserving: original))
        XCTAssertEqual(RetrievalSettings.of(try XCTUnwrap(g.block("shortlist"))), RetrievalSettings(method: .hybrid, k: 8, index: "provisions"))
        XCTAssertFalse(g.unmodelled.contains { $0.contains("retrieval") }, "retrieval is a modelled stage key: \(g.unmodelled)")
        XCTAssertEqual(try RecipeCodec.recipe(from: g).problems.count, try RecipeV2.parse(String(decoding: original, as: UTF8.self)).problems.count)
    }

    // MARK: Palette (LAB-2683 item 3)

    func testTheDesignerPaletteHasAppendixAsSections() throws {
        let models = [ModelEntry(id: "claude-haiku-4-5", kind: "closed", versions: ["20251001"]), ModelEntry(id: "ed-minilm", kind: "classic"),
                      ModelEntry(id: "rules", kind: "code")]
        let p = BlockTemplate.designerPalette(models: models)
        XCTAssertEqual(p.map(\.section), ["Patterns", "Who plays a role", "Engine parts", "Models", "Data and ends"])
        XCTAssertEqual(p[0].items.compactMap(\.pattern), ["maker-checker", "escalation-ladder", "two-answers-judge", "fan-out-merge", "model-router"])   // LAB-3009
        XCTAssertEqual(p[3].items.map(\.label), ["claude-haiku-4-5", "ed-minilm"], "code is not a model block")
        XCTAssertEqual(p[3].items.map(\.kind), [.lm, .small])
        XCTAssertEqual(p[3].items.first?.sub, "language model · pinned 20251001")
        XCTAssertEqual(p[4].items.map(\.id), ["request", "schedule", "register", "index", "write", "finish"], "LAB-2740: data stores too")
        XCTAssertFalse(p[1].items.contains { [.data, .write, .finish].contains($0.kind) }, "data and ends have their own section")
        // A Models block brings its role, so the recipe stays valid.
        let e = GraphEditor(graph: try graph())
        let id = try e.add(p[3].items[0], at: GraphPoint(x: 0, y: 0))
        XCTAssertEqual(e.graph.role(id)?.model, "claude-haiku-4-5")
        // Request and write templates start in their minimal file form.
        let w = try XCTUnwrap(p[4].items.first { $0.id == "write" }).block(id: "w")
        XCTAssertEqual(w.properties["key"]?.string, "{case.id}:w")
        XCTAssertEqual(w.ports.outputs.first?.values, ["ok"])
        XCTAssertEqual(p[4].items[1].block(id: "s").properties["from"]?.string, "schedule")
    }

    func testDroppingAPatternAddsItsBlocksInAPatternFrameAsOneStep() throws {
        let e = GraphEditor(graph: try graph())
        let before = e.graph
        let f = try e.addPattern("maker-checker", at: GraphPoint(x: 0, y: 400))
        XCTAssertEqual(e.undoDepth, 1)
        XCTAssertEqual(e.graph.frame(f)?.kind, .pattern)
        XCTAssertEqual(e.graph.frame(f)?.members, ["maker", "checker"])
        XCTAssertEqual(e.graph.role("checker")?.properties["independent_of"]?.string, "maker")
        XCTAssertTrue(e.graph.wire("checker>maker")?.isSendBack ?? false)
        // A second drop gets fresh ids.
        let f2 = try e.addPattern("maker-checker", at: GraphPoint(x: 0, y: 600))
        XCTAssertEqual(e.graph.frame(f2)?.members, ["maker_2", "checker_2"])
        XCTAssertEqual(e.graph.role("checker_2")?.properties["independent_of"]?.string, "maker_2")
        // It saves as a group and reads back.
        let back = try RecipeCodec().graph(from: try RecipeCodec().file(from: e.graph, preserving: nil))
        XCTAssertEqual(back.frame(f)?.members, ["maker", "checker"])
        for id in PalettePatterns.all.map(\.id) { XCTAssertNoThrow(try e.addPattern(id, at: GraphPoint(x: 0, y: 900)), id) }
        for _ in 0..<(2 + PalettePatterns.all.count) { e.undo() }   // LAB-3009: one undo per pattern dropped
        XCTAssertEqual(e.graph, before)
    }

    // MARK: LAB-2673

    func testBuilderRecipesKeepGroupPartLinksOnSave() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("lab2673-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        var r = RecipesV2.buildAndCheck
        r.id = "my-build"; r.builtIn = false
        r.groups = [RecipeGroupV2(id: "make", stages: ["build", "check"], role: "maker",
                                  extra: [Parts.linkKey: .string("maker-checker@v2"), Parts.prefixKey: .string("mc_")])]
        let url = try RecipesV2.save(r, in: dir)
        let back = try RecipeV2.parse(String(contentsOf: url, encoding: .utf8))
        XCTAssertEqual(back.groups.first?.extra[Parts.linkKey]?.string, "maker-checker@v2", "the part link survives the save")
        XCTAssertEqual(back.groups.first?.extra[Parts.prefixKey]?.string, "mc_")
        let again = try RecipesV2.save(back, in: dir)
        XCTAssertEqual(try Data(contentsOf: again), try Data(contentsOf: url), "a second save writes the same bytes")
        XCTAssertEqual(RecipesV2.fileURL(for: "my-build", in: dir)?.lastPathComponent, "my-build.json")
        XCTAssertNil(RecipesV2.fileURL(for: "build-and-check", in: dir), "a built-in has no file")
    }

    // MARK: LAB-2687

    func testAChipOnAShortWireSitsClearOfTheBlocks() throws {
        var g = Graph()
        g.blocks = [Block(id: "a", kind: .code, typeRef: TypeRef(.role, "a", outputs: ["x"]), label: "a"),
                    Block(id: "b", kind: .code, typeRef: TypeRef(.role, "b", inputs: ["x"]), label: "b")]
        g.wires = [GraphWire(id: "a>b", from: PortRef("a", "x"), to: PortRef("b", "x"), when: .outputIn("result", ["ok", "escalate"]))]
        let w = CanvasMetrics.blockWidth(.code)
        let l = GraphLayout(positions: ["a": GraphPoint(x: 0, y: 0), "b": GraphPoint(x: w + 40, y: 0)])
        let s = CanvasScene.build(g, l)
        let text = "result ∈ ok · escalate → escalate"
        let p = try XCTUnwrap(s.chipPoint("a>b", text: text))
        let (cw, ch) = CanvasScene.chipSize(text)
        let chip = CanvasRect(x: p.x - cw / 2, y: p.y - ch / 2, width: cw, height: ch)
        for b in s.blocks { XCTAssertFalse(b.rect.intersects(chip), "the chip clears \(b.block.id)") }
        // A long wire keeps its chip in the middle.
        let far = CanvasScene.build(g, GraphLayout(positions: ["a": GraphPoint(x: 0, y: 0), "b": GraphPoint(x: 900, y: 0)]))
        XCTAssertEqual(far.chipPoint("a>b", text: "ok"), far.curves["a>b"]?.midpoint)
    }
}

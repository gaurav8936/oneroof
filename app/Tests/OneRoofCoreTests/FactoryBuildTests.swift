import XCTest
@testable import OneRoofCore

/// LAB-2521 · LAB-2607 – LAB-2612 · LAB-2670 · V2 F3 · Factory Build, the pure half: the eight recipe types and the
/// empty recipe save clean files; the wire inspector's edits and C9's "otherwise"; badges, the async lane and the review
/// queue round-trip to the file; frame membership, ghosts and the SLA wire in the codec; editing the Acme docket keeps
/// every untouched byte; D61's fold and collapsed frames; the Library's cards, shared parts and uses; a block's evidence.
final class FactoryBuildTests: XCTestCase {
    static var reference: String { ReferenceManifestTests.reference }
    lazy var ctx = CheckContext.load(project: Self.reference)

    func tempProject() throws -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("f3-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: u.appendingPathComponent("recipes"), withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: u) }
        return u
    }

    /// Lines that differ between two texts (as a multiset difference, both ways).
    func changedLines(_ a: String, _ b: String) -> (removed: [String], added: [String]) {
        var count: [String: Int] = [:]
        for l in a.split(separator: "\n", omittingEmptySubsequences: false) { count[String(l), default: 0] += 1 }
        var added: [String] = []
        for l in b.split(separator: "\n", omittingEmptySubsequences: false) {
            let s = String(l)
            if let n = count[s], n > 0 { count[s] = n - 1 } else { added.append(s) }
        }
        let removed = count.flatMap { k, n in Array(repeating: k, count: n) }
        return (removed, added)
    }

    func errors(_ g: Graph, place: CheckContext.Place = .factory) -> [String] {
        var c = ctx; c.place = place
        return CanvasChecks.run(g, c).filter { $0.severity == .error }.map { "\($0.check) \($0.message)" }
    }

    // MARK: Recipe types (LAB-2610)

    func testEightTypesInTwoCrews() {
        XCTAssertEqual(RecipeTypes.all.count, 10, "eight F3 types, Trials T7j's fix-until-trials-pass and LAB-3004's playbook-to-html")
        XCTAssertEqual(RecipeTypes.all.filter { $0.crew == .system }.count, 5)
        XCTAssertEqual(Set(RecipeTypes.all.map(\.id)).count, 10)
    }

    func testANewRecipeFromEachTypeIsDesignedCheckedAndSavedWithACleanDiff() throws {
        let project = try tempProject()
        for type in RecipeTypes.all {
            let id = "new-\(type.id)"
            let g = try RecipeTypes.graph(type, id: id)
            // Checked: no error under the reference project's registry, team and agents, nor with no project at all.
            XCTAssertEqual(errors(g), [], type.id)
            XCTAssertEqual(CanvasChecks.run(g, CheckContext()).filter { $0.severity == .error }.map(\.message), [], "\(type.id) (no project)")
            XCTAssertNoThrow(try RecipeV2.parse(String(decoding: try RecipeTypes.file(type, id: id), as: UTF8.self)), type.id)

            // Saved through the editor's path: recipe file + layout sidecar.
            let url = project.appendingPathComponent("recipes/\(id).yaml")
            let editor = GraphEditor(graph: g, layout: TidyLayout(.d61(for: g)).layout(g))
            let first = try RecipeCodec().file(from: editor.graph, preserving: nil)
            try first.write(to: url)
            try CanvasSidecars.writeLayout(editor.graph, editor.layout, definition: url)

            // Designed: one edit (a retry badge on the first step), saved over the file.
            let firstStage = try XCTUnwrap(editor.graph.blocks.first { $0.typeRef?.part == .role })
            try editor.setRetries(firstStage.id, 2)
            let second = try RecipeCodec().file(from: editor.graph, preserving: first)
            let d = changedLines(String(decoding: first, as: UTF8.self), String(decoding: second, as: UTF8.self))
            XCTAssertTrue(d.added.contains { $0.contains("\"retries\": 2") }, "\(type.id): \(d)")
            XCTAssertLessThanOrEqual(d.added.count, 2, "\(type.id): only the new key (and a comma) change: \(d)")
            XCTAssertLessThanOrEqual(d.removed.count, 1, "\(type.id): \(d)")
            try second.write(to: url)

            // Reopened, it is the same recipe and saves the same bytes again.
            let (back, _) = try RecipeCodec().load(url)
            XCTAssertEqual(back.blocks.map(\.id), editor.graph.blocks.map(\.id), type.id)
            XCTAssertEqual(back.wires.map(\.id).sorted(), editor.graph.wires.map(\.id).sorted(), type.id)
            XCTAssertEqual(try RecipeCodec().file(from: back, preserving: second), second, type.id)
            XCTAssertEqual(errors(back), [], "\(type.id) after save")
            let layout = try String(contentsOf: LayoutSidecar.url(for: url), encoding: .utf8)
            XCTAssertFalse(layout.contains("\"zoom\""), "D67: zoom is per person, never in layout.json")
        }
    }

    func testCostMixPerType() throws {
        func mix(_ id: String) throws -> CostMix { CostMix.of(try RecipeTypes.graph(RecipeTypes.named(id)!, id: "x")) }
        XCTAssertEqual(try mix("rule-change-to-action"), CostMix(code: 6, small: 1, lm: 1, person: 1))
        XCTAssertEqual(try mix("lookup-no-model").lm, 0, "a lookup needs no model at all")
        XCTAssertEqual(try mix("lookup-no-model").small, 0)
        XCTAssertEqual(try mix("maker-checker"), CostMix(lm: 2))
        XCTAssertEqual(try mix("fan-out-merge"), CostMix(lm: 5))
        XCTAssertEqual(try mix("two-answers-judge"), CostMix(code: 1, lm: 3, person: 1))
        XCTAssertEqual(try mix("rule-change-to-action").line, "6 code · 1 small · 1 language model · 1 person")
    }

    // MARK: The empty recipe (LAB-2610)

    func testTheEmptyRecipeHasThreeProblemsSavesNoGhostsAndFillsToACleanRecipe() throws {
        let project = try tempProject()
        var g = RecipeTypes.empty(id: "untitled-recipe")
        XCTAssertEqual(RecipeTypes.readiness(g), ["3 open slots", "no stages yet", "nothing writes the result", "no block checks a model's output"])
        XCTAssertEqual(errors(g), [], "open slots are allowed while you design")
        let url = project.appendingPathComponent("recipes/untitled-recipe.yaml")
        let editor = GraphEditor(graph: g, layout: TidyLayout(.d61(for: g)).layout(g))
        let file = try RecipeCodec().file(from: editor.graph, preserving: nil)
        let text = String(decoding: file, as: UTF8.self)
        XCTAssertFalse(text.contains("reader") || text.contains("field_check"), "ghosts and their wires stay out of the recipe file:\n\(text)")
        try file.write(to: url)
        try CanvasSidecars.writeLayout(editor.graph, editor.layout, definition: url)
        let side = try String(contentsOf: LayoutSidecar.url(for: url), encoding: .utf8)
        XCTAssertTrue(side.contains("ghost_wires"), side)

        // Reopened: the ghosts and their wires come back from the sidecar.
        g = try RecipeCodec().load(url).graph
        g = CanvasSidecars.merging(ghostWires: CanvasSidecars.readGhostWires(definition: url), into: g)
        XCTAssertEqual(g.ghosts.map(\.id), ["reader", "field_check", "write"])
        XCTAssertNotNil(g.wire("reader>field_check"))

        // Filled: a language model reads, code checks, code writes.
        let e = GraphEditor(graph: g, layout: TidyLayout(.d61(for: g)).layout(g))
        try e.fillSlot("reader", as: .lm, model: "claude-haiku-4-5")
        try e.fillSlot("field_check", as: .code)
        try e.fillSlot("write", as: .code)
        XCTAssertEqual(RecipeTypes.readiness(e.graph), [])
        XCTAssertEqual(errors(e.graph, place: .rehearse), [])
        let saved = try RecipeCodec().file(from: e.graph, preserving: file)
        let r = try RecipeV2.parse(String(decoding: saved, as: UTF8.self))
        XCTAssertEqual(r.stages.map(\.id), ["reader", "field_check", "write"])
        XCTAssertEqual(r.problems, [])
        // LAB-2683: the empty recipe starts from a request block, so its wire into the reader is written too.
        XCTAssertEqual(r.transitions.map(\.id), ["request>reader", "reader>field_check", "field_check>write", "write>finish"])
        XCTAssertEqual(r.requests.map(\.id), ["request"])
    }

    // MARK: Wire inspector and C9 (LAB-2609)

    func testC9RefusesAMissingOtherwiseAndTheOtherwiseFixesIt() throws {
        let e = GraphEditor(graph: try CanvasFixtures.docket())
        XCTAssertFalse(errors(e.graph).contains { $0.hasPrefix("C9") })
        // Move it when kind ∈ material · inserted · deleted: moved and reworded have no path.
        try e.setCondition("guard>mapper", .outputIn("changes", ["material", "inserted", "deleted"]))
        let c9 = errors(e.graph).filter { $0.hasPrefix("C9") }
        XCTAssertEqual(c9.count, 1, "\(c9)")
        XCTAssertTrue(c9[0].contains("moved or reworded"), c9[0])
        // Otherwise: recorded, not sent on.
        let w = try e.addOtherwise(from: "guard", output: "changes", values: ["moved", "reworded"])
        XCTAssertEqual(e.graph.wire(w)?.to.block, "end")
        XCTAssertEqual(e.graph.wire(w)?.says, "recorded, not sent on")
        XCTAssertFalse(errors(e.graph).contains { $0.hasPrefix("C9") })
        // The says sentence is one undo step and never a condition.
        try e.setSays("guard>mapper", "Changes that matter go on to the register.")
        XCTAssertEqual(e.graph.wire("guard>mapper")?.says, "Changes that matter go on to the register.")
        e.undo()
        XCTAssertNotEqual(e.graph.wire("guard>mapper")?.says, "Changes that matter go on to the register.")
        // The live YAML of the wire, as the inspector shows it.
        let file = String(decoding: try RecipeCodec().file(from: e.graph, preserving: nil), as: UTF8.self)
        XCTAssertTrue(file.contains("\"not_in\"") || file.contains("\"in\": ["), file.prefix(200).description)
    }

    func testTheResultOutputNeedsEveryValueToo() throws {
        let e = GraphEditor(graph: try CanvasFixtures.docket())
        try e.setCondition("guard>mapper", .outputIn("result", ["ok"]))
        XCTAssertTrue(errors(e.graph).contains { $0.hasPrefix("C9") && $0.contains("escalate") })
        try e.setCondition("guard>mapper", nil)
        XCTAssertFalse(errors(e.graph).contains { $0.hasPrefix("C9") }, "an unconditional wire takes every value")
    }

    // MARK: Editing the Acme docket keeps untouched bytes (LAB-2670)

    func testEditingTheAcmeDocketChangesOnlyWhatWasEdited() throws {
        let url = GraphRoundTripTests.recipesDir.appendingPathComponent("docket-change-to-action.yaml")
        let original = try Data(contentsOf: url)
        let codec = RecipeCodec()
        let e = GraphEditor(graph: try codec.graph(from: original))
        e.tidy()
        e.nudge(["matcher"], dx: 8, dy: 0)
        XCTAssertEqual(try codec.file(from: e.graph, preserving: original), original, "a move is layout only: the recipe file is untouched")
        try e.setSays("guard>mapper", "Changes that matter go on to the register.")
        let after = try codec.file(from: e.graph, preserving: original)
        let d = changedLines(String(decoding: original, as: UTF8.self), String(decoding: after, as: UTF8.self))
        XCTAssertEqual(d.added.count, 1, "\(d)")
        XCTAssertEqual(d.removed.count, 1, "\(d)")
        XCTAssertTrue(d.added[0].contains("Changes that matter go on to the register."))
        // A retry badge on the matcher adds its key and nothing else.
        try e.setRetries("matcher", 2)
        let more = try codec.file(from: e.graph, preserving: after)
        let d2 = changedLines(String(decoding: after, as: UTF8.self), String(decoding: more, as: UTF8.self))
        XCTAssertTrue(d2.added.contains { $0.contains("\"retries\": 2") }, "\(d2)")
        XCTAssertLessThanOrEqual(d2.added.count, 2, "\(d2)")
    }

    // MARK: Frame membership, ghosts and the SLA wire in the codec (LAB-2670, LAB-2612)

    func testWholeRecipeFramesKeepTheirMembershipInTheFile() throws {
        let codec = RecipeCodec()
        let url = GraphRoundTripTests.recipesDir.appendingPathComponent("docket-change-to-action.yaml")
        let original = try Data(contentsOf: url)
        var g = try codec.graph(from: original)
        XCTAssertEqual(try codec.file(from: g, preserving: original), original, "every stage in the frame: no list is written")
        let bi = try XCTUnwrap(g.frames.firstIndex { $0.id == "budget" })
        g.frames[bi].members.removeAll { $0 == "router" }
        let pi = try XCTUnwrap(g.frames.firstIndex { $0.id == "pattern" })
        g.frames[pi].members = ["cutter", "shortlist", "matcher"]
        let saved = try codec.file(from: g, preserving: original)
        let back = try codec.graph(from: saved)
        XCTAssertEqual(back.frame("budget")?.members, g.frames[bi].members)
        XCTAssertEqual(back.frame("pattern")?.members, ["cutter", "shortlist", "matcher"])
        XCTAssertEqual(back.frame("budget")?.budget?.values["stages"], nil, "the list is membership, not a budget value")
        XCTAssertNoThrow(try RecipeV2.parse(String(decoding: saved, as: UTF8.self)))
        XCTAssertEqual(try codec.file(from: back, preserving: saved), saved)
        XCTAssertFalse(back.unmodelled.contains("pattern_stages"))
        XCTAssertFalse(back.unmodelled.contains("budget.stages"))
    }

    func testReviewQueueSlotsEveryAnswerHasAWireAndTheTimeoutWireIsDrawn() throws {
        let codec = RecipeCodec()
        let original = try Data(contentsOf: GraphRoundTripTests.recipesDir.appendingPathComponent("docket-change-to-action.yaml"))
        let e = GraphEditor(graph: try codec.graph(from: original))
        XCTAssertNil(e.graph.wires.first { $0.source == .gateTimeout }, "remind draws no wire")
        try e.setGateWho("review", "obligation-owner")
        try e.setGateShows("review", ["warrant", "citations"])
        try e.setGateAnswers("review", ["approve", "correct", "reject", "escalate", "defer"])
        XCTAssertEqual(e.graph.wire("review.on_defer")?.to.block, "end", "a new answer is wired at once")
        try e.setAnswerTarget("review", answer: "defer", to: "router")
        XCTAssertEqual(e.graph.wire("review.on_defer")?.to.block, "router")
        try e.setSLA("review", after: "24h", then: "end")
        let tw = try XCTUnwrap(e.graph.wire("review.timeout"))
        XCTAssertEqual(tw.source, .gateTimeout)
        XCTAssertEqual(tw.to.block, "end")
        XCTAssertFalse(errors(e.graph).contains { $0.hasPrefix("C9") || $0.hasPrefix("C8") || $0.hasPrefix("R0") }, "\(errors(e.graph))")

        let saved = try codec.file(from: e.graph, preserving: original)
        let r = try RecipeV2.parse(String(decoding: saved, as: UTF8.self))
        let gate = try XCTUnwrap(r.gate("review"))
        XCTAssertEqual(gate.answers, ["approve", "correct", "reject", "escalate", "defer"])
        XCTAssertEqual(gate.on["defer"], "router")
        XCTAssertEqual(gate.timeoutAfter, "24h")
        XCTAssertEqual(gate.timeoutThen, "end")
        XCTAssertEqual(gate.shows, ["warrant", "citations"])
        let back = try codec.graph(from: saved)
        XCTAssertEqual(back.wire("review.timeout")?.to.block, "end", "the SLA wire reads back")
        XCTAssertEqual(back.block("review")?.properties["who"]?.string, "obligation-owner")
        XCTAssertEqual(try codec.file(from: back, preserving: saved), saved)

        // Back to remind: the wire goes, the file says remind.
        try e.setSLA("review", after: "72h", then: "remind")
        XCTAssertNil(e.graph.wire("review.timeout"))
        let reminded = try RecipeV2.parse(String(decoding: try codec.file(from: e.graph, preserving: saved), as: UTF8.self))
        XCTAssertEqual(reminded.gate("review")?.timeoutThen, "remind")
    }

    // MARK: Badges and the async lane (LAB-2611)

    func testRetriesTimeoutAndTheAsyncLaneRoundTripToTheFile() throws {
        let codec = RecipeCodec()
        let original = try Data(contentsOf: GraphRoundTripTests.recipesDir.appendingPathComponent("document-to-record.yaml"))
        let e = GraphEditor(graph: try codec.graph(from: original))
        try e.setRetries("fast_reader", 2)
        try e.setTimeout("fast_reader", "30s")
        XCTAssertThrowsError(try e.setTimeout("fast_reader", "soon"))
        let lane = try e.makeAsyncLane(["fast_reader", "prover"], chunk: 8, overlap: 1, unit: "pages")
        XCTAssertEqual(e.graph.frame(lane)?.kind, .lane)
        try e.setChunk(lane, chunk: 12, overlap: 2)
        XCTAssertThrowsError(try e.setChunk(lane, chunk: 2, overlap: 2), "the overlap is smaller than the chunk")

        let saved = try codec.file(from: e.graph, preserving: original)
        let back = try codec.graph(from: saved)
        XCTAssertEqual(back.block("fast_reader")?.properties["retries"], .number(2))
        XCTAssertEqual(back.block("fast_reader")?.properties["timeout"], .string("30s"))
        let f = try XCTUnwrap(back.frame(lane))
        XCTAssertEqual(f.kind, .lane)
        XCTAssertEqual(f.members, ["fast_reader", "prover"])
        XCTAssertEqual(f.properties["async"]?["chunk"], .number(12))
        XCTAssertEqual(f.properties["async"]?["overlap"], .number(2))
        XCTAssertEqual(f.properties["async"]?["unit"], .string("pages"))
        XCTAssertFalse(back.unmodelled.contains { $0.contains("retries") || $0.contains("timeout") || $0.contains("async") }, "\(back.unmodelled)")
        XCTAssertEqual(try codec.file(from: back, preserving: saved), saved)
        XCTAssertNoThrow(try RecipeV2.parse(String(decoding: saved, as: UTF8.self)))
        // The lane is in the recipe file, so the layout sidecar does not hold it as a canvas-only frame.
        XCTAssertNil(CommittedLayout(back, GraphLayout()).canvasFrames)
    }

    // MARK: D61 (LAB-2670)

    func testD61FoldsIntoTwoRowsAndCollapsesGroupsIntoOneBlock() throws {
        let docket = try CanvasFixtures.docket()
        let layers = D61.layers(docket)
        XCTAssertGreaterThan(layers, 5)
        XCTAssertEqual(TidyLayout.Options.d61(for: docket).foldAt, Int((Double(layers) / 2).rounded(.up)))
        let laid = TidyLayout(.d61(for: docket)).layout(docket)
        let rows = Set(docket.blocks.filter { $0.typeRef?.part == .role }.compactMap { laid.positions[$0.id]?.y })
        XCTAssertLessThanOrEqual(rows.count, 3, "the stages read as two rows (a side branch may sit below)")

        let fan = try RecipeTypes.graph(RecipeTypes.named("fan-out-merge")!, id: "fan")
        let l = TidyLayout(.d61(for: fan)).layout(fan)
        let (shown, sl) = FrameCollapse.display(fan, l, collapsed: ["group:lanes"])
        let proxy = FrameCollapse.proxyId("group:lanes")
        XCTAssertNotNil(shown.block(proxy))
        XCTAssertNil(shown.block("worker_1"))
        XCTAssertNotNil(sl.positions[proxy])
        XCTAssertTrue(shown.wires.contains { $0.from.block == "split" && $0.to.block == proxy })
        XCTAssertTrue(shown.wires.contains { $0.from.block == proxy && $0.to.block == "merge" })
        XCTAssertEqual(FrameCollapse.frame(ofProxy: proxy), "group:lanes")
        XCTAssertEqual(fan.blocks.count, try RecipeTypes.graph(RecipeTypes.named("fan-out-merge")!, id: "fan").blocks.count, "the graph never changes")
        XCTAssertEqual(FrameCollapse.display(fan, l, collapsed: ["budget"]).0, fan, "the whole recipe's budget does not collapse")
        XCTAssertEqual(D61.defaultCollapsed(fan), [], "a short recipe opens with nothing collapsed")
    }

    // MARK: Library (LAB-2607)

    func testTheLibraryReadsTheProjectsRecipesWithUsesAndSharedParts() throws {
        let cards = FactoryLibrary.systemCards(project: Self.reference, context: ctx)
        XCTAssertEqual(cards.map(\.id), ["docket-change-to-action", "document-to-record", "obligation-lookup"])
        XCTAssertTrue(cards.allSatisfy { $0.status == .live }, "\(cards.map { ($0.id, $0.status) })")
        XCTAssertTrue(cards.allSatisfy { $0.layout.unplaced(in: $0.graph).isEmpty }, "every card's graph is placed")
        let docket = try XCTUnwrap(cards.first)
        XCTAssertTrue(docket.usedBy.contains { $0.hasPrefix("regulatory_dockets") }, "\(docket.usedBy)")
        XCTAssertEqual(docket.costMix.small, 1)
        let lookup = try XCTUnwrap(cards.last)
        XCTAssertTrue(lookup.line.hasPrefix("no model at all"), lookup.line)
        let shared = EnginePartSharing().parts(cards)
        let router = try XCTUnwrap(shared.first { $0.id == "reviewer-router" })
        XCTAssertEqual(router.recipes, ["docket-change-to-action", "obligation-lookup"])
        XCTAssertFalse(FactoryLibrary.patternCounts(cards).isEmpty)
        XCTAssertEqual(FactoryLibrary.freshId("docket-change-to-action", project: Self.reference), "docket-change-to-action-2")
    }

    func testTheSharedPartsStripReadsTheProjectsPartsLibrary() throws {
        let project = try tempProject()
        let fan = try RecipeTypes.graph(RecipeTypes.named("fan-out-merge")!, id: "fan-a")
        let (linked, ref) = try PartsLibrary(project: project).save(frame: "group:lanes", of: fan, as: "lanes")
        XCTAssertEqual(ref.description, "lanes@v1")
        var cards: [LibraryCard] = []
        for id in ["fan-a", "fan-b"] {
            var g = linked
            g.settings["recipe"] = .string(id)
            try RecipeCodec().file(from: g, preserving: nil).write(to: project.appendingPathComponent("recipes/\(id).yaml"))
            cards.append(FactoryLibrary.card(try RecipeCodec().load(project.appendingPathComponent("recipes/\(id).yaml")).graph))
        }
        let parts = ProjectPartsSharing(project: project).parts(cards)
        XCTAssertEqual(parts, [SharedPart(id: "part:lanes", label: "lanes@v1", recipes: ["fan-a", "fan-b"], isPart: true)])
        let both = CombinedSharing([ProjectPartsSharing(project: project), EnginePartSharing()]).parts(cards)
        XCTAssertEqual(both.filter(\.isPart).count, 1)
        XCTAssertTrue(both.filter { !$0.isPart }.isEmpty, "builder agents are runners, not engine parts")
        XCTAssertEqual(ProjectPartsSharing(project: URL(fileURLWithPath: Self.reference)).parts([]), [], "Acme has no saved parts")
    }

    func testTheMatchersEvidenceComesFromTheProjectFiles() throws {
        let g = try CanvasFixtures.docket()
        let m = try XCTUnwrap(g.block("matcher"))
        let ev = BlockEvidence.of(m, in: g, project: Self.reference, registry: ctx.registry)
        XCTAssertTrue(ev.playsIt.hasPrefix("ed-minilm-l6-3way"), ev.playsIt)
        XCTAssertEqual(ev.serving, "onnx-cpu")
        XCTAssertTrue(ev.evidence.contains { $0.contains("F1 0.857") }, "\(ev.evidence)")
        XCTAssertTrue(ev.evidence.contains { $0.contains("F1 0.885") }, "\(ev.evidence)")
        XCTAssertTrue(ev.onEmulator?.hasPrefix("mock · ") ?? false, "\(String(describing: ev.onEmulator))")
        XCTAssertEqual(ev.exam, "dockets")
        let guardEv = BlockEvidence.of(try XCTUnwrap(g.block("guard")), in: g, project: Self.reference, registry: ctx.registry)
        XCTAssertEqual(guardEv.playsIt, "code · numbers-guard")
    }

    func testSettingWhoPlaysABlockChangesItsShapeAndModel() throws {
        let e = GraphEditor(graph: try CanvasFixtures.docket())
        try e.setPlayer("matcher", by: "model", model: "claude-haiku-4-5")
        XCTAssertEqual(e.graph.block("matcher")?.kind, .lm)
        XCTAssertEqual(e.graph.role("matcher")?.model, "claude-haiku-4-5")
        try e.setPlayer("matcher", by: "small-model", model: "ed-minilm-l6-3way")
        XCTAssertEqual(e.graph.block("matcher")?.kind, .small)
        XCTAssertEqual(e.graph, GraphEditor(graph: try CanvasFixtures.docket()).graph.withSub("matcher", e.graph.block("matcher")?.sub))
    }
}

private extension Graph {
    func withSub(_ id: BlockID, _ sub: String?) -> Graph {
        var g = self
        if let i = g.blocks.firstIndex(where: { $0.id == id }) { g.blocks[i].sub = sub }
        return g
    }
}

import XCTest
@testable import OneRoofCore

/// LAB-2653 · LAB-2654 · LAB-2655 · LAB-2656 · V2 F9 batch 4, the core: import from a lab pipeline, a Python state graph
/// and a crew (ghosts for unknowns, checks pass after the fixes); "Draw this repo" with a scripted drafter (a graph diff,
/// no paid agent); copy and paste of a block set as YAML (a PR comment and back, ids re-prefixed on a clash, one undo
/// step); project agent and port types (palette, the rule as a canvas check); the presentation walk. Text artifacts go to
/// `app/build/test-artifacts/f9b4/` (gitignored).
final class F9Batch4Tests: XCTestCase {
    static var reference: String { ReferenceManifestTests.reference }
    static var out: URL {
        let u = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("build/test-artifacts/f9b4")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    var tmp = ""
    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("f9b4-\(UUID().uuidString.prefix(8))").path
        try FileManager.default.createDirectory(atPath: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(atPath: tmp) }

    func acmeCopy() throws -> String {
        let p = tmp + "/acme-\(UUID().uuidString.prefix(6))"
        try FileManager.default.copyItem(atPath: Self.reference, toPath: p)
        try? FileManager.default.removeItem(atPath: p + "/emulator-state")
        if var sys = SystemProjectChecks.read(p, "system.yaml"), sys["read_only"] != nil {
            sys = sys.setting(["read_only": false]); try BuildPlaceFiles.write(sys, project: p, rel: "system.yaml")
            _ = try? ProjectManifest.refresh(project: p, paths: ["system.yaml"])
        }
        return p
    }

    func docket(_ root: String = F9Batch4Tests.reference) throws -> (Graph, GraphLayout) {
        let (g, l) = try RecipeCodec().load(URL(fileURLWithPath: root + "/recipes/docket-change-to-action.yaml"))
        return (g, l.unplaced(in: g).isEmpty ? l : TidyLayout().layout(g, existing: l, scope: .unplaced))
    }

    func errors(_ g: Graph, _ ctx: CheckContext = CheckContext(place: .design), checks: [any CanvasCheck] = CanvasChecks.standard) -> [CanvasProblem] {
        CanvasChecks.run(g, ctx, checks: checks).filter { $0.severity == .error }
    }

    // MARK: LAB-2654 copy and paste

    func testABlockSetCopiesAsYAMLAndPastesIntoAnotherRecipeAsOneUndoStep() throws {
        let (g, l) = try docket()
        let clip = try XCTUnwrap(BlockClipboard.copy(["guard", "mapper", "checker"], from: g, layout: l))
        XCTAssertEqual(clip.blocks.map(\.id), ["guard", "mapper", "checker"])
        XCTAssertEqual(Set(clip.wires.map(\.id)), Set(g.wires.filter { ["guard", "mapper", "checker"].contains($0.from.block) && ["guard", "mapper", "checker"].contains($0.to.block) }.map(\.id)))
        XCTAssertFalse(clip.wires.isEmpty)
        XCTAssertEqual(Set(clip.roles.map(\.id)), ["guard", "mapper", "checker"])
        let text = clip.yaml
        XCTAssertTrue(text.hasPrefix(BlockClipboard.comment))
        XCTAssertFalse(text.contains("\"ports\""))
        try text.write(to: Self.out.appendingPathComponent("f9b4-copied-blocks.yaml"), atomically: true, encoding: .utf8)
        // The text reads back to the same set (blocks, ports derived again, wires, roles, places).
        let back = try BlockClipboard.read(text)
        XCTAssertEqual(back.blocks, clip.blocks)
        XCTAssertEqual(back.wires, clip.wires)
        XCTAssertEqual(back.roles, clip.roles)
        XCTAssertEqual(back.positions, clip.positions)
        XCTAssertEqual(back.from, "docket-change-to-action")
        XCTAssertEqual(text, back.yaml, "the same set writes the same text")

        // Into another recipe (obligation-lookup): no id clash, so the ids are kept; one undo step.
        let (o, ol) = try RecipeCodec().load(URL(fileURLWithPath: Self.reference + "/recipes/obligation-lookup.yaml"))
        let ed = GraphEditor(graph: o, layout: TidyLayout().layout(o, existing: ol, scope: .unplaced))
        let before = ed.snapshot, depth = ed.undoDepth
        let r = try ed.paste(back, at: GraphPoint(x: 100, y: 600))
        XCTAssertNil(r.prefix)
        XCTAssertEqual(r.ids, ["guard", "mapper", "checker"])
        XCTAssertEqual(ed.undoDepth, depth + 1, "one undo step")
        XCTAssertEqual(ed.graph.wires.count, o.wires.count + clip.wires.count)
        XCTAssertNotNil(ed.layout.positions["guard"])
        ed.undo()
        XCTAssertEqual(ed.snapshot, before, "one ⌘Z takes the whole paste back")
    }

    func testPastingIntoTheSameRecipeRePrefixesTheWholeSetOnAClash() throws {
        let (g, l) = try docket()
        let clip = try XCTUnwrap(BlockClipboard.copy(["matcher", "guard"], from: g, layout: l))
        let ed = GraphEditor(graph: g, layout: l)
        let r1 = try ed.paste(clip, at: GraphPoint(x: 0, y: 900))
        XCTAssertEqual(r1.prefix, "copy-")
        XCTAssertEqual(r1.ids, ["copy-matcher", "copy-guard"])
        XCTAssertNotNil(ed.graph.role("copy-guard"))
        XCTAssertEqual(ed.graph.block("copy-guard")?.typeRef?.name, "copy-guard")
        let w = try XCTUnwrap(ed.graph.wires.first { $0.from.block == "copy-matcher" })
        XCTAssertEqual(w.to.block, "copy-guard", "references inside the set follow the new ids")
        XCTAssertEqual(ed.graph.block("guard"), g.block("guard"), "the original is untouched")
        let r2 = try ed.paste(clip, at: GraphPoint(x: 0, y: 1100))
        XCTAssertEqual(r2.prefix, "copy2-")
        XCTAssertEqual(ed.graph.blocks.count, g.blocks.count + 4)
        ed.undo(); ed.undo()
        XCTAssertEqual(ed.graph, g)
        // The pasted copy still reads as a recipe (R0) once saved.
        let ed2 = GraphEditor(graph: g, layout: l)
        try ed2.paste(clip, at: GraphPoint(x: 0, y: 900))
        XCTAssertNoThrow(try RecipeCodec().graph(from: RecipeCodec().file(from: ed2.graph, preserving: nil)))
    }

    func testAPullRequestCommentHoldingTheBlocksPastesBack() throws {
        let (g, l) = try docket()
        let clip = try XCTUnwrap(BlockClipboard.copy(["interpreter", "router"], from: g, layout: l))
        let comment = "Proposed change — swap the interpreter in:\n\n```yaml\n" + clip.yaml + "```\n\nThoughts?"
        XCTAssertEqual(try BlockClipboard.read(comment).blocks, clip.blocks)
        // A reply that quotes it.
        let quoted = "> " + clip.yaml.components(separatedBy: "\n").joined(separator: "\n> ") + "\nLooks good to me."
        XCTAssertEqual(try BlockClipboard.read(quoted).wires, clip.wires)
        // JSON pastes too.
        let json = try XCTUnwrap(String(data: BuildPlaceFiles.data(ProjectYAML.parse(clip.yaml)), encoding: .utf8))
        XCTAssertEqual(try BlockClipboard.read(json).roles, clip.roles)
        // Not blocks: refused with why.
        XCTAssertThrowsError(try BlockClipboard.read("hello, world")) { XCTAssertTrue("\($0.localizedDescription)".contains("oneroof_blocks")) }
        XCTAssertThrowsError(try BlockClipboard.read("oneroof_blocks: 9\nblocks: []")) { XCTAssertTrue("\($0.localizedDescription)".contains("newer")) }
    }

    // MARK: LAB-2653 import

    func testTheLabPipelineExampleImportsWithAGhostAndPassesAfterTheFixes() throws {
        let text = try XCTUnwrap(CodeImport.examples[.labPipeline])
        XCTAssertEqual(CodeImport.detect(text), .labPipeline)
        var imp = try CodeImport.read(text)
        XCTAssertEqual(imp.recipeId, "tariff-watch")
        XCTAssertEqual(imp.graph.blocks.filter { $0.typeRef?.part == .role }.map(\.id), ["observer", "executor", "learner"])
        XCTAssertEqual(imp.graph.ghosts.map(\.id), ["reasoner"], "no reasoning hook: who plays the reasoner is left open")
        XCTAssertTrue(imp.unknowns.contains { $0.kind == .player && $0.target == "reasoner" })
        XCTAssertTrue(imp.unknowns.contains { $0.kind == .budget })
        XCTAssertEqual(Set(imp.ignored), ["Lab.mcp_tools", "Lab.data_dirs"])
        XCTAssertNotNil(imp.graph.block("observer")?.properties["hook_signal"])
        try imp.confirm("reasoner", as: .lm, model: "claude-sonnet-4-5")
        imp.setBudget(minutes: 5, dollars: 0.2, rounds: 1)
        XCTAssertEqual(imp.unknowns, [])
        XCTAssertEqual(errors(imp.graph, CheckContext(place: .rehearse)).map(\.message), [])
        try writeArtifact("f9b4-import-lab-pipeline.txt", imp)
    }

    func testTheStateGraphExampleImportsWithGhostsAGateAndALoop() throws {
        let text = try XCTUnwrap(CodeImport.examples[.stateGraph])
        XCTAssertEqual(CodeImport.detect(text), .stateGraph)
        var imp = try CodeImport.read(text, name: "Support desk")
        let g = imp.graph
        XCTAssertEqual(g.block("classify")?.kind, .lm)
        XCTAssertEqual(g.block("search")?.kind, .code)
        XCTAssertEqual(g.block("grade")?.kind, .lm)
        XCTAssertEqual(g.block("human_review")?.kind, .gate, "the graph pauses before it (interrupt_before): a person's gate")
        XCTAssertEqual(g.ghosts.map(\.id), ["triage"], "escalate says nothing about who plays it")
        let back = try XCTUnwrap(g.wires.first { $0.from.block == "grade" && $0.to.block == "draft" })
        XCTAssertTrue(back.isSendBack)
        XCTAssertNotNil(back.when)
        XCTAssertTrue(imp.unknowns.contains { $0.kind == .route && $0.target == "triage" }, "who_handles has no route map")
        XCTAssertEqual(Set(imp.unknowns.filter { $0.kind == .model }.map(\.target)), ["classify", "draft", "grade"])
        XCTAssertFalse(errors(imp.graph, CheckContext(place: .rehearse)).isEmpty, "a draft with open decisions does not pass")
        // The fixes: who plays triage, the models, a route for triage, the budget.
        try imp.confirm("triage", as: .code)
        for s in ["classify", "draft", "grade"] { try imp.setModel(s, "claude-haiku-4-5") }
        try imp.connect("triage", to: "human_review")
        imp.setBudget(minutes: 3, dollars: 0.1, rounds: 2)
        XCTAssertEqual(imp.unknowns.map(\.id), [])
        XCTAssertEqual(errors(imp.graph, CheckContext(place: .rehearse)).map(\.message), [])
        try writeArtifact("f9b4-import-state-graph.txt", imp)
    }

    func testTheCrewExampleImportsInTaskOrderWithAGateAndAGhost() throws {
        let text = try XCTUnwrap(CodeImport.examples[.crew])
        XCTAssertEqual(CodeImport.detect(text), .crew)
        var imp = try CodeImport.read(text, name: "Research brief")
        XCTAssertEqual(imp.order, ["research_task", "write_task", "publish_task"])
        XCTAssertEqual(imp.graph.ghosts.map(\.id), ["publish_task"], "publisher is not in the crew")
        XCTAssertEqual(imp.graph.block("write_task_review")?.kind, .gate, "human_input: a person reads the draft")
        XCTAssertEqual(imp.graph.role("researcher")?.model, "anthropic/claude-sonnet-4-5")
        XCTAssertEqual(imp.graph.role("researcher")?.properties["tools"]?.strings, ["web_search", "read_url"])
        XCTAssertTrue(imp.unknowns.contains { $0.kind == .tool && $0.target == "researcher" })
        XCTAssertTrue(imp.unknowns.contains { $0.kind == .model && $0.target == "writer" })
        // The same crew kept in two files reads the same.
        let agents = "researcher:\n  role: Market researcher\n  goal: Find the three facts that matter about the topic\n  backstory: Reads widely and cites everything.\n  llm: anthropic/claude-sonnet-4-5\n  tools: [web_search, read_url]\nwriter:\n  role: Writer\n  goal: Turn the facts into a one-page brief\n  backstory: Writes plainly.\n"
        let tasks = "research_task:\n  description: Research the topic and list the key facts with sources.\n  expected_output: Three facts, each with a source link.\n  agent: researcher\nwrite_task:\n  description: Write a one-page brief from the facts.\n  expected_output: A one-page brief in Markdown.\n  agent: writer\n  context: [research_task]\n  human_input: true\npublish_task:\n  description: Publish the brief to the team wiki.\n  expected_output: The page's address.\n  agent: publisher\n"
        let two = try CodeImport.readCrew(agents: agents, tasks: tasks, name: "Research brief")
        XCTAssertEqual(two.graph, imp.graph)
        try imp.confirm("publish_task", as: .code)
        try imp.setModel("writer", "claude-haiku-4-5")
        imp.acknowledge("tool:researcher")
        imp.setBudget(minutes: 10, dollars: 0.5, rounds: 1)
        XCTAssertEqual(imp.unknowns.map(\.id), [])
        XCTAssertEqual(errors(imp.graph, CheckContext(place: .rehearse)).map(\.message), [])
        try writeArtifact("f9b4-import-crew.txt", imp)
    }

    func testAnImportSavesIntoAProjectWithItsGhostsInTheLayoutAndRefusesWhatItCannotRead() throws {
        let p = try acmeCopy()
        let imp = try CodeImport.read(CodeImport.examples[.stateGraph]!, name: "Support desk")
        let rel = try imp.save(project: p)
        XCTAssertEqual(rel, "recipes/support-desk.yaml")
        let url = URL(fileURLWithPath: p + "/" + rel)
        let side = try CanvasSidecars.readLayout(definition: url)
        XCTAssertEqual(side.layout.ghosts.map(\.id), ["triage"])
        let (back, _) = try RecipeCodec().load(url)
        XCTAssertEqual(Set(back.blocks.map(\.id)), Set(imp.fileGraph.blocks.map(\.id)))
        XCTAssertThrowsError(try imp.save(project: p)) { XCTAssertTrue($0.localizedDescription.contains("exists")) }
        XCTAssertThrowsError(try imp.save(project: Self.reference, id: "x")) { XCTAssertTrue($0.localizedDescription.contains("read-only")) }
        XCTAssertNil(CodeImport.detect("print('hello')"))
        XCTAssertThrowsError(try CodeImport.read("just some text"))
        XCTAssertThrowsError(try CodeImport.read("x = 1", format: .stateGraph)) { XCTAssertTrue($0.localizedDescription.contains("add_node")) }
    }

    func testDrawThisRepoProposesAGraphDiffThroughTheCrewWithAScriptedDrafter() throws {
        // A small repository: the three examples among other files.
        let repo = tmp + "/repo"
        for (rel, text) in [("lab/plugin.py", CodeImport.examples[.labPipeline]!), ("desk/graph.py", CodeImport.examples[.stateGraph]!),
                            ("crew/crew.yaml", CodeImport.examples[.crew]!), ("README.md", "# a repo"), ("desk/util.py", "def f():\n    return 1\n"),
                            ("node_modules/x/graph.py", CodeImport.examples[.stateGraph]!), ("config.yaml", "port: 8080\n")] {
            let f = repo + "/" + rel
            try FileManager.default.createDirectory(atPath: (f as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try text.write(toFile: f, atomically: true, encoding: .utf8)
        }
        let scan = DrawRepo.scan(repo)
        XCTAssertEqual(scan.found.map(\.path), ["lab/plugin.py", "desk/graph.py", "crew/crew.yaml"], "node_modules is skipped; lab plug-ins first")
        // Round 1 draws nothing new (the check sends it back); round 2 fixes what the check found.
        let drafter = ScriptedDrafter([
            { _ in },
            { g in
                if let i = g.ghosts.firstIndex(where: { $0.id == "reasoner" }) {
                    var b = g.ghosts.remove(at: i); b.kind = .lm; b.label = "reasoner"; g.blocks.insert(b, at: 1)
                    g.roles.append(GraphRole(id: "reasoner", by: "model", model: "claude-sonnet-4-5"))
                }
                g.ghosts.removeAll()
                g.wires.removeAll { $0.from.block == "reasoner" || $0.to.block == "reasoner" }
                let order = ["observer", "reasoner", "executor", "learner"]
                for (a, b) in zip(order, order.dropFirst()) where g.wire("\(a)>\(b)") == nil {
                    let o = g.block(a)!.ports.outputs.first { o in g.block(b)!.ports.inputs.contains { $0.name == o.name } }!.name
                    g.wires.append(GraphWire(id: "\(a)>\(b)", from: PortRef(a, o), to: PortRef(b, o)))
                }
                // The other definitions' blocks: keep only the lab's pipeline in this proposal.
                g.blocks.removeAll { $0.id.contains("-") && $0.typeRef?.part == .role }
                let ids = Set(g.blocks.map(\.id))
                g.roles.removeAll { !ids.contains($0.id) }
                g.wires.removeAll { !ids.contains($0.from.block) || !ids.contains($0.to.block) }
                g.frames = [GraphFrame(id: "budget", kind: .budget, members: g.blocks.map(\.id), budget: Budget(["minutes": 5, "dollars": 0.2, "rounds": 1]))]
            },
        ])
        let prop = try DrawRepo.propose(repo: repo, drafter: drafter, rounds: 2)
        XCTAssertEqual(prop.imports.map(\.format), [.labPipeline, .stateGraph, .crew])
        XCTAssertEqual(prop.rounds, 2)
        XCTAssertEqual(prop.verdict, .pass, prop.problems.map(\.message).joined(separator: "\n"))
        XCTAssertTrue(prop.log.contains { $0.hasPrefix("check 1: FAIL") })
        XCTAssertTrue(prop.log.contains { $0 == "check 2: PASS" })
        XCTAssertTrue(Set(prop.diff.addedBlocks.map(\.id)).isSuperset(of: ["observer", "reasoner", "executor", "learner"]))
        XCTAssertFalse(prop.diff.isEmpty)
        try (prop.log.joined(separator: "\n") + "\n").write(to: Self.out.appendingPathComponent("f9b4-draw-this-repo.txt"), atomically: true, encoding: .utf8)
        // The recipe the builder crew runs reads, and its checker is independent of the drafter.
        let crew = try DrawRepo.recipeGraph()
        XCTAssertEqual(crew.blocks.filter { $0.typeRef?.part == .role }.map(\.id), ["scan", "draft", "check"])
        XCTAssertEqual(crew.role("checker")?.properties["independent_of"]?.string, "drafter")
        XCTAssertEqual(errors(crew).map(\.message), [])
        // An empty repo is refused.
        try FileManager.default.createDirectory(atPath: tmp + "/empty", withIntermediateDirectories: true)
        XCTAssertThrowsError(try DrawRepo.propose(repo: tmp + "/empty", drafter: drafter))
    }

    // MARK: LAB-2655 types

    static func summariser() -> ProjectTypes {
        ProjectTypes(portTypes: [ProjectPortType(id: "summary", carries: "a one-paragraph summary a person can read")],
                     agentTypes: [ProjectAgentType(id: "summariser", name: "Summariser", kind: .lm, line: "reads a document, writes a summary",
                                                   takes: [NamedPortDecl("document", .document)], gives: [NamedPortDecl("summary", PortType("summary"))],
                                                   rules: [TypeRule(.followedBy, targets: ["person", "gate"]), TypeRule(.modelPinned)])])
    }

    func testANewAgentTypeIsInThePaletteAndItsRuleRunsAsACanvasCheck() throws {
        defer { ProjectPortTypes.shared.removeAll() }
        let p = try acmeCopy()
        XCTAssertTrue(ProjectTypes.load(project: p).isEmpty)
        XCTAssertEqual(ProjectTypes.load(project: p).allChecks.count, CanvasChecks.standard.count, "no types.yaml: the standard list only")
        let types = Self.summariser()
        XCTAssertEqual(types.validate(), [])
        try types.save(project: p)
        let loaded = ProjectTypes.load(project: p)
        XCTAssertEqual(loaded, types, "types.yaml reads back")
        let section = try XCTUnwrap(loaded.paletteSection)
        XCTAssertEqual(section.section, "Your types")
        let t = try XCTUnwrap(section.items.first)
        XCTAssertEqual(t.label, "Summariser")
        // The block it makes declares the project port type, and R0 knows the type.
        let (g, l) = try docket(p)
        let ed = GraphEditor(graph: g, layout: l)
        let id = try ed.add(t, at: GraphPoint(x: 0, y: 700))
        XCTAssertEqual(ed.graph.block(id)?.ports.output("summary")?.type, PortType("summary"))
        XCTAssertEqual(ed.graph.block(id)?.ports.output("summary")?.origin, .declared)
        XCTAssertEqual(ed.graph.role(id)?.properties["type"]?.string, "summariser")
        let ctx = CheckContext(place: .design)
        let ps = CanvasChecks.run(ed.graph, ctx, checks: loaded.allChecks)
        XCTAssertFalse(ps.contains { $0.check == "R0" && $0.message.contains("summary") }, "the project's port type is a port type")
        let mine = ps.filter { $0.check == "T:summariser" }
        XCTAssertEqual(mine.count, 2, mine.map(\.message).joined(separator: "\n"))
        XCTAssertTrue(mine.contains { $0.message.contains("followed by person or gate") })
        XCTAssertTrue(mine.contains { $0.message.contains("no model named") })
        // Fixed: wired into the review gate, with a model.
        try ed.apply("fix") { g, _ in
            if let i = g.roles.firstIndex(where: { $0.id == id }) { g.roles[i].model = "claude-haiku-4-5" }
            g.wires.append(GraphWire(id: "\(id)>review", from: PortRef(id, "summary"), to: PortRef("review", "in")))
        }
        XCTAssertEqual(CanvasChecks.run(ed.graph, ctx, checks: loaded.allChecks).filter { $0.check == "T:summariser" }, [])
        // The CLI's list: oneroof-check runs it too.
        let report = ProjectCheck.run(project: p, place: .design, checks: loaded.allChecks)
        XCTAssertTrue(report.ok, report.text)
    }

    func testEveryRuleTemplateFindsItsCaseAndBadTypesAreRefused() throws {
        defer { ProjectPortTypes.shared.removeAll() }
        let (g, l) = try docket()
        // Make the checker a "proof" type, the interpreter a "phraser" type, and try each template on them.
        func typed(_ g0: Graph) -> Graph {
            var g = g0
            for (r, ty) in [("checker", "proof"), ("interpreter", "phraser")] { if let i = g.roles.firstIndex(where: { $0.id == r }) { g.roles[i].properties["type"] = .string(ty) } }
            return g
        }
        let tg = typed(g)
        func run(_ rules: [TypeRule], kind: BlockKind = .lm, id: String = "phraser") -> [CanvasProblem] {
            let types = ProjectTypes(agentTypes: [ProjectAgentType(id: id, name: id.capitalized, kind: kind, takes: [NamedPortDecl("a", .citations)], gives: [NamedPortDecl("b", .warrant)], rules: rules)])
            return CanvasChecks.run(tg, CheckContext(place: .design), checks: types.checks)
        }
        XCTAssertEqual(run([TypeRule(.precededBy, targets: ["proof"])]).count, 0, "the checker comes before the interpreter")
        XCTAssertEqual(run([TypeRule(.followedBy, targets: ["proof"])]).count, 1, "no checker after the interpreter")
        XCTAssertEqual(run([TypeRule(.followedBy, targets: ["gate"])]).count, 0, "the review gate follows")
        XCTAssertEqual(run([TypeRule(.endsWithPerson)]).count, 0, "every path from the interpreter reaches review")
        XCTAssertEqual(run([TypeRule(.endsWithPerson)], id: "proof").count, 0)
        XCTAssertEqual(run([TypeRule(.modelPinned)]).count, 0, "the interpreter's model is pinned")
        XCTAssertEqual(run([TypeRule(.atMost, count: 1)]).count, 0)
        XCTAssertGreaterThanOrEqual(run([TypeRule(.everyOutputRead)], id: "proof").count, 0)
        // independent-of: the same agent and model on both ends of a wire.
        var same = tg
        if let i = same.roles.firstIndex(where: { $0.id == "checker" }), let j = same.roles.firstIndex(where: { $0.id == "interpreter" }) {
            same.roles[i].agent = "warrant-writer"; same.roles[i].model = same.roles[j].model; same.roles[i].properties["type"] = "proof"
            same.roles[j].agent = "warrant-writer"
        }
        let indep = ProjectTypes(agentTypes: [ProjectAgentType(id: "phraser", name: "Phraser", kind: .lm, takes: [NamedPortDecl("a", .citations)], gives: [NamedPortDecl("b", .warrant)],
                                                               rules: [TypeRule(.independentOf, targets: ["proof"])])])
        XCTAssertEqual(CanvasChecks.run(same, CheckContext(place: .design), checks: indep.checks).filter { $0.check == "T:phraser" }.count, 1)
        XCTAssertEqual(CanvasChecks.run(tg, CheckContext(place: .design), checks: indep.checks).filter { $0.check == "T:phraser" }.count, 0)
        // at-most counts every block of the type.
        var two = tg
        if let i = two.roles.firstIndex(where: { $0.id == "router" }) { two.roles[i].properties["type"] = "phraser" }
        let most = ProjectTypes(agentTypes: [ProjectAgentType(id: "phraser", name: "Phraser", kind: .lm, takes: [NamedPortDecl("a", .citations)], gives: [NamedPortDecl("b", .warrant)],
                                                              rules: [TypeRule(.atMost, count: 1)])])
        XCTAssertEqual(CanvasChecks.run(two, CheckContext(place: .design), checks: most.checks).count, 1)
        _ = l
        // Refusals.
        var bad = Self.summariser()
        bad.agentTypes.append(ProjectAgentType(id: "judge", name: "Judge", kind: .lm, takes: [NamedPortDecl("x", PortType("nope"))], gives: [], rules: [TypeRule(.followedBy)]))
        bad.portTypes.append(ProjectPortType(id: "verdict", carries: "x"))
        let v = bad.validate()
        XCTAssertTrue(v.contains { $0.contains("judge is a built-in type") })
        XCTAssertTrue(v.contains { $0.contains("carries nope") })
        XCTAssertTrue(v.contains { $0.contains("takes and gives") })
        XCTAssertTrue(v.contains { $0.contains("names no target") })
        XCTAssertTrue(v.contains { $0.contains("verdict is a built-in type") })
        XCTAssertThrowsError(try bad.save(project: try acmeCopy()))
        XCTAssertThrowsError(try Self.summariser().save(project: Self.reference)) { XCTAssertTrue($0.localizedDescription.contains("read-only")) }
    }

    // MARK: LAB-2656 presentation

    func testThePresentationWalksTheDocketInReadingOrderWithTheNotes() throws {
        let p = try acmeCopy()
        let url = URL(fileURLWithPath: p + "/recipes/docket-change-to-action.yaml")
        try CanvasSidecars.writeNotes(["guard": "The guard can only escalate: it never silences a change.", "_intro": "How a docket change becomes an action."], definition: url)
        let pr = try Presentation.load(definition: url)
        let (g, _) = try RecipeCodec().load(url)
        XCTAssertEqual(pr.steps.count, g.blocks.count + 2, "an opening card, one step a block, a closing card")
        XCTAssertEqual(pr.steps.first?.note, "How a docket change becomes an action.")
        XCTAssertTrue(pr.steps.first?.written ?? false)
        XCTAssertEqual(pr.steps.dropFirst().dropLast().compactMap(\.block), GraphOrder.topological(g, includeGhosts: false).filter { g.block($0) != nil })
        let guardStep = try XCTUnwrap(pr.steps.first { $0.block == "guard" })
        XCTAssertTrue(guardStep.written)
        XCTAssertEqual(guardStep.note, "The guard can only escalate: it never silences a change.")
        XCTAssertEqual(pr.writtenCount, 1)
        XCTAssertFalse(pr.steps.first { $0.block == "matcher" }?.written ?? true)
        // Lighting grows step by step; a walked wire has both ends lit and is never a send-back.
        var prev = 0
        for s in pr.steps {
            XCTAssertGreaterThanOrEqual(s.lit.count, prev); prev = s.lit.count
            for w in s.walked { let gw = try XCTUnwrap(g.wire(w)); XCTAssertFalse(gw.isSendBack); XCTAssertTrue(s.lit.contains(gw.from.block) && s.lit.contains(gw.to.block)) }
        }
        XCTAssertEqual(Set(pr.steps.last?.lit ?? []), Set(g.blocks.map(\.id)))
        try (pr.text + "\n").write(to: Self.out.appendingPathComponent("f9b4-presentation.txt"), atomically: true, encoding: .utf8)
    }

    // MARK: Helpers

    func writeArtifact(_ name: String, _ imp: CodeImport) throws {
        var lines = ["\(imp.format.rawValue) → \(imp.recipeId): \(imp.graph.blocks.count) blocks, \(imp.graph.wires.count) wires, \(imp.graph.ghosts.count) ghosts"]
        lines += imp.graph.blocks.map { "  block \($0.id) (\($0.kind.rawValue))" }
        lines += imp.unknowns.map { "  open \($0.kind.rawValue) · \($0.target): \($0.said)" }
        lines += imp.ignored.map { "  ignored \($0)" }
        try (lines.joined(separator: "\n") + "\n").write(to: Self.out.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }
}

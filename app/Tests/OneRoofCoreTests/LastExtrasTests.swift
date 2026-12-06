import XCTest
@testable import OneRoofCore

/// LAB-2798 · LAB-2799 · V2 last extras, the core: project port types are read per project (two projects that declare
/// the same name with different widenings each resolve their own, in one process), "Draw this repo" has an
/// imports-only drafter and finds a project's repository, and where a port type is used (so deleting one in use is
/// refused). Text artifacts go to `app/build/test-artifacts/last-extras/` (gitignored).
final class LastExtrasTests: XCTestCase {
    static var reference: String { ReferenceManifestTests.reference }
    static var out: URL {
        let u = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("build/test-artifacts/last-extras")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    var tmp = ""
    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("lastx-\(UUID().uuidString.prefix(8))").path
        try FileManager.default.createDirectory(atPath: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(atPath: tmp) }

    func acmeCopy(_ name: String) throws -> String {
        let p = tmp + "/" + name
        try FileManager.default.copyItem(atPath: Self.reference, toPath: p)
        try? FileManager.default.removeItem(atPath: p + "/emulator-state")
        if var sys = SystemProjectChecks.read(p, "system.yaml"), sys["read_only"] != nil {
            sys = sys.setting(["read_only": false]); try BuildPlaceFiles.write(sys, project: p, rel: "system.yaml")
            _ = try? ProjectManifest.refresh(project: p, paths: ["system.yaml"])
        }
        return p
    }

    /// `summary` (one name) with a project's own widenings, and a Summariser that gives it.
    static func types(widensTo: [String], carries: String) -> ProjectTypes {
        ProjectTypes(portTypes: [ProjectPortType(id: "summary", carries: carries, widensTo: widensTo)],
                     agentTypes: [ProjectAgentType(id: "summariser", name: "Summariser", kind: .lm, takes: [NamedPortDecl("document", .document)],
                                                   gives: [NamedPortDecl("summary", PortType("summary"))])])
    }

    func docket(_ project: String) throws -> (Graph, GraphLayout) {
        try RecipeCodec().load(URL(fileURLWithPath: project + "/recipes/docket-change-to-action.yaml"))
    }

    // MARK: LAB-2798

    func testTwoProjectsThatDeclareTheSamePortTypeWithDifferentWideningsEachResolveTheirOwn() throws {
        let a = try acmeCopy("a"), b = try acmeCopy("b"), plain = try acmeCopy("plain")
        // A: a summary also feeds a document input. B: the same name widens to nothing.
        try Self.types(widensTo: ["document"], carries: "a summary that stands in for the document").save(project: a)
        try Self.types(widensTo: [], carries: "a summary for a person only").save(project: b)
        let ta = ProjectTypes.load(project: a), tb = ProjectTypes.load(project: b)
        XCTAssertEqual(ta.portTypes.first?.widensTo, ["document"], "widens_to reads back")
        XCTAssertEqual(tb.portTypes.first?.widensTo, [])
        // Both are loaded in this process; nothing is registered globally.
        XCTAssertFalse(PortType("summary").isRegistered, "outside a project's scope only the built-ins count")
        XCTAssertFalse(PortType("summary").feeds(.document))

        func wired(_ project: String) throws -> (GraphEditor, BlockID, CheckContext) {
            let ctx = CheckContext.load(project: project, place: .design)
            let (g, l) = try docket(project)
            let ed = GraphEditor(graph: g, layout: l)
            let id = try ed.add(Self.types(widensTo: [], carries: "x").agentTypes[0].template, at: GraphPoint(x: 0, y: 700))
            return (ed, id, ctx)
        }
        let (ea, ida, ca) = try wired(a), (eb, idb, cb) = try wired(b), (ep, idp, cp) = try wired(plain)
        XCTAssertEqual(ca.portTypes.type(PortType("summary"))?.widensTo, ["document"])
        XCTAssertEqual(cb.portTypes.type(PortType("summary"))?.widensTo, [])
        XCTAssertTrue(cp.portTypes.isEmpty)

        // The canvas: summary → shortlist.provisions (a document input). A's widening lets it; B refuses it.
        let toA = PortRef("shortlist", "provisions")
        XCTAssertNil(ca.portTypes.run { GraphEditor.refusal(PortRef(ida, "summary"), toA, in: ea.graph) }, "A: summary widens to document")
        XCTAssertEqual(cb.portTypes.run { GraphEditor.refusal(PortRef(idb, "summary"), toA, in: eb.graph) },
                       .typeMismatch(from: PortType("summary"), to: .document), "B: the same name does not widen")
        XCTAssertTrue(ca.portTypes.feeds(PortType("summary"), .document))
        XCTAssertFalse(cb.portTypes.feeds(PortType("summary"), .document))
        XCTAssertTrue(ca.portTypes.run { ea.graph.canWire(PortRef(ida, "summary"), toA) })
        XCTAssertFalse(cb.portTypes.run { eb.graph.canWire(PortRef(idb, "summary"), toA) })
        XCTAssertNoThrow(try ca.portTypes.run { try ea.connect(PortRef(ida, "summary"), toA) })
        XCTAssertThrowsError(try cb.portTypes.run { try eb.connect(PortRef(idb, "summary"), toA) })

        // R0, interleaved: A and B each know their summary; the plain copy (no types.yaml) does not, before and after.
        func r0(_ g: Graph, _ ctx: CheckContext) -> [String] {
            CanvasChecks.run(g, ctx).filter { $0.check == "R0" && $0.message.contains("summary") }.map(\.message)
        }
        XCTAssertEqual(r0(ep.graph, cp), ["stage \(idp): port summary is declared as summary, which is not a port type"])
        XCTAssertEqual(r0(ea.graph, ca), [])
        XCTAssertEqual(r0(eb.graph, cb), [])
        XCTAssertEqual(r0(ep.graph, cp).count, 1, "B's scope did not leak into the plain project")
        // The project check (what oneroof-check runs) in each project's own scope.
        XCTAssertTrue(ProjectCheck.run(project: a, place: .design, crossPlace: false).recipes.allSatisfy { !$0.problems.contains { $0.check == "R0" } })
        // The loader: an agent file declaring a summary port is fine in A, a problem in the plain project.
        for p in [a, plain] {
            var agent = try XCTUnwrap(SystemProjectChecks.read(p, "agents/warrant-writer.yaml"))
            agent = agent.setting(["ports": .object(["outputs": .array([.object(["name": "summary", "type": "summary"])])])])
            try BuildPlaceFiles.write(agent, project: p, rel: "agents/warrant-writer.yaml")
        }
        XCTAssertFalse(SystemProjectChecks.checkAgents(a).contains { $0.message.contains("summary") }, "A declares summary")
        XCTAssertTrue(SystemProjectChecks.checkAgents(plain).contains { $0.message.contains("declared as summary, which is not a port type") })
        // Validation: a widening must name another port type.
        XCTAssertTrue(Self.types(widensTo: ["nothing-like-it"], carries: "x").validate().contains { $0.contains("widens to nothing-like-it") })
        XCTAssertTrue(Self.types(widensTo: ["summary"], carries: "x").validate().contains { $0.contains("widens to summary") })
    }

    // MARK: LAB-2799 port types in use

    func testAPortTypeInUseIsNamedEverywhereItIsUsed() throws {
        let p = try acmeCopy("uses")
        var t = Self.types(widensTo: [], carries: "a summary")
        t.portTypes.append(ProjectPortType(id: "memo", carries: "a short memo", widensTo: ["summary"]))
        t.portTypes.append(ProjectPortType(id: "loose", carries: "nothing uses it"))
        try t.save(project: p)
        // A recipe that declares a memo port.
        try BuildPlaceFiles.write(.object(["id": "uses-memo", "stages": .array([.object(["id": "s", "inputs": .array([.object(["name": "m", "type": "memo"])])])])]),
                                  project: p, rel: "recipes/zz-uses-memo.yaml")
        XCTAssertEqual(t.uses(ofPortType: "summary", project: p), ["agent type summariser (port summary)", "port type memo widens to it"])
        XCTAssertEqual(t.uses(ofPortType: "memo", project: p), ["recipes/zz-uses-memo.yaml (port m)"])
        XCTAssertEqual(t.uses(ofPortType: "loose", project: p), [])
        XCTAssertEqual(t.uses(ofPortType: "memo"), [], "without a project only the types file is read")
    }

    // MARK: LAB-2799 Draw this repo

    func testDrawThisRepoFindsTheRepositoryAndTheImportsOnlyDrafterProposesWhatTheImportersRead() throws {
        let repo = tmp + "/repo"
        let project = repo + "/references/sys"
        try FileManager.default.createDirectory(atPath: project + "/recipes", withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: repo + "/.git", withIntermediateDirectories: true)
        XCTAssertEqual(DrawRepo.repoRoot(near: project), (repo as NSString).standardizingPath)
        XCTAssertEqual(DrawRepo.repoRoot(near: tmp + "/elsewhere"), (tmp + "/elsewhere" as NSString).standardizingPath, "no repository: the folder itself")
        try CodeImport.examples[.crew]!.write(toFile: repo + "/crew.yaml", atomically: true, encoding: .utf8)
        let prop = try DrawRepo.propose(repo: repo, drafter: ImportsOnlyDrafter(), rounds: 2)
        let imported = try CodeImport.read(CodeImport.examples[.crew]!, format: .crew, filename: "crew.yaml")
        XCTAssertEqual(prop.graph.blocks.map(\.id), imported.graph.blocks.map(\.id), "the proposal is the importers' draft, unchanged")
        XCTAssertEqual(prop.graph.ghosts.map(\.id), imported.graph.ghosts.map(\.id), "ghosts stay ghosts")
        XCTAssertEqual(prop.rounds, prop.verdict == .pass ? 1 : 2)
        try (prop.log.joined(separator: "\n") + "\n").write(to: Self.out.appendingPathComponent("lastx-draw-repo-imports-only.txt"), atomically: true, encoding: .utf8)
    }

    // MARK: LAB-2799 per-field data classes

    func testC2ChecksEachDeclaredFieldAndNothingElseChanges() throws {
        let p = try acmeCopy("fields")
        func c2(_ recipe: String) throws -> [CanvasProblem] {
            let g = try RecipeCodec().load(URL(fileURLWithPath: p + "/recipes/\(recipe).yaml")).graph
            return CanvasChecks.run(g, CheckContext.load(project: p)).filter { $0.check == "C2" }
        }
        let recipes = ["docket-change-to-action", "obligation-lookup", "document-to-record"]
        let before = try recipes.map { try c2($0).map(\.message) }
        XCTAssertEqual(before, [[], [], []], "Acme declares no fields: C2 per recipe, clean")
        // The request of reg_change_assess carries a restricted field; the warrant writer is given it, plus a field it
        // marks confidential itself and one with no class at all.
        var intents = try XCTUnwrap(SystemProjectChecks.read(p, "intake/intents.json"))
        intents = intents.setting(["intents": .array((intents["intents"]?.array ?? []).map { i in
            i["id"]?.string == "reg_change_assess" ? i.setting(["fields": .object(["filer_ssn": "restricted", "docket_number": "public"])]) : i
        })])
        try BuildPlaceFiles.write(intents, project: p, rel: "intake/intents.json")
        var ww = try XCTUnwrap(SystemProjectChecks.read(p, "agents/warrant-writer.yaml"))
        ww = ww.setting(["fields": .object(["filer_ssn": .null, "reviewer_notes": "confidential", "docket_number": .null, "docket_text": .null])])
        try BuildPlaceFiles.write(ww, project: p, rel: "agents/warrant-writer.yaml")
        let ctx = CheckContext.load(project: p)
        XCTAssertEqual(ctx.agents["warrant-writer"]?.fields, ["filer_ssn": "", "reviewer_notes": "confidential", "docket_number": "", "docket_text": ""])
        XCTAssertEqual(ctx.intake?.fieldClasses(recipe: "docket-change-to-action", recipeUseCase: "regulatory_dockets"), ["filer_ssn": "restricted", "docket_number": "public"])
        XCTAssertEqual(ctx.intake?.fieldClasses(recipe: "document-to-record", recipeUseCase: "document_processing"), [:], "the intent does not route there")

        let found = try c2("docket-change-to-action")
        // D94 (owner, 5 Dec): the intent's field enters at the request block (the cutter here), so the matcher it reaches
        // on the way is checked too, not only the warrant writer that is given it.
        XCTAssertEqual(found.map(\.message).sorted(), [
            "Field filer_ssn (restricted: an intent routed here marks it restricted) reaches interpreter on claude-haiku-4-5: the registry lets claude-haiku-4-5 see confidential, public only; the customer's controls allow rules for restricted data; agent warrant-writer may see public only",
            "Field filer_ssn (restricted: an intent routed here marks it restricted; it enters at cutter, interpreter) reaches matcher on ed-minilm-l6-3way: the registry lets ed-minilm-l6-3way see confidential, public only; the customer's controls allow rules for restricted data; agent matcher may see public only",
            "Field reviewer_notes (confidential: agent warrant-writer marks it confidential) reaches interpreter on claude-haiku-4-5: agent warrant-writer may see public only",
        ])
        XCTAssertEqual(Set(found.map(\.blocks)), [["interpreter"], ["matcher"]])
        XCTAssertTrue(found.allSatisfy { $0.severity == .error })
        XCTAssertEqual(try c2("obligation-lookup").map(\.message), [], "the warrant writer is not in the lookup")
        XCTAssertEqual(try c2("document-to-record").map(\.message), [])
        // The loader refuses a class nobody knows.
        ww = ww.setting(["fields": .object(["filer_ssn": "secret"])])
        try BuildPlaceFiles.write(ww, project: p, rel: "agents/warrant-writer.yaml")
        XCTAssertTrue(SystemProjectChecks.checkAgents(p).contains { $0.message.contains("field filer_ssn has class secret") })
        try (found.map(\.message).joined(separator: "\n") + "\n").write(to: Self.out.appendingPathComponent("lastx-c2-per-field.txt"), atomically: true, encoding: .utf8)
    }

    // MARK: LAB-2799 X1: a new lane routed to an existing recipe

    func testX1OffersAddThisUseCaseToTheRecipeAsAOneClickFix() throws {
        let p = try acmeCopy("x1")
        var ucs = try XCTUnwrap(SystemProjectChecks.read(p, "intake/use_cases.json"))
        ucs = ucs.setting(["use_cases": .array((ucs["use_cases"]?.array ?? []) + [.object(["id": "rate_cases", "title": "Rate cases", "restricted": false,
                                                                                            "recipe": "docket-change-to-action", "intents": .array([])])])])
        try BuildPlaceFiles.write(ucs, project: p, rel: "intake/use_cases.json")
        let x1 = CrossPlaceChecks.run(project: p).problems.filter { $0.check == "X1" }
        XCTAssertEqual(x1.map(\.message), ["use case rate_cases routes to docket-change-to-action, whose use_case is regulatory_dockets"])
        let fix = try XCTUnwrap(x1.first?.fixes.first)
        XCTAssertEqual(fix.title, "Add rate_cases to docket-change-to-action's use cases", "offered first, before Set use_case")
        XCTAssertEqual(x1.first?.fixes.dropFirst().first?.title, "Set docket-change-to-action's use_case to rate_cases")
        let bytes = try String(contentsOfFile: p + "/recipes/docket-change-to-action.yaml", encoding: .utf8)
        try ProjectFixes.apply(fix, project: p)
        let after = try String(contentsOfFile: p + "/recipes/docket-change-to-action.yaml", encoding: .utf8)
        XCTAssertTrue(after.contains("\"use_cases\""))
        XCTAssertEqual(after.replacingOccurrences(of: #"\s*,?\s*"use_cases"\s*:\s*\[[^\]]*\]"#, with: "", options: .regularExpression).filter { !$0.isWhitespace },
                       bytes.filter { !$0.isWhitespace }, "only the key is added; the rest of the file is kept")
        XCTAssertEqual(SystemProjectChecks.read(p, "recipes/docket-change-to-action.yaml")?["use_case"]?.string, "regulatory_dockets", "the first lane still matches")
        XCTAssertEqual(CrossPlaceChecks.run(project: p).problems.filter { $0.check == "X1" }.map(\.message), [])
        let report = ProjectCheck.run(project: p)
        XCTAssertEqual(report.recipes.flatMap(\.problems).filter { $0.severity == .error }.map(\.message), [], report.text)
        // The recipe now carries the strictest class of the use cases it serves (C2).
        var ctl = try XCTUnwrap(SystemProjectChecks.read(p, ControlsModel.defaultsFile))
        ctl = ctl.setting(["data_classes": (ctl["data_classes"] ?? .object([:])).setting(["rate_cases": "restricted"])])
        try BuildPlaceFiles.write(ctl, project: p, rel: ControlsModel.defaultsFile)
        let g = try RecipeCodec().load(URL(fileURLWithPath: p + "/recipes/docket-change-to-action.yaml")).graph
        XCTAssertTrue(CanvasChecks.run(g, CheckContext.load(project: p)).contains { $0.check == "C2" && $0.message.hasPrefix("Restricted data reaches") })
    }

    // MARK: LAB-2799 read_by names that match no step

    func testAReadByNameThatIsNotAStepIsKeptAndShownAsAProblem() throws {
        let url = URL(fileURLWithPath: Self.reference + "/recipes/obligation-lookup.yaml")
        var o = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        o["stores"] = [["id": "register", "kind": "register", "path": "data/register", "read_by": ["lookup", "old_lookup"]]]
        let codec = RecipeCodec()
        let data = try codec.file(from: codec.graph(from: JSONSerialization.data(withJSONObject: o)), preserving: nil)
        let g = try codec.graph(from: data)
        XCTAssertEqual(g.wires.filter { $0.source == .reads }.map(\.to.block), ["lookup"], "only the step is drawn")
        XCTAssertEqual(g.block("register")?.properties[RecipeCodec.missingReaders]?.strings, ["old_lookup"])
        XCTAssertTrue(g.unmodelled.contains("stores.register.read_by"), "the YAML banner names it")
        // Kept: the file written back still names it, byte for byte.
        let text = String(decoding: try codec.file(from: g, preserving: data), as: UTF8.self)
        XCTAssertTrue(text.contains("old_lookup"), text)
        XCTAssertEqual(try codec.file(from: g, preserving: nil), data)
        XCTAssertFalse(text.contains(RecipeCodec.missingReaders), "the canvas's own note never reaches the file")
        // Shown: R0, pointing at the store.
        let r0 = CanvasChecks.run(g, CheckContext.load(project: Self.reference)).filter { $0.check == "R0" }
        XCTAssertEqual(r0.map(\.message), ["store register is read by old_lookup, which is not a stage"])
        XCTAssertEqual(r0.first?.blocks, ["register"])
        // Once the step exists, the name is a reader again.
        var o2 = o
        o2["stores"] = [["id": "register", "kind": "register", "path": "data/register", "read_by": ["lookup"]]]
        let g2 = try codec.graph(from: JSONSerialization.data(withJSONObject: o2))
        XCTAssertNil(g2.block("register")?.properties[RecipeCodec.missingReaders])
    }
}

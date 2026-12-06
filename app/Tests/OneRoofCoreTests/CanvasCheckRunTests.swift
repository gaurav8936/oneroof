import XCTest
@testable import OneRoofCore

/// LAB-2604 · LAB-2605 · LAB-2606 · V2 F2 · Around the checks: the team registry (migrated reviewers), one check list
/// for the loader, the file rules and the CLI, fixes as single undo steps with a diff preview, project file fixes, and
/// the 50 ms budget on the 200-block graph.
final class CanvasCheckRunTests: XCTestCase {
    static var reference: String { ReferenceManifestTests.reference }
    var tmp: String!

    override func setUpWithError() throws {
        tmp = NSTemporaryDirectory() + "f2-checks-" + UUID().uuidString
    }
    override func tearDown() { try? FileManager.default.removeItem(atPath: tmp) }

    // MARK: Team registry (LAB-2605)

    func testAcmeTeamIsTheReviewersRegister() throws {
        let team = try XCTUnwrap(TeamRegistry.load(project: Self.reference))
        XCTAssertEqual(team.problems, [])
        XCTAssertEqual(team.people.count, 12)
        XCTAssertEqual(team.roles.map(\.id), ["regulatory-root", "obligation-owner", "field-owner", "escalation", "owning-reviewer"])
        let register = try XCTUnwrap(SystemProjectChecks.read(Self.reference, "data/register/reviewers.json")?["reviewers"]?.array)
        XCTAssertEqual(team.reviewersRegister, register, "team.yaml rebuilds the register the engine reads, row for row")
        XCTAssertEqual(team.role("field-owner")?.approvalLimits, ["invoice_usd": 25000], "the customer's approval limit")
    }

    func testEveryAcmeGateResolvesToARoleCard() throws {
        let team = try XCTUnwrap(TeamRegistry.load(project: Self.reference))
        for name in CanvasFixtures.acmeNames {
            for gate in try CanvasFixtures.acme(name).blocks where gate.kind == .gate {
                guard case .role(let card)? = team.resolve(gate.properties["who"]?.string ?? gate.sub ?? "") else { return XCTFail("\(name): \(gate.id)") }
                XCTAssertEqual(card.id, "owning-reviewer")
                XCTAssertFalse(card.people.isEmpty)
            }
        }
    }

    func testTeamProblemsAreFound() throws {
        let v = try JSONValue(data: Data(#"{"team": "t", "roles": [{"id": "a", "people": ["p1", "ghost"]}, {"id": "b", "people": []}], "people": [{"id": "p1", "name": "P", "escalates_to": "nobody"}, {"id": "p2", "name": "Q", "role": "zz"}]}"#.utf8))
        let p = try TeamRegistry.parse(v).problems
        XCTAssertEqual(p, ["p1 escalates to nobody, who is not on the team", "p2 sits in no role card", "p2's role zz is not a role card",
                           "role card a names ghost, who is not on the team", "role card b has nobody in it"])
        XCTAssertThrowsError(try TeamRegistry.parse(.object(["format": .number(9)])))
    }

    // MARK: One list (LAB-2604)

    func testTheLoaderTheFileRulesAndTheCanvasRunTheSameList() throws {
        // The loader: SystemProjectChecks grows a "Checks" place from the same list; Acme is clean in it.
        let all = SystemProjectChecks.checkAll(Self.reference)
        let checks = try XCTUnwrap(all.first { $0.place == "Checks" })
        XCTAssertTrue(checks.findings.allSatisfy(\.ok), "\(checks.findings)")
        XCTAssertTrue(checks.findings.first?.message.hasPrefix("canvas checks R0, C1, C2") ?? false)
        // The file rules: R0 is RecipeV2.problems, on the graph the codec loads (what the canvas and the CLI check).
        let ctx = CheckContext.load(project: Self.reference)
        for f in GraphRoundTripTests.recipeFiles {
            let r = try RecipeV2.parse(try String(contentsOf: f, encoding: .utf8))
            let g = try RecipeCodec().graph(from: Data(contentsOf: f))
            XCTAssertEqual(CanvasChecks.run(g, ctx).filter { $0.check == "R0" }.map(\.message), r.problems, f.lastPathComponent)
            XCTAssertEqual(r.checkProblems(ctx).filter { $0.check == "R0" }.map(\.message), r.problems, f.lastPathComponent)
        }
        // A broken recipe shows the same R0 rules as RecipeV2.problems, next to the canvas checks.
        var broken = RecipesV2.docketChangeToAction
        broken.stages.append(RecipeStageV2(id: "lonely", role: "nobody"))
        let p = broken.checkProblems()
        XCTAssertEqual(p.filter { $0.check == "R0" }.map(\.message).sorted(), broken.problems.sorted())
        XCTAssertTrue(p.contains { $0.check == "C10" && $0.blocks == ["lonely"] })
    }

    func testBuiltInBuilderRecipesRunEveryCheck() {
        for r in RecipesV2.builtIn {
            let p = r.checkProblems()
            XCTAssertEqual(p.filter { $0.check == "R0" }.map(\.message).sorted(), r.problems.sorted(), r.id)
        }
    }

    func testTheCLIReportIsStableJSON() throws {
        let a = ProjectCheck.run(project: Self.reference), b = ProjectCheck.run(project: Self.reference)
        XCTAssertEqual(a.jsonText, b.jsonText)
        let v = try JSONValue(data: Data(a.jsonText.utf8))
        XCTAssertEqual(v["ok"], .bool(true))
        XCTAssertEqual(v["recipes"]?.array.map { $0["summary"]?.string }, ["● Ready · 0 problems", "● Ready · 0 problems", "● Ready · 0 problems"])
        XCTAssertEqual(v["checks"]?.array.count, 18)
    }

    // MARK: Fixes (LAB-2606)

    /// Acme's docket with two things a safe fix mends: an unread output (C7) and a floating model (C11).
    func brokenDocket() throws -> (Graph, CheckContext) {
        var g = try CanvasFixtures.docket()
        g.blocks[g.blocks.firstIndex { $0.id == "mapper" }!].properties["recorded_only"] = nil
        var ctx = CheckContext.load(project: Self.reference)
        ctx.registry.models[ctx.registry.models.firstIndex { $0.id == "claude-haiku-4-5" }!].versions = ["20251001"]
        // Scenarios H3: Acme's package pins every model; unpin Haiku there so its bare id floats, as before.
        if case .object(var pkg)? = ctx.package, case .object(var pins)? = pkg["models"] {
            pins["claude-haiku-4-5"] = nil; pkg["models"] = .object(pins); ctx.package = .object(pkg)
        }
        return (g, ctx)
    }

    func testFixAllSafeIsOneUndoStep() throws {
        let (g, ctx) = try brokenDocket()
        let e = GraphEditor(graph: g, layout: TidyLayout().layout(g))
        XCTAssertEqual(Set(CanvasChecks.run(e.graph, ctx).map(\.check)), ["C7", "C11"])
        let applied = try e.applyAllSafe(ctx)
        XCTAssertEqual(applied.map(\.id).sorted(), ["C11.pin.interpreter", "C7.recorded.mapper.unmapped"])
        XCTAssertEqual(CanvasChecks.run(e.graph, ctx), [])
        XCTAssertEqual(e.undoManager.undoActionName, "Fix all safe (2)")
        XCTAssertEqual(e.undoDepth, 1)
        e.undo()
        XCTAssertEqual(e.graph, g, "one undo gives back the graph before the fixes")
        e.redo()
        XCTAssertEqual(CanvasChecks.run(e.graph, ctx), [])
    }

    func testEachFixIsOneUndoStep() throws {
        let (g, ctx) = try brokenDocket()
        let e = GraphEditor(graph: g, layout: TidyLayout().layout(g))
        for p in CanvasChecks.run(g, ctx) {
            let fix = try XCTUnwrap(p.fixes.first { $0.isGraphFix }, p.id)
            let before = e.graph
            try e.apply(fix)
            XCTAssertEqual(e.undoManager.undoActionName, "Fix: \(fix.title)")
            XCTAssertFalse(CanvasChecks.run(e.graph, ctx).contains { $0.id == p.id })
            e.undo()
            XCTAssertEqual(e.graph, before)
        }
        // A fix that adds a block places it (Tidy) in the same step.
        let lm = Block(id: "reader", kind: .lm, typeRef: TypeRef(.role, "reader", inputs: ["document"], outputs: ["fields"]), label: "reader")
        let erp = Block(id: "erp", kind: .write, typeRef: TypeRef(.write, "erp", inputs: ["fields"]), label: "ERP")
        let lmWrite = Graph(blocks: [lm, erp], wires: [GraphWire(id: "reader>erp", from: PortRef("reader", "fields"), to: PortRef("erp", "fields"))],
                            roles: [GraphRole(id: "reader", by: "model", model: "m")])
        let w = GraphEditor(graph: lmWrite, layout: TidyLayout().layout(lmWrite))
        let fix = try XCTUnwrap(C5LMValueReachesAWriteOnlyThroughAVerifier().run(lmWrite, CheckContext()).first?.fixes.first)
        try w.apply(fix)
        XCTAssertNotNil(w.layout.positions["verifier"])
        XCTAssertEqual(w.undoDepth, 1)
    }

    func testTheFixPreviewShowsTheFileLines() throws {
        let (g, ctx) = try brokenDocket()
        let url = GraphRoundTripTests.recipesDir.appendingPathComponent("docket-change-to-action.yaml")
        let original = try Data(contentsOf: url)
        // The broken graph written over the reference file drops the recorded_only lines; the fixes put them back.
        let brokenFile = try RecipeCodec().file(from: g, preserving: original)
        let (next, applied) = CanvasFixes.allSafe(g, ctx)
        let pv = CanvasFixes.preview(from: g, to: next, titles: applied.map(\.title), original: brokenFile)
        XCTAssertEqual(pv.fixes.count, 2)
        XCTAssertTrue(pv.blocksAdded.isEmpty && pv.wiresAdded.isEmpty)
        let added = pv.lines.filter { $0.kind == .added }.map { $0.text.trimmingCharacters(in: .whitespaces) }
        XCTAssertTrue(added.contains { $0.contains("\"recorded_only\"") }, "\(pv.lines)")
        XCTAssertTrue(added.contains { $0.contains("claude-haiku-4-5@20251001") }, "\(pv.lines)")
        XCTAssertTrue(pv.lines.contains { $0.kind == .removed && $0.text.contains("\"claude-haiku-4-5\"") })
        XCTAssertTrue(CanvasFixes.preview([], on: g, original: brokenFile).isEmpty)
    }

    func testAProjectFixEditsOnlyItsKey() throws {
        _ = try SystemProjectChecks.copyProject(from: Self.reference, to: tmp)
        try FileManager.default.createDirectory(atPath: tmp + "/ship", withIntermediateDirectories: true)
        let envs = """
        {
          "environments": [
            {"id": "emulator", "kind": "emulator", "promotes_to": ["staging"]},
            {"id": "staging", "kind": "staging", "promotes_to": ["prod"]},
            {"id": "prod", "kind": "prod", "rollback": "previous-freight"}
          ]
        }

        """
        try envs.write(toFile: tmp + "/ship/environments.yaml", atomically: true, encoding: .utf8)
        let r = ProjectCheck.run(project: tmp)
        let p = try XCTUnwrap(r.projectProblems.first { $0.check == "C15" })
        XCTAssertEqual(p.message, "staging is promoted into but has no rollback path")
        XCTAssertFalse(r.ok)
        try ProjectFixes.apply(try XCTUnwrap(p.fixes.first), project: tmp)
        XCTAssertTrue(ProjectCheck.run(project: tmp).ok)
        let after = try String(contentsOfFile: tmp + "/ship/environments.yaml", encoding: .utf8)
        XCTAssertTrue(after.contains(#""rollback": "previous-freight""#))
        // Every other key keeps its value and order (a JSON-syntax file is rewritten in the writer's two-space form).
        let v = try JSONValue(data: Data(after.utf8))
        XCTAssertEqual(v["environments"]?[0], try JSONValue(data: Data(#"{"id": "emulator", "kind": "emulator", "promotes_to": ["staging"]}"#.utf8)))
        XCTAssertEqual(v["environments"]?[2]?["rollback"], .string("previous-freight"))
        XCTAssertLessThan(after.range(of: #""id": "staging""#)!.lowerBound, after.range(of: #""rollback": "previous-freight""#)!.lowerBound)
        XCTAssertThrowsError(try ProjectFixes.apply(Fix(id: "x", title: "x", safe: true, action: .advice), project: tmp))
    }

    // MARK: Performance (§ 8: under 50 ms on every edit)

    func testChecksRunUnder50msOnThe200BlockGraph() throws {
        let g = CanvasFixtures.synthetic()
        XCTAssertEqual(g.blocks.count, 200); XCTAssertEqual(g.wires.count, 300)
        let ctx = CheckContext.load(project: Self.reference)
        _ = CanvasChecks.run(g, ctx)   // warm
        var times: [Double] = []
        var perCheck: [String: [Double]] = [:]
        for _ in 0..<7 {
            let t0 = Date()
            _ = CanvasChecks.run(g, ctx)
            times.append(Date().timeIntervalSince(t0) * 1000)
            for c in CanvasChecks.standard {
                let t1 = Date(); _ = c.run(g, ctx)
                perCheck[c.id, default: []].append(Date().timeIntervalSince(t1) * 1000)
            }
        }
        let median = times.sorted()[times.count / 2]
        let lines = ["all checks on 200 blocks / 300 wires: median \(String(format: "%.2f", median)) ms (runs: \(times.map { String(format: "%.1f", $0) }.joined(separator: ", ")))"]
            + CanvasChecks.ids.map { id in "  \(id): \(String(format: "%.2f", perCheck[id]!.sorted()[3])) ms" }
        try lines.joined(separator: "\n").write(to: CanvasFixtures.artifacts.appendingPathComponent("check-perf.txt"), atomically: true, encoding: .utf8)
        print(lines.joined(separator: "\n"))
        XCTAssertLessThan(median, 50, lines.joined(separator: "\n"))
    }
}

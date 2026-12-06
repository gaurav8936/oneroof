import XCTest
@testable import OneRoofCore

/// LAB-2525 / LAB-2628 / LAB-2629 · V2 F7 · The pure part of In flight and the system map: where emulator cases and
/// Factory runs sit, a gate answered through the source moves them on (the emulator's `decide()`, the Factory's
/// `answerGate`), the stage tiles, the fingerprint an idle poll reads; the system map's ids (intake = F4a's trace ids),
/// collapsed recipes, zones written to the owner's sidecar, and the data boundary.
final class InFlightTests: XCTestCase {
    static var reference: String {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("references/acme-2015").path
    }
    private var tmp: String!
    override func setUp() {
        tmp = NSTemporaryDirectory() + "inflight-" + UUID().uuidString.prefix(8)
        try? FileManager.default.createDirectory(atPath: tmp, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(atPath: tmp) }

    func writableCopy() throws -> String {
        let p = tmp + "/acme"
        try FileManager.default.copyItem(atPath: Self.reference, toPath: p)
        let sys = p + "/system.yaml"
        let text = try String(contentsOfFile: sys, encoding: .utf8).replacingOccurrences(of: "\"read_only\": true", with: "\"read_only\": false")
        try text.write(toFile: sys, atomically: true, encoding: .utf8)
        return p
    }

    static func sample(_ id: String, in project: SystemProject) -> JSONValue {
        guard case .object(var o) = project.requests.first(where: { $0["id"]?.string == id }) ?? .null else { return .null }
        o["expected"] = nil; o["teaches"] = nil
        return .object(o)
    }

    static func graphs(_ p: SystemProject) throws -> [String: Graph] {
        Dictionary(try SystemMap.load(project: p).recipes.map { ($0.id, $0.graph) }, uniquingKeysWith: { a, _ in a })
    }

    // MARK: The emulator's case store

    func testEmulatorCasesMoveFromQueuedToTheGateAndOffTheCanvasAfterApprove() throws {
        let p = try SystemProject.load(Self.reference, readOnly: true)
        let e = EmulatorEngine(project: p, stateDir: nil)
        let src = RuntimeCaseSource(engine: e, graphs: try Self.graphs(p))
        XCTAssertEqual(src.fingerprint(), "empty")
        XCTAssertTrue(try src.snapshot().cases.isEmpty)

        let a = e.call("POST", "/intake", Self.sample("r01", in: p))
        let cid = try XCTUnwrap(a["case_id"]?.string)
        let f1 = src.fingerprint()
        XCTAssertNotEqual(f1, "empty", "an intake changes the fingerprint")
        var c = try XCTUnwrap(try src.snapshot().cases.first)
        XCTAssertEqual(c.id, cid)
        XCTAssertEqual(c.label, InFlightFormat.caseLabel(cid))
        XCTAssertTrue(c.label.hasPrefix("C-"))
        XCTAssertEqual(c.recipe, "docket-change-to-action")
        XCTAssertEqual(c.block, "cutter", "a routed case waits at the recipe's first stage")
        XCTAssertNil(c.gate)
        XCTAssertEqual(src.fingerprint(), f1, "nothing happened: the same fingerprint")

        _ = e.call("POST", "/cases/\(cid)/run")
        c = try XCTUnwrap(try src.snapshot().cases.first)
        XCTAssertEqual(c.block, "review")
        XCTAssertEqual(c.gate, "review")
        XCTAssertEqual(c.answers.first, "approve")
        XCTAssertTrue(c.waitsOnPerson)
        XCTAssertNotNil(c.budgetUsed, "the docket recipe has a budget frame")
        XCTAssertTrue(c.shows.contains { $0.name == "Queue" })

        try src.answer(caseId: cid, gate: "review", answer: "approve", note: "warrant reads right", reviewer: "rev-acme-gc-reg")
        let after = try src.snapshot()
        XCTAssertTrue(after.cases.isEmpty, "approve continued the recipe to its finish: nothing left in flight")
        XCTAssertEqual(e.call("GET", "/cases/\(cid)")["state"]?.string, "approved")
        XCTAssertTrue(after.spans.contains { $0.block == "review" }, "the wait at the gate becomes a span")
        XCTAssertTrue(after.spans.contains { $0.block == "matcher" })
        XCTAssertThrowsError(try src.answer(caseId: cid, gate: "review", answer: "change", note: nil, reviewer: "x"), "the emulator takes only its four decisions")
    }

    func testAPersonCaseSitsAtIntakeAndARefusedOneIsNotInFlight() throws {
        let p = try SystemProject.load(Self.reference, readOnly: true)
        let e = EmulatorEngine(project: p, stateDir: nil)
        let src = RuntimeCaseSource(engine: e, graphs: try Self.graphs(p))
        _ = e.call("POST", "/intake", Self.sample("r09", in: p))   // bank details change → a person
        _ = e.call("POST", "/intake", Self.sample("r10", in: p))   // a payment → refused
        let s = try src.snapshot()
        XCTAssertEqual(s.cases.count, 1)
        XCTAssertEqual(s.cases.first?.block, SystemMap.person, "held at intake, whatever recipe its use case names")
    }

    // MARK: The Factory's builder runs

    func testAFactoryRunAtTheSpecGateIsApprovedAndMovesToBuild() throws {
        let r = RecipesV2.buildAndCheck
        let task = FactoryTask(ticket: "LAB-2424", title: "Rev and up wire directions", doneWhen: "a test per direction", repoPath: "/r")
        let (c, info) = FactoryRunnerV2.compile(r, task: task, worktree: "/w", runDir: tmp)
        var run = FactoryRun(recipe: r, task: task, objectiveId: "o", worktree: "/w", branch: "wt/factory/x")
        run.v2 = info; run.status = .running
        try #"{"scope": "large", "done_when": "a test per direction", "plan": "two files"}"#.write(toFile: "\(tmp!)/triage.outputs.json", atomically: true, encoding: .utf8)
        var o = Objective(title: "t"); o.plan = c.plan; o.status = .done; o.stepResults["triage"] = StepResult(ok: true, text: "ok")
        XCTAssertEqual(FactoryRunnerV2.decide(&run, recipe: r, objective: o, runDir: tmp), .gate("spec_gate"))

        var runs = [run]
        let dir = tmp!
        let src = FactoryRunSource(runs: { runs }, recipes: { [r] }) { id, gate, answer in
            guard let i = runs.firstIndex(where: { $0.id == id }) else { return }
            _ = FactoryRunnerV2.answerGate(&runs[i], recipe: r, answer: answer, runDir: dir)
        }
        let f0 = src.fingerprint()
        var s = try src.snapshot()
        let k = try XCTUnwrap(s.cases.first)
        XCTAssertEqual(k.label, "LAB-2424")
        XCTAssertEqual(k.block, "spec_gate")
        XCTAssertEqual(k.answers, ["approve", "change", "cancel"])
        XCTAssertEqual(k.asks, "owner")
        XCTAssertEqual(k.shows.first, .init("triage.scope", "large"))
        XCTAssertEqual(s.waiting().map(\.id), [run.id])
        XCTAssertThrowsError(try src.answer(caseId: run.id, gate: "build", answer: "approve", note: nil, reviewer: "owner"))

        try src.answer(caseId: run.id, gate: "spec_gate", answer: "approve", note: nil, reviewer: "owner")
        XCTAssertNotEqual(src.fingerprint(), f0)
        s = try src.snapshot()
        XCTAssertEqual(s.cases.first?.block, "build", "the token moves on to the maker")
        XCTAssertNil(s.cases.first?.gate)
        XCTAssertTrue(s.spans.contains { $0.block == "spec_gate" }, "the gate's wait is a finished span")
    }

    func testTilesCountCasesAndTakeTheMedianTimeInStage() throws {
        let g = try RecipeCodec().graph(from: Data(RecipesV2.buildAndCheck.json.utf8))
        let cases = [InFlightCase(id: "a", label: "A", recipe: "build-and-check", block: "spec_gate", gate: "spec_gate", answers: ["approve"], state: "w", origin: .factory),
                     InFlightCase(id: "b", label: "B", recipe: "build-and-check", block: "build", state: "r", origin: .factory),
                     InFlightCase(id: "c", label: "C", recipe: "build-and-check", block: "build", state: "r", origin: .factory)]
        let spans = [InFlightSpan(recipe: nil, block: "triage", minutes: 4), InFlightSpan(recipe: nil, block: "triage", minutes: 8),
                     InFlightSpan(recipe: nil, block: "build", minutes: 38)]
        let tiles = InFlightTiles.of(g, cases: cases, spans: spans, place: { $0.block }, spanBlock: { $0.block })
        XCTAssertEqual(tiles.map(\.block), ["triage", "spec_gate", "build", "check", "finish"], "stages, the gate and the finish line, in reading order; no end")
        XCTAssertEqual(tiles.first { $0.block == "build" }?.count, 2)
        XCTAssertEqual(tiles.first { $0.block == "triage" }?.medianMinutes, 6)
        XCTAssertEqual(tiles.first { $0.block == "triage" }?.medianText, "median 6 min")
        XCTAssertEqual(tiles.first { $0.block == "check" }?.medianText, "median —")
        XCTAssertTrue(tiles.first { $0.block == "spec_gate" }?.isGate == true)
        XCTAssertEqual(InFlightFormat.minutes(130), "2 h 10 m")
    }

    func testBudgetUsedIsTheLargerShareAndTheTokenCarriesTheRound() {
        let c = InFlightCase(id: "x", label: "LAB-2453", recipe: "r", block: "build", round: 2, dollars: 6, budgetDollars: 15, minutes: 45,
                             budgetMinutes: 90, state: "running", origin: .factory)
        XCTAssertEqual(c.token, "LAB-2453 · r2")
        XCTAssertEqual(c.budgetUsed, 0.5)
        XCTAssertEqual(c.budgetLine, "50 % of the budget ($6.00 of $15)")
    }

    // MARK: The system map

    func testIntakeBlockIdsAreTheTraceIdsSoRehearseAndReplayLightIntake() throws {
        let p = try SystemProject.load(Self.reference, readOnly: true)
        let g = try SystemMap.load(project: p).graph()
        let e = EmulatorEngine(project: p, stateDir: nil)
        let cid = try XCTUnwrap(e.call("POST", "/intake", Self.sample("r01", in: p))["case_id"]?.string)
        _ = e.call("POST", "/cases/\(cid)/run")
        let trace = e.call("GET", "/emulator/trace/\(cid)")
        let ids = (trace["steps"]?.array ?? []).compactMap { $0["block_id"]?.string }
        XCTAssertTrue(ids.contains("intake.input_gate"))
        for id in ids {
            let mapped = SystemMap.mapId(traceBlock: id, recipe: "docket-change-to-action")
            XCTAssertNotNil(g.block(mapped), "trace step \(id) lights \(mapped) on the map")
        }
        for (a, b) in [("intake.schema", "intake.input_gate"), ("intake.allowed", "intake.decision")] {
            XCTAssertTrue(g.wires.contains { $0.from.block == a && $0.to.block == b })
        }
        XCTAssertEqual(SystemMap.split("docket-change-to-action/matcher").recipe, "docket-change-to-action")
        XCTAssertEqual(SystemMap.split("docket-change-to-action/matcher").block, "matcher")
        XCTAssertNil(SystemMap.split("intake.decision").recipe)
    }

    func testEveryRecipeIsAFrameAndCollapsesToOneBlock() throws {
        let p = try SystemProject.load(Self.reference, readOnly: true)
        let m = try SystemMap.load(project: p)
        XCTAssertEqual(Set(m.recipes.map(\.id)), ["docket-change-to-action", "document-to-record", "obligation-lookup"])
        let g = m.graph()
        for r in m.recipes {
            let f = try XCTUnwrap(g.frame(SystemMap.frameId(r.id)))
            XCTAssertEqual(f.members.count, r.graph.blocks.count)
            XCTAssertTrue(g.wires.contains { $0.from.block == "intake.decision" && SystemMap.split($0.to.block).recipe == r.id }, "intake routes into \(r.id)")
            XCTAssertEqual(g.wires.filter { SystemMap.split($0.from.block).recipe == r.id }.count, r.graph.wires.count)
        }
        let c = m.graph(collapsed: ["docket-change-to-action"])
        XCTAssertNotNil(c.block("recipe:docket-change-to-action"))
        XCTAssertNil(c.block("docket-change-to-action/matcher"))
        XCTAssertNil(c.frame(SystemMap.frameId("docket-change-to-action")))
        XCTAssertTrue(c.wires.contains { $0.to.block == "recipe:docket-change-to-action" })
        XCTAssertEqual(c.blocks.count, g.blocks.count - m.recipe("docket-change-to-action")!.graph.blocks.count + 1)
    }

    func testAZoneIsWrittenToTheOwnersSidecarAndARestrictedZoneShowsEveryFlowOut() throws {
        let root = try writableCopy()
        var m = try SystemMap.load(project: try SystemProject.load(root))
        try m.setZone("docket-change-to-action/matcher", .restricted)
        try m.setZone("docket-change-to-action/guard", .restricted)
        try m.setZone("intake.refinement", .confidential)

        // Written to the owners' sidecars, and read back by a fresh load and by the recipe's own canvas.
        let side = root + "/recipes/docket-change-to-action.layout.json"
        let json = try JSONValue(data: Data(contentsOf: URL(fileURLWithPath: side)))
        let zone = try XCTUnwrap(json["canvas_frames"]?.array.first { $0["id"]?.string == "zone:restricted" })
        XCTAssertEqual(Set(zone["members"]?.strings ?? []), ["matcher", "guard"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: root + "/intake/contract.layout.json"))
        let again = try SystemMap.load(project: try SystemProject.load(root))
        let g = again.graph()
        XCTAssertEqual(SystemMap.zoneClass(of: "docket-change-to-action/matcher", in: g), .restricted)
        XCTAssertEqual(SystemMap.zoneClass(of: "intake.refinement", in: g), .confidential)
        let (rg, _) = try RecipeCodec().load(URL(fileURLWithPath: root + "/recipes/docket-change-to-action.yaml"))
        XCTAssertEqual(CanvasSidecars.merging(try CanvasSidecars.readLayout(definition: URL(fileURLWithPath: root + "/recipes/docket-change-to-action.yaml")).canvasFrames, into: rg)
                        .frames.first { $0.kind == .zone }?.members.sorted(), ["guard", "matcher"])

        // Every wire out of the restricted zone, and only those.
        let inside: Set<BlockID> = ["docket-change-to-action/matcher", "docket-change-to-action/guard"]
        let expected = Set(g.wires.filter { inside.contains($0.from.block) && !inside.contains($0.to.block) }.map(\.id))
        let flows = ZoneBoundary.flows(g)
        XCTAssertFalse(expected.isEmpty)
        XCTAssertEqual(Set(flows.filter { $0.fromClass == .restricted }.map(\.wire)), expected)
        XCTAssertFalse(flows.contains { $0.wire == "docket-change-to-action/matcher>guard" }, "matcher → guard stays inside the zone")
        XCTAssertTrue(flows.allSatisfy { $0.fromClass == .restricted || $0.fromClass == .confidential })
        XCTAssertEqual(flows.first?.fromClass, .restricted, "restricted flows first")
        XCTAssertTrue(flows.contains { $0.from == "intake.refinement" && $0.fromClass == .confidential })
        XCTAssertEqual(ZoneBoundary.flows(g, floor: .restricted).count, expected.count)

        // Out of the zone again: the file drops the empty zone.
        try m.setZone("docket-change-to-action/matcher", nil)
        try m.setZone("docket-change-to-action/guard", nil)
        let cleared = try JSONValue(data: Data(contentsOf: URL(fileURLWithPath: side)))
        XCTAssertNil(cleared["canvas_frames"]?.array.first { $0["id"]?.string == "zone:restricted" })
    }

    func testAReadOnlyReferenceRefusesZones() throws {
        var m = try SystemMap.load(project: try SystemProject.load(Self.reference, readOnly: true))
        XCTAssertTrue(m.readOnly)
        XCTAssertThrowsError(try m.setZone("docket-change-to-action/matcher", .restricted))
        XCTAssertFalse(FileManager.default.fileExists(atPath: Self.reference + "/recipes/docket-change-to-action.layout.json"))
    }

    func testTheEditorLockRefusesStructureButNotMoves() throws {
        let g = try SystemMap.load(project: try SystemProject.load(Self.reference, readOnly: true)).graph()
        let ed = GraphEditor(graph: g, layout: TidyLayout().layout(g, existing: GraphLayout(), scope: .unplaced))
        ed.structureLock = "read-only"
        XCTAssertThrowsError(try ed.removeWire(g.wires[0].id)) { XCTAssertEqual(($0 as? GraphLockedError)?.message, "read-only") }
        ed.remove(["intake.decision"])
        XCTAssertNotNil(ed.graph.block("intake.decision"), "delete is refused")
        let before = ed.layout.positions["intake.decision"]!
        ed.nudge(["intake.decision"], dx: 40, dy: 0)
        XCTAssertEqual(ed.layout.positions["intake.decision"]?.x, CanvasMetrics.snap(before.x + 40), "a move changes only the layout")
        XCTAssertEqual(ed.graph, g)
    }
}

import XCTest
@testable import OneRoofCore

/// LAB-2966–2973 · Agent design: roles and contracts, context packs, the DAG runner, staging, tiered calls, insights,
/// the adjudicator, and the Proposal desk run end to end on the emulator (recorded stand-ins, no model calls).
final class AgentDesignTests: XCTestCase {
    static var repo: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }
    static var example: String { repo.appendingPathComponent("examples/proposal-desk").path }

    func tmp(_ name: String) -> String {
        let d = NSTemporaryDirectory() + "ad-\(name)-\(UUID().uuidString)"
        addTeardownBlock { try? FileManager.default.removeItem(atPath: d) }
        return d
    }

    func project() throws -> SystemProject { try SystemProject.load(Self.example, readOnly: true) }

    // MARK: 2966 · roles and contracts

    func testProposalDeskHasPlannerWorkersAndAdjudicators() throws {
        let p = try project()
        let a = try XCTUnwrap(DesignRun.architecture(p))
        XCTAssertEqual(a.orchestrator?.by, "code")
        XCTAssertEqual(a.planners.map(\.id), ["plan"])
        XCTAssertEqual(Set(a.adjudicators.map(\.id)), ["check", "critique"])
        XCTAssertEqual(Set(a.workers.map(\.id)), ["classify", "extract", "match", "answer", "write", "html", "cover", "route"])
        XCTAssertEqual(a.contract("write")?.fanOutOver, "section_plan", "the writer runs once per planned section")
        XCTAssertEqual(a.gates.map(\.id).sorted(), ["questions", "review"])
        XCTAssertEqual(a.contract("classify")?.escalatesTo, "review")
        XCTAssertEqual(a.problems, [], "\(a.problems)")
    }

    func testContractsCheckShapesAndResults() {
        let c = RoleContract(id: "classify", role: "classifier", kind: .worker, by: "model", agent: "x",
                             inputs: [PortContract(name: "request", type: "request")],
                             outputs: [PortContract(name: "kind", type: "label"), PortContract(name: "result", type: "result", values: ["ok", "escalate"])],
                             budget: RoleBudget(seconds: 10, costUnits: 1, retries: 1), stopRule: "", escalatesTo: "review")
        XCTAssertEqual(c.checkInputs(["request": "hi"]), [])
        XCTAssertEqual(c.checkInputs([:]).map(\.description), ["request: missing"])
        XCTAssertEqual(c.checkOutput(.object(["result": "ok", "outputs": .object(["kind": "renewal"])])), [])
        XCTAssertEqual(c.checkOutput(.object(["result": "ok", "outputs": .object([:])])).map(\.description), ["kind: missing"])
        XCTAssertEqual(c.checkOutput(.object(["result": "ok", "outputs": .object(["kind": 3])])).map(\.description), ["kind: expected label"])
        XCTAssertEqual(c.checkOutput(.object(["result": "maybe"])).first?.port, "result")
        XCTAssertEqual(c.checkOutput(.object(["result": "escalate"])), [], "an escalate may leave outputs empty")
    }

    func testWiringProblemWhenAnInputHasNoProducer() {
        let recipe: JSONValue = .object([
            "recipe": "r", "roles": .object(["a": .object(["by": "model"]), "b": .object(["by": "model"])]),
            "stages": .array([.object(["id": "a", "role": "a", "inputs": .array([.object(["name": "request", "type": "request"])]),
                                       "outputs": .array([.object(["name": "x", "type": "fields"])])]),
                              .object(["id": "b", "role": "b", "inputs": .array([.object(["name": "y", "type": "fields"])]), "outputs": .array([])])]),
        ])
        let a = AgentArchitecture.derive(recipe: recipe)
        XCTAssertTrue(a.problems.contains("b: input \"y\" is produced by no step"), "\(a.problems)")
        XCTAssertTrue(a.problems.contains { $0.hasPrefix("no adjudicator") })
    }

    // MARK: 2968 · the DAG runner

    final class Fixed: DagStepExecutor {
        var seconds: [String: Double]
        var fail: [String: Int] = [:]          // node → attempts that break the contract
        var answers: [String: String] = [:]    // node → result
        var calls: [String] = []
        init(_ s: [String: Double]) { seconds = s }
        func execute(_ node: DagNode, part: DagPart?, attempt: Int, tier: ToolTier?, inputs: [String: JSONValue]) -> StepOutcome {
            calls.append(node.id + (part.map { "#" + $0.id } ?? "") + "@\(attempt)")
            if attempt <= (fail[node.id] ?? 0) { return StepOutcome(result: "ok", outputs: [:], seconds: 1, tier: tier ?? .l2) }
            var outs: [String: JSONValue] = ["\(node.id)_out": .string(node.id)]
            if node.id == "plan" { outs["parts"] = .array([.object(["id": "a"]), .object(["id": "b"]), .object(["id": "c"])]) }
            if let p = part { outs["piece"] = .array([.string(p.id)]) }
            return StepOutcome(result: answers[node.id] ?? "ok", outputs: outs, seconds: seconds[node.id] ?? 1, costUnits: 1, l3CostUnits: 3, tier: tier ?? .l2)
        }
    }

    func diamond() -> DagPlan {
        DagPlan(nodes: [DagNode(id: "a"), DagNode(id: "b", after: ["a"]), DagNode(id: "c", after: ["a"]), DagNode(id: "d", after: ["b", "c"])], maxParallel: 3)
    }

    func testDiamondRunsSideBySideAndJoins() {
        let ex = Fixed(["a": 2, "b": 5, "c": 3, "d": 1])
        let r = DagRunner(plan: diamond(), executor: ex).run(request: "req")
        XCTAssertEqual(r.status, "done")
        XCTAssertEqual(r.wallSeconds, 8, "a 2 + max(b 5, c 3) + d 1")
        XCTAssertEqual(r.serialSeconds, 11)
        XCTAssertEqual(diamond().shape, .dag)
        XCTAssertEqual(diamond().levels!, [["a"], ["b", "c"], ["d"]])
        let dStart = r.events.first { $0.node == "d" && $0.kind == "start" }!.at
        XCTAssertEqual(dStart, 7, "d waits for both")
        // Deterministic: the same run twice gives the same events.
        XCTAssertEqual(DagRunner(plan: diamond(), executor: Fixed(["a": 2, "b": 5, "c": 3, "d": 1])).run(request: "req").events, r.events)
    }

    func testMaxParallelOneIsSerial() {
        var p = diamond(); p.maxParallel = 1
        let r = DagRunner(plan: p, executor: Fixed(["a": 2, "b": 5, "c": 3, "d": 1])).run(request: "req")
        XCTAssertEqual(r.wallSeconds, r.serialSeconds)
    }

    func testFanOutOverAPlannersScopeAndJoinInOrder() {
        let plan = DagPlan(nodes: [DagNode(id: "plan", kind: .planner), DagNode(id: "write", after: ["plan"], fanOutOver: "parts"),
                                   DagNode(id: "html", after: ["write"])], maxParallel: 2)
        let ex = Fixed(["plan": 1, "write": 4, "html": 1])
        let r = DagRunner(plan: plan, executor: ex).run(request: "req")
        XCTAssertEqual(r.status, "done")
        XCTAssertEqual(r.nodes["write"]?.parts, 3)
        XCTAssertEqual(r.outputs["piece"], .array(["a", "b", "c"]), "joined in plan order")
        XCTAssertEqual(r.wallSeconds, 1 + 8 + 1, "3 parts of 4 s on 2 lanes take 8 s")
        XCTAssertTrue(r.events.contains { $0.kind == "fanout" && $0.detail.hasPrefix("3 parts") })
        XCTAssertTrue(r.events.contains { $0.kind == "join" })
        XCTAssertEqual(plan.shape, .dag)
    }

    func contract(_ id: String, out: String) -> RoleContract {
        RoleContract(id: id, role: id, kind: .worker, by: "model", agent: id,
                     outputs: [PortContract(name: out, type: "label"), PortContract(name: "result", type: "result", values: ["ok", "escalate"])],
                     budget: RoleBudget(seconds: 10, costUnits: 10, retries: 1), stopRule: "", escalatesTo: "review")
    }

    func testABrokenContractRetriesOneTierUpThenEscalates() {
        let plan = DagPlan(nodes: [DagNode(id: "a", budget: RoleBudget(seconds: 10, costUnits: 10, retries: 1)), DagNode(id: "b", after: ["a"])])
        let ex = Fixed([:]); ex.fail = ["a": 1]
        let r = DagRunner(plan: plan, executor: ex, contracts: ["a": contract("a", out: "a_out")]).run(request: "req")
        XCTAssertEqual(r.status, "done")
        XCTAssertEqual(ex.calls, ["a@1", "a@2", "b@1"])
        XCTAssertTrue(r.events.contains { $0.kind == "climb" && $0.detail.hasPrefix("L2 → L3") }, "\(r.events)")
        XCTAssertEqual(r.nodes["a"]?.tier, .l3)

        let ex2 = Fixed([:]); ex2.fail = ["a": 5]
        let r2 = DagRunner(plan: plan, executor: ex2, contracts: ["a": contract("a", out: "a_out")]).run(request: "req")
        XCTAssertEqual(r2.status, "escalated")
        XCTAssertEqual(r2.stoppedAt, "a")
        XCTAssertEqual(r2.nodes["b"]?.status, .skipped)
    }

    func testEscalateStopsUnlessThePlanCarriesOn() {
        let plan = DagPlan(nodes: [DagNode(id: "a"), DagNode(id: "b", after: ["a"])])
        let ex = Fixed([:]); ex.answers = ["a": "escalate"]
        XCTAssertEqual(DagRunner(plan: plan, executor: ex).run(request: "r").status, "escalated")
        let carry = DagPlan(nodes: [DagNode(id: "a", continueOn: ["escalate"]), DagNode(id: "b", after: ["a"])])
        let ex2 = Fixed([:]); ex2.answers = ["a": "escalate"]
        XCTAssertEqual(DagRunner(plan: carry, executor: ex2).run(request: "r").status, "done")
    }

    func testRunBudgetStopsNewSteps() {
        var p = diamond(); p.runBudget = RoleBudget(seconds: 100, costUnits: 1, retries: 0)
        let r = DagRunner(plan: p, executor: Fixed([:])).run(request: "r")
        XCTAssertEqual(r.status, "budget")
        XCTAssertEqual(r.nodes["d"]?.status, .skipped)
    }

    func testResumeSkipsTheCheckpointsSteps() {
        let first = DagRunner(plan: diamond(), executor: Fixed([:])).run(request: "r")
        var cp = first.checkpoint
        cp.done["d"] = nil
        let ex = Fixed([:])
        let r = DagRunner(plan: diamond(), executor: ex).run(request: "r", resume: cp)
        XCTAssertEqual(ex.calls, ["d@1"])
        XCTAssertEqual(r.nodes["a"]?.status, .resumed)
        XCTAssertEqual(r.status, "done")
    }

    func testShapes() {
        XCTAssertEqual(DagPlan(nodes: [DagNode(id: "a"), DagNode(id: "b", after: ["a"])]).shape, .pipeline)
        XCTAssertEqual(DagPlan(nodes: [DagNode(id: "a")], backEdges: ["b>a"]).shape, .loop)
        XCTAssertEqual(DagPlan(nodes: [DagNode(id: "a", after: ["b"]), DagNode(id: "b", after: ["a"])]).problems, ["the steps form a cycle"])
    }

    func testProposalDeskPlanIsADagWithAJoinAndAFanOut() throws {
        let p = try project()
        let r = try XCTUnwrap(DesignRun.recipe(p))
        let plan = DagPlan.from(recipe: r, architecture: AgentArchitecture.derive(recipe: r, agents: p.agents, models: p.models))
        XCTAssertEqual(plan.shape, .dag)
        XCTAssertEqual(plan.node("match")?.after, ["classify", "extract"])
        XCTAssertEqual(plan.levels?.first, ["classify", "extract"])
        XCTAssertEqual(plan.node("critique")?.continueOn, ["escalate"])
        XCTAssertEqual(plan.problems, [])
    }

    // MARK: 2967 · packs · 2969 · staging

    func testPackVersionChangesWithContentAndPinnedComesFirst() {
        let c = RoleContract(id: "w", role: "w", kind: .worker, by: "model", agent: "w", inputs: [PortContract(name: "facts", type: "fields")],
                             budget: RoleBudget(seconds: 1, costUnits: 1, retries: 0), stopRule: "", escalatesTo: "")
        let agent: JSONValue = .object(["instructions": "Write.", "tools_context": .array(["data/list.yaml"])])
        var list = Data("a: 1".utf8)
        let ref = StagedRef(ref: "ref:abc", bytes: 400, dataClass: "confidential", producedBy: "extract")
        let p1 = ContextPacks.build(contract: c, agent: agent, files: { _ in list }, staged: { $0 == "facts" ? ref : nil })
        XCTAssertEqual(p1.items.map(\.kind), ["instructions", "file", "staged"], "pinned first, by name")
        XCTAssertEqual(p1.items.last?.freshness, .run)
        XCTAssertEqual(p1.byReference.count, 1)
        XCTAssertEqual(p1.cacheablePrefixTokens, p1.tokens - 100)
        list = Data("a: 2".utf8)
        let p2 = ContextPacks.build(contract: c, agent: agent, files: { _ in list }, staged: { $0 == "facts" ? ref : nil })
        XCTAssertNotEqual(p1.version, p2.version, "a changed file makes a new pack version")
        var cache = PackCache()
        cache.store(step: "w", pack: p1, inputHash: "h", answer: .object(["result": "ok"]), now: 0)
        XCTAssertEqual(cache.lookup(step: "w", packVersion: p1.version, inputHash: "h", now: 5), .hit(.object(["result": "ok"])))
        XCTAssertEqual(cache.lookup(step: "w", packVersion: p2.version, inputHash: "h", now: 5), .miss)
    }

    func testStagingWritesOnceByReferenceAndEnforcesDataClass() throws {
        let s = RunStaging(root: tmp("stage"))
        let r1 = try s.stage(port: "facts", .object(["a": 1]), dataClass: "restricted", producedBy: "extract")
        let r2 = try s.stage(port: "facts", .object(["a": 1]), dataClass: "restricted", producedBy: "extract")
        XCTAssertEqual(r1.ref, r2.ref, "the same value is stored once")
        try s.writeOnce("outputs/x.txt", Data("a".utf8))
        XCTAssertNoThrow(try s.writeOnce("outputs/x.txt", Data("a".utf8)))
        XCTAssertThrowsError(try s.writeOnce("outputs/x.txt", Data("b".utf8)))
        XCTAssertThrowsError(try s.read(port: "facts", by: "writer", allowed: ["public", "confidential"]))
        XCTAssertNotNil(try s.read(port: "facts", by: "auditor", allowed: ["restricted"]))
        XCTAssertEqual(s.load(r1), .object(["a": 1]))
    }

    // MARK: 2970 · 2971 · tiers and insights

    func call(_ run: String, _ tool: String, tier: ToolTier, from: ToolTier? = nil, at: Double = 0, s: Double = 1, ok: Bool = true, used: Bool = true,
              hash: String = "h", cost: Double = 1, mode: String = "recorded") -> ToolCallRecord {
        ToolCallRecord(id: UUID().uuidString, runId: run, step: tool, tool: tool, tier: tier, escalatedFrom: from, at: at, seconds: s, tokens: 100,
                       costUnits: cost, l3CostUnits: 3, ok: ok, resultBytes: 10, resultUsed: used, error: ok ? nil : "broke", inputHash: hash, mode: mode)
    }

    func testTierSavingsAgainstAllL3() {
        let s = TierSavings.of([call("r", "a", tier: .l1, cost: 0), call("r", "b", tier: .l2, cost: 1), call("r", "c", tier: .l3, from: .l2, cost: 3)])
        XCTAssertEqual(s.total, 3)
        XCTAssertEqual(s.escalations, 1)
        XCTAssertEqual(s.costUnits, 4)
        XCTAssertEqual(s.l3CostUnits, 9)
        XCTAssertEqual(s.savedFraction, 5.0 / 9.0, accuracy: 0.001)
        XCTAssertEqual(TierLadder.start(by: "code", costTier: nil, cached: false), .l1)
        XCTAssertEqual(TierLadder.start(by: "model", costTier: "low", cached: false), .l2)
        XCTAssertEqual(TierLadder.start(by: "model", costTier: "medium", cached: false), .l3)
        XCTAssertEqual(TierLadder.start(by: "model", costTier: "medium", cached: true), .l1)
        XCTAssertNil(TierLadder.climb(from: .l3))
    }

    func testInsightsFindWasteAndFailureSignatures() {
        let calls = [
            call("r1", "lookup", tier: .l2, hash: "x"), call("r1", "lookup", tier: .l2, hash: "x"),
            call("r1", "writer", tier: .l3, s: 90),
            call("r1", "classifier", tier: .l2, at: 1, ok: false), call("r1", "classifier", tier: .l3, from: .l2, at: 2),
            call("r1", "cover", tier: .l2, used: false),
            call("r2", "extract", tier: .l2, hash: "e"), call("r1", "extract", tier: .l2, hash: "e"),
        ]
        let kinds = Set(ToolInsights.of(calls).map { "\($0.kind.rawValue):\($0.tool)" })
        for k in ["repeat:lookup", "slow:writer", "failing:classifier", "sequence:classifier", "climb:classifier", "unused:cover", "cacheable:extract"] {
            XCTAssertTrue(kinds.contains(k), "\(k) in \(kinds)")
        }
        XCTAssertTrue(ToolInsights.of(calls).allSatisfy { !$0.suggestion.isEmpty && !$0.evidence.isEmpty })
    }

    // MARK: 2972 · the adjudicator

    func testAdjudicatorRulesInOrder() {
        let a = Adjudicator()
        XCTAssertEqual(a.decide(AdjudicationCase(id: "1", question: "", step: "write", checks: [CodeCheck(name: "prices", passed: false)])).verdict, .revise)
        XCTAssertEqual(a.decide(AdjudicationCase(id: "2", question: "", step: "write", checks: [CodeCheck(name: "prices", passed: false)], revisedAlready: true)).verdict, .person)
        let dis = a.decide(AdjudicationCase(id: "3", question: "", step: "c", claims: [Claim(source: "x", value: "renewal", confidence: 0.9),
                                                                                       Claim(source: "y", value: "new", confidence: 0.6)]))
        XCTAssertEqual(dis.verdict, .accept); XCTAssertEqual(dis.picked, "renewal"); XCTAssertEqual(dis.rule, "disagreement")
        XCTAssertEqual(a.decide(AdjudicationCase(id: "4", question: "", step: "c", claims: [Claim(source: "x", value: "a", confidence: 0.8),
                                                                                            Claim(source: "y", value: "b", confidence: 0.75)])).verdict, .person)
        XCTAssertEqual(a.decide(AdjudicationCase(id: "5", question: "", step: "c", claims: [Claim(source: "x", value: "a", confidence: 0.9, evidencePasses: false),
                                                                                            Claim(source: "y", value: "b", confidence: 0.5)])).picked, "b")
        XCTAssertEqual(a.decide(AdjudicationCase(id: "6", question: "", step: "w", rubric: ["clarity": 2])).rule, "floor")
        XCTAssertEqual(a.decide(AdjudicationCase(id: "7", question: "", step: "w", rubric: ["clarity": 4], highStakes: true)).rule, "high-stakes")
        XCTAssertEqual(a.decide(AdjudicationCase(id: "8", question: "", step: "w", rubric: ["clarity": 4])).verdict, .accept)
    }

    func testAgreementOnTheSeededDisagreements() throws {
        let d = try XCTUnwrap(FileManager.default.contents(atPath: Self.example + "/agent-design/seeded-disagreements.json"))
        let (m, who) = AdjudicatorAgreement.measure(try JSONValue(data: d))
        XCTAssertGreaterThanOrEqual(m.total, 10)
        XCTAssertFalse(who.isEmpty)
        XCTAssertGreaterThanOrEqual(m.rate, 0.8, "misses: \(m.misses)")
    }

    // MARK: 2973 · the Proposal desk end to end

    func testProposalDeskRunsAsADagOnTheEmulator() throws {
        let p = try project()
        let base = tmp("runs")
        let r = try DesignRun.run(project: p, options: DesignRunOptions(requestId: "p01", base: base, runId: "t1"))
        XCTAssertEqual(r.result.status, "done", "\(r.result.stopReason ?? "") \(r.result.events.filter { $0.kind == "contract" || $0.kind == "escalate" })")
        XCTAssertEqual(r.plan.shape, .dag)
        XCTAssertGreaterThan(r.result.nodes["write"]?.parts ?? 0, 1, "the writer fanned out per section")
        XCTAssertLessThan(r.result.wallSeconds, r.result.serialSeconds, "side by side beats one after another")
        XCTAssertNotNil(r.result.outputs["html"]?.string)
        XCTAssertEqual(r.decisions.last?.verdict, .person, "the outbox write is high stakes: a person signs off")
        XCTAssertEqual(r.decisions.last?.rule, "high-stakes")
        XCTAssertTrue(r.labels.contains { $0.contains("not model output") })
        // Staging: the folder layout.
        let fm = FileManager.default
        for f in ["manifest.json", "inputs/request.json", "dag.json", "calls.jsonl", "decisions.jsonl", "steps/plan/output.json", "steps/plan/pack.json", "outputs/html.html"] {
            XCTAssertTrue(fm.fileExists(atPath: r.folder + "/" + f), f)
        }
        XCTAssertGreaterThan(r.staging.fraction, 0.3, "by reference: \(r.staging)")
        XCTAssertLessThan(r.packTokens.withPacks, r.packTokens.without)
        // Tiers: code on L1, haiku on L2, sonnet on L3; savings against all-L3.
        XCTAssertGreaterThan(r.savings.calls[.l1] ?? 0, 0)
        XCTAssertGreaterThan(r.savings.calls[.l2] ?? 0, 0)
        XCTAssertGreaterThan(r.savings.savedFraction, 0)
        XCTAssertEqual(r.cacheHits, 0)
        // Every step records the pack version it used.
        let manifest = try JSONValue(data: try XCTUnwrap(fm.contents(atPath: r.folder + "/manifest.json")))
        XCTAssertNotNil(manifest["packs"]?["plan"]?.string?.hasPrefix("pack:"))

        // The same request again: the model steps come from the cache (L1).
        let again = try DesignRun.run(project: p, options: DesignRunOptions(requestId: "p01", base: base, runId: "t2"))
        XCTAssertGreaterThan(again.cacheHits, 3)
        XCTAssertGreaterThan(again.savings.share(.l1), r.savings.share(.l1))
        XCTAssertEqual(DesignRun.runs(project: p.id, base: base), ["t2", "t1"])
        let all = DesignRun.calls(project: p.id, base: base)
        XCTAssertEqual(all.count, r.calls.count + again.calls.count)
        let found = ToolInsights.of(all)
        XCTAssertEqual(found.map(\.id), ["slow:html-generator"], "two clean runs: only the long HTML step stands out")
    }

    func testSeededFaultClimbsAndTheAdjudicatorDecides() throws {
        let p = try project()
        let r = try DesignRun.run(project: p, options: DesignRunOptions(requestId: "p01", seedFault: true, base: tmp("fault"), runId: "f1"))
        XCTAssertTrue(r.result.events.contains { $0.kind == "climb" && $0.node == "classify" }, "\(r.result.events.prefix(6))")
        XCTAssertEqual(r.result.status, "done")
        XCTAssertEqual(r.savings.escalations, 1)
        let d = try XCTUnwrap(r.decisions.first { $0.caseId.hasSuffix("classify:contract") })
        XCTAssertEqual(d.verdict, .accept, "the retry's answer holds its contract")
        XCTAssertTrue(d.evidence.contains { $0.hasPrefix("first tier:") })
        XCTAssertTrue(r.calls.contains { $0.mode == "seeded fault (fixture)" })
        let ids = Set(ToolInsights.of(r.calls).map(\.id))
        for k in ["failing:request-classifier", "climb:request-classifier", "sequence:request-classifier"] { XCTAssertTrue(ids.contains(k), "\(k) in \(ids)") }
    }

    func testCallsBecomeToolSpans() throws {
        let dir = tmp("spans")
        let tracer = Tracer(store: SpanStore(dir: dir, writer: "test"), source: .studio)
        let sink = SpanToolCallSink(tracer: tracer, runStart: Date(), runId: "r1")
        sink.record(call("r1", "html-generator", tier: .l3, from: .l2, at: 5, s: 20))
        tracer.flush()
        let spans = tracer.store.spans(since: Date().addingTimeInterval(-60))
        XCTAssertEqual(spans.count, 1)
        let sp = try XCTUnwrap(spans.first)
        XCTAssertEqual(sp.name, "execute_tool html-generator")
        XCTAssertEqual(sp[SpanToolCallSink.tierKey], "L3")
        XCTAssertEqual(sp["oneroof.tool.escalated_from"], "L2")
        XCTAssertEqual(sp.duration, 20, accuracy: 0.001)
    }
}

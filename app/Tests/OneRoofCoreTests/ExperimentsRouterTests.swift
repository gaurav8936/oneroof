import XCTest
@testable import OneRoofCore

/// LAB-3007 (Experiments place data) · LAB-3008 (router v0 in Train) · LAB-3009 (the model-router block).
/// The recorded fixture is a real run of examples/proposal-desk/experiments/classify-request.experiment.yaml (OpenRouter,
/// 2026-12-10), compacted; it says so in its experiment.json (`_fixture`).
final class ExperimentsRouterTests: XCTestCase {
    static let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static var fixture: String { repo.appendingPathComponent("app/Tests/Fixtures/experiments/proposal-desk-classify-recorded").path }
    static var proposalDesk: String { repo.appendingPathComponent("examples/proposal-desk").path }

    func tmp() throws -> String {
        let d = NSTemporaryDirectory() + "exp-router-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: d, withIntermediateDirectories: true)
        return d
    }

    // MARK: LAB-3007 · experiment files, runs, the matrix

    func test_LAB3007_proposalDeskExperimentFileIsListed() throws {
        let files = ExperimentCatalog.files(projectRoot: Self.proposalDesk, examples: [], dataDir: try tmp())
        let f = try XCTUnwrap(files.first { $0.id == "proposal-desk-classify" })
        XCTAssertEqual(f.source, "project")
        XCTAssertEqual(f.taskType, "classify")
        XCTAssertEqual(f.stepKey, "request-classifier")
        XCTAssertEqual(f.incumbent, "mistralai/mistral-small-3.2-24b-instruct")
        XCTAssertEqual(f.models.count, 4)
        XCTAssertEqual(f.repeats, 2)
        XCTAssertEqual(f.maxUSD, 0.20)
    }

    func test_LAB3007_recordedRunLoadsAsTheMatrix() throws {
        let run = try XCTUnwrap(ExperimentRun.load(Self.fixture))
        XCTAssertEqual(run.requests.count, 30)
        XCTAssertEqual(run.cells.count, 240)
        XCTAssertEqual(run.expectedCells, 240)
        XCTAssertEqual(run.scoredCount, 240)
        XCTAssertFalse(run.isMock)
        let res = ExperimentResults(run: run)
        XCTAssertEqual(res.models.count, 4)
        XCTAssertEqual(res.matrix.count, 30)
        XCTAssertEqual(res.totals.map(\.cell.n), [60, 60, 60, 60])
        XCTAssertEqual(res.totals.reduce(0) { $0 + $1.cell.passed }, 204, "the runner's own summary: 204 of 240 pass")
        XCTAssertEqual(res.totals.reduce(0) { $0 + $1.cell.invalid }, 0, "every answer in this run was one of the labels")
        let cell = try XCTUnwrap(res.cell("p01", "openai/gpt-oss-120b"))
        XCTAssertEqual(cell.n, 2)
        XCTAssertEqual(res.frontier.first, "meta-llama/llama-3.1-8b-instruct", "the cheapest is on the frontier")
        XCTAssertTrue(res.frontier.contains("openai/gpt-oss-120b"), "the best pass rate is on the frontier")
        XCTAssertFalse(res.frontier.contains("google/gemini-2.5-flash-lite"), "dearer than Mistral and worse")
    }

    func test_LAB3007_invalidIsCountedApartFromFail() {
        var run = ExperimentRun(folder: "/x", id: "t", title: "t", system: "s", step: "c", taskType: "classify", models: ["a", "b"],
                                incumbent: "a", repeats: 1, requests: [("q1", "k")], cells: [], file: nil)
        run.cells = [ExperimentCell(cell: "q1|a|r1", requestId: "q1", kind: "k", model: "a", pass: false, valid: false, invalidReason: "not a label"),
                     ExperimentCell(cell: "q1|b|r1", requestId: "q1", kind: "k", model: "b", pass: false, valid: true)]
        let r = ExperimentResults(run: run)
        XCTAssertEqual(r.cell("q1", "a")?.invalid, 1); XCTAssertEqual(r.cell("q1", "a")?.failed, 0)
        XCTAssertEqual(r.cell("q1", "b")?.invalid, 0); XCTAssertEqual(r.cell("q1", "b")?.failed, 1)
        XCTAssertEqual(r.cell("q1", "a")?.passRate, 0, "an invalid output is not a pass")
        // A call that failed is invalid even before scoring.
        run.cells = [ExperimentCell(cell: "q1|a|r1", requestId: "q1", kind: "k", model: "a", error: "HTTP 500", pass: false, valid: false)]
        XCTAssertEqual(ExperimentResults(run: run).cell("q1", "a")?.invalid, 1)
    }

    func test_LAB3007_planAndProgressAndCommands() throws {
        let plan = ExperimentPlan.decode(Data(#"{"cells":240,"requests":30,"models":4,"repeats":2,"estimate_usd":{"low":0.0036,"high":0.034},"max_usd":0.2,"budget":"fits","per_model":[{"model":"m","cells":60,"low":0.001,"high":0.01}],"prices":{"source":"https://openrouter.ai/api/v1/models"},"unpriced":[]}"#.utf8))
        XCTAssertEqual(plan?.cells, 240); XCTAssertEqual(plan?.budget, "fits"); XCTAssertEqual(plan?.rows.first?.cells, 60)
        XCTAssertNil(ExperimentPlan.decode(Data(#"{"error":"no key"}"#.utf8)), "an error is not a plan")
        let d = try tmp()
        try "{\"kind\":\"cell\",\"cell\":\"a\",\"cost_usd\":0.5}\n{\"kind\":\"cell\",\"cell\":\"b\",\"error\":\"x\"}\n{\"kind\":\"cell\",\"cell\":\"b\"}\n"
            .write(toFile: d + "/runs.jsonl", atomically: true, encoding: .utf8)
        let p = ExperimentProgress.read(folder: d, total: 4)
        XCTAssertEqual(p.done, 2); XCTAssertEqual(p.errors, 0, "a retried cell that finished is not an error"); XCTAssertEqual(p.fraction, 0.5)
        XCTAssertEqual(ExperimentCommand.run("/f.yaml", out: "/o"), ["run", "/f.yaml", "--out", "/o", "--parallel", "4", "--json"])
        XCTAssertEqual(ExperimentCommand.shell(ExperimentCommand.plan("/f.yaml")), "roof experiment plan /f.yaml")
    }

    // MARK: LAB-3008 · Wilson, states, the rule

    func test_LAB3008_wilsonLowerBound() {
        XCTAssertEqual(Wilson.lowerBound(successes: 0, n: 0), 0)
        XCTAssertEqual(Wilson.lowerBound(successes: 50, n: 50), 0.9287, accuracy: 0.001)
        XCTAssertEqual(Wilson.lowerBound(successes: 8, n: 10), 0.4902, accuracy: 0.001)
        XCTAssertEqual(Wilson.lowerBound(successes: 56, n: 60), 0.8410, accuracy: 0.002)
    }

    func test_LAB3008_promotionThresholds() {
        let t = RouterThresholds()
        XCTAssertEqual(RouterTrainer.state(n: 19, lcb: 0.9, previous: .shadow, t), .shadow, "canary needs n ≥ 20")
        XCTAssertEqual(RouterTrainer.state(n: 20, lcb: 0.60, previous: .shadow, t), .canary)
        XCTAssertEqual(RouterTrainer.state(n: 49, lcb: 0.80, previous: .canary, t), .canary, "eligible needs n ≥ 50")
        XCTAssertEqual(RouterTrainer.state(n: 50, lcb: 0.75, previous: .canary, t), .eligible)
        XCTAssertEqual(RouterTrainer.state(n: 60, lcb: 0.70, previous: .eligible, t), .eligible, "no flapping between the bars")
        XCTAssertEqual(RouterTrainer.state(n: 25, lcb: 0.39, previous: .eligible, t), .demoted, "demote below 0.40")
        XCTAssertEqual(RouterTrainer.state(n: 10, lcb: 0.10, previous: .shadow, t), .shadow, "too little evidence to demote")
    }

    func test_LAB3008_thresholdsComeFromThePackagePolicy() {
        let t = RouterThresholds.load(projectRoot: Self.proposalDesk)
        XCTAssertTrue(t.source.hasPrefix("ship/package/policy.yaml"), t.source)
        XCTAssertEqual([t.canaryN, t.eligibleN, t.demoteMinN], [20, 50, 20])
        XCTAssertEqual([t.canaryLCB, t.eligibleLCB, t.demoteBelow], [0.60, 0.75, 0.40])
        XCTAssertEqual(RouterThresholds.load(projectRoot: "/nowhere").source, "v0 defaults")
    }

    func outcomes(_ model: String, pass: Int, of n: Int, cost: Double, latency: Double = 1, invalid: Int = 0, kind: (Int) -> String = { "k\($0 % 2)" }) -> [RouterOutcome] {
        (0..<n).map { i in
            RouterOutcome(step: "s", taskType: "classify", model: model, requestId: "r\(i)", kind: kind(i), pass: i < pass,
                          valid: i < n - invalid, cost: cost, latency: latency)
        }
    }

    func test_LAB3008_rule_filtersThenLCBThenCostThenLatency() {
        let t = RouterThresholds()
        // a and b share an LCB band; b is cheaper. c is cheaper still but only shadow. d is stronger but demoted? no: d has too little evidence.
        let os = outcomes("a", pass: 58, of: 60, cost: 0.002) + outcomes("b", pass: 58, of: 60, cost: 0.001)
            + outcomes("c", pass: 10, of: 10, cost: 0.0001) + outcomes("inc", pass: 40, of: 60, cost: 0.0005)
        let r = RouterTrainer.train(os, incumbents: ["s": "inc"], thresholds: t)
        let s = r.step("s")!
        XCTAssertEqual(s.candidates.first { $0.model == "c" }?.state, .shadow, "n 10: not admitted however good")
        let d = r.decide(step: "s")
        XCTAssertEqual(d.model, "b", "same LCB rank as a, cheaper")
        XCTAssertFalse(d.fallback)
        XCTAssertTrue(d.considered.contains { $0.model == "c" && $0.note.hasPrefix("not admitted") })
        // Same cost too: the faster wins.
        let os2 = outcomes("a", pass: 58, of: 60, cost: 0.001, latency: 2) + outcomes("b", pass: 58, of: 60, cost: 0.001, latency: 0.5)
        XCTAssertEqual(RouterTrainer.train(os2, incumbents: ["s": "a"], thresholds: t).decide(step: "s").model, "b")
    }

    func test_LAB3008_invalidOutputsCountAgainstAModel() {
        let t = RouterThresholds()
        // Same 57 passes in 60, but x's three misses... and y has 20 invalid outputs on top: it never reaches eligible.
        let x = outcomes("x", pass: 57, of: 60, cost: 0.001)
        let y = outcomes("y", pass: 40, of: 60, cost: 0.0001, invalid: 20)
        let r = RouterTrainer.train(x + y, incumbents: ["s": "x"], thresholds: t)
        XCTAssertEqual(r.step("s")?.candidates.first { $0.model == "y" }?.invalid, 20)
        XCTAssertEqual(r.decide(step: "s").model, "x")
        XCTAssertEqual(RouterOutcome.from(ExperimentRun(folder: "", id: "", title: "", system: "", step: "s", taskType: "", models: ["m"], incumbent: nil, repeats: 1,
                                                        requests: [], cells: [ExperimentCell(cell: "c", requestId: "r", kind: "k", model: "m", pass: true, valid: false)], file: nil)).first?.pass,
                       false, "an invalid cell is a failure for the router even if a quality check said pass")
    }

    func test_LAB3008_coldStartIsTheIncumbent() {
        let r = RouterTrainer.train(outcomes("a", pass: 5, of: 5, cost: 0.001), incumbents: ["s": "inc"], thresholds: RouterThresholds())
        let d = r.decide(step: "s")
        XCTAssertEqual(d.model, "inc"); XCTAssertTrue(d.fallback); XCTAssertTrue(d.why.contains("cold start"))
        XCTAssertEqual(r.decide(step: "unknown-step", fallback: "z").model, "z")
    }

    func test_LAB3008_fitnessRecordsEveryStateMove() {
        let t = RouterThresholds()
        let r1 = RouterTrainer.train(outcomes("a", pass: 25, of: 25, cost: 0.001), incumbents: ["s": "a"], thresholds: t, at: Date(timeIntervalSince1970: 0))
        XCTAssertEqual(r1.fitness.map { "\($0.from.rawValue)→\($0.to.rawValue)" }, ["shadow→canary"])
        let r2 = RouterTrainer.train(outcomes("a", pass: 60, of: 60, cost: 0.001), incumbents: ["s": "a"], thresholds: t, previous: r1)
        XCTAssertEqual(r2.fitness.map { "\($0.from.rawValue)→\($0.to.rawValue)" }, ["shadow→canary", "canary→eligible"])
        let r3 = RouterTrainer.train(outcomes("a", pass: 5, of: 60, cost: 0.001), incumbents: ["s": "a"], thresholds: t, previous: r2)
        XCTAssertEqual(r3.fitness.last?.to, .demoted)
        XCTAssertTrue(r3.fitness.last?.why.contains("< 0.4") == true)
    }

    func test_LAB3008_trainedOnTheRecordedRun() throws {
        let run = try XCTUnwrap(ExperimentRun.load(Self.fixture))
        let os = RouterOutcome.from(run)
        XCTAssertEqual(os.count, 240)
        let r = RouterTrainer.train(os, incumbents: [run.stepKey: run.incumbent!], thresholds: RouterThresholds.load(projectRoot: Self.proposalDesk))
        let s = try XCTUnwrap(r.step("request-classifier"))
        XCTAssertEqual(s.incumbent, "mistralai/mistral-small-3.2-24b-instruct")
        XCTAssertEqual(s.candidates.first { $0.model == "openai/gpt-oss-120b" }?.state, .eligible, "56 of 60: LCB 0.84")
        let d = r.decide(step: "request-classifier")
        XCTAssertEqual(d.model, "openai/gpt-oss-120b")
        XCTAssertEqual(d.considered.count, 4)
    }

    func test_LAB3008_examAgainstBaselinesLeaveOneKindOut() throws {
        let run = try XCTUnwrap(ExperimentRun.load(Self.fixture))
        let rep = RouterExam.run(RouterOutcome.from(run), step: run.stepKey, incumbent: run.incumbent!, thresholds: RouterThresholds())
        XCTAssertEqual(rep.folds.count, 5, "five request kinds, each held out once")
        XCTAssertEqual(rep.rows.map(\.policy), RouterExam.policies)
        let oracle = try XCTUnwrap(rep.row("oracle"))
        XCTAssertEqual(oracle.regret, 0, accuracy: 1e-9)
        for row in rep.rows {
            XCTAssertEqual(row.requests, 30, row.policy)
            XCTAssertGreaterThanOrEqual(row.regret, -1e-9, "\(row.policy): nobody beats the oracle")
        }
        XCTAssertEqual(rep.row("fixed rule (incumbent)")?.choices.values.allSatisfy { $0 == run.incumbent }, true)
    }

    func test_LAB3008_storeWritesRouterAndExam() throws {
        let d = try tmp()
        try FileManager.default.createDirectory(atPath: d + "/project", withIntermediateDirectories: true)
        let run = try XCTUnwrap(ExperimentRun.load(Self.fixture))
        let (r, exams, folder) = try RouterStore.trainAndSave(runs: [run], projectRoot: d + "/project", dataDir: d + "/data")
        XCTAssertEqual(folder, d + "/project/train/registry")
        XCTAssertEqual(RouterStore.load(folder), r)
        XCTAssertEqual(RouterStore.loadExam(folder), exams)
        // Again: the states carry, the fitness record keeps the first moves and adds none.
        let (r2, _, _) = try RouterStore.trainAndSave(runs: [run], projectRoot: d + "/project", dataDir: d + "/data")
        XCTAssertEqual(r2.fitness, r.fitness)
    }

    // MARK: LAB-3009 · the model-router block

    func test_LAB3009_blockFallsBackEscalatesAndLogs() throws {
        let roles: JSONValue = .object(["classifier": .object(["agent": "request-classifier", "model": "claude-haiku-4-5"])])
        let c = try XCTUnwrap(ModelRouterBlock.config(role: .object(["routes": "classifier", "kind": "model_router"]), roles: roles))
        XCTAssertEqual(c.step, "request-classifier"); XCTAssertEqual(c.fallback, "claude-haiku-4-5"); XCTAssertEqual(c.routerPath, "train/registry/router.json")
        XCTAssertNil(ModelRouterBlock.config(role: .object(["routes": "nobody"]), roles: roles))
        // No router yet: the incumbent, said so.
        let none = ModelRouterBlock.decide(c, router: nil)
        XCTAssertEqual(none.model, "claude-haiku-4-5"); XCTAssertTrue(none.fallback); XCTAssertTrue(none.why.contains("no trained router"))
        XCTAssertTrue(ModelRouterBlock.decide(c, router: nil, tried: ["claude-haiku-4-5"]).exhausted)
        // With the router trained on the recorded run.
        let run = try XCTUnwrap(ExperimentRun.load(Self.fixture))
        let r = RouterTrainer.train(RouterOutcome.from(run), incumbents: [run.stepKey: run.incumbent!], thresholds: RouterThresholds())
        let first = ModelRouterBlock.decide(c, router: r)
        XCTAssertEqual(first.model, "openai/gpt-oss-120b"); XCTAssertFalse(first.escalated)
        let up = ModelRouterBlock.decide(c, router: r, tried: [first.model])
        XCTAssertNotEqual(up.model, first.model); XCTAssertTrue(up.escalated); XCTAssertTrue(up.why.hasPrefix("escalated"))
        XCTAssertTrue(up.considered.contains { $0.model == first.model && $0.note.hasPrefix("tried") })
        // Every rung failed: a person.
        let all = r.step("request-classifier")!.candidates.map(\.model) + ["claude-haiku-4-5"]
        XCTAssertTrue(ModelRouterBlock.decide(c, router: r, tried: all).exhausted)
        // The log line carries the model, the why and the candidates.
        let j = first.json
        XCTAssertEqual(j["model"]?.string, "openai/gpt-oss-120b")
        XCTAssertEqual(j["considered"]?.array.count, 5, "four candidates and the incumbent with no evidence")
        XCTAssertNotNil(j["why"]?.string)
    }

    func test_LAB3009_paletteHasTheModelRouterPattern() throws {
        let p = try XCTUnwrap(PalettePatterns.named("model-router"))
        XCTAssertEqual(p.steps.map(\.id), ["model_router", "routed_model", "routed_check"])
        XCTAssertEqual(p.steps.first?.extra["kind"]?.string, ModelRouterBlock.kind)
        XCTAssertTrue(p.links.contains { $0.from == "routed_check" && $0.to == "model_router" && $0.back }, "a failed check goes back up")
    }
}

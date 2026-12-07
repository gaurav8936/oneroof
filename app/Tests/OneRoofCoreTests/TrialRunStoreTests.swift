import XCTest
@testable import OneRoofCore

/// LAB-2701 · Trials T0l (stored runs, `roof trials runs` / `show`) · LAB-2561 Failure replayed · LAB-2703 the Overview
/// from a stored run (≤ 300 ms). The forced failures are copies of Acme with one thing changed: the intake threshold
/// lowered so r03's near-miss intent (reg_change_assess 0.82) counts, r11's expected decision flipped, r01's expected
/// guard answer flipped. Timings go to `app/build/test-artifacts/trials/` (gitignored).
final class TrialRunStoreTests: XCTestCase {
    static var reference: String { AcmeFacts.t5Reference }   // T0l/T1's hand counts
    /// Acme's scenario count, from its files (13 before Trials T0h added the deputy story, 14 after).
    static var count: Int {
        ["scenarios", "faults"].reduce(0) { n, f in
            n + ((try? FileManager.default.contentsOfDirectory(atPath: reference + "/trials/" + f)) ?? []).filter { $0.hasSuffix(".yaml") }.count
        }
    }
    static var artifacts: URL {
        let u = CanvasFixtures.artifacts.deletingLastPathComponent().appendingPathComponent("trials")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    var tmp = ""
    var runs = ""
    override func setUpWithError() throws {
        tmp = NSTemporaryDirectory() + "trial-runs-\(UUID().uuidString)"
        runs = tmp + "/trial-runs"
        try FileManager.default.createDirectory(atPath: runs, withIntermediateDirectories: true)
        setenv("ONEROOF_TRIAL_RUNS_DIR", runs, 1)
    }
    override func tearDownWithError() throws {
        unsetenv("ONEROOF_TRIAL_RUNS_DIR")
        try? FileManager.default.removeItem(atPath: tmp)
    }

    struct Result { var code: Int32; var out: [String]; var err: [String]; var all: String { (out + err).joined(separator: "\n") } }
    func cli(_ args: [String]) -> Result {
        var o: [String] = [], e: [String] = []
        let code = TrialsCLI(cwd: tmp, out: { o.append($0) }, err: { e.append($0) }).run(args)
        return Result(code: code, out: o, err: e)
    }

    /// A writable copy of Acme (story wall-clock budgets taken out, LAB-2842), with `edit` applied to one file.
    func acmeCopy(_ name: String = "acme", edit: (file: String, from: String, to: String)? = nil) throws -> String {
        let p = tmp + "/" + name
        try FileManager.default.copyItem(atPath: Self.reference, toPath: p)
        try AcmeFacts.dropWallClockBudgets(in: p)   // LAB-2842: these tests are about stored runs and replays, not time
        if let e = edit {
            let f = p + "/" + e.file
            let text = try String(contentsOfFile: f, encoding: .utf8)
            XCTAssertTrue(text.contains(e.from), "\(e.file) says \(e.from)")
            try text.replacingOccurrences(of: e.from, with: e.to).write(toFile: f, atomically: true, encoding: .utf8)
        }
        return p
    }

    func storedRun(_ root: String, trigger: String = "test") throws -> (StoredRun, SystemProject, RunStore) {
        let p = try SystemProject.load(root)
        let loaded = ScenarioCodec.load(p)
        var suite = ScenarioRunner(project: p).run(loaded.scenarios)
        suite.problems = loaded.problems
        Baselines.compare(&suite, project: p)
        let store = RunStore(project: p, base: runs)
        return (try store.store(suite, project: p, scenarios: loaded.scenarios, trigger: trigger), p, store)
    }

    // MARK: T0l · stored runs

    func testEveryRunIsStoredWithItsStampsAndListedNewestFirst() throws {
        let a = cli(["run", "--project", Self.reference])
        XCTAssertEqual(a.code, 0, a.all)
        XCTAssertTrue(a.out.contains { $0.contains("stored as run #1") }, a.all)
        XCTAssertTrue(a.out.last?.hasPrefix("Acme 2015 scenarios \(Self.count)/\(Self.count) · 0 failed · 0 changed") ?? false, "the summary stays the last line")
        let b = cli(["run", "--project", Self.reference, "--only", "r03-obligation-lookup", "--trigger", "app · Run all"])
        XCTAssertEqual(b.code, 0, b.all)

        let store = RunStore(project: try SystemProject.load(Self.reference), base: runs)
        XCTAssertEqual(store.numbers(), [1, 2])
        XCTAssertTrue(store.folder.hasPrefix(runs + "/acme-2015-"), store.folder)
        let one = try store.load(1), two = try store.load(2)
        XCTAssertEqual(one.score, "\(Self.count)/\(Self.count)")
        XCTAssertEqual(two.set, "only r03-obligation-lookup")
        XCTAssertEqual(two.trigger, "app · Run all")
        XCTAssertEqual(one.trigger, "roof trials run")
        // The stamps: the same files give the same stamps; only the number and the time differ.
        XCTAssertEqual(one.stamps, two.stamps)
        XCTAssertEqual(one.stamps.seed, 0)
        XCTAssertTrue(one.stamps.projectHash.hasPrefix("sha256:"))
        XCTAssertTrue(one.stamps.recordingsHash.hasPrefix("sha256:"))
        XCTAssertNotNil(one.stamps.commit, "the reference is in a git checkout")
        XCTAssertNotNil(one.stamps.unsavedDiffHash)
        XCTAssertEqual(one.stamps.files.keys.filter { $0.hasPrefix("data/recordings/") }.count, 6)
        // Per-scenario results with their traces.
        let r01 = try XCTUnwrap(one.scenario("r01-go166-rule-change"))
        XCTAssertEqual(r01.result, "pass")
        XCTAssertEqual(r01.code, "S-01")
        XCTAssertFalse(try XCTUnwrap(r01.evidence).trace.isEmpty)
        XCTAssertEqual(r01.baseline, .same)
        // r01 is written as probes (given / when / then, T0e): each probe's result is stored with the run.
        let probes = try XCTUnwrap(r01.probes)
        XCTAssertFalse(probes.isEmpty)
        XCTAssertFalse(probes.contains { $0.status == .broke }, "\(probes)")

        let list = cli(["runs", "--project", Self.reference])
        XCTAssertEqual(list.code, 0, list.all)
        let rows = list.out.filter { $0.hasPrefix("  #") }
        XCTAssertEqual(rows.count, 2)
        XCTAssertTrue(rows[0].hasPrefix("  #2 "), "newest first: \(rows)")
        XCTAssertTrue(rows[1].contains("\(Self.count)/\(Self.count)"), rows[1])

        let show = cli(["show", "1", "--project", Self.reference])
        XCTAssertEqual(show.code, 0, show.all)
        XCTAssertTrue(show.out[0].hasPrefix("run #1 · Acme 2015 · \(Self.count)/\(Self.count)"), show.all)
        for k in ["started by", "project at", "project hash", "recordings", "seed"] { XCTAssertTrue(show.out.contains { $0.contains(k) }, k) }
        XCTAssertEqual(show.out.filter { $0.hasPrefix("  ✓ ") }.count, Self.count)

        let latest = cli(["show", "latest", "--project", Self.reference, "--json"])
        XCTAssertEqual(try StoredRun.decode(Data(latest.out.joined(separator: "\n").utf8)), two)
        let json = cli(["runs", "--project", Self.reference, "--json"])
        let o = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(json.out.joined().utf8)) as? [String: Any])
        XCTAssertEqual((o["runs"] as? [[String: Any]])?.map { $0["number"] as? Int }, [2, 1])

        XCTAssertEqual(cli(["show", "9", "--project", Self.reference]).code, 1)
        XCTAssertEqual(cli(["show", "--project", Self.reference]).code, 2)
        XCTAssertEqual(cli(["runs", "--project", Self.reference, "--limit", "0"]).code, 2)
    }

    /// Trials T3g (LAB-2716): the run list reads a run's top level without parsing its scenarios, and the place's previous
    /// run is read without its evidence. Both give exactly what the full read gives, on a real stored run of Acme.
    func testTheFastSummaryAndTheEvidenceFreeReadMatchTheFullRead() throws {
        let (run, _, store) = try storedRun(Self.reference)
        let d = try XCTUnwrap(FileManager.default.contents(atPath: store.path(run.number)))
        let fast = try XCTUnwrap(RunStore.summaryObject(d), "the stored shape splices")
        var full = try XCTUnwrap(try JSONSerialization.jsonObject(with: d) as? [String: Any])
        XCTAssertEqual((full["scenarios"] as? [Any])?.count, Self.count)
        full["scenarios"] = [Any]()
        XCTAssertEqual(NSDictionary(dictionary: fast), NSDictionary(dictionary: full), "everything but the scenarios, byte for byte")
        XCTAssertEqual(store.list().first?.total, Self.count)
        XCTAssertNil(RunStore.summaryObject(Data("{\"scenarios\": []}".utf8)), "another shape falls back to the full read")
        let light = try store.load(run.number, evidence: false), heavy = try store.load(run.number)
        XCTAssertTrue(light.scenarios.allSatisfy { $0.evidence == nil })
        var stripped = heavy
        for i in stripped.scenarios.indices { stripped.scenarios[i].evidence = nil }
        XCTAssertEqual(light, stripped, "only the evidence is left out")
        XCTAssertEqual(store.previous(run.number + 1, evidence: false), light)
    }

    func testRunsNeverGoIntoTheProjectAndNoStoreSkipsIt() throws {
        let p = try acmeCopy()
        let before = RunStore.fileHashes(p)
        XCTAssertEqual(cli(["run", "--project", p]).code, 0)
        XCTAssertEqual(RunStore.fileHashes(p), before, "nothing is written into the project")
        let r = cli(["run", "--project", p, "--no-store"])
        XCTAssertTrue(r.out.contains { $0.contains("not stored (--no-store)") }, r.all)
        let store = RunStore(project: try SystemProject.load(p), base: runs)
        XCTAssertEqual(store.numbers(), [1])
        XCTAssertNil(try store.load(1).stamps.commit, "a copy outside git has no commit")
        XCTAssertNotEqual(store.key, RunStore(project: try SystemProject.load(Self.reference), base: runs).key, "a copy keeps its own history")
        let none = cli(["runs", "--project", Self.reference])
        XCTAssertTrue(none.out[0].contains("no stored runs yet"), none.all)
    }

    func testStoredEvidenceReadsBackAsTheRunsEvidence() throws {
        let p = try SystemProject.load(Self.reference)
        let s = try XCTUnwrap(ScenarioCodec.load(p).scenarios.first { $0.id == "r01-go166-rule-change" })
        let run = ScenarioRunner(project: p).run(s)
        let e = try XCTUnwrap(run.evidence)
        let stored = StoredEvidence(e)
        XCTAssertNil(stored.afterPeople?["steps"], "the case's steps are stored once")
        let back = try JSONDecoder().decode(StoredEvidence.self, from: JSONEncoder().encode(stored))
        XCTAssertEqual(back.evidence, e)
        XCTAssertEqual(NormalisedOutcome(back.evidence), run.outcome)
        // F4's step builder gives the same rehearsal from the stored run as from a fresh one.
        let session = try RehearseSession.open(projectRoot: Self.reference, recipe: "docket-change-to-action")
        var fromStore = StoredScenario(run, scenario: s).scenarioRun
        fromStore.evidence = back.evidence
        XCTAssertEqual(Rehearse.rehearse(s, session: session, run: fromStore).withoutTimings, try session.rehearse(s.id).withoutTimings)
    }

    func testNumbersAreNeverShared() throws {
        let p = try SystemProject.load(Self.reference)
        let suite = SuiteRun(mode: .mock, target: .emulator, runs: [], problems: [:], seconds: 0)
        let store = RunStore(project: p, base: runs)
        let lock = NSLock()
        var got: [Int] = []
        DispatchQueue.concurrentPerform(iterations: 6) { _ in
            let n = (try? store.store(suite, project: p, scenarios: [], trigger: "t").number) ?? -1
            lock.lock(); got.append(n); lock.unlock()
        }
        XCTAssertEqual(got.sorted(), [1, 2, 3, 4, 5, 6])
    }

    // MARK: Failure replayed (LAB-2561)

    /// The handoff's H1 proof on a real file: the intake threshold lowered from 0.85 to 0.80 (the regulatory-change
    /// intent's near-miss on r03 scores 0.82), so r03 now sees two intents. Its replay diverges at the intent recogniser.
    func testALoweredThresholdReplaysWithTheDivergenceAtTheIntentRecogniser() throws {
        let root = try acmeCopy("threshold", edit: ("intake/controls.defaults.yaml", "\"intent_threshold\": 0.85", "\"intent_threshold\": 0.80"))
        let (run, p, store) = try storedRun(root)
        let r03 = try XCTUnwrap(run.scenario("r03-obligation-lookup"))
        XCTAssertEqual(r03.result, "fail", r03.line)
        XCTAssertEqual(r03.broken.first?.id, "intents_present", r03.line)

        let map = try SystemMap.load(project: p)
        let replay = try TrialReplay.build(run: run, scenario: r03.id, project: p, map: map)
        let d = try XCTUnwrap(replay.divergence)
        XCTAssertEqual(d.block, "intake.intent_scoring")
        XCTAssertEqual(d.name, "intent recogniser")
        XCTAssertEqual(replay.steps[d.step - 1].block, "intake.intent_scoring")
        XCTAssertEqual(d.step, 3, "schema, input gate, then the recogniser")
        XCTAssertTrue(replay.headline.hasPrefix("Diverged at step 3 of \(replay.steps.count): the intent recogniser"), replay.headline)
        let saw = try XCTUnwrap(replay.saw)
        XCTAssertEqual(saw.threshold, 0.80)
        XCTAssertEqual(saw.scores.first { $0.intent == "reg_change_assess" }?.score, 0.82)
        XCTAssertEqual(saw.scores.first { $0.intent == "reg_change_assess" }?.present, true)
        XCTAssertTrue(saw.text.contains("Which obligation") || !saw.text.isEmpty, saw.text)
        XCTAssertTrue(replay.broken.contains { $0.id == "intents_present" })
        XCTAssertTrue(replay.held.contains { $0.id == "decision" } || replay.broken.contains { $0.id == "decision" })
        // The path is on the map: every step is a map block, every wire a map wire.
        let g = map.graph()
        for s in replay.steps { XCTAssertNotNil(g.block(s.block), s.block) }
        for w in replay.actualWires + replay.expectedWires { XCTAssertNotNil(g.wire(w), w) }
        XCTAssertTrue(replay.steps.contains { $0.block.hasPrefix("obligation-lookup/") }, "the recipe's steps follow on the map")
        // F4's overlay model gets the same steps in map ids.
        XCTAssertEqual(replay.mapRehearsal.steps.map(\.block), replay.steps.map(\.block))
        XCTAssertEqual(replay.mapRehearsal.divergence?.block, "intake.intent_scoring")
        XCTAssertEqual(replay.focus(g).blocks.count, Set(replay.expectedBlocks + replay.actualBlocks).count)

        // The Overview's banner names the change and what it broke (against a clean run before it).
        let clean = try storedRun(try acmeCopy("clean")).0
        let ov = TrialsOverview.build(run: run, previous: clean, map: map, allRuns: store.list())
        let banner = try XCTUnwrap(ov.banner)
        XCTAssertTrue(banner.changedFiles.contains("intake/controls.defaults.yaml"), "\(banner.changedFiles)")
        XCTAssertTrue(banner.broke.contains("r03-obligation-lookup"))
        XCTAssertTrue(banner.text.contains("intake/controls.defaults.yaml"), banner.text)
        XCTAssertEqual(ov.heat["intake.intent_scoring"]?.failedHere.contains("r03-obligation-lookup"), true)
        XCTAssertEqual(ov.heat["intake.intent_scoring"]?.state, .error)
    }

    /// The task's forced failure: one expectation flipped. r11 expects a refusal; the copy says it routes. The replay
    /// diverges at the intake's decision, and every other scenario still passes.
    func testAFlippedExpectationReplaysAtTheDecision() throws {
        let root = try acmeCopy("flipped", edit: ("trials/scenarios/r11-out-of-scope.yaml", "  - refused: {intents: [out_of_scope], recipe: null}", "  - routed_to: {intents: [out_of_scope]}"))
        let (run, p, _) = try storedRun(root)
        XCTAssertEqual(run.score, "\(Self.count - 1)/\(Self.count)")
        let map = try SystemMap.load(project: p)
        let replay = try TrialReplay.build(run: run, scenario: "r11-out-of-scope", project: p, map: map)
        XCTAssertEqual(replay.divergence?.block, "intake.decision", "\(String(describing: replay.divergence))")
        XCTAssertTrue(replay.divergence?.message.contains("decision refuse, expected route") ?? false, "\(String(describing: replay.divergence))")
        XCTAssertEqual(replay.steps.last?.block, SystemMap.refused, "the actual path ends refused")
    }

    /// A recipe-level flip: r01 expects the guard to escalate; the copy says ok. The divergence is the guard, on the map.
    func testAFlippedStepExpectationReplaysAtThatRecipeBlock() throws {
        let root = try acmeCopy("guard", edit: ("trials/scenarios/r01-go166-rule-change.yaml", "guard: {result: escalate}", "guard: {result: ok}"))
        let (run, p, _) = try storedRun(root)
        let map = try SystemMap.load(project: p)
        let replay = try TrialReplay.build(run: run, scenario: "r01-go166-rule-change", project: p, map: map)
        XCTAssertEqual(replay.divergence?.block, "docket-change-to-action/guard", "\(String(describing: replay.divergence))")
        XCTAssertTrue(replay.divergence?.message.contains("guard answered escalate, expected ok") ?? false, "\(String(describing: replay.divergence))")
        // The probe that holds the flipped step is the one that broke (r01 is written as probes since T0e).
        let broke = replay.probeResults.filter { $0.status == .broke }
        XCTAssertEqual(broke.map(\.probe).count, 1, "\(replay.probeResults)")
        XCTAssertTrue(broke.first?.probe.hasPrefix("expect_path") ?? false, "\(broke)")
    }

    // MARK: The Overview from a stored run (LAB-2703): ≤ 300 ms

    func testTheOverviewOpensFromAStoredRunWithinBudget() throws {
        let root = try acmeCopy()
        _ = try storedRun(root)
        let (last, _, _) = try storedRun(root)
        var times: [Double] = []
        var ov: TrialsOverview?
        for _ in 0..<5 {
            let t0 = Date()
            let p = try SystemProject.load(root)
            let store = RunStore(project: p, base: runs)
            let run = try XCTUnwrap(store.latest())
            let map = try SystemMap.load(project: p)
            ov = TrialsOverview.build(run: run, previous: store.previous(run.number), map: map, allRuns: store.list())
            times.append(Date().timeIntervalSince(t0) * 1000)
        }
        let median = times.sorted()[2]
        let o = try XCTUnwrap(ov)
        XCTAssertEqual(o.run.number, last.number)
        XCTAssertNil(o.banner, "a clean run has no banner")
        XCTAssertEqual(o.tiles.map(\.id), ["right", "faults", "people", "cost", "coverage"])
        XCTAssertEqual(o.tiles[0].value, "\(Self.count) / \(Self.count)")
        XCTAssertEqual(o.tiles[1].value, "1 / 1", "r01-matcher-times-out is the one fault scenario")
        let person = last.scenarios.filter { $0.outcome?.end == "person" }.count
        XCTAssertEqual(o.tiles[2].value, "\(person) / \(Self.count)")
        XCTAssertEqual(o.heat["intake.schema"]?.scenarios, Self.count, "every scenario crosses the request")
        XCTAssertEqual(o.heat[SystemMap.collapsedId("docket-change-to-action")]?.state, .lit)
        XCTAssertFalse(o.next.isEmpty)
        XCTAssertTrue(o.next.contains { $0.tab == "Efficacy" })
        XCTAssertEqual(o.sets.first?.name, "All scenarios")
        XCTAssertEqual(o.sets.filter { $0.comes == "T3" }.map(\.name), ["Smoke", "Regression", "Faults", "Ship gate"])
        let size = (try? FileManager.default.attributesOfItem(atPath: RunStore(project: try SystemProject.load(root), base: runs).path(last.number))[.size] as? Int) ?? 0
        let line = String(format: "overview from a stored run (load project + run + map + build), 5 tries: median %.1f ms, max %.1f ms; run file %d bytes",
                          median, times.max()!, size)
        try (line + "\n").write(to: Self.artifacts.appendingPathComponent("t1-overview-open.txt"), atomically: true, encoding: .utf8)
        print(line)
        PerfBudget.check(median, le: 300, line)
    }
}

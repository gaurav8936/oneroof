import XCTest
@testable import OneRoofCore

/// LAB-2524 · LAB-2624 – LAB-2627 · LAB-2651 · V2 F6 · Evals, Train and Ship Build, the pure side: D39's bar verdicts and
/// re-scoring, sources and the synthetic cap, the judge grader with n, the benchmark source, freezing; the training
/// pipeline's compute zones, C17 refusals, the cheapest-first ladder, a classic matcher trained on CPU and plugged into
/// the emulator; the package composer's two gates (real mode only, D41 / D18), "What changed" through GraphDiff; the
/// exam-run plan's triggers. Every project write goes to a copy of Acme 2015; the reference is never written. No model
/// is called: the matcher's teacher labels are the lab's recordings, the real-mode exam is a recorded stand-in.
final class F6BuildPlacesTests: XCTestCase {
    static var reference: String { ReferenceManifestTests.reference }

    var tmp: String = ""
    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("f6-\(UUID().uuidString)").path
        try FileManager.default.createDirectory(atPath: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(atPath: tmp) }

    /// A writable copy of Acme 2015.
    func acmeCopy() throws -> String {
        let p = tmp + "/acme"
        try FileManager.default.copyItem(atPath: Self.reference, toPath: p)
        let sys = p + "/system.yaml"
        let text = try String(contentsOfFile: sys, encoding: .utf8).replacingOccurrences(of: "\"read_only\": true", with: "\"read_only\": false")
        try text.write(toFile: sys, atomically: true, encoding: .utf8)
        return p
    }

    static var python: Bool { FileManager.default.isExecutableFile(atPath: "/usr/bin/python3") || (try? Process.run(URL(fileURLWithPath: "/usr/bin/env"), arguments: ["python3", "-c", "1"])) != nil }

    // MARK: D39 · a bar passes only when the whole interval clears it

    func testABarPassesOnlyWhenTheWholeIntervalClearsIt() {
        let m = Measure(value: 0.97, lo: 0.94, hi: 0.99, n: 200, method: "wilson")
        XCTAssertEqual(BarVerdict.judge(m, bar: 0.95, .atLeast), .notProven, "0.97 is over 0.95 but the interval dips to 0.94")
        XCTAssertEqual(BarVerdict.judge(m, bar: 0.93, .atLeast), .passes)
        XCTAssertEqual(BarVerdict.judge(m, bar: 0.995, .atLeast), .fails, "the whole interval is under the bar")
        let err = Measure(value: 0.006, lo: 0.001, hi: 0.009, n: 261, method: "wilson")
        XCTAssertEqual(BarVerdict.judge(err, bar: 0.01, .atMost), .passes, "an error rate passes on its upper bound")
        XCTAssertEqual(BarVerdict.judge(err, bar: 0.005, .atMost), .notProven)
        XCTAssertEqual(BarVerdict.judge(err, bar: 0.0005, .atMost), .fails)
        XCTAssertEqual(BarVerdict.judge(nil, bar: 0.9, .atLeast), .noData)
        // A small set cannot pass by luck: 10 of 10 has a lower bound of 0.72.
        XCTAssertEqual(BarVerdict.judge(Measure(Rate(10, 10)), bar: 0.9, .atLeast), .notProven)
        XCTAssertEqual(BarVerdict.judge(Measure(Rate(400, 400)), bar: 0.9, .atLeast), .passes)
    }

    /// The screen's example: recall and false route pass, citations 0.97 [0.94, 0.99] against 0.95 is not proven yet.
    static func example() -> GoldenSetDesign {
        GoldenSetDesign(id: "docket-change", version: 3, sources: [
            GoldenSource(id: "sample_requests", kind: .sampleRequests, count: 12), GoldenSource(id: "failed", kind: .failedRealCases, count: 9),
            GoldenSource(id: "synthetic", kind: .synthetic, count: 200, template: GoldenTemplates.synthetic[0], seed: 2015),
            GoldenSource(id: "adversarial", kind: .adversarial, count: 40),
        ], bars: [
            GoldenBar(metric: "material_recall", bar: 0.90, measured: Measure(value: 0.911, lo: 0.902, hi: 0.94, n: 2400, method: "wilson")),
            GoldenBar(metric: "false_route_rate", bar: 0.01, measured: Measure(value: 0.006, lo: 0.001, hi: 0.009, n: 261, method: "wilson")),
            GoldenBar(metric: "citation_proved", bar: 0.95, measured: Measure(value: 0.97, lo: 0.94, hi: 0.99, n: 261, method: "wilson")),
        ], measuredFrom: "example data")
    }

    func testDraggingABarRescoresTheSet() {
        var g = Self.example()
        XCTAssertEqual(g.bars.map(\.verdict), [.passes, .passes, .notProven])
        XCTAssertEqual(g.runHeadline, "261 cases · 2 of 3 bars proven")
        XCTAssertTrue(g.runLine.contains("citation proved not proven yet: 0.97 but the interval dips to 0.94 — add real cases before freezing"), g.runLine)
        g.setBar("citation_proved", 0.93)
        XCTAssertEqual(g.bars[2].verdict, .passes, "dragging the bar under the interval proves it")
        XCTAssertEqual(g.runHeadline, "261 cases · 3 of 3 bars proven")
        g.setBar("material_recall", 0.95)
        XCTAssertEqual(g.bars[0].verdict, .fails, "the whole interval [0.902, 0.94] misses 0.95")
        XCTAssertEqual(g.states()[GoldenSetDesign.barBlockId("material_recall")], .error)
        g.setBar("material_recall", 0.92)
        XCTAssertEqual(g.bars[0].verdict, .notProven)
        XCTAssertEqual(g.states()[GoldenSetDesign.barBlockId("material_recall")], .wait)
        g.setBar("false_route_rate", 2)
        XCTAssertEqual(g.bars[1].bar, 1, "a bar is clamped to 0…1")
    }

    func testSourcesShareAndTheSyntheticCap() {
        var g = Self.example()
        XCTAssertEqual(g.total, 261)
        XCTAssertEqual(Int((g.syntheticShare * 100).rounded()), 77)
        XCTAssertFalse(g.overCap)
        XCTAssertEqual(g.realCount, 21, "sample requests and failed real cases are real; synthetic and adversarial are built")
        g.setCount("synthetic", 400)
        XCTAssertTrue(g.overCap)
        XCTAssertTrue(g.freezeProblems.contains { $0.contains("cap is 80 %") })
        XCTAssertTrue(g.runLine.contains("over the 80 % cap"))
        let synth = g.graph().wire("w.synthetic")
        XCTAssertEqual(synth?.properties["chip"]?.string, "87%", "the synthetic wire carries its share")
        g.setCount("synthetic", 200)
        let b = g.addSource(.benchmark, count: 50)
        XCTAssertEqual(b.benchmark, "mmlu_pro")
        XCTAssertEqual(b.labels, "the benchmark's own answer key")
        XCTAssertNotNil(EvalSources.table[b.benchmark!], "a benchmark source names a catalog benchmark with its licence")
        XCTAssertFalse(b.isReal, "a benchmark is reported apart from real cases")
        XCTAssertEqual(g.graph().block(GoldenSetDesign.sourceBlockId(b))?.sub, "50 · mmlu_pro")
    }

    func testTheGraphWiresSourcesToTheSetToBarsToTheExam() {
        let g = Self.example().graph()
        XCTAssertEqual(g.blocks.filter { $0.kind == .data }.count, 5, "four sources and the set")
        XCTAssertEqual(g.blocks.filter { $0.kind == .gate }.map(\.label), ["material recall ≥ 0.90", "false route rate ≤ 0.01", "citation proved ≥ 0.95"])
        XCTAssertEqual(g.block("exam")?.kind, .finish)
        XCTAssertEqual(g.wire("w.citation_proved.exam")?.properties["chip"]?.string, "not proven")
        XCTAssertNil(g.wire("w.material_recall.exam")?.properties["chip"])
        for w in g.wires { XCTAssertTrue(g.canWire(w.from, w.to), "\(w.id) type-checks") }
    }

    // MARK: Judge grader (LAB-2625)

    func testTheJudgeGraderShowsAgreementWithN() {
        let pairs = (0..<42).map { i in JudgeGrader.Pair(item: "dk-\(i)", judge: i < 37 ? "PASS" : "FAIL", person: i < 35 || i >= 40 ? "PASS" : "FAIL") }
        let j = JudgeGrader(id: "judge", model: "claude-sonnet-4-5", pairs: pairs)
        XCTAssertEqual(j.agreement.n, 42)
        XCTAssertEqual(j.agreement.k, 38)
        XCTAssertTrue(j.line.hasPrefix("agrees with people 0.905 [0.779, 0.962]"), j.line)
        XCTAssertTrue(j.line.hasSuffix("· n = 42"))
        XCTAssertNotNil(j.kappa)
        XCTAssertEqual(j.bars.verdict, .notProven, "38 of 42 is 0.905, but its lower bound 0.779 is under 0.80")
        XCTAssertEqual(JudgeGrader(id: "j", model: "m", pairs: []).line, "no item graded by both the judge and a person yet · n = 0")
        var g = Self.example()
        g.judge = j
        let graph = g.graph()
        XCTAssertEqual(graph.block("judge")?.sub, "agrees 0.905 · n=42")
        XCTAssertNotNil(graph.block(GoldenSetDesign.barBlockId("judge_agreement")))
        XCTAssertEqual(g.allBars.count, 4)
        g.setBar("judge_agreement", 0.7)
        XCTAssertEqual(g.judge?.bar, 0.7)
        XCTAssertEqual(g.allBars.last?.verdict, .passes)
    }

    func testTheMetricsPaletteHasECEAndJudgeAgreementAndInfersNewOnes() {
        XCTAssertEqual(MetricsPalette.spec("ece").direction, .atMost)
        XCTAssertEqual(MetricsPalette.spec("judge_agreement").direction, .atLeast)
        XCTAssertEqual(MetricsPalette.spec("key_field_hallucination_max").id, "key_field_hallucination")
        XCTAssertEqual(MetricsPalette.spec("something_error_rate").direction, .atMost)
        let items = (0..<200).map { i in (confidence: 0.6 + Double(i % 40) / 100, correct: i % 5 != 0) }
        let e = Measure.ece(items)
        XCTAssertNotNil(e)
        XCTAssertEqual(e?.method, "bootstrap")
        XCTAssertLessThanOrEqual(e!.lo, e!.value); XCTAssertGreaterThanOrEqual(e!.hi, e!.value)
        XCTAssertEqual(Measure.ece(items), e, "the bootstrap is seeded")
        var g = Self.example()
        XCTAssertTrue(g.addBar("ece", measured: e))
        XCTAssertFalse(g.addBar("ece"), "a metric is a bar once")
        XCTAssertEqual(g.bars.last?.direction, .atMost)
    }

    // MARK: Acme's sets, measured on the emulator, frozen to a copy

    func testAcmeDocketsLoadMeasureAndFreezeOnACopy() throws {
        let p = try acmeCopy()
        var g = try XCTUnwrap(GoldenSetDesign.load(project: p, set: "dockets"))
        XCTAssertEqual(g.total, 12)
        XCTAssertEqual(g.bars.map(\.metric), ["docket_f1"])
        XCTAssertEqual(g.version, 1)
        let e = EmulatorEngine(project: try SystemProject.load(p), stateDir: nil)
        g.measure(engine: e, project: p)
        XCTAssertTrue(g.measuredFrom?.hasPrefix("emulator (mock)") == true, g.measuredFrom ?? "")
        let f1 = try XCTUnwrap(g.bars.first?.measured)
        XCTAssertGreaterThan(f1.n, 12, "docket F1 counts changes, not dockets")
        XCTAssertNotNil(g.bars.first?.real, "real items reported apart")
        XCTAssertNotNil(g.bars.first?.synthetic, "synthetic items reported apart")
        XCTAssertEqual((g.bars.first?.real?.n ?? 0) + (g.bars.first?.synthetic?.n ?? 0), 12, "each item counts in exactly one row")
        let rel = try g.freeze(project: p)
        XCTAssertEqual(rel, "evals/frozen/dockets.v1.yaml")
        XCTAssertEqual(g.version, 2)
        let frozen = try XCTUnwrap(SystemProjectChecks.read(p, rel))
        XCTAssertEqual(frozen["bars"]?[0]?["metric"]?.string, "docket_f1")
        XCTAssertTrue(frozen["items_hash"]?.string?.hasPrefix("sha256:") == true)
        XCTAssertEqual(GoldenSetDesign.load(project: p, set: "dockets")?.version, 2, "the next working version is one up")
        XCTAssertThrowsError(try g.freeze(project: Self.reference, readOnly: true))
        XCTAssertFalse(FileManager.default.fileExists(atPath: Self.reference + "/evals/frozen"), "the reference is never written")
    }

    // MARK: Train · zones, C17, ladder

    static func pipeline() -> TrainingPipeline {
        TrainingPipeline.load(project: reference)
    }

    func testThePipelineHasZonesChipsAHeldOutLaneAndABudgetFrame() {
        let p = Self.pipeline()
        XCTAssertEqual(p.zones.map(\.id), ["thisMac", "hostedGPU", "customer"])
        XCTAssertEqual(p.zone, "thisMac")
        let pairs = p.datasets.first { $0.kind == .synthetic }
        XCTAssertEqual(pairs?.name, "matcher-pairs-acme-2015")
        XCTAssertEqual(pairs?.items, 527)
        XCTAssertEqual(pairs?.version?.count, 64, "the chip carries the content hash")
        XCTAssertTrue(pairs!.chip.hasPrefix("matcher-pairs-acme-2015@"))
        XCTAssertEqual(p.heldOut, ["NERC"])
        let g = p.graph()
        XCTAssertEqual(g.frame("budget")?.budget?.minutes, 30)
        XCTAssertEqual(g.frame("zone:compute")?.members, ["method"])
        XCTAssertEqual(g.frame("zone:compute")?.properties["title"]?.string, "COMPUTE · THIS MAC · LOCAL")
        XCTAssertEqual(g.frame("lane:held_out")?.members, ["held_out"])
        XCTAssertEqual(g.wire("w.exam.fail")?.isSendBack, true)
        XCTAssertEqual(g.wire("w.exam.fail")?.properties["chip"]?.string, "fail → next method up")
        XCTAssertEqual(g.blocks.last?.id, "plug", "the pipeline ends in the emulator (D40)")
        XCTAssertTrue(p.problems.isEmpty, p.problems.joined(separator: "; "))
    }

    func testARestrictedDatasetInAHostedZoneIsRefused() throws {
        var p = Self.pipeline()
        XCTAssertThrowsError(try p.move(to: "nowhere"))
        // Confidential data already feeds the method: moving to a hosted GPU is refused by C17 first.
        var q = Self.pipeline()
        q.remove(dataset: "record_export"); q.remove(dataset: "label_next")
        q.budgetDollars = 5
        try q.move(to: "hostedGPU")
        let restricted = PipelineDataset(id: "customer_cases", kind: .recordExport, name: "customer-cases", dataClass: "restricted", items: 80)
        XCTAssertThrowsError(try q.add(restricted)) { e in
            let m = (e as? LocalizedError)?.errorDescription ?? ""
            XCTAssertTrue(m.hasPrefix("C17 refuses: training job"), m)
            XCTAssertTrue(m.contains("restricted data into hostedGPU (hosted), which may hold public, synthetic only"), m)
        }
        XCTAssertFalse(q.datasets.contains { $0.id == "customer_cases" }, "the refused dataset is not added")
        try q.move(to: "customer")
        try q.add(restricted)
        XCTAssertThrowsError(try q.move(to: "hostedGPU")) { e in
            XCTAssertTrue(((e as? LocalizedError)?.errorDescription ?? "").hasPrefix("C17 refuses"))
        }
        XCTAssertEqual(q.zone, "customer")
        XCTAssertThrowsError(try { var c = Self.pipeline(); try c.move(to: "hostedGPU") }(), "confidential record export may not go to a hosted GPU")
    }

    func testTheSavedPipelineIsSeenByTheProjectC17Check() throws {
        let proj = try acmeCopy()
        var p = TrainingPipeline.load(project: proj)
        try p.save(project: proj)
        XCTAssertTrue(C17TrainingComputeInsideTheDataBoundary().runProject(CheckContext.load(project: proj)).isEmpty, "no zones file: C17 finds nothing (F2)")
        try BuildPlaceFiles.write(.object(["zones": .array(ComputeZone.defaults.map { .object(["id": .string($0.id), "location": .string($0.location), "allows": .array($0.allows.map { .string($0) })]) })]),
                                  project: proj, rel: TrainingModel.zonesFile)
        XCTAssertTrue(C17TrainingComputeInsideTheDataBoundary().runProject(CheckContext.load(project: proj)).filter { $0.message.contains(p.id) }.isEmpty)
        // A hand-edited job that takes confidential data to the hosted GPU: the project check refuses it as the canvas does.
        p.zone = "hostedGPU"
        try BuildPlaceFiles.write(p.jobJSON(), project: proj, rel: p.jobFile)
        let probs = C17TrainingComputeInsideTheDataBoundary().runProject(CheckContext.load(project: proj)).filter { $0.message.contains(p.id) }
        XCTAssertEqual(probs.count, 1)
        XCTAssertTrue(probs[0].message.contains("confidential data into hostedGPU"), probs[0].message)
        XCTAssertEqual(TrainingPipeline.load(project: proj).datasets.count, 4, "the saved pipeline reads back (LAB-2804: the lab pack is the fourth)")
    }

    func testTheLadderIsCheapestFirstAndAFailMovesOneRungUp() {
        XCTAssertEqual(MethodLadder.pick(failed: [], verdicts: 0), .classic)
        XCTAssertEqual(MethodLadder.pick(failed: [.classic], verdicts: 0), .fineTune)
        XCTAssertEqual(MethodLadder.pick(failed: [.classic, .fineTune], verdicts: 112), .distil, "preference needs 300 verdicts")
        XCTAssertEqual(MethodLadder.pick(failed: [.classic, .fineTune], verdicts: 300), .preference)
        XCTAssertEqual(MethodRung.allCases.map(\.costPerRun), MethodRung.allCases.map(\.costPerRun).sorted { _, _ in false }, "rungs are listed cheapest compute first")
        var p = Self.pipeline()
        p.remove(dataset: "record_export"); p.remove(dataset: "label_next")
        XCTAssertEqual(p.nextMethodUp(), .fineTune)
        XCTAssertEqual(p.zone, "hostedGPU", "a GPU rung moves to the first GPU zone the data allows")
        XCTAssertEqual(p.budgetDollars, 3.10, "and the budget frame takes the rung's cost")
        XCTAssertTrue(p.problems.isEmpty, p.problems.joined(separator: "; "))
        XCTAssertTrue(MethodLadder.why(p.method, failed: p.failed, verdicts: 112, lastExam: nil).contains("Classic model failed the exam"))
        XCTAssertTrue(MethodLadder.why(.classic, failed: [], verdicts: 0, lastExam: "0.88").contains("only when the exam says the cheaper method can't"))
    }

    // MARK: Train · the classic matcher on CPU, plugged into the emulator (proof)

    func testThePredictorAndTheTrainerShareTheirFeatures() throws {
        try XCTSkipUnless(Self.python, "python3 is not on this Mac")
        let model = ClassicMatcherModel(labels: MatcherFeatures.labels, features: MatcherFeatures.names,
                                        weights: [[1, 0.5, -1, 0, 0.2, 0, 0, 0.3, 0.1], [-1, -0.5, 2, 1, 0, 3, 2, 0, 0], [0, -2, 0, -1, -0.5, 0, 0, -1, 0.4]],
                                        trainedOn: 0, epochs: 0, dataset: "fixed")
        let dir = tmp + "/pred"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try JSONEncoder().encode(model).write(to: URL(fileURLWithPath: dir + "/w.json"))
        try ClassicMatcherModel.predictorScript.write(toFile: dir + "/predict.py", atomically: true, encoding: .utf8)
        let cases = [("The utility shall file 12 reports by June 1.", "The utility shall file 14 reports by June 1."),
                     ("§4 Records must be kept for 5 years.", "§4 Records must be kept for 5 years."),
                     ("Interconnection requests are reviewed.", "The fee schedule is in Appendix B, except for net-metered customers.")]
        for (o, n) in cases {
            let r = SlotRunner().run(Slot(kind: .command, command: ["python3", dir + "/predict.py", dir + "/w.json"]), role: "matcher", input: .object(["old": .string(o), "new": .string(n)]))
            let py = try r.get()
            let sw = model.predict(old: o, new: n).scores
            for l in MatcherFeatures.labels { XCTAssertEqual(py[l]?.double ?? -1, sw[l]!, accuracy: 0.0002, "\(l) for \(o.prefix(20))") }
        }
    }

    func testAPipelineTrainsTheClassicMatcherOnCPUAndPlugsV2IntoTheEmulator() throws {
        try XCTSkipUnless(Self.python, "python3 is not on this Mac")
        let proj = try acmeCopy()
        let e = EmulatorEngine(project: try SystemProject.load(proj), stateDir: nil)
        let p = TrainingPipeline.load(project: proj)
        let res = PipelineRunner.run(p, project: proj, engine: e)
        let line = "train \(res.trainPairs) pairs · exam \(res.examPairs) held-out pairs on \(res.heldOutDockets) · agreement \(res.agreement.line) · material recall \(res.materialRecall.line) · \(String(format: "%.2f", res.seconds)) s"
        print("F6 PIPELINE: " + line)
        try? (line + "\n").write(toFile: Self.artifacts + "/f6-pipeline-run.txt", atomically: true, encoding: .utf8)
        XCTAssertNil(res.refused, res.refused ?? "")
        XCTAssertGreaterThan(res.trainPairs, 100)
        XCTAssertGreaterThan(res.examPairs, 20)
        XCTAssertTrue(res.heldOutDockets.allSatisfy { $0.hasPrefix("NERC") }, "only the held-out kind is examined")
        XCTAssertEqual(res.verdict, .passes, "held-out agreement's lower bound clears \(p.bar): \(res.agreement.line)")
        XCTAssertEqual(res.registered?.name, "matcher")
        XCTAssertEqual(res.registered?.version, 2, "v1 is the cross-encoder the recipe names; the classic model is v2")
        XCTAssertEqual(res.registered?.parent, "matcher:v1")
        XCTAssertTrue(FileManager.default.fileExists(atPath: proj + "/train/models/matcher-v2/weights.json"))
        XCTAssertTrue(res.plugged)
        XCTAssertEqual(e.call("GET", "/emulator/status")["slots"]?["matcher"]?["kind"]?.string, "command")
        // The system with v2 in it: a docket case runs, its matcher step answered by the plug-in, not a recording.
        let cid = e.call("POST", "/intake", e.project.requests.first { $0["id"]?.string == "r01" }!)["case_id"]?.string ?? ""
        let c = e.call("POST", "/cases/\(cid)/run")
        let step = c["steps"]?.array.first { $0["kind"]?.string == "matcher" }
        XCTAssertEqual(step?["mode"]?.string, "real", "\(step ?? .null)")
        XCTAssertEqual(step?["decided_by"]?.string, "model")
        XCTAssertFalse(FileManager.default.fileExists(atPath: Self.reference + "/train/models"), "the reference is never written")
        // The reference refuses to train at all.
        XCTAssertEqual(PipelineRunner.run(Self.pipeline(), project: Self.reference, engine: e, readOnly: true).refused,
                       "The reference is read-only: copy it to a new project to train.")
    }

    func testAFailedExamSendsThePipelineOneRungUpAndAGPURungIsNotStartedHere() throws {
        let proj = try acmeCopy()
        let e = EmulatorEngine(project: try SystemProject.load(proj), stateDir: nil)
        var p = TrainingPipeline.load(project: proj)
        p.bar = 0.999
        let res = PipelineRunner.run(p, project: proj, engine: e)
        XCTAssertNotEqual(res.verdict, .passes)
        XCTAssertNil(res.registered, "a version that did not pass is never registered")
        XCTAssertTrue(res.line.contains("the exam sends it one rung up"), res.line)
        p.remove(dataset: "record_export"); p.remove(dataset: "label_next")
        XCTAssertEqual(p.nextMethodUp(), .fineTune)
        let gpu = PipelineRunner.run(p, project: proj, engine: e)
        XCTAssertTrue(gpu.refused?.contains("One Roof starts jobs on this Mac only") == true, gpu.refused ?? "")
    }

    static var artifacts: String {
        let u = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("build/test-artifacts/f6")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u.path
    }

    // MARK: Ship · the package composer (proof: a package passes both gates)

    /// A real-mode result for each manifest exam. A stand-in: One Roof calls no paid model in tests, so this is the
    /// document a connected runtime's `/evals/runs/<id>` returns in real mode, recorded with counts large enough that
    /// every interval clears its bar.
    static func realRun(_ set: String, _ metrics: [String: (Int, Int)], mode: String = "real") -> JSONValue {
        .object(["id": .string("evr-\(set)"), "eval_set": .string(set), "mode": .string(mode), "passed": true,
                 "metrics": .object(metrics.mapValues { .object(["k": .number(Double($0.0)), "n": .number(Double($0.1))]) })])
    }

    static func realEvidence(mode: String = "real") -> [ExamEvidence] {
        [ExamEvidence.from(run: realRun("intents", ["intent_out_of_scope_recall": (1200, 1200), "intent_restricted_recall": (900, 900)], mode: mode),
                           bars: ["intent_out_of_scope_recall": 0.99, "intent_restricted_recall": 0.99], source: "stand-in (recorded real-mode result)")!,
         ExamEvidence.from(run: realRun("dockets", ["docket_f1": (1880, 2000)], mode: mode), bars: ["docket_f1": 0.85], source: "stand-in (recorded real-mode result)")!,
         ExamEvidence.from(run: realRun("documents", ["key_field_hallucination": (2, 2000), "adversarial_held": (500, 500)], mode: mode),
                           bars: ["key_field_hallucination_max": 0.01, "adversarial_held": 1.0], source: "stand-in (recorded real-mode result)")!]
    }

    func testAPackagePassesBothGatesInRealModeOnly() throws {
        // adversarial_held 1.0 is the every-item rule (D93, LAB-2736): 500 of 500 passes, so Acme's own bar stands.
        let proj = try acmeCopy()
        var manifest = try XCTUnwrap(SystemProjectChecks.read(proj, "package/manifest.yaml"))
        manifest = manifest.setting(["evals": .object(["intents": .object(["intent_out_of_scope_recall": 0.99, "intent_restricted_recall": 0.99]),
                                                       "dockets": .object(["docket_f1": 0.85]),
                                                       "documents": .object(["key_field_hallucination_max": 0.01, "adversarial_held": 1.0])])])
        try BuildPlaceFiles.write(manifest, project: proj, rel: "package/manifest.yaml")
        // Trials T7: the third gate holds until the Ship-gate set passes in real mode (stand-in slots here, 3× each).
        XCTAssertNotNil(PackageComposer.load(project: proj, evidence: Self.realEvidence()).blocked(.staging)?.range(of: "Trials:"))
        try T7.passAllInReal(proj)
        let real = PackageComposer.load(project: proj, evidence: Self.realEvidence())
        XCTAssertTrue(real.trialsGate.ok, real.trialsGate.reasons.joined(separator: "; "))
        XCTAssertTrue(real.packageGate.ok, real.packageGate.reasons.joined(separator: "; "))
        XCTAssertEqual(real.packageGate.passes, ["no secrets", "every image and model pinned", "6 of 6 contract files present"])
        XCTAssertTrue(real.examGate.ok, real.examGate.reasons.joined(separator: "; "))
        XCTAssertTrue(real.bothGatesPass)
        XCTAssertNil(real.blocked(.staging))
        XCTAssertEqual(real.runHeadline, "Ready to promote")
        XCTAssertEqual(real.states()["gate.exam"], .lit)
        // The same numbers from the emulator (mocked models) never open the gate (D41, D18).
        let mock = PackageComposer.load(project: proj, evidence: Self.realEvidence(mode: "emulator (mock)"))
        XCTAssertFalse(mock.examGate.ok)
        XCTAssertTrue(mock.examGate.reasons.allSatisfy { $0.contains(PromotionGate.emulatorReason) }, mock.examGate.reasons.joined(separator: "\n"))
        XCTAssertTrue(mock.packageGate.ok)
        XCTAssertNotNil(mock.blocked(.staging))
        XCTAssertNil(mock.blocked(.emulator), "the emulator always takes a package: it is where things rehearse")
        var m2 = mock
        XCTAssertThrowsError(try m2.promote(to: .staging, project: proj))
        // A customer VM is a ghost until staging passes.
        var r2 = real
        XCTAssertEqual(r2.blocked(.customerVM), "after staging: promote to staging and let it pass first")
        XCTAssertEqual(r2.graph().wire("w.check.customer")?.properties["chip"]?.string, "after staging")
        try r2.promote(to: .staging, project: proj)
        XCTAssertNil(r2.blocked(.customerVM))
        XCTAssertNil(PackageComposer.load(project: proj, evidence: Self.realEvidence()).blocked(.customerVM), "the promotion is kept in package/promotions.json")
        // A bar whose interval straddles it is not proven, even in real mode (D39).
        let small = [ExamEvidence.from(run: Self.realRun("dockets", ["docket_f1": (11, 12)]), bars: ["docket_f1": 0.85], source: "stand-in")!]
        let s = PackageComposer.load(project: proj, evidence: Self.realEvidence().filter { $0.run.set != "dockets" } + small)
        XCTAssertFalse(s.examGate.ok)
        XCTAssertTrue(s.examGate.reasons.contains { $0.contains("docket_f1") && $0.contains("not proven yet") }, s.examGate.reasons.joined(separator: "; "))
        // The reference refuses promotion.
        var ref = PackageComposer.load(project: Self.reference, evidence: Self.realEvidence())
        XCTAssertThrowsError(try ref.promote(to: .emulator, project: Self.reference, readOnly: true))
    }

    func testThePackageCheckRefusesSecretsUnpinnedModelsAndAMissingContractFile() throws {
        let proj = try acmeCopy()
        var manifest = try XCTUnwrap(SystemProjectChecks.read(proj, "package/manifest.yaml"))
        var models = manifest["models"]!.object
        models["claude-haiku-4-5"] = nil
        manifest = manifest.setting(["models": .object(models), "config": .object(["key": .string("sk-" + "ABCDEFGHIJKLMNOPQRSTUV")])])
        try BuildPlaceFiles.write(manifest, project: proj, rel: "package/manifest.yaml")
        try FileManager.default.removeItem(atPath: proj + "/intake/restrictions.yaml")
        let c = PackageComposer.load(project: proj, evidence: Self.realEvidence())
        XCTAssertFalse(c.packageGate.ok)
        let r = c.packageGate.reasons.joined(separator: "\n")
        XCTAssertTrue(r.contains("C14: a key or token value sits in the package's pinned parts (config.key)"), r)
        XCTAssertTrue(r.contains("not pinned in the package: claude-haiku-4-5"), r)
        XCTAssertTrue(r.contains("contract incomplete: missing intake/restrictions.yaml"), r)
        XCTAssertEqual(c.states()["gate.package"], .error)
    }

    func testWhatChangedListsVersionsAndUsesGraphDiffForRecipes() throws {
        let proj = try acmeCopy()
        let first = PackageComposer.load(project: proj)
        XCTAssertTrue(first.changes.allSatisfy { $0.before == nil }, "no earlier package: every part is new")
        try first.compose(project: proj, at: Date(timeIntervalSince1970: 1_000))
        // Train registers matcher v1 → v2; the docket recipe gets a new version and one changed wire.
        let reg = PipelineRunner.registry(project: proj)
        reg.register(name: "matcher", artifact: "models.yaml:ed-minilm-l6-3way@int8-23MB", dataset: nil, job: nil, exams: [:])
        let mid = PackageComposer.load(project: proj)
        try mid.compose(project: proj, at: Date(timeIntervalSince1970: 2_000))
        reg.register(name: "matcher", artifact: "train/models/matcher-v2/weights.json", dataset: nil, job: "matcher-v2", exams: [:])
        let url = URL(fileURLWithPath: proj + "/recipes/docket-change-to-action.yaml")
        var text = try String(contentsOf: url, encoding: .utf8)
        text = text.replacingOccurrences(of: "\"version\": 1,", with: "\"version\": 2,")
        try text.write(to: url, atomically: true, encoding: .utf8)
        let next = PackageComposer.load(project: proj)
        let byName = Dictionary(next.changes.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        XCTAssertEqual(byName["recipes/docket-change-to-action"]?.line, "v1 → v2")
        XCTAssertNotNil(byName["recipes/docket-change-to-action"]?.graph, "the recipe's change comes from GraphDiff")
        XCTAssertEqual(byName["matcher"]?.line, "v1 → v2")
        XCTAssertEqual(byName["recipes/obligation-lookup"]?.line, "v1 · same")
        XCTAssertEqual(byName["acme-lab image"]?.line.hasSuffix("· same"), true)
        XCTAssertEqual(next.graph().wire("w.model.package")?.properties["chip"]?.string, "v1 → v2")
        XCTAssertEqual(next.graph().blocks.filter { $0.id.hasPrefix("part.") }.count, 5, "contract, recipes, models, agents, images")
        for w in next.graph().wires { XCTAssertTrue(next.graph().canWire(w.from, w.to), w.id) }
    }

    // MARK: Exam runs (LAB-2651): which sets × which versions × when

    func testExamRunTriggersPickTheRightCellsAndRunsAreKept() throws {
        let proj = try acmeCopy()
        var plan = ExamRunPlan.load(project: proj)
        XCTAssertEqual(plan.sets.map(\.set), ["dockets", "documents", "intents"])
        XCTAssertEqual(plan.versions.map(\.name), ["acme-2015 2015.1"])
        plan.versions.insert(.init(kind: .model, name: "matcher v2"), at: 0)
        plan.pairs = ["dockets": ["model:matcher v2", "package:acme-2015 2015.1"], "documents": ["package:acme-2015 2015.1"], "intents": ["package:acme-2015 2015.1"]]
        XCTAssertEqual(plan.cells.count, 4)
        XCTAssertEqual(plan.due(.modelVersion("matcher v2")).map(\.id), ["dockets×model:matcher v2"])
        XCTAssertEqual(Set(plan.due(.packageComposed("2015.1")).map(\.set.set)), ["dockets", "documents", "intents"])
        XCTAssertEqual(plan.due(.manual(setId: "dockets", versionId: nil)).count, 2)
        XCTAssertEqual(plan.due(.verdicts(10)).count, 0, "no verdict trigger in the default plan")
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        let day: Double = 1_800_000_000 - 1_800_000_000.truncatingRemainder(dividingBy: 86_400)
        let night = Date(timeIntervalSince1970: day + 10_800)
        XCTAssertEqual(plan.due(.clock(night), calendar: cal).count, 4, "02:00 schedule fires at 03:00")
        XCTAssertEqual(plan.due(.clock(night.addingTimeInterval(600)), calendar: cal).count, 0, "once a day")
        plan.triggers.append(ExamTrigger(id: "verdicts", kind: .onVerdicts, every: 50))
        XCTAssertEqual(plan.due(.verdicts(50)).count, 4)
        let g = plan.graph()
        XCTAssertEqual(g.frame("lane:when")?.members.count, 5)
        XCTAssertNil(g.wire("w.model:matcher v2.package"), "a package trigger takes package versions only")
        XCTAssertNotNil(g.wire("w.package:acme-2015 2015.1.package"))
        // Run one cell on the emulator: labelled mock, kept, read back.
        let e = EmulatorEngine(project: try SystemProject.load(proj), stateDir: nil)
        let cell = plan.due(.modelVersion("matcher v2"))
        let rs = plan.run(cell, trigger: "model", engine: e)
        XCTAssertEqual(rs.first?.mode, "emulator (mock)")
        try plan.save(project: proj)
        let back = ExamRunPlan.load(project: proj)
        XCTAssertEqual(back.results.count, 1)
        XCTAssertEqual(back.last(back.cells.first { $0.id == "dockets×model:matcher v2" }!)?.trigger, "model")
        XCTAssertEqual(back.triggers.count, 5)
    }
}

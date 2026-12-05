import XCTest
@testable import OneRoofCore

/// LAB-2644 · LAB-2638 · LAB-2639 · LAB-2640 · V2 F9 batch 3 (build plan items 60–63): watch blocks (drift), the shadow
/// block and the exam schedule; the capability overlay and the run bar's projection; the Harness hooks; templates and
/// the factory blueprint import. Every write goes to a copy; the reference is hashed before and after; no model is
/// called (every answer is a recording, a stub or the classic matcher in process).
final class F9Batch3Tests: XCTestCase {
    static var reference: String { ReferenceManifestTests.reference }
    var tmp = ""

    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("f9b3-\(UUID().uuidString.prefix(8))").path
        try FileManager.default.createDirectory(atPath: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(atPath: tmp) }

    func acmeCopy() throws -> String {
        let p = tmp + "/acme-\(UUID().uuidString.prefix(6))"
        try FileManager.default.copyItem(atPath: Self.reference, toPath: p)
        try? FileManager.default.removeItem(atPath: p + "/emulator-state")
        var sys = try XCTUnwrap(SystemProjectChecks.read(p, "system.yaml"))
        sys = sys.setting(["read_only": false])
        try BuildPlaceFiles.write(sys, project: p, rel: "system.yaml")
        _ = try? ProjectManifest.refresh(project: p, paths: ["system.yaml"])
        return p
    }

    static func date(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }

    static var artifacts: String {
        let u = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("build/test-artifacts/f9b3")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u.path
    }

    static func referenceHash() -> String { RunStore.combined(RunStore.fileHashes(reference)) }

    /// matcher v2 in the copy's registry, trained on this Mac's CPU (F6's classic rung); the plug-in goes to a throwaway
    /// emulator, so the engines the tests use keep the recorded cross-encoder as the live matcher.
    static func trainMatcherV2(_ p: String) throws {
        let throwaway = EmulatorEngine(project: try SystemProject.load(p), stateDir: nil)
        let res = PipelineRunner.run(TrainingPipeline.load(project: p), project: p, engine: throwaway, python: "/usr/bin/true")
        XCTAssertEqual(res.registered?.version, 2, res.refused ?? res.line)
        // Train writes the registry and the model folder without manifest entries (F6; open issue): listed here so the
        // copy's manifest check stays meaningful for what this batch writes.
        let train = SystemProjectChecks.checkManifest(p).findings.filter { !$0.ok && $0.message == "not in the manifest" }.map(\.file)
        XCTAssertTrue(train.allSatisfy { $0.hasPrefix("train/") }, "\(train)")
        _ = try ProjectManifest.refresh(project: p, paths: train)
    }

    /// Every docket of the project sent through intake as r01 sends GO 166 (its text, the docket pair), and run.
    static func runDockets(_ e: EmulatorEngine) {
        guard let r01 = e.project.requests.first(where: { $0["id"]?.string == "r01" }) else { return }
        for ref in e.dockets() {
            var body = r01
            if case .object(var o) = body { o["expected"] = nil; o["teaches"] = nil; o["id"] = nil; o["attachments"] = .array([.object(["kind": "docket_pair", "ref": .string(ref)])]); body = .object(o) }
            if let cid = e.call("POST", "/intake", body)["case_id"]?.string { _ = e.call("POST", "/cases/\(cid)/run") }
        }
    }

    // MARK: Drift (LAB-2644)

    func testPSIIsZeroOnTheSameSharesAndGrowsWithTheShift() {
        let base = LabelDistribution(["equivalent": 60, "material": 30, "unrelated": 10])
        XCTAssertEqual(DriftMetric.psi(baseline: base, recent: LabelDistribution(["equivalent": 6, "material": 3, "unrelated": 1])), 0, accuracy: 1e-12)
        let small = DriftMetric.psi(baseline: base, recent: LabelDistribution(["equivalent": 55, "material": 35, "unrelated": 10]))
        let big = DriftMetric.psi(baseline: base, recent: LabelDistribution(["material": 100]))
        XCTAssertLessThan(small, 0.1)
        XCTAssertGreaterThan(big, 0.2)
        XCTAssertTrue(DriftMetric.psi(baseline: base, recent: LabelDistribution(["inserted": 5])).isFinite, "a label the baseline never saw stays finite")
        XCTAssertEqual(DriftMetric.tvd(baseline: base, recent: LabelDistribution(["material": 1])), 0.7, accuracy: 1e-9)
        XCTAssertEqual(base.line, "equivalent 60% · material 30% · unrelated 10%")
    }

    func testADriftWatchOnTheMatcherHoldsOnItsBaselineAndFlagsAShiftedSlot() throws {
        let p = try acmeCopy()
        let e = EmulatorEngine(project: try SystemProject.load(p), stateDir: nil)
        var d = WatchDesign.load(project: p)
        XCTAssertFalse(d.written, "the default watch is drawn, not written")
        XCTAssertEqual(d.watches.map(\.target), ["docket-change-to-action/matcher"], "the default watch sits on the classic model slot")
        XCTAssertEqual(d.slots["docket-change-to-action/matcher"], "matcher")
        var w = try XCTUnwrap(d.watches.first)
        XCTAssertEqual(WatchRunner.read(w, engine: e).verdict, .noBaseline)
        XCTAssertThrowsError(try WatchRunner.baseline(w, engine: e)) { XCTAssertTrue($0.localizedDescription.contains("no case in the record")) }
        // Every docket through the system (intake, then the recipe): the record's baseline.
        Self.runDockets(e)
        w = try WatchRunner.baseline(w, engine: e, at: Self.date("2026-12-05T10:00:00Z"))
        let base = try XCTUnwrap(w.baseline)
        XCTAssertGreaterThan(w.baselineCases, 5)
        XCTAssertGreaterThan(base.total, 50, "label counts over every scored pair")
        try d.updateWatch(w.id) { $0 = w }
        let holds = WatchRunner.read(w, engine: e)
        XCTAssertEqual(holds.verdict, .holds, holds.line)
        XCTAssertEqual(holds.psi ?? -1, 0, accuracy: 1e-9)
        XCTAssertTrue(holds.chip.hasPrefix("PSI 0.00 < 0.20"), holds.chip)
        // A slot that now calls every pair material: the newest cases drift.
        let put = e.handle(method: "PUT", path: "/emulator/slots/matcher", body: .object(["kind": "command", "command": .array(["/bin/cat"]), "timeout": 5]))
        XCTAssertTrue((200..<300).contains(put.status), "\(put.json ?? .null)")
        e.slotRunner.stub = { _, _, _ in .success(.object(["equivalent": 0.02, "material": 0.97, "unrelated": 0.01])) }
        Self.runDockets(e)
        let drifted = WatchRunner.read(w, engine: e)
        XCTAssertEqual(drifted.verdict, .drifted, drifted.line)
        XCTAssertGreaterThan(drifted.psi ?? 0, w.bar)
        XCTAssertTrue(drifted.line.hasPrefix("matcher-drift drifted: PSI"), drifted.line)
        // The file: the watch with its baseline, read back; the manifest stays green.
        XCTAssertEqual(try d.save(project: p), [WatchDesign.file])
        let back = WatchDesign.load(project: p)
        XCTAssertTrue(back.written)
        XCTAssertEqual(back.watch(w.id)?.baseline, base)
        XCTAssertEqual(back.watch(w.id)?.baselineFrom, w.baselineFrom)
        XCTAssertTrue(SystemProjectChecks.checkManifest(p).ok)
        XCTAssertEqual(try d.save(project: p), [], "an unchanged design writes nothing")
        // Refusals keep the watch as it was.
        XCTAssertThrowsError(try d.updateWatch(w.id) { $0.bar = 5 })
        XCTAssertThrowsError(try d.addWatch(on: "docket-change-to-action/guard")) { XCTAssertTrue($0.localizedDescription.contains("not a model slot")) }
        var ref = WatchDesign.load(project: Self.reference)
        XCTAssertThrowsError(try ref.addWatch(on: "docket-change-to-action/matcher")) { XCTAssertTrue($0.localizedDescription.contains("read-only")) }
    }

    // MARK: Shadow (LAB-2644: the proof)

    func testTheShadowRunsMatcherV2BesideTheMatcherShowsDisagreementsAndNeverReachesAWrite() throws {
        let refHash = Self.referenceHash()
        let p = try acmeCopy()
        try Self.trainMatcherV2(p)
        let e = EmulatorEngine(project: try SystemProject.load(p), stateDir: nil)
        var d = WatchDesign.load(project: p)
        XCTAssertEqual(d.versions, ["matcher v1", "matcher v2"])
        let s = try XCTUnwrap(d.shadows.first, "a registry v2 draws a shadow beside the matcher")
        XCTAssertEqual(s.candidate, "matcher v2")
        XCTAssertEqual(s.beside, "docket-change-to-action/matcher")
        XCTAssertEqual(d.problems, [])
        // What the emulator holds before: cases, outbox, stand-in writes, audit, slots, the project's files.
        let before = (cases: e.call("GET", "/cases")["count"]?.double, outbox: e.outboxRecords.count, standIn: e.standInRecords.count,
                      audit: e.call("GET", "/audit?limit=100000")["count"]?.double, slots: e.call("GET", "/emulator/status")["slots"], files: RunStore.fileHashes(p))
        let run = WatchRunner.shadow(s, engine: e, project: p)
        XCTAssertNil(run.refused, run.refused ?? "")
        XCTAssertEqual(run.samples, ["r01", "r02"], "the samples that carry a docket pair")
        XCTAssertGreaterThan(run.pairs.count, 20)
        XCTAssertFalse(run.disagreements.isEmpty, "matcher v2 is a first rung: it disagrees with the cross-encoder somewhere")
        XCTAssertGreaterThan(run.agreement.rate ?? 0, 0.5)
        XCTAssertTrue(run.disagreements.allSatisfy { $0.incumbent != $0.candidate && !$0.old.isEmpty })
        XCTAssertEqual(run.writes, 0)
        XCTAssertTrue(run.line.contains("never shipped, 0 writes"), run.line)
        try? (run.line + "\n" + run.disagreements.prefix(5).map { "\($0.sample) #\($0.index + 1): live \($0.incumbent) · v2 \($0.candidate)" }.joined(separator: "\n") + "\n")
            .write(toFile: Self.artifacts + "/f9b3-shadow-run.txt", atomically: true, encoding: .utf8)
        // Nothing reached a write: no case, no outbox record, no stand-in write, no audit line, no slot change, no file.
        XCTAssertEqual(e.call("GET", "/cases")["count"]?.double, before.cases)
        XCTAssertEqual(e.outboxRecords.count, before.outbox)
        XCTAssertEqual(e.standInRecords.count, before.standIn)
        XCTAssertEqual(e.call("GET", "/audit?limit=100000")["count"]?.double, before.audit)
        XCTAssertEqual(e.call("GET", "/emulator/status")["slots"], before.slots, "the live slot is still the recorded cross-encoder")
        XCTAssertEqual(RunStore.fileHashes(p), before.files)
        // On the canvas the shadow feeds only its disagreement list; a wire to anything else is refused (W1).
        let g = d.graph(shadowRuns: [s.id: run])
        XCTAssertEqual(g.wires.filter { $0.from.block == WatchDesign.shadowBlock(s.id) }.map(\.to.block), [WatchDesign.sinkBlock(s.id)])
        XCTAssertEqual(g.wire("d.\(s.id)")?.properties["chip"]?.string, run.chip)
        XCTAssertEqual(ShadowRule.problems(g), [])
        var bad = g
        bad.blocks.append(Block(id: "write", kind: .write, typeRef: TypeRef(.write, "write", inputs: ["answers"]), label: "write"))
        bad.wires.append(GraphWire(id: "leak", from: PortRef(WatchDesign.shadowBlock(s.id), "answers"), to: PortRef("write", "answers")))
        XCTAssertEqual(ShadowRule.problems(bad).map(\.check), ["W1"])
        XCTAssertTrue(ShadowRule.problems(bad).first?.message.contains("never ships") == true)
        // The file says so too; a candidate that is not in the registry is refused.
        XCTAssertThrowsError(try d.addShadow(beside: s.beside, candidate: "matcher v9")) { XCTAssertTrue($0.localizedDescription.contains("not in the registry")) }
        XCTAssertNoThrow(try d.remove(s.id))
        XCTAssertNoThrow(try d.addShadow(beside: s.beside, candidate: "matcher v2"))
        XCTAssertEqual(try d.save(project: p), [WatchDesign.file])
        XCTAssertEqual(SystemProjectChecks.read(p, WatchDesign.file)?["shadows"]?[0]?["ships"]?.bool, false)
        XCTAssertTrue(SystemProjectChecks.checkManifest(p).ok)
        XCTAssertEqual(Self.referenceHash(), refHash, "the reference is never written")
    }

    // MARK: The exam schedule (triggers)

    func testTheExamScheduleIsTriggersAndAFailedScheduledExamStartsWhatItNames() throws {
        let p = try acmeCopy()
        // A bar no sample proves, so the scheduled exam fails on the emulator.
        var set = try XCTUnwrap(SystemProjectChecks.read(p, "evals/sets/dockets.yaml"))
        set = set.setting(["must_pass": .object(["docket_f1": 1.01])])
        try BuildPlaceFiles.write(set, project: p, rel: "evals/sets/dockets.yaml")
        _ = try ProjectManifest.refresh(project: p, paths: ["evals/sets/dockets.yaml"])
        var d = WatchDesign.load(project: p)
        let sched = try d.scheduleExam("dockets")
        let fail = try d.onExamFail("dockets", starts: "pipeline:train")
        XCTAssertThrowsError(try d.scheduleExam("nope")) { XCTAssertTrue($0.localizedDescription.contains("not an exam set")) }
        XCTAssertEqual(d.schedule.map(\.id), [sched])
        XCTAssertEqual(d.schedule.first?.sentence, "every day at 02:00")
        XCTAssertEqual(d.onFail.map(\.id), [fail])
        XCTAssertEqual(d.problems, [])
        XCTAssertEqual(try d.save(project: p), [TriggerDesign.file], "the schedule lives in triggers.yaml; no watch was changed")
        // The Emulator's Triggers tab reads the same file.
        XCTAssertEqual(TriggerDesign.load(project: p).trigger(sched)?.starts, "exam:dockets")
        XCTAssertEqual(CrossPlaceChecks.run(project: p).problems.filter { $0.check == "X9" }.map(\.message), [], "triggers.yaml matches its schema")
        // The canvas: schedule → exam → failed → Train.
        let g = WatchDesign.load(project: p).graph()
        XCTAssertEqual(g.wire("starts:\(sched)")?.to.block, WatchDesign.examBlock("dockets"))
        XCTAssertEqual(g.wire("fail:\(fail)")?.from.block, WatchDesign.examBlock("dockets"))
        XCTAssertEqual(g.wire("starts:\(fail)")?.to.block, TriggerDesign.targetBlock("pipeline:train"))
        // 02:00 UTC: the exam runs on the emulator, fails its bar, and the failure queues Train.
        let e = EmulatorEngine(project: try SystemProject.load(p), stateDir: nil)
        var plan = ExamRunPlan.load(project: p)
        let back = WatchDesign.load(project: p)
        let fires = WatchRunner.runDueExams(back, now: Self.date("2026-12-07T02:00:30Z"), lastFired: [:], engine: e, project: try SystemProject.load(p), plan: &plan)
        XCTAssertEqual(fires.map(\.trigger), [sched])
        let f = try XCTUnwrap(fires.first)
        XCTAssertEqual(f.set, "dockets")
        XCTAssertTrue(f.failed, "\(f.results)")
        XCTAssertTrue(f.results.allSatisfy { $0.mode == "emulator (mock)" && $0.trigger == "schedule:\(sched)" })
        XCTAssertEqual(f.started.map(\.outcome), ["queued"], "a failed exam starts Train (queued: the emulator only runs recipes)")
        XCTAssertEqual(plan.results.count, f.results.count, "the run is kept in the exam-run plan")
        XCTAssertTrue(WatchRunner.runDueExams(back, now: Self.date("2026-12-07T02:10:00Z"), lastFired: [sched: Self.date("2026-12-07T02:00:30Z")], engine: e,
                                               project: try SystemProject.load(p), plan: &plan).isEmpty, "once a day")
    }

    // MARK: Capability overlay and projection (LAB-2638)

    func testEveryRuleNamesOneOfThe85AndTheDocketRecipesBlocksAreLit() throws {
        XCTAssertEqual(Blueprint.all.count, 85)
        XCTAssertEqual(CapabilityOverlay.ids.count, 85)
        let g = try ProjectCheck.graph(Self.reference, "recipes/docket-change-to-action.yaml")
        let m = CapabilityOverlay.blocks(g)
        XCTAssertTrue(m["matcher"]?.contains("agents:Classic models") == true, "\(m["matcher"] ?? [])")
        XCTAssertTrue(m["guard"]?.contains("factory:Validators and guards") == true, "\(m["guard"] ?? [])")
        XCTAssertTrue(m["checker"]?.contains("factory:Citation verifier") == true, "\(m["checker"] ?? [])")
        XCTAssertTrue(m["shortlist"]?.contains("factory:Retrieval") == true)
        XCTAssertTrue(m["interpreter"]?.contains("agents:Closed models") == true, "\(m["interpreter"] ?? [])")
        let writes = g.blocks.filter { $0.kind == .write }.map(\.id)
        XCTAssertFalse(writes.isEmpty)
        for w in writes { XCTAssertTrue(m[w]?.contains("factory:Outbox and idempotency") == true, w) }
        XCTAssertTrue(m.values.allSatisfy { $0.allSatisfy(CapabilityOverlay.ids.contains) })
        XCTAssertGreaterThan(CapabilityOverlay.coverage(g).count, 10)
    }

    func testAcmesMapShowsItsCoverageOfThe85() throws {
        let c = CapabilityOverlay.coverage(project: Self.reference)
        try? (c.line + "\ndark:\n" + c.dark.map { "  \($0.id)" }.joined(separator: "\n") + "\n").write(toFile: Self.artifacts + "/f9b3-acme-coverage.txt", atomically: true, encoding: .utf8)
        print("F9B3 COVERAGE: " + c.line)
        XCTAssertEqual(c.total, 85)
        XCTAssertGreaterThan(c.count, 55, c.line)
        XCTAssertLessThan(c.count, 85, "Acme on the emulator does not exercise everything: \(c.line)")
        for s in Blueprint.stages { XCTAssertGreaterThan(c.byStage(s).lit, 0, "\(s.title): \(c.line)") }
        // Each lit tile names what lights it: a map block or a project file.
        XCTAssertTrue(c.exercised.values.allSatisfy { !$0.isEmpty })
        XCTAssertTrue(c.exercised["intake:Input safety gate"]?.contains("intake.input_gate") == true)
        XCTAssertTrue(c.exercised["evals:Golden sets"]?.contains("file:evals/sets/dockets.yaml") == true)
        // Not on the emulator reference: no drift watch, no shadow, no registry until Train runs.
        XCTAssertNil(c.exercised["evals:Drift monitoring"])
        XCTAssertNil(c.exercised["evals:Shadow and A/B"])
        XCTAssertNil(c.exercised["train:Model registry"])
        // A copy with a trained matcher v2 and a saved watch and shadow lights those three.
        let p = try acmeCopy()
        try Self.trainMatcherV2(p)
        var d = WatchDesign.load(project: p)
        d.written = true
        try d.save(project: p)
        let c2 = CapabilityOverlay.coverage(project: p)
        for id in ["evals:Drift monitoring", "evals:Shadow and A/B", "train:Model registry"] { XCTAssertNotNil(c2.exercised[id], id) }
        XCTAssertEqual(c2.count, c.count + 3 + (c.exercised["ship:Canary and shadow"] == nil ? 1 : 0), c2.line)
    }

    func testTheProjectionWeighsTheRecordsBlockFiguresByThePathsTheStoriesTook() throws {
        let p = try acmeCopy()
        let g = try ProjectCheck.graph(p, "recipes/docket-change-to-action.yaml")
        let paths = CostProjection.paths(g)
        XCTAssertFalse(paths.isEmpty)
        XCTAssertTrue(paths.allSatisfy { $0.first == paths[0].first }, "every path starts at the request: \(paths.map { $0.first ?? "" })")
        // Nothing run yet: stand-ins, equal weights.
        let cold = CostProjection.project(g, figures: CostProjection.figures(g, cases: []))
        XCTAssertTrue(cold.usesStandIns)
        XCTAssertTrue(cold.weightsFrom.hasPrefix("equal weights"))
        XCTAssertEqual(cold.paths.reduce(0) { $0 + $1.weight }, 1, accuracy: 1e-9)
        // r01 through the emulator: the record's figures (the matcher's mock calls are stand-ins × its pairs).
        let e = EmulatorEngine(project: try SystemProject.load(p), stateDir: nil)
        let cid = try XCTUnwrap(e.call("POST", "/intake", e.project.requests.first { $0["id"]?.string == "r01" }!)["case_id"]?.string)
        let c = e.call("POST", "/cases/\(cid)/run")
        let f = CostProjection.figures(g, cases: [c])
        XCTAssertEqual(f["matcher"]?.source, .standIn)
        let pairs = c["steps"]?.array.first { $0["block_id"]?.string == "matcher" }?["input"]?["pairs"]?.double ?? 0
        XCTAssertEqual(f["matcher"]?.usd ?? 0, 0.00002 * pairs, accuracy: 1e-9)
        XCTAssertEqual(f["guard"]?.source, .record, "code ran for real: its milliseconds are measured")
        // The story's path: every block r01 visited and the hops it took.
        var visited = Set(c["steps"]?.array.compactMap { $0["block_id"]?.string } ?? [])
        for h in c["path"]?["hops"]?.array ?? [] { if let a = h["from"]?.string { visited.insert(a) }; if let b = h["to"]?.string { visited.insert(b) } }
        let warm = CostProjection.project(g, figures: f, visits: [visited, visited, visited], weightsFrom: "3 stories")
        let taken = try XCTUnwrap(warm.paths.max { $0.weight < $1.weight })
        XCTAssertEqual(taken.weight, 1, accuracy: 1e-9, "every story took one path")
        XCTAssertEqual(taken.seen, 3)
        XCTAssertEqual(warm.perCaseUSD, taken.usd, accuracy: 1e-12)
        XCTAssertEqual(warm.p50Seconds, taken.seconds, accuracy: 1e-12)
        XCTAssertTrue(warm.runBarLine.hasPrefix("projected $"), warm.runBarLine)
        XCTAssertTrue(warm.runBarLine.contains("a case · p50 "), warm.runBarLine)
        XCTAssertTrue(warm.detail.contains("weighted by 3 stories"), warm.detail)
        // The loader: the emulator's record for this recipe, and Trials' newest run (none in an empty store).
        let store = RunStore(base: tmp + "/runs", key: "acme")
        let loaded = CostProjection.load(project: p, recipe: "docket-change-to-action", graph: g, engine: e, store: store)
        XCTAssertEqual(loaded.figures["matcher"], f["matcher"])
        XCTAssertTrue(loaded.weightsFrom.hasPrefix("equal weights"))
        try? (warm.runBarLine + " · " + warm.detail + "\n").write(toFile: Self.artifacts + "/f9b3-projection.txt", atomically: true, encoding: .utf8)
    }

    // MARK: Harness hooks (LAB-2639: the proof)

    func testAHeadlessRequestRehearseExamPackageRunReturnsJSONAtEachStep() async throws {
        let refHash = Self.referenceHash()
        let wb = try HeadlessWorkbench(project: Self.reference, store: RunStore(base: tmp + "/runs", key: "acme"))
        XCTAssertTrue(wb.readOnly)
        let stream = wb.events.stream()
        let collector = Task { () -> [WorkbenchEvent] in var out: [WorkbenchEvent] = []; for await e in stream { out.append(e) }; return out }
        let steps = wb.endToEnd(sample: "r01")
        XCTAssertEqual(steps.map(\.step), ["request", "rehearse", "exam", "package"])
        for s in steps {
            XCTAssertEqual(s.json["step"]?.string, s.step)
            XCTAssertNotNil(s.json["ok"]?.bool)
            XCTAssertNoThrow(try JSONSerialization.data(withJSONObject: s.json.any), "\(s.step) is JSON")
        }
        XCTAssertTrue(steps.allSatisfy(\.ok), steps.map { "\($0.step): \($0.json["reason"]?.string ?? "ok")" }.joined(separator: "; "))
        let req = steps[0].json
        XCTAssertEqual(req["recipe"]?.string, "docket-change-to-action")
        XCTAssertNotNil(req["case_id"]?.string)
        let verdict = try XCTUnwrap(steps[1].json["verdict"])
        XCTAssertEqual(verdict["sample"]?.string, "r01")
        XCTAssertEqual(verdict["pass"]?.bool, true, steps[1].text.prefix(600).description)
        XCTAssertTrue((verdict["path"]?.array.count ?? 0) > 3, "{sample, path: [blockIDs], outcome, expected, pass}")
        XCTAssertEqual(steps[2].json["set"]?.string, "dockets")
        XCTAssertEqual(steps[2].json["mode"]?.string, "emulator (mock)")
        XCTAssertEqual(steps[2].json["promotes"]?.bool, false, "a mock exam never promotes (D18)")
        let pkg = steps[3].json
        XCTAssertEqual(pkg["gates"]?["exam"]?["ok"]?.bool, false, "no real-mode exam on this Mac")
        XCTAssertEqual(pkg["targets"]?["emulator"]?.string, "open")
        XCTAssertNotNil(pkg["gates"]?["package"]?["reasons"])
        try? steps.map(\.text).joined(separator: "\n").write(toFile: Self.artifacts + "/f9b3-harness-e2e.json", atomically: true, encoding: .utf8)
        // The event stream saw every step, in order.
        wb.events.finish()
        let seen = await collector.value
        XCTAssertEqual(seen, wb.events.history)
        XCTAssertEqual(seen.first, .requested(sample: "r01", caseId: req["case_id"]?.string, decision: "route", recipe: "docket-change-to-action"))
        XCTAssertTrue(seen.contains { if case .rehearseStep(_, "r01", _, _) = $0 { return true }; return false })
        XCTAssertTrue(seen.contains(.rehearsed(recipe: "docket-change-to-action", sample: "r01", result: "pass")))
        XCTAssertTrue(seen.contains { if case .examRan("dockets", _, "emulator (mock)") = $0 { return true }; return false })
        XCTAssertTrue(seen.contains { if case .packaged = $0 { return true }; return false })
        XCTAssertEqual(Self.referenceHash(), refHash, "a headless run on the reference writes nothing")
    }

    func testEveryWorkbenchOpensAndChecksHeadlessAndARecipeIsEditedAndSaved() throws {
        let p = try acmeCopy()
        let wb = try HeadlessWorkbench(project: p, store: RunStore(base: tmp + "/runs", key: "acme"))
        for w in ["recipe:docket-change-to-action", "document-to-record"] + HarnessWorkbench.places {
            let o = wb.open(HarnessWorkbench(w))
            XCTAssertTrue(o.ok, "\(w): \(o.json["reason"]?.string ?? "")")
            XCTAssertFalse(o.json["graph"]?["blocks"]?.array.isEmpty ?? true, w)
            let c = wb.check(HarnessWorkbench(w))
            XCTAssertNotNil(c.json["errors"]?.double, w)
        }
        XCTAssertTrue(wb.check(.recipe("docket-change-to-action")).ok, "Acme's recipes are clean")
        // An edit by stable ids: a wire's sentence; saved through the codec (only that line changes); checks stay clean.
        let g = try ProjectCheck.graph(p, "recipes/docket-change-to-action.yaml")
        let wire = try XCTUnwrap(g.wires.first { $0.says != nil })
        let before = try String(contentsOfFile: p + "/recipes/docket-change-to-action.yaml", encoding: .utf8)
        let ed = wb.edit(.recipe("docket-change-to-action"), try XCTUnwrap(WorkbenchEdit(json: .object(["op": "set-wire-says", "wire": .string(wire.id), "says": "Said by the harness."]))))
        XCTAssertTrue(ed.ok, ed.text)
        XCTAssertEqual(wb.save(.recipe("docket-change-to-action")).json["files"]?.array.count, 1)
        let after = try String(contentsOfFile: p + "/recipes/docket-change-to-action.yaml", encoding: .utf8)
        let changed = zip(before.split(separator: "\n", omittingEmptySubsequences: false), after.split(separator: "\n", omittingEmptySubsequences: false)).filter { $0 != $1 }
        XCTAssertEqual(changed.count, 1, "only the wire's sentence changed")
        XCTAssertTrue(after.contains("Said by the harness."))
        XCTAssertTrue(wb.check(.recipe("docket-change-to-action")).ok)
        XCTAssertTrue(SystemProjectChecks.checkManifest(p).ok)
        // A bad edit says why; the reference refuses edits; a place workbench is edited through its design.
        XCTAssertFalse(wb.edit(.recipe("docket-change-to-action"), .removeWire("nope")).ok)
        XCTAssertFalse(wb.edit(.place("triggers"), .setSetting("x", 1)).ok)
        let ref = try HeadlessWorkbench(project: Self.reference)
        XCTAssertTrue(ref.edit(.recipe("docket-change-to-action"), .setSetting("version", 9)).json["reason"]?.string?.contains("read-only") == true)
        // harness/ is reserved and mapped onto trials/.
        XCTAssertEqual(HarnessLayout.problems(project: p), [])
        try FileManager.default.createDirectory(atPath: p + "/harness", withIntermediateDirectories: true)
        XCTAssertTrue(HarnessLayout.problems(project: p).first?.contains("mapped onto trials/") == true)
        XCTAssertEqual(wb.check(.recipe("docket-change-to-action")).json["warnings"]?.double, 1)
    }

    // MARK: Templates and the factory import (LAB-2640)

    func testRecipeAndAgentTypesExportToTemplatesAndImportBack() throws {
        let out = tmp + "/share"
        let files = try Templates.export(to: out)
        XCTAssertEqual(files.filter { $0.hasPrefix("templates/recipe-types/") }.count, RecipeTypes.all.count)
        XCTAssertEqual(files.filter { $0.hasPrefix("templates/agent-types/") }.count, AgentType.all.count)
        XCTAssertTrue(files.contains(Templates.index))
        let lib = Templates.read(out)
        XCTAssertEqual(lib.refused, [])
        let built = try Templates.builtInRecipes()
        XCTAssertEqual(lib.recipes.map(\.id), built.map(\.id).sorted())
        for t in built { XCTAssertTrue(DocTree.equivalent(try XCTUnwrap(lib.recipe(t.id)).recipe, t.recipe), t.id) }
        XCTAssertEqual(Set(lib.agents.map(\.id)), Set(AgentType.all.map(\.id)))
        XCTAssertEqual(lib.agent("matcher")?.takes, ["pairs"])
        // A second export writes the same bytes.
        let first = try String(contentsOfFile: out + "/templates/recipe-types/maker-checker.yaml", encoding: .utf8)
        try Templates.export(to: out)
        XCTAssertEqual(try String(contentsOfFile: out + "/templates/recipe-types/maker-checker.yaml", encoding: .utf8), first)
        // A project's own recipes and agents export as types of their own, and come back as new ones in another project.
        let a = try acmeCopy()
        try Templates.export(to: a, project: a)
        XCTAssertTrue(SystemProjectChecks.checkManifest(a).ok)
        let own = Templates.read(a)
        XCTAssertEqual(own.refused, [])
        let lookup = try XCTUnwrap(own.recipe("obligation-lookup"))
        XCTAssertTrue(lookup.source.hasPrefix("project "))
        XCTAssertNotNil(own.agent("matcher")?.agent, "the project's matcher carries its agent file")
        let b = try acmeCopy()
        let rel = try Templates.newRecipe(lookup, id: "obligation-lookup-copy", name: "Obligation lookup (copy)", project: b)
        XCTAssertEqual(rel, "recipes/obligation-lookup-copy.yaml")
        let report = ProjectCheck.run(project: b, crossPlace: false)
        let mine = try XCTUnwrap(report.recipes.first { $0.recipe == "obligation-lookup-copy" })
        XCTAssertEqual(mine.problems.filter { $0.severity == .error }.map(\.message), [])
        XCTAssertEqual(try Templates.newAgent(try XCTUnwrap(own.agent("matcher")), id: "matcher-copy", project: b), "agents/matcher-copy.yaml")
        XCTAssertEqual(SystemProjectChecks.read(b, "agents/matcher-copy.yaml")?["model"]?.string, "ed-minilm-l6-3way")
        XCTAssertThrowsError(try Templates.newRecipe(lookup, id: "obligation-lookup-copy", project: b)) { XCTAssertTrue($0.localizedDescription.contains("exists")) }
        XCTAssertThrowsError(try Templates.newRecipe(lookup, id: "x", project: Self.reference)) { XCTAssertTrue($0.localizedDescription.contains("read-only")) }
        // A template that says it is a built-in but carries another recipe is refused, as is one that does not read.
        var tampered = try XCTUnwrap(SystemProjectChecks.read(out, "templates/recipe-types/maker-checker.yaml"))
        tampered = tampered.setting(["recipe": tampered["recipe"]!.setting(["name": "not the built-in"])])
        try BuildPlaceFiles.write(tampered, project: out, rel: "templates/recipe-types/maker-checker.yaml")
        try Data("{\"template\": {\"id\": \"broken\"}, \"recipe\": {\"stages\": 3}}".utf8).write(to: URL(fileURLWithPath: out + "/templates/recipe-types/broken.yaml"))
        let again = Templates.read(out)
        XCTAssertEqual(again.refused.count, 2, again.refused.joined(separator: "\n"))
        XCTAssertTrue(again.refused.contains { $0.contains("maker-checker is a built-in type with a different recipe") })
    }

    func testAFactoryBlueprintImportsWithGhostsAndPassesChecksAfterTheFixes() throws {
        var imp = try FactoryBlueprintImport.read(FactoryBlueprintImport.example)
        XCTAssertEqual(imp.recipeId, "bug-fix-factory")
        XCTAssertEqual(imp.graph.ghosts.map(\.id), ["reproduce"], "repro-bot is not an agent One Roof runs")
        XCTAssertEqual(imp.graph.settings["lead"]?.string, "triage", "the foreman's worker plays the first stage, which leads (R0)")
        XCTAssertEqual(Set(imp.unknowns.map(\.kind)), [.worker, .condition, .gateRoute, .budget])
        XCTAssertEqual(Set(imp.unknowns.filter { $0.kind == .condition }.map(\.target)), ["triage>reproduce", "triage>spec_approval", "review>fix", "review>finish"])
        XCTAssertEqual(Set(imp.unknowns.filter { $0.kind == .gateRoute }.map(\.target)), ["spec_approval.approve", "spec_approval.reject"])
        XCTAssertEqual(imp.graph.wire("triage>reproduce")?.says, "the scope is small enough to reproduce locally", "the prose stays as the sentence")
        XCTAssertNil(imp.graph.wire("triage>reproduce")?.when, "a prose branch has no condition until a person picks one")
        XCTAssertNotNil(imp.graph.block("spec_approval"))
        XCTAssertEqual(imp.graph.settings["finish_line"]?["check"]?.string ?? imp.graph.block("finish")?.properties["check"]?.string, "make test")
        // Before the fixes the draft does not pass (the ghost counts at Rehearse, the gate has nowhere to go).
        let ctx = CheckContext.load(project: tmp, place: .rehearse)
        let before = CanvasChecks.run(imp.graph, ctx).filter { $0.severity == .error }
        XCTAssertFalse(before.isEmpty)
        // The fixes, each by stable id.
        try imp.confirm("reproduce", agent: "claude", model: "claude-sonnet-4-5")
        try imp.decide("triage>reproduce", .outputIn("scope", ["small"]))
        try imp.decide("triage>spec_approval", .outputIn("scope", ["large"]))
        try imp.decide("review>fix", .all([.verdict(.fail), .roundsLeft]))
        try imp.decide("review>finish", .verdict(.pass))
        try imp.route(gate: "spec_approval", answer: "approve", to: "reproduce")
        try imp.route(gate: "spec_approval", answer: "reject", to: "end")
        imp.setBudget(minutes: 90, dollars: 10, rounds: 3)
        XCTAssertEqual(imp.unknowns, [], imp.unknowns.map(\.said).joined(separator: "; "))
        let after = CanvasChecks.run(imp.graph, ctx).filter { $0.severity == .error }
        XCTAssertEqual(after.map { "\($0.check) \($0.message)" }, [])
        // Saved into a project, it reads back as the same graph and passes the project's checks once it is fitted to
        // the project: a model its catalogue holds, a role card its team has, a budget its customer allows.
        let p = try acmeCopy()
        try imp.setModel("fix", "claude-sonnet-4-5")
        try imp.setModel("triage", "claude-sonnet-4-5")
        try imp.setModel("reproduce", "claude-sonnet-4-5")
        try imp.setAsks("spec_approval", "owning-reviewer")
        imp.setBudget(minutes: 90, dollars: 4, rounds: 3)
        let rel = try imp.save(project: p)
        let back = try ProjectCheck.graph(p, rel)
        XCTAssertEqual(Set(back.blocks.map(\.id)).subtracting(["end"]), Set(imp.graph.blocks.map(\.id)).subtracting(["end"]), "the end block is the codec's own")
        XCTAssertEqual(CanvasChecks.run(back, CheckContext.load(project: p, place: .factory)).filter { $0.severity == .error }.map(\.message), [])
        // Not a blueprint: refused with why.
        XCTAssertThrowsError(try FactoryBlueprintImport.read("name: x\n")) { XCTAssertTrue($0.localizedDescription.contains("needs a name and stages")) }
    }
}

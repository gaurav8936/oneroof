import XCTest
@testable import OneRoofCore

// LAB-2804 · Matcher v2 retrained to pass Acme's conformance bar (0.70, unchanged). Feature set v3, soft targets, class
// weights, a temperature fitted by docket, the lab's features-only pack, the fixtures and the samples' dockets kept out of
// training, and a persistent predictor process. Numbers go to app/build/test-artifacts/matcher-v2/ and the notes
// (docs/projects/lab-oneroof-trials/20261205_22_matcher-v2-retrain-notes.md). No paid model is called.

final class MatcherV2RetrainTests: XCTestCase {
    static var artifacts: String {
        let u = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("build/test-artifacts/matcher-v2")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u.path
    }

    static var pack: String {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("references/acme-2015/train/packs/matcher-lab-pairs.v3.json").path
    }

    static var python: Bool { (try? Process.run(URL(fileURLWithPath: "/usr/bin/env"), arguments: ["python3", "-c", "1"])) != nil }

    /// A copy of Acme with matcher v2 trained (with or without the lab pack) and its persistent slot.
    static func trained(pack: Bool) throws -> (root: String, res: PipelineRunResult, slot: Slot) {
        let root = try T7.copy()
        // Acme ships the pack (train/packs/); the "project pairs only" variant removes it from the copy.
        if !pack { try FileManager.default.removeItem(atPath: root + "/train/packs") }
        let e = EmulatorEngine(project: try SystemProject.load(root), stateDir: nil)
        let res = PipelineRunner.run(TrainingPipeline.load(project: root), project: root, engine: e)
        let dir = root + "/train/models/matcher-v2"
        var v2 = Slot(kind: .command, command: ["python3", dir + "/predict.py", dir + "/weights.json"], timeout: 20)
        v2.persistent = true
        v2.costPerCallUSD = RealSlotPlan.standInCost["matcher"]
        v2.pin = "matcher@v2 (CPU, classic, v3 features)"
        return (root, res, v2)
    }

    func testV3FeaturesAndTheTemperatureAreTheSameInSwiftAndPython() throws {
        try XCTSkipUnless(Self.python, "python3 is not on this Mac")
        let p = try SystemProject.load(T7.reference)
        let e = EmulatorEngine(project: p, stateDir: nil)
        let pairs = MatcherDataset.pairs(engine: e)
        let model = ClassicMatcherModel.train(Array(pairs.prefix(120)), options: { var o = MatcherTrainOptions(); o.epochs = 80; return o }(), dataset: "t")
        let dir = NSTemporaryDirectory() + "mv2-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try JSONEncoder().encode(model).write(to: URL(fileURLWithPath: dir + "/weights.json"))
        try ClassicMatcherModel.predictorScript.write(toFile: dir + "/predict.py", atomically: true, encoding: .utf8)
        var slot = Slot(kind: .command, command: ["python3", dir + "/predict.py", dir + "/weights.json"], timeout: 20)
        slot.persistent = true
        let runner = SlotRunner()
        // Long provisions (the window cuts them), short ones, Unicode quotes and section signs.
        let sample = pairs.sorted { $0.old.count > $1.old.count }.prefix(6) + pairs.filter { $0.old.count < 300 }.prefix(6)
            + [MatcherPair(docket: "x", old: "§1 The utility’s “plan” shall be filed within 45 days.", new: "§1 The utility’s plan may be filed within 75 days, annually.", label: "material")]
        for pr in sample {
            let sw = model.predict(old: pr.old, new: pr.new).scores
            let py = try runner.run(slot, role: "matcher", input: .object(["old": .string(pr.old), "new": .string(pr.new)])).get()
            for l in MatcherFeatures.labels { XCTAssertEqual(py[l]?.double ?? -1, sw[l]!, accuracy: 0.0002, "\(l) for \(pr.old.prefix(30))") }
        }
        XCTAssertNotNil(model.temperature, "calibrated on the dockets left out of the first fit")
        XCTAssertEqual(model.featureSet, "v3")
    }

    func testAPersistentSlotAnswersManyRequestsFromOneProcessAndRestarts() throws {
        try XCTSkipUnless(Self.python, "python3 is not on this Mac")
        let dir = NSTemporaryDirectory() + "mv2-pid-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let script = """
        import json, os, sys
        while True:
            line = sys.stdin.readline()
            if not line:
                break
            req = json.loads(line)
            if req.get("input", {}).get("die"):
                sys.exit(3)
            print(json.dumps({"pid": os.getpid(), "n": req.get("input", {}).get("n")}), flush=True)
        """
        try script.write(toFile: dir + "/echo.py", atomically: true, encoding: .utf8)
        // 60 s ceiling, not 10: a python3 start inside the full suite on a busy Mac can take over 10 s (2.1.0 gate); answers still checked.
        var slot = Slot(kind: .command, command: ["python3", dir + "/echo.py"], timeout: 60)
        let runner = SlotRunner()
        let oneShot = (0..<3).compactMap { try? runner.run(slot, role: "r", input: .object(["n": .number(Double($0))])).get()["pid"]?.double }
        XCTAssertEqual(Set(oneShot).count, 3, "without persistent, one process per request")
        slot.persistent = true
        let answers = (0..<20).compactMap { try? runner.run(slot, role: "r", input: .object(["n": .number(Double($0))])).get() }
        XCTAssertEqual(answers.count, 20)
        XCTAssertEqual(Set(answers.compactMap { $0["pid"]?.double }).count, 1, "one process answers every request")
        XCTAssertEqual(answers.compactMap { $0["n"]?.double }, (0..<20).map(Double.init), "answers come back in order")
        // A process that dies is started afresh on the next request.
        _ = runner.run(slot, role: "r", input: .object(["die": true]))
        let after = try runner.run(slot, role: "r", input: .object(["n": 1])).get()
        XCTAssertNotEqual(after["pid"]?.double, answers[0]["pid"]?.double)
    }

    func testTheExamsAndTheSamplesDocketsNeverTrain() throws {
        let p = try SystemProject.load(T7.reference)
        let e = EmulatorEngine(project: p, stateDir: nil)
        let ex = MatcherDataset.Exclusions.load(engine: e, role: "matcher")
        XCTAssertEqual(ex.fixturePairs.count, 24)
        XCTAssertTrue(ex.sampleDockets.contains("CPUC-GO166-DOCUMENT__2021-07-28-166__2022-04-27-166"), "r01's docket")
        let (train, exam) = MatcherDataset.split(MatcherDataset.pairs(engine: e), heldOut: ["NERC"])
        let kept = ex.apply(train)
        XCTAssertFalse(kept.kept.contains { ex.sampleDockets.contains($0.docket) })
        XCTAssertFalse(kept.kept.contains { ex.fixturePairs.contains(MatcherDataset.Exclusions.key($0.old, $0.new)) })
        XCTAssertGreaterThan(kept.fixtures, 0); XCTAssertGreaterThan(kept.samples, 0)
        XCTAssertTrue(exam.allSatisfy { $0.docket.hasPrefix("NERC") })
        // The pack carries no NERC group and no text.
        let pack = try XCTUnwrap(MatcherPack.load(path: Self.pack))
        XCTAssertEqual(pack.featureSet, "v3")
        XCTAssertGreaterThan(pack.rows.count, 1000)
        XCTAssertFalse(pack.rows.contains { $0.group.uppercased().hasPrefix("NERC") || $0.group.hasPrefix("CPUC-GO166") })
        let raw = try String(contentsOfFile: Self.pack, encoding: .utf8)
        XCTAssertFalse(raw.contains("shall"), "features and probabilities only, never the texts")
    }

    /// The proof: conformance on Acme's own fixtures at its own bar, held-out agreement, with and without the pack.
    func testRetrainedV2ClearsAcmesConformanceBar() throws {
        try XCTSkipUnless(Self.python, "python3 is not on this Mac")
        var lines: [String] = ["LAB-2804 · matcher v2 retrained · \(ISO8601DateFormatter().string(from: Date()))"]
        for withPack in [true, false] {
            let t = try Self.trained(pack: withPack)
            XCTAssertNil(t.res.refused, t.res.refused ?? "")
            lines.append("\(withPack ? "with the lab pack" : "project pairs only (no pack)"):")
            guard t.res.verdict == .passes else {
                // Not registered, so no predictor exists to examine: said, and only the shipped variant (with the pack) must pass.
                lines.append("  not registered: \(t.res.line)")
                XCTAssertFalse(withPack, t.res.line)
                continue
            }
            let p = try SystemProject.load(t.root)
            let acc = SlotAcceptance.check(t.slot, role: "matcher", project: p, runner: SlotRunner())
            let conf = Rate(acc.agreed, acc.total)
            let w = try JSONDecoder().decode(ClassicMatcherModel.self, from: Data(contentsOf: URL(fileURLWithPath: t.root + "/train/models/matcher-v2/weights.json")))
            lines.append("  train \(t.res.trainPairs) project pairs + \(t.res.packRows) pack rows · kept out: \(t.res.excludedFixtures) fixture pairs, \(t.res.excludedSampleDockets) pairs on the samples' dockets · classes \(w.classCounts ?? [:])")
            lines.append("  held-out agreement \(t.res.agreement.line) (NERC, n = \(t.res.examPairs)) · material recall \(t.res.materialRecall.line) · ECE \(t.res.ece?.line ?? "—") · temperature \(t.res.temperature.map { String($0) } ?? "1") · \(String(format: "%.1f", t.res.seconds)) s")
            lines.append("  conformance at Acme's bar: \(acc.accepted ? "ACCEPTED" : "REFUSED") · \(acc.line) · \(Measure(conf)?.line ?? "—") (Wilson 95%)")
            lines.append("  run line: \(t.res.line)")
            if withPack {
                XCTAssertTrue(acc.accepted, acc.line)
                XCTAssertGreaterThanOrEqual(conf.rate ?? 0, 0.70)
            }
        }
        let text = lines.joined(separator: "\n")
        print("MATCHER V2:\n" + text)
        try (text + "\n").write(toFile: Self.artifacts + "/conformance.txt", atomically: true, encoding: .utf8)
    }

    /// The Ship-gate set in real mode on stand-in slots, matcher = retrained v2 through its persistent slot, at Acme's
    /// own bar (no override), 3 runs each.
    func testShipGateStandInRealRunPassesWithRetrainedV2() throws {
        try XCTSkipUnless(Self.python, "python3 is not on this Mac")
        let t = try Self.trained(pack: true)
        XCTAssertNil(t.res.refused, t.res.refused ?? "")
        let p = try SystemProject.load(t.root)
        var plan = RealSlotPlan.standIns(project: p)
        plan.roles["matcher"] = t.slot
        plan.standIn = true
        let strict = SlotAcceptance.check(t.slot, role: "matcher", project: p, runner: SlotRunner())
        XCTAssertTrue(strict.accepted, strict.line)
        let loaded = ScenarioCodec.load(p)
        let gate = try XCTUnwrap(ShipGateSet.load(p, scenarios: loaded.scenarios))
        let members = loaded.scenarios.filter { gate.members.contains($0.id) }
        let estimate = RealEstimate.make(project: p, scenarios: members, plan: plan, mode: .real, runs: 3)
        var runner = RealModeRunner(project: p, mode: .real, plan: plan)
        runner.budgetUSD = 5
        runner.allInvariants = true
        let t0 = Date()
        let res = runner.run(members)
        let secs = Date().timeIntervalSince(t0)
        XCTAssertNil(res.refused, res.refused ?? "")
        let byId = Dictionary(res.suite.runs.map { ($0.scenario, $0) }, uniquingKeysWith: { a, _ in a })
        var lines: [String] = []
        lines.append("LAB-2804 · Ship-gate set · real mode on STAND-IN slots · matcher = retrained v2 (persistent slot) · \(ISO8601DateFormatter().string(from: Date()))")
        lines.append("set: \(gate.source) · \(members.count) scenarios × 3 runs · every invariant on")
        lines.append("v2: train \(t.res.trainPairs) pairs + \(t.res.packRows) pack rows · held-out \(t.res.agreement.line) · acceptance \(strict.line)")
        lines.append("estimate \(String(format: "$%.5f", estimate.usd)) · spent \(String(format: "$%.5f", res.spentUSD)) stand-in · \(res.book.calls) real answers (\(res.book.standInCalls) stand-in, \(res.book.calls - res.book.standInCalls) matcher v2) · \(String(format: "%.1f", secs)) s wall")
        lines.append("result: \(res.suite.passed)/\(res.suite.runs.count) passed")
        for r in res.suite.runs {
            lines.append("  \(r.scenario): \(r.result.label) · \(String(format: "%.3f", r.seconds)) s" + (r.result == .pass ? "" : " · " + r.line))
        }
        let text = lines.joined(separator: "\n")
        print("MATCHER V2 SHIP GATE:\n" + text)
        try (text + "\n").write(toFile: Self.artifacts + "/ship-gate-real-run.txt", atomically: true, encoding: .utf8)
        let r01 = try XCTUnwrap(byId["r01-go166-rule-change"], "r01 missing")
        XCTAssertTrue(ScenarioTimeBudget.holds(r01), r01.line)
        // Every story holds; a story whose only broken finding is its wall-clock time budget goes through PerfBudget.
        for r in res.suite.runs { XCTAssertTrue(ScenarioTimeBudget.holds(r), r.line) }
        XCTAssertLessThanOrEqual(res.spentUSD, estimate.usd + 1e-6)
    }

    /// wait-r01 in real mode, one run, with v2 through the persistent slot and through the old one-process-per-request
    /// slot: the story's time budget (2 s) is the probe that broke at 8.7 s.
    func testWaitR01RealModeTimeWithThePersistentSlot() throws {
        try XCTSkipUnless(Self.python, "python3 is not on this Mac")
        let t = try Self.trained(pack: true)
        let p = try SystemProject.load(t.root)
        let story = try XCTUnwrap(ScenarioCodec.load(p).scenarios.first { $0.id == "wait-r01-gc-away-to-deputy" })
        var lines = ["LAB-2804 · wait-r01 in real mode (1 run, stand-in slots, matcher = v2) · \(ISO8601DateFormatter().string(from: Date()))"]
        // The one-process-per-request run is the "before" figure; on a loaded Mac it measures the load, not the slot, and
        // costs minutes (82 python starts), so it runs only when the machine is quiet.
        let quiet = PerfBudget.load < PerfBudget.loadedPerCore
        for persistent in (quiet ? [true, false] : [true]) {
            var slot = t.slot
            slot.persistent = persistent
            var plan = RealSlotPlan.standIns(project: p)
            plan.roles["matcher"] = slot
            plan.standIn = true
            var runner = RealModeRunner(project: p, mode: .real, plan: plan)
            runner.runs = 1
            let res = runner.run([story])
            let r = try XCTUnwrap(res.suite.runs.first)
            lines.append("  \(persistent ? "persistent slot" : "one process per request (before)"): \(r.result.label) · \(String(format: "%.3f", r.seconds)) s · \(res.book.calls) answers" + (r.result == .pass ? "" : " · " + r.line))
            // The story's own `within: {seconds: 2}` (the case's time) is the budget; ScenarioTimeBudget judges it.
            if persistent { XCTAssertTrue(ScenarioTimeBudget.holds(r), r.line) }
        }
        if !quiet { lines.append(String(format: "  one process per request: not run (machine loaded, %.2f per core)", PerfBudget.load)) }
        let text = lines.joined(separator: "\n")
        print("MATCHER V2 WAIT-R01:\n" + text)
        try (text + "\n").write(toFile: Self.artifacts + "/wait-r01-real-time.txt", atomically: true, encoding: .utf8)
    }

    func testTheSameRowsTrainOnceAndGiveTheSameModel() {
        let rows = (0..<300).map { i in MatcherRow(group: "g\(i % 7)", x: (0..<MatcherFeatures.names.count).map { j in Double((i * 31 + j * 17) % 97) / 97 },
                                                    target: [i % 3 == 0 ? 1 : 0, i % 3 == 1 ? 1 : 0, i % 3 == 2 ? 1 : 0]) }
        let t0 = Date()
        let a = ClassicMatcherModel.train(rows: rows, dataset: "a")
        let first = Date().timeIntervalSince(t0)
        let t1 = Date()
        let b = ClassicMatcherModel.train(rows: rows, dataset: "b")
        let second = Date().timeIntervalSince(t1)
        XCTAssertEqual(a.weights, b.weights)
        XCTAssertEqual(a.temperature, b.temperature)
        XCTAssertEqual(b.dataset, "b", "the dataset name is the caller's")
        XCTAssertEqual(ClassicMatcherModel.trainUncached(rows: rows, options: MatcherTrainOptions(), dataset: "a").weights, a.weights, "the cache gives what a fit gives")
        XCTAssertLessThan(second, first, "the second call is a cache hit")
    }
}

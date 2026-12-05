import XCTest
@testable import OneRoofCore

/// LAB-2566 · LAB-2718 · LAB-2720 · Trials T4: the impact planner on Acme (design 08_trials § 5.11, § 13).
/// - a guard change selects only the docket scenarios; a models.yaml change selects all;
/// - the intake threshold 0.85 → 0.80 shows r03's near miss (reg_change_assess 0.82) as worse before save, and the
///   verdicts equal a hand run of every scenario before and after;
/// - a preview of ≤ 10 scenarios takes ≤ 2 s (timings to `app/build/test-artifacts/trials/t4-impact-preview.txt`);
/// - the sweep over the threshold gives a table equal to hand runs at each value, one stored run per value.
final class ImpactPlannerTests: XCTestCase {
    static var reference: String { AcmeFacts.t5Reference }   // T4's hand counts
    static var artifacts: URL {
        let u = CanvasFixtures.artifacts.deletingLastPathComponent().appendingPathComponent("trials")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    static let docket: Set<String> = ["r01-go166-rule-change", "r02-go174-webhook-rule-change", "wait-r01-gc-away-to-deputy", "r01-matcher-times-out",
                                      "thread-r01-resubmitted-duplicate",
                                      // Trials T3g: the docket stories Acme grew by.
                                      "thread-r01-docket-follow-up-deadline", "variant-int016-bess-vp-rates", "variant-r01-gc-rejects",
                                      "variant-r02-vp-asset-escalates-to-deputy", "writes-int002-webhook-warrant-in-budget", "writes-r02-corrected-no-tracker-task"]

    var tmp = ""
    var runs = ""
    override func setUpWithError() throws {
        tmp = NSTemporaryDirectory() + "impact-\(UUID().uuidString)"
        runs = tmp + "/trial-runs"
        try FileManager.default.createDirectory(atPath: runs, withIntermediateDirectories: true)
        setenv("ONEROOF_TRIAL_RUNS_DIR", runs, 1)
    }
    override func tearDownWithError() throws {
        unsetenv("ONEROOF_TRIAL_RUNS_DIR")
        try? FileManager.default.removeItem(atPath: tmp)
    }

    func acmeCopy(_ name: String = "acme") throws -> String {
        let p = tmp + "/" + name
        try FileManager.default.copyItem(atPath: Self.reference, toPath: p)
        return p
    }

    /// The docket recipe with one setting on the guard's role changed (what the Factory's inspector writes).
    func guardEdit(_ p: SystemProject) throws -> [String: JSONValue] {
        let f = "recipes/docket-change-to-action.yaml"
        let v = try XCTUnwrap(p.files[f])
        var roles = v["roles"]!.object
        var guardRole = roles["guard"]!.object
        guardRole["max_moved_ratio"] = .number(0.4)
        roles["guard"] = .object(guardRole)
        return [f: v.setting(["roles": .object(roles)])]
    }

    func thresholdEdit(_ p: SystemProject, _ t: Double = 0.80) -> [String: JSONValue] {
        let f = ImpactPlanner.controlsFile(p)
        return [f: p.files[f]!.setting(["intent_threshold": .number(t)])]
    }

    // MARK: Diff

    func testTheDiffNamesTheChangedPartsAndWhereTheyStart() throws {
        let p = try SystemProject.load(Self.reference)
        let g = ProjectDiff(before: ImpactSnapshot(project: p), after: ImpactSnapshot.overlay(p, pending: try guardEdit(p)))
        XCTAssertEqual(g.files, ["recipes/docket-change-to-action.yaml"])
        XCTAssertEqual(g.reaching.map(\.kind), [.recipeBlock])
        XCTAssertEqual(g.reaching.first?.seeds, ["docket-change-to-action/guard"])
        XCTAssertEqual(g.reaching.first?.place, "Factory")

        let t = ProjectDiff(before: ImpactSnapshot(project: p), after: ImpactSnapshot.overlay(p, pending: thresholdEdit(p)))
        XCTAssertEqual(t.parts.count, 1)
        XCTAssertEqual(t.parts.first?.name, "intent_threshold")
        XCTAssertEqual(t.parts.first?.line, "intent_threshold 0.85 → 0.8")
        XCTAssertEqual(t.parts.first?.seeds, ["intake.intent_scoring"])
        XCTAssertEqual(t.headline, "Intake · intent_threshold 0.85 → 0.8")

        // Formatting alone is never a change; a note key or an evals file reaches nothing.
        let f = ImpactPlanner.controlsFile(p)
        let same = ProjectDiff(before: ImpactSnapshot(project: p), after: ImpactSnapshot.overlay(p, pending: [f: p.files[f]!]))
        XCTAssertTrue(same.isEmpty)
        let note = ProjectDiff(before: ImpactSnapshot(project: p), after: ImpactSnapshot.overlay(p, pending: [f: p.files[f]!.setting(["note": "tightened"])]))
        XCTAssertTrue(note.isQuiet)
        let evals = "evals/items/dockets.jsonl"   // no story sends an item of it (Trials T0m: one sends int-091 from intents.jsonl)
        XCTAssertTrue(ProjectDiff(before: ImpactSnapshot(project: p), after: ImpactSnapshot.overlay(p, pending: [evals: .object(["x": 1])])).isQuiet)

        // An intent's own dial reads by the intent's id; a cast rule by the person; a package pin by the model.
        let intents = p.files["intake/intents.json"]!
        var list = intents["intents"]!.array
        let k = list.firstIndex { $0["id"]?.string == "reg_change_assess" }!
        list[k] = list[k].setting(["threshold": .number(0.9)])
        let i = ProjectDiff(before: ImpactSnapshot(project: p), after: ImpactSnapshot.overlay(p, pending: ["intake/intents.json": intents.setting(["intents": .array(list)])]))
        XCTAssertEqual(i.parts.map(\.name), ["intents[reg_change_assess].threshold"])
        XCTAssertEqual(i.parts.first?.seeds, ["intake.intent_scoring"])

        let cast = TrialsLayout.cast(p)!
        var people = cast.value["people"]!.array
        let gc = people.firstIndex { $0["who"]?.string == "rev-acme-gc-reg" }!
        people[gc] = people[gc].setting(["rules": .array([.object(["when": "always", "answer": "approve"])])])
        let c = ProjectDiff(before: ImpactSnapshot(project: p), after: ImpactSnapshot.overlay(p, pending: [cast.file: cast.value.setting(["people": .array(people)])]))
        XCTAssertEqual(c.parts.map(\.kind), [.castRule])
        XCTAssertEqual(c.parts.first?.name, "rev-acme-gc-reg")
        XCTAssertTrue(c.parts.first!.seeds.contains("docket-change-to-action/review"), "\(c.parts.first!.seeds)")

        let manifest = p.files["package/manifest.yaml"]!
        var models = manifest["models"]!.object
        models["claude-haiku-4-5"] = "20260101"
        let m = ProjectDiff(before: ImpactSnapshot(project: p), after: ImpactSnapshot.overlay(p, pending: ["package/manifest.yaml": manifest.setting(["models": .object(models)])]))
        XCTAssertEqual(m.parts.map(\.kind), [.packagePin])
        XCTAssertEqual(m.parts.first?.name, "models.claude-haiku-4-5")
    }

    // MARK: Selection

    func testAGuardChangeSelectsOnlyTheDocketScenarios() throws {
        let p = try SystemProject.load(Self.reference)
        let r = try XCTUnwrap(ImpactPlanner().preview(saved: p, pending: try guardEdit(p)))
        let picked = Set(r.selected.keys)
        XCTAssertFalse(picked.isEmpty)
        XCTAssertTrue(picked.isSubset(of: Self.docket), "only docket stories: \(picked.sorted())")
        XCTAssertTrue(picked.isSuperset(of: ["r01-go166-rule-change", "r02-go174-webhook-rule-change"]), "\(picked.sorted())")
        XCTAssertLessThan(picked.count, r.total)
        for (id, why) in r.selected { XCTAssertTrue(why.contains("docket-change-to-action/"), "\(id): \(why)") }
        XCTAssertTrue(r.walked.contains("docket-change-to-action/mapper"), "the walk goes downstream of the guard")
        XCTAssertFalse(r.walked.contains("docket-change-to-action/matcher"), "and not upstream: the guard's inputs did not change type")
        XCTAssertEqual(r.reach.recipes, ["docket-change-to-action"])
        // An extra setting the run ignores changes nothing: every selected story stays the same.
        XCTAssertEqual(r.rows.map(\.verdict), Array(repeating: .same, count: r.rows.count))
        XCTAssertTrue(r.net.reading.hasPrefix("No scenario changed"), r.net.reading)
        XCTAssertEqual(r.line, "\(r.rows.count) scenarios re-run: none changes")
    }

    func testAModelsFileChangeSelectsEveryScenario() throws {
        let p = try SystemProject.load(Self.reference)
        let f = p.files.keys.first { $0.hasPrefix("models.") }!
        var models = p.files[f]!["models"]!.array
        models[0] = models[0].setting(["cost_tier": "high"])
        let r = try XCTUnwrap(ImpactPlanner().preview(saved: p, pending: [f: p.files[f]!.setting(["models": .array(models)])]))
        XCTAssertTrue(r.diff.everything)
        XCTAssertEqual(r.selected.count, r.total)
        XCTAssertEqual(Set(r.selected.values), ["a file every run reads changed"])
    }

    func testANeverPassedScenarioIsAlwaysSelectedAndQuietChangesSelectNothing() throws {
        let p = try SystemProject.load(Self.reference)
        let paths = ImpactPaths(paths: [:], source: "test", lastResult: [:], baseRun: nil)
        let diff = ProjectDiff(before: ImpactSnapshot(project: p), after: ImpactSnapshot.overlay(p, pending: try guardEdit(p)))
        let all = ScenarioCodec.load(p).scenarios
        let sel = ImpactPlanner.select(diff, walked: ["docket-change-to-action/guard"], scenarios: all, paths: paths)
        XCTAssertEqual(sel.count, all.count)
        XCTAssertEqual(Set(sel.values), ["never passed: always selected"])
        let evals = "evals/items/dockets.jsonl"   // no story sends an item of it (Trials T0m: one sends int-091 from intents.jsonl)
        let quiet = ProjectDiff(before: ImpactSnapshot(project: p), after: ImpactSnapshot.overlay(p, pending: [evals: .object(["x": 1])]))
        XCTAssertTrue(ImpactPlanner.select(quiet, walked: [], scenarios: all, paths: paths).isEmpty)
        let r = try XCTUnwrap(ImpactPlanner().preview(saved: p, pending: [evals: .object(["x": 1])]))
        XCTAssertEqual(r.line, "nothing a trial run reads changed")
        XCTAssertTrue(r.rows.isEmpty)
    }

    // MARK: The threshold story (r03's near miss)

    func testTheThresholdChangeShowsTheR03NearMissAsWorseBeforeSave() throws {
        let root = try acmeCopy()
        let p = try SystemProject.load(root)
        let pending = thresholdEdit(p)
        let r = try XCTUnwrap(ImpactPlanner().preview(saved: p, pending: pending))
        XCTAssertEqual(r.selected.count, r.total, "the recogniser is on every path")
        let r03 = try XCTUnwrap(r.row("r03-obligation-lookup"))
        XCTAssertTrue([.worse, .changed].contains(r03.verdict))
        XCTAssertEqual(r03.verdict, .worse, "intents_present breaks once reg_change_assess (0.82) counts")
        XCTAssertTrue(r03.after.summary.contains("reg_change_assess"), r03.after.summary)
        XCTAssertTrue(r03.diff.contains { $0.hasPrefix("intents:") }, "\(r03.diff)")
        XCTAssertEqual(r03.code, "S-03")
        // Nothing was written: the file on disk still says 0.85.
        XCTAssertEqual(try SystemProject.load(root).controlDefaults["intent_threshold"]?.double, 0.85)

        // The verdicts equal a hand run of every scenario before and after (the plan's proof).
        let before = ScenarioRunner(project: p).run(ScenarioCodec.load(p).scenarios)
        let f = root + "/" + ImpactPlanner.controlsFile(p)
        let text = try String(contentsOfFile: f, encoding: .utf8)
        try text.replacingOccurrences(of: "\"intent_threshold\": 0.85", with: "\"intent_threshold\": 0.8").write(toFile: f, atomically: true, encoding: .utf8)
        let p2 = try SystemProject.load(root)
        XCTAssertEqual(p2.controlDefaults["intent_threshold"]?.double, 0.8)
        let after = ScenarioRunner(project: p2).run(ScenarioCodec.load(p2).scenarios)
        var hand: [ScenarioID: ImpactVerdict] = [:]
        for b in before.runs {
            let a = after.run(b.scenario)!
            switch (ImpactPlanner.passing(b), ImpactPlanner.passing(a)) {
            case (false, true): hand[b.scenario] = .better
            case (true, false): hand[b.scenario] = .worse
            case (true, true): hand[b.scenario] = b.outcome != a.outcome ? .changed : .same
            default: hand[b.scenario] = .same
            }
        }
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: r.rows.map { ($0.id, $0.verdict) }), hand)
        XCTAssertEqual(r.net.worse, hand.values.filter { $0 == .worse }.count)
        XCTAssertEqual(r.net.rightBefore - r.net.rightAfter, r.net.worse - r.net.better)
        // One worse of 14 is inside the noise: the page says so.
        XCTAssertFalse(r.net.canTell)
        XCTAssertTrue(r.net.reading.hasPrefix("Can't tell") || r.net.reading.hasPrefix("The same score"), r.net.reading)
        // The travel graph runs change → recogniser → where cases end → r03.
        XCTAssertEqual(r.travel.column(0).first?.label, "Intake · intent_threshold")
        XCTAssertTrue(r.travel.column(1).contains { $0.id == "intake.intent_scoring" })
        XCTAssertTrue(r.travel.column(3).contains { $0.id == "scn:r03-obligation-lookup" && $0.verdict == .worse })
        XCTAssertTrue(r.travel.edges.contains { $0.to == "scn:r03-obligation-lookup" })
        XCTAssertTrue(r.travel.nodes.contains { $0.kind == .rest })
    }

    func testAPerRunControlOverrideIsTheSameAsTheEdit() throws {
        let p = try SystemProject.load(Self.reference)
        let edited = try XCTUnwrap(ImpactPlanner().preview(saved: p, pending: thresholdEdit(p)))
        let override = try XCTUnwrap(ImpactPlanner().preview(saved: p, pending: [:], controls: ["intent_threshold": .number(0.8)]))
        XCTAssertEqual(edited.rows.map(\.id), override.rows.map(\.id))
        XCTAssertEqual(edited.rows.map(\.verdict), override.rows.map(\.verdict))
        XCTAssertTrue(override.notes.contains { $0.contains("per-run override") })
    }

    // MARK: Paths from stored runs

    func testPathsComeFromTheLastPassingStoredRun() throws {
        let root = try acmeCopy()
        let p = try SystemProject.load(root)
        let store = RunStore(project: p, base: runs)
        var suite = ScenarioRunner(project: p).run(ScenarioCodec.load(p).scenarios)
        Baselines.compare(&suite, project: p)
        let stored = try store.store(suite, project: p, scenarios: ScenarioCodec.load(p).scenarios, trigger: "test")
        let paths = try XCTUnwrap(ImpactPaths.stored(store))
        XCTAssertEqual(paths.source, "stored run #\(stored.number)")
        XCTAssertEqual(paths.paths.count, suite.runs.filter(ImpactPlanner.passing).count)
        let r01 = try XCTUnwrap(paths.paths["r01-go166-rule-change"])
        XCTAssertTrue(r01.blocks.isSuperset(of: ["intake.intent_scoring", "docket-change-to-action/guard", "docket-change-to-action/review"]), "\(r01.blocks.sorted())")
        XCTAssertEqual(r01.destination, "recipe:docket-change-to-action")
        XCTAssertEqual(paths.paths["r11-out-of-scope"]?.destination, SystemMap.refused)

        let r = try XCTUnwrap(ImpactPlanner(store: store).preview(saved: p, pending: try guardEdit(p)))
        XCTAssertTrue(r.pathsSource.hasPrefix("stored run"), r.pathsSource)
        XCTAssertTrue(Set(r.selected.keys).isSubset(of: Self.docket))
    }

    // MARK: Budget (≤ 10 scenarios in ≤ 2 s)

    func testAPreviewOfTenOrFewerScenariosTakesTwoSecondsOrLess() throws {
        let root = try acmeCopy()
        let p = try SystemProject.load(root)
        let store = RunStore(project: p, base: runs)
        var suite = ScenarioRunner(project: p).run(ScenarioCodec.load(p).scenarios)
        Baselines.compare(&suite, project: p)
        _ = try store.store(suite, project: p, scenarios: ScenarioCodec.load(p).scenarios, trigger: "test")
        let pending = try guardEdit(p)
        var lines: [String] = []
        func measure(_ name: String, _ planner: ImpactPlanner) throws -> Double {
            var times: [Double] = [], last: ImpactPreview?
            for _ in 0..<5 {
                let t0 = Date()
                last = planner.preview(saved: p, pending: pending)
                times.append(Date().timeIntervalSince(t0))
            }
            let r = try XCTUnwrap(last)
            // Trials T3g: Acme's guard change now crosses 11 docket stories, one over the budget's 10; it is still held
            // to the same 2 s.
            XCTAssertLessThanOrEqual(r.rows.count, 11)
            let sorted = times.sorted()
            let median = sorted[2]
            lines.append("\(name): \(r.rows.count) scenario(s) re-run · median \(String(format: "%.3f", median)) s · max \(String(format: "%.3f", sorted.last!)) s · "
                         + "parts " + r.timings.keys.sorted().map { "\($0) \(String(format: "%.3f", r.timings[$0]!)) s" }.joined(separator: ", "))
            return median
        }
        let stored = try measure("paths from stored runs", ImpactPlanner(store: store))
        let fresh = try measure("paths from a fresh run (no stored run)", ImpactPlanner())
        let text = "Trials T4 impact preview, Acme 2015, guard change (debug build, under the shared build lock)\n" + lines.joined(separator: "\n") + "\n"
        try text.write(to: Self.artifacts.appendingPathComponent("t4-impact-preview.txt"), atomically: true, encoding: .utf8)
        print(text)
        PerfBudget.check(stored, le: 2.0, "impact preview, paths from stored runs (median of 5, s)")
        PerfBudget.check(fresh, le: 2.0, "impact preview, paths from a fresh run (median of 5, s)")
    }

    // MARK: Sweep

    func testTheSweepOverTheThresholdGivesTheRightTable() throws {
        let root = try acmeCopy()
        let p = try SystemProject.load(root)
        let store = RunStore(project: p, base: runs)
        let values = try ImpactSweep.values("0.70..0.95", steps: 6)
        XCTAssertEqual(values, [0.7, 0.75, 0.8, 0.85, 0.9, 0.95])
        let t0 = Date()
        let s = try ImpactSweep.run(project: p, key: "intake.threshold", values: values, store: store)
        let secs = Date().timeIntervalSince(t0)
        XCTAssertEqual(s.key, "intent_threshold")
        XCTAssertEqual(s.current, 0.85)
        XCTAssertEqual(s.columns.map(\.value), values)
        XCTAssertEqual(s.columns.filter(\.isCurrent).map(\.value), [0.85])
        XCTAssertEqual(store.numbers().count, 6, "6 values give 6 stored runs")
        XCTAssertEqual(try store.load(store.numbers().last!).trigger, "sweep intent_threshold=0.95")
        PerfBudget.check(secs, le: 30, "sweep of 6 values with storing (s)")
        let cur = try XCTUnwrap(s.columns.first(where: \.isCurrent))
        XCTAssertEqual(cur.passed, cur.total)
        XCTAssertTrue(try XCTUnwrap(s.columns.first { $0.value == 0.8 }).worse.contains("r03-obligation-lookup"))

        // Each column equals a hand run of the Regression set (suites.yaml; LAB-2759) on a copy with the value written
        // into the file.
        let reg = Set(ImpactSweep.regression(p, scenarios: ScenarioCodec.load(p).scenarios).scenarios.map(\.id))
        XCTAssertEqual(s.set, "Regression set")
        let base = ScenarioRunner(project: p).run(ScenarioCodec.load(p).scenarios.filter { reg.contains($0.id) })
        var table = ["value  right  worse  better  hand"]
        for c in s.columns {
            let copy = tmp + "/hand-\(c.value)"
            try FileManager.default.copyItem(atPath: root, toPath: copy)
            let f = copy + "/" + ImpactPlanner.controlsFile(p)
            let text = try String(contentsOfFile: f, encoding: .utf8)
            try text.replacingOccurrences(of: "\"intent_threshold\": 0.85", with: "\"intent_threshold\": \(JSONFieldDiff.num(c.value))").write(toFile: f, atomically: true, encoding: .utf8)
            let hp = try SystemProject.load(copy)
            let hand = ScenarioRunner(project: hp).run(ScenarioCodec.load(hp).scenarios.filter { reg.contains($0.id) })
            XCTAssertEqual(c.passed, hand.runs.filter(ImpactPlanner.passing).count, "value \(c.value)")
            let worse = hand.runs.filter { ImpactPlanner.passing(base.run($0.scenario)!) && !ImpactPlanner.passing($0) }.map(\.scenario)
            let better = hand.runs.filter { !ImpactPlanner.passing(base.run($0.scenario)!) && ImpactPlanner.passing($0) }.map(\.scenario)
            XCTAssertEqual(c.worse.sorted(), worse.sorted(), "value \(c.value)")
            XCTAssertEqual(c.better.sorted(), better.sorted(), "value \(c.value)")
            table.append("\(JSONFieldDiff.num(c.value))   \(c.passed)/\(c.total)  \(c.worse.count)      \(c.better.count)       \(hand.runs.filter(ImpactPlanner.passing).count)/\(hand.total)")
        }
        let text = "Trials T4d sweep, Acme 2015, intent_threshold 0.70..0.95 (6 values), \(String(format: "%.2f", secs)) s with storing\n" + s.table + "\n\n" + table.joined(separator: "\n") + "\n" + s.line + "\n"
        try text.write(to: Self.artifacts.appendingPathComponent("t4-sweep-threshold.txt"), atomically: true, encoding: .utf8)
        print(text)
        XCTAssertTrue(s.line.contains("A direction, not a proof"))
    }

    func testSweepValuesAndKeys() throws {
        XCTAssertEqual(try ImpactSweep.values("0.66..0.86/0.04"), [0.66, 0.7, 0.74, 0.78, 0.82, 0.86])
        XCTAssertEqual(try ImpactSweep.values("0.8,0.7,0.8"), [0.7, 0.8])
        XCTAssertThrowsError(try ImpactSweep.values("0.9..0.7"))
        XCTAssertThrowsError(try ImpactSweep.values("abc"))
        let p = try SystemProject.load(Self.reference)
        XCTAssertEqual(try ImpactSweep.controlKey("intake.threshold", project: p).key, "intent_threshold")
        XCTAssertEqual(try ImpactSweep.controlKey("approval_limits.invoice_usd", project: p).current, 25000)
        XCTAssertThrowsError(try ImpactSweep.controlKey("llm_refinement", project: p))
        XCTAssertEqual(ImpactSweep.neighbours(of: 0.78), [0.66, 0.7, 0.74, 0.78, 0.82, 0.86])
    }

    // MARK: CLI

    struct Result { var code: Int32; var out: [String]; var err: [String]; var all: String { (out + err).joined(separator: "\n") } }
    func cli(_ args: [String]) -> Result {
        var o: [String] = [], e: [String] = []
        let code = TrialsCLI(cwd: tmp, out: { o.append($0) }, err: { e.append($0) }).run(args)
        return Result(code: code, out: o, err: e)
    }

    func testTheImpactCommand() throws {
        let root = try acmeCopy()
        // Outside git with nothing set: nothing to compare.
        let none = cli(["impact", "--project", root])
        XCTAssertEqual(none.code, 0, none.all)
        XCTAssertTrue(none.all.contains("no change"), none.all)

        let set = cli(["impact", "--project", root, "--set", "intake.threshold=0.80", "--json", tmp + "/impact.json"])
        XCTAssertEqual(set.code, 1, set.all)
        XCTAssertTrue(set.all.contains("change: intake/controls.defaults.yaml · intent_threshold 0.85 → 0.8"), set.all)
        XCTAssertTrue(set.out.contains { $0.hasPrefix("  worse") && $0.contains("S-03 · r03-obligation-lookup") }, set.all)
        XCTAssertTrue(set.all.contains("reading: "), set.all)
        let j = try JSONValue(data: Data(contentsOf: URL(fileURLWithPath: tmp + "/impact.json")))
        XCTAssertEqual(j["rows"]?.array.first { $0["id"]?.string == "r03-obligation-lookup" }?["verdict"]?.string, "worse")
        XCTAssertEqual(j["net"]?["can_tell"]?.bool, false)
        XCTAssertEqual(try SystemProject.load(root).controlDefaults["intent_threshold"]?.double, 0.85, "--set writes nothing")

        let file = cli(["impact", "--project", root, "--set", "recipes/docket-change-to-action.yaml:roles.guard.max_moved_ratio=0.4"])
        XCTAssertEqual(file.code, 0, file.all)
        XCTAssertTrue(file.all.contains("docket-change-to-action/guard"), file.all)

        let changed = cli(["impact", "--project", root, "--changed", "recipes/obligation-lookup.yaml"])
        XCTAssertEqual(changed.code, 0, changed.all)
        XCTAssertTrue(changed.all.contains("r03-obligation-lookup"), changed.all)
        XCTAssertFalse(changed.out.contains { $0.contains("r01-go166") && $0.hasPrefix("  same") }, changed.all)

        let sweep = cli(["impact", "--project", root, "--sweep", "intake.threshold=0.80..0.85", "--steps", "2", "--no-store"])
        XCTAssertEqual(sweep.code, 1, "0.80 breaks r03: \(sweep.all)")
        XCTAssertTrue(sweep.all.contains("intent_threshold (now 0.85)"), sweep.all)
        XCTAssertTrue(sweep.all.contains("A direction, not a proof"), sweep.all)
        XCTAssertTrue(sweep.all.contains("not stored"), sweep.all)

        XCTAssertEqual(cli(["impact", "--project", root, "--sweep", "llm_refinement=0..1"]).code, 2)
        XCTAssertEqual(cli(["impact", "--project", root, "--bogus"]).code, 2)
        XCTAssertEqual(cli(["impact", "--project", root, "--set", "nonsense"]).code, 2)
    }
}

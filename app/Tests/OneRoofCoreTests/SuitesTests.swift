import XCTest
@testable import OneRoofCore

/// LAB-2711 · Trials T3a · `trials/suites.yaml`: Acme's four trial sets load, their members are what the selectors say,
/// the Swift writer and the generator agree byte for byte, X9 validates the file and X10 flags a set that names a
/// scenario, code or set that is not there, the flat form still reads and `migrate` wraps it, and `roof trials run --set`
/// runs exactly one set. LAB-2713/2714: which scenarios a change crosses (the stored-run walk T4 replaces).
final class SuitesTests: XCTestCase {
    static var reference: String { AcmeFacts.t5Reference }   // T3's hand counts (Faults = F-01 here; the full Faults set is FaultInjectorTests')
    var tmp = ""
    var runs = ""

    override func setUpWithError() throws {
        tmp = NSTemporaryDirectory() + "suites-\(UUID().uuidString)"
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

    func acmeCopy() throws -> String {
        let p = tmp + "/acme-\(UUID().uuidString.prefix(8))"
        try FileManager.default.copyItem(atPath: Self.reference, toPath: p)
        let sys = p + "/system.yaml"
        try String(contentsOfFile: sys, encoding: .utf8).replacingOccurrences(of: "\"read_only\": true", with: "\"read_only\": false")
            .write(toFile: sys, atomically: true, encoding: .utf8)
        return p
    }

    // MARK: The file

    func testAcmesFourSetsLoadWithTheirMembers() throws {
        let p = try SystemProject.load(Self.reference, readOnly: true)
        let s = try XCTUnwrap(try TrialSuites.load(p))
        XCTAssertEqual(s.sets.map(\.id), ["smoke", "regression", "faults", "ship-gate"])
        XCTAssertEqual(s.defaults.signatures, 1, "D85: one signature")
        XCTAssertEqual(s.defaults.realRuns, 3)
        XCTAssertEqual(s.defaults.budget[.mock]?.seconds, 60)
        XCTAssertEqual(s.defaults.budget[.real]?.usd, 5)
        XCTAssertEqual(s.mustPassSets.map(\.id), ["smoke", "regression"], "Smoke and Regression hold Save as live")
        XCTAssertEqual(s.set("ship-gate")?.mode, .real)
        XCTAssertEqual(s.set("ship-gate")?.holds, [.promote])
        XCTAssertEqual(s.set("faults")?.triggerText, "nightly 02:00")

        let scen = ScenarioCodec.load(p).scenarios
        let m = s.allMembers(scenarios: scen, folders: TrialSuites.storyFolders(p))
        XCTAssertEqual(m["smoke"]?.count, 12, "the 12 samples")
        XCTAssertTrue(m["smoke"]!.allSatisfy { $0.hasPrefix("r") && !$0.contains("matcher-times-out") })
        // Every story in trials/scenarios/, counted off the folder (31 since Trials T3g: the 12 samples, the clock story,
        // four multi-request stories and the 15 other T3g stories); none of the new stories is a sample, so not in Smoke.
        let inFolder = try FileManager.default.contentsOfDirectory(atPath: Self.reference + "/trials/scenarios").filter { $0.hasSuffix(".yaml") }.count
        XCTAssertEqual(inFolder, 31)
        XCTAssertEqual(m["regression"]?.count, inFolder, "every story in trials/scenarios/")
        XCTAssertTrue(m["regression"]!.contains("thread-r01-resubmitted-duplicate") && m["regression"]!.contains("thread-r09-bank-change-follow-up"))
        XCTAssertFalse(m["smoke"]!.contains { $0.hasPrefix("thread-") || $0.hasPrefix("route-") || $0.hasPrefix("variant-") || $0.hasPrefix("writes-") })
        XCTAssertEqual(m["ship-gate"], m["regression"], "the Ship gate is Regression")
        XCTAssertFalse(m["regression"]!.contains("r01-matcher-times-out"))
        XCTAssertEqual(m["faults"], ["r01-matcher-times-out"])
        XCTAssertEqual(m["ship-gate"], m["regression"], "the Ship gate is Regression, in real mode")
        XCTAssertTrue(s.unknownNames(scenarios: scen).isEmpty)
    }

    func testTheSwiftWriterAndTheGeneratorAgreeByteForByte() throws {
        let text = try String(contentsOfFile: Self.reference + "/" + TrialSuites.file, encoding: .utf8)
        let s = try TrialSuites.decode(try ProjectYAML.parse(text))
        XCTAssertEqual(s.text, text, "TrialSuites.text and tools/reference_scenarios.py SUITES write the same file")
        // Saving an unchanged file writes nothing.
        let p = try acmeCopy()
        XCTAssertEqual(try s.save(project: p, file: TrialSuites.file), [])
    }

    func testX9ValidatesTheNewFormAndX10FlagsWhatASetNamesThatIsNotThere() throws {
        let p = try acmeCopy()
        func problems(_ id: String) -> [CanvasProblem] { CrossPlaceChecks.run(project: p).problems.filter { $0.check == id } }
        XCTAssertEqual(problems("X9").map(\.message), [])
        XCTAssertEqual(problems("X10").map(\.message), [])
        var s = try XCTUnwrap(try TrialSuites.load(try SystemProject.load(p)))
        s.sets[0].select.ids = ["r99-no-such-story"]
        s.sets[1].select.codes = ["S-99"]
        s.sets[3].select.sets = ["nightly-only"]
        try s.save(project: p, file: TrialSuites.file)
        let m = problems("X10").map(\.message)
        XCTAssertTrue(m.contains("the trial set smoke names the scenario r99-no-such-story, which is not there"), m.joined(separator: "\n"))
        XCTAssertTrue(m.contains("the trial set regression names the code S-99, which is not there"), m.joined(separator: "\n"))
        XCTAssertTrue(m.contains("the trial set ship-gate names the set nightly-only, which is not there"), m.joined(separator: "\n"))
        // A bad trigger is X9's.
        let path = p + "/" + TrialSuites.file
        try String(contentsOfFile: path, encoding: .utf8).replacingOccurrences(of: "\"every_save\"", with: "\"sometimes\"").write(toFile: path, atomically: true, encoding: .utf8)
        XCTAssertTrue(problems("X9").map(\.message).contains { $0.contains("trigger") && $0.contains("sometimes") }, problems("X9").map(\.message).joined(separator: "\n"))
    }

    func testTheFlatFormStillReadsAndUpgradesIntoDefaults() throws {
        let flat = try ProjectYAML.parse("budget:\n  mock: {seconds: 30}\nreal: {runs: 2}\non_save: impacted\nsmoke: [r03-obligation-lookup, r11-out-of-scope]\n")
        let s = try TrialSuites.decode(flat)
        XCTAssertTrue(s.legacy)
        XCTAssertEqual(s.defaults.budget[.mock]?.seconds, 30)
        XCTAssertEqual(s.defaults.realRuns, 2)
        XCTAssertEqual(s.defaults.extra["on_save"], .string("impacted"))
        XCTAssertEqual(s.sets.map(\.id), ["smoke"])
        XCTAssertEqual(s.sets[0].select.ids, ["r03-obligation-lookup", "r11-out-of-scope"])
        let back = try TrialSuites.decode(try ProjectYAML.parse(s.text))
        XCTAssertFalse(back.legacy)
        XCTAssertEqual(back.defaults.budget[.mock]?.seconds, 30)
        XCTAssertEqual(back.sets, s.sets)
        // `suites --upgrade` on a project with the flat file.
        let p = try acmeCopy()
        try "budget:\n  mock: {seconds: 30}\nsmoke: [r03-obligation-lookup]\n".write(toFile: p + "/" + TrialSuites.file, atomically: true, encoding: .utf8)
        XCTAssertEqual(cli(["suites", "--project", p, "--upgrade"]).code, 0)
        let up = try XCTUnwrap(try TrialSuites.load(try SystemProject.load(p)))
        XCTAssertFalse(up.legacy)
        XCTAssertEqual(up.sets.first?.select.ids, ["r03-obligation-lookup"])
    }

    func testMovingACardWritesTheFileAndKeepsTheRestOfIt() throws {
        let p = try acmeCopy()
        let project = try SystemProject.load(p)
        var s = try XCTUnwrap(try TrialSuites.load(project))
        let scen = ScenarioCodec.load(project).scenarios
        let folders = TrialSuites.storyFolders(project)
        // r09 sits in Smoke by its tag: moving it to Faults excludes it from Smoke and names it in Faults.
        XCTAssertTrue(s.move("r09-bank-change-to-person", from: "smoke", to: "faults", scenarios: scen, folders: folders))
        XCTAssertEqual(s.set("smoke")?.select.exclude, ["r09-bank-change-to-person"])
        XCTAssertEqual(s.set("faults")?.select.ids, ["r09-bank-change-to-person"])
        XCTAssertEqual(s.members("smoke", scenarios: scen, folders: folders).count, 11)
        XCTAssertEqual(s.members("faults", scenarios: scen, folders: folders).count, 2)
        XCTAssertFalse(s.move("r09-bank-change-to-person", from: nil, to: "faults", scenarios: scen, folders: folders), "already there")
        // Moving it back drops the exclusion rather than adding an id.
        XCTAssertTrue(s.move("r09-bank-change-to-person", from: "faults", to: "smoke", scenarios: scen, folders: folders))
        XCTAssertEqual(s.set("smoke")?.select.exclude, [])
        XCTAssertEqual(s.set("smoke")?.select.ids, [])
        XCTAssertEqual(s.set("faults")?.select.ids, [])
        // A real write keeps every other line of the file.
        XCTAssertTrue(s.move("r11-out-of-scope", from: nil, to: "faults", scenarios: scen, folders: folders))
        let before = try String(contentsOfFile: p + "/" + TrialSuites.file, encoding: .utf8)
        XCTAssertEqual(try s.save(project: p, file: TrialSuites.file), [TrialSuites.file])
        let after = try String(contentsOfFile: p + "/" + TrialSuites.file, encoding: .utf8)
        let removed = Set(before.split(separator: "\n")).subtracting(after.split(separator: "\n"))
        XCTAssertTrue(removed.isEmpty, "only lines added: \(removed)")
        XCTAssertTrue(after.contains("\"r11-out-of-scope\""))
        XCTAssertEqual(try TrialSuites.load(try SystemProject.load(p))?.members("faults", scenarios: scen, folders: folders), ["r01-matcher-times-out", "r11-out-of-scope"])
    }

    // MARK: run --set

    func testRunSetRunsOneSetAndStoresItUnderItsId() throws {
        let p = try acmeCopy()
        let r = cli(["run", "--project", p, "--set", "smoke"])
        XCTAssertEqual(r.code, 0, r.all)
        let total = ScenarioCodec.load(try SystemProject.load(p)).scenarios.count
        XCTAssertTrue(r.out.first?.contains("12 of \(total) scenario(s)") ?? false, r.all)
        let store = RunStore(project: try SystemProject.load(p), base: runs)
        let run = try XCTUnwrap(store.latest())
        XCTAssertEqual(run.set, "smoke")
        XCTAssertEqual(run.total, 12)
        XCTAssertEqual(run.trigger, "roof trials run --set smoke")

        let f = cli(["run", "--project", p, "--set", "faults"])
        XCTAssertEqual(f.code, 0, f.all)
        XCTAssertEqual(store.latest()?.total, 1)

        let ship = cli(["run", "--project", p, "--set", "ship-gate"])
        XCTAssertEqual(ship.code, 2, "real mode needs a slot plan (Trials T7)")
        XCTAssertTrue(ship.all.contains("no slot plan"), ship.all)
        let nope = cli(["run", "--project", p, "--set", "nightly-only"])
        XCTAssertEqual(nope.code, 2)
        XCTAssertTrue(nope.all.contains("no such trial set (smoke, regression, faults, ship-gate)"), nope.all)
        XCTAssertEqual(cli(["run", "--project", p, "--set", "smoke", "--only", "r03-obligation-lookup"]).code, 2, "one or the other")

        let list = cli(["suites", "--project", p])
        XCTAssertEqual(list.code, 0)
        XCTAssertTrue(list.out.contains { $0.contains("smoke") && $0.contains("12") && $0.contains("every save") && $0.contains("must pass") }, list.all)
        XCTAssertTrue(list.out.contains { $0.contains("ship-gate") && $0.contains("real") && $0.contains("before Promote") }, list.all)
    }

    // MARK: Crossing the change (until T4)

    /// One stored run of everything, then the crossing for a change.
    /// Every story Acme ships (16 since Trials T0m), counted off its trials folders.
    func acmeStoryCount() throws -> Int { ScenarioCodec.load(try SystemProject.load(Self.reference)).scenarios.count }

    func crossing(_ files: [String]) throws -> [ScenarioID: String] {
        let p = try acmeCopy()
        let project = try SystemProject.load(p)
        let store = RunStore(project: project, base: runs)
        let scen = ScenarioCodec.load(project).scenarios
        if store.numbers().isEmpty {
            var suite = ScenarioRunner(project: project).run(scen)
            Baselines.compare(&suite, project: project)
            try store.store(suite, project: project, scenarios: scen, trigger: "test")
        }
        return Crossing.select(TrialChange(files: files), project: project, scenarios: scen, paths: Crossing.paths(store))
    }

    func testAnObligationLookupEditCrossesOnlyTheStoriesThatRunIt() throws {
        let sel = try crossing(["recipes/obligation-lookup.yaml"])
        // By hand: the stories whose recipe is obligation-lookup (r03, r12, and since Trials T3g eval item int-134 and
        // the compliance desk's escalation on r12).
        XCTAssertEqual(sel.keys.sorted(), ["r03-obligation-lookup", "r12-filing-deadline-lookup", "route-int134-obligation-and-deadline",
                                           "variant-r12-compliance-escalates-to-deputy"])
        XCTAssertTrue(sel["r03-obligation-lookup"]?.hasPrefix("passes obligation-lookup/") ?? false, "\(sel)")
    }

    func testAnIntakeEditCrossesEveryStoryThatPassesIntake() throws {
        let sel = try crossing(["intake/controls.defaults.yaml"])
        XCTAssertEqual(sel.count, try acmeStoryCount(), "every Acme story passes the intake steps")
        // T4's whole-file diff counts the intake controls file as read by every run.
    }

    func testQuietFilesCrossNothingAndUnknownFilesCrossEverything() throws {
        XCTAssertEqual(try crossing(["evals/runs.yaml", "recipes/docket-change-to-action.layout.json", "trials/suites.yaml", "README.md"]), [:])
        XCTAssertEqual(try crossing(["models.yaml"]).count, try acmeStoryCount())
    }

    func testADownstreamBlockIsCrossedThroughTheWalk() throws {
        // T4's walk: an agent's file seeds the blocks it plays, and every block downstream of them is walked.
        let sel = try crossing(["agents/warrant-writer.yaml"])
        XCTAssertTrue(sel.keys.contains("r01-go166-rule-change"), "\(sel)")
        XCTAssertFalse(sel.keys.contains("r03-obligation-lookup"), "\(sel)")
    }

    func testAStoryThatNeverPassedIsAlwaysSelected() throws {
        let p = try acmeCopy()
        let project = try SystemProject.load(p)
        let scen = ScenarioCodec.load(project).scenarios
        let store = RunStore(project: project, base: runs)   // no stored run at all
        let sel = Crossing.select(TrialChange(files: ["recipes/obligation-lookup.yaml"]), project: project, scenarios: scen, paths: Crossing.paths(store))
        XCTAssertEqual(sel.count, scen.count)
        XCTAssertTrue(sel.values.allSatisfy { $0.hasPrefix("never passed") }, "\(sel)")
        XCTAssertEqual(Crossing.select(TrialChange(files: ["evals/runs.yaml"]), project: project, scenarios: scen, paths: Crossing.paths(store)), [:], "a change that reads nothing selects nothing")
    }

    func testHoldDryRunListsTheCrossingMustPassStories() throws {
        let p = try acmeCopy()
        XCTAssertEqual(cli(["run", "--project", p]).code, 0)
        let r = cli(["hold", "--project", p, "--changed", "recipes/obligation-lookup.yaml", "--dry-run"])
        XCTAssertEqual(r.code, 0, r.all)
        XCTAssertTrue(r.out.contains { $0.contains("r03-obligation-lookup · Smoke, Regression · passes obligation-lookup/") }, r.all)
        XCTAssertTrue(r.out.last?.hasPrefix("4 must-pass scenario(s) cross the change") ?? false, r.all)
        let real = cli(["hold", "--project", p, "--changed", "recipes/obligation-lookup.yaml"])
        XCTAssertEqual(real.code, 0, real.all)
        XCTAssertTrue(real.all.contains("· clear"), real.all)
    }

    /// LAB-2809 · The CLI hold reads "the change" off disk, so it has no separate "before": it must select the crossing
    /// stories the way `--dry-run` does (whole files), not diff the saved file against itself (which crosses nothing and
    /// said "clear"). Lowering the intent threshold holds, for a plain saved copy and for an uncommitted copy in git.
    func testHoldOnASavedChangeRunsWhatTheDryRunListsAndHolds() throws {
        func lower(_ p: String) throws {
            let f = p + "/intake/controls.defaults.yaml"
            let s = try String(contentsOfFile: f, encoding: .utf8)
            XCTAssertTrue(s.contains("\"intent_threshold\": 0.85"), "Acme's threshold moved: update this test")
            try s.replacingOccurrences(of: "\"intent_threshold\": 0.85", with: "\"intent_threshold\": 0.80").write(toFile: f, atomically: true, encoding: .utf8)
        }
        for inGit in [false, true] {
            let p = try acmeCopy()
            if inGit {
                func git(_ a: String...) { _ = Foundations.run(GitDiff.git, ["-C", p, "-c", "user.name=t", "-c", "user.email=t@t"] + a) }
                git("init", "-q"); git("add", "-A"); git("commit", "-qm", "base")
            }
            try lower(p)
            let dry = cli(["hold", "--project", p, "--changed", "intake/controls.defaults.yaml", "--dry-run"])
            XCTAssertEqual(dry.code, 0, dry.all)
            let listed = dry.out.last ?? ""
            XCTAssertTrue(listed.hasSuffix("must-pass scenario(s) cross the change") && !listed.hasPrefix("0 "), dry.all)
            let real = cli(["hold", "--project", p, "--changed", "intake/controls.defaults.yaml"])
            XCTAssertEqual(real.code, 1, "git \(inGit): " + real.all)
            XCTAssertTrue(real.all.contains("· held"), "git \(inGit): " + real.all)
            let crosses = real.out.filter { $0.hasPrefix("  crosses ") }.count
            XCTAssertEqual("\(crosses) must-pass scenario(s) cross the change", listed, "the hold runs exactly what the dry run lists")
        }
    }
}

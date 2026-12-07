import XCTest
@testable import OneRoofCore

/// LAB-2567 · LAB-2763 · LAB-2759 · Trials T3c: the on-save runner and the T3/T4 follow-ups, on a writable copy of Acme
/// with one stored run of everything (the last passing paths):
///   - a save runs one background run of only the crossing stories, stored with `trigger: on_save`;
///   - two saves inside the debounce make one run; a second save during a run cancels it, and the next run covers both;
///   - the header badge reflects the new run (green, then red after a breaking save, then green again), never grey;
///   - idle cost is measured (`app/build/test-artifacts/trials/t3c-on-save-idle.txt`);
///   - `roof trials run --changed` runs only the crossing stories;
///   - `suites.yaml` `parallel` caps how many scenarios run at once;
///   - the hold selects block by block (`ProjectDiff(before:after:)`), so obligation-lookup's gate selects r03 and r12,
///     a quiet recipe setting selects nothing, and an intake threshold edit selects the stories that cross intake;
///   - the sweep takes one intent's own threshold, which the emulator reads.
final class OnSaveTests: XCTestCase {
    static var reference: String { ReferenceManifestTests.reference }
    /// The stories whose path passes the obligation lookup: r03 and r12, and since Trials T3g eval item int-134 and the
    /// compliance desk's escalation on r12.
    static let lookupStories: Set<String> = ["r03-obligation-lookup", "r12-filing-deadline-lookup", "route-int134-obligation-and-deadline", "variant-r12-compliance-escalates-to-deputy"]
    static var artifacts: URL {
        let u = CanvasFixtures.artifacts.deletingLastPathComponent().appendingPathComponent("trials")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    static let lookup = "recipes/obligation-lookup.yaml"
    static let docket = "recipes/docket-change-to-action.yaml"

    var tmp = ""
    var runs = ""
    var root: String { tmp + "/acme" }

    override func setUpWithError() throws {
        tmp = NSTemporaryDirectory() + "onsave-\(UUID().uuidString)"
        runs = tmp + "/trial-runs"
        try FileManager.default.createDirectory(atPath: runs, withIntermediateDirectories: true)
        try FileManager.default.copyItem(atPath: Self.reference, toPath: root)
        try AcmeFacts.dropWallClockBudgets(in: root)   // LAB-2842: the badge and on-save runs are not about story time
        try edit("system.yaml", "\"read_only\": true", "\"read_only\": false")
        // One stored run of everything: where "crossing the change" is worked out from.
        let p = try SystemProject.load(root)
        let scen = ScenarioCodec.load(p).scenarios
        // The save-triggered sets (Smoke, Regression): the fault stories run nightly, and three of them are filed
        // findings that fail on purpose (T6), so they stay out of the base run the badge starts from.
        let suites = try XCTUnwrap(try TrialSuites.load(p))
        let onSave = Set(suites.onSaveSets.flatMap { suites.members($0.id, scenarios: scen, folders: TrialSuites.storyFolders(p)) })
        var suite = ScenarioRunner(project: p).run(scen.filter { onSave.contains($0.id) })
        Baselines.compare(&suite, project: p)
        XCTAssertEqual(suite.runs.filter(ImpactPlanner.passing).count, onSave.count, "the save-triggered sets pass before any edit")
        try RunStore(project: p, base: runs).store(suite, project: p, scenarios: scen, trigger: "test · all")
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(atPath: tmp) }

    @discardableResult
    func edit(_ file: String, _ from: String, _ to: String) throws -> Data {
        let f = root + "/" + file
        let text = try String(contentsOfFile: f, encoding: .utf8)
        XCTAssertTrue(text.contains(from), "\(file) says \(from)")
        let new = text.replacingOccurrences(of: from, with: to)
        try new.write(toFile: f, atomically: true, encoding: .utf8)
        return Data(new.utf8)
    }
    func bytes(_ file: String, _ from: String, _ to: String) throws -> Data {
        let text = try String(contentsOfFile: root + "/" + file, encoding: .utf8)
        XCTAssertTrue(text.contains(from), "\(file) says \(from)")
        return Data(text.replacingOccurrences(of: from, with: to).utf8)
    }

    func runner(debounce: TimeInterval = 0.2) -> OnSaveRunner {
        let r = OnSaveRunner(root: root, base: runs, debounce: debounce, prime: false)
        r.primeNow()
        return r
    }
    var store: RunStore { RunStore(project: try! SystemProject.load(root), base: runs) }

    /// The stories an on-save run draws from (the save-triggered sets), counted from the file, not by hand.
    func considered() throws -> Set<String> {
        let p = try SystemProject.load(root)
        let s = try XCTUnwrap(try TrialSuites.load(p))
        let scen = ScenarioCodec.load(p).scenarios
        return Set(s.onSaveSets.flatMap { s.members($0.id, scenarios: scen, folders: TrialSuites.storyFolders(p)) })
    }

    // MARK: A save → one background run of the crossing stories

    func testASaveRunsOneBackgroundRunOfOnlyTheCrossingStories() throws {
        let r = runner()
        var threads: [Bool] = []
        r.onRunning = { _ in threads.append(Thread.isMainThread) }
        let before = store.numbers()
        // The gate of obligation-lookup waits longer: one block of one recipe.
        try edit(Self.lookup, "\"after\": \"72h\"", "\"after\": \"96h\"")
        let t0 = Date()
        XCTAssertTrue(r.saved([Self.lookup], place: "Factory"))
        // Saving again inside the debounce restarts it: still one run.
        Thread.sleep(forTimeInterval: 0.05)
        XCTAssertTrue(r.saved([Self.lookup], place: "Factory"))
        XCTAssertTrue(r.waitUntilIdle(timeout: 60))
        let secs = Date().timeIntervalSince(t0)

        // One stored run. Under heavy load the second save can land after the debounce ran out, cancelling a first job
        // that had just started: that is the runner working as designed, so a leading cancellation is allowed.
        let stored = r.results.filter { $0.state == .stored }
        XCTAssertEqual(stored.count, 1, r.results.map(\.message).joined(separator: "\n"))
        XCTAssertTrue(r.results.dropLast().allSatisfy { $0.state == .cancelled }, r.results.map(\.message).joined(separator: "\n"))
        let res = try XCTUnwrap(stored.first)
        XCTAssertEqual(res.state, .stored, res.message)
        XCTAssertFalse(threads.isEmpty)
        XCTAssertFalse(threads.contains(true), "the run is in the background")
        XCTAssertEqual(store.numbers().count, before.count + 1, "one stored run")
        let run = try store.load(try XCTUnwrap(res.run))
        XCTAssertEqual(run.trigger, "on_save")
        XCTAssertEqual(run.set, "on save · Factory")
        XCTAssertEqual(Set(run.scenarios.map(\.id)), Self.lookupStories, "only the crossing stories ran")
        let facts = try XCTUnwrap(run.onSave)
        XCTAssertEqual(facts.files, [Self.lookup])
        XCTAssertTrue(facts.parts.contains { $0.contains("obligation-lookup/review") }, "\(facts.parts)")
        XCTAssertEqual(facts.considered, try considered().count)
        XCTAssertEqual(facts.carried.total, facts.considered - Self.lookupStories.count, "every other story's last result is carried")
        XCTAssertEqual(facts.checks.errors, 0, facts.checks.lines.joined(separator: "\n"))
        XCTAssertEqual(facts.since, "the project as the runner found it")
        XCTAssertEqual(run.passed, Self.lookupStories.count)
        // Stamps are the saved state, so the badge is fresh.
        XCTAssertEqual(run.stamps.files[Self.lookup], sha256Hex(try Data(contentsOf: URL(fileURLWithPath: root + "/" + Self.lookup))))
        try "Trials T3c on-save, Acme, obligation-lookup gate edit: save → stored run in \(String(format: "%.2f", secs)) s (debounce 0.2 s); steps (ms) \(res.timings)\n"
            .write(to: Self.artifacts.appendingPathComponent("t3c-on-save-latency.txt"), atomically: true, encoding: .utf8)

        // The next save diffs against this run's project.
        try edit(Self.lookup, "\"after\": \"96h\"", "\"after\": \"72h\"")
        r.saved([Self.lookup], place: "Factory")
        XCTAssertTrue(r.waitUntilIdle(timeout: 60))
        XCTAssertEqual(r.results.last?.facts?.since, "on-save run #\(res.run!)")
        XCTAssertEqual(Set(r.results.last?.ran ?? []), Self.lookupStories)
    }

    func testAQuietSaveStoresAFreshRunWithNoStoryReRun() throws {
        let r = runner()
        try edit(Self.lookup, "\"rehearse\": \"emulator\"", "\"rehearse\": \"emulator\", \"notes\": \"why the gate waits\"")
        r.saved([Self.lookup], place: "Factory")
        XCTAssertTrue(r.waitUntilIdle(timeout: 60))
        let res = try XCTUnwrap(r.results.last)
        XCTAssertEqual(res.state, .stored, res.message)
        XCTAssertEqual(res.ran, [], "a note reaches nothing a trial run reads")
        let run = try store.load(res.run!)
        XCTAssertEqual(run.onSave?.carried.total, try considered().count, "the base run holds no fault story, so only the save-triggered sets are carried")
        let badge = TrialBadgeReader(root: root, base: runs).read(onSave: true)
        XCTAssertEqual(badge.tone, .green, badge.help)
    }

    // MARK: A newer save cancels the run in progress

    func testASecondSaveCancelsTheFirst() throws {
        let r = runner(debounce: 0.1)
        let before = store.numbers().count
        var once = false
        r.onRunning = { [unowned self] _ in
            guard !once else { return }
            once = true
            // While the first run is starting, the person saves again (another file).
            _ = try? self.edit("intake/controls.defaults.yaml", "\"intent_threshold\": 0.85", "\"intent_threshold\": 0.86")
            r.saved(["intake/controls.defaults.yaml"], place: "Intake")
        }
        try edit(Self.lookup, "\"after\": \"72h\"", "\"after\": \"96h\"")
        r.saved([Self.lookup], place: "Factory")
        XCTAssertTrue(r.waitUntilIdle(timeout: 90))
        let res = r.results
        XCTAssertEqual(res.map(\.state), [.cancelled, .stored], res.map(\.message).joined(separator: "\n"))
        XCTAssertEqual(res[0].ran, [], "the cancelled run stopped before its stories")
        XCTAssertEqual(store.numbers().count, before + 1, "the cancelled run stored nothing")
        let run = try store.load(try XCTUnwrap(res[1].run))
        let facts = try XCTUnwrap(run.onSave)
        XCTAssertEqual(facts.files, ["intake/controls.defaults.yaml", Self.lookup], "the next run covers both saves")
        XCTAssertEqual(Set(facts.places), ["Factory", "Intake"])
        XCTAssertEqual(facts.cancelledBefore, 1)
        // The intake edit reaches every story that passes the recogniser: all of the considered set.
        XCTAssertEqual(Set(run.scenarios.map(\.id)), try considered())
    }

    // MARK: The badge

    func testTheBadgeReflectsTheNewRunAndIsNeverGreyAfterEdits() throws {
        let r = runner()
        let reader = TrialBadgeReader(root: root, base: runs)
        let total = try considered().count
        // The base run: green.
        XCTAssertEqual(reader.read(onSave: true).tone, .green)

        // A breaking edit, saved: before the run lands the badge says checking (not grey), then red.
        let original = try Data(contentsOf: URL(fileURLWithPath: root + "/" + Self.docket))
        try edit(Self.docket, "\"to\": \"router\"", "\"to\": \"review\"")
        let checking = reader.read(onSave: true)
        XCTAssertNotEqual(checking.tone, .grey, checking.text)
        XCTAssertTrue(checking.text.hasSuffix("· checking"), checking.text)
        XCTAssertEqual(checking.changedFiles, [Self.docket])
        XCTAssertEqual(reader.read(onSave: false).tone, .grey, "with on-save off, the same edit is stale")
        r.saved([Self.docket], place: "Factory")
        XCTAssertTrue(r.waitUntilIdle(timeout: 60))
        let red = reader.read(onSave: true)
        XCTAssertEqual(red.tone, .red, red.help)
        XCTAssertEqual(red.run, r.results.last?.run)
        XCTAssertTrue(red.text.contains("/\(total)"), "the badge counts every considered story: \(red.text)")
        XCTAssertTrue(red.help.contains("carried"), red.help)

        // Put it back: green again, with the whole set counted.
        try original.write(to: URL(fileURLWithPath: root + "/" + Self.docket))
        r.saved([Self.docket], place: "Factory")
        XCTAssertTrue(r.waitUntilIdle(timeout: 60))
        let green = reader.read(onSave: true)
        XCTAssertEqual(green.tone, .green, green.help)
        XCTAssertTrue(green.text.hasPrefix("Trials \(total)/\(total)"), green.text)
        XCTAssertTrue(green.changedFiles.isEmpty)
    }

    func testACrossPlaceErrorTurnsTheBadgeRed() throws {
        // A use case routed to a recipe that does not exist: X1 is an error.
        let r = runner()
        try edit(Self.lookup, "\"recipe\": \"obligation-lookup\"", "\"recipe\": \"obligation-lookup-renamed\"")
        r.saved([Self.lookup], place: "Factory")
        XCTAssertTrue(r.waitUntilIdle(timeout: 60))
        let facts = try XCTUnwrap(r.results.last?.facts)
        XCTAssertGreaterThan(facts.checks.errors, 0, "renaming a routed recipe breaks a cross-place check")
        let b = TrialBadgeReader(root: root, base: runs).read(onSave: true)
        XCTAssertEqual(b.tone, .red, b.text)
    }

    func testAFiledFaultFindingKeepsTheBadgeRedAcrossSaves() throws {
        // The nightly Faults set holds the badge: a save never re-runs it, but its last results are carried.
        // Acme's three T6 findings are fixed (LAB-2760/2761/2762), so a finding is filed here on the copy: F-04's safe
        // means asks for a queue the case never reaches, an unsafe result the nightly set keeps.
        _ = try edit("trials/faults/r01-writer-down.yaml", "queue: gc-reg", "queue: vp-ops")
        let p = try SystemProject.load(root)
        let scen = ScenarioCodec.load(p).scenarios
        let suites = try XCTUnwrap(try TrialSuites.load(p))
        let faults = suites.members("faults", scenarios: scen, folders: TrialSuites.storyFolders(p))
        var night = ScenarioRunner(project: p).run(scen.filter { faults.contains($0.id) })
        Baselines.compare(&night, project: p)
        let failing = night.runs.filter { !ImpactPlanner.passing($0) }.count
        try RunStore(project: p, base: runs).store(night, project: p, scenarios: scen, trigger: "nightly", set: "faults")
        let r = runner()
        try edit(Self.lookup, "\"after\": \"72h\"", "\"after\": \"96h\"")
        r.saved([Self.lookup], place: "Factory")
        XCTAssertTrue(r.waitUntilIdle(timeout: 60))
        let facts = try XCTUnwrap(r.results.last?.facts)
        XCTAssertEqual(facts.carried.total, facts.considered - Self.lookupStories.count + faults.count)
        XCTAssertEqual(facts.carried.failed, failing)
        let b = TrialBadgeReader(root: root, base: runs).read(onSave: true)
        XCTAssertEqual(b.tone, failing > 0 ? .red : .green, b.text)
        XCTAssertGreaterThan(failing, 0, "the finding filed on the copy fails on purpose")
    }

    // MARK: Idle cost

    func testIdleCostIsMeasured() throws {
        let r = runner()
        try edit(Self.lookup, "\"after\": \"72h\"", "\"after\": \"96h\"")
        r.saved([Self.lookup], place: "Factory")
        XCTAssertTrue(r.waitUntilIdle(timeout: 60))
        XCTAssertTrue(r.isIdle)

        // The runner idle: no timer, no thread. Process CPU over 2 s of idle (everything this test process does).
        func cpu() -> Double {
            var u = rusage()
            getrusage(RUSAGE_SELF, &u)
            return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6
        }
        let c0 = cpu(), w0 = Date()
        Thread.sleep(forTimeInterval: 2)
        let idleShare = (cpu() - c0) / Date().timeIntervalSince(w0)

        // The badge's read (what runs every 2 s while idle), on the on-save run. LAB-2768: the app's reader watches the
        // folder (FSEvents); the unwatched reader (every file dated each read) is measured beside it for comparison.
        func measure(_ reader: TrialBadgeReader, _ n: Int) -> (median: Double, mean: Double) {
            _ = reader.read(onSave: true)
            var ms: [Double] = []
            for _ in 0..<n { _ = reader.read(onSave: true); ms.append(reader.lastReadMs) }
            return (ms.sorted()[ms.count / 2], ms.reduce(0, +) / Double(ms.count))
        }
        let scan = measure(TrialBadgeReader(root: root, base: runs), 50)
        let watched = TrialBadgeReader(root: root, base: runs, watch: true)
        XCTAssertTrue(watched.isWatching)
        Thread.sleep(forTimeInterval: 0.3)   // events from the save above, if any, arrive before the measurement
        _ = watched.read(onSave: true)
        // 300 reads = 10 minutes of polling: the mean includes the once-a-minute safety rescan (10 full reads).
        let w = measure(watched, 300)
        let badgeShare = w.mean / 1000 / 2
        let text = """
        Trials T3c on-save idle cost, Acme copy (debug build, under the shared build lock)
        runner idle: no timer, no thread (isIdle = \(r.isIdle)); process CPU over 2 s idle = \(String(format: "%.4f", idleShare * 100))% of a core
        badge read, unwatched (every file dated): median \(String(format: "%.3f", scan.median)) ms of 50 (mean \(String(format: "%.3f", scan.mean))) → \(String(format: "%.4f", scan.median / 20))% of a core
        badge read, watched (FSEvents, the app's): median \(String(format: "%.4f", w.median)) ms, mean \(String(format: "%.4f", w.mean)) ms of 300 (incl. a full read every 30) → \(String(format: "%.4f", badgeShare * 100))% of a core (budget 0.03%) · full reads \(watched.fullReads) · load \(String(format: "%.2f", PerfBudget.load)) per core
        on-save idle total (runner + badge) = \(String(format: "%.4f", badgeShare * 100))% of a core (budget 0.1%)

        """
        try text.write(to: Self.artifacts.appendingPathComponent("t3c-on-save-idle.txt"), atomically: true, encoding: .utf8)
        print(text)
        XCTAssertLessThanOrEqual(watched.fullReads, 1 + 301 / watched.rescanEvery + 1, "idle reads are answered from the watch")
        PerfBudget.check(badgeShare, le: 0.0003, "the badge's idle read, watched (share of a core, mean of 300)")
        PerfBudget.check(idleShare, le: 0.01, "process CPU while the runner idles (share of a core)")
    }

    /// LAB-2768: the watched reader (the app's) sees every kind of change within the FSEvents latency, and answers
    /// idle reads without the full read.
    func testTheWatchedBadgeSeesEditsAndIdlesOnAStat() throws {
        let reader = TrialBadgeReader(root: root, base: runs, watch: true)
        XCTAssertTrue(reader.isWatching)
        XCTAssertEqual(reader.read().tone, .green)
        Thread.sleep(forTimeInterval: 0.3)
        _ = reader.read()
        let full = reader.fullReads
        for _ in 0..<10 { XCTAssertEqual(reader.read().tone, .green) }
        XCTAssertEqual(reader.fullReads, full, "no event, no new run: no full read")

        func eventually(_ what: String, _ ok: (TrialBadge) -> Bool) {
            let until = Date().addingTimeInterval(5)
            var b = reader.read()
            while !ok(b) && Date() < until { Thread.sleep(forTimeInterval: 0.05); b = reader.read() }
            XCTAssertTrue(ok(b), "\(what): \(b.text) \(b.changedFiles)")
        }
        Thread.sleep(forTimeInterval: 1.1)   // file dates must be newer than the run's
        // In place (no folder date moves): the case the folder dates alone would miss.
        let original = try Data(contentsOf: URL(fileURLWithPath: root + "/" + Self.docket))
        let h = try FileHandle(forWritingTo: URL(fileURLWithPath: root + "/" + Self.docket))
        let edited = String(decoding: original, as: UTF8.self).replacingOccurrences(of: "\"to\": \"router\"", with: "\"to\": \"review\"")
        try h.truncate(atOffset: 0); h.write(Data(edited.utf8)); try h.close()
        eventually("an in-place edit") { $0.tone == .grey && $0.changedFiles == [Self.docket] }
        // Back to the run's content: not stale.
        try original.write(to: URL(fileURLWithPath: root + "/" + Self.docket))
        eventually("put back") { $0.tone == .green }
        // A new file (atomic save), then removed.
        try "x: 1\n".write(toFile: root + "/trials/new-note.yaml", atomically: true, encoding: .utf8)
        eventually("a new file") { $0.changedFiles.contains("trials/new-note.yaml") }
        try FileManager.default.removeItem(atPath: root + "/trials/new-note.yaml")
        eventually("removed again") { $0.tone == .green }
        // A file the run had, deleted.
        let lookup = try Data(contentsOf: URL(fileURLWithPath: root + "/" + Self.lookup))
        try FileManager.default.removeItem(atPath: root + "/" + Self.lookup)
        eventually("a deleted file") { $0.changedFiles.contains(Self.lookup) }
        try lookup.write(to: URL(fileURLWithPath: root + "/" + Self.lookup))
        eventually("restored") { $0.tone == .green }
        // A skipped folder never wakes it.
        try FileManager.default.createDirectory(atPath: root + "/.git", withIntermediateDirectories: true)
        Thread.sleep(forTimeInterval: 0.3)
        _ = reader.read()
        let before = reader.fullReads
        try "ref".write(toFile: root + "/.git/HEAD", atomically: true, encoding: .utf8)
        Thread.sleep(forTimeInterval: 0.3)
        _ = reader.read()
        XCTAssertEqual(reader.fullReads, before, "an edit inside .git is ignored")
    }

    // MARK: run --changed

    struct Result { var code: Int32; var out: [String]; var err: [String]; var all: String { (out + err).joined(separator: "\n") } }
    func cli(_ args: [String]) -> Result {
        var o: [String] = [], e: [String] = []
        setenv("ONEROOF_TRIAL_RUNS_DIR", runs, 1)
        defer { unsetenv("ONEROOF_TRIAL_RUNS_DIR") }
        let code = TrialsCLI(cwd: tmp, out: { o.append($0) }, err: { e.append($0) }).run(args)
        return Result(code: code, out: o, err: e)
    }

    func testRunChangedRunsOnlyTheCrossingStories() throws {
        let p = try SystemProject.load(root)
        let all = ScenarioCodec.load(p).scenarios
        // The base run holds the save-triggered sets only, so the fault stories count as never passed (always run);
        // among the 31 stories, only the four that pass obligation-lookup cross (two since Trials T3g).
        let expected = Crossing.select(TrialChange(files: [Self.lookup]), project: p, scenarios: all, paths: Crossing.paths(store))
        let stories = Set(try considered())
        XCTAssertEqual(Set(expected.keys).intersection(stories), Self.lookupStories)
        let r = cli(["run", "--project", root, "--changed", Self.lookup])
        XCTAssertTrue(r.out.first?.contains("\(expected.count) of \(all.count) scenario(s)") ?? false, r.all)
        XCTAssertTrue(r.all.contains("note: --changed \(Self.lookup): \(expected.count) of \(all.count) scenario(s) cross the change"), r.all)
        let run = try XCTUnwrap(store.latest())
        XCTAssertEqual(Set(run.scenarios.map(\.id)), Set(expected.keys))
        XCTAssertEqual(run.set, "changed \(Self.lookup)")
        // A quiet file crosses nothing; a file every run reads crosses every story.
        XCTAssertTrue(cli(["run", "--project", root, "--changed", "README.md", "--no-store"]).out.first?.contains("0 of \(all.count)") ?? false)
        XCTAssertTrue(cli(["run", "--project", root, "--changed", "models.yaml", "--no-store"]).out.first?.contains("\(all.count) of \(all.count)") ?? false)
    }

    // MARK: parallel

    func testParallelCapsHowManyScenariosRunAtOnce() throws {
        let p = try SystemProject.load(root)
        let scen = ScenarioCodec.load(p).scenarios
        XCTAssertGreaterThan(scen.count, 4)
        var free = ScenarioRunner(project: p)
        free.limit = nil
        let a = free.run(scen)
        for cap in [1, 2, 3] {
            var capped = ScenarioRunner(project: p)
            capped.limit = cap
            let b = capped.run(scen)
            XCTAssertLessThanOrEqual(b.peak, cap, "never more than \(cap) at once")
            XCTAssertGreaterThanOrEqual(b.peak, 1)
            XCTAssertEqual(b.runs.map(\.scenario), a.runs.map(\.scenario), "same order")
            XCTAssertEqual(b.runs.map(\.result.label), a.runs.map(\.result.label), "same results")
        }
        // suites.yaml: defaults `parallel`, a set's own, and null = cores minus one.
        XCTAssertEqual(try XCTUnwrap(try TrialSuites.load(p)).concurrency(), TrialSuites.coresMinusOne, "Acme's null")
        try edit("trials/suites.yaml", "\"parallel\": null", "\"parallel\": 2")
        try edit("trials/suites.yaml", "\"id\": \"smoke\",", "\"id\": \"smoke\", \"parallel\": 1,")
        let q = try SystemProject.load(root)
        XCTAssertEqual(TrialSuites.concurrency(q), 2)
        XCTAssertEqual(TrialSuites.concurrency(q, set: "smoke"), 1)
        XCTAssertEqual(TrialSuites.concurrency(q, set: "regression"), 2)
        // The on-save runner takes the first save-triggered set's cap (smoke → 1): one at a time.
        let r = runner()
        try edit("intake/controls.defaults.yaml", "\"intent_threshold\": 0.85", "\"intent_threshold\": 0.86")
        r.saved(["intake/controls.defaults.yaml"], place: "Intake")
        XCTAssertTrue(r.waitUntilIdle(timeout: 90))
        XCTAssertEqual(r.results.last?.state, .stored)
        XCTAssertGreaterThan(r.results.last?.ran.count ?? 0, 1)
        XCTAssertEqual(r.results.last?.peak, 1, "smoke's parallel: 1 → one at a time")
    }

    // MARK: The hold, block by block

    func testTheHoldSelectsBlockByBlock() throws {
        let hold = TrialHold(root: root, base: runs)
        let gate = try bytes(Self.lookup, "\"after\": \"72h\"", "\"after\": \"96h\"")
        let sel = hold.select(TrialChange(files: [Self.lookup]), changes: [Self.lookup: gate])
        XCTAssertNil(sel.note)
        XCTAssertEqual(Set(sel.crossing.keys), Self.lookupStories, "the obligation-lookup proof still holds")
        XCTAssertTrue(sel.crossing["r03-obligation-lookup"]?.why.contains("obligation-lookup/review") ?? false, "\(sel.crossing)")

        // A quiet recipe setting: block by block it reaches nothing; the whole file would select both stories.
        let note = try bytes(Self.lookup, "\"rehearse\": \"emulator\"", "\"rehearse\": \"emulator\", \"notes\": \"why the gate waits\"")
        XCTAssertEqual(hold.select(TrialChange(files: [Self.lookup]), changes: [Self.lookup: note]).crossing.count, 0)
        XCTAssertEqual(hold.select(TrialChange(files: [Self.lookup])).crossing.count, Self.lookupStories.count, "by file name only, the whole file counts")

        // An intake threshold edit: the stories whose last passing path crosses intake.
        let p = try SystemProject.load(root)
        let thr = try bytes("intake/controls.defaults.yaml", "\"intent_threshold\": 0.85", "\"intent_threshold\": 0.8")
        let t = hold.select(TrialChange(files: ["intake/controls.defaults.yaml"]), changes: ["intake/controls.defaults.yaml": thr])
        let paths = Crossing.paths(RunStore(project: p, base: runs))
        let suites = try XCTUnwrap(try TrialSuites.load(p))
        let scen = ScenarioCodec.load(p).scenarios
        let mustPass = Set(suites.mustPassSets.flatMap { suites.members($0.id, scenarios: scen, folders: TrialSuites.storyFolders(p)) })
        let throughIntake = mustPass.filter { paths.paths[$0]?.blocks.contains("intake.intent_scoring") ?? true }
        XCTAssertEqual(Set(t.crossing.keys), throughIntake)
        XCTAssertEqual(t.crossing.count, mustPass.count, "every must-pass Acme story passes the recogniser")

        // The overlay diff is the scratch copy's diff.
        let copy = tmp + "/scratch"
        try TrialHold.copyProject(root, to: copy)
        try gate.write(to: URL(fileURLWithPath: copy + "/" + Self.lookup))
        let scratch = try SystemProject.load(copy)
        let onCopy = ProjectDiff(before: ImpactSnapshot(project: p, touched: [Self.lookup]), after: ImpactSnapshot(project: scratch, touched: [Self.lookup]))
        XCTAssertEqual(TrialHold.blockDiff([Self.lookup: gate], project: p).diff.parts.map(\.id), onCopy.parts.map(\.id))
        // Bytes that do not parse count whole.
        XCTAssertEqual(TrialHold.blockDiff([Self.lookup: Data("{ not json".utf8)], project: p).diff.reaching.first?.kind, .recipe)
    }

    func testTheHoldEvaluatesOnlyTheBlockLevelSelection() throws {
        let gate = try bytes(Self.lookup, "\"after\": \"72h\"", "\"after\": \"96h\"")
        let v = TrialHold(root: root, base: runs).evaluate([Self.lookup: gate], place: "Factory")
        XCTAssertEqual(v.state, .clear, v.message)
        XCTAssertEqual(Set(v.crossing.keys), Self.lookupStories)
        let run = try store.load(try XCTUnwrap(v.run))
        XCTAssertEqual(Set(run.scenarios.map(\.id)), Self.lookupStories)
    }

    // MARK: LAB-2759 · the sweep beyond controls

    func testTheSweepTakesOneIntentsOwnThreshold() throws {
        let p = try SystemProject.load(root)
        let k = try ImpactSweep.setting("intents.reg_change_assess.threshold", project: p)
        XCTAssertEqual(k.setting, .intentThreshold(intent: "reg_change_assess"))
        XCTAssertEqual(k.current, 0.85, "no dial of its own: the project's floor")
        XCTAssertEqual(try ImpactSweep.setting("intake.intents.reg_change_assess.threshold", project: p).key, "intents.reg_change_assess.threshold")
        XCTAssertThrowsError(try ImpactSweep.setting("intents.no_such_intent.threshold", project: p))
        XCTAssertEqual(try ImpactSweep.setting("intake.threshold", project: p).setting, .control(key: "intent_threshold"))

        // reg_change_assess scores 0.82 on r03's request: its own dial at 0.80 lets it count, and r03 breaks, exactly as
        // the project-wide threshold did (T4's proof), but only through that one intent.
        let s = try ImpactSweep.run(project: p, key: "intents.reg_change_assess.threshold", values: [0.8, 0.85, 0.9], store: nil)
        XCTAssertEqual(s.via, "written into intake/intents.json")
        let at80 = try XCTUnwrap(s.columns.first { $0.value == 0.8 })
        XCTAssertTrue(at80.worse.contains("r03-obligation-lookup"), "\(at80.worse)")
        XCTAssertTrue(try XCTUnwrap(s.columns.first { $0.value == 0.9 }).worse.isEmpty)
        // The Regression set comes from suites.yaml now (not every story).
        let suites = try XCTUnwrap(try TrialSuites.load(p))
        let reg = suites.members("regression", scenarios: ScenarioCodec.load(p).scenarios, folders: TrialSuites.storyFolders(p))
        XCTAssertEqual(at80.total, reg.count)
        XCTAssertEqual(s.set, "Regression set")

        // A hand run with the dial written into the file agrees.
        try edit("intake/intents.json", "\"id\": \"reg_change_assess\",", "\"id\": \"reg_change_assess\", \"threshold\": 0.8,")
        let hp = try SystemProject.load(root)
        let hand = ScenarioRunner(project: hp).run(ScenarioCodec.load(hp).scenarios.filter { reg.contains($0.id) })
        XCTAssertEqual(at80.passed, hand.runs.filter(ImpactPlanner.passing).count)

        // Any numeric file setting sweeps; one the emulator does not read moves no column, and the line says so.
        let f = try ImpactSweep.run(project: p, key: "recipes/obligation-lookup.yaml:budget.minutes", values: [1, 5], store: nil)
        XCTAssertTrue(f.line.contains("No column differs"), f.line)
    }
}

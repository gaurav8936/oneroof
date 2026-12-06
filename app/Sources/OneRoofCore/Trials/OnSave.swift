import Foundation

// LAB-2567 · Trials T3c · The on-save runner (D46 as restated by D76 and D82; design 08_trials § 4 header badge, § 5.5
// triggers, § 13 step 4). On every save in any Build place:
//
//   saved(files) ─ debounce (1 s; a newer save restarts it) ─▶ one background job on a serial utility queue:
//     1. load the project as saved, and stamp it (the stamps the badge compares with: what this run ran on);
//     2. diff it block by block against the project as of the last on-save run (`ProjectDiff(before:after:)`; the first
//        save diffs against the project as it was when the runner started);
//     3. the cross-place checks X1–X12, on the saved files (no run);
//     4. the stories that cross the change (T4's planner: walk the system map from the changed parts, pick each story
//        whose last passing stored path crosses the walk; a story that never passed always runs), drawn from the sets
//        whose trigger is a save (`every_save`, `touched_save`; all-mock), else every story (a set that only holds the
//        badge, like the nightly Faults, is never re-run on save: its last results are carried);
//     5. run them all-mock, at most `suites.yaml` `parallel` at once;
//     6. store the run (`trigger: on_save`), with the other stories' last results carried (`onSave.carried`) and the
//        checks' findings, so the header badge counts the whole project and stays green, amber or red, never grey.
//
//   A newer save cancels the job in progress: it stops before its next scenario starts, stores nothing, and its files
//   join the next job (so nothing a save changed is ever skipped).
//
// Idle cost: nothing. There is no timer and no thread while nothing is pending; a save schedules one work item. The badge's
// own 2 s read is the only idle work (TrialBadgeReader, measured in OnSaveTests).

/// What an on-save run stores beside its scenarios (`StoredRun.onSave`).
public struct OnSaveFacts: Codable, Equatable, Sendable {
    public struct Carried: Codable, Equatable, Sendable {
        public var passed = 0, failed = 0, changed = 0, total = 0
        public init(passed: Int = 0, failed: Int = 0, changed: Int = 0, total: Int = 0) {
            self.passed = passed; self.failed = failed; self.changed = changed; self.total = total
        }
    }
    public struct Checks: Codable, Equatable, Sendable {
        public var errors = 0, warnings = 0
        /// One line per problem (`✗ X3 …`), at most 20.
        public var lines: [String] = []
        public var millis = 0.0
        public init(errors: Int = 0, warnings: Int = 0, lines: [String] = [], millis: Double = 0) {
            self.errors = errors; self.warnings = warnings; self.lines = lines; self.millis = millis
        }
    }
    /// The places that saved (`Factory`, `Intake`, … ; `files changed` when the badge saw an edit made elsewhere).
    public var places: [String]
    public var files: [String]
    /// The changed parts, one line each (`Factory · docket-change-to-action/guard …`).
    public var parts: [String]
    /// Story → why it re-ran.
    public var crossing: [String: String]
    /// How many stories an on-save run draws from (the save-triggered sets, else all).
    public var considered: Int
    public var carried: Carried
    public var checks: Checks
    /// On-save jobs a newer save cancelled since the last stored one.
    public var cancelledBefore: Int
    /// The whole job, debounce excluded.
    public var seconds: Double
    /// Where the "before" side came from.
    public var since: String
}

public struct OnSaveResult: Sendable {
    public enum State: String, Sendable { case stored, cancelled, failed }
    public var state: State
    public var run: Int?
    public var facts: OnSaveFacts?
    /// The stories that ran (in a cancelled job, the ones that finished before it stopped).
    public var ran: [ScenarioID]
    public var message: String
    /// Milliseconds per step (load_stamp, diff, checks, select, run, store).
    public var timings: [String: Double]
    /// The most stories that ran at once (the `suites.yaml` `parallel` cap).
    public var peak = 0
}

public final class OnSaveRunner: @unchecked Sendable {
    public let root: String
    public let base: String
    /// Seconds after the last save before the job starts (D46 / § 13: 1 s).
    public var debounce: TimeInterval
    public var now: () -> Date = Date.init
    /// Called on the runner's queue when a job ends (stored, cancelled or failed). The app hops to the main thread.
    public var onFinish: ((OnSaveResult) -> Void)?
    /// Called on the runner's queue just before the chosen stories start (tests use it to save again mid-run).
    public var onRunning: (([ScenarioID]) -> Void)?

    let lock = NSLock()
    var pendingFiles: Set<String> = []
    var pendingPlaces: [String] = []
    var inFlight: Set<String> = []
    var scheduled: DispatchWorkItem?
    var generation = 0
    var running = false
    var cancelledSinceStore = 0
    /// The project as of the last stored on-save run (or as primed).
    var before: SystemProject?
    var beforeSource = "the project as the runner found it"
    var _results: [OnSaveResult] = []
    let queue: DispatchQueue

    public init(root: String, base: String = RunStore.defaultBase, debounce: TimeInterval = 1.0, prime: Bool = true) {
        self.root = root; self.base = base; self.debounce = debounce
        queue = DispatchQueue(label: "oneroof.trials.on-save.\(UUID().uuidString.prefix(8))", qos: .utility)
        if prime { queue.async { [weak self] in self?.primeNow() } }
    }

    /// Loads the "before" side now (the app primes on a background queue when the runner is made; tests call it).
    public func primeNow() {
        let p = try? SystemProject.load(root)
        lock.lock(); if before == nil { before = p }; lock.unlock()
    }

    /// Every job that ended, oldest first.
    public var results: [OnSaveResult] { lock.lock(); defer { lock.unlock() }; return _results }
    /// Nothing pending, scheduled or running.
    public var isIdle: Bool { lock.lock(); defer { lock.unlock() }; return scheduled == nil && !running && pendingFiles.isEmpty }
    /// Files saved and not yet covered by a stored run.
    public var pending: Set<String> { lock.lock(); defer { lock.unlock() }; return pendingFiles.union(inFlight) }

    /// A save: project-relative paths that were written. Restarts the debounce and cancels a job in progress.
    /// `ifNew`: ignore the call when every file is already pending or running (the badge's poll uses it, so it never
    /// restarts a debounce the place's own save started). Returns whether it scheduled a job.
    @discardableResult
    public func saved(_ files: [String], place: String, ifNew: Bool = false) -> Bool {
        let fs = Set(files.filter { !$0.isEmpty && !$0.hasPrefix(".oneroof/") })
        guard !fs.isEmpty else { return false }
        lock.lock()
        if ifNew && fs.isSubset(of: pendingFiles.union(inFlight)) { lock.unlock(); return false }
        pendingFiles.formUnion(fs)
        if !pendingPlaces.contains(place) { pendingPlaces.append(place) }
        generation += 1
        let gen = generation
        scheduled?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.job(gen) }
        scheduled = item
        lock.unlock()
        queue.asyncAfter(deadline: .now() + debounce, execute: item)
        return true
    }

    /// Waits (polling every 10 ms) until nothing is pending or running; false on timeout.
    @discardableResult
    public func waitUntilIdle(timeout: TimeInterval = 30) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if isIdle { return true }
            Thread.sleep(forTimeInterval: 0.01)
        }
        return isIdle
    }

    func isCancelled(_ gen: Int) -> Bool { lock.lock(); defer { lock.unlock() }; return generation != gen }

    func job(_ gen: Int) {
        lock.lock()
        guard generation == gen else { lock.unlock(); return }   // superseded before it started
        scheduled = nil
        let files = pendingFiles, places = pendingPlaces
        pendingFiles = []; pendingPlaces = []
        inFlight = files; running = true
        let was = before, since = beforeSource, cancelledBefore = cancelledSinceStore
        lock.unlock()

        let r = perform(files: files.sorted(), places: places, before: was, since: since, cancelledBefore: cancelledBefore, gen: gen)

        lock.lock()
        running = false; inFlight = []
        switch r.state {
        case .cancelled:
            // Its files join the next job (one is already scheduled: the save that cancelled it).
            pendingFiles.formUnion(files)
            for p in places where !pendingPlaces.contains(p) { pendingPlaces.append(p) }
            cancelledSinceStore += 1
        case .stored:
            cancelledSinceStore = 0
        case .failed:
            break
        }
        _results.append(r)
        if _results.count > 50 { _results.removeFirst(_results.count - 50) }
        lock.unlock()
        onFinish?(r)
    }

    func perform(files: [String], places: [String], before was: SystemProject?, since: String, cancelledBefore: Int, gen: Int) -> OnSaveResult {
        let t0 = Date()
        var timings: [String: Double] = [:]
        var t = Date()
        func lap(_ k: String) { timings[k] = ((Date().timeIntervalSince(t) * 1000) * 10).rounded() / 10; t = Date() }
        func cancelled(_ ran: [ScenarioID] = []) -> OnSaveResult {
            OnSaveResult(state: .cancelled, run: nil, facts: nil, ran: ran, message: "cancelled by a newer save", timings: timings)
        }

        // 1. The project as saved, and its stamps (what this run ran on).
        guard let after = try? SystemProject.load(root) else {
            return OnSaveResult(state: .failed, run: nil, facts: nil, ran: [], message: "the project does not load after the save: nothing ran", timings: timings)
        }
        let stamps = RunStore.stamps(after)
        lap("load_stamp")
        if isCancelled(gen) { return cancelled() }

        // 2. The change, block by block.
        var diff: ProjectDiff
        if let b = was {
            diff = ProjectDiff(before: ImpactSnapshot(project: b, touched: Set(files)), after: ImpactSnapshot(project: after, touched: Set(files)))
            // A file the loader does not read as data (a prompt's Markdown, say): the whole file counts.
            let unread = files.filter { b.files[$0] == nil && after.files[$0] == nil }
            if !unread.isEmpty {
                let w = ProjectDiff.wholeFiles(unread, project: after)
                diff = ProjectDiff(files: Array(Set(diff.files + w.files)).sorted(), parts: diff.parts + w.parts)
            }
        } else {
            diff = ProjectDiff.wholeFiles(files, project: after)
        }
        lap("diff")

        // 3. X1–X12 on the saved files.
        let report = CrossPlaceChecks.run(project: root)
        let checks = OnSaveFacts.Checks(errors: report.errors, warnings: report.warnings, lines: report.problems.prefix(20).map(CrossPlaceChecks.line),
                                        millis: (report.millis * 10).rounded() / 10)
        lap("checks")
        if isCancelled(gen) { return cancelled() }

        // 4. The crossing stories, from the save-triggered sets.
        let loaded = ScenarioCodec.load(after)
        let suites = (try? TrialSuites.load(after)) ?? nil
        var considered = loaded.scenarios
        // What the badge counts: the save-triggered sets plus every set that holds the badge (Faults, nightly: never
        // re-run on save, but its last results are carried, so a filed finding keeps the badge red).
        var badgeOnly: [Scenario] = []
        if let s = suites, !s.onSaveSets.isEmpty {
            let folders = TrialSuites.storyFolders(after)
            let ids = Set(s.onSaveSets.flatMap { s.members($0.id, scenarios: loaded.scenarios, folders: folders) })
            considered = loaded.scenarios.filter { ids.contains($0.id) }
            let shown = Set(s.sets.filter { $0.holds.contains(.badge) }.flatMap { s.members($0.id, scenarios: loaded.scenarios, folders: folders) })
            badgeOnly = loaded.scenarios.filter { shown.contains($0.id) && !ids.contains($0.id) }
        }
        let store = RunStore(project: after, base: base)
        let paths = Crossing.paths(store)
        let crossing = Crossing.select(diff, project: was ?? after, after: after, scenarios: considered, paths: paths)
        let chosen = considered.filter { crossing[$0.id] != nil }
        lap("select")
        if isCancelled(gen) { return cancelled() }

        // 5. All-mock, capped, stopping between stories when a newer save comes.
        onRunning?(chosen.map(\.id))
        var runner = ScenarioRunner(project: after, mode: .mock)
        runner.limit = suites?.concurrency(suites?.onSaveSets.first)
        var suite = runner.run(chosen, cancelled: { [weak self] in self?.isCancelled(gen) ?? true })
        lap("run")
        if suite.cancelled || isCancelled(gen) { return cancelled(suite.runs.map(\.scenario)) }
        Baselines.compare(&suite, project: after)
        suite.problems = loaded.problems

        // 6. Store, with the other stories' last results and the checks.
        var carried = OnSaveFacts.Carried()
        for s in considered.filter({ crossing[$0.id] == nil }) + badgeOnly {
            guard let last = paths.lastResult[s.id] else { continue }
            carried.total += 1
            if last == "pass" { carried.passed += 1 } else if last == "changed" { carried.changed += 1 }
            else if last == "fail" || last.hasPrefix("unsteady") { carried.failed += 1 }
        }
        let facts = OnSaveFacts(places: places, files: files, parts: Crossing.why(diff), crossing: crossing, considered: considered.count,
                                carried: carried, checks: checks, cancelledBefore: cancelledBefore,
                                seconds: (Date().timeIntervalSince(t0) * 1000).rounded() / 1000, since: since)
        let stored: StoredRun
        do {
            stored = try store.store(suite, project: after, scenarios: loaded.scenarios, trigger: "on_save", set: "on save · " + places.joined(separator: ", "),
                                     at: now(), stamps: stamps, onSave: facts)
        } catch {
            return OnSaveResult(state: .failed, run: nil, facts: facts, ran: suite.runs.map(\.scenario),
                                message: "not stored: \((error as? LocalizedError)?.errorDescription ?? "\(error)")", timings: timings)
        }
        lap("store")
        lock.lock(); before = after; beforeSource = "on-save run #\(stored.number)"; lock.unlock()
        let msg = "on save: \(chosen.count) of \(considered.count) crossing stor\(chosen.count == 1 ? "y" : "ies") re-ran (\(suite.passed) passed, "
            + "\(stored.failed) failed, \(stored.changed) changed), \(carried.total) carried; X1–X12 \(checks.errors) error(s) · run #\(stored.number)"
        return OnSaveResult(state: .stored, run: stored.number, facts: facts, ran: suite.runs.map(\.scenario), message: msg, timings: timings, peak: suite.peak)
    }
}

/// The app's runners, one per open project, so any place's Save as live can tell the right one (`SaveAsLiveModel`
/// calls `saved`). A project with no runner registered (tests, the CLI) is a no-op.
public final class OnSaveRunners: @unchecked Sendable {
    public static let shared = OnSaveRunners()
    let lock = NSLock()
    var runners: [String: OnSaveRunner] = [:]

    public init() {}

    static func key(_ root: String) -> String { (root as NSString).standardizingPath }

    public func register(_ r: OnSaveRunner) { lock.lock(); runners[Self.key(r.root)] = r; lock.unlock() }
    public func remove(_ root: String) { lock.lock(); runners[Self.key(root)] = nil; lock.unlock() }
    public func runner(_ root: String) -> OnSaveRunner? { lock.lock(); defer { lock.unlock() }; return runners[Self.key(root)] }

    /// A place saved these files live.
    @discardableResult
    public func saved(root: String, files: [String], place: String) -> Bool {
        runner(root)?.saved(files, place: place) ?? false
    }
}

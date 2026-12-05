import Foundation

// LAB-2701 · Trials T0l · Stored runs (design 08_trials § 3 "Run", § 16; plan T0 "Stored runs"). Every trial run is
// written to `<app support>/trial-runs/<project>/<n>.json`: the run number, what triggered it, the project's commit and
// unsaved-diff hash, the recordings hash, the seed, and every scenario's result with its full evidence (intake answer,
// case, trace, the people's answers), so the Runs page and Failure replayed read a run back without running anything.
// Runs never go into the project or git: they live in the app's support folder, keyed by project.
//
// Folder: `~/Library/Application Support/One Roof/trial-runs` (`ONEROOF_TRIAL_RUNS_DIR` overrides, as `ONEROOF_EVALS_DIR`
// does for Evals). Inside a test process the default is a temporary folder, so a test never writes into a person's runs.
// Project key: `<system id>-<8 hex of the project's absolute path>`, so "Acme 2015" and "Acme 2015 · my copy" keep
// separate histories while sharing a readable prefix.

/// The fingerprints that say exactly what a run ran on.
public struct RunStamps: Codable, Equatable, Sendable {
    /// `git rev-parse --short HEAD` of the project's checkout; nil when the project is not in a git checkout.
    public var commit: String?
    /// sha256 of `git diff HEAD` plus the untracked files under the project, "clean" when there is nothing unsaved;
    /// nil when the project is not in a git checkout.
    public var unsavedDiffHash: String?
    /// Files under the project with unsaved (uncommitted or untracked) changes, relative to the project root.
    public var unsaved: [String]
    /// sha256 over every file of the project (path and content), so two runs on the same files have the same hash
    /// with or without git.
    public var projectHash: String
    /// sha256 over `data/recordings/` (path and content).
    public var recordingsHash: String
    /// All-mock runs have no randomness (replayed recordings, a scripted cast), so the seed is 0. It is stored for real
    /// mode (T7), whose sampling will need one.
    public var seed: Int
    /// Each project file's sha256 (relative path → hex), so the next run can say which files changed in between.
    public var files: [String: String]

    enum CodingKeys: String, CodingKey {
        case commit, unsavedDiffHash = "unsaved_diff_hash", unsaved, projectHash = "project_hash", recordingsHash = "recordings_hash", seed, files
    }
}

/// One scenario's evidence, as the target answered it (`ScenarioEvidence`, Codable).
public struct StoredEvidence: Codable, Equatable, Sendable {
    public var intake: JSONValue
    public var caseValue: JSONValue
    public var trace: [JSONValue]
    public var runError: String?
    public var afterPeople: JSONValue?
    public var answers: [JSONValue]
    /// Trials T0i: the stand-ins' write log (`StandInWrite.json` each); nil = a target with no stand-ins.
    public var writes: [JSONValue]?
    /// Trials T0m: each follow-up's intake answer (nil for a one-request story, so older runs read the same).
    public var followUps: [JSONValue]?

    enum CodingKeys: String, CodingKey { case intake, caseValue = "case", trace, runError = "run_error", afterPeople = "after_people", answers, writes, followUps = "follow_ups" }

    /// The case after the people repeats the run's steps; they are stored once (`after_people.steps` is left out when
    /// it equals `case.steps`, and put back on reading), which halves a run's file. Steps the people's answers added
    /// after them (Trials T0i: a post-gate write) are kept as `after_people.steps_added`.
    public init(_ e: ScenarioEvidence) {
        intake = e.intake; caseValue = e.caseValue; trace = e.trace; runError = e.runError; answers = e.answers
        writes = e.writes?.map(\.json)
        followUps = e.followUps.isEmpty ? nil : e.followUps
        let mine = e.caseValue["steps"]?.array
        if var a = e.afterPeople, case .object(var o) = a, let all = o["steps"]?.array, let mine, all.count >= mine.count, Array(all.prefix(mine.count)) == mine {
            o["steps"] = nil
            if all.count > mine.count { o["steps_added"] = .array(Array(all.dropFirst(mine.count))) }
            a = .object(o); afterPeople = a
        } else { afterPeople = e.afterPeople }
    }
    init(intake: JSONValue, caseValue: JSONValue, trace: [JSONValue], runError: String?, afterPeople: JSONValue?, answers: [JSONValue], writes: [JSONValue]? = nil,
         followUps: [JSONValue]? = nil) {
        self.intake = intake; self.caseValue = caseValue; self.trace = trace; self.runError = runError; self.afterPeople = afterPeople; self.answers = answers
        self.writes = writes; self.followUps = followUps
    }
    public var evidence: ScenarioEvidence {
        var after = afterPeople
        if case .object(var o)? = after, o["steps"] == nil, let steps = caseValue["steps"]?.array {
            o["steps"] = .array(steps + (o["steps_added"]?.array ?? [])); o["steps_added"] = nil; after = .object(o)
        }
        var e = ScenarioEvidence(intake: intake, caseValue: caseValue, trace: trace, runError: runError, afterPeople: after, answers: answers)
        e.writes = writes?.compactMap(StandInWrite.init(json:))
        e.followUps = followUps ?? []
        return e
    }
}

/// One scenario's result in a stored run.
public struct StoredScenario: Codable, Equatable, Sendable {
    public var id: ScenarioID
    public var title: String?
    /// The scenario's `code:` (S-01 …), when it has one.
    public var code: String?
    public var tags: [String]
    /// pass · fail · changed · skipped.
    public var result: String
    public var skipReason: String?
    public var seconds: Double
    public var baseline: BaselineStatus
    public var baselineDiff: [String]
    public var expectations: [ScenarioFinding]
    public var rules: [ScenarioFinding]
    public var notCheckable: [String]
    /// The scenario's probes (given / when / then, Trials T0e) and how each did; nil in a run stored before probes.
    public var probes: [ProbeResult]?
    /// Trials T7c: real mode's N runs (result, signature, calls, dollars each); nil in all-mock.
    public var realRuns: [RealRunSummary]?
    public var outcome: NormalisedOutcome?
    public var evidence: StoredEvidence?
    /// The one line the CLI prints (`r10-payment-refused: decision refuse, expected route`).
    public var line: String

    enum CodingKeys: String, CodingKey {
        case id, title, code, tags, result, skipReason = "skip_reason", seconds, baseline, baselineDiff = "baseline_diff", expectations, rules
        case notCheckable = "not_checkable", probes, outcome, evidence, line, realRuns = "real_runs"
    }

    public init(_ r: ScenarioRun, scenario: Scenario?) {
        id = r.scenario
        title = scenario?.title
        code = scenario?.extra["code"]?.string
        tags = scenario?.tags ?? []
        result = r.result.label
        if case .skipped(let why) = r.result { skipReason = why }
        seconds = (r.seconds * 1000).rounded() / 1000
        baseline = r.baseline
        baselineDiff = r.baselineDiff
        expectations = r.expectations
        rules = r.rules
        notCheckable = r.notCheckable
        probes = r.probes
        outcome = r.outcome
        evidence = r.evidence.map(StoredEvidence.init)
        line = r.line
        realRuns = r.realRuns.isEmpty ? nil : r.realRuns
    }

    public var passed: Bool { result == "pass" }
    public var failed: Bool { result == "fail" }
    /// Every expectation and invariant that did not hold.
    public var broken: [ScenarioFinding] { (expectations + rules).filter { !$0.ok } }

    /// The run as `ScenarioRunner` returned it, for code that takes a `ScenarioRun` (Rehearse's step builder).
    public var scenarioRun: ScenarioRun {
        let res: ScenarioResult
        switch result {
        case "pass": res = .pass
        case "fail": res = .fail
        case "changed": res = .changed
        case "unsteady": res = .unsteady(line.components(separatedBy: "unsteady: ").dropFirst().joined(separator: "unsteady: "))
        default: res = .skipped(skipReason ?? "skipped")
        }
        var r = ScenarioRun(scenario: id, mode: .mock, target: .emulator, evidence: evidence?.evidence, outcome: outcome, expectations: expectations,
                            rules: rules, notCheckable: notCheckable, seconds: seconds, result: res)
        r.baseline = baseline
        r.baselineDiff = baselineDiff
        r.probes = probes ?? []
        r.realRuns = realRuns ?? []
        return r
    }
}

/// One stored trial run: `<app support>/trial-runs/<project>/<number>.json`.
public struct StoredRun: Codable, Equatable, Sendable {
    public struct ProjectRef: Codable, Equatable, Sendable {
        public var id: String
        public var name: String
        public var root: String
        /// The folder name under `trial-runs/`.
        public var key: String
    }

    public var format = 1
    public var number: Int
    /// ISO 8601, UTC.
    public var at: String
    /// What started it: `roof trials run`, `app · Run all`, later `save · Intake` (T3), `nightly` (T6).
    public var trigger: String
    /// The trial set: `all`, or `only r01,r03` (named sets arrive with `suites.yaml`, T3).
    public var set: String
    public var project: ProjectRef
    public var stamps: RunStamps
    public var mode: String
    public var target: String
    public var seconds: Double
    public var passed: Int
    public var failed: Int
    public var changed: Int
    public var skipped: Int
    public var total: Int
    /// Scenario files that would not load (file → problem).
    public var problems: [String: String]
    public var scenarios: [StoredScenario]
    /// LAB-2567 · Trials T3c: an on-save run's facts (what was saved, why each story ran, the other stories' last results,
    /// the cross-place checks). Absent from every other run, so their files are unchanged.
    public var onSave: OnSaveFacts? = nil

    public init(number: Int, at: Date, trigger: String, set: String, project: SystemProject, key: String, stamps: RunStamps, suite: SuiteRun, scenarios: [Scenario]) {
        self.number = number
        self.at = RunStore.iso(at)
        self.trigger = trigger
        self.set = set
        self.project = ProjectRef(id: project.id, name: project.name, root: project.root, key: key)
        self.stamps = stamps
        mode = suite.mode.rawValue
        target = suite.target.rawValue
        seconds = (suite.seconds * 1000).rounded() / 1000
        let byId = Dictionary(scenarios.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        self.scenarios = suite.runs.map { StoredScenario($0, scenario: byId[$0.scenario]) }
        passed = suite.passed
        failed = suite.runs.filter { $0.result == .fail || $0.result.isUnsteady }.count + suite.problems.count
        changed = suite.runs.filter { $0.result == .changed }.count
        skipped = suite.runs.filter { if case .skipped = $0.result { return true } else { return false } }.count
        total = suite.total
        problems = suite.problems
    }

    public func scenario(_ id: ScenarioID) -> StoredScenario? { scenarios.first { $0.id == id } }
    public var date: Date? { RunStore.date(at) }
    /// `13/13`.
    public var score: String { "\(passed)/\(total)" }
    public var ok: Bool { passed + skipped == total }
    /// Trace steps that had no recording (the run facts' "recordings missing").
    public var recordingsMissing: Int {
        scenarios.reduce(0) { n, s in
            n + (s.evidence?.trace ?? []).filter { ["no recording", "missing"].contains($0["mode"]?.string ?? "") }.count
        }
    }

    public var json: Data {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? e.encode(self)) ?? Data("{}".utf8)
    }
    /// Reads a stored run. The evidence (most of the file) is read with JSONSerialization and turned into `JSONValue`
    /// directly; Codable decoding of `JSONValue` is about 40× slower (138 ms against 3 ms for Acme's 13 scenarios in a
    /// debug build), and the Overview must open in ≤ 300 ms.
    /// Trials T3g (LAB-2716): `evidence: false` reads a run without its evidence (results, outcomes, findings and stamps
    /// only), for a run that is only compared against: the place's previous run. About half the time on Acme's 32.
    public static func decode(_ d: Data, evidence withEvidence: Bool = true) throws -> StoredRun {
        guard var o = try JSONSerialization.jsonObject(with: d) as? [String: Any], var list = o["scenarios"] as? [[String: Any]] else {
            return try JSONDecoder().decode(StoredRun.self, from: d)
        }
        var evidence: [StoredEvidence?] = []
        for i in list.indices {
            evidence.append(!withEvidence ? nil : (list[i]["evidence"] as? [String: Any]).map { e in
                StoredEvidence(intake: JSONValue(any: e["intake"]), caseValue: JSONValue(any: e["case"]),
                               trace: (e["trace"] as? [Any] ?? []).map { JSONValue(any: $0) }, runError: e["run_error"] as? String,
                               afterPeople: e["after_people"].flatMap { $0 is NSNull ? nil : JSONValue(any: $0) },
                               answers: (e["answers"] as? [Any] ?? []).map { JSONValue(any: $0) },
                               writes: (e["writes"] as? [Any]).map { $0.map { JSONValue(any: $0) } },
                               followUps: (e["follow_ups"] as? [Any]).map { $0.map { JSONValue(any: $0) } })
            })
            list[i]["evidence"] = nil
        }
        o["scenarios"] = list
        var run = try JSONDecoder().decode(StoredRun.self, from: JSONSerialization.data(withJSONObject: o))
        for i in run.scenarios.indices where i < evidence.count { run.scenarios[i].evidence = evidence[i] }
        return run
    }
}

/// The light row the run list shows, read without the evidence.
public struct StoredRunSummary: Equatable, Sendable {
    public var number: Int
    public var at: String
    public var trigger: String
    public var set: String
    public var passed: Int
    public var failed: Int
    public var changed: Int
    public var skipped: Int
    public var total: Int
    public var commit: String?
    public var unsaved: Int
    public var seconds: Double
    public var date: Date? { RunStore.date(at) }
    public var score: String { "\(passed)/\(total)" }
    public var ok: Bool { passed + skipped == total }
}

public struct RunStoreError: Error, LocalizedError, Equatable {
    public var message: String
    public init(_ m: String) { message = m }
    public var errorDescription: String? { message }
}

/// The folder of stored runs for one project.
public struct RunStore: Sendable {
    /// `trial-runs/` (all projects).
    public let base: String
    /// `<system id>-<8 hex>`.
    public let key: String
    public var folder: String { (base as NSString).appendingPathComponent(key) }

    public init(base: String = RunStore.defaultBase, key: String) { self.base = base; self.key = key }
    public init(project: SystemProject, base: String = RunStore.defaultBase) { self.init(base: base, key: Self.key(for: project)) }

    /// `~/Library/Application Support/One Roof/trial-runs`; `ONEROOF_TRIAL_RUNS_DIR` overrides; a temporary folder inside
    /// a test process.
    public static var defaultBase: String {
        if let e = ProcessInfo.processInfo.environment["ONEROOF_TRIAL_RUNS_DIR"], !e.isEmpty { return (e as NSString).expandingTildeInPath }
        if NSClassFromString("XCTestCase") != nil {
            return (NSTemporaryDirectory() as NSString).appendingPathComponent("oneroof-trial-runs-tests-\(ProcessInfo.processInfo.processIdentifier)")
        }
        return NSHomeDirectory() + "/Library/Application Support/One Roof/trial-runs"
    }

    public static func key(for p: SystemProject) -> String {
        let safe = p.id.lowercased().map { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" ? $0 : "-" }
        let root = (p.root as NSString).standardizingPath
        return String(safe) + "-" + String(sha256Hex(Data(root.utf8)).prefix(8))
    }

    // MARK: Reading

    /// Run numbers on disk, oldest first.
    public func numbers() -> [Int] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
        return names.compactMap { n -> Int? in n.hasSuffix(".json") ? Int(n.dropLast(5)) : nil }.sorted()
    }

    public func path(_ n: Int) -> String { (folder as NSString).appendingPathComponent("\(n).json") }

    public func load(_ n: Int, evidence: Bool = true) throws -> StoredRun {
        guard let d = FileManager.default.contents(atPath: path(n)) else { throw RunStoreError("no run #\(n) for this project (\(folder))") }
        do { return try StoredRun.decode(d, evidence: evidence) } catch { throw RunStoreError("run #\(n) does not read: \(error.localizedDescription)") }
    }

    public func latest() -> StoredRun? { firstReadable(numbers().reversed()) }

    /// The run before `n` that reads.
    public func previous(_ n: Int, evidence: Bool = true) -> StoredRun? { firstReadable(numbers().filter { $0 < n }.reversed(), evidence: evidence) }

    /// The first of `numbers` that reads. A plain loop: `lazy.compactMap { … }.first` decodes the winning run twice
    /// (the lazy filter's startIndex runs the closure, and the subscript runs it again), about 40 ms on Acme's 16.
    func firstReadable<S: Sequence>(_ numbers: S, evidence: Bool = true) -> StoredRun? where S.Element == Int {
        for n in numbers { if let r = try? load(n, evidence: evidence) { return r } }
        return nil
    }

    /// Newest first, read without decoding the evidence (a cheap pass over the top-level keys).
    public func list(limit: Int? = nil) -> [StoredRunSummary] {
        var nums = Array(numbers().reversed())
        if let limit { nums = Array(nums.prefix(limit)) }
        return nums.compactMap { n in
            guard let d = FileManager.default.contents(atPath: path(n)),
                  let o = Self.summaryObject(d) ?? (try? JSONSerialization.jsonObject(with: d) as? [String: Any]) else { return nil }
            let st = o["stamps"] as? [String: Any]
            return StoredRunSummary(number: o["number"] as? Int ?? n, at: o["at"] as? String ?? "", trigger: o["trigger"] as? String ?? "",
                                    set: o["set"] as? String ?? "all", passed: o["passed"] as? Int ?? 0, failed: o["failed"] as? Int ?? 0,
                                    changed: o["changed"] as? Int ?? 0, skipped: o["skipped"] as? Int ?? 0, total: o["total"] as? Int ?? 0,
                                    commit: st?["commit"] as? String, unsaved: (st?["unsaved"] as? [Any])?.count ?? 0,
                                    seconds: o["seconds"] as? Double ?? 0)
        }
    }

    /// Trials T3g (LAB-2716): a stored run's top level without parsing its scenarios. `StoredRun.json` is pretty-printed
    /// with sorted keys, so the scenarios are one array at two spaces' indent; the first line at that indent that closes an
    /// array ends it. The bytes around it parse as the run with `"scenarios": []`. Any other shape returns nil and the
    /// caller parses the whole file, as before. About 4 ms instead of 16 ms per run on Acme's 32, most of it reading the file.
    static func summaryObject(_ d: Data) -> [String: Any]? {
        let open = Array("\n  \"scenarios\" : [".utf8), close = Array("\n  ]".utf8)
        // memmem: Data.range(of:) costs about 7 ms on a 3.5 MB run.
        func find(_ needle: [UInt8], from start: Int) -> Int? {
            d.withUnsafeBytes { raw -> Int? in
                guard let base = raw.baseAddress, start < raw.count else { return nil }
                return needle.withUnsafeBytes { n -> Int? in
                    guard let hit = memmem(base + start, raw.count - start, n.baseAddress, n.count) else { return nil }
                    return base.distance(to: UnsafeRawPointer(hit))
                }
            }
        }
        guard let a = find(open, from: 0).map({ $0 + open.count }), a < d.count, d[d.startIndex + a] == UInt8(ascii: "\n"),
              let c = find(close, from: a) else { return nil }
        var spliced = Data(d.prefix(a))
        spliced.append(d.suffix(from: d.startIndex + c))
        return try? JSONSerialization.jsonObject(with: spliced) as? [String: Any]
    }

    // MARK: Writing

    /// Stores a finished suite as the next run number. Numbers are taken with an exclusive create, so two runs that
    /// finish together never share one.
    @discardableResult
    public func store(_ suite: SuiteRun, project: SystemProject, scenarios: [Scenario], trigger: String, set: String = "all", at: Date = Date(),
                      stamps given: RunStamps? = nil, onSave: OnSaveFacts? = nil) throws -> StoredRun {
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        // Trials T3e: a Save-as-live check runs on the change before it is saved, and passes the stamps of that state.
        let stamps = given ?? Self.stamps(project)
        var n = (numbers().last ?? 0) + 1
        for _ in 0..<50 {
            var run = StoredRun(number: n, at: at, trigger: trigger, set: set, project: project, key: key, stamps: stamps, suite: suite, scenarios: scenarios)
            run.onSave = onSave
            do {
                try run.json.write(to: URL(fileURLWithPath: path(n)), options: .withoutOverwriting)
                prune(project: project)   // LAB-2739: keep the newest N plus the runs baselines came from (RunStorePrune.swift)
                return run
            } catch let e as NSError where e.domain == NSCocoaErrorDomain && e.code == NSFileWriteFileExistsError {
                n += 1
            }
        }
        throw RunStoreError("could not take a run number in \(folder)")
    }

    // MARK: Stamps

    static let skippedNames: Set<String> = [".git", ".DS_Store", ".worktrees", ".build"]

    /// Every regular file under the project, relative path → sha256 (dot folders kept: `trials/.baseline` matters).
    public static func fileHashes(_ root: String) -> [String: String] {
        var out: [String: String] = [:]
        let base = URL(fileURLWithPath: root).standardizedFileURL
        guard let en = FileManager.default.enumerator(at: base, includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey], options: []) else { return out }
        let prefix = base.path.hasSuffix("/") ? base.path : base.path + "/"
        for case let u as URL in en {
            let name = u.lastPathComponent
            if skippedNames.contains(name) { en.skipDescendants(); continue }
            guard (try? u.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true, let d = try? Data(contentsOf: u) else { continue }
            let p = u.standardizedFileURL.path
            out[p.hasPrefix(prefix) ? String(p.dropFirst(prefix.count)) : p] = sha256Hex(d)
        }
        return out
    }

    /// One hash over a set of file hashes (path and content), in path order.
    public static func combined(_ files: [String: String]) -> String {
        sha256Hex(Data(files.keys.sorted().map { "\($0)\u{0}\(files[$0]!)\n" }.joined().utf8))
    }

    public static func stamps(_ p: SystemProject) -> RunStamps {
        let files = fileHashes(p.root)
        let recordings = files.filter { $0.key.hasPrefix("data/recordings/") }
        var commit: String?, diffHash: String?, unsaved: [String] = []
        if let top = git(["rev-parse", "--show-toplevel"], in: p.root)?.trimmingCharacters(in: .whitespacesAndNewlines), !top.isEmpty {
            commit = git(["rev-parse", "--short", "HEAD"], in: p.root)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let status = git(["status", "--porcelain", "--untracked-files=all", "--", "."], in: p.root) ?? ""
            let topURL = URL(fileURLWithPath: top).resolvingSymlinksInPath().path
            let rootURL = URL(fileURLWithPath: p.root).resolvingSymlinksInPath().path
            let rel = rootURL.hasPrefix(topURL + "/") ? String(rootURL.dropFirst(topURL.count + 1)) + "/" : ""
            unsaved = status.split(separator: "\n").map { line -> String in
                var path = String(line.dropFirst(3))
                if let arrow = path.range(of: " -> ") { path = String(path[arrow.upperBound...]) }
                path = path.trimmingCharacters(in: CharacterSet(charactersIn: "\""))
                return path.hasPrefix(rel) ? String(path.dropFirst(rel.count)) : path
            }.sorted()
            if unsaved.isEmpty { diffHash = "clean" } else {
                let diff = git(["diff", "HEAD", "--", "."], in: p.root) ?? ""
                let untracked = unsaved.filter { files[$0] != nil }.map { "\($0) \(files[$0]!)" }.joined(separator: "\n")
                diffHash = "sha256:" + sha256Hex(Data((diff + "\n" + untracked).utf8))
            }
        }
        return RunStamps(commit: commit, unsavedDiffHash: diffHash, unsaved: unsaved, projectHash: "sha256:" + combined(files),
                         recordingsHash: "sha256:" + combined(recordings), seed: 0, files: files)
    }

    /// `git <args>` in a folder; nil when git fails (no checkout, no git).
    static func git(_ args: [String], in dir: String) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        p.arguments = ["-C", dir] + args
        p.environment = (ProcessInfo.processInfo.environment).merging(["GIT_OPTIONAL_LOCKS": "0"]) { $1 }
        let out = Pipe(), err = Pipe()
        p.standardOutput = out; p.standardError = err
        do { try p.run() } catch { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        _ = err.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return p.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil
    }

    // MARK: Between two runs

    /// The files that differ between two runs' stamps (added, removed or changed), sorted.
    public static func changedFiles(from a: RunStamps, to b: RunStamps) -> [String] {
        Set(a.files.keys).union(b.files.keys).filter { a.files[$0] != b.files[$0] }.sorted()
    }

    static func iso(_ d: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.string(from: d)
    }
    static func date(_ s: String) -> Date? { ISO8601DateFormatter().date(from: s) }

    /// "40 s ago", "6 min ago", "3 h ago", "yesterday", "4 Dec".
    public static func age(_ d: Date?, now: Date = Date()) -> String {
        guard let d else { return "—" }
        let s = max(0, now.timeIntervalSince(d))
        if s < 60 { return "\(Int(s)) s ago" }
        if s < 3600 { return "\(Int(s / 60)) min ago" }
        if s < 86_400 { return "\(Int(s / 3600)) h ago" }
        if s < 2 * 86_400 { return "yesterday" }
        let f = DateFormatter(); f.dateFormat = "d MMM"
        return f.string(from: d)
    }
}

import Foundation

// LAB-2730 · Trials T7e · The last real pass and crossing-change selection (plan T7, D77). `trials/.realpass.json`
// records, for each scenario, its last real pass: when, which stored run, the project's file hashes at that moment
// (kept once per project state), the normalised outcome it passed with (its path), and whether the slots were stand-ins.
// It also keeps each scenario's latest real result, so a scenario that failed or was unsteady is re-run however small
// the change.
//
// The Ship gate runs only the Ship-gate scenarios that need it, chosen with the T4 impact planner:
//   1. the files that changed since the scenario's last real pass (by hash; `trials/.realpass.json` itself and mock
//      baselines are left out: real mode never compares baselines);
//   2. those files as parts (`ProjectDiff.wholeFiles`), walked over the rig (`ImpactPlanner.walk`);
//   3. `ImpactPlanner.select` against the path of the last real pass: a scenario whose path crosses a walked part, whose
//      own file or sample changed, or which reads a file every run reads, is selected. Never passed in real → selected.
// The rest are *carried*: their last real pass still stands. Cross-place checks (X1–X12) and the invariants always run.

public struct RealPassEntry: Equatable, Sendable {
    public var at: String
    public var run: Int?
    public var runs: Int
    /// The project state it passed on (a key into `RealPassFile.projects`).
    public var projectHash: String
    public var outcome: NormalisedOutcome?
    public var standIn: Bool
    public var usd: Double
    public var signature: String?
}

public struct RealPassLatest: Equatable, Sendable {
    public var result: String
    public var at: String
    public var run: Int?
    public var why: String?
}

public struct RealPassFile: Equatable, Sendable {
    public static let file = "trials/.realpass.json"
    /// Files never counted as a change since a real pass.
    public static func ignored(_ rel: String) -> Bool {
        // Records, not parts of the system: promotions and package snapshots (Ship writes them as it goes), Train's registry.
        rel == file || rel.hasPrefix("trials/.baseline/") || rel.hasPrefix("scenarios/.baseline/") || rel.hasPrefix("emulator-state/")
            || rel == "package/promotions.json" || rel.hasPrefix("package/packages/")
            || (rel as NSString).lastPathComponent == ".DS_Store"
    }

    public var passes: [ScenarioID: RealPassEntry] = [:]
    public var latest: [ScenarioID: RealPassLatest] = [:]
    /// Project hash → that state's file hashes.
    public var projects: [String: [String: String]] = [:]

    public init() {}

    public static func path(_ root: String) -> String { (root as NSString).appendingPathComponent(file) }

    public static func load(_ root: String) -> RealPassFile {
        guard let d = FileManager.default.contents(atPath: path(root)), let v = try? JSONValue(data: d) else { return RealPassFile() }
        var f = RealPassFile()
        let dec = JSONDecoder()
        for (id, e) in v["passes"]?.object ?? [:] {
            let oc = e["outcome"].flatMap { try? JSONSerialization.data(withJSONObject: $0.any) }.flatMap { try? dec.decode(NormalisedOutcome.self, from: $0) }
            f.passes[id] = RealPassEntry(at: e["at"]?.string ?? "", run: e["run"]?.double.map { Int($0) }, runs: Int(e["runs"]?.double ?? 3),
                                         projectHash: e["project_hash"]?.string ?? "", outcome: oc, standIn: e["stand_in"]?.bool ?? false,
                                         usd: e["usd"]?.double ?? 0, signature: e["signature"]?.string)
        }
        for (id, e) in v["latest"]?.object ?? [:] {
            f.latest[id] = RealPassLatest(result: e["result"]?.string ?? "?", at: e["at"]?.string ?? "", run: e["run"]?.double.map { Int($0) }, why: e["why"]?.string)
        }
        for (h, files) in v["projects"]?.object ?? [:] { f.projects[h] = files.object.compactMapValues(\.string) }
        return f
    }

    public var json: JSONValue {
        let enc = JSONEncoder()
        var passes: [String: JSONValue] = [:]
        for (id, e) in self.passes {
            var o: [String: JSONValue] = ["at": .string(e.at), "runs": .number(Double(e.runs)), "project_hash": .string(e.projectHash),
                                          "stand_in": .bool(e.standIn), "usd": .number(e.usd)]
            if let r = e.run { o["run"] = .number(Double(r)) }
            if let s = e.signature { o["signature"] = .string(s) }
            if let oc = e.outcome, let d = try? enc.encode(oc), let v = try? JSONValue(data: d) { o["outcome"] = v }
            passes[id] = .object(o)
        }
        var latest: [String: JSONValue] = [:]
        for (id, l) in self.latest {
            var o: [String: JSONValue] = ["result": .string(l.result), "at": .string(l.at)]
            if let r = l.run { o["run"] = .number(Double(r)) }
            if let w = l.why { o["why"] = .string(w) }
            latest[id] = .object(o)
        }
        // Only the project states a pass still points at are kept.
        let used = Set(self.passes.values.map(\.projectHash))
        return .object(["format": 1,
                        "note": "Trials T7: each scenario's last real pass (3 runs, all agreeing) and latest real result. Written by roof trials run --mode real; never edit by hand.",
                        "passes": .object(passes), "latest": .object(latest),
                        "projects": .object(projects.filter { used.contains($0.key) }.mapValues { .object($0.mapValues { .string($0) }) })])
    }

    public func save(_ root: String) throws {
        let d = try JSONSerialization.data(withJSONObject: json.any, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try FileManager.default.createDirectory(atPath: (path(root) as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try (d + Data("\n".utf8)).write(to: URL(fileURLWithPath: Self.path(root)), options: .atomic)
    }
    func path(_ root: String) -> String { Self.path(root) }

    /// The project's file hashes now, without the files a real pass ignores.
    public static func hashes(_ root: String) -> [String: String] {
        RunStore.fileHashes(root).filter { !ignored($0.key) }
    }

    /// Records a real-mode suite: each scenario's latest result, and a new last pass for each that passed.
    public mutating func record(_ suite: SuiteRun, project: SystemProject, run: Int?, standIn: Bool, at: Date = Date()) {
        let files = Self.hashes(project.root)
        let hash = RunStore.combined(files)
        let iso = RunStore.isoString(at)
        for r in suite.runs {
            var why: String?
            switch r.result {
            case .skipped(let w): why = w
            case .unsteady(let w): why = w
            case .fail: why = r.line
            default: break
            }
            latest[r.scenario] = RealPassLatest(result: r.result.label, at: iso, run: run, why: why)
            guard r.result == .pass else { continue }
            projects[hash] = files
            passes[r.scenario] = RealPassEntry(at: iso, run: run, runs: max(1, r.realRuns.count), projectHash: hash, outcome: r.outcome, standIn: standIn,
                                               usd: (r.realRuns.reduce(0) { $0 + $1.usd } * 1_000_000).rounded() / 1_000_000,
                                               signature: r.realRuns.first?.signature)
        }
    }

    // MARK: Crossing-change selection

    public struct Selection: Equatable, Sendable {
        /// Scenario → why it must run in real now.
        public var selected: [ScenarioID: String]
        /// Scenario → why its last real pass still stands.
        public var carried: [ScenarioID: String]
        /// Scenario → the files changed since its last real pass.
        public var changedFiles: [ScenarioID: [String]]
        public func ids(in order: [ScenarioID]) -> [ScenarioID] { order.filter { selected[$0] != nil } }
    }

    /// Which of `scenarios` need a real run now (the T4 planner on the files changed since each one's last real pass).
    public func select(_ scenarios: [Scenario], project: SystemProject) -> Selection {
        let now = Self.hashes(project.root)
        var sel = Selection(selected: [:], carried: [:], changedFiles: [:])
        // Group by the project state each scenario last passed on: one diff, one walk per state.
        var byState: [String: [Scenario]] = [:]
        for s in scenarios {
            guard let p = passes[s.id], projects[p.projectHash] != nil, p.outcome != nil else {
                sel.selected[s.id] = passes[s.id] == nil ? "never passed in real: always selected" : "its last real pass has no recorded path: selected"
                continue
            }
            if let l = latest[s.id], l.result != "pass" {
                sel.selected[s.id] = "its latest real run was \(l.result)" + (l.why.map { ": \($0)" } ?? "")
                continue
            }
            byState[p.projectHash, default: []].append(s)
        }
        for (h, group) in byState {
            let then = projects[h] ?? [:]
            let changed = Set(then.keys).union(now.keys).filter { then[$0] != now[$0] }.sorted()
            if changed.isEmpty {
                for s in group { sel.carried[s.id] = "real pass \(passes[s.id]!.at.prefix(16)) · nothing changed since" }
                continue
            }
            let diff = ProjectDiff.wholeFiles(changed, project: project)
            let walked = ImpactPlanner.walk(diff, before: project, after: project)
            var paths: [ScenarioID: ImpactPath] = [:]
            for s in group { if let o = passes[s.id]?.outcome { paths[s.id] = ImpactPath(o, run: passes[s.id]?.run ?? 0) } }
            let picked = ImpactPlanner.select(diff, walked: walked, scenarios: group,
                                              paths: ImpactPaths(paths: paths, source: "the last real pass", lastResult: [:], baseRun: nil))
            for s in group {
                sel.changedFiles[s.id] = changed
                if let why = picked[s.id] { sel.selected[s.id] = why + " since its last real pass" }
                else { sel.carried[s.id] = "real pass \(passes[s.id]!.at.prefix(16)) · \(changed.count) file(s) changed since, none on its path" }
            }
        }
        return sel
    }
}

extension RunStore {
    static func isoString(_ d: Date) -> String { iso(d) }
}

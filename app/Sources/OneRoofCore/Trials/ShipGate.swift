import Foundation

// LAB-2573 · Trials T7f · The Ship gate (plan T7, D55, D77; LAB-2732 T7h "skipped counts as not passed"). A third gate
// beside F6's exam bar and package check: Promote is held until every scenario of the Ship-gate set has passed in real
// mode, 3 runs each, all agreeing, since the last change on its path, and the cross-place checks are clean.
//
// Each Ship-gate scenario reads as one row:
//   passed    3 real runs agreed and held, on the project as it is now
//   carried   its last real pass stands: nothing it crosses changed since (T4 planner, RealPass.swift)
//   stale     it crosses a change since its last real pass: it must run in real again
//   failed · unsteady · skipped   its latest real run (skipped counts as not passed, with the reason)
//   rehearsed it ran only in all-mock: mocks never open the gate (D55)
//   not run   it never ran in real
// Only passed and carried rows open the gate. A stand-in real run (command slots, the CPU matcher, stand-in slots)
// counts, and every place that shows the gate says it was a stand-in.

/// The Ship-gate set: `trials/suites.yaml`'s set that holds Promote (T3), else every story in `trials/scenarios/`.
public struct ShipGateSet: Equatable, Sendable {
    public var id: String
    public var title: String
    public var runs: Int
    public var members: [ScenarioID]
    /// "trials/suites.yaml set ship-gate", or the default.
    public var source: String

    public static let defaultSource = "no Ship-gate set in trials/suites.yaml: every story in trials/scenarios/ (faults excluded)"

    /// The set a project ships with (T3's `TrialSuites`: the set that holds Promote, else `ship-gate`); nil when the
    /// project has no trials at all.
    public static func load(_ p: SystemProject, scenarios: [Scenario]) -> ShipGateSet? {
        guard !scenarios.isEmpty else { return nil }
        let folders = TrialSuites.storyFolders(p)
        if let suites = (try? TrialSuites.load(p)) ?? nil,
           let set = suites.sets.first(where: { $0.holds.contains(.promote) }) ?? suites.set("ship-gate") {
            return ShipGateSet(id: set.id, title: set.name, runs: set.runs ?? suites.defaults.realRuns,
                               members: suites.members(set.id, scenarios: scenarios, folders: folders),
                               source: "\(TrialSuites.fileName(p) ?? TrialSuites.file) set \(set.id)")
        }
        let ids = scenarios.map(\.id).filter { (folders[$0] ?? "scenarios") == "scenarios" }
        return ShipGateSet(id: "ship-gate", title: "Ship gate", runs: 3, members: ids, source: defaultSource)
    }
}

public struct TrialsGate: Equatable, Sendable {
    public enum Status: String, Sendable, CaseIterable {
        case passed, carried, stale, failed, unsteady, skipped, rehearsed, notRun = "not run"
        public var opens: Bool { self == .passed || self == .carried }
    }
    public struct Row: Equatable, Sendable, Identifiable {
        public var id: ScenarioID
        public var code: String?
        public var title: String?
        public var status: Status
        public var line: String
        public var standIn: Bool
    }

    /// False when the project has no trials (the gate then says so and does not hold).
    public var applicable: Bool
    public var set: ShipGateSet?
    public var rows: [Row]
    /// X1–X12 errors on the files (they always run).
    public var crossPlaceErrors: [String]
    /// The latest real Ship-gate run's dollars, when known.
    public var lastRealUSD: Double?

    public var standIn: Bool { rows.contains { $0.standIn && $0.status.opens } }
    public var ok: Bool { !applicable || (!rows.isEmpty && rows.allSatisfy(\.status.opens) && crossPlaceErrors.isEmpty) }
    public func count(_ s: Status) -> Int { rows.filter { $0.status == s }.count }
    public var opened: Int { rows.filter(\.status.opens).count }

    /// Why Promote is held, one line per reason (empty when it opens).
    public var reasons: [String] {
        guard applicable else { return [] }
        var out: [String] = []
        if rows.isEmpty { out.append("the Ship-gate set has no scenarios") }
        for r in rows where !r.status.opens { out.append("\(r.code.map { "\($0) " } ?? "")\(r.id): \(r.status.rawValue) · \(r.line)") }
        out += crossPlaceErrors.map { "cross-place: \($0)" }
        return out
    }
    public var passes: [String] {
        guard applicable else { return ["no trials in this project: the Ship gate has nothing to hold"] }
        guard ok else { return [] }
        return ["\(rows.count) of \(rows.count) Ship-gate scenarios passed in real mode (\(set?.runs ?? 3)× each, all agreeing)"
                + (count(.carried) > 0 ? ", \(count(.carried)) carried from their last real pass" : "") + (standIn ? " · stand-in slots" : ""),
                "X1–X12 clean"]
    }
    public var headline: String {
        guard applicable else { return "No trials" }
        if ok { return "\(opened) of \(rows.count) passed in real" + (standIn ? " · stand-in" : "") }
        let rehearsed = count(.rehearsed)
        if rehearsed == rows.count && !rows.isEmpty { return "Rehearsed only: mocks never open the gate" }
        return "\(opened) of \(rows.count) passed in real"
    }

    /// The gate for a project as it is now: its Ship-gate set, `trials/.realpass.json`, the T4 planner on what changed,
    /// the latest stored runs (for "rehearsed") and the cross-place checks.
    public static func evaluate(project: SystemProject, store: RunStore? = nil) -> TrialsGate {
        let loaded = ScenarioCodec.load(project)
        guard let set = ShipGateSet.load(project, scenarios: loaded.scenarios) else {
            return TrialsGate(applicable: false, set: nil, rows: [], crossPlaceErrors: [], lastRealUSD: nil)
        }
        let byId = Dictionary(loaded.scenarios.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let members = set.members.compactMap { byId[$0] }
        let file = RealPassFile.load(project.root)
        let selection = file.select(members, project: project)
        let nowHash = RunStore.combined(RealPassFile.hashes(project.root))
        // Mock results: the newest stored all-mock run that has each scenario.
        var rehearsed: [ScenarioID: (run: Int, result: String)] = [:]
        if let store {
            for n in store.numbers().reversed().prefix(12) {
                guard let d = FileManager.default.contents(atPath: store.path(n)),
                      let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], (o["mode"] as? String ?? "mock") == "mock" else { continue }
                for s in o["scenarios"] as? [[String: Any]] ?? [] {
                    if let id = s["id"] as? String, rehearsed[id] == nil { rehearsed[id] = (n, s["result"] as? String ?? "?") }
                }
            }
        }
        var rows: [Row] = []
        for s in members {
            let code = s.extra["code"]?.string
            let pass = file.passes[s.id]
            var row = Row(id: s.id, code: code, title: s.title, status: .notRun, line: "never ran in real", standIn: pass?.standIn ?? false)
            if let why = selection.carried[s.id], let p = pass {
                row.status = p.projectHash == nowHash ? .passed : .carried
                row.line = p.projectHash == nowHash ? "passed \(p.runs)× in real at \(p.at.prefix(16))" + (p.run.map { " (run #\($0))" } ?? "") : why
            } else if let l = file.latest[s.id], l.result != "pass" {
                row.status = l.result == "unsteady" ? .unsteady : l.result == "skipped" ? .skipped : .failed
                row.line = (l.result == "skipped" ? "skipped counts as not passed: " : "") + (l.why ?? l.result)
                row.standIn = false
            } else if pass != nil {
                row.status = .stale
                row.line = selection.selected[s.id] ?? "crosses a change since its last real pass"
                row.standIn = false
            } else if let r = rehearsed[s.id] {
                row.status = .rehearsed
                row.line = "rehearsed in all-mock run #\(r.run) (\(r.result)): mocks never open the gate"
            }
            rows.append(row)
        }
        let x = CrossPlaceChecks.run(project: project.root)
        let errors = x.problems.filter { $0.severity == .error }.map { "\($0.check) \($0.message)" }
        let usd = members.compactMap { file.passes[$0.id]?.usd }.reduce(0, +)
        return TrialsGate(applicable: true, set: set, rows: rows, crossPlaceErrors: errors, lastRealUSD: file.passes.isEmpty ? nil : usd)
    }
}

extension PromotionGate {
    /// The three gates: exams (real mode only), the package checks, and the Ship-gate trials in real mode (T7). A
    /// `trials` gate that does not open holds Promote with one reason per scenario that has not passed.
    public static func decide(exams: [ExamRun], package: [PackageChecks.Finding], emulator: Bool = false, trials: TrialsGate?) -> (ok: Bool, reasons: [String]) {
        var r = decide(exams: exams, package: package, emulator: emulator)
        if let t = trials, !t.ok {
            r.reasons += t.reasons.map { "Trials: \($0)" }
            r.ok = false
        }
        return r
    }
}

extension TrialsGate {
    private static let cacheLock = NSLock()
    nonisolated(unsafe) private static var cache: [String: (at: Date, gate: TrialsGate)] = [:]

    /// The gate for the project at `root`, evaluated at most every `ttl` seconds (views read it on every render).
    public static func cached(root: String, ttl: TimeInterval = 5, now: Date = Date()) -> TrialsGate? {
        cacheLock.lock()
        if let c = cache[root], now.timeIntervalSince(c.at) < ttl { cacheLock.unlock(); return c.gate }
        cacheLock.unlock()
        guard let p = try? SystemProject.load(root) else { return nil }
        let g = evaluate(project: p, store: RunStore(project: p))
        cacheLock.lock(); cache[root] = (now, g); cacheLock.unlock()
        return g
    }
}

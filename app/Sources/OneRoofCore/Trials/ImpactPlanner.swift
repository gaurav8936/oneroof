import Foundation

// LAB-2566 · LAB-2718 · Trials T4a/T4b · The impact planner (design 08_trials § 5.11, § 13, D81): what one change does
// to the whole system, before it is saved.
//
//   1. diff the project (saved and unsaved) into changed parts (`ProjectDiff`, ImpactDiff.swift);
//   2. walk the rig (the system map, every recipe open) from each part: downstream along wires, and upstream inside
//      the recipe for a part whose inputs changed type;
//   3. select the scenarios whose recorded path in their **last passing run** crosses a walked block; a scenario that
//      never passed is always selected (when the change reaches anything at all);
//   4. re-run them all-mock on both sides (the saved project and the changed one), in parallel;
//   5. classify each: better (fail → pass), worse (pass → fail), changed (passes on both, the outcome differs), same.
//
// The planner never writes a file and never stores a run (the sweep does, on purpose). It is plain value code, so the
// CLI, the Impact page, the run-bar panel and T3's Save-as-live hold call the same thing.

public enum ImpactVerdict: String, Codable, Sendable, CaseIterable, Comparable {
    case worse, better, changed, same
    var rank: Int { switch self { case .worse: return 0; case .better: return 1; case .changed: return 2; case .same: return 3 } }
    public static func < (a: Self, b: Self) -> Bool { a.rank < b.rank }
}

/// Where a scenario went, as the planner reads it from a normalised outcome: the map blocks it passed, where it ended.
public struct ImpactPath: Equatable, Sendable {
    /// Map ids (`intake.intent_scoring`, `docket-change-to-action/guard`, `intake.person`).
    public var blocks: Set<String>
    /// Where it ended on the collapsed map: `recipe:<id>`, `intake.person`, `intake.refused`, or `intake.decision`.
    public var destination: String
    public var recipe: String?
    public var useCase: String?
    public var people: Bool
    public var usd: Double
    /// The run it came from (a stored run's number; 0 = a fresh run of the saved project).
    public var run: Int

    static let intakeNames: [String: String] = ["schema": "intake.schema", "input gate": "intake.input_gate", "intent scoring": "intake.intent_scoring",
                                                "refinement": "intake.refinement", "allowed?": "intake.allowed", "decision": "intake.decision"]

    public init(_ o: NormalisedOutcome, run: Int = 0) {
        var b = Set<String>()
        let r = o.recipe
        for s in o.steps {
            if let i = Self.intakeNames[s.block] ?? (s.block.hasPrefix("intake.") ? s.block : nil) { b.insert(i) }
            else if let r { b.insert(SystemMap.id(recipe: r, block: s.block)) }
        }
        for w in o.wires ?? [] {
            guard let r else { break }
            if let gt = w.range(of: ">") {
                b.insert(SystemMap.id(recipe: r, block: String(w[..<gt.lowerBound])))
                b.insert(SystemMap.id(recipe: r, block: String(w[gt.upperBound...])))
            } else if let dot = w.range(of: ".on_") {
                b.insert(SystemMap.id(recipe: r, block: String(w[..<dot.lowerBound])))
            }
        }
        if o.end == "refusal" || o.decision == "refuse" { b.insert(SystemMap.refused) }
        if r == nil && (o.end == "person" || o.decision == "person") { b.insert(SystemMap.person) }
        blocks = b
        recipe = r
        useCase = o.useCase
        people = o.end == "person" || o.review != nil || o.afterPeople != nil
        usd = o.usd
        self.run = run
        destination = r.map(SystemMap.collapsedId) ?? (o.decision == "refuse" || o.end == "refusal" ? SystemMap.refused
                                                       : (o.decision == "person" || o.end == "person") ? SystemMap.person : "intake.decision")
    }
}

/// What the scenarios looked like before the change: each one's last passing path, and which ever passed.
public struct ImpactPaths: Sendable {
    public var paths: [ScenarioID: ImpactPath]
    /// Where they came from: "stored run #12 and before", "a fresh run of the saved project".
    public var source: String
    /// The last result each scenario had (pass / changed / fail / skipped), for the net effect of those not re-run.
    public var lastResult: [ScenarioID: String]
    /// The fresh run of the saved project, when that is where the paths came from (reused as "before").
    public var baseRun: SuiteRun?

    /// The newest passing path per scenario in the stored runs (at most `limit` runs read, newest first). Only the
    /// outcome is decoded, never the evidence, so this stays cheap (about 5 ms a run for Acme).
    public static func stored(_ store: RunStore, limit: Int = 40) -> ImpactPaths? {
        let numbers = store.numbers()
        guard !numbers.isEmpty else { return nil }
        var paths: [ScenarioID: ImpactPath] = [:], last: [ScenarioID: String] = [:]
        let dec = JSONDecoder()
        var read: [Int] = []
        for n in numbers.reversed().prefix(limit) {
            guard let d = FileManager.default.contents(atPath: store.path(n)),
                  let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                  let list = o["scenarios"] as? [[String: Any]] else { continue }
            read.append(n)
            for s in list {
                guard let id = s["id"] as? String, let result = s["result"] as? String else { continue }
                if last[id] == nil { last[id] = result }
                guard paths[id] == nil, result == "pass" || result == "changed", let oc = s["outcome"],
                      let od = try? JSONSerialization.data(withJSONObject: oc), let outcome = try? dec.decode(NormalisedOutcome.self, from: od) else { continue }
                paths[id] = ImpactPath(outcome, run: n)
            }
        }
        guard let newest = read.first else { return nil }
        return ImpactPaths(paths: paths, source: "stored run #\(newest)" + (read.count > 1 ? " and the \(read.count - 1) before it" : ""), lastResult: last, baseRun: nil)
    }

    /// Paths from a fresh all-mock run of the saved project (no stored run yet).
    public static func fresh(_ run: SuiteRun) -> ImpactPaths {
        var paths: [ScenarioID: ImpactPath] = [:], last: [ScenarioID: String] = [:]
        for r in run.runs {
            last[r.scenario] = ImpactPlanner.passing(r) ? "pass" : r.result.label
            if ImpactPlanner.passing(r), let o = r.outcome { paths[r.scenario] = ImpactPath(o) }
        }
        return ImpactPaths(paths: paths, source: "a fresh run of the saved project (no stored run yet)", lastResult: last, baseRun: run)
    }
}

/// One scenario before and after the change.
public struct ImpactRow: Equatable, Sendable, Identifiable {
    public struct Side: Equatable, Sendable {
        public var result: String
        public var passed: Bool
        /// "docket-change-to-action → review", "with a person (compliance)", "refused".
        public var summary: String
        public var usd: Double
        public var modelCalls: Int
        public var destination: String
        public var outcome: NormalisedOutcome?
        /// The first broken expectation or invariant, when it failed.
        public var broken: String?
    }
    public var id: ScenarioID
    public var code: String?
    public var title: String?
    public var why: String
    public var before: Side
    public var after: Side
    public var verdict: ImpactVerdict
    /// The outcome diff, before → after, first divergence first (`Baselines.diff`).
    public var diff: [String]
    /// "S-03 · r03-obligation-lookup".
    public var name: String { code.map { "\($0) · \(id)" } ?? id }
}

/// The whole set, before and after: the honest reading of whether the change helped.
public struct ImpactNet: Equatable, Sendable {
    public var scenarios: Int
    public var rightBefore: Int
    public var rightAfter: Int
    public var peopleBefore: Int
    public var peopleAfter: Int
    public var usdBefore: Double
    public var usdAfter: Double
    public var better: Int
    public var worse: Int
    public var changed: Int
    public var same: Int
    /// false when the difference is inside the noise at this sample size (Wilson 95% intervals overlap) or the score
    /// is the same while scenarios moved.
    public var canTell: Bool
    /// The sentence: "Can't tell: …", "The same score hides a different system: …", "No scenario changed …".
    public var reading: String

    public var moved: Int { better + worse + changed }
    public var summary: String {
        moved == 0 ? "no scenario changes" : "\(moved) scenario\(moved == 1 ? "" : "s") change: \(better) better, \(worse) worse" + (changed > 0 ? ", \(changed) changed" : "")
    }
    public static func pct(_ k: Int, _ n: Int) -> String { n == 0 ? "–" : "\(Int((Double(k) / Double(n) * 100).rounded()))%" }
}

/// The travel graph: from the change through the blocks it moves to the scenarios it changed, with ± case badges.
public struct ImpactTravel: Equatable, Sendable {
    public struct Node: Equatable, Sendable, Identifiable {
        public enum Kind: String, Sendable { case change, block, destination, scenario, rest }
        public var id: String
        public var kind: Kind
        public var column: Int
        public var label: String
        public var sub: String
        /// ± cases through this destination (after − before), nil = no badge.
        public var badge: Int?
        public var verdict: ImpactVerdict?
    }
    public struct Edge: Equatable, Sendable, Identifiable {
        public var from: String
        public var to: String
        public var dashed: Bool
        public var verdict: ImpactVerdict?
        public var id: String { "\(from)>\(to)" }
    }
    public var nodes: [Node]
    public var edges: [Edge]
    public func column(_ c: Int) -> [Node] { nodes.filter { $0.column == c } }
}

/// What the planner works out for one change.
public struct ImpactPreview: Sendable {
    public var diff: ProjectDiff
    /// Every map id the walk reached (downstream and upstream).
    public var walked: Set<String>
    /// How far it reaches, for the card: recipes, gates (people), stand-ins (write blocks), intake steps.
    public var reach: Reach
    /// Scenario → why it was selected.
    public var selected: [ScenarioID: String]
    public var rows: [ImpactRow]
    public var total: Int
    public var net: ImpactNet
    public var travel: ImpactTravel
    public var pathsSource: String
    /// Seconds: the whole preview, and its parts.
    public var seconds: Double
    public var timings: [String: Double]
    public var notes: [String]

    public struct Reach: Equatable, Sendable {
        public var intakeSteps: Int
        public var recipes: [String]
        public var gates: Int
        public var standIns: Int
        public var blocks: Int
        public var everything: Bool
        /// "3 recipes · 2 gates · 1 stand-in", "every scenario".
        public var line: String {
            if everything { return "every block (a file every run reads)" }
            var parts: [String] = []
            if intakeSteps > 0 { parts.append("\(intakeSteps) intake step\(intakeSteps == 1 ? "" : "s")") }
            if !recipes.isEmpty { parts.append("\(recipes.count) recipe\(recipes.count == 1 ? "" : "s")") }
            if gates > 0 { parts.append("\(gates) gate\(gates == 1 ? "" : "s")") }
            if standIns > 0 { parts.append("\(standIns) stand-in\(standIns == 1 ? "" : "s")") }
            return parts.isEmpty ? "nothing a trial run reads" : parts.joined(separator: " · ")
        }
    }

    public func row(_ id: ScenarioID) -> ImpactRow? { rows.first { $0.id == id } }
    public func count(_ v: ImpactVerdict) -> Int { rows.filter { $0.verdict == v }.count }
    /// "3 scenarios change: 1 better, 2 worse" (the run-bar panel's line).
    public var line: String {
        if diff.isEmpty { return "no change pending" }
        if selected.isEmpty { return diff.isQuiet ? "nothing a trial run reads changed" : "no scenario crosses this change" }
        return net.moved == 0 ? "\(rows.count) scenario\(rows.count == 1 ? "" : "s") re-run: none changes" : net.summary
    }
}

public struct ImpactPlanner {
    /// Where the last passing paths come from (nil = always a fresh run of the saved project).
    public var store: RunStore?
    /// Re-run scenarios side by side.
    public var parallel = true
    /// Stored runs read for paths, newest first.
    public var storedRuns = 40

    public init(store: RunStore? = nil, parallel: Bool = true) { self.store = store; self.parallel = parallel }

    /// A scenario's probes and invariants held (pass, or changed against its baseline).
    public static func passing(_ r: ScenarioRun) -> Bool { r.result == .pass || r.result == .changed }

    // MARK: Steps 2–3 · walk and select (no run)

    /// The walk: downstream from every seed along the map's wires (both sides' maps, so a removed block's old
    /// downstream counts), upstream inside the recipe from parts whose inputs changed type.
    public static func walk(_ diff: ProjectDiff, before: SystemProject, after: SystemProject) -> Set<String> {
        var down: [String: Set<String>] = [:], up: [String: Set<String>] = [:]
        for p in [before, after] {
            guard let m = try? SystemMap.load(project: p) else { continue }
            for w in m.graph().wires { down[w.from.block, default: []].insert(w.to.block); up[w.to.block, default: []].insert(w.from.block) }
        }
        var seen = Set<String>()
        var queue = diff.reaching.flatMap(\.seeds)
        while let b = queue.popLast() {
            guard seen.insert(b).inserted else { continue }
            queue += down[b] ?? []
        }
        for start in diff.reaching.flatMap(\.upstream) {
            let recipe = SystemMap.split(start).recipe
            var q = [start]
            while let b = q.popLast() {
                for u in up[b] ?? [] where SystemMap.split(u).recipe == recipe && recipe != nil && seen.insert(u).inserted { q.append(u) }
            }
        }
        return seen
    }

    /// The scenarios the change crosses, each with why (§ 13 step 3).
    public static func select(_ diff: ProjectDiff, walked: Set<String>, scenarios: [Scenario], paths: ImpactPaths) -> [ScenarioID: String] {
        let reaching = diff.reaching
        guard !reaching.isEmpty else { return [:] }
        let seeds = Set(reaching.flatMap(\.seeds))
        let named = Set(reaching.flatMap(\.scenarios)), samples = Set(reaching.flatMap(\.samples)), useCases = Set(reaching.flatMap(\.useCases))
        var out: [ScenarioID: String] = [:]
        for s in scenarios {
            if named.contains(s.id) { out[s.id] = "its own file changed"; continue }
            if case .sample(let sid, _)? = s.request, samples.contains(sid) { out[s.id] = "sends sample \(sid)"; continue }
            // Trials T3g (LAB-2716): a story whose first request is an eval item (`request: {eval: <id>}`) is crossed when
            // that item changes, like a follow-up's.
            if case .inline(let v)? = s.request, let eid = v["eval"]?.string, samples.contains("eval:" + eid) { out[s.id] = "sends eval item \(eid)"; continue }
            // Trials T0m: a follow-up's request counts too (a sample, or an eval item as `eval:<id>`).
            if let why = s.followUps.lazy.compactMap({ f -> String? in
                switch f.request {
                case .sample(let sid, _): return samples.contains(sid) ? "a follow-up sends sample \(sid)" : nil
                case .inline(let v): return v["eval"]?.string.flatMap { samples.contains("eval:" + $0) ? "a follow-up sends eval item \($0)" : nil }
                }
            }).first { out[s.id] = why; continue }
            guard let path = paths.paths[s.id] else { out[s.id] = "never passed: always selected"; continue }
            if diff.everything { out[s.id] = "a file every run reads changed"; continue }
            if let b = path.blocks.sorted().first(where: seeds.contains) { out[s.id] = "passes \(b), which changed"; continue }
            if let b = path.blocks.sorted().first(where: walked.contains) { out[s.id] = "passes \(b), downstream of the change"; continue }
            if let uc = path.useCase, useCases.contains(uc) { out[s.id] = "runs use case \(uc), whose routing changed"; continue }
        }
        return out
    }

    // MARK: The whole preview

    /// What a change does: `before` is the saved side, `after` the changed one. `controls` are per-run overrides for
    /// the after side (the sweep's and "try another value"'s way in). `cancelled` is polled between steps.
    public func preview(before: ImpactSnapshot, after: ImpactSnapshot, controls: [String: JSONValue] = [:], diff given: ProjectDiff? = nil,
                        cancelled: @escaping () -> Bool = { false }) -> ImpactPreview? {
        let t0 = Date()
        var timings: [String: Double] = [:]
        func lap(_ k: String, _ since: Date) { timings[k] = (Date().timeIntervalSince(since) * 1000).rounded() / 1000 }

        var t = Date()
        var diff = given ?? ProjectDiff(before: before, after: after)
        if !controls.isEmpty {
            // A per-run override is a change too: it starts where the control is read.
            let file = Self.controlsFile(after.project)
            let snap = ImpactSnapshot.overlay(after.project, pending: [file: Self.withControls(after.project, controls)])
            let extra = ProjectDiff(before: ImpactSnapshot(project: after.project, touched: [file]), after: snap)
            diff = ProjectDiff(files: Array(Set(diff.files + extra.files)).sorted(), parts: diff.parts + extra.parts.map { var p = $0; p.name += " (this run only)"; return p })
        }
        let walked = Self.walk(diff, before: before.project, after: after.project)
        lap("diff_walk", t)
        if cancelled() { return nil }

        // LAB-2817: each side as a command block reads it (a scratch copy when its files differ from the disk).
        let beforeSide = ImpactSnapshot.onDisk(before), afterSide = ImpactSnapshot.onDisk(after)
        defer { beforeSide.cleanup(); afterSide.cleanup() }

        // Scenarios as the changed side has them (a story edited now is the one that runs).
        let loaded = ScenarioCodec.load(after.project)
        let beforeScenarios = Dictionary(ScenarioCodec.load(before.project).scenarios.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })

        t = Date()
        var paths = store.flatMap { ImpactPaths.stored($0, limit: storedRuns) }
        var notes: [String] = []
        if paths == nil, !diff.reaching.isEmpty {
            let base = ScenarioRunner(project: beforeSide.project, mode: .mock, parallel: parallel).run(loaded.scenarios.compactMap { beforeScenarios[$0.id] ?? $0 })
            paths = ImpactPaths.fresh(base)
        }
        let p = paths ?? ImpactPaths(paths: [:], source: "none needed (nothing a trial run reads changed)", lastResult: [:], baseRun: nil)
        lap("paths", t)
        if cancelled() { return nil }

        let selected = Self.select(diff, walked: walked, scenarios: loaded.scenarios, paths: p)
        let chosen = loaded.scenarios.filter { selected[$0.id] != nil }

        // Step 4: both sides, all-mock. "Before" reuses the fresh run when there was one.
        t = Date()
        var beforeRuns: [ScenarioID: ScenarioRun] = [:]
        if let base = p.baseRun {
            for r in base.runs where selected[r.scenario] != nil { beforeRuns[r.scenario] = r }
        }
        let missing = chosen.filter { beforeRuns[$0.id] == nil }.compactMap { beforeScenarios[$0.id] ?? $0 }
        if !missing.isEmpty {
            for r in ScenarioRunner(project: beforeSide.project, mode: .mock, parallel: parallel).run(missing).runs { beforeRuns[r.scenario] = r }
        }
        lap("before", t)
        if cancelled() { return nil }
        t = Date()
        let afterSet = chosen.map { Self.override($0, controls) }
        var afterRuns: [ScenarioID: ScenarioRun] = [:]
        for r in ScenarioRunner(project: afterSide.project, mode: .mock, parallel: parallel).run(afterSet).runs { afterRuns[r.scenario] = r }
        lap("after", t)
        if cancelled() { return nil }

        // Step 5: classify.
        var rows: [ImpactRow] = []
        for s in chosen {
            let b = beforeRuns[s.id], a = afterRuns[s.id]
            let bs = Self.side(b), as_ = Self.side(a)
            let verdict: ImpactVerdict
            switch (bs.passed, as_.passed) {
            case (false, true): verdict = .better
            case (true, false): verdict = .worse
            case (true, true): verdict = bs.outcome != as_.outcome ? .changed : .same
            case (false, false): verdict = .same
            }
            let d = (bs.outcome.flatMap { bo in as_.outcome.map { Baselines.diff(bo, $0) } }) ?? []
            rows.append(ImpactRow(id: s.id, code: s.extra["code"]?.string, title: s.title, why: selected[s.id] ?? "", before: bs, after: as_, verdict: verdict, diff: d))
        }
        rows.sort { ($0.verdict, $0.code ?? $0.id) < ($1.verdict, $1.code ?? $1.id) }

        let net = Self.net(rows: rows, all: loaded.scenarios.map(\.id), paths: p)
        let travel = Self.travel(diff: diff, rows: rows, walked: walked, map: try? SystemMap.load(project: after.project))
        let reach = Self.reach(walked, diff: diff, project: after.project)
        if !controls.isEmpty { notes.append("per-run override: " + controls.keys.sorted().map { "\($0) = \(controls[$0]!.text)" }.joined(separator: ", ")) }
        if diff.isQuiet && !diff.isEmpty { notes.append("only files a trial run never reads changed: " + diff.files.joined(separator: ", ")) }
        return ImpactPreview(diff: diff, walked: walked, reach: reach, selected: selected, rows: rows, total: loaded.scenarios.count, net: net,
                             travel: travel, pathsSource: p.source, seconds: Date().timeIntervalSince(t0), timings: timings, notes: notes)
    }

    /// The saved project against pending edits (the run-bar panel's and the page's case).
    /// `scope` keeps a `.head` comparison to the files a place owns (Evals: `evals/`), so another place's commit-pending
    /// edits do not show in its panel.
    public func preview(saved: SystemProject, pending: [String: JSONValue], since base: ImpactBase = .saved, controls: [String: JSONValue] = [:],
                        scope: [String] = [], cancelled: @escaping () -> Bool = { false }) -> ImpactPreview? {
        let before: ImpactSnapshot
        switch base {
        case .saved: before = ImpactSnapshot(project: saved)
        case .head:
            let only: ((String) -> Bool)? = scope.isEmpty ? nil : { f in scope.contains { f.hasPrefix($0) } }
            before = ImpactSnapshot.head(saved, only: only) ?? ImpactSnapshot(project: saved)
        }
        var after = ImpactSnapshot.overlay(saved, pending: pending)
        after.touched.formUnion(before.touched)
        return preview(before: before, after: after, controls: controls, cancelled: cancelled)
    }

    // MARK: Pieces

    /// The project's control defaults file (`intake/controls.defaults.yaml`, or .yml / .json).
    public static func controlsFile(_ p: SystemProject) -> String {
        ["yaml", "yml", "json"].map { "intake/controls.defaults.\($0)" }.first { p.files[$0] != nil } ?? "intake/controls.defaults.yaml"
    }

    /// The control defaults file with overrides laid over it (dotted keys reach inside: `approval_limits.invoice_usd`).
    static func withControls(_ p: SystemProject, _ c: [String: JSONValue]) -> JSONValue {
        var v = p.controlDefaults
        for (k, x) in c { v = set(v, path: k.split(separator: ".").map(String.init), x) }
        return v
    }

    static func set(_ v: JSONValue, path: [String], _ x: JSONValue) -> JSONValue {
        guard let k = path.first else { return x }
        var o = v.object
        o[k] = set(o[k] ?? .object([:]), path: Array(path.dropFirst()), x)
        return .object(o)
    }

    /// A scenario with per-run controls laid under its own (`controls:` the story sets itself wins: it is the story's
    /// premise).
    public static func override(_ s: Scenario, _ c: [String: JSONValue]) -> Scenario {
        guard !c.isEmpty else { return s }
        var x = s
        var merged = withControlsObject(c)
        for (k, v) in s.controls?.object ?? [:] { merged[k] = v }
        x.controls = .object(merged)
        return x
    }

    static func withControlsObject(_ c: [String: JSONValue]) -> [String: JSONValue] {
        var v = JSONValue.object([:])
        for (k, x) in c { v = set(v, path: k.split(separator: ".").map(String.init), x) }
        return v.object
    }

    static func side(_ r: ScenarioRun?) -> ImpactRow.Side {
        guard let r else { return ImpactRow.Side(result: "not run", passed: false, summary: "not run", usd: 0, modelCalls: 0, destination: "", outcome: nil, broken: nil) }
        let o = r.outcome
        let broken = r.expectations.first { !$0.ok }?.message ?? r.rules.first { !$0.ok }.map { "\($0.id) \($0.message)" }
        let skip: String? = { if case .skipped(let w) = r.result { return w }; return nil }()
        return ImpactRow.Side(result: passing(r) ? "pass" : r.result.label, passed: passing(r), summary: skip.map { "skipped: \($0)" } ?? o.map(summary) ?? "no outcome",
                              usd: o?.usd ?? 0, modelCalls: r.evidence?.modelSteps ?? 0, destination: o.map { ImpactPath($0).destination } ?? "",
                              outcome: o, broken: broken)
    }

    /// One outcome in words: "obligation-lookup → compliance", "with a person (finance)", "refused", plus the intents.
    public static func summary(_ o: NormalisedOutcome) -> String {
        let intents = o.intents.isEmpty ? "" : " · " + o.intents.joined(separator: ", ")
        if o.decision == "refuse" || o.end == "refusal" { return "refused" + intents }
        if let r = o.recipe {
            let q = (o.afterPeople?.review ?? o.review)?.queue
            return r + (q.map { " → \($0)" } ?? "") + intents
        }
        if o.decision == "person" || o.end == "person" { return "with a person" + ((o.review?.queue).map { " (\($0))" } ?? "") + intents }
        return (o.decision ?? "no decision") + intents
    }

    static func net(rows: [ImpactRow], all: [ScenarioID], paths: ImpactPaths) -> ImpactNet {
        let byId = Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var rb = 0, ra = 0, pb = 0, pa = 0, ub = 0.0, ua = 0.0
        for id in all {
            if let r = byId[id] {
                if r.before.passed { rb += 1 }; if r.after.passed { ra += 1 }
                if r.before.outcome.map({ ImpactPath($0).people }) == true { pb += 1 }
                if r.after.outcome.map({ ImpactPath($0).people }) == true { pa += 1 }
                ub += r.before.usd; ua += r.after.usd
            } else {
                // Not re-run: as its last run left it.
                let ok = ["pass", "changed"].contains(paths.lastResult[id] ?? (paths.paths[id] != nil ? "pass" : "fail"))
                if ok { rb += 1; ra += 1 }
                if let p = paths.paths[id] { if p.people { pb += 1; pa += 1 }; ub += p.usd; ua += p.usd }
            }
        }
        let n = all.count
        let better = rows.filter { $0.verdict == .better }.count, worse = rows.filter { $0.verdict == .worse }.count
        let changed = rows.filter { $0.verdict == .changed }.count, same = rows.count - better - worse - changed
        let (canTell, reading) = Self.reading(n: n, rb: rb, ra: ra, better: better, worse: worse, changed: changed, rerun: rows.count, pb: pb, pa: pa)
        return ImpactNet(scenarios: n, rightBefore: rb, rightAfter: ra, peopleBefore: pb, peopleAfter: pa,
                         usdBefore: n == 0 ? 0 : ub / Double(n), usdAfter: n == 0 ? 0 : ua / Double(n),
                         better: better, worse: worse, changed: changed, same: same, canTell: canTell, reading: reading)
    }

    /// The honest reading (§ 5.11, D80's rule carried over from Evals: a difference counts only when the intervals part).
    public static func reading(n: Int, rb: Int, ra: Int, better: Int, worse: Int, changed: Int, rerun: Int, pb: Int, pa: Int) -> (Bool, String) {
        let moved = better + worse + changed
        if rerun == 0 { return (true, "No scenario crosses this change, so the trials have nothing to say about it.") }
        if moved == 0 { return (true, "No scenario changed: on these \(rerun) re-run, the change makes no difference the trials can see.") }
        var what: [String] = []
        if better > 0 { what.append("\(better) better") }
        if worse > 0 { what.append("\(worse) worse") }
        if changed > 0 { what.append("\(changed) changed outcome\(changed == 1 ? "" : "s")") }
        let people = pb == pa ? "" : (pa < pb ? ", fewer people touched" : ", more people touched")
        if rb == ra {
            return (false, "The same score hides a different system: " + what.joined(separator: ", ") + people + ".")
        }
        let lo = { (k: Int) in EvalStats.wilson(Double(k) / Double(max(n, 1)), n: n) }
        let a = lo(rb), b = lo(ra)
        if a.hi >= b.lo && b.hi >= a.lo {
            return (false, "Can't tell: \(rb) → \(ra) right of \(n) is inside the noise at this size (" + what.joined(separator: ", ") + people
                    + "). A direction, not a proof: prove it in Evals.")
        }
        return (true, (ra > rb ? "Better" : "Worse") + ": \(rb) → \(ra) right of \(n), outside the noise (" + what.joined(separator: ", ") + people + ").")
    }

    static func reach(_ walked: Set<String>, diff: ProjectDiff, project p: SystemProject) -> ImpactPreview.Reach {
        let recipes = Set(walked.compactMap { SystemMap.split($0).recipe }).sorted()
        let gateIds = Set(ImpactParts.gates(p, plays: nil))
        let writes: Set<String> = {
            var out = Set<String>()
            for (path, v) in p.folder("recipes") where !path.hasSuffix(".layout.json") && !path.hasSuffix(".notes.json") {
                let rid = v["recipe"]?.string ?? v["id"]?.string ?? SystemProject.stem(path)
                for w in v["writes"]?.array ?? [] { if let id = w["id"]?.string { out.insert(SystemMap.id(recipe: rid, block: id)) } }
            }
            return out
        }()
        return ImpactPreview.Reach(intakeSteps: walked.filter { $0.hasPrefix("intake.") && $0 != SystemMap.person && $0 != SystemMap.refused }.count,
                                   recipes: recipes, gates: walked.filter { gateIds.contains($0) && $0 != SystemMap.person }.count,
                                   standIns: walked.filter(writes.contains).count, blocks: walked.count, everything: diff.everything)
    }

    static func travel(diff: ProjectDiff, rows: [ImpactRow], walked: Set<String>, map: SystemMap?) -> ImpactTravel {
        var nodes: [ImpactTravel.Node] = [], edges: [ImpactTravel.Edge] = []
        let g = map?.graph()
        func label(_ id: String) -> String {
            if id.hasPrefix("recipe:") { let r = String(id.dropFirst(7)); return map?.recipe(r)?.name ?? r }
            if id == SystemMap.person { return "with a person" }
            if id == SystemMap.refused { return "refused" }
            if id == "intake.decision" { return "decision" }
            return g?.block(id)?.label ?? id
        }
        // Column 0: the change.
        let parts = diff.reaching.isEmpty ? diff.parts : diff.reaching
        for p in parts.prefix(3) {
            nodes.append(.init(id: "change:\(p.id)", kind: .change, column: 0, label: "\(p.place) · \(p.name)", sub: [p.before, p.after].map { $0 ?? "–" }.joined(separator: " → "), badge: nil, verdict: nil))
        }
        if parts.count > 3 { nodes.append(.init(id: "change:more", kind: .change, column: 0, label: "+\(parts.count - 3) more", sub: "changed parts", badge: nil, verdict: nil)) }
        // Column 1: the changed blocks the re-run scenarios pass (before or after), at most four.
        let seeds = Array(Set(diff.reaching.flatMap(\.seeds))).sorted()
        let crossed = seeds.filter { s in rows.contains { r in [r.before.outcome, r.after.outcome].compactMap { $0 }.contains { ImpactPath($0).blocks.contains(s) } } }
        let col1 = Array((crossed.isEmpty ? seeds : crossed).prefix(4))
        for s in col1 { nodes.append(.init(id: s, kind: .block, column: 1, label: label(s), sub: SystemMap.split(s).recipe ?? "intake", badge: nil, verdict: nil)) }
        for c in nodes where c.column == 0 { for s in col1 { edges.append(.init(from: c.id, to: s, dashed: false, verdict: nil)) } }
        // Column 2: where the re-run scenarios end, with ± cases (after − before).
        var before: [String: Int] = [:], after: [String: Int] = [:]
        for r in rows { if !r.before.destination.isEmpty { before[r.before.destination, default: 0] += 1 }; if !r.after.destination.isEmpty { after[r.after.destination, default: 0] += 1 } }
        let dests = Set(before.keys).union(after.keys).sorted { (after[$0] ?? 0, $0) > (after[$1] ?? 0, $1) }
        for d in dests {
            let delta = (after[d] ?? 0) - (before[d] ?? 0)
            let n = after[d] ?? 0
            nodes.append(.init(id: "dest:\(d)", kind: .destination, column: 2, label: label(d),
                               sub: delta == 0 ? "\(n) case\(n == 1 ? "" : "s")" : "\(delta > 0 ? "+" : "−")\(abs(delta)) case\(abs(delta) == 1 ? "" : "s")",
                               badge: delta == 0 ? nil : delta, verdict: nil))
            let through = rows.filter { $0.after.destination == d || $0.before.destination == d }
            for s in col1 where through.contains(where: { r in [r.before.outcome, r.after.outcome].compactMap { $0 }.contains { ImpactPath($0).blocks.contains(s) } }) || col1.count == 1 {
                let worst = through.map(\.verdict).min()
                edges.append(.init(from: s, to: "dest:\(d)", dashed: through.allSatisfy { $0.verdict == .same }, verdict: worst == .same ? nil : worst))
            }
        }
        // Column 3: each scenario that moved, from where it ends now; the rest as one node.
        let movedRows = rows.filter { $0.verdict != .same }
        for r in movedRows.prefix(6) {
            nodes.append(.init(id: "scn:\(r.id)", kind: .scenario, column: 3, label: r.code ?? r.id, sub: r.verdict.rawValue + (r.code == nil ? "" : " · \(r.id)"), badge: nil, verdict: r.verdict))
            edges.append(.init(from: "dest:\(r.after.destination.isEmpty ? r.before.destination : r.after.destination)", to: "scn:\(r.id)", dashed: false, verdict: r.verdict))
        }
        let rest = rows.count - min(movedRows.count, 6)
        if rest > 0 {
            nodes.append(.init(id: "rest", kind: .rest, column: 3, label: "\(rest) scenario\(rest == 1 ? "" : "s")",
                               sub: movedRows.count > 6 ? "more, and the same" : "same outcome", badge: nil, verdict: .same))
            for d in Set(rows.filter { $0.verdict == .same }.map(\.after.destination)) where !d.isEmpty {
                edges.append(.init(from: "dest:\(d)", to: "rest", dashed: true, verdict: nil))
            }
        }
        return ImpactTravel(nodes: nodes, edges: edges)
    }
}

/// What the "before" side is.
public enum ImpactBase: String, Sendable {
    /// The project as saved on disk: only unsaved edits count (the run-bar panel).
    case saved
    /// The last commit: saved-but-uncommitted changes count too (`roof trials impact` with no options).
    case head
}

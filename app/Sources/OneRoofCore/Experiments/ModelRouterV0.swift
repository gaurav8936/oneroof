import Foundation

// LAB-3008 · Router model v0 (Train). A per-step router trained from experiment results: for each step of a system
// (a Factory model block, keyed by its step id, with its studio task type), which model should play it.
//
// The rule, in order:
//   1. hard filters: the model's state is eligible or canary; validity: an invalid output (the call failed, or the
//      output was not usable) counts against the model exactly as a wrong one does;
//   2. rank by the Wilson lower confidence bound (95 %) of its pass rate; bounds within `lcbTieBand` share a rank;
//   3. then cheaper (mean cost per call); 4. then faster (median latency).
// No model admitted: the incumbent (cold start, and the fallback).
//
// States (thresholds are data: the project's `ship/package/policy.yaml` when it has them, these v0 defaults else):
//   shadow → canary   when n ≥ 20 and LCB ≥ 0.60
//   → eligible        when n ≥ 50 and LCB ≥ 0.75
//   → demoted         when n ≥ 20 and LCB < 0.40 (from any state)
// A canary or eligible model keeps its state until it is promoted or demoted (no flapping on noise). Every change is a
// move in the fitness record. Pure: outcomes in, a router and its exam out. Decision: docs/decisions/20261210_02_router-v0.md

public enum Wilson {
    /// The lower bound of the Wilson score interval (z = 1.96: 95 %). 0 for n = 0.
    public static func lowerBound(successes: Int, n: Int, z: Double = 1.96) -> Double {
        guard n > 0 else { return 0 }
        let p = Double(successes) / Double(n), nn = Double(n), z2 = z * z
        let centre = p + z2 / (2 * nn)
        let margin = z * ((p * (1 - p) + z2 / (4 * nn)) / nn).squareRoot()
        return max(0, (centre - margin) / (1 + z2 / nn))
    }
}

public struct RouterThresholds: Codable, Equatable, Sendable {
    public var canaryN = 20, canaryLCB = 0.60
    public var eligibleN = 50, eligibleLCB = 0.75
    public var demoteBelow = 0.40, demoteMinN = 20
    /// LCBs closer than this share a rank, so cost can decide between two equally proven models.
    public var lcbTieBand = 0.05
    public var source = "v0 defaults"
    public init() {}

    /// The project's thresholds from `ship/package/policy.yaml` (`thresholds: {canary: {min_n, min_lcb}, …}`).
    public static func load(projectRoot: String?) -> RouterThresholds {
        var t = RouterThresholds()
        guard let r = projectRoot, !r.isEmpty else { return t }
        let p = (r as NSString).appendingPathComponent("ship/package/policy.yaml")
        guard let text = try? String(contentsOfFile: p, encoding: .utf8), let v = try? ProjectYAML.parse(text), let th = v["thresholds"] else { return t }
        if let n = th["canary"]?["min_n"]?.double { t.canaryN = Int(n) }
        if let x = th["canary"]?["min_lcb"]?.double { t.canaryLCB = x }
        if let n = th["eligible"]?["min_n"]?.double { t.eligibleN = Int(n) }
        if let x = th["eligible"]?["min_lcb"]?.double { t.eligibleLCB = x }
        if let x = th["demote_below_lcb"]?.double { t.demoteBelow = x }
        if let n = th["demote_min_n"]?.double { t.demoteMinN = Int(n) }
        t.source = "ship/package/policy.yaml" + (th["status"]?.string.map { " (\($0))" } ?? "")
        return t
    }
}

public enum RouterState: String, Codable, Sendable, CaseIterable {
    case shadow, canary, eligible, demoted
    public var admitted: Bool { self == .canary || self == .eligible }
}

/// One outcome the router learns from: one scored experiment cell.
public struct RouterOutcome: Equatable, Sendable {
    public var step: String
    public var taskType: String
    public var model: String
    public var requestId: String
    public var kind: String
    public var pass: Bool
    public var valid: Bool
    public var cost: Double
    public var latency: Double
    public init(step: String, taskType: String = "", model: String, requestId: String, kind: String, pass: Bool, valid: Bool = true,
                cost: Double = 0, latency: Double = 0) {
        self.step = step; self.taskType = taskType; self.model = model; self.requestId = requestId; self.kind = kind
        self.pass = pass; self.valid = valid; self.cost = cost; self.latency = latency
    }

    /// The scored cells of a run (unscored cells teach nothing yet). An invalid cell is a failure.
    public static func from(_ run: ExperimentRun) -> [RouterOutcome] {
        run.cells.compactMap { c in
            guard let p = c.pass else { return nil }
            return RouterOutcome(step: run.stepKey, taskType: run.taskType, model: c.model, requestId: c.requestId, kind: c.kind,
                                 pass: p && c.valid, valid: c.valid, cost: c.costUSD, latency: c.latency)
        }
    }
}

public struct RouterCandidate: Codable, Equatable, Sendable {
    public var model: String
    public var n: Int, passes: Int, invalid: Int
    public var lcb: Double
    public var meanCost: Double
    public var medianLatency: Double
    public var state: RouterState
    public var passRate: Double { n > 0 ? Double(passes) / Double(n) : 0 }
}

public struct RouterStep: Codable, Equatable, Sendable {
    public var step: String
    public var taskType: String
    public var incumbent: String
    public var candidates: [RouterCandidate]
}

public struct RouterMove: Codable, Equatable, Sendable {
    public var step: String, model: String
    public var from: RouterState, to: RouterState
    public var n: Int, lcb: Double
    public var at: String
    public var why: String
}

/// One choice, logged in full: which model, why, and every candidate with the reason it was or was not picked.
public struct RouterDecision: Codable, Equatable, Sendable {
    public struct Considered: Codable, Equatable, Sendable {
        public var model: String, state: String
        public var lcb: Double?, meanCost: Double?, n: Int
        public var note: String
    }
    public var step: String
    public var model: String
    public var why: String
    public var fallback: Bool
    public var escalated: Bool
    /// The models tried before this one on this case (their check failed).
    public var tried: [String]
    public var considered: [Considered]
    /// True when no model is left to escalate to: the case goes to a person.
    public var exhausted: Bool

    public var json: JSONValue {
        (try? JSONValue(data: JSONEncoder().encode(self))) ?? .null
    }
}

public struct RouterModelV0: Codable, Equatable, Sendable {
    public var format = "oneroof-router/0"
    public var trainedAt: String
    public var sources: [String]
    public var thresholds: RouterThresholds
    public var rule = "hard filters (state eligible or canary; invalid outputs count against a model) → Wilson LCB rank → cost → latency; none admitted → the incumbent"
    public var steps: [RouterStep]
    /// Every state move, oldest first (carried over from the router this one replaced).
    public var fitness: [RouterMove]

    public func step(_ id: String) -> RouterStep? { steps.first { $0.step == id } ?? steps.first { $0.taskType == id } }

    /// Admitted candidates in the rule's order.
    public static func ranked(_ cs: [RouterCandidate], band: Double) -> [RouterCandidate] {
        cs.filter { $0.state.admitted }.sorted { a, b in
            let ra = (a.lcb / band).rounded(.down), rb = (b.lcb / band).rounded(.down)
            if ra != rb { return ra > rb }
            if a.meanCost != b.meanCost { return a.meanCost < b.meanCost }
            if a.medianLatency != b.medianLatency { return a.medianLatency < b.medianLatency }
            return a.model < b.model
        }
    }

    /// The router's choice for a step. `tried` are models whose check already failed on this case: the next rung is
    /// the strongest model left (highest LCB, any admitted state, then the incumbent), whatever it costs.
    public func decide(step id: String, fallback: String? = nil, tried: [String] = []) -> RouterDecision {
        let s = step(id)
        let incumbent = fallback ?? s?.incumbent ?? ""
        let cands = s?.candidates ?? []
        let ranked = Self.ranked(cands, band: thresholds.lcbTieBand)
        var considered = cands.sorted { $0.lcb > $1.lcb }.map { c -> RouterDecision.Considered in
            let note: String
            if tried.contains(c.model) { note = "tried: its check failed on this case" }
            else if !c.state.admitted { note = "not admitted: \(c.state.rawValue) (n \(c.n), LCB \(String(format: "%.2f", c.lcb)))" }
            else { note = "admitted: \(c.state.rawValue)" }
            return .init(model: c.model, state: c.state.rawValue, lcb: c.lcb, meanCost: c.meanCost, n: c.n, note: note)
        }
        if !incumbent.isEmpty, !cands.contains(where: { $0.model == incumbent }) {
            considered.append(.init(model: incumbent, state: "incumbent", lcb: nil, meanCost: nil, n: 0, note: "incumbent: no experiment evidence"))
        }
        func done(_ m: String, _ why: String, fallback: Bool, exhausted: Bool = false) -> RouterDecision {
            RouterDecision(step: id, model: m, why: why, fallback: fallback, escalated: !tried.isEmpty, tried: tried,
                           considered: considered, exhausted: exhausted)
        }
        if s == nil { return done(incumbent, "no trained router for \(id): the incumbent", fallback: true) }
        if tried.isEmpty {
            if let top = ranked.first {
                let others = ranked.dropFirst().map(\.model)
                return done(top.model, "\(top.state.rawValue), LCB \(String(format: "%.2f", top.lcb)) on n \(top.n), \(Self.usd(top.meanCost)) a call"
                            + (others.isEmpty ? "" : "; ranked above \(others.joined(separator: ", "))"), fallback: false)
            }
            return done(incumbent, "cold start: no model is canary or eligible for \(id) yet, so the incumbent", fallback: true)
        }
        // Escalation: the strongest model not yet tried.
        let left = cands.filter { $0.state.admitted && !tried.contains($0.model) }.sorted { $0.lcb > $1.lcb || ($0.lcb == $1.lcb && $0.meanCost < $1.meanCost) }
        if let up = left.first {
            return done(up.model, "escalated after \(tried.joined(separator: ", ")) failed its check: the strongest model left (LCB \(String(format: "%.2f", up.lcb)))", fallback: false)
        }
        if !incumbent.isEmpty, !tried.contains(incumbent) {
            return done(incumbent, "escalated after \(tried.joined(separator: ", ")) failed its check: no admitted model left, the incumbent", fallback: true)
        }
        return done(tried.last ?? incumbent, "every rung failed its check: the case goes to a person", fallback: true, exhausted: true)
    }

    static func usd(_ x: Double) -> String { x < 0.01 ? String(format: "$%.5f", x) : String(format: "$%.3f", x) }
}

public enum RouterTrainer {
    static func median(_ xs: [Double]) -> Double { xs.isEmpty ? 0 : xs.sorted()[xs.count / 2] }

    /// The state a model's evidence earns, given the one it had.
    public static func state(n: Int, lcb: Double, previous: RouterState, _ t: RouterThresholds) -> RouterState {
        if n >= t.demoteMinN && lcb < t.demoteBelow { return .demoted }
        if n >= t.eligibleN && lcb >= t.eligibleLCB { return .eligible }
        if n >= t.canaryN && lcb >= t.canaryLCB { return previous == .eligible ? .eligible : .canary }
        return previous.admitted ? previous : (previous == .demoted ? .demoted : .shadow)
    }

    /// Train a router from outcomes. `incumbents` maps a step to its incumbent model; `previous` carries the states and
    /// the fitness record forward.
    public static func train(_ outcomes: [RouterOutcome], incumbents: [String: String], thresholds t: RouterThresholds,
                             previous: RouterModelV0? = nil, sources: [String] = [], at: Date = Date()) -> RouterModelV0 {
        let stamp = ISO8601DateFormatter().string(from: at)
        var moves = previous?.fitness ?? []
        var steps: [RouterStep] = []
        for stepId in Set(outcomes.map(\.step)).sorted() {
            let os = outcomes.filter { $0.step == stepId }
            let prevStep = previous?.step(stepId)
            var cands: [RouterCandidate] = []
            for model in Set(os.map(\.model)).sorted() {
                let mo = os.filter { $0.model == model }
                let passes = mo.filter(\.pass).count
                let lcb = Wilson.lowerBound(successes: passes, n: mo.count)
                let before = prevStep?.candidates.first { $0.model == model }?.state ?? .shadow
                let now = state(n: mo.count, lcb: lcb, previous: before, t)
                if now != before {
                    moves.append(RouterMove(step: stepId, model: model, from: before, to: now, n: mo.count, lcb: lcb, at: stamp,
                                            why: why(now, n: mo.count, lcb: lcb, t)))
                }
                cands.append(RouterCandidate(model: model, n: mo.count, passes: passes, invalid: mo.filter { !$0.valid }.count, lcb: lcb,
                                             meanCost: mo.map(\.cost).reduce(0, +) / Double(mo.count),
                                             medianLatency: median(mo.map(\.latency)), state: now))
            }
            steps.append(RouterStep(step: stepId, taskType: os.first?.taskType ?? "",
                                    incumbent: incumbents[stepId] ?? prevStep?.incumbent ?? cands.first?.model ?? "", candidates: cands))
        }
        for s in previous?.steps ?? [] where !steps.contains(where: { $0.step == s.step }) { steps.append(s) }
        return RouterModelV0(trainedAt: stamp, sources: sources, thresholds: t, steps: steps.sorted { $0.step < $1.step }, fitness: moves)
    }

    static func why(_ s: RouterState, n: Int, lcb: Double, _ t: RouterThresholds) -> String {
        let l = String(format: "%.2f", lcb)
        switch s {
        case .eligible: return "n \(n) ≥ \(t.eligibleN) and LCB \(l) ≥ \(t.eligibleLCB)"
        case .canary: return "n \(n) ≥ \(t.canaryN) and LCB \(l) ≥ \(t.canaryLCB)"
        case .demoted: return "LCB \(l) < \(t.demoteBelow) on n \(n)"
        case .shadow: return "not enough evidence yet (n \(n), LCB \(l))"
        }
    }
}

// MARK: - The exam

/// The router examined against baselines, leaving one request kind out at a time: the router (and each baseline that
/// learns) is trained on every other kind and judged on the kind it never saw.
public struct RouterExamReport: Codable, Equatable, Sendable {
    public struct Row: Codable, Equatable, Sendable {
        public var policy: String
        /// Mean pass rate over held-out requests (invalid counts as a fail).
        public var quality: Double
        /// Mean cost per request.
        public var cost: Double
        /// Oracle quality minus this policy's quality.
        public var regret: Double
        /// This policy's cost minus the oracle's.
        public var extraCost: Double
        public var invalidRate: Double
        public var requests: Int
        /// The model it chose in each fold (kind → model); per request for the oracle ("per request").
        public var choices: [String: String]
    }
    public var step: String
    public var folds: [String]
    public var rows: [Row]
    public var note: String
    public func row(_ p: String) -> Row? { rows.first { $0.policy == p } }
}

public enum RouterExam {
    public static let policies = ["router", "always-cheapest", "always-strongest", "fixed rule (incumbent)", "oracle"]

    public static func run(_ outcomes: [RouterOutcome], step: String, incumbent: String, thresholds t: RouterThresholds) -> RouterExamReport {
        let os = outcomes.filter { $0.step == step }
        let kinds = Set(os.map(\.kind)).sorted()
        // per request × model: (quality, cost, invalid share)
        struct Q { var q: Double; var c: Double; var inv: Double }
        var cell: [String: [String: Q]] = [:]
        for (rid, rs) in Dictionary(grouping: os, by: \.requestId) {
            for (m, ms) in Dictionary(grouping: rs, by: \.model) {
                let n = Double(ms.count)
                cell[rid, default: [:]][m] = Q(q: Double(ms.filter(\.pass).count) / n, c: ms.map(\.cost).reduce(0, +) / n,
                                                inv: Double(ms.filter { !$0.valid }.count) / n)
            }
        }
        var acc: [String: (q: Double, c: Double, inv: Double, n: Int, choices: [String: String])] = [:]
        for p in policies { acc[p] = (0, 0, 0, 0, [:]) }
        for k in kinds {
            let train = os.filter { $0.kind != k }
            let held = Set(os.filter { $0.kind == k }.map(\.requestId)).sorted()
            guard !train.isEmpty, !held.isEmpty else { continue }
            let r = RouterTrainer.train(train, incumbents: [step: incumbent], thresholds: t)
            let routed = r.decide(step: step).model
            let byModel = Dictionary(grouping: train, by: \.model)
            let cheapest = byModel.min { a, b in avg(a.value.map(\.cost)) < avg(b.value.map(\.cost)) || (avg(a.value.map(\.cost)) == avg(b.value.map(\.cost)) && a.key < b.key) }?.key ?? incumbent
            let strongest = byModel.max { a, b in
                let qa = rate(a.value), qb = rate(b.value)
                return qa != qb ? qa < qb : avg(a.value.map(\.cost)) > avg(b.value.map(\.cost))
            }?.key ?? incumbent
            let pick = ["router": routed, "always-cheapest": cheapest, "always-strongest": strongest, "fixed rule (incumbent)": incumbent]
            for rid in held {
                let row = cell[rid] ?? [:]
                for (p, m) in pick {
                    guard let x = row[m] else { continue }
                    acc[p]!.q += x.q; acc[p]!.c += x.c; acc[p]!.inv += x.inv; acc[p]!.n += 1; acc[p]!.choices[k] = m
                }
                if let best = row.min(by: { a, b in a.value.q != b.value.q ? a.value.q > b.value.q : (a.value.c != b.value.c ? a.value.c < b.value.c : a.key < b.key) }) {
                    acc["oracle"]!.q += best.value.q; acc["oracle"]!.c += best.value.c; acc["oracle"]!.inv += best.value.inv; acc["oracle"]!.n += 1
                    acc["oracle"]!.choices[k] = "per request"
                }
            }
        }
        let o = acc["oracle"]!, oq = o.n > 0 ? o.q / Double(o.n) : 0, oc = o.n > 0 ? o.c / Double(o.n) : 0
        let rows = policies.map { p -> RouterExamReport.Row in
            let a = acc[p]!, n = Double(max(1, a.n))
            let q = a.q / n, c = a.c / n
            return .init(policy: p, quality: q, cost: c, regret: oq - q, extraCost: c - oc, invalidRate: a.inv / n, requests: a.n, choices: a.choices)
        }
        return RouterExamReport(step: step, folds: kinds, rows: rows,
                                note: "leave one kind out: \(kinds.count) folds; each policy that learns is trained on the other kinds and judged on the held-out kind's requests. Quality is the pass rate (an invalid output counts as a fail); the oracle picks, per request, the best model and then the cheapest.")
    }

    static func avg(_ xs: [Double]) -> Double { xs.isEmpty ? 0 : xs.reduce(0, +) / Double(xs.count) }
    static func rate(_ xs: [RouterOutcome]) -> Double { xs.isEmpty ? 0 : Double(xs.filter(\.pass).count) / Double(xs.count) }
}

// MARK: - Where the router lives

public enum RouterStore {
    /// `<project>/train/registry/router.json` for a project you can write; One Roof's data folder for a read-only one.
    public static func folder(projectRoot: String, dataDir: String) -> String {
        let reg = (projectRoot as NSString).appendingPathComponent("train/registry")
        let fm = FileManager.default
        let readOnly = (try? String(contentsOfFile: (projectRoot as NSString).appendingPathComponent("system.yaml"), encoding: .utf8))
            .flatMap { try? ProjectYAML.parse($0) }?["read_only"]?.bool == true
        if !readOnly, !projectRoot.isEmpty, fm.isWritableFile(atPath: projectRoot) { return reg }
        return (dataDir as NSString).appendingPathComponent("studio-train/router/" + (projectRoot as NSString).lastPathComponent)
    }
    public static func routerPath(_ folder: String) -> String { (folder as NSString).appendingPathComponent("router.json") }
    public static func examPath(_ folder: String) -> String { (folder as NSString).appendingPathComponent("router-exam.json") }

    public static func load(_ folder: String) -> RouterModelV0? {
        guard let d = FileManager.default.contents(atPath: routerPath(folder)) else { return nil }
        return try? JSONDecoder().decode(RouterModelV0.self, from: d)
    }
    public static func loadExam(_ folder: String) -> [RouterExamReport] {
        guard let d = FileManager.default.contents(atPath: examPath(folder)) else { return [] }
        return (try? JSONDecoder().decode([RouterExamReport].self, from: d)) ?? []
    }
    public static func save(_ r: RouterModelV0, exams: [RouterExamReport], to folder: String) throws {
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]
        try e.encode(r).write(to: URL(fileURLWithPath: routerPath(folder)), options: .atomic)
        try e.encode(exams).write(to: URL(fileURLWithPath: examPath(folder)), options: .atomic)
    }

    /// Train from runs (every scored cell of each), examine each step, save. Returns the router and its exams.
    public static func trainAndSave(runs: [ExperimentRun], projectRoot: String, dataDir: String, at: Date = Date()) throws -> (RouterModelV0, [RouterExamReport], String) {
        let folder = self.folder(projectRoot: projectRoot, dataDir: dataDir)
        let t = RouterThresholds.load(projectRoot: projectRoot)
        let outcomes = runs.flatMap(RouterOutcome.from)
        var inc: [String: String] = [:]
        for r in runs { if let i = r.incumbent { inc[r.stepKey] = i } }
        let router = RouterTrainer.train(outcomes, incumbents: inc, thresholds: t, previous: load(folder), sources: runs.map { ($0.folder as NSString).abbreviatingWithTildeInPath }, at: at)
        let exams = router.steps.map { RouterExam.run(outcomes, step: $0.step, incumbent: $0.incumbent, thresholds: t) }
        try save(router, exams: exams, to: folder)
        return (router, exams, folder)
    }
}

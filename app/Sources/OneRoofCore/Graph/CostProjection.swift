import Foundation

// LAB-2638 · V2 F9 batch 3 (build plan item 61, gap analysis E13) · The run bar's projected dollars a case and p50 time.
// From three things, each said out loud in the result:
//   1. **per-block figures** from the record: each block's mean dollars and milliseconds over the cases that ran it.
//      A block that ran in mock (answered from a recording) has no real cost or time, so it takes a labelled stand-in
//      figure per call (Trials T7's stand-in costs, `RealSlotPlan.standInCost`, and a stand-in latency per kind); a
//      block that never ran takes the same stand-in for one call. People are left out of time (gate waits run on the
//      virtual clock, as in Efficacy) and cost nothing here.
//   2. **the graph's paths**: every route from an entry block to an end, following wires but not send-backs (a
//      send-back is rework, counted by the round budget, not a path of its own).
//   3. **weights**: how often Trials' stored runs took each path (the newest stored run's stories for this recipe),
//      else equal weights.
// $ a case = Σ weight × path dollars; p50 = the weighted median of path seconds.

public struct BlockFigures: Equatable, Sendable {
    public enum Source: String, Sendable { case record, standIn = "stand-in", notRun = "stand-in (not run yet)" }
    public var usd: Double
    public var ms: Double
    /// Cases the figure was measured over (0 for a stand-in that never ran).
    public var cases: Int
    public var source: Source
    public init(usd: Double, ms: Double, cases: Int, source: Source) { self.usd = usd; self.ms = ms; self.cases = cases; self.source = source }
}

public struct CostProjection: Equatable, Sendable {
    public struct Path: Equatable, Sendable {
        public var blocks: [BlockID]
        public var weight: Double
        /// How many stored stories took it (0 when weights are equal).
        public var seen: Int
        public var usd: Double
        public var seconds: Double
    }

    public var paths: [Path]
    public var perCaseUSD: Double
    public var p50Seconds: Double
    /// "Trials run #4 · 9 stories" or "equal weights (no stored Trials run for this recipe)".
    public var weightsFrom: String
    /// Any block figured from a stand-in (labelled "stand-in figures" in the run bar).
    public var usesStandIns: Bool
    public var figures: [BlockID: BlockFigures]

    public static func money(_ d: Double) -> String {
        d == 0 ? "$0" : d < 0.01 ? String(format: "$%.4f", d) : d < 1 ? String(format: "$%.3f", d) : String(format: "$%.2f", d)
    }
    public static func secs(_ s: Double) -> String { s < 10 ? String(format: "%.1f s", s) : String(format: "%.0f s", s) }

    /// The run bar's figure: "projected $0.0123 a case · p50 4.2 s".
    public var runBarLine: String {
        paths.isEmpty ? "no path to project" : "projected \(Self.money(perCaseUSD)) a case · p50 \(Self.secs(p50Seconds))"
    }
    /// The figure's help line: where each part came from.
    public var detail: String {
        "\(paths.count) path\(paths.count == 1 ? "" : "s") · weighted by \(weightsFrom)\(usesStandIns ? " · stand-in figures for blocks with no real run (not prices)" : " · from the record")"
    }

    // MARK: Paths

    /// Every route from an entry block (no incoming wire but send-backs) to an end (no outgoing wire but send-backs),
    /// at most `limit`. Ghosts are not on any path.
    public static func paths(_ g: Graph, limit: Int = 64) -> [[BlockID]] {
        let ids = Set(g.blocks.map(\.id))
        let forward = g.wires.filter { !$0.isSendBack && ids.contains($0.from.block) && ids.contains($0.to.block) && $0.from.block != $0.to.block }
        var next: [BlockID: [BlockID]] = [:], hasIn = Set<BlockID>()
        for w in forward {
            if !(next[w.from.block] ?? []).contains(w.to.block) { next[w.from.block, default: []].append(w.to.block) }
            hasIn.insert(w.to.block)
        }
        let entries = g.blocks.map(\.id).filter { !hasIn.contains($0) && next[$0] != nil }
        var out: [[BlockID]] = []
        func walk(_ b: BlockID, _ path: [BlockID]) {
            guard out.count < limit else { return }
            let p = path + [b]
            let ns = (next[b] ?? []).filter { !p.contains($0) }
            if ns.isEmpty { out.append(p); return }
            for n in ns { walk(n, p) }
        }
        for e in entries { walk(e, []) }
        return out
    }

    // MARK: Figures

    /// A stand-in latency a call, by who plays the block: code is measured when it runs (5 ms when it never did), a
    /// small model 15 ms, a language model 2 s, an agent 30 s. People: 0 (their waits are not the system's time).
    public static func standInMs(_ k: BlockKind) -> Double {
        switch k {
        case .code, .data, .write, .finish: return 5
        case .small: return 15
        case .lm: return 2_000
        case .agent: return 30_000
        case .gate, .person: return 0
        }
    }

    /// A stand-in cost a call: Trials T7's per-role stand-in costs by agent, else its default for a model, else $0.
    public static func standInUSD(_ b: Block, in g: Graph) -> Double {
        guard [.small, .lm, .agent].contains(b.kind) else { return 0 }
        let agent = b.typeRef.flatMap { g.role($0.name)?.agent } ?? b.typeRef?.agent ?? b.id
        return RealSlotPlan.standInCost[agent] ?? RealSlotPlan.standInDefaultCost
    }

    /// Per-block figures from case records (each case's `steps`: `block_id`, `cost_usd`, `ms`, `mode`, and for a pair
    /// scorer `input.pairs`, its call count). A real step's dollars and time are used as recorded; a mock step's are
    /// stand-ins × its calls.
    public static func figures(_ g: Graph, cases: [JSONValue]) -> [BlockID: BlockFigures] {
        var sumUSD: [BlockID: Double] = [:], sumMs: [BlockID: Double] = [:], n: [BlockID: Int] = [:], mock: Set<BlockID> = []
        let byId = Dictionary(g.blocks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for c in cases {
            var seen = Set<BlockID>()
            for s in c["steps"]?.array ?? [] {
                guard let id = s["block_id"]?.string ?? s["role"]?.string, let b = byId[id] else { continue }
                let mode = s["mode"]?.string ?? "real"
                let calls = max(1, s["input"]?["pairs"]?.double ?? 1)
                if mode.contains("mock") && [.small, .lm, .agent].contains(b.kind) {
                    sumUSD[id, default: 0] += standInUSD(b, in: g) * calls
                    sumMs[id, default: 0] += standInMs(b.kind) * calls
                    mock.insert(id)
                } else {
                    sumUSD[id, default: 0] += s["cost_usd"]?.double ?? 0
                    sumMs[id, default: 0] += s["ms"]?.double ?? 0
                }
                if seen.insert(id).inserted { n[id, default: 0] += 1 }
            }
        }
        var out: [BlockID: BlockFigures] = [:]
        for b in g.blocks {
            if let k = n[b.id], k > 0 {
                out[b.id] = BlockFigures(usd: sumUSD[b.id]! / Double(k), ms: sumMs[b.id]! / Double(k), cases: k, source: mock.contains(b.id) ? .standIn : .record)
            } else {
                out[b.id] = BlockFigures(usd: standInUSD(b, in: g), ms: standInMs(b.kind), cases: 0, source: .notRun)
            }
        }
        return out
    }

    // MARK: Weights from Trials

    /// The blocks each stored story of this recipe visited (trace steps and path hops), from the newest stored run.
    public static func trialsVisits(recipe: String, run: StoredRun?) -> [Set<BlockID>] {
        guard let run else { return [] }
        return run.scenarios.compactMap { s -> Set<BlockID>? in
            guard let e = s.evidence, e.caseValue["recipe"]?.string == recipe else { return nil }
            var v = Set(e.trace.compactMap { $0["block_id"]?.string }.filter { !$0.hasPrefix("intake.") })
            for h in e.caseValue["path"]?["hops"]?.array ?? [] {
                if let f = h["from"]?.string { v.insert(f) }
                if let t = h["to"]?.string { v.insert(t) }
            }
            return v.isEmpty ? nil : v
        }
    }

    /// The path a story took: the one it covers most of (ties: the longer one).
    static func bestPath(_ visited: Set<BlockID>, _ paths: [[BlockID]]) -> Int? {
        var best: (Int, Double, Int)?
        for (i, p) in paths.enumerated() {
            let hit = p.filter(visited.contains).count
            guard hit > 0 else { continue }
            let score = Double(hit) / Double(p.count) + Double(hit) / Double(max(1, visited.count))
            if best == nil || score > best!.1 || (score == best!.1 && p.count > best!.2) { best = (i, score, p.count) }
        }
        return best?.0
    }

    // MARK: The projection

    public static func project(_ g: Graph, figures f: [BlockID: BlockFigures], visits: [Set<BlockID>] = [], weightsFrom: String? = nil) -> CostProjection {
        let ps = paths(g)
        var seen = Array(repeating: 0, count: ps.count)
        for v in visits { if let i = bestPath(v, ps) { seen[i] += 1 } }
        let matched = seen.reduce(0, +)
        let byId = Dictionary(g.blocks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var out: [Path] = []
        for (i, p) in ps.enumerated() {
            let usd = p.reduce(0) { $0 + (f[$1]?.usd ?? 0) }
            let ms = p.reduce(0) { $0 + ((byId[$1]?.kind == .gate || byId[$1]?.kind == .person) ? 0 : (f[$1]?.ms ?? 0)) }
            let w = matched > 0 ? Double(seen[i]) / Double(matched) : 1 / Double(ps.count)
            out.append(Path(blocks: p, weight: w, seen: seen[i], usd: usd, seconds: ms / 1000))
        }
        let perCase = out.reduce(0) { $0 + $1.weight * $1.usd }
        // Weighted median of path seconds.
        var p50 = 0.0, acc = 0.0
        for p in out.filter({ $0.weight > 0 }).sorted(by: { $0.seconds < $1.seconds }) {
            acc += p.weight
            if acc >= 0.5 - 1e-9 { p50 = p.seconds; break }
        }
        let from = weightsFrom ?? (matched > 0 ? "\(matched) stored stor\(matched == 1 ? "y" : "ies")" : "equal weights (no stored Trials run for this recipe)")
        let used = Set(ps.flatMap { $0 })
        return CostProjection(paths: out, perCaseUSD: perCase, p50Seconds: p50, weightsFrom: matched > 0 ? from : "equal weights (no stored Trials run for this recipe)",
                              usesStandIns: used.contains { f[$0]?.source != .record && (f[$0]?.usd ?? 0) + (f[$0]?.ms ?? 0) > 0 && [.small, .lm, .agent].contains(byId[$0]?.kind ?? .code) },
                              figures: f)
    }

    /// For a recipe on a project: figures from the emulator's record (its cases for this recipe), weights from the
    /// newest stored Trials run.
    public static func load(project: String, recipe: String, graph g: Graph, engine: EmulatorEngine?, store: RunStore?) -> CostProjection {
        var cases: [JSONValue] = []
        if let e = engine {
            let ids = (e.call("GET", "/cases?limit=200")["cases"]?.array ?? []).filter { $0["recipe"]?.string == recipe }.compactMap { $0["id"]?.string }
            cases = ids.map { e.call("GET", "/cases/\($0)") }
        }
        let run = store?.latest()
        let visits = trialsVisits(recipe: recipe, run: run)
        return Self.project(g, figures: figures(g, cases: cases), visits: visits,
                       weightsFrom: run.map { "Trials run #\($0.number) · \(visits.count) stor\(visits.count == 1 ? "y" : "ies")" })
    }
}

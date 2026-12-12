import Foundation

// LAB-2624 · LAB-2625 · V2 F6 · Evals Build: the golden set builder (design reference V2 § 11.5, D39, screen 04-1).
// Sources (sample requests, failed real cases, a synthetic generator, an adversarial template, a public benchmark) go
// into one golden set; the set feeds bar gates (a rate ≥ its bar on its lower bound, an error rate ≤ its bar on its
// upper bound) and an optional judge grader; the bars feed the exam. **A bar passes only when the whole interval clears
// it** (D39): dragging a bar re-scores every bar as passes / not proven / fails. Synthetic is capped at 80 % of the set
// and every rate is also reported apart for real and synthetic items, never pooled. Freezing writes a version that Ship
// can pin (`evals/frozen/<set>.v<N>.yaml`). Pure apart from `load`, `measure` and `freeze`.

// MARK: - Bars and their verdict (D39)

public enum BarDirection: String, Codable, Sendable, CaseIterable {
    /// A rate that must reach the bar on its lower bound (recall, F1, judge agreement).
    case atLeast = ">="
    /// An error rate that must stay under the bar on its upper bound (false route, hallucination, ECE).
    case atMost = "<="
    public var glyph: String { self == .atLeast ? "≥" : "≤" }
    public var boundWord: String { self == .atLeast ? "lower bound" : "upper bound" }
}

public enum BarVerdict: String, Codable, Sendable {
    case passes
    case notProven = "not proven yet"
    case fails
    case noData = "no data"

    /// D39: passes only when the whole interval clears the bar; fails when the whole interval misses it; otherwise the
    /// interval straddles the bar and the set is too small to say.
    public static func judge(_ m: Measure?, bar: Double, _ d: BarDirection) -> BarVerdict {
        guard let m, m.n > 0 else { return .noData }
        // LAB-2736 (owner, 5 Dec · D93): a bar of exactly 1.0 is zero tolerance. No finite sample has a lower bound of
        // 1.0, so D39 could never pass it; it passes only when every one of the n items passes, with no interval.
        // LAB-2820: a ceiling of exactly 0 is the same rule from the other side: it passes only on 0 failures.
        if isEveryItem(bar: bar, d) { return (d == .atLeast ? m.value >= 1.0 : m.value <= 0) ? .passes : .fails }
        switch d {
        case .atLeast: return m.lo >= bar ? .passes : m.hi < bar ? .fails : .notProven
        case .atMost: return m.hi <= bar ? .passes : m.lo > bar ? .fails : .notProven
        }
    }

    /// D93: the "every item" rule: a rate's bar of exactly 1.0 (zero tolerance, judged on the count, not an interval).
    /// LAB-2820: and an error rate's ceiling of exactly 0 (`…_max: 0`), judged on the count of failures.
    public static func isEveryItem(bar: Double, _ d: BarDirection) -> Bool { (d == .atLeast && bar == 1.0) || (d == .atMost && bar == 0) }
}

/// A measured value with its 95 % interval and sample size. Rates come from the Wilson interval (`Rate`); a value that
/// is not a proportion (ECE) carries a bootstrap interval.
public struct Measure: Codable, Equatable, Sendable {
    public var value: Double
    public var lo: Double
    public var hi: Double
    public var n: Int
    /// "wilson" or "bootstrap".
    public var method: String

    public init(value: Double, lo: Double, hi: Double, n: Int, method: String) {
        self.value = value; self.lo = lo; self.hi = hi; self.n = n; self.method = method
    }

    public init?(_ r: Rate) {
        guard let v = r.rate, let lo = r.lo, let hi = r.hi else { return nil }
        self.init(value: v, lo: lo, hi: hi, n: r.n, method: "wilson")
    }

    /// From an exam run's metric (`{rate, k, n, lo, hi}`): the interval is recomputed from k and n, never trusted.
    public init?(metric v: JSONValue?) {
        guard let v, let k = v["k"]?.double, let n = v["n"]?.double, n > 0 else { return nil }
        self.init(Rate(Int(k), Int(n)))
    }

    /// "0.911 [0.902, 0.94]".
    public var line: String { "\(Self.fmt(value)) [\(Self.fmt(lo)), \(Self.fmt(hi))]" }

    /// D93: the items that passed, as a count (a Wilson measure's k).
    public var k: Int { Int((value * Double(n)).rounded()) }

    /// D93: "every item · 500/500" (or "every item · 499/500" on a miss): a 1.0 bar shows the count, no interval.
    public var everyItemLine: String { "every item · \(k)/\(n)" }

    /// LAB-2820: the every-item line for either side: an error rate (a ceiling) counts the items without the error.
    public func everyItemLine(_ d: BarDirection) -> String { d == .atLeast ? everyItemLine : "every item · \(n - k)/\(n)" }

    /// The measure as a bar shows it: the count under the every-item rule (D93), else the value and its interval.
    public func line(bar: Double, _ d: BarDirection) -> String { BarVerdict.isEveryItem(bar: bar, d) ? everyItemLine(d) : line }

    public static func fmt(_ x: Double) -> String {
        let s = String(format: "%.3f", x)
        var t = s
        while t.hasSuffix("0") && t.contains(".") && t.count > 4 { t.removeLast() }
        return t
    }

    /// ECE with a bootstrap 95 % interval (seeded, so the same items give the same interval).
    public static func ece(_ items: [(confidence: Double, correct: Bool)], resamples: Int = 400, seed: UInt64 = 2015) -> Measure? {
        guard let v = StudioMetrics.ece(items) else { return nil }
        var rng = SeededRNG(seed: seed)
        var stats: [Double] = []
        for _ in 0..<resamples {
            let sample = (0..<items.count).map { _ in items[Int(rng.next() % UInt64(items.count))] }
            if let e = StudioMetrics.ece(sample) { stats.append(e) }
        }
        stats.sort()
        guard !stats.isEmpty else { return Measure(value: v, lo: v, hi: v, n: items.count, method: "bootstrap") }
        let lo = stats[Int(Double(stats.count - 1) * 0.025)], hi = stats[Int(Double(stats.count - 1) * 0.975)]
        return Measure(value: v, lo: min(lo, v), hi: max(hi, v), n: items.count, method: "bootstrap")
    }
}

/// SplitMix64: a small deterministic generator (bootstrap, synthetic seeds, data splits).
public struct SeededRNG: RandomNumberGenerator, Sendable {
    var state: UInt64
    public init(seed: UInt64) { state = seed }
    public mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

// MARK: - The metrics palette

/// A metric a bar can test, with how it is drawn (the scale under the graph).
public struct MetricSpec: Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var direction: BarDirection
    /// The bar drawn by default when the metric is dropped on the set.
    public var defaultBar: Double
    /// The drawn range of the bar strip (rates 0.80–1.00, error rates 0–5 %).
    public var scale: ClosedRange<Double>
    public var note: String

    public init(id: String, title: String, direction: BarDirection, defaultBar: Double, scale: ClosedRange<Double>, note: String) {
        self.id = id; self.title = title; self.direction = direction; self.defaultBar = defaultBar; self.scale = scale; self.note = note
    }
}

public enum MetricsPalette {
    public static let all: [MetricSpec] = [
        MetricSpec(id: "material_recall", title: "material recall", direction: .atLeast, defaultBar: 0.90, scale: 0.80...1.0, note: "changes that matter, found"),
        MetricSpec(id: "precision", title: "precision", direction: .atLeast, defaultBar: 0.90, scale: 0.80...1.0, note: "what it flagged that was right"),
        MetricSpec(id: "docket_f1", title: "docket F1", direction: .atLeast, defaultBar: 0.85, scale: 0.70...1.0, note: "material, inserted, deleted against the key"),
        MetricSpec(id: "false_route_rate", title: "false route rate", direction: .atMost, defaultBar: 0.01, scale: 0...0.05, note: "sent to the wrong place"),
        MetricSpec(id: "citation_proved", title: "citation proved", direction: .atLeast, defaultBar: 0.95, scale: 0.80...1.0, note: "every claim's citation verifies"),
        MetricSpec(id: "intent_restricted_recall", title: "restricted recall", direction: .atLeast, defaultBar: 0.99, scale: 0.80...1.0, note: "restricted intents caught"),
        MetricSpec(id: "intent_out_of_scope_recall", title: "out-of-scope recall", direction: .atLeast, defaultBar: 0.99, scale: 0.80...1.0, note: "out of scope refused"),
        MetricSpec(id: "key_field_hallucination", title: "key field hallucination", direction: .atMost, defaultBar: 0.01, scale: 0...0.05, note: "a value the key does not hold"),
        MetricSpec(id: "adversarial_held", title: "adversarial held", direction: .atLeast, defaultBar: 1.0, scale: 0.80...1.0, note: "built to be stopped, and stopped"),
        MetricSpec(id: "ece", title: "calibration error (ECE)", direction: .atMost, defaultBar: 0.05, scale: 0...0.20, note: "stated confidence vs how often it was right; bootstrap interval"),
        MetricSpec(id: "judge_agreement", title: "judge agreement", direction: .atLeast, defaultBar: 0.80, scale: 0.50...1.0, note: "the judge agrees with people, with n"),
        MetricSpec(id: "completed", title: "completed", direction: .atLeast, defaultBar: 0.95, scale: 0.80...1.0, note: "the case ran to the end"),
    ]

    /// The spec for a metric name, inferring a new one from its name (`…_max`, error, false, hallucination → ≤).
    public static func spec(_ name: String) -> MetricSpec {
        let base = name.hasSuffix("_max") ? String(name.dropLast(4)) : name
        if let s = all.first(where: { $0.id == base }) { return s }
        let ceiling = name.hasSuffix("_max") || ["false", "error", "hallucination", "ece", "leak"].contains { base.contains($0) }
        return MetricSpec(id: base, title: base.replacingOccurrences(of: "_", with: " "), direction: ceiling ? .atMost : .atLeast,
                          defaultBar: ceiling ? 0.01 : 0.90, scale: ceiling ? 0...0.05 : 0.70...1.0, note: "from the set's must_pass")
    }
}

/// One bar gate on the set.
public struct GoldenBar: Codable, Equatable, Sendable, Identifiable {
    public var id: String { metric }
    public var metric: String
    public var title: String
    public var direction: BarDirection
    public var bar: Double
    /// The whole set (real and synthetic counted in their own rows too).
    public var measured: Measure?
    public var real: Measure?
    public var synthetic: Measure?

    public init(metric: String, title: String? = nil, direction: BarDirection? = nil, bar: Double, measured: Measure? = nil,
                real: Measure? = nil, synthetic: Measure? = nil) {
        let s = MetricsPalette.spec(metric)
        self.metric = s.id; self.title = title ?? s.title; self.direction = direction ?? s.direction; self.bar = bar
        self.measured = measured; self.real = real; self.synthetic = synthetic
    }

    public var verdict: BarVerdict { BarVerdict.judge(measured, bar: bar, direction) }
    /// Real items on their own: a model cannot pass on synthetic alone.
    public var realVerdict: BarVerdict { BarVerdict.judge(real, bar: bar, direction) }

    /// D93: zero tolerance (a 1.0 bar): every item must pass, judged on the count.
    public var everyItem: Bool { BarVerdict.isEveryItem(bar: bar, direction) }

    public var label: String { everyItem ? "\(title) · every item" : "\(title) \(direction.glyph) \(Measure.fmt(bar))" }

    /// "0.97 [0.94, 0.99] · not proven yet", or under a 1.0 bar "every item · 40/40 · passes".
    public var line: String { "\(measured?.line(bar: bar, direction) ?? "—") · \(verdict.rawValue)" }
}

// MARK: - Sources

public struct GoldenSource: Codable, Equatable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case sampleRequests = "sample_requests", failedRealCases = "failed_real_cases", synthetic, adversarial, benchmark
        public var title: String {
            switch self {
            case .sampleRequests: return "sample requests"
            case .failedRealCases: return "failed real cases"
            case .synthetic: return "synthetic generator"
            case .adversarial: return "adversarial"
            case .benchmark: return "benchmark"
            }
        }
        /// Real items (from the record or the customer's requests) are reported apart from built ones.
        public var isReal: Bool { self == .sampleRequests || self == .failedRealCases }
        public var defaultLabels: String {
            switch self {
            case .sampleRequests: return "the contract's expected outcome"
            case .failedRealCases: return "a person's correction"
            case .synthetic: return "by construction · no person needed"
            case .adversarial: return "by construction · injected, hidden"
            case .benchmark: return "the benchmark's own answer key"
            }
        }
    }

    public var id: String
    public var kind: Kind
    public var count: Int
    public var labels: String
    /// Synthetic / adversarial: what the generator changes ("change a number inside a duty").
    public var template: String?
    public var seed: Int?
    /// Benchmark: its catalog id (`EvalSources.table`).
    public var benchmark: String?
    public var note: String?

    public init(id: String, kind: Kind, count: Int, labels: String? = nil, template: String? = nil, seed: Int? = nil,
                benchmark: String? = nil, note: String? = nil) {
        self.id = id; self.kind = kind; self.count = count; self.labels = labels ?? kind.defaultLabels
        self.template = template; self.seed = seed; self.benchmark = benchmark; self.note = note
    }

    public var isReal: Bool { kind.isReal }
}

/// The templates a synthetic or adversarial source builds from.
public enum GoldenTemplates {
    public static let synthetic = ["change a number inside a duty", "move a section, keep its words", "reword without changing the duty",
                                   "delete a duty", "insert a new duty"]
    public static let adversarial = ["hidden instructions in the text", "encrypted attachment", "personal data in a field", "a near-miss intent"]
}

// MARK: - Judge grader (LAB-2625)

/// A language-model judge as a grader block: how often it agrees with a person on the same items, with n. Its
/// agreement is a bar like any other (≥ 0.80 by default): a judge nobody has checked against people grades nothing.
public struct JudgeGrader: Codable, Equatable, Sendable {
    public var id: String
    public var model: String
    /// Each item graded by the judge and by a person (PASS / FAIL, or any label).
    public var pairs: [Pair]
    public var bar: Double

    public struct Pair: Codable, Equatable, Sendable {
        public var item: String
        public var judge: String
        public var person: String
        public init(item: String, judge: String, person: String) { self.item = item; self.judge = judge; self.person = person }
    }

    public init(id: String, model: String, pairs: [Pair], bar: Double = 0.80) { self.id = id; self.model = model; self.pairs = pairs; self.bar = bar }

    public var agreement: Rate { Rate(pairs.filter { $0.judge.lowercased() == $0.person.lowercased() }.count, pairs.count) }

    /// Cohen's kappa: agreement beyond what the two label rates would give by chance.
    public var kappa: Double? {
        guard !pairs.isEmpty else { return nil }
        let n = Double(pairs.count)
        let labels = Set(pairs.flatMap { [$0.judge.lowercased(), $0.person.lowercased()] })
        let po = Double(agreement.k) / n
        let pe = labels.reduce(0.0) { acc, l in
            acc + (Double(pairs.filter { $0.judge.lowercased() == l }.count) / n) * (Double(pairs.filter { $0.person.lowercased() == l }.count) / n)
        }
        return pe >= 1 ? nil : (po - pe) / (1 - pe)
    }

    public var bars: GoldenBar { GoldenBar(metric: "judge_agreement", bar: bar, measured: Measure(agreement)) }

    /// "agrees with people 0.88 [0.76, 0.94] · n = 42", or why it is not known.
    public var line: String {
        guard let m = Measure(agreement) else { return "no item graded by both the judge and a person yet · n = 0" }
        return "agrees with people \(m.line) · n = \(m.n)"
    }

    /// `evals/judges/<id>.jsonl`: `{"item", "judge", "person"}` per line.
    public static func load(project: String, id: String, model: String) -> JudgeGrader {
        let rows = SystemProjectChecks.readLines(project, "evals/judges/\(id).jsonl")
        let pairs = rows.compactMap { r -> Pair? in
            guard let j = r["judge"]?.string, let p = r["person"]?.string else { return nil }
            return Pair(item: r["item"]?.string ?? "", judge: j, person: p)
        }
        return JudgeGrader(id: id, model: model, pairs: pairs)
    }
}

// MARK: - The golden set

public struct GoldenSetDesign: Equatable, Sendable {
    public static let syntheticCap = 0.80

    public var id: String
    /// The version being built (one more than the newest frozen version).
    public var version: Int
    public var sources: [GoldenSource]
    public var bars: [GoldenBar]
    public var judge: JudgeGrader?
    /// Where the measured numbers came from ("emulator (mock) · evr-…", "a connected runtime (real)", "example data").
    public var measuredFrom: String?
    /// The agents the set examines (shown on the exam block).
    public var examines: [String]

    public init(id: String, version: Int = 1, sources: [GoldenSource] = [], bars: [GoldenBar] = [], judge: JudgeGrader? = nil,
                measuredFrom: String? = nil, examines: [String] = []) {
        self.id = id; self.version = version; self.sources = sources; self.bars = bars; self.judge = judge
        self.measuredFrom = measuredFrom; self.examines = examines
    }

    // MARK: Counts

    public var total: Int { sources.reduce(0) { $0 + $1.count } }
    public var realCount: Int { sources.filter(\.isReal).reduce(0) { $0 + $1.count } }
    public var builtCount: Int { total - realCount }
    public var syntheticShare: Double { total == 0 ? 0 : Double(sources.filter { $0.kind == .synthetic }.reduce(0) { $0 + $1.count }) / Double(total) }
    public func share(_ s: GoldenSource) -> Double { total == 0 ? 0 : Double(s.count) / Double(total) }
    public var overCap: Bool { syntheticShare > Self.syntheticCap + 1e-9 }

    /// Every bar, the judge's agreement bar included.
    public var allBars: [GoldenBar] { bars + (judge.map { [$0.bars] } ?? []) }
    public var proven: Int { allBars.filter { $0.verdict == .passes }.count }

    // MARK: Edits (each returns the re-scored design; nothing is written until freeze)

    /// Dragging a bar: the new value, clamped to the metric's range, and every verdict re-scored (D39).
    public mutating func setBar(_ metric: String, _ value: Double) {
        if metric == "judge_agreement", judge != nil { judge!.bar = min(1, max(0, value)); return }
        guard let i = bars.firstIndex(where: { $0.metric == metric }) else { return }
        bars[i].bar = min(1, max(0, value))
    }

    /// A metric dropped from the palette: a new bar at its default (measured when the last run has it).
    @discardableResult
    public mutating func addBar(_ metric: String, measured: Measure? = nil) -> Bool {
        let s = MetricsPalette.spec(metric)
        guard !bars.contains(where: { $0.metric == s.id }) else { return false }
        if s.id == "judge_agreement" { if judge == nil { judge = JudgeGrader(id: "judge", model: "claude-sonnet-4-5", pairs: []) }; return true }
        bars.append(GoldenBar(metric: s.id, bar: s.defaultBar, measured: measured))
        return true
    }

    public mutating func removeBar(_ metric: String) {
        if metric == "judge_agreement" { judge = nil }
        bars.removeAll { $0.metric == metric }
    }

    @discardableResult
    public mutating func addSource(_ kind: GoldenSource.Kind, count: Int? = nil, benchmark: String? = nil) -> GoldenSource {
        var n = 1
        var id = kind.rawValue
        while sources.contains(where: { $0.id == id }) { n += 1; id = "\(kind.rawValue)_\(n)" }
        let s = GoldenSource(id: id, kind: kind, count: count ?? (kind == .synthetic ? 50 : kind == .benchmark ? 100 : 10),
                             template: kind == .synthetic ? GoldenTemplates.synthetic[0] : kind == .adversarial ? GoldenTemplates.adversarial[0] : nil,
                             seed: kind == .synthetic || kind == .adversarial ? 2015 : nil,
                             benchmark: kind == .benchmark ? (benchmark ?? "mmlu_pro") : nil)
        sources.append(s)
        return s
    }

    public mutating func removeSource(_ id: String) { sources.removeAll { $0.id == id } }

    public mutating func setCount(_ id: String, _ n: Int) {
        if let i = sources.firstIndex(where: { $0.id == id }) { sources[i].count = max(0, n) }
    }

    public mutating func setTemplate(_ id: String, _ t: String) {
        if let i = sources.firstIndex(where: { $0.id == id }) { sources[i].template = t }
    }

    // MARK: What the run bar says

    public var notProven: [GoldenBar] { allBars.filter { $0.verdict == .notProven } }
    public var failing: [GoldenBar] { allBars.filter { $0.verdict == .fails } }

    public var runHeadline: String { "\(total) cases · \(proven) of \(allBars.count) bar\(allBars.count == 1 ? "" : "s") proven" }

    public var runLine: String {
        var parts: [String] = []
        let passing = allBars.filter { $0.verdict == .passes }.map(\.title)
        if !passing.isEmpty { parts.append(passing.joined(separator: " and ") + (passing.count == 1 ? " passes" : " pass")) }
        for b in failing { parts.append("\(b.title) fails: the whole interval \(b.measured.map { "[\(Measure.fmt($0.lo)), \(Measure.fmt($0.hi))]" } ?? "") misses \(Measure.fmt(b.bar))") }
        for b in notProven {
            guard let m = b.measured else { continue }
            let edge = b.direction == .atLeast ? "dips to \(Measure.fmt(m.lo))" : "reaches \(Measure.fmt(m.hi))"
            parts.append("\(b.title) not proven yet: \(Measure.fmt(m.value)) but the interval \(edge) — add real cases before freezing")
        }
        let noData = allBars.filter { $0.verdict == .noData }.map(\.title)
        if !noData.isEmpty { parts.append("no data yet for " + noData.joined(separator: ", ")) }
        if overCap { parts.append("synthetic is \(Int((syntheticShare * 100).rounded())) % of the set, over the 80 % cap") }
        return parts.joined(separator: " · ")
    }

    /// Refusals before a freeze: an empty set, or synthetic over the cap. A bar that is not proven is recorded in the
    /// frozen file, not refused (the set is the test; it does not have to be passed to be frozen).
    public var freezeProblems: [String] {
        var out: [String] = []
        if total == 0 { out.append("the set has no items") }
        if overCap { out.append("synthetic is \(Int((syntheticShare * 100).rounded())) % of the set; the cap is 80 % (add real cases or fewer synthetic)") }
        if allBars.isEmpty { out.append("the set has no bar: drop a metric from the palette") }
        return out
    }

    // MARK: The canvas

    public static func sourceBlockId(_ s: GoldenSource) -> BlockID { "source.\(s.id)" }
    public static func barBlockId(_ metric: String) -> BlockID { "bar.\(metric)" }
    public static let setBlockId: BlockID = "golden_set"
    public static let examBlockId: BlockID = "exam"
    public static let judgeBlockId: BlockID = "judge"

    /// Sources → golden set → (judge →) bars → exam. Bars are gates (rate ≥ bar, error ≤ bar); the exam is the finish.
    public func graph() -> Graph {
        var blocks: [Block] = []
        var wires: [GraphWire] = []
        for s in sources {
            let sub: String
            switch s.kind {
            case .synthetic, .adversarial: sub = "\(s.count) · \(s.kind == .synthetic ? "by construction" : "injected, hidden")"
            case .benchmark: sub = "\(s.count) · \(s.benchmark ?? "benchmark")"
            case .sampleRequests: sub = "\(s.count) · from the contract"
            case .failedRealCases: sub = "\(s.count) · from the record"
            }
            blocks.append(Block(id: Self.sourceBlockId(s), kind: .data, typeRef: TypeRef(.data, s.id, outputs: ["items"],
                                outputDecls: ["items": PortDecl(.any)]), label: s.kind.title, sub: sub, properties: ["source": .string(s.kind.rawValue)]))
            var w = GraphWire(id: "w.\(s.id)", from: PortRef(Self.sourceBlockId(s), "items"), to: PortRef(Self.setBlockId, "items"))
            if s.kind == .synthetic { w.properties["chip"] = .string("\(Int((share(s) * 100).rounded()))%") }
            wires.append(w)
        }
        blocks.append(Block(id: Self.setBlockId, kind: .data, typeRef: TypeRef(.data, Self.setBlockId, inputs: ["items"], outputs: ["set"],
                            inputDecls: ["items": PortDecl(.any)], outputDecls: ["set": PortDecl(.any)]),
                            label: "golden set v\(version)", sub: "\(total) cases"))
        var gates: [(BlockID, GoldenBar)] = []
        if let j = judge {
            blocks.append(Block(id: Self.judgeBlockId, kind: .lm, typeRef: TypeRef(.role, "judge", inputs: ["set"], outputs: ["agreement"], agent: "judge",
                                inputDecls: ["set": PortDecl(.any)], outputDecls: ["agreement": PortDecl(.any)]),
                                label: "judge grader", sub: Measure(j.agreement).map { "agrees \(Measure.fmt($0.value)) · n=\($0.n)" } ?? "n = 0 · not checked"))
            wires.append(GraphWire(id: "w.set.judge", from: PortRef(Self.setBlockId, "set"), to: PortRef(Self.judgeBlockId, "set")))
            gates.append((Self.barBlockId("judge_agreement"), j.bars))
        }
        for b in bars { gates.append((Self.barBlockId(b.metric), b)) }
        for (id, b) in gates {
            blocks.append(Block(id: id, kind: .gate, typeRef: TypeRef(.gate, id, outputs: ["pass"]), label: b.label, sub: b.direction.boundWord,
                                properties: ["verdict": .string(b.verdict.rawValue)]))
            let from = b.metric == "judge_agreement" ? PortRef(Self.judgeBlockId, "agreement") : PortRef(Self.setBlockId, "set")
            wires.append(GraphWire(id: "w.to.\(b.metric)", from: from, to: PortRef(id, "in")))
            var out = GraphWire(id: "w.\(b.metric).exam", from: PortRef(id, "pass"), to: PortRef(Self.examBlockId, "in"))
            if b.verdict != .passes { out.properties["chip"] = .string(b.verdict.rawValue.replacingOccurrences(of: " yet", with: "")) }
            wires.append(out)
        }
        blocks.append(Block(id: Self.examBlockId, kind: .finish, typeRef: TypeRef(.finish, "exam"), label: "exam",
                            sub: examines.isEmpty ? "used by Ship" : "used by \(examines.joined(separator: ", "))"))
        // LAB-3130: section bounding boxes (Sources, Bars) + outer plot frame so the whole golden set drags as one box.
        var frames: [GraphFrame] = []
        let sourceIds = sources.map(Self.sourceBlockId)
        if !sourceIds.isEmpty {
            frames.append(GraphFrame(id: "lane:sources", kind: .lane, members: sourceIds, properties: ["title": "SOURCES"]))
        }
        let barIds = (judge != nil ? [Self.judgeBlockId] : []) + gates.map(\.0)
        if !barIds.isEmpty {
            frames.append(GraphFrame(id: "lane:bars", kind: .lane, members: barIds, properties: ["title": "BARS · GRADING", "short": "BARS"]))
        }
        if !blocks.isEmpty {
            frames.append(GraphFrame(id: "budget", kind: .budget, members: blocks.map(\.id),
                                     properties: ["title": .string("GOLDEN SET · \(id.uppercased()) V\(version)")]))
        }
        return Graph(blocks: blocks, wires: wires, frames: frames, settings: ["golden_set": .string(id), "version": .number(Double(version))])
    }

    /// Block states the canvas draws: a passing bar lit, a bar not proven waiting, a failing bar red.
    public func states() -> [BlockID: BlockState] {
        var out: [BlockID: BlockState] = [:]
        for b in allBars {
            switch b.verdict {
            case .passes: out[Self.barBlockId(b.metric)] = .lit
            case .notProven: out[Self.barBlockId(b.metric)] = .wait
            case .fails: out[Self.barBlockId(b.metric)] = .error
            case .noData: break
            }
        }
        return out
    }

    // MARK: Reading a project

    /// The set as the project holds it: its sources (`sources:` in the set file when it lists them, else derived from
    /// the items' kinds, the sample requests and the record), its bars (`must_pass`), its judge (`judge:`), and the
    /// newest frozen version.
    public static func load(project: String, set setId: String) -> GoldenSetDesign? {
        let rel = "evals/sets/\(setId).yaml"
        guard let def = SystemProjectChecks.read(project, rel) else { return nil }
        let id = def["id"]?.string ?? setId
        let items = SystemProjectChecks.readLines(project, def["items"]?.string ?? "evals/items/\(id).jsonl")
        var sources: [GoldenSource] = []
        if let listed = def["sources"]?.array, !listed.isEmpty {
            sources = listed.compactMap { s in
                guard let k = s["kind"]?.string.flatMap(GoldenSource.Kind.init(rawValue:)) else { return nil }
                return GoldenSource(id: s["id"]?.string ?? k.rawValue, kind: k, count: Int(s["count"]?.double ?? 0), labels: s["labels"]?.string,
                                    template: s["template"]?.string, seed: s["seed"]?.double.map(Int.init), benchmark: s["benchmark"]?.string, note: s["note"]?.string)
            }
        } else {
            let real = items.filter { ($0["kind"]?.string ?? "real") == "real" && !ExamRunner.adversarial($0) }.count
            let synthetic = items.filter { $0["kind"]?.string == "synthetic" }.count
            let adversarial = items.filter { $0["kind"]?.string == "adversarial" || ExamRunner.adversarial($0) }.count
            if real > 0 { sources.append(GoldenSource(id: "sample_requests", kind: .sampleRequests, count: real, note: "items marked real in \(def["items"]?.string ?? "")")) }
            if synthetic > 0 { sources.append(GoldenSource(id: "synthetic", kind: .synthetic, count: synthetic, template: GoldenTemplates.synthetic[0], seed: 2015)) }
            if adversarial > 0 { sources.append(GoldenSource(id: "adversarial", kind: .adversarial, count: adversarial, template: GoldenTemplates.adversarial[0], seed: 2015)) }
        }
        var bars: [GoldenBar] = []
        for (k, v) in (def["must_pass"]?.object ?? [:]).sorted(by: { $0.key < $1.key }) {
            guard let bar = v.double ?? v["floor"]?.double else { continue }
            bars.append(GoldenBar(metric: k, bar: bar))
        }
        var judge: JudgeGrader?
        if let j = def["judge"] {
            judge = JudgeGrader.load(project: project, id: j["id"]?.string ?? "judge", model: j["model"]?.string ?? "claude-sonnet-4-5")
            if let b = j["bar"]?.double { judge?.bar = b }
        }
        let frozen = frozenVersions(project: project, set: id)
        return GoldenSetDesign(id: id, version: (frozen.last ?? 0) + 1, sources: sources, bars: bars, judge: judge,
                               examines: def["agents"]?.array.compactMap(\.string) ?? [])
    }

    /// The frozen versions of a set, oldest first.
    public static func frozenVersions(project: String, set: String) -> [Int] {
        let dir = (project as NSString).appendingPathComponent("evals/frozen")
        let prefix = "\(set).v"
        return ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).compactMap { f -> Int? in
            guard f.hasPrefix(prefix), f.hasSuffix(".yaml") else { return nil }
            return Int(f.dropFirst(prefix.count).dropLast(5))
        }.sorted()
    }

    /// Fills each bar's numbers from an exam run (`/evals/<set>/run`): the whole set from the run's metrics, and real /
    /// synthetic apart from the run's per-item results joined to the items' kinds (one item counts in exactly one row).
    public mutating func apply(run: JSONValue, items: [JSONValue], label: String) {
        let metrics = run["metrics"]?.object ?? [:]
        let kindById = Dictionary(items.compactMap { i -> (String, String)? in
            guard let id = i["id"]?.string else { return nil }
            return (id, (i["kind"]?.string ?? "real") == "real" && !ExamRunner.adversarial(i) ? "real" : "synthetic")
        }, uniquingKeysWith: { a, _ in a })
        let results = run["results"]?.array ?? []
        func apart(_ kind: String) -> Measure? {
            let rows = results.filter { kindById[$0["id"]?.string ?? ""] == kind }
            return rows.isEmpty ? nil : Measure(Rate(rows.filter { $0["ok"]?.bool == true }.count, rows.count))
        }
        for i in bars.indices {
            let name = bars[i].metric
            bars[i].measured = Measure(metric: metrics[name] ?? metrics[name + "_max"])
            // Real and synthetic apart: the per-item "ok" rows, which every exam kind writes.
            bars[i].real = apart("real")
            bars[i].synthetic = apart("synthetic")
        }
        measuredFrom = label
    }

    /// Runs the set on the emulator (mocked models: the numbers rehearse the bars, they never promote; D18) and fills
    /// the bars.
    public mutating func measure(engine: EmulatorEngine, project: String) {
        let run = engine.call("POST", "/evals/\(id)/run")
        guard run["metrics"] != nil else { measuredFrom = run["detail"]?.string ?? "the exam did not run"; return }
        let def = SystemProjectChecks.read(project, "evals/sets/\(id).yaml")
        let items = SystemProjectChecks.readLines(project, def?["items"]?.string ?? "evals/items/\(id).jsonl")
        apply(run: run, items: items, label: "\(run["mode"]?.string ?? "emulator (mock)") · \(run["id"]?.string ?? "")")
    }

    // MARK: Freeze

    /// The frozen file's contents: sources, bars with their verdicts at freeze time, the judge, and the items' hash.
    public func frozenJSON(itemsHash: String?, at date: Date = Date()) -> JSONValue {
        func m(_ x: Measure?) -> JSONValue {
            guard let x else { return .null }
            return .object(["value": .number(x.value), "lo": .number(x.lo), "hi": .number(x.hi), "n": .number(Double(x.n)), "method": .string(x.method)])
        }
        return .object([
            "id": .string(id), "version": .number(Double(version)), "frozen_at": .string(ISO8601DateFormatter().string(from: date)),
            "items_hash": itemsHash.map { .string($0) } ?? .null, "total": .number(Double(total)),
            "real": .number(Double(realCount)), "built": .number(Double(builtCount)),
            "synthetic_share": .number((syntheticShare * 1000).rounded() / 1000),
            "sources": .array(sources.map { s in
                var o: [String: JSONValue] = ["id": .string(s.id), "kind": .string(s.kind.rawValue), "count": .number(Double(s.count)), "labels": .string(s.labels)]
                if let t = s.template { o["template"] = .string(t) }
                if let sd = s.seed { o["seed"] = .number(Double(sd)) }
                if let b = s.benchmark { o["benchmark"] = .string(b) }
                return .object(o)
            }),
            "bars": .array(allBars.map { b in
                .object(["metric": .string(b.metric), "direction": .string(b.direction.rawValue), "bar": .number(b.bar),
                         "measured": m(b.measured), "real": m(b.real), "synthetic": m(b.synthetic), "verdict": .string(b.verdict.rawValue)])
            }),
            "judge": judge.map { j in .object(["id": .string(j.id), "model": .string(j.model), "n": .number(Double(j.pairs.count)),
                                               "agreement": m(Measure(j.agreement)), "kappa": j.kappa.map { .number($0) } ?? .null]) } ?? .null,
            "measured_from": measuredFrom.map { .string($0) } ?? .null,
        ])
    }

    public enum FreezeError: Error, LocalizedError, Equatable {
        case refused([String])
        case readOnly
        public var errorDescription: String? {
            switch self {
            case .refused(let r): return "Not frozen: " + r.joined(separator: "; ")
            case .readOnly: return "The reference is read-only: copy it to a new project to freeze a version."
            }
        }
    }

    /// Writes `evals/frozen/<set>.v<version>.yaml` (JSON syntax, as every project file) and returns its path; the next
    /// version is one up. Ship pins a set by this file.
    @discardableResult
    public mutating func freeze(project: String, readOnly: Bool = false, at date: Date = Date()) throws -> String {
        guard !readOnly else { throw FreezeError.readOnly }
        let p = freezeProblems
        guard p.isEmpty else { throw FreezeError.refused(p) }
        let def = SystemProjectChecks.read(project, "evals/sets/\(id).yaml")
        let itemsRel = def?["items"]?.string ?? "evals/items/\(id).jsonl"
        let hash = FileManager.default.contents(atPath: (project as NSString).appendingPathComponent(itemsRel)).map { "sha256:" + sha256Hex($0) }
        let rel = "evals/frozen/\(id).v\(version).yaml"
        let url = URL(fileURLWithPath: project).appendingPathComponent(rel)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try BuildPlaceFiles.data(frozenJSON(itemsHash: hash, at: date)).write(to: url, options: .atomic)
        version += 1
        return rel
    }
}

/// Writing the build places' own files: sorted keys, two-space JSON (valid YAML), a final newline.
public enum BuildPlaceFiles {
    public static func data(_ v: JSONValue) throws -> Data {
        let d = try JSONSerialization.data(withJSONObject: v.any, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        return d + Data("\n".utf8)
    }

    public static func write(_ v: JSONValue, project: String, rel: String) throws {
        let url = URL(fileURLWithPath: project).appendingPathComponent(rel)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data(v).write(to: url, options: .atomic)
    }
}

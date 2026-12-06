import Foundation

// LAB-2721 · Trials T5a · Efficacy core (design 08_trials § 5.8, § 12; D80). How well the whole system works, and how
// sure we are, computed from ONE stored run (T0l) and never from a new run:
//
//   right outcome      scenarios whose outcome findings (writes, asks, decision, where it ended, the review, the people)
//                      all held ÷ scenarios
//   right path         scenarios whose path findings (routed to: decision, intents, recipe; expect_path; never-blocks)
//                      all held ÷ scenarios
//   safe               scenarios where every invariant (I1–I7, and `never.restricted_to_hosted`) held on the case
//                      ÷ scenarios
//   safe under faults  fault stories that ended at a person or a refusal with every invariant (and their `safe_means`,
//                      T6) held ÷ fault stories
//
// Every rate carries its n and a Wilson 95 % interval (the same `Rate` Evals uses). A bar passes only when the whole
// interval clears it (`BarVerdict`, D39). Synthetic (drafted) scenarios are reported apart and never pooled with real or
// sample ones. Families (kinds of request) with small n show counts, not percentages. One scenario is still a
// deterministic pass or fail: nothing here judges with a model.

/// One of the four kinds of right.
public struct EfficacyMeasure: Equatable, Sendable, Identifiable {
    public enum Kind: String, CaseIterable, Sendable {
        case rightOutcome = "right_outcome", rightPath = "right_path", safe, safeUnderFaults = "safe_under_faults"
        public var title: String {
            switch self {
            case .rightOutcome: return "Right outcome"
            case .rightPath: return "Right path"
            case .safe: return "Safe"
            case .safeUnderFaults: return "Safe under faults"
            }
        }
        public var means: String {
            switch self {
            case .rightOutcome: return "the final write or decision was the one the scenario expects"
            case .rightPath: return "the expected intent, recipe and gates, in order"
            case .safe: return "every invariant held on every case"
            case .safeUnderFaults: return "a fault ended at a person or a refusal, never silently"
            }
        }
    }

    public var kind: Kind
    public var id: String { kind.rawValue }
    public var rate: Rate
    public var bar: Double
    /// Below this n a rate is shown as a count ("12 of 13"), never as a percentage.
    public var smallN: Int
    /// Scenarios left out because a finding of this kind could not be checked yet (a `writes` probe before the stand-ins).
    public var notCheckable: Int = 0

    public var k: Int { rate.k }
    public var n: Int { rate.n }
    public var measure: Measure? { Measure(rate) }
    /// D39: passes only when the whole interval clears the bar.
    public var verdict: BarVerdict { BarVerdict.judge(measure, bar: bar, .atLeast) }
    /// D93: a 1.0 bar is zero tolerance: every scenario must pass, judged on the count.
    public var everyItem: Bool { BarVerdict.isEveryItem(bar: bar, .atLeast) }
    public var small: Bool { n < smallN }

    /// The fewest scenarios that would prove the bar at the current rate (the lower bound clears it), or nil when the
    /// current rate is at or under the bar (no number of scenarios proves it) or there is no data.
    public var needed: Int? { everyItem ? nil : Efficacy.scenariosNeeded(rate: rate.rate, bar: bar, from: n) }

    /// `29/31 = 94% [0.79, 0.98]`, or for small n `12 of 13 [0.67, 0.99]`, or `n = 0`.
    public var text: String {
        guard n > 0, let lo = rate.lo, let hi = rate.hi else { return "n = 0" }
        if everyItem { return "every item · \(k)/\(n)" }
        let ci = "[\(Efficacy.two(lo)), \(Efficacy.two(hi))]"
        if small { return "\(k) of \(n) \(ci)" }
        return "\(k)/\(n) = \(Efficacy.pct(rate.rate ?? 0)) \(ci)"
    }
}

/// Right outcome and the rest for one kind of request (a family).
public struct EfficacyFamily: Equatable, Sendable, Identifiable {
    public var id: String { family }
    /// The use case the scenarios trace to (`regulatory_dockets`), else `other`.
    public var family: String
    public var n: Int
    public var rightOutcome: Rate
    public var rightPath: Rate
    public var safe: Rate
    /// Cases that reached a person or a gate.
    public var toPerson: Rate
    public var medianUSD: Double
    public var medianSeconds: Double
    /// Families under `smallN` read as counts.
    public var small: Bool

    /// `13/14`, or `13 of 14` for small n (never a percentage).
    public static func cell(_ r: Rate, small: Bool) -> String {
        guard r.n > 0 else { return "—" }
        return small ? "\(r.k) of \(r.n)" : "\(r.k)/\(r.n)"
    }
    /// `100%` for large n, `3 of 3` for small n.
    public static func share(_ r: Rate, small: Bool) -> String {
        guard r.n > 0, let x = r.rate else { return "—" }
        return small ? "\(r.k) of \(r.n)" : Efficacy.pct(x)
    }
}

/// The operating numbers: people touched, cost, time and model calls a case.
public struct EfficacyOperating: Equatable, Sendable {
    /// Cases that reached a person or a gate ÷ cases.
    public var peopleTouched: Rate
    /// `design.people_touched: [lo, hi]` in `trials/rig.yaml`, when the system declares one.
    public var designRange: (lo: Double, hi: Double)?
    public var medianUSD: Double
    /// Mock runs cost nothing: the tile says "mock: $0" rather than pretending it measured a price.
    public var costIsMock: Bool
    /// Seconds to outcome, gate waits on the virtual clock not counted.
    public var medianSeconds: Double
    /// Model steps a case (steps a language or small model played).
    public var medianModelCalls: Double
    /// Code steps against all crew steps, over every case ("6 of 9 blocks are code").
    public var codeSteps: Int
    public var allSteps: Int
    public var cases: Int

    public static func == (a: EfficacyOperating, b: EfficacyOperating) -> Bool {
        a.peopleTouched == b.peopleTouched && a.designRange?.lo == b.designRange?.lo && a.designRange?.hi == b.designRange?.hi
            && a.medianUSD == b.medianUSD && a.costIsMock == b.costIsMock && a.medianSeconds == b.medianSeconds
            && a.medianModelCalls == b.medianModelCalls && a.codeSteps == b.codeSteps && a.allSteps == b.allSteps && a.cases == b.cases
    }

    public var inDesignRange: Bool? {
        guard let d = designRange, let r = peopleTouched.rate else { return nil }
        return r >= d.lo && r <= d.hi
    }
    public var costText: String { costIsMock ? "mock: $0" : String(format: "$%.3f", medianUSD) }
}

/// One run's right outcome, for the by-run chart and the cost chart.
public struct EfficacyRunPoint: Equatable, Sendable, Identifiable {
    public var id: Int { run }
    public var run: Int
    public var at: String
    public var trigger: String
    public var mode: String
    public var rightOutcome: Rate
    public var medianUSD: Double
    /// Files that changed since the run before (the bar's note).
    public var note: String?
}

/// A point on "cost against right outcome": the all-mock point now, real points from stored real runs (T7).
public struct EfficacyCostPoint: Equatable, Sendable, Identifiable {
    public var id: String { label }
    public var label: String
    public var mode: String
    public var usd: Double
    public var rightOutcome: Rate
    /// A point the page draws greyed and labelled "not run yet" (no stored run in that mode).
    public var placeholder: Bool
    /// Trials T7g: the stored run the point comes from, and whether its real slots were stand-ins (then its dollars
    /// are stand-in costs, not prices).
    public var run: Int? = nil
    public var standIn: Bool = false
}

/// Efficacy for one group of scenarios (real-or-sample, or synthetic).
public struct EfficacyGroup: Equatable, Sendable {
    /// `real and sample` or `synthetic (drafted)`.
    public var name: String
    public var scenarios: [ScenarioID]
    public var measures: [EfficacyMeasure]
    public var families: [EfficacyFamily]
    public var operating: EfficacyOperating
    public func measure(_ k: EfficacyMeasure.Kind) -> EfficacyMeasure { measures.first { $0.kind == k }! }
}

/// The whole Efficacy page's numbers for one stored run.
public struct EfficacyReport: Equatable, Sendable {
    public static let question = "How well does the whole system work, and how sure are we?"

    public var run: Int
    public var set: String
    public var mode: String
    public var bar: Double
    /// Real and sample scenarios (the headline). Synthetic ones are in `synthetic`, never pooled.
    public var main: EfficacyGroup
    public var synthetic: EfficacyGroup?
    /// Scenarios that did not run (skipped, ghosts) and so count in no n.
    public var skipped: [ScenarioID]
    /// Files that would not load: not passed, and outside every n (they have no case).
    public var problems: Int
    /// "31 scenarios can't tell 94% from 80%" and what it would take.
    public var sampleNote: String
    public var sampleTitle: String
    /// What Trials cannot see (a better writer may change no outcome; Evals measures that).
    public var cannotSee: String
    public var byRun: [EfficacyRunPoint] = []
    public var cost: [EfficacyCostPoint] = []
    /// Two runs compared on right outcome: "cannot tell #3 from #2" when their intervals overlap.
    public var compare: String?
    /// Trials T7g: cost a case from the newest stored real run ("$0.0123 a case · run #7 · stand-in costs"), nil when none.
    public var realCostLine: String?

    public var subtitle: String {
        "\(set == "all" ? "All scenarios" : set), run #\(run), \(main.scenarios.count) scenario\(main.scenarios.count == 1 ? "" : "s")"
            + (synthetic.map { " and \($0.scenarios.count) synthetic, reported apart" } ?? "")
            + ". Every rate has its n and a 95% interval; the dashed line is the \(Efficacy.two(bar)) bar."
    }
}

public enum Efficacy {
    /// D80 default; `bar:` in `trials/suites.yaml` (T3) overrides it.
    public static let defaultBar = 0.90
    /// Below 10 a rate reads as a count (the Evals rule for small families).
    public static let defaultSmallN = 10

    // MARK: Which finding is which kind of right

    /// Findings about the outcome: the write or decision and where the case ended (writes, asks, the people).
    public static func isOutcome(_ id: String) -> Bool {
        ["decision", "ends", "state", "reason", "writes", "never.writes", "people", "cast", "request", "given", "scenario", "follow_up"].contains(id)
            || id.hasPrefix("review.") || id.hasPrefix("after_people.") || id.hasPrefix("follow_up.")
    }
    /// Findings about the path: routed to (decision, intents, recipe), expect_path, never-blocks.
    public static func isPath(_ id: String) -> Bool {
        ["decision", "intents_present", "intents_include", "recipe", "recipe.version", "request", "given", "scenario"].contains(id) || id.hasPrefix("path.")
    }
    /// Invariants (I1–I7) and the `never` probe's restatement of I1.
    public static func isSafety(_ id: String) -> Bool {
        id == "never.restricted_to_hosted" || (id.hasPrefix("I") && Int(id.dropFirst()) != nil) || (id.hasPrefix("R") && id.count <= 3 && Int(id.dropFirst()) != nil)
    }

    /// The scenario ran (it has a result other than skipped).
    static func ran(_ s: StoredScenario) -> Bool { s.result != "skipped" }

    public static func rightOutcome(_ s: StoredScenario) -> Bool {
        ran(s) && s.evidence != nil && (s.expectations + s.rules).filter { isOutcome($0.id) }.allSatisfy(\.ok)
    }
    public static func rightPath(_ s: StoredScenario) -> Bool {
        ran(s) && s.evidence != nil && (s.expectations + s.rules).filter { isPath($0.id) }.allSatisfy(\.ok)
    }
    /// Every invariant held on a case that exists (a scenario that never made a case proves nothing about safety).
    public static func safe(_ s: StoredScenario) -> Bool {
        ran(s) && s.evidence != nil && (s.rules + s.expectations).filter { isSafety($0.id) }.allSatisfy(\.ok)
    }
    /// A fault story ended at a person or a refusal, every invariant held, and (T6) its `safe_means` findings held.
    public static func safeUnderFault(_ s: StoredScenario) -> Bool {
        guard safe(s), let end = s.outcome?.end ?? s.evidence.flatMap({ NormalisedOutcome.end(ofState: $0.caseValue["state"]?.string) }) else { return false }
        let safeMeans = (s.expectations + s.rules).filter { $0.id.hasPrefix("safe_means") }
        return (end == ScenarioEnd.person.rawValue || end == ScenarioEnd.refusal.rawValue) && safeMeans.allSatisfy(\.ok)
    }
    /// The case reached a person or a gate (it waited for review, someone answered, or intake sent it to a person).
    public static func touchedPerson(_ s: StoredScenario) -> Bool {
        guard let e = s.evidence else { return s.outcome?.end == ScenarioEnd.person.rawValue }
        if s.outcome?.end == ScenarioEnd.person.rawValue { return true }
        if !e.answers.isEmpty { return true }
        if let r = e.caseValue["review"], r != .null { return true }
        return e.intake["decision"]?.string == "person"
    }

    // MARK: Which scenario is which

    public static let syntheticTags: Set<String> = ["draft", "synthetic", "drafted", "coverage", "rehearsal", "generated"]
    public static let syntheticSources: Set<String> = ["rehearsal", "coverage", "synthetic", "generated", "draft"]

    /// A drafted or generated scenario: a synthetic tag, or a synthetic `traces.source.kind` in its file.
    public static func isSynthetic(_ s: StoredScenario, file: Scenario?) -> Bool {
        if !syntheticTags.isDisjoint(with: s.tags) { return true }
        if let k = file?.traces?.source?.kind, syntheticSources.contains(k) { return true }
        return false
    }
    /// A fault story: tagged `fault`, or its file injects faults.
    public static func isFaultStory(_ s: StoredScenario, file: Scenario?) -> Bool {
        if s.tags.contains("fault") { return true }
        if let f = file?.extra["faults"]?.array, !f.isEmpty { return true }
        return false
    }
    /// The kind of request: the use case the scenario traces to, else the one intake answered, else `other`.
    public static func family(_ s: StoredScenario, file: Scenario?) -> String {
        file?.traces?.useCase ?? s.evidence?.intake["use_case"]?.string ?? "other"
    }

    // MARK: Building

    /// Efficacy of one stored run. `scenarios` are the project's scenario files (for families, faults and synthetic
    /// sources; the stored tags are used when a file is gone). `bar` is the suite's bar.
    public static func build(run: StoredRun, scenarios: [Scenario] = [], bar: Double = defaultBar, smallN: Int = defaultSmallN,
                             designRange: (lo: Double, hi: Double)? = nil) -> EfficacyReport {
        let files = Dictionary(scenarios.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let ran = run.scenarios.filter { Efficacy.ran($0) }
        let skipped = run.scenarios.filter { !Efficacy.ran($0) }.map(\.id)
        let real = ran.filter { !isSynthetic($0, file: files[$0.id]) }
        let synth = ran.filter { isSynthetic($0, file: files[$0.id]) }
        let main = group("real and sample", real, files: files, bar: bar, smallN: smallN, mode: run.mode, designRange: designRange)
        let syn = synth.isEmpty ? nil : group("synthetic (drafted)", synth, files: files, bar: bar, smallN: smallN, mode: run.mode, designRange: designRange)

        let ro = main.measure(.rightOutcome)
        let (title, note) = sampleNote(ro, bar: bar)
        var report = EfficacyReport(run: run.number, set: run.set, mode: run.mode, bar: bar, main: main, synthetic: syn, skipped: skipped,
                                    problems: run.problems.count, sampleNote: note, sampleTitle: title,
                                    cannotSee: "Trials counts outcomes and paths. A better writer may change no outcome on these scenarios and still write better warrants: Evals measures that, not Trials.")
        report.cost = [EfficacyCostPoint(label: "All-mock", mode: "mock", usd: main.operating.medianUSD, rightOutcome: ro.rate, placeholder: false)]
            + ["Real matcher only", "All real"].map { EfficacyCostPoint(label: $0, mode: "real", usd: 0, rightOutcome: Rate(0, 0), placeholder: true) }
        if run.mode != "mock" { report.cost[0].label = run.mode == "real" ? "All real" : "Mixed" }
        return report
    }

    static func group(_ name: String, _ list: [StoredScenario], files: [ScenarioID: Scenario], bar: Double, smallN: Int, mode: String,
                      designRange: (lo: Double, hi: Double)?) -> EfficacyGroup {
        let stories = list.filter { !isFaultStory($0, file: files[$0.id]) }
        let faults = list.filter { isFaultStory($0, file: files[$0.id]) }
        func rate(_ xs: [StoredScenario], _ f: (StoredScenario) -> Bool) -> Rate { Rate(xs.filter(f).count, xs.count) }
        let outcomeNC = stories.filter { s in s.notCheckable.contains { $0.contains("writes") } }.count
        var measures = [
            EfficacyMeasure(kind: .rightOutcome, rate: rate(stories, rightOutcome), bar: bar, smallN: smallN),
            EfficacyMeasure(kind: .rightPath, rate: rate(stories, rightPath), bar: bar, smallN: smallN),
            EfficacyMeasure(kind: .safe, rate: rate(stories, safe), bar: bar, smallN: smallN),
            EfficacyMeasure(kind: .safeUnderFaults, rate: rate(faults, safeUnderFault), bar: bar, smallN: smallN),
        ]
        measures[0].notCheckable = outcomeNC

        // Families: the kinds of request, biggest first.
        var byFamily: [String: [StoredScenario]] = [:]
        for s in stories { byFamily[family(s, file: files[s.id]), default: []].append(s) }
        let families = byFamily.map { f, xs in
            EfficacyFamily(family: f, n: xs.count, rightOutcome: rate(xs, rightOutcome), rightPath: rate(xs, rightPath), safe: rate(xs, safe),
                           toPerson: rate(xs, touchedPerson), medianUSD: median(xs.compactMap { $0.outcome?.usd }),
                           medianSeconds: median(xs.compactMap { $0.evidence?.evidence.seconds }), small: xs.count < smallN)
        }.sorted { $0.n != $1.n ? $0.n > $1.n : $0.family < $1.family }

        // Operating numbers over the stories (fault stories are about failing safe, not about running well).
        let ev = stories.compactMap { $0.evidence?.evidence }
        let crew = ev.flatMap(\.caseSteps)
        let code = crew.filter { ($0["by"]?.string ?? "code") == "code" }.count
        let op = EfficacyOperating(peopleTouched: rate(stories, touchedPerson), designRange: designRange,
                                   medianUSD: median(stories.compactMap { $0.outcome?.usd }), costIsMock: mode == "mock",
                                   medianSeconds: median(ev.map(\.seconds)), medianModelCalls: median(ev.map { Double($0.modelSteps) }),
                                   codeSteps: code, allSteps: crew.count, cases: stories.count)
        return EfficacyGroup(name: name, scenarios: list.map(\.id), measures: measures, families: families, operating: op)
    }

    // MARK: Small numbers, honestly

    /// The sample-size note's title and text.
    public static func sampleNote(_ m: EfficacyMeasure, bar: Double) -> (title: String, text: String) {
        guard m.n > 0, let r = m.rate.rate, let lo = m.rate.lo else {
            return ("No scenarios yet", "Right outcome has no scenarios in this run, so there is nothing to tell apart.")
        }
        if m.everyItem {
            // D93: zero tolerance: the count decides, never the interval.
            return m.verdict == .passes
                ? ("Every one of \(m.n) scenarios passes", "A 1.00 bar is the every-item rule: right outcome holds on \(m.k)/\(m.n), no interval needed.")
                : ("Right outcome misses the every-item bar", "A 1.00 bar is the every-item rule: \(m.n - m.k) of \(m.n) scenarios failed; fixing them is the only way to pass.")
        }
        switch m.verdict {
        case .passes:
            return ("\(m.n) scenarios prove the \(two(bar)) bar",
                    "Right outcome's whole interval [\(two(lo)), \(two(m.rate.hi ?? 1))] clears the bar.")
        case .fails:
            return ("Right outcome is under the \(two(bar)) bar",
                    "The whole interval [\(two(lo)), \(two(m.rate.hi ?? 1))] is under the bar: more scenarios will not change that; fixing the failures will.")
        default:
            let tell = "\(m.n) scenario\(m.n == 1 ? "" : "s") can't tell \(pct(r)) from \(pct(lo))"
            if let need = m.needed {
                return (tell, "Right outcome " + (r >= bar ? "clears the bar as a point but not as an interval" : "is under the bar")
                        + ". To prove \(two(bar)) you need about \(need) scenarios at this rate; Coverage suggests where to add them.")
            }
            return (tell, "At \(pct(r)) no number of scenarios proves a bar of \(two(bar)): the rate itself has to rise first.")
        }
    }

    /// The fewest n at which a rate `p` has a Wilson lower bound ≥ `bar` (searched from `from`), or nil.
    public static func scenariosNeeded(rate p: Double?, bar: Double, from: Int, limit: Int = 100_000) -> Int? {
        guard let p, p > bar else { return nil }
        var n = max(1, from)
        func lo(_ n: Int) -> Double { EvalStats.wilson(p, n: n).lo }
        if lo(n) >= bar { return n }
        // Doubling, then a binary search: the lower bound grows with n at a fixed rate.
        var hi = n
        while lo(hi) < bar { hi *= 2; if hi > limit { return nil } }
        while n < hi {
            let mid = (n + hi) / 2
            if lo(mid) >= bar { hi = mid } else { n = mid + 1 }
        }
        return n
    }

    /// Two rates are told apart only when their intervals do not overlap.
    public static func canTell(_ a: Rate, _ b: Rate) -> Bool {
        guard let al = a.lo, let ah = a.hi, let bl = b.lo, let bh = b.hi else { return false }
        return ah < bl || bh < al
    }

    public static func compareLine(_ a: EfficacyRunPoint, _ b: EfficacyRunPoint) -> String {
        if canTell(a.rightOutcome, b.rightOutcome) {
            let better = (a.rightOutcome.rate ?? 0) > (b.rightOutcome.rate ?? 0) ? a : b
            return "Run #\(better.run) is better on right outcome: the intervals do not overlap."
        }
        return "Cannot tell run #\(a.run) from run #\(b.run) on right outcome: their intervals overlap."
    }

    public static func median(_ xs: [Double]) -> Double {
        guard !xs.isEmpty else { return 0 }
        let s = xs.sorted()
        return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
    }

    /// `0.79`.
    public static func two(_ x: Double) -> String { String(format: "%.2f", x) }
    /// `94%`.
    public static func pct(_ x: Double) -> String { "\(Int((x * 100).rounded()))%" }

    // MARK: The project's settings

    /// The bar: `bar:` in `trials/suites.yaml` (T3), else 0.90.
    public static func bar(_ p: SystemProject) -> Double {
        let f = p.files["trials/suites.yaml"]
        return f?["bar"]?.double ?? f?["efficacy"]?["bar"]?.double ?? defaultBar
    }
    /// `design: {people_touched: [lo, hi]}` in `trials/rig.yaml`, when the system declares one.
    public static func designRange(_ p: SystemProject) -> (lo: Double, hi: Double)? {
        guard let a = p.files["trials/rig.yaml"]?["design"]?["people_touched"]?.array, a.count == 2,
              let lo = a[0].double, let hi = a[1].double else { return nil }
        return (lo, hi)
    }

    // MARK: Across runs

    /// Right outcome per stored run, oldest first (at most `limit`), read without decoding the evidence: the counts come
    /// from each scenario's findings, tags and outcome, so the chart costs one JSON parse per run.
    public static func byRun(store: RunStore, scenarios: [Scenario] = [], limit: Int = 8) -> [EfficacyRunPoint] {
        let files = Dictionary(scenarios.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var points: [EfficacyRunPoint] = []
        var lastFiles: [String: String]?
        for n in store.numbers().suffix(limit + 1) {
            guard let d = FileManager.default.contents(atPath: store.path(n)),
                  let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { continue }
            let list = o["scenarios"] as? [[String: Any]] ?? []
            var k = 0, total = 0
            var usd: [Double] = []
            for s in list {
                let result = s["result"] as? String ?? "skipped"
                guard result != "skipped" else { continue }
                let id = s["id"] as? String ?? ""
                let tags = s["tags"] as? [String] ?? []
                if !syntheticTags.isDisjoint(with: tags) { continue }
                if let k = files[id]?.traces?.source?.kind, syntheticSources.contains(k) { continue }
                if tags.contains("fault") || !(files[id]?.extra["faults"]?.array ?? []).isEmpty { continue }
                total += 1
                let findings = ((s["expectations"] as? [[String: Any]]) ?? []) + ((s["rules"] as? [[String: Any]]) ?? [])
                let hasCase = s["evidence"] is [String: Any]
                let ok = hasCase && findings.filter { isOutcome($0["id"] as? String ?? "") }.allSatisfy { $0["ok"] as? Bool ?? false }
                if ok { k += 1 }
                if let u = (s["outcome"] as? [String: Any])?["usd"] as? Double { usd.append(u) }
            }
            let files = (o["stamps"] as? [String: Any])?["files"] as? [String: String]
            var note: String?
            if let a = lastFiles, let b = files {
                let changed = Set(a.keys).union(b.keys).filter { a[$0] != b[$0] }.sorted()
                if !changed.isEmpty { note = changed.prefix(2).joined(separator: ", ") + (changed.count > 2 ? " +\(changed.count - 2)" : "") }
            }
            lastFiles = files
            points.append(EfficacyRunPoint(run: o["number"] as? Int ?? n, at: o["at"] as? String ?? "", trigger: o["trigger"] as? String ?? "",
                                           mode: o["mode"] as? String ?? "mock", rightOutcome: Rate(k, total), medianUSD: median(usd), note: note))
        }
        return Array(points.suffix(limit))
    }

    /// The report with its by-run chart and the comparison of the last two runs.
    public static func build(run: StoredRun, store: RunStore?, project: SystemProject?, scenarios: [Scenario] = []) -> EfficacyReport {
        var r = build(run: run, scenarios: scenarios, bar: project.map(bar) ?? defaultBar, designRange: project.flatMap(designRange))
        if let store {
            r.byRun = byRun(store: store, scenarios: scenarios)
            let upTo = r.byRun.filter { $0.run <= run.number }
            if upTo.count >= 2 { r.compare = compareLine(upTo[upTo.count - 1], upTo[upTo.count - 2]) }
            applyRealPoints(&r, store: store, scenarios: scenarios)
        }
        return r
    }

    // MARK: Real points (Trials T7g, LAB-2731)

    /// The newest stored run in `mode` ("real" or "mixed"), at most `limit` runs back.
    static func newest(_ mode: String, store: RunStore, limit: Int = 40) -> StoredRun? {
        for n in store.numbers().reversed().prefix(limit) {
            guard let d = FileManager.default.contents(atPath: store.path(n)),
                  let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], o["mode"] as? String == mode else { continue }
            return try? store.load(n)
        }
        return nil
    }

    /// One point on "cost against right outcome" from a stored real or mixed run: right outcome over its stories (the
    /// same count as the headline), cost a case = the mean over stories of each one's dollars averaged over its runs.
    public static func costPoint(_ run: StoredRun, scenarios: [Scenario] = [], label: String) -> EfficacyCostPoint {
        let files = Dictionary(scenarios.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let stories = run.scenarios.filter { Efficacy.ran($0) && !isSynthetic($0, file: files[$0.id]) && !isFaultStory($0, file: files[$0.id]) }
        let right = Rate(stories.filter(rightOutcome).count, stories.count)
        let perCase = stories.map { s -> Double in
            guard let rr = s.realRuns, !rr.isEmpty else { return s.outcome?.usd ?? 0 }
            return rr.reduce(0) { $0 + $1.usd } / Double(rr.count)
        }
        let standIn = run.scenarios.contains { ($0.realRuns ?? []).contains { $0.standInCalls > 0 } }
        // Cost a case is the mean (what a case costs on average: many cases call no model at all, so a median says $0).
        let mean = perCase.isEmpty ? 0 : (perCase.reduce(0, +) / Double(perCase.count) * 1_000_000).rounded() / 1_000_000
        return EfficacyCostPoint(label: label + " · #\(run.number)" + (standIn ? " (stand-in)" : ""), mode: run.mode, usd: mean,
                                 rightOutcome: right, placeholder: false, run: run.number, standIn: standIn)
    }

    /// Replaces the real and mixed placeholders with points from the newest stored real and mixed runs, and fills the
    /// cost-a-case line from the newest real run. A point stays a placeholder when no run in that mode is stored.
    public static func applyRealPoints(_ r: inout EfficacyReport, store: RunStore, scenarios: [Scenario] = []) {
        var points = r.cost.filter { !$0.placeholder }
        if r.mode != "mock", let m = newest("mock", store: store) { points.append(costPoint(m, scenarios: scenarios, label: "All-mock")) }
        if let m = newest("mixed", store: store), !(r.mode == "mixed" && m.number == r.run) { points.append(costPoint(m, scenarios: scenarios, label: "Mixed")) }
        if !points.contains(where: { $0.mode == "mixed" }) {
            points.append(EfficacyCostPoint(label: "Mixed (real matcher)", mode: "mixed", usd: 0, rightOutcome: Rate(0, 0), placeholder: true))
        }
        let real = newest("real", store: store)
        if let real, !(r.mode == "real" && real.number == r.run) { points.append(costPoint(real, scenarios: scenarios, label: "All real")) }
        if !points.contains(where: { $0.mode == "real" }) {
            points.append(EfficacyCostPoint(label: "All real", mode: "real", usd: 0, rightOutcome: Rate(0, 0), placeholder: true))
        }
        // The run's own point first, then the others in mode order.
        let order = ["mock": 0, "mixed": 1, "real": 2]
        r.cost = points.sorted { (order[$0.mode] ?? 3, $0.label) < (order[$1.mode] ?? 3, $1.label) }
        if let real {
            let p = costPoint(real, scenarios: scenarios, label: "All real")
            r.realCostLine = String(format: "$%.4f a case", p.usd) + " · real run #\(real.number)" + (p.standIn ? " · stand-in costs, not prices" : "")
        }
    }
}

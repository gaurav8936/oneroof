import Foundation

// LAB-2720 · Trials T4d · The sweep (design 08_trials § 5.11, § 13): the Regression set re-run at neighbouring values
// of one numeric setting, each run through a per-run `controls:` override (the scenario's own `controls:` still wins:
// it is the story's premise). Each value is one stored run (trigger `sweep KEY=v`, set `sweep`), so the columns can be
// opened on the Runs page. "A direction, not a proof; prove it in Evals."
//
// LAB-2759 (Trials T3c lane): settings beyond `controls:` sweep too, through the project itself (an in-memory copy with
// the value written into the file, as T4's preview does), not a per-run override:
//   • `intents.<id>.threshold` (also `intent.<id>.threshold`, `intake.intents.<id>.threshold`): one intent's own dial
//     in `intake/intents.json`, which the emulator's decider reads (`IntakeDecider.decide`: an intent's `threshold`
//     replaces the project's); the current value is the intent's own, else the floor it inherits;
//   • `FILE:key.path` (`agents/interpreter.yaml:confidence_floor`): any numeric setting in any project file. The sweep
//     runs it honestly, but only settings the emulator reads can move a column; a row of identical columns is the
//     sign that it does not (the line under the table says so).
// The Regression set comes from `suites.yaml` (`TrialSuites`, the set with id `regression`); the old flat lookup
// (`sets.regression`) never matched T3's list of sets and fell back to every story, faults included.

public struct ImpactSweep: Sendable {
    public struct Column: Equatable, Sendable, Identifiable {
        public var value: Double
        public var passed: Int
        public var total: Int
        /// Scenarios that ended with a person.
        public var people: Int
        public var usd: Double
        /// Against the run at the current value: scenarios now passing that failed there, and the other way.
        public var better: [ScenarioID]
        public var worse: [ScenarioID]
        /// Still passing, but the outcome differs from the current value's.
        public var changed: [ScenarioID]
        /// The stored run's number (nil with `store: false`).
        public var run: Int?
        public var seconds: Double
        public var isCurrent: Bool
        public var id: Double { value }
        public var right: String { "\(passed)/\(total) right" }
        public var peopleLine: String { "\(ImpactNet.pct(people, total)) to a person" }
    }

    public var key: String
    public var current: Double?
    public var set: String
    public var columns: [Column]
    public var seconds: Double
    /// LAB-2759: where the value goes (`controls` = a per-run override; else the file it is written into).
    public var via: String = "controls"
    public static let caveat = "A direction, not a proof: differences of one scenario are inside the noise; prove it in Evals."

    /// The column with the most right, nearest the current value on a tie.
    public var best: Column? {
        columns.max { a, b in (a.passed, -abs(a.value - (current ?? a.value))) < (b.passed, -abs(b.value - (current ?? b.value))) }
    }
    /// One line under the table: "Each column is the regression set re-run at that value, all-mock, 2.3 s in all. …"
    public var line: String {
        var s = "Each column is the \(set) re-run at that \(key), all-mock, \(String(format: "%.1f", seconds)) s in all."
        if via != "controls", columns.count > 1, columns.allSatisfy({ $0.better.isEmpty && $0.worse.isEmpty && $0.changed.isEmpty }) {
            s += " No column differs: the emulator may not read \(key) (\(via)), or no story is near it."
        }
        if let b = best, let c = columns.first(where: \.isCurrent), b.value != c.value, b.passed > c.passed {
            let gets = b.better.prefix(2).joined(separator: ", ")
            s += " \(JSONFieldDiff.num(b.value)) gets \(gets.isEmpty ? "more" : gets) right" + (b.worse.isEmpty ? " without breaking another." : ", but breaks \(b.worse.prefix(2).joined(separator: ", ")).")
        }
        return s + " " + Self.caveat
    }

    // MARK: Values and keys

    public struct SweepError: Error, LocalizedError, Equatable {
        public var message: String
        public init(_ m: String) { message = m }
        public var errorDescription: String? { message }
    }

    /// `a..b` (with `steps` values, both ends included), `a..b/step`, or `a,b,c`.
    public static func values(_ spec: String, steps: Int = 6) throws -> [Double] {
        let s = spec.trimmingCharacters(in: .whitespaces)
        if s.contains("..") {
            let parts = s.components(separatedBy: "..")
            guard parts.count == 2 else { throw SweepError("\(spec): write a..b, a..b/step or a,b,c") }
            var hiText = parts[1], step: Double?
            if let slash = hiText.firstIndex(of: "/") {
                step = Double(hiText[hiText.index(after: slash)...]); hiText = String(hiText[..<slash])
                guard let st = step, st > 0 else { throw SweepError("\(spec): the step after / must be a number above 0") }
            }
            guard let lo = Double(parts[0]), let hi = Double(hiText) else { throw SweepError("\(spec): a..b needs two numbers") }
            guard hi > lo else { throw SweepError("\(spec): the second number must be larger than the first") }
            var out: [Double] = []
            if let st = step {
                var v = lo
                while v <= hi + st / 1000 && out.count < 50 { out.append(round(v)); v += st }
            } else {
                guard steps >= 2 else { throw SweepError("--steps must be at least 2") }
                for i in 0..<steps { out.append(round(lo + (hi - lo) * Double(i) / Double(steps - 1))) }
            }
            return out
        }
        let list = s.split(separator: ",").map { Double($0.trimmingCharacters(in: .whitespaces)) }
        guard !list.isEmpty, list.allSatisfy({ $0 != nil }) else { throw SweepError("\(spec): write a..b, a..b/step or a,b,c") }
        return Array(Set(list.compactMap { $0 })).sorted()
    }

    static func round(_ v: Double) -> Double { (v * 10_000).rounded() / 10_000 }

    /// A sweepable key as the control defaults name it: `intake.threshold` and `intake.intent_threshold` are
    /// `intent_threshold`; `controls.x` is `x`; a dotted key reaches inside (`approval_limits.invoice_usd`).
    public static func controlKey(_ raw: String, project p: SystemProject) throws -> (key: String, current: Double) {
        var k = raw.trimmingCharacters(in: .whitespaces)
        let aliases = ["intake.threshold": "intent_threshold", "threshold": "intent_threshold", "intake.restricted_threshold": "restricted_threshold"]
        if let a = aliases[k] { k = a }
        for prefix in ["intake.controls.", "controls.", "intake."] where k.hasPrefix(prefix) { k = String(k.dropFirst(prefix.count)); break }
        let control = EmulatorEngine.defaultControl(p)
        let v = k.split(separator: ".").reduce(Optional(control)) { $0?[String($1)] }
        guard let cur = v, case .number(let d) = cur else {
            let numeric = control.object.filter { if case .number = $0.value { return true }; return false }.keys.sorted()
            throw SweepError("\(raw) is not a numeric control of \(p.name); sweepable: " + numeric.joined(separator: ", ")
                             + " (and dotted keys inside budgets and approval_limits)")
        }
        return (k, d)
    }

    /// LAB-2759 · What a sweep key names: a control (per-run override) or a setting in a file (written into a copy).
    public enum Setting: Equatable, Sendable {
        case control(key: String)
        /// `file`, the change to make for a value, shown as `label`.
        case intentThreshold(intent: String)
        case file(file: String, path: [String])

        public var file: String? {
            switch self {
            case .control: return nil
            case .intentThreshold: return "intake/intents.json"
            case .file(let f, _): return f
            }
        }
    }

    /// The setting a raw key names, its display key and its current value.
    public static func setting(_ raw: String, project p: SystemProject) throws -> (setting: Setting, key: String, current: Double) {
        let k = raw.trimmingCharacters(in: .whitespaces)
        if let colon = k.firstIndex(of: ":") {
            let file = String(k[..<colon]), path = k[k.index(after: colon)...].split(separator: ".").map(String.init)
            guard let v = p.files[file] else { throw SweepError("\(raw): the project has no file \(file)") }
            guard !path.isEmpty, case .number(let d)? = path.reduce(Optional(v), { $0?[$1] }) else {
                throw SweepError("\(raw): \(file) has no number at \(path.joined(separator: "."))")
            }
            return (.file(file: file, path: path), k, d)
        }
        let parts = k.split(separator: ".").map(String.init)
        let tail = Array(parts.drop { $0 == "intake" })
        if tail.count == 3, ["intents", "intent"].contains(tail[0]), tail[2] == "threshold" {
            let id = tail[1]
            guard let intent = intentList(p).first(where: { $0["id"]?.string == id }) else {
                throw SweepError("\(raw): no intent \(id) in intake/intents.json (" + intentList(p).compactMap { $0["id"]?.string }.joined(separator: ", ") + ")")
            }
            let control = EmulatorEngine.defaultControl(p)
            let thr = control["intent_threshold"]?.double ?? 0.85
            let rthr = min(thr, control["restricted_threshold"]?.double ?? 0.6)
            let restricted = intent["restricted"]?.bool == true || p.restrictions["restrictions"]?.array.contains { $0["intent"]?.string == id } == true
            return (.intentThreshold(intent: id), "intents.\(id).threshold", intent["threshold"]?.double ?? (restricted ? rthr : thr))
        }
        let (key, cur) = try controlKey(k, project: p)
        return (.control(key: key), key, cur)
    }

    static func intentList(_ p: SystemProject) -> [JSONValue] { p.files["intake/intents.json"]?["intents"]?.array ?? [] }

    /// The project with a file setting at `v` (in memory; nothing written).
    public static func project(_ p: SystemProject, _ s: Setting, _ v: Double) -> SystemProject {
        var q = p
        switch s {
        case .control: return p
        case .intentThreshold(let id):
            guard case .object(var o)? = p.files["intake/intents.json"] else { return p }
            o["intents"] = .array(intentList(p).map { $0["id"]?.string == id ? $0.setting(["threshold": .number(v)]) : $0 })
            q.files["intake/intents.json"] = .object(o)
        case .file(let f, let path):
            q.files[f] = ImpactPlanner.set(p.files[f] ?? .object([:]), path: path, .number(v))
            if ["system.yaml", "system.yml", "system.json"].contains(f) { q.system = q.files[f] ?? q.system }
        }
        return q
    }

    /// The Regression set: `suites.yaml`'s `regression` set when T3's file names one, else every scenario.
    public static func regression(_ p: SystemProject, scenarios: [Scenario]) -> (name: String, scenarios: [Scenario]) {
        if let suites = (try? TrialSuites.load(p)) ?? nil, let set = suites.set("regression") {
            let ids = Set(suites.members(set.id, scenarios: scenarios, folders: TrialSuites.storyFolders(p)))
            let picked = scenarios.filter { ids.contains($0.id) }
            if !picked.isEmpty { return ("\(set.name) set", picked) }
        }
        let suites = TrialsLayout.suites(p)?.value
        let set = suites?["sets"]?["regression"] ?? suites?["suites"]?["regression"] ?? suites?["regression"]
        if let s = set {
            let ids = Set((s["scenarios"]?.strings ?? []) + (s["include"]?.strings ?? []))
            let tags = Set(s["tags"]?.strings ?? [])
            let picked = scenarios.filter { ids.contains($0.id) || !tags.isDisjoint(with: $0.tags ?? []) || s["all"]?.bool == true }
            if !picked.isEmpty { return ("regression set", picked) }
        }
        return ("regression set (every scenario: no suites.yaml names one yet)", scenarios)
    }

    // MARK: Running

    /// One run per value, all-mock, each stored when `store` is given. `progress` is told each finished column.
    public static func run(project p: SystemProject, key raw: String, values: [Double], store: RunStore?, parallel: Bool = true,
                           progress: (Column) -> Void = { _ in }) throws -> ImpactSweep {
        let t0 = Date()
        let (setting, key, current) = try self.setting(raw, project: p)
        let loaded = ScenarioCodec.load(p)
        let (setName, scenarios) = regression(p, scenarios: loaded.scenarios)
        let limit = TrialSuites.concurrency(p, set: "regression")   // LAB-2763
        func suite(_ v: Double?) -> SuiteRun {
            var runner: ScenarioRunner
            var list = scenarios
            switch (setting, v) {
            case (.control, let val?):
                runner = ScenarioRunner(project: p, mode: .mock, parallel: parallel)
                list = scenarios.map { ImpactPlanner.override($0, [key: .number(val)]) }
            case (_, let val?):
                runner = ScenarioRunner(project: project(p, setting, val), mode: .mock, parallel: parallel)
            case (_, nil):
                runner = ScenarioRunner(project: p, mode: .mock, parallel: parallel)
            }
            runner.limit = limit
            var s = runner.run(list)
            Baselines.compare(&s, project: p)
            return s
        }
        // The current value is the reference every column is compared with (stored only when it is one of the values).
        let ref = suite(nil)
        var columns: [Column] = []
        for v in Array(Set(values)).sorted() {
            let t = Date()
            let s = v == current ? ref : suite(v)
            var number: Int?
            if let store {
                let stored = try? store.store(s, project: p, scenarios: loaded.scenarios, trigger: "sweep \(key)=\(JSONFieldDiff.num(v))", set: "sweep")
                number = stored?.number
            }
            var better: [ScenarioID] = [], worse: [ScenarioID] = [], changed: [ScenarioID] = []
            for r in s.runs {
                guard let c = ref.run(r.scenario) else { continue }
                let a = ImpactPlanner.passing(c), b = ImpactPlanner.passing(r)
                if !a && b { better.append(r.scenario) } else if a && !b { worse.append(r.scenario) } else if a && b && c.outcome != r.outcome { changed.append(r.scenario) }
            }
            let col = Column(value: v, passed: s.runs.filter(ImpactPlanner.passing).count, total: s.total,
                             people: s.runs.filter { $0.outcome.map { ImpactPath($0).people } ?? false }.count,
                             usd: s.runs.reduce(0) { $0 + ($1.outcome?.usd ?? 0) } / Double(max(s.runs.count, 1)),
                             better: better, worse: worse, changed: changed, run: number,
                             seconds: v == current ? ref.seconds : Date().timeIntervalSince(t), isCurrent: v == current)
            columns.append(col)
            progress(col)
        }
        var out = ImpactSweep(key: key, current: current, set: setName, columns: columns, seconds: Date().timeIntervalSince(t0))
        out.via = setting.file.map { "written into \($0)" } ?? "controls"
        return out
    }

    /// The neighbouring values the page offers: six around the current value, one step apart (the step a twentieth of
    /// the value, rounded to 0.01 under 1, else to a round number).
    public static func neighbours(of v: Double, count: Int = 6) -> [Double] {
        let step: Double = v <= 1 ? 0.04 : max(1, (v / 20).rounded())
        let start = v - step * Double(count / 2)
        return (0..<count).map { round(start + step * Double($0)) }.filter { v <= 1 ? ($0 > 0 && $0 < 1) : $0 >= 0 }
    }

    /// Plain text, one column per line (the CLI's table).
    public var table: String {
        let w = max(10, key.count)
        var lines = ["  \(key.padding(toLength: w, withPad: " ", startingAt: 0))  right   to a person  cost a case  vs \(current.map(JSONFieldDiff.num) ?? "?")   run"]
        for c in columns {
            let vs = c.isCurrent ? "current" : [c.better.isEmpty ? nil : "+\(c.better.count)", c.worse.isEmpty ? nil : "−\(c.worse.count)",
                                                 c.changed.isEmpty ? nil : "~\(c.changed.count)"].compactMap { $0 }.joined(separator: " ")
            lines.append("  " + JSONFieldDiff.num(c.value).padding(toLength: w, withPad: " ", startingAt: 0) + "  "
                         + "\(c.passed)/\(c.total)".padding(toLength: 6, withPad: " ", startingAt: 0) + "  "
                         + ImpactNet.pct(c.people, c.total).padding(toLength: 11, withPad: " ", startingAt: 0) + "  "
                         + String(format: "$%.3f", c.usd).padding(toLength: 11, withPad: " ", startingAt: 0) + "  "
                         + (vs.isEmpty ? "same" : vs).padding(toLength: 8, withPad: " ", startingAt: 0) + " "
                         + (c.run.map { "#\($0)" } ?? "–"))
        }
        return lines.joined(separator: "\n")
    }
}

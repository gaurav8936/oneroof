import Foundation

// LAB-2551 · SCN-H2b · What a suite run writes (§ 22.10.1): `--json` (the whole result, read by the functional suite's
// C4 and by the Scenarios place later), `--junit` (one test case per scenario, for CI test views) and `--verdict` (a
// Factory `Verdict` file: `VERDICT: PASS|FAIL`, then `- <id>: <first divergence>` per scenario that did not pass, so a
// Factory checker step can run the suite and its verdict is read like any other).

public struct ScenarioReport: Codable, Equatable, Sendable {
    public struct Item: Codable, Equatable, Sendable {
        public var id: ScenarioID
        public var title: String?
        public var tags: [String]
        /// pass | fail | changed | skipped
        public var result: String
        public var line: String
        public var skippedReason: String?
        public var baseline: String
        public var diff: [String]
        public var expectations: [ScenarioFinding]
        public var rules: [ScenarioFinding]
        public var notCheckable: [String]
        public var outcome: NormalisedOutcome?
        public var seconds: Double
        /// Trials T0e: each probe's result (absent when the scenario has no `then:`).
        public var probes: [ProbeResult]?
        /// Trials T0e: the values the taps recorded (absent when there are none).
        public var taps: [TapValue]?

        enum CodingKeys: String, CodingKey {
            case id, title, tags, result, line, skippedReason = "skipped_reason", baseline, diff, expectations, rules
            case notCheckable = "not_checkable", outcome, seconds, probes, taps
        }
    }

    public struct Budget: Codable, Equatable, Sendable {
        public var usd: Double?
        public var seconds: Double?
        public var spentUSD: Double
        public var spentSeconds: Double
        public var over: Bool
        enum CodingKeys: String, CodingKey { case usd, seconds, spentUSD = "spent_usd", spentSeconds = "spent_seconds", over }
    }

    public var tool = "oneroof-trials"
    public var format = 1
    public var projectId: String
    public var projectName: String
    public var mode: String
    public var target: String
    public var ok: Bool
    public var exitCode: Int32
    public var passed: Int
    public var failed: Int
    public var changed: Int
    public var skipped: Int
    public var total: Int
    /// `Acme 2015 scenarios 12/12`: the line the functional suite's C4 shows.
    public var summary: String
    public var notes: [String]
    public var budget: Budget?
    public var problems: [String: String]
    public var scenarios: [Item]
    public var seconds: Double
    /// Where the project's baselines live (`trials/.baseline`, or the old layout's), for messages (Trials T0d).
    public var baselineFolder: String?

    enum CodingKeys: String, CodingKey {
        case tool, format, projectId = "project_id", projectName = "project_name", mode, target, ok, exitCode = "exit_code"
        case passed, failed, changed, skipped, total, summary, notes, budget, problems, scenarios, seconds
        case baselineFolder = "baseline_folder"
    }

    public init(suite: SuiteRun, project: SystemProject, scenarios: [Scenario], exitCode: Int32, budget: Budget?, notes: [String]) {
        baselineFolder = Baselines.folderOf(project)
        let byId = Dictionary(scenarios.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        projectId = project.id
        projectName = project.name
        mode = suite.mode.rawValue
        target = suite.target.rawValue
        self.exitCode = exitCode
        ok = exitCode == 0
        passed = suite.passed
        failed = suite.runs.filter { $0.result == .fail || $0.result.isUnsteady }.count + suite.problems.count
        changed = suite.runs.filter { $0.result == .changed }.count
        skipped = suite.runs.filter { if case .skipped = $0.result { return true } else { return false } }.count
        total = suite.total
        summary = "\(project.name) scenarios \(suite.passed)/\(suite.total)"
        self.notes = notes
        self.budget = budget
        problems = suite.problems
        seconds = (suite.seconds * 1000).rounded() / 1000
        self.scenarios = suite.runs.map { r in
            var why: String?
            if case .skipped(let w) = r.result { why = w }
            return Item(id: r.scenario, title: byId[r.scenario]?.title, tags: byId[r.scenario]?.tags ?? [], result: r.result.label, line: r.line,
                        skippedReason: why, baseline: r.baseline.rawValue, diff: r.baselineDiff, expectations: r.expectations, rules: r.rules,
                        notCheckable: r.notCheckable, outcome: r.outcome, seconds: (r.seconds * 1000).rounded() / 1000,
                        probes: r.probes.isEmpty ? nil : r.probes, taps: r.taps.isEmpty ? nil : r.taps)
        }
    }

    // MARK: JSON

    public var json: Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
        var d = (try? enc.encode(self)) ?? Data()
        d.append(0x0A)
        return d
    }

    // MARK: Verdict

    /// The lines a Factory verdict lists: every scenario that did not pass (failed or changed), every file that would
    /// not load, and the budget stop. Skipped scenarios are listed in the JSON, not here: they did not fail.
    public var reasons: [String] {
        var out = scenarios.filter { $0.result == "fail" || $0.result == "changed" || $0.result == "unsteady" }.map(\.line)
        out += problems.keys.sorted().map { "\($0): \(problems[$0]!)" }
        if let b = budget, b.over {
            let n = scenarios.filter { $0.skippedReason == TrialsCLI.overBudget }.count
            out.append("over budget: stopped after \(String(format: "%.3f", b.spentSeconds)) s, $\(b.spentUSD); \(n) scenario(s) not run")
        }
        return out
    }

    /// `VERDICT: PASS` or `VERDICT: FAIL`, then `- <id>: <first divergence>` per reason. `Verdict.parse` reads it.
    public var verdict: String {
        var s = "VERDICT: \(ok ? "PASS" : "FAIL")\n"
        for r in reasons { s += "- \(r.replacingOccurrences(of: "\n", with: " "))\n" }
        s += "\n\(summary) (\(mode), \(target))\n"
        return s
    }

    // MARK: JUnit

    /// One `<testsuite>` for the run, one `<testcase>` per scenario: a fail is a `<failure type="fail">`, a change a
    /// `<failure type="changed">` with the outcome diff, a skip a `<skipped>`, a file that would not load an `<error>`.
    public var junit: String {
        func x(_ s: String) -> String {
            var o = ""
            for ch in s.unicodeScalars {
                switch ch {
                case "&": o += "&amp;"
                case "<": o += "&lt;"
                case ">": o += "&gt;"
                case "\"": o += "&quot;"
                case "'": o += "&apos;"
                case "\n": o += "&#10;"
                default:
                    // XML 1.0 forbids most control characters even escaped.
                    if ch.value < 0x20 && ch != "\t" && ch != "\r" { o += "?" } else { o.unicodeScalars.append(ch) }
                }
            }
            return o
        }
        func t(_ d: Double) -> String { String(format: "%.3f", d) }
        let failures = failed - problems.count + changed
        var s = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
        s += "<testsuites name=\"oneroof-trials\" tests=\"\(total)\" failures=\"\(failures)\" errors=\"\(problems.count)\" skipped=\"\(skipped)\" time=\"\(t(seconds))\">\n"
        s += "  <testsuite name=\"\(x(projectName)) scenarios (\(x(mode)), \(x(target)))\" tests=\"\(total)\" failures=\"\(failures)\" errors=\"\(problems.count)\" skipped=\"\(skipped)\" time=\"\(t(seconds))\">\n"
        let cls = "scenarios.\(x(projectId))"
        for i in scenarios {
            s += "    <testcase classname=\"\(cls)\" name=\"\(x(i.id))\" time=\"\(t(i.seconds))\""
            switch i.result {
            case "pass": s += "/>\n"
            case "skipped": s += ">\n      <skipped message=\"\(x(i.skippedReason ?? "skipped"))\"/>\n    </testcase>\n"
            case "changed":
                s += ">\n      <failure type=\"changed\" message=\"\(x(i.line))\">\(x((["the outcome differs from the accepted baseline (\(baselineFolder ?? Baselines.folder)/\(i.id).json); accept it with a note or fix the system:"] + i.diff).joined(separator: "\n")))</failure>\n    </testcase>\n"
            default:
                let detail = (i.expectations.filter { !$0.ok }.map(\.message) + i.rules.filter { !$0.ok }.map { "\($0.id) \($0.message)" }).joined(separator: "\n")
                s += ">\n      <failure type=\"fail\" message=\"\(x(i.line))\">\(x(detail))</failure>\n    </testcase>\n"
            }
        }
        for f in problems.keys.sorted() {
            s += "    <testcase classname=\"\(cls)\" name=\"\(x(f))\" time=\"0.000\">\n      <error type=\"load\" message=\"\(x(problems[f]!))\"/>\n    </testcase>\n"
        }
        s += "  </testsuite>\n</testsuites>\n"
        return s
    }
}

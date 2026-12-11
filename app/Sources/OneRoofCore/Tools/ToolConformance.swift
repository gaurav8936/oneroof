import Foundation

// 2.2.0 · LAB-2983 · tool tests: fixtures per tool, recorded calls the emulator replays, and a conformance run against
// the contract.
//
//   tools/fixtures/<id>.jsonl    one case per line: {"name", "input", "expect"}; `expect` is a partial match (every key it
//                                names must be in the output with that value; arrays and plain values compare whole)
//   tools/recordings/<id>.jsonl  what a real call answered, keyed by the input (ToolRecordings); the emulator replays it
//
// A tool conforms when its contract is valid, every fixture's input fits the input schema, and every answer fits the
// output schema and the fixture's expectation. A fixture is run for real when the tool is safe to run here (code that
// reads at most); otherwise its recording answers, and a fixture with neither fails (never a silent pass).

public struct ToolFixture: Equatable, Sendable {
    public var name: String
    public var input: JSONValue
    public var expect: JSONValue?
}

public struct ToolFixtureResult: Equatable, Sendable, Identifiable {
    public var id: String { fixture }
    public var fixture: String
    public var pass: Bool
    public var source: ToolCallResult.Source
    public var problems: [String]
    public var ms: Double
}

public struct ToolConformanceReport: Equatable, Sendable {
    public var tool: String
    public var contractOK: Bool
    public var contractProblems: [String]
    public var results: [ToolFixtureResult]
    public var pass: Bool { contractOK && !results.isEmpty && results.allSatisfy(\.pass) }
    public var line: String {
        if results.isEmpty { return contractOK ? "no fixtures yet" : "contract: \(contractProblems.first ?? "invalid")" }
        let n = results.filter(\.pass).count
        return "\(n)/\(results.count) fixtures pass" + (contractOK ? "" : " · contract invalid")
    }
}

public enum ToolConformance {
    public static func fixtures(_ t: ToolContract, project: String) -> [ToolFixture] {
        SystemProjectChecks.readLines(project, t.fixturesPath).enumerated().map { i, l in
            ToolFixture(name: l["name"]?.string ?? "case \(i + 1)", input: l["input"] ?? .object([:]), expect: l["expect"])
        }
    }

    /// `expected` ⊆ `actual`: objects key by key, everything else equal.
    public static func matches(_ expected: JSONValue, _ actual: JSONValue?, path: String = "") -> [String] {
        guard let actual else { return ["\(path.isEmpty ? "output" : path): missing"] }
        if case .object(let e) = expected {
            guard case .object = actual else { return ["\(path.isEmpty ? "output" : path): expected an object"] }
            return e.keys.sorted().flatMap { k in matches(e[k]!, actual[k], path: path.isEmpty ? k : path + "." + k) }
        }
        if case .number(let a) = expected, case .number(let b) = actual { return abs(a - b) < 1e-9 ? [] : ["\(path): expected \(expected.text), got \(actual.text)"] }
        return expected == actual ? [] : ["\(path.isEmpty ? "output" : path): expected \(expected.text), got \(actual.text)"]
    }

    /// Run every fixture of `t`. `record` keeps each real answer that passed as a recording (for the emulator).
    public static func run(_ t: ToolContract, project: String, runner: ToolRunner, record: Bool = false) -> ToolConformanceReport {
        let contractFindings = t.raw == .null ? [] : ToolContractParser.validate(t.raw).filter { !$0.ok }
        var results: [ToolFixtureResult] = []
        let real = ToolSafety.of(t).runsOnClick && t.kind != .human
        for f in fixtures(t, project: project) {
            var problems = SchemaValidator(t.input).validate(f.input).map { "input \($0.description)" }
            var source: ToolCallResult.Source = .refused
            var ms = 0.0
            if problems.isEmpty {
                let r = runner.call(t, input: f.input, mode: real ? .real : .emulator, record: record && real)
                source = r.source; ms = r.ms
                if !r.ok { problems.append(r.error ?? "no answer") }
                else {
                    problems += r.outputViolations.map { "output \($0.description)" }
                    if let e = f.expect { problems += matches(e, r.output) }
                }
            }
            results.append(ToolFixtureResult(fixture: f.name, pass: problems.isEmpty, source: source, problems: problems, ms: ms))
        }
        return ToolConformanceReport(tool: t.id, contractOK: contractFindings.isEmpty, contractProblems: contractFindings.map(\.message), results: results)
    }

    /// Every project tool's report (the Tools place's Tests tab; `ToolChecks` adds T4 from it).
    public static func runAll(project: String, catalog: ToolCatalog, runner: ToolRunner, record: Bool = false) -> [ToolConformanceReport] {
        catalog.tools.filter { if case .project = $0.origin { return true }; return false }.map { run($0, project: project, runner: runner, record: record) }
    }
}

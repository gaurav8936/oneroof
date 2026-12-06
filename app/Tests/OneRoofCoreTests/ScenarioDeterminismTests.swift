import XCTest
@testable import OneRoofCore

/// LAB-2538 · SCN-S2 · The determinism audit of all-mock runs: the 12 Acme 2015 samples, 10 runs each, every run on a
/// fresh EmulatorEngine. The normalised outcomes must be byte-identical, and the only raw fields that may differ between
/// runs are the ones the normalised outcome drops (ids, timestamps, milliseconds). Findings: NOTES-scenarios.md.
/// `ONEROOF_TRIAL_DUMP=<dir>` (the old `ONEROOF_SCENARIO_DUMP` is still read) writes each sample's normalised outcome there, to compare two processes.
final class ScenarioDeterminismTests: XCTestCase {
    static let runs = 10

    /// Raw fields that differ between two identical runs, as paths with array indexes replaced by `[]`.
    static let knownVolatile: Set<String> = [
        "intake.case_id", "intake.ms", "case.intake.case_id", "case.intake.ms",
        "case.id", "case.created_at", "case.run.ms", "case.run.at", "case.steps[].ms",
        "trace.case_id", "trace.steps[].ms",
        // H1: the walk's run state keeps the minutes the steps took (their `ms`, summed) for the recipe's budget.
        "case.path.state.minutes",
    ]

    static func samples(_ p: SystemProject) -> [Scenario] {
        p.requests.compactMap { $0["id"]?.string }.sorted().map { Scenario(id: $0, request: .sample($0, overrides: [:])) }
    }

    /// Every leaf path where `a` and `b` differ.
    static func diff(_ a: JSONValue?, _ b: JSONValue?, _ path: String, into out: inout Set<String>) {
        switch (a, b) {
        case (.object(let x)?, .object(let y)?):
            for k in Set(x.keys).union(y.keys) { diff(x[k], y[k], path + "." + k, into: &out) }
        case (.array(let x)?, .array(let y)?) where x.count == y.count:
            for i in x.indices { diff(x[i], y[i], path + "[]", into: &out) }
        default:
            if a != b { out.insert(path) }
        }
    }

    /// The value without the keys the audit found volatile (ids, timestamps, milliseconds).
    static func strip(_ v: JSONValue) -> JSONValue {
        switch v {
        case .object(let o): return .object(o.filter { !["id", "case_id", "created_at", "at", "ms", "minutes"].contains($0.key) }.mapValues(strip))
        case .array(let a): return .array(a.map(strip))
        default: return v
        }
    }

    func testTwelveSamplesTenRunsEachGiveIdenticalNormalisedOutcomes() throws {
        let p = try SystemProject.load(EmulatorScenarioTests.reference, readOnly: true)
        let scenarios = Self.samples(p)
        XCTAssertEqual(scenarios.count, 12)
        let runner = ScenarioRunner(project: p)
        let t0 = Date()
        let suites = (0..<Self.runs).map { _ in runner.run(scenarios) }
        let seconds = Date().timeIntervalSince(t0)
        var volatile = Set<String>()
        for s in scenarios {
            let runs = suites.compactMap { $0.run(s.id) }
            XCTAssertEqual(runs.count, Self.runs)
            let first = try XCTUnwrap(runs.first?.outcome, s.id)
            for r in runs.dropFirst() {
                XCTAssertEqual(r.outcome?.json, first.json, "\(s.id): normalised outcome differs between runs")
                guard let a = runs.first?.evidence, let b = r.evidence else { continue }
                Self.diff(a.intake, b.intake, "intake", into: &volatile)
                Self.diff(a.caseValue, b.caseValue, "case", into: &volatile)
                Self.diff(.object(["steps": .array(a.trace)]), .object(["steps": .array(b.trace)]), "trace", into: &volatile)
            }
            if let dir = ProcessInfo.processInfo.environment["ONEROOF_TRIAL_DUMP"] ?? ProcessInfo.processInfo.environment["ONEROOF_SCENARIO_DUMP"] {
                try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
                try first.json.write(to: URL(fileURLWithPath: dir + "/\(s.id).json"))
                // The whole raw case too, volatile keys taken out, to see order differences the outcome does not carry.
                if let e = runs.first?.evidence {
                    let raw = Self.strip(.object(["intake": e.intake, "case": e.caseValue, "trace": .array(e.trace)]))
                    try JSONSerialization.data(withJSONObject: raw.any, options: [.sortedKeys, .prettyPrinted])
                        .write(to: URL(fileURLWithPath: dir + "/\(s.id).raw.json"))
                }
            }
        }
        print("SCN-S2 12 samples × \(Self.runs) runs in \(String(format: "%.2f", seconds)) s; raw fields that varied: \(volatile.sorted().joined(separator: ", "))")
        XCTAssertTrue(volatile.isSubset(of: Self.knownVolatile), "new non-deterministic fields: \(volatile.subtracting(Self.knownVolatile).sorted())")
    }
}

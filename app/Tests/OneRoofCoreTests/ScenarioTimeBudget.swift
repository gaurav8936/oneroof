import XCTest
@testable import OneRoofCore

/// LAB-2804 · A story's `within: {seconds}` budget is wall-clock time, judged inside the run as `budget.seconds_max`. On a
/// loaded Mac (other lanes building) it fails for reasons that are not the story's. Tests that need a run to pass judge
/// those findings through `PerfBudget`: exact on a quiet machine, recorded (not failed) up to 3× while loaded, failed
/// beyond 3×. Every other finding still has to hold. Budgets are never raised.
enum ScenarioTimeBudget {
    static let id = "budget.seconds_max"

    /// (took, budget) from "took 4.764 s, expected at most 2.000 s".
    static func parse(_ message: String) -> (Double, Double)? {
        let nums = message.split { !($0.isNumber || $0 == ".") }.compactMap { Double($0) }
        return nums.count >= 2 ? (nums[0], nums[1]) : nil
    }

    /// The failed findings of a run: (id, message).
    static func failed(_ r: ScenarioRun) -> [(String, String)] {
        (r.expectations + r.rules).filter { !$0.ok }.map { ($0.id, $0.message) } + r.probes.filter { $0.status == .broke }.map { ("probe:" + $0.probe, $0.messages.joined(separator: "; ")) }
    }

    /// Whether the run holds: it passed, or it failed only on time budgets that `PerfBudget` lets through. Overshoots
    /// beyond PerfBudget's tolerance are XCTFail'd there.
    @discardableResult
    static func holds(_ r: ScenarioRun, file: StaticString = #filePath, line: UInt = #line) -> Bool {
        if r.result == .pass { return true }
        if case .unsteady(let why) = r.result {
            // N real runs disagreed. Hold only when they disagree on the time budget alone ("expect budget.seconds_max#0
            // held vs … broke", or the within probe) and run 1's other findings all held; run 1's own time goes through
            // PerfBudget when it broke.
            let timeOnly = why.contains("budget.seconds_max") || why.contains("probe within")
            let others = failed(r).filter { !($0.0 == id || $0.0.hasPrefix("probe:within")) }
            guard timeOnly, others.isEmpty, !why.contains("invariant") else { return false }
            let bad = failed(r)
            return bad.isEmpty || onlyTime(bad, what: r.scenario, file: file, line: line)
        }
        guard r.result == .fail else { return false }
        return onlyTime(failed(r), what: r.scenario, file: file, line: line)
    }

    /// The same for a stored report's scenario (`--json`): `expectations`, `rules`, `probes` with `ok` and `message`.
    static func holds(json s: [String: Any], file: StaticString = #filePath, line: UInt = #line) -> Bool {
        if (s["result"] as? String) == "pass" { return true }
        var bad: [(String, String)] = []
        for k in ["expectations", "rules"] {
            for f in (s[k] as? [[String: Any]]) ?? [] where (f["ok"] as? Bool) == false {
                bad.append((f["id"] as? String ?? k, f["message"] as? String ?? ""))
            }
        }
        for f in (s["probes"] as? [[String: Any]]) ?? [] where (f["status"] as? String) == "broke" {
            bad.append(("probe:" + (f["probe"] as? String ?? ""), ((f["messages"] as? [String]) ?? []).joined(separator: "; ")))
        }
        return onlyTime(bad, what: s["id"] as? String ?? "scenario", file: file, line: line)
    }

    static let timeLine = try! NSRegularExpression(pattern: #"^\s*took [0-9.]+ s, expected at most [0-9.]+ s\s*$"#)

    static func isTimeOnly(_ message: String) -> Bool {
        let parts = message.components(separatedBy: "; ").filter { !$0.isEmpty }
        return !parts.isEmpty && parts.allSatisfy { timeLine.firstMatch(in: $0, range: NSRange($0.startIndex..., in: $0)) != nil }
    }

    /// Only `budget.seconds_max` findings (or a `within` probe whose every message is that same time line) failed.
    static func onlyTime(_ bad: [(String, String)], what: String, file: StaticString, line: UInt) -> Bool {
        guard !bad.isEmpty, bad.allSatisfy({ ($0.0 == id || $0.0.hasPrefix("probe:within")) && isTimeOnly($0.1) }) else { return false }
        for (fid, m) in bad where fid == id || bad.allSatisfy({ $0.0 != id }) {
            for part in m.components(separatedBy: "; ") {
                guard let (took, budget) = parse(part) else { return false }
                PerfBudget.check(took, le: budget, "\(what): story time budget (s)", file: file, line: line)
            }
        }
        return true
    }
}

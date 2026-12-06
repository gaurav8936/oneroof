import Foundation

// LAB-2739 · Trials T1 follow-up · Pruning stored runs. A stored Acme run is about 1 MB, and T3 stores a run on every
// save, so the folder keeps the newest N runs per project (default 50; `ONEROOF_TRIAL_RUNS_KEEP` overrides) plus every
// run a current baseline was accepted from. Baselines do not name a run, so "accepted from" is read as: the newest run
// stored at or before the baseline's `accepted_at` whose outcome for that scenario equals the baseline's outcome (the
// run the person was looking at when they accepted). Pruning runs after every store; it never touches the project.

public extension RunStore {
    /// How many runs to keep per project.
    static var keep: Int {
        if let e = ProcessInfo.processInfo.environment["ONEROOF_TRIAL_RUNS_KEEP"], let n = Int(e), n >= 1 { return n }
        return 50
    }

    /// The runs a current baseline was accepted from (see above), by number.
    func baselineRuns(_ project: SystemProject) -> Set<Int> {
        let folder = (project.root as NSString).appendingPathComponent(TrialsLayout.of(project).baselineFolder)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
        let baselines: [(id: ScenarioID, b: Baseline)] = names.filter { $0.hasSuffix(".json") }.compactMap { n in
            let id = String(n.dropLast(5))
            return (try? Baselines.load(project, id)).flatMap { $0 }.map { (id, $0) }
        }
        guard !baselines.isEmpty else { return [] }
        let rows = list()   // newest first
        var cache: [Int: StoredRun] = [:]
        func run(_ n: Int) -> StoredRun? {
            if let r = cache[n] { return r }
            let r = try? load(n)
            cache[n] = r
            return r
        }
        var out = Set<Int>()
        for (id, b) in baselines {
            guard let at = RunStore.date(b.acceptedAt) else { continue }
            for r in rows where (r.date ?? .distantFuture) <= at.addingTimeInterval(1) {
                if run(r.number)?.scenario(id)?.outcome == b.outcome { out.insert(r.number); break }
            }
        }
        return out
    }

    /// Deletes all but the newest `keep` runs, keeping every run a baseline was accepted from. Returns the numbers removed.
    @discardableResult
    func prune(keep: Int = RunStore.keep, project: SystemProject) -> [Int] {
        let nums = numbers()
        guard nums.count > keep else { return [] }
        let old = Array(nums.dropLast(keep))
        let kept = baselineRuns(project)
        var removed: [Int] = []
        for n in old where !kept.contains(n) {
            if (try? FileManager.default.removeItem(atPath: path(n))) != nil { removed.append(n) }
        }
        return removed
    }
}

import Foundation

// LAB-2713 · LAB-2714 · Trials T3d/T3e · Which scenarios a change crosses, for the Save-as-live hold. Since Trials T4
// landed this is a thin adapter over the impact planner, with no walk of its own:
//
//   changed files → `ProjectDiff.wholeFiles` (every part of each file counts as changed; quiet files reach nothing,
//   a file nobody maps reaches everything) → `ImpactPlanner.walk` (downstream along the system map) →
//   `ImpactPlanner.select` against each scenario's last passing stored path (`ImpactPaths.stored`). A scenario that
//   never passed is always selected. The result keeps T3's shape: `[id: reason]`.
//
// The hold names whole files (a place hands over the bytes it would write), so `wholeFiles` is the right diff; T4's
// part-level diff of two snapshots is what the Impact page and panel show.

public struct TrialChange: Equatable, Sendable {
    /// Project-relative paths that changed (saved or about to be).
    public var files: [String]
    public init(files: [String]) { self.files = files }
}

public enum Crossing {
    /// The change as T4's diff: every part of each named file.
    public static func diff(_ change: TrialChange, project p: SystemProject) -> ProjectDiff {
        ProjectDiff.wholeFiles(change.files, project: p)
    }

    /// One line per part the change reaches ("Factory · + docket-change-to-action/guard"), or why it reaches nothing.
    public static func why(_ d: ProjectDiff) -> [String] {
        if d.isQuiet { return d.files.map { "\($0) → nothing a trial run reads" } }
        return d.reaching.map { "\($0.file) → \($0.place) · \($0.line)" }
    }

    /// The last passing stored paths (none yet: every scenario counts as never passed).
    public static func paths(_ store: RunStore) -> ImpactPaths {
        ImpactPaths.stored(store) ?? ImpactPaths(paths: [:], source: "no stored run yet", lastResult: [:], baseRun: nil)
    }

    /// The scenarios a change crosses, each with why.
    public static func select(_ change: TrialChange, project p: SystemProject, scenarios: [Scenario], paths: ImpactPaths) -> [ScenarioID: String] {
        select(diff(change, project: p), project: p, scenarios: scenarios, paths: paths)
    }

    public static func select(_ d: ProjectDiff, project p: SystemProject, scenarios: [Scenario], paths: ImpactPaths) -> [ScenarioID: String] {
        let walked = ImpactPlanner.walk(d, before: p, after: p)
        return ImpactPlanner.select(d, walked: walked, scenarios: scenarios, paths: paths)
    }
}

import Foundation

// LAB-2693 · Trials T0d · Where a project keeps its trials (D87; design 08_trials § 16). One folder, `trials/`, named
// after the place, with the handoff's file names inside:
//
//   trials/cast.yaml · trials/suites.yaml · trials/scenarios/<id>.yaml · trials/faults/<id>.yaml · trials/.baseline/
//
// A project made before Trials T0d keeps them in `scenarios/` (`scenarios/<id>.yaml`, `cast.yaml`, `suite.yaml`,
// `.baseline/`). That layout is still read for one release, **read-only**: runs and checks work, writes (accepting a
// baseline, "Make this a scenario") refuse and name `roof trials migrate`, and X10 warns. When a project has both
// folders, `trials/` wins and `scenarios/` is ignored (X10 says so).

public enum TrialsLayout: String, Sendable, Equatable {
    /// `trials/` (or no trials yet: new files go to `trials/`).
    case trials
    /// The old `scenarios/` folder, read-only until it is migrated.
    case legacy

    public static let folder = "trials"
    public static let legacyFolder = "scenarios"
    public static let scenariosFolder = "trials/scenarios"
    public static let faultsFolder = "trials/faults"
    public static let migrateCommand = "roof trials migrate"

    /// Why a write is refused on the old layout, said the same way everywhere.
    public static func readOnlyMessage(_ name: String) -> String {
        "\(name) keeps its trials in the old scenarios/ folder, which is read-only since Trials T0d: run `\(migrateCommand)` to move them to trials/ first"
    }

    /// The layout of a loaded project, from its file paths (the ones that parsed and the ones that did not).
    public static func of(_ p: SystemProject) -> TrialsLayout { of(paths: Array(p.files.keys) + Array(p.problems.keys)) }

    /// `trials/` when any path is under it; else the old layout when any path is under `scenarios/`; else `trials/`.
    public static func of<S: Sequence>(paths: S) -> TrialsLayout where S.Element == String {
        var legacy = false
        for p in paths {
            if p.hasPrefix(folder + "/") { return .trials }
            if p.hasPrefix(legacyFolder + "/") { legacy = true }
        }
        return legacy ? .legacy : .trials
    }

    /// On disk, hidden baselines included: `trials/` when that folder exists, else `scenarios/` when it exists.
    public static func of(root: String) -> TrialsLayout {
        if isDirectory((root as NSString).appendingPathComponent(folder)) { return .trials }
        return isDirectory((root as NSString).appendingPathComponent(legacyFolder)) ? .legacy : .trials
    }

    static func isDirectory(_ path: String) -> Bool {
        var d: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &d) && d.boolValue
    }

    /// The layout a story file belongs to, nil when the path is not a story: `trials/scenarios/*` and `trials/faults/*`,
    /// or (old layout) `scenarios/*` except the suite and cast files. Direct children only; hidden files and
    /// `*.layout.json` sidecars are not stories.
    public static func storyLayout(_ rel: String) -> TrialsLayout? {
        let parts = rel.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        let name: String, layout: TrialsLayout
        if parts.count == 3, parts[0] == folder, parts[1] == "scenarios" || parts[1] == "faults" {
            name = parts[2]; layout = .trials
        } else if parts.count == 2, parts[0] == legacyFolder {
            name = parts[1]; layout = .legacy
        } else {
            return nil
        }
        guard !name.hasPrefix("."), !name.lowercased().hasSuffix(".layout.json") else { return nil }
        guard ["yaml", "yml", "json"].contains((name as NSString).pathExtension.lowercased()) else { return nil }
        if layout == .legacy, ["suite", "cast"].contains(SystemProject.stem(name)) { return nil }
        return layout
    }

    /// The cast file's name without its extension.
    public var castStem: String { self == .legacy ? "scenarios/cast" : "trials/cast" }
    /// The trial-set file's name without its extension (`suite` in the old layout, `suites` in `trials/`).
    public var suitesStem: String { self == .legacy ? "scenarios/suite" : "trials/suites" }
    /// Where accepted baselines live.
    public var baselineFolder: String { self == .legacy ? "scenarios/.baseline" : "trials/.baseline" }
    /// Where a new scenario is written.
    public var scenariosFolder: String { self == .legacy ? "scenarios" : Self.scenariosFolder }

    /// The project's cast file as written: (file, value), nil when it has none.
    public static func cast(_ p: SystemProject) -> (file: String, value: JSONValue)? { first(of(p).castStem, in: p) }

    /// The project's trial-set file (`trials/suites.yaml`, or the old `scenarios/suite.yaml`): (file, value).
    public static func suites(_ p: SystemProject) -> (file: String, value: JSONValue)? { first(of(p).suitesStem, in: p) }

    static func first(_ stem: String, in p: SystemProject) -> (file: String, value: JSONValue)? {
        for e in ["yaml", "yml", "json"] { if let v = p.files["\(stem).\(e)"] { return ("\(stem).\(e)", v) } }
        return nil
    }
}

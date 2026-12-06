import Foundation

// LAB-2708 · Trials T2d · X11 (design 08_trials § 9.2; handoff X2; reconciliation conflict 1): every recipe in the rig
// is pinned; a draft is flagged, and the Ship gate refuses it. It reads the rig (`trials/rig.yaml` `places.recipes`, T2a),
// not the folder, so "in the rig" means what the rig was stitched against:
//
//   - a recipe whose file says `status: draft` is a draft: scenarios through it still run, but the Ship gate refuses
//     it (an error; a warning when the rig says `design_only: true`, the handoff's "mark the rig design only");
//   - a rig entry with no `version` is not pinned;
//   - a rig entry whose version is not the file's version has drifted (pull the rig in again, or pin it);
//   - a rig entry whose file is gone names nothing.
//
// A project with no rig file is checked as its pulled rig would be (`Rig.pull`: every recipe at its current version),
// so only drafts are flagged there. The Ship gate (`PackageComposer.packageGate`) refuses every X11 finding except a
// pin that lags a newer saved version, warnings included: "design only" quiets the rig, never the gate.

public struct X11RecipesInTheRigArePinned: CrossPlaceCheck {
    public let id = "X11"
    public let title = "Every recipe in the rig is pinned; a draft is flagged and the Ship gate refuses it"
    public init() {}

    public static let rigFiles = [Rig.file, "trials/rig.yml", "trials/rig.json"]
    /// The rig key that marks a rig as design only (kept by `RigCodec` in `extra`).
    public static let designOnlyKey = "design_only"

    /// The rig file and the rig it holds (nil rig: no file, or it does not decode; X9 says why).
    static func rig(_ f: CrossPlaceFacts) -> (file: String?, rig: Rig?) {
        for file in rigFiles {
            guard let r = f.parsed[file] else { continue }
            if case .success(let v) = r { return (file, try? RigCodec.decode(v)) }
            return (file, nil)
        }
        return (nil, nil)
    }

    public static func isDesignOnly(_ rig: Rig?) -> Bool {
        rig?.extra.first { $0.0 == designOnlyKey }?.1 == .bool(true)
    }

    public func runProject(_ ctx: CheckContext) -> [CanvasProblem] {
        guard let f = ctx.crossPlace else { return [] }
        let (rigFile, rig) = Self.rig(f)
        if rigFile != nil && rig == nil { return [] }   // X9 reports a rig that does not read
        let designOnly = Self.isDesignOnly(rig)
        let entries: [Rig.RecipePlace] = rig?.places.recipes ?? f.recipes.map {
            Rig.RecipePlace(id: $0.id, file: $0.file, version: $0.json["version"]?.double.map { Int($0) }, useCase: $0.useCase)
        }
        let pull = Fix(id: "X11.pull", title: "Pull in from the project (roof trials rig --pull)", safe: false, action: .advice)
        var out: [CanvasProblem] = []
        for e in entries {
            let at: [GraphRef] = rigFile.map { [.file($0, key: "places.recipes[id=\(e.id)]")] } ?? []
            guard let r = f.recipes.first(where: { $0.file == e.file }) ?? f.recipesById[e.id] else {
                out.append(CanvasProblem(check: id, at: at + [.block(SystemMap.collapsedId(e.id))],
                                         message: "the rig names the recipe \(e.id) (\(e.file)), which is not in recipes/", fixes: [pull], key: "missing:\(e.id)"))
                continue
            }
            let place: GraphRef = .block(SystemMap.collapsedId(r.id))
            let fileVersion = r.json["version"]?.double.map { Int($0) }
            if r.json["status"]?.string == "draft" {
                var fixes = [Fix(id: "X11.live.\(r.id)", title: "Save \(r.id) as live in the Factory (it pins the version)", safe: false, action: .advice)]
                if let rf = rigFile, !designOnly {
                    fixes.append(Fix(id: "X11.designOnly", title: "Mark the rig design only", safe: false,
                                     action: .file(FileEdit(file: rf, path: [Self.designOnlyKey], value: .bool(true)))))
                }
                let v = fileVersion.map { " v\($0)" } ?? ""
                out.append(CanvasProblem(check: id, severity: designOnly ? .warning : .error, at: at + [.file(r.file, key: "status"), place],
                                         message: "\(r.id)\(v) is a draft in the rig: scenarios through it run, but the Ship gate refuses it"
                                             + (designOnly ? " (the rig is design only)" : ": pin it in Ship or mark the rig design only"),
                                         fixes: fixes, key: "draft:\(r.id)"))
                continue
            }
            guard rig != nil else { continue }   // the pulled rig pins every recipe at its file's version
            guard let pinned = e.version else {
                out.append(CanvasProblem(check: id, at: at + [place], message: "the rig does not pin a version of \(r.id)", fixes: [pull], key: "unpinned:\(r.id)"))
                continue
            }
            guard let fv = fileVersion else {
                out.append(CanvasProblem(check: id, at: at + [.file(r.file, key: "version"), place],
                                         message: "\(r.id) has no version, so the rig's pin v\(pinned) names nothing",
                                         fixes: [Fix(id: "X11.version.\(r.id)", title: "Set \(r.id)'s version to \(pinned)", safe: false,
                                                     action: .file(FileEdit(file: r.file, path: ["version"], value: .number(Double(pinned)))))],
                                         key: "noversion:\(r.id)"))
                continue
            }
            if fv != pinned {
                out.append(CanvasProblem(check: id, at: at + [.file(r.file, key: "version"), place],
                                         message: "the rig pins \(r.id) v\(pinned), but its file is v\(fv): pull the rig in again, or pin v\(fv)",
                                         fixes: [pull], key: "drift:\(r.id)"))
            }
        }
        return out
    }

    /// What the Ship gate refuses: a draft, an unpinned entry, a recipe with no version or one that is gone, warnings
    /// included ("design only" quiets the rig, not the gate). A rig pin that merely lags a newer saved version (drift) is
    /// the rig's problem, not the package's: X11 reports it, `roof trials rig --pull` fixes it, and Ship is not held.
    public static func shipRefusals(project: String) -> [String] {
        var ctx = CheckContext()
        ctx.crossPlace = CrossPlaceFacts.load(project: project, schemas: nil)
        return X11RecipesInTheRigArePinned().runProject(ctx).filter { !$0.id.hasPrefix("X11:drift:") }.map(\.message)
    }
}

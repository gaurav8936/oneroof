import Foundation

// LAB-2672 · V2 F9 · Parts: "Bump all users". D62 keeps every recipe pinned to the part version it uses until it
// updates; this is the one action that updates them all to the latest version. It is two steps:
//
//   1. plan   `PartsBump.plan(part:in:)` reads every recipe in `recipes/` that uses the part at an older version and
//             works out each one's update (Parts.update on a copy), writing nothing. Each item carries the recipe's
//             graph diff ("What changed …"), the outside wires the update would drop, and the bytes before and after.
//             A use whose copy was edited by hand is listed but not bumped (it would lose the edit: detach or update
//             it on its own); a use already on the latest is left out.
//   2. apply  `PartsBump.Session.apply(_:)` writes the planned recipes, each as its own named step on one snapshot undo
//             stack (`SnapshotUndo`, LAB-2591) over the recipe files: one undo per recipe, newest first. A recipe that
//             changed on disk since the plan is refused (plan again), so nobody's edit is overwritten.

public enum PartsBump {
    public struct Item: Equatable, Sendable {
        public var recipe: URL
        public var name: String { recipe.deletingPathExtension().lastPathComponent }
        /// The uses in this recipe and the version each was on.
        public var from: [Int]
        public var to: Int
        /// The recipe's graph before and after, compared (blocks, wires, roles).
        public var diff: GraphDiff
        /// The diff as text, for the preview ("What changed in docket: guard-check v1 → v2").
        public var preview: String
        /// Outside wires the new version cannot take (no port of that name or type any more).
        public var dropped: [GraphWire]
        public var before: Data
        public var after: Data
    }

    public struct Skipped: Equatable, Sendable {
        public var recipe: URL
        public var reason: String
    }

    public struct Plan: Equatable, Sendable {
        public var part: String
        public var latest: Int
        public var items: [Item]
        public var skipped: [Skipped]
        /// "Bump 2 recipes to guard-check@v2 · 1 skipped (edited by hand)".
        public var summary: String {
            if items.isEmpty && skipped.isEmpty { return "Every user of \(part) is on v\(latest)" }
            var s = "Bump \(items.count) recipe\(items.count == 1 ? "" : "s") to \(PartRef(part, latest))"
            if !skipped.isEmpty { s += " · \(skipped.count) skipped (" + skipped.map { "\($0.recipe.deletingPathExtension().lastPathComponent): \($0.reason)" }.joined(separator: "; ") + ")" }
            return s
        }
    }

    /// Every recipe pinned to an older version of `part`, with its update worked out; nothing is written.
    public static func plan(part id: String, in lib: PartsLibrary, codec: RecipeCodec = RecipeCodec()) throws -> Plan {
        guard let part = lib.part(id) else { throw PartsError.noSuchPart("no part \(id) in parts/") }
        var items: [Item] = [], skipped: [Skipped] = []
        let byRecipe = Dictionary(grouping: lib.users(of: id), by: \.recipe)
        for url in byRecipe.keys.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let before = try Data(contentsOf: url)
            let old = try codec.graph(from: before)
            var g = old
            var from: [Int] = [], dropped: [GraphWire] = [], reasons: [String] = []
            // Re-read the uses from the graph each time: an update renames nothing, but the frame's members change.
            for frame in old.partUses.filter({ $0.ref.id == id }).map(\.frame) {
                guard let use = g.partUses.first(where: { $0.frame == frame }) else { continue }
                switch Parts.status(use, in: g, part: part) {
                case .current: continue
                case .missing: reasons.append("v\(use.ref.version) is not in the part file")
                case .edited(let how): reasons.append("its copy was edited (\(how)): update or detach it on its own")
                case .behind:
                    from.append(use.ref.version)
                    dropped += try Parts.update(use, to: part.latest, part: part, in: &g)
                }
            }
            if !reasons.isEmpty && from.isEmpty { skipped.append(Skipped(recipe: url, reason: reasons.joined(separator: "; "))); continue }
            guard !from.isEmpty else { continue }
            let diff = GraphDiff(from: old, to: g)
            let after = try codec.file(from: g, preserving: before)
            let title = "in \(url.deletingPathExtension().lastPathComponent): \(id) " + Set(from).sorted().map { "v\($0)" }.joined(separator: ", ") + " → v\(part.latest)"
            var preview = diff.whatChanged(title: title)
            if !dropped.isEmpty { preview += "\nWires the new version cannot take (they go):\n" + dropped.map { "  - \($0.id)" }.joined(separator: "\n") + "\n" }
            items.append(Item(recipe: url, from: from, to: part.latest, diff: diff, preview: preview, dropped: dropped, before: before, after: after))
            if !reasons.isEmpty { skipped.append(Skipped(recipe: url, reason: reasons.joined(separator: "; "))) }
        }
        return Plan(part: id, latest: part.latest, items: items, skipped: skipped)
    }

    public struct Refusal: Error, LocalizedError, Equatable {
        public var message: String
        public var errorDescription: String? { message }
    }

    /// The recipe files a bump touches, on one undo stack: each recipe one named step, written as the stack moves.
    public final class Session {
        /// path → the bytes the bump wrote there (a path not in it is back to its bytes before the session touched it).
        public let undo: SnapshotUndo<[String: Data]>
        /// path → the bytes before the session first touched it.
        public private(set) var base: [String: Data] = [:]

        public init(undoManager: UndoManager? = nil) {
            undo = SnapshotUndo([:], undoManager: undoManager)
            undo.onChange = { [weak self] files in
                guard let self else { return }
                for (path, original) in self.base {
                    let want = files[path] ?? original
                    let url = URL(fileURLWithPath: path)
                    if (try? Data(contentsOf: url)) != want { try? want.write(to: url, options: .atomic) }
                }
            }
        }

        /// Writes every planned recipe, one undo step each ("Bump guard-check in intake to v2"). Refused, with nothing
        /// written, when any recipe changed on disk since the plan.
        public func apply(_ plan: Plan) throws {
            for item in plan.items {
                let now = try Data(contentsOf: item.recipe)
                guard now == item.before else { throw Refusal(message: "\(item.name) changed since the preview: look at the bump again") }
            }
            for item in plan.items {
                let path = item.recipe.path
                if base[path] == nil { base[path] = item.before }
                undo.apply("Bump \(plan.part) in \(item.name) to v\(item.to)") { $0[path] = item.after }
            }
        }
    }
}

import SwiftUI
import OneRoofCore

// LAB-2630 / LAB-2631 / LAB-2632 · V2 F9 · Versions in the workbench: "Compare with…" (the saved file or a History
// entry from git) drawn over the canvas, the Parts section of the palette (save a pattern frame as a part, use one
// linked, update, detach), and ⇧⌘K search over every recipe of the project. The state lives in its own observable
// object (`model.versions`), the actions in this extension, so the shared workbench files gain only a few lines.

/// ⇧⌘K state.
public struct ProjectSearchState: Equatable {
    public var query = ""
    public var index = 0
}

@Observable
public final class WorkbenchVersions {
    /// The version being compared with: its graph and a label ("saved", "75e1edb").
    public internal(set) var base: (graph: Graph, label: String)? = nil
    /// The overlay, rebuilt when the canvas changes while comparing.
    @ObservationIgnored private var cached: (graph: Graph, layout: GraphLayout, overlay: DiffOverlay)?

    // History
    public var historyOpen = false
    public internal(set) var history: [HistoryEntry] = []
    public internal(set) var historyNote: String?

    // Parts
    public internal(set) var parts: [Part] = []
    /// The id typed for "Save frame as part".
    public var newPartId = ""
    public internal(set) var partsNote: String?
    /// LAB-2672 · "Bump all users": the preview (each recipe's diff), shown before anything is written.
    public internal(set) var bumpPlan: PartsBump.Plan?
    /// The recipe files bumped from here, one undo step each.
    @ObservationIgnored public let bumpSession = PartsBump.Session()

    // ⇧⌘K
    public var projectSearch: ProjectSearchState?
    @ObservationIgnored var index: ProjectIndex?

    /// The project folder (holds `recipes/`, `parts/`, `models.yaml`); else derived from the model's definition.
    public var projectRoot: URL?
    /// The recipe file on disk, for History; else the model's definition.
    public var recipeURL: URL?
    /// Opens another recipe at a block (the app's job); without it a hit elsewhere is named under the canvas.
    @ObservationIgnored public var openHit: ((BlockHit) -> Void)?

    public init() {}

    func overlay(graph: Graph, layout: GraphLayout) -> DiffOverlay? {
        guard let base else { return nil }
        if let c = cached, c.graph == graph, c.layout == layout, c.overlay.label == base.label { return c.overlay }
        let o = DiffOverlay(label: base.label, base: base.graph, current: graph, layout: layout)
        cached = (graph, layout, o)
        return o
    }
}

public extension WorkbenchModel {
    var projectRoot: URL? { versions.projectRoot ?? definitionURL.map(ViewStateStore.project(for:)) }
    var recipeFile: URL? { versions.recipeURL ?? definitionURL }

    // MARK: Compare with… (LAB-2630)

    /// The overlay for the canvas as it is now, or nil when not comparing.
    var diffOverlay: DiffOverlay? { versions.overlay(graph: graph, layout: layout) }

    func compare(with base: Graph, label: String) {
        versions.base = (base, label)
        if let o = diffOverlay { announce(o.announcement) }
    }

    /// Compare with the file as it was opened (or last applied from YAML).
    func compareWithSaved() {
        guard let data = original else { message = "Nothing saved to compare with."; return }
        guard let g = fail({ try codec.graph(from: data) }) else { return }
        compare(with: g, label: "saved")
    }

    func closeCompare() {
        guard versions.base != nil else { return }
        versions.base = nil
        announce("Compare closed")
    }

    /// Reads the recipe's history from git (newest first) and opens the History list.
    func openHistory() {
        versions.historyOpen = true
        guard let url = recipeFile else { versions.history = []; versions.historyNote = "This recipe is not saved in a project yet."; return }
        versions.history = RecipeHistory.entries(for: url)
        versions.historyNote = versions.history.isEmpty ? "No history: \(url.lastPathComponent) is not committed in a git repository." : nil
    }

    func compare(with entry: HistoryEntry) {
        guard let url = recipeFile else { return }
        guard let g = fail({ try RecipeHistory.graph(at: entry, near: url, codec: codec) }) else { return }
        compare(with: g, label: entry.short)
    }

    /// Ship's "What changed" for the comparison open now.
    var whatChangedText: String? {
        diffOverlay.map { $0.diff.whatChanged(title: "in \(title) since \($0.label)") }
    }

    // MARK: Parts (LAB-2631)

    var partsLibrary: PartsLibrary? { projectRoot.map(PartsLibrary.init(project:)) }

    func reloadParts() { versions.parts = partsLibrary?.list() ?? [] }

    /// The pattern frame "Save as part" would save: the selected frame, or the one group a selected block is in.
    var partCandidateFrame: GraphFrame? {
        if case .frame(let f) = selection, let fr = graph.frame(f), fr.kind == .pattern, fr.id != "pattern" { return fr }
        let ids = selection.blockIds
        guard !ids.isEmpty else { return nil }
        return graph.frames.first { $0.kind == .pattern && $0.id.hasPrefix("group:") && ids.isSubset(of: Set($0.members)) }
    }

    /// Saves the candidate frame (or, with blocks selected and no group round them, a new group of them) as a part,
    /// a new version when the id exists, and links the frame to it: one undo step.
    @discardableResult
    func saveAsPart(_ id: String) -> PartRef? {
        guard let lib = partsLibrary else { message = "Save the recipe in a project first: parts live in its parts/ folder."; return nil }
        let id = id.trimmingCharacters(in: .whitespaces)
        var frame = partCandidateFrame?.id
        var g = graph
        if frame == nil {
            let ids = graph.blocks.map(\.id).filter { selection.blockIds.contains($0) }
            guard !ids.isEmpty else { message = "Select a pattern frame or the blocks to save as a part."; return nil }
            let f = "group:" + id.replacingOccurrences(of: "-", with: "_")
            g.frames.append(GraphFrame(id: f, kind: .pattern, members: ids))
            frame = f
        }
        guard let saved = fail({ try lib.save(frame: frame!, of: g, as: id, note: nil) }) else { return nil }
        let (linked, ref) = saved
        _ = fail { try editor.apply("Save as part \(ref)") { gg, l in
            gg = linked
            l.frames = FrameMembership.fitted(gg, l)
        } }
        reloadParts()
        versions.partsNote = "Saved \(ref) to parts/\(id).yaml"
        announce("Saved \(ref)")
        return ref
    }

    /// Uses `version` of a part: a linked copy, placed by Tidy beside the recipe, one undo step.
    @discardableResult
    func usePart(_ id: String, version: Int) -> PartUse? {
        guard let p = versions.parts.first(where: { $0.id == id }) ?? partsLibrary?.part(id) else { message = "No part \(id)."; return nil }
        let use: PartUse? = fail { try editor.apply("Use part \(PartRef(id, version))") { g, l -> PartUse in
            let u = try Parts.insert(p, version: version, into: &g)
            l = TidyLayout().layout(g, existing: l, scope: .unplaced)
            l.frames = FrameMembership.fitted(g, l)
            return u
        } }
        if let use {
            selection = .frame(use.frame)
            announce("Added \(use.ref), linked")
        }
        return use
    }

    func partStatus(_ use: PartUse) -> PartStatus {
        Parts.status(use, in: graph, part: versions.parts.first { $0.id == use.ref.id })
    }

    /// Moves a use to another version of its part (one undo step); outside wires that no longer fit are named.
    func updatePart(_ use: PartUse, to version: Int) {
        guard let p = versions.parts.first(where: { $0.id == use.ref.id }) else { message = "No part \(use.ref.id)."; return }
        let dropped: [GraphWire]? = fail { try editor.apply("Update \(use.ref.id) to v\(version)") { g, l -> [GraphWire] in
            let d = try Parts.update(use, to: version, part: p, in: &g)
            l = TidyLayout().layout(g, existing: l.pruned(to: g), scope: .unplaced)
            l.frames = FrameMembership.fitted(g, l)
            return d
        } }
        guard let dropped else { return }
        if dropped.isEmpty { announce("Updated to \(PartRef(use.ref.id, version))") }
        else { message = "Updated to \(PartRef(use.ref.id, version)); \(dropped.count) wire\(dropped.count == 1 ? "" : "s") no longer fit: \(dropped.map(\.id).joined(separator: ", "))"; messageIsWarning = true }
    }

    func detachPart(_ use: PartUse) {
        _ = fail { try editor.apply("Detach \(use.ref)") { g, _ in Parts.detach(use, in: &g) } }
        announce("Detached \(use.ref): the copy is the recipe's own now")
    }

    // MARK: Bump all users (LAB-2672)

    /// Plans bumping every recipe pinned to an older version of `id` to its latest: nothing is written yet; the
    /// preview lists each recipe's diff. The recipe open here is bumped on the canvas instead (its own undo step,
    /// saved with the canvas), so an unsaved edit is never overwritten from disk.
    func previewBumpAll(_ id: String) {
        guard let lib = partsLibrary else { message = "Parts need a project."; return }
        do {
            var plan = try PartsBump.plan(part: id, in: lib)
            let open = recipeFile?.standardizedFileURL
            plan.items.removeAll { $0.recipe.standardizedFileURL == open }
            versions.bumpPlan = plan
            let here = graph.partUses.filter { $0.ref.id == id && partStatus($0) != .current }.count
            announce(plan.summary + (here > 0 ? " · and this recipe on the canvas" : ""))
        } catch { message = (error as? LocalizedError)?.errorDescription ?? "\(error)"; messageIsWarning = true }
    }

    /// Applies the previewed bump: the other recipes' files (one undo step each on the bump stack), then this
    /// recipe's uses on the canvas (one undo step on the canvas stack).
    func applyBumpAll() {
        guard let plan = versions.bumpPlan else { return }
        do { try versions.bumpSession.apply(plan) } catch {
            message = (error as? LocalizedError)?.errorDescription ?? "\(error)"; messageIsWarning = true; return
        }
        if let p = versions.parts.first(where: { $0.id == plan.part }) ?? partsLibrary?.part(plan.part) {
            let behind = graph.partUses.filter { $0.ref.id == plan.part && $0.ref.version < p.latest && partStatus($0) != .current }
            if !behind.isEmpty {
                _ = fail { try editor.apply("Bump \(plan.part) in this recipe to v\(p.latest)") { g, l in
                    for frame in behind.map(\.frame) {
                        guard let u = g.partUses.first(where: { $0.frame == frame }) else { continue }
                        if case .edited = Parts.status(u, in: g, part: p) { continue }
                        _ = try Parts.update(u, to: p.latest, part: p, in: &g)
                    }
                    l = TidyLayout().layout(g, existing: l.pruned(to: g), scope: .unplaced)
                    l.frames = FrameMembership.fitted(g, l)
                } }
            }
        }
        versions.bumpPlan = nil
        announce("Bumped \(plan.items.count) recipe\(plan.items.count == 1 ? "" : "s") to \(PartRef(plan.part, plan.latest)); each is one undo")
    }

    func cancelBumpAll() { versions.bumpPlan = nil }

    /// Undo the last recipe file bumped from here.
    func undoLastBump() { versions.bumpSession.undo.undo() }

    // MARK: ⇧⌘K project search (LAB-2632)

    func openProjectSearch() {
        guard let root = projectRoot else { message = "Search needs a project: open a recipe from a project folder."; return }
        if versions.index?.root != root { versions.index = ProjectIndex.load(project: root) }
        versions.projectSearch = ProjectSearchState()
    }

    /// The index again (after saves elsewhere); the panel reads it on open.
    func reloadProjectIndex() { versions.index = projectRoot.map { ProjectIndex.load(project: $0) } }

    var projectSearchResults: [BlockHit] {
        guard let s = versions.projectSearch, let ix = versions.index else { return [] }
        return ProjectBlockSearch.search(s.query, in: ix, limit: 50)
    }

    func moveProjectSearch(_ d: Int) {
        guard var s = versions.projectSearch else { return }
        let n = projectSearchResults.count
        guard n > 0 else { return }
        s.index = (s.index + d + n) % n
        versions.projectSearch = s
    }

    /// Goes to the hit: in this recipe, selects and shows the block; elsewhere, asks the app to open that recipe.
    func commitProjectSearch(_ chosen: BlockHit? = nil) {
        let results = projectSearchResults
        guard let hit = chosen ?? (results.indices.contains(versions.projectSearch?.index ?? 0) ? results[versions.projectSearch?.index ?? 0] : nil) else { return }
        versions.projectSearch = nil
        let here = recipeFile.map { $0.standardizedFileURL.path == hit.url.standardizedFileURL.path } ?? (hit.recipe == graph.settings["recipe"]?.string)
        if here, graph.block(hit.block) != nil {
            selection = .block(hit.block)
            zoomToSelection(onlyIfHidden: true)
            announce("\(hit.label) in \(hit.recipe): \(hit.why)")
        } else if let open = versions.openHit {
            open(hit)
        } else {
            message = "\(hit.label) is in \(hit.recipe) (\(hit.url.lastPathComponent)): \(hit.why)"
            messageIsWarning = false
        }
    }

    func cancelProjectSearch() { versions.projectSearch = nil }
}

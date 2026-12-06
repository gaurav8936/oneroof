import Foundation

// LAB-2590 · V2 F1 part 2 · The files beside a definition, per decisions D64 and D67:
//   • `<name>.layout.json` — committed: positions, frame rectangles, ghosts, and the canvas-only frames (zones, lanes)
//     the recipe file cannot hold. Stable key order (sorted), a final newline, so the same layout writes the same bytes.
//     No zoom, scroll, collapsed state or selection: those are per person.
//   • `<project>/.oneroof/view.json` — ignored (the folder carries its own `.gitignore` of `*`): zoom, scroll,
//     collapsed frames and selection, per definition file, keyed by its path relative to the project.
//   • `<name>.notes.json` — committed: a note per block, keyed by stable block id (D64).
// Deleting the layout sidecar loses only positions: Tidy rebuilds them (§ 13.1).

/// The committed layout sidecar's shape (D67). `GraphLayout`'s own decoder reads it (missing keys read as empty), so
/// older readers still open it.
public struct CommittedLayout: Codable, Equatable, Sendable {
    public var version: Int
    public var positions: [BlockID: GraphPoint]
    public var frames: [FrameID: GraphRect]
    public var ghosts: [Block]?
    /// Zones and lanes: drawn on the canvas, not (yet) in the recipe format.
    public var canvasFrames: [GraphFrame]?
    /// V2 F3: wires that touch a ghost (an empty slot's suggested wiring); the recipe file never holds them.
    public var ghostWires: [GraphWire]?

    enum CodingKeys: String, CodingKey { case version, positions, frames, ghosts, canvasFrames = "canvas_frames", ghostWires = "ghost_wires" }

    public init(_ g: Graph, _ l: GraphLayout) {
        version = GraphLayout.formatVersion
        let pruned = l.pruned(to: g)
        positions = pruned.positions
        frames = pruned.frames
        let gs = g.ghosts.isEmpty ? l.ghosts : g.ghosts
        ghosts = gs.isEmpty ? nil : gs
        // A group's async lane (V2 F3) is in the recipe file, so it is not a canvas-only frame.
        let extra = g.frames.filter { ($0.kind == .zone || $0.kind == .lane) && !$0.id.hasPrefix("group:") }
        canvasFrames = extra.isEmpty ? nil : extra.sorted { $0.id < $1.id }
        let gids = Set(gs.map(\.id))
        let gw = g.wires.filter { gids.contains($0.from.block) || gids.contains($0.to.block) }
        ghostWires = gw.isEmpty ? nil : gw
    }
}

public enum CanvasSidecars {
    static func encoder() -> JSONEncoder {
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]; return e
    }

    // MARK: layout.json

    public static func layoutData(_ g: Graph, _ l: GraphLayout) throws -> Data {
        try encoder().encode(CommittedLayout(g, l)) + Data("\n".utf8)
    }

    public static func writeLayout(_ g: Graph, _ l: GraphLayout, definition: URL) throws {
        try layoutData(g, l).write(to: LayoutSidecar.url(for: definition), options: .atomic)
    }

    /// The layout and the canvas-only frames, or empty ones when there is no sidecar.
    public static func readLayout(definition: URL) throws -> (layout: GraphLayout, canvasFrames: [GraphFrame]) {
        let url = LayoutSidecar.url(for: definition)
        guard FileManager.default.fileExists(atPath: url.path) else { return (GraphLayout(), []) }
        let d = try Data(contentsOf: url)
        let l = try JSONDecoder().decode(GraphLayout.self, from: d)
        let extra = (try? JSONDecoder().decode(CommittedLayout.self, from: d))?.canvasFrames ?? []
        return (l, extra)
    }

    /// The sidecar's wires to and from ghosts (V2 F3), or none.
    public static func readGhostWires(definition: URL) -> [GraphWire] {
        let url = LayoutSidecar.url(for: definition)
        guard let d = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode(CommittedLayout.self, from: d))?.ghostWires ?? []
    }

    /// The graph with the sidecar's ghost wires added: only those whose two ends exist, and never a second wire with an
    /// id the graph already has.
    public static func merging(ghostWires ws: [GraphWire], into g: Graph) -> Graph {
        var out = g
        let ids = Set((g.blocks + g.ghosts).map(\.id)), wids = Set(g.wires.map(\.id))
        for w in ws where ids.contains(w.from.block) && ids.contains(w.to.block) && !wids.contains(w.id) { out.wires.append(w) }
        return out
    }

    /// The graph with the sidecar's zones and lanes added (members the graph no longer has are dropped).
    public static func merging(_ frames: [GraphFrame], into g: Graph) -> Graph {
        var out = g
        let ids = Set((g.blocks + g.ghosts).map(\.id))
        for f in frames where g.frame(f.id) == nil {
            var f2 = f; f2.members = f.members.filter { ids.contains($0) }
            out.frames.append(f2)
        }
        return out
    }

    // MARK: notes.json (D64)

    /// `recipes/<name>.yaml` → `recipes/<name>.notes.json`.
    public static func notesURL(for definition: URL) -> URL {
        let base = ["yaml", "yml", "json"].contains(definition.pathExtension) ? definition.deletingPathExtension() : definition
        return base.deletingLastPathComponent().appendingPathComponent(base.lastPathComponent + ".notes.json")
    }

    public static func notesData(_ notes: [BlockID: String]) throws -> Data {
        try encoder().encode(notes.filter { !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) + Data("\n".utf8)
    }

    public static func readNotes(definition: URL) throws -> [BlockID: String] {
        let url = notesURL(for: definition)
        guard FileManager.default.fileExists(atPath: url.path) else { return [:] }
        return try JSONDecoder().decode([BlockID: String].self, from: Data(contentsOf: url))
    }

    /// Writes the notes, or removes the file when there are none.
    public static func writeNotes(_ notes: [BlockID: String], definition: URL) throws {
        let url = notesURL(for: definition)
        let kept = notes.filter { !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        if kept.isEmpty { try? FileManager.default.removeItem(at: url); return }
        try notesData(kept).write(to: url, options: .atomic)
    }
}

// MARK: - Per-person view state (.oneroof/view.json, ignored)

/// What one person last saw of one definition file.
public struct CanvasViewState: Codable, Equatable, Sendable {
    public var zoom: Double
    /// The graph point at the viewport's top-left corner.
    public var scrollX: Double
    public var scrollY: Double
    public var collapsed: [FrameID]
    /// Stable ids: blocks, a wire, or a frame.
    public var selection: [String]
    public init(zoom: Double = 1, scrollX: Double = 0, scrollY: Double = 0, collapsed: [FrameID] = [], selection: [String] = []) {
        self.zoom = zoom; self.scrollX = scrollX; self.scrollY = scrollY; self.collapsed = collapsed.sorted(); self.selection = selection
    }
}

public struct ProjectViewState: Codable, Equatable, Sendable {
    public var version: Int
    /// Keyed by the definition's path relative to the project (`recipes/docket-change-to-action.yaml`).
    public var files: [String: CanvasViewState]
    public init(files: [String: CanvasViewState] = [:]) { version = 1; self.files = files }
}

public enum ViewStateStore {
    /// `<project>/.oneroof/view.json`.
    public static func url(project: URL) -> URL { project.appendingPathComponent(".oneroof/view.json") }

    /// The project a definition belongs to: the folder above `recipes/` (or the definition's own folder).
    public static func project(for definition: URL) -> URL {
        let dir = definition.deletingLastPathComponent()
        return ["recipes", "intake", "evals", "train", "agents", "ship"].contains(dir.lastPathComponent) ? dir.deletingLastPathComponent() : dir
    }

    public static func key(for definition: URL, project: URL) -> String {
        let r = project.standardizedFileURL.path, f = definition.standardizedFileURL.path
        return f.hasPrefix(r + "/") ? String(f.dropFirst(r.count + 1)) : definition.lastPathComponent
    }

    public static func read(project: URL) -> ProjectViewState {
        guard let d = try? Data(contentsOf: url(project: project)), let s = try? JSONDecoder().decode(ProjectViewState.self, from: d) else { return ProjectViewState() }
        return s
    }

    public static func state(for definition: URL) -> CanvasViewState? {
        let p = project(for: definition)
        return read(project: p).files[key(for: definition, project: p)]
    }

    public static func data(_ s: ProjectViewState) throws -> Data { try CanvasSidecars.encoder().encode(s) + Data("\n".utf8) }

    /// Merges one file's state into the project's view.json. The folder gets a `.gitignore` of `*` so it is never
    /// committed, whatever the repo's own ignore file says (D67).
    public static func write(_ s: CanvasViewState, for definition: URL) throws {
        let p = project(for: definition)
        let dir = p.appendingPathComponent(".oneroof")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let ignore = dir.appendingPathComponent(".gitignore")
        if !FileManager.default.fileExists(atPath: ignore.path) { try Data("*\n".utf8).write(to: ignore, options: .atomic) }
        var all = read(project: p)
        all.files[key(for: definition, project: p)] = s
        try data(all).write(to: url(project: p), options: .atomic)
    }
}

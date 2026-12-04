import Foundation

// LAB-2519 / LAB-2596 / LAB-2597 / LAB-2601 · V2 F1 part 2 · The canvas edits part 1 left out, each ONE undo step on
// the editor's single stack: frame-aware moves (membership by drag, design reference V2 § 7), adding a block already
// wired (⌘K and the palette that opens when a wire is released on empty canvas, § 14), wiring to the next block
// (⌥→ / ⌥↓), filling a slot (a ghost), a model file from Finder, zone and lane frames, and replacing the graph from the
// YAML view (§ 13.3 rule 3). Pure logic: no AppKit or SwiftUI.

/// A region with a policy (gap analysis § 3 row 3): the data class it holds.
public enum DataClass: String, CaseIterable, Codable, Sendable {
    case `public`, synthetic, confidential, restricted
}

public extension GraphFrame {
    /// A zone's data class (`properties.class`).
    var dataClass: DataClass? { properties["class"]?.string.flatMap(DataClass.init(rawValue:)) }
}

/// Which frames a block joins or leaves when it is dragged (§ 7: "dragging a block out of a pattern frame warns that the
/// pattern's rule stops applying").
public enum FrameMembership {
    public struct Change: Equatable, Sendable {
        public let frame: FrameID
        public let kind: FrameKind
        public let block: BlockID
        public let joined: Bool
        public init(frame: FrameID, kind: FrameKind, block: BlockID, joined: Bool) {
            self.frame = frame; self.kind = kind; self.block = block; self.joined = joined
        }
        /// Leaving a pattern frame: the warning of § 7.
        public var isWarning: Bool { !joined && kind == .pattern }
    }

    /// For blocks moved to `moved` (their new rectangles), compared with the frames as they were drawn (`frames`):
    /// a member whose centre is now outside its frame leaves it; a block whose centre is now inside a frame it is not in
    /// joins it. A frame whose members all move together moves with them and changes nothing.
    public static func changes(_ g: Graph, frames: [FrameID: CanvasRect], moved: [BlockID: CanvasRect]) -> [Change] {
        var out: [Change] = []
        for f in g.frames {
            guard let r = frames[f.id] else { continue }
            let members = Set(f.members)
            if !members.isEmpty && members.isSubset(of: Set(moved.keys)) { continue }
            for id in moved.keys.sorted() {
                let inside = r.contains(moved[id]!.mid)
                if members.contains(id) && !inside { out.append(Change(frame: f.id, kind: f.kind, block: id, joined: false)) }
                if !members.contains(id) && inside { out.append(Change(frame: f.id, kind: f.kind, block: id, joined: true)) }
            }
        }
        return out
    }

    /// Frame rectangles fitted round their members (Tidy's padding rules); a frame left with no members keeps the
    /// rectangle it had, so it does not vanish under the pointer.
    public static func fitted(_ g: Graph, _ l: GraphLayout) -> [FrameID: GraphRect] {
        let kind = Dictionary((g.blocks + g.ghosts + l.ghosts).map { ($0.id, $0.kind) }, uniquingKeysWith: { a, _ in a })
        var out = TidyLayout().frameRects(g, positions: l.positions, kind: kind)
        for f in g.frames where out[f.id] == nil { if let old = l.frames[f.id] { out[f.id] = old } }
        return out
    }

    /// What the frames look like now: the sidecar's rectangle, else fitted.
    public static func current(_ g: Graph, _ l: GraphLayout) -> [FrameID: CanvasRect] {
        let fit = fitted(g, l)
        var out: [FrameID: CanvasRect] = [:]
        for f in g.frames { if let r = l.frames[f.id] ?? fit[f.id] { out[f.id] = CanvasRect(r) } }
        return out
    }

    /// The sentence under the canvas (and announced) for a set of changes, or nil when nothing changed.
    public static func sentence(_ cs: [Change], in g: Graph) -> String? {
        guard !cs.isEmpty else { return nil }
        func name(_ b: BlockID) -> String { g.block(b)?.label ?? b }
        func frame(_ c: Change) -> String {
            let f = g.frame(c.frame)
            switch c.kind {
            case .pattern: return "pattern \(f?.pattern ?? c.frame.replacingOccurrences(of: "group:", with: ""))"
            case .budget: return "the budget"
            case .lane: return "lane \(c.frame.replacingOccurrences(of: "lane:", with: ""))"
            case .zone: return "the \(f?.dataClass?.rawValue ?? "data") zone"
            }
        }
        if let w = cs.first(where: \.isWarning) {
            return "\(name(w.block)) left \(frame(w)): the pattern's rule no longer applies to it. ⌘Z puts it back."
        }
        return cs.map { "\(name($0.block)) \($0.joined ? "joined" : "left") \(frame($0))" }.joined(separator: " · ")
    }
}

/// Where ⌥→ and ⌥↓ go (§ 14: "⌥→ to the next block, ⌥↓ to the one below").
public enum CanvasDirection: Sendable { case right, down }

public enum CanvasNavigation {
    /// The nearest block in `direction` from `id`: to the right (centre further right, small vertical offset
    /// preferred) or below (centre lower, small horizontal offset preferred). Ties by id.
    public static func neighbour(of id: BlockID, _ direction: CanvasDirection, in scene: CanvasScene) -> BlockID? {
        guard let me = scene.placed(id) else { return nil }
        let c = me.rect.mid
        var best: (BlockID, Double)?
        for b in scene.blocks where b.block.id != id && !b.isGhost {
            let m = b.rect.mid
            let dx = m.x - c.x, dy = m.y - c.y
            let score: Double
            switch direction {
            case .right: guard dx > 1 else { continue }; score = dx + 2 * abs(dy)
            case .down: guard dy > 1 else { continue }; score = dy + 2 * abs(dx)
            }
            if best == nil || score < best!.1 - 1e-9 || (abs(score - best!.1) <= 1e-9 && b.block.id < best!.0) { best = (b.block.id, score) }
        }
        return best?.0
    }

    /// Blocks (and ghosts) whose rectangles meet `rect`: the marquee.
    public static func blocks(in rect: CanvasRect, scene: CanvasScene) -> [BlockID] {
        scene.blocks.filter { $0.rect.intersects(rect) }.map(\.block.id)
    }

    /// The box round some blocks (zoom to selection).
    public static func bounds(of ids: some Sequence<BlockID>, in scene: CanvasScene) -> CanvasRect? {
        var u: CanvasRect?
        for id in ids { if let r = scene.placed(id)?.rect { u = u.map { $0.union(r) } ?? r } }
        return u
    }

    /// Zoom and pan that show `rect` centred in `viewport`, with `margin` points round it, clamped to the zoom range.
    public static func fit(_ rect: CanvasRect, viewport: (width: Double, height: Double), margin: Double = 32,
                           minZoom: Double = 0.25, maxZoom: Double = 1.25) -> (zoom: Double, panX: Double, panY: Double) {
        let w = max(rect.width, 1), h = max(rect.height, 1)
        let z = min(maxZoom, max(minZoom, min((viewport.width - 2 * margin) / w, (viewport.height - 2 * margin) / h)))
        return (z, (viewport.width - w * z) / 2 - rect.x * z, (viewport.height - h * z) / 2 - rect.y * z)
    }
}

/// How much a block shows at a zoom (research § 3.2): everything at 50 % and above; the label only (no sub-line, no
/// ports) from 30 %; below 30 %, coloured bars and frames only.
public enum CanvasDetail: Int, Comparable, Sendable {
    case bars = 0, labels = 1, full = 2
    public static func level(_ zoom: Double) -> CanvasDetail { zoom >= 0.5 ? .full : zoom >= 0.3 ? .labels : .bars }
    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    /// Condition chips hide below 60 %, except red ones (send-backs, wires with a problem).
    public static func showsChip(zoom: Double, red: Bool) -> Bool { red || zoom >= 0.6 }
}

/// The overview in the bottom-right corner for graphs over about 30 blocks (gap analysis E6, LAB-2652): the graph
/// scaled into a fixed box, the viewport as a rectangle, and click-to-pan.
public struct MinimapGeometry: Equatable, Sendable {
    public static let threshold = 30
    public static let size = (width: 184.0, height: 120.0)
    public let world: CanvasRect
    public let scale: Double
    public let offset: CanvasPoint

    public static func shows(blockCount: Int) -> Bool { blockCount > threshold }

    /// `bounds` is the graph's extent; the viewport is included so its rectangle never leaves the map.
    public init(bounds: CanvasRect, viewport: CanvasRect, width: Double = MinimapGeometry.size.width, height: Double = MinimapGeometry.size.height, inset: Double = 6) {
        let w = bounds.union(viewport)
        world = w
        scale = min((width - 2 * inset) / max(w.width, 1), (height - 2 * inset) / max(w.height, 1))
        offset = CanvasPoint(inset + ((width - 2 * inset) - w.width * scale) / 2, inset + ((height - 2 * inset) - w.height * scale) / 2)
    }

    public func toMap(_ p: CanvasPoint) -> CanvasPoint { CanvasPoint((p.x - world.x) * scale + offset.x, (p.y - world.y) * scale + offset.y) }
    public func toMap(_ r: CanvasRect) -> CanvasRect {
        let o = toMap(CanvasPoint(r.x, r.y))
        return CanvasRect(x: o.x, y: o.y, width: r.width * scale, height: r.height * scale)
    }
    public func toGraph(_ p: CanvasPoint) -> CanvasPoint { CanvasPoint((p.x - offset.x) / scale + world.x, (p.y - offset.y) / scale + world.y) }

    /// The pan that centres the viewport on the graph point under a click on the map.
    public func pan(centringOn mapPoint: CanvasPoint, zoom: Double, viewport: (width: Double, height: Double)) -> (x: Double, y: Double) {
        let g = toGraph(mapPoint)
        return (viewport.width / 2 - g.x * zoom, viewport.height / 2 - g.y * zoom)
    }
}

// MARK: - Editor: the part 2 edits

public extension GraphEditor {
    /// Move blocks; frames follow their members, and membership changes by where each block's centre lands (§ 7).
    @discardableResult
    func moveBlocks(_ moves: [BlockID: GraphPoint], name: String = "Move") -> [FrameMembership.Change] {
        (try? apply(name) { g, l -> [FrameMembership.Change] in
            let before = FrameMembership.current(g, l)
            var rects: [BlockID: CanvasRect] = [:]
            let kinds = Dictionary((g.blocks + g.ghosts + l.ghosts).map { ($0.id, $0.kind) }, uniquingKeysWith: { a, _ in a })
            for (id, p) in moves.sorted(by: { $0.key < $1.key }) {
                guard let k = kinds[id] else { continue }
                let q = GraphPoint(x: CanvasMetrics.snap(p.x), y: CanvasMetrics.snap(p.y))
                l.positions[id] = q
                rects[id] = CanvasRect(x: q.x, y: q.y, width: CanvasMetrics.blockWidth(k), height: CanvasMetrics.blockHeight)
            }
            let changes = FrameMembership.changes(g, frames: before, moved: rects)
            Self.applyMembership(changes, &g)
            l.frames = FrameMembership.fitted(g, l)
            return changes
        }) ?? []
    }

    internal static func applyMembership(_ changes: [FrameMembership.Change], _ g: inout Graph) {
        for c in changes {
            guard let i = g.frames.firstIndex(where: { $0.id == c.frame }) else { continue }
            if c.joined { if !g.frames[i].members.contains(c.block) { g.frames[i].members.append(c.block) } }
            else { g.frames[i].members.removeAll { $0 == c.block } }
        }
    }

    /// Frames a new block at `rect` joins: every frame whose drawn rectangle holds its centre.
    internal static func joining(_ rect: CanvasRect, _ g: Graph, _ l: GraphLayout) -> [FrameID] {
        FrameMembership.current(g, l).filter { $0.value.contains(rect.mid) }.map(\.key).sorted()
    }

    /// The first output of `a` that feeds an input of `b` (in declared order), skipping pairs already wired.
    static func firstPair(_ a: Block, _ b: Block, in g: Graph) -> (PortRef, PortRef)? {
        for o in a.ports.outputs {
            for i in b.ports.inputs where o.type.feeds(i.type) {
                let from = PortRef(a.id, o.name), to = PortRef(b.id, i.name)
                if !g.wires.contains(where: { $0.from == from && $0.to == to }) { return (from, to) }
            }
        }
        return nil
    }

    /// ⌘K and the palette after a wire is released on empty canvas (§ 14): add `t` at `p` and, in the same undo step,
    /// wire `from` into its first compatible input (or, with no `from`, nothing). Refused when `from` fits no input.
    @discardableResult
    func add(_ t: BlockTemplate, at p: GraphPoint, wiredFrom from: PortRef?) throws -> BlockID {
        if let from {
            guard let src = graph.block(from.block), let o = src.ports.output(from.port) else { throw GraphEditError.notAnOutput(from) }
            guard t.block(id: "_probe").ports.inputs.contains(where: { o.type.feeds($0.type) }) else {
                throw GraphEditError.noMatchingPorts("\(t.label) takes no \(o.type): it cannot be wired from \(src.label).")
            }
        }
        return try apply(from == nil ? "Add \(t.label)" : "Add \(t.label), wired") { g, l in
            let id = Self.freshId(t.part == .role ? t.id : t.label, in: g)
            let b = t.block(id: id)
            g.blocks.append(b)
            let q = GraphPoint(x: CanvasMetrics.snap(p.x), y: CanvasMetrics.snap(p.y))
            l.positions[id] = q
            let r = CanvasRect(x: q.x, y: q.y, width: CanvasMetrics.blockWidth(b.kind), height: CanvasMetrics.blockHeight)
            for f in Self.joining(r, g, l) { if let i = g.frames.firstIndex(where: { $0.id == f }) { g.frames[i].members.append(id) } }
            if let from, let o = g.block(from.block)?.ports.output(from.port), let input = b.ports.inputs.first(where: { o.type.feeds($0.type) }) {
                let wid = Self.freshWireId(from.block, id, in: g)
                g.wires.append(GraphWire(id: wid, from: from, to: PortRef(id, input.name), isSendBack: false))
            }
            l.frames = FrameMembership.fitted(g, l)
            return id
        }
    }

    /// Add `t` after block `after` (one step right of it, or below when something sits there), wired from the first
    /// output that fits; when none fits it is added unwired. Returns the new id.
    @discardableResult
    func add(_ t: BlockTemplate, after: BlockID) throws -> BlockID {
        guard let src = graph.block(after), let p = layout.positions[after] else { throw GraphEditError.unknownBlock(after) }
        let probe = t.block(id: "_probe")
        let out = src.ports.outputs.first { o in probe.ports.inputs.contains { o.type.feeds($0.type) } }
        var at = GraphPoint(x: p.x + CanvasMetrics.blockWidth(src.kind) + 56, y: p.y)
        let taken = (graph.blocks + graph.ghosts).compactMap { b in layout.positions[b.id].map { CanvasRect(x: $0.x, y: $0.y, width: CanvasMetrics.blockWidth(b.kind), height: CanvasMetrics.blockHeight) } }
        var r = CanvasRect(x: at.x, y: at.y, width: CanvasMetrics.blockWidth(t.kind), height: CanvasMetrics.blockHeight)
        while taken.contains(where: { $0.insetBy(-4).intersects(r) }) { at.y += CanvasMetrics.blockHeight + 44; r.y = at.y }
        return try add(t, at: at, wiredFrom: out.map { PortRef(after, $0.name) })
    }

    /// ⌥→ / ⌥↓: wire `from` to `to` through the first output → input pair that type-checks.
    @discardableResult
    func connectBlocks(_ from: BlockID, _ to: BlockID) throws -> WireID {
        guard let a = graph.block(from) else { throw GraphEditError.unknownBlock(from) }
        guard let b = graph.block(to) else { throw GraphEditError.unknownBlock(to) }
        guard from != to else { throw GraphEditError.sameBlock }
        guard let pair = Self.firstPair(a, b, in: graph) else {
            throw GraphEditError.noMatchingPorts("\(a.label) gives nothing \(b.label) takes (or every fitting pair is already wired).")
        }
        return try connect(pair.0, pair.1)
    }

    /// Fill a slot (a ghost, § 3 "an empty slot") with a palette block: it takes the ghost's place, frames and wires.
    /// Refused when a wire into or out of the slot finds no port of the right type on the new block.
    @discardableResult
    func fill(slot: BlockID, with t: BlockTemplate) throws -> BlockID {
        guard let ghost = graph.ghosts.first(where: { $0.id == slot }) ?? layout.ghosts.first(where: { $0.id == slot }) else {
            throw GraphEditError.unknownBlock(slot)
        }
        let probe = t.block(id: "_probe")
        func outType(_ r: PortRef) -> PortType { graph.block(r.block)?.ports.output(r.port)?.type ?? .untyped }
        func inType(_ r: PortRef) -> PortType { graph.block(r.block)?.ports.input(r.port)?.type ?? .untyped }
        for w in graph.wires where w.to.block == slot {
            guard probe.ports.inputs.contains(where: { outType(w.from).feeds($0.type) }) else {
                throw GraphEditError.noMatchingPorts("\(t.label) takes no \(outType(w.from)): it does not fit this slot.")
            }
        }
        for w in graph.wires where w.from.block == slot {
            guard probe.ports.outputs.contains(where: { $0.type.feeds(inType(w.to)) }) else {
                throw GraphEditError.noMatchingPorts("\(t.label) gives no \(inType(w.to)): it does not fit this slot.")
            }
        }
        return try apply("Fill \(ghost.label) with \(t.label)") { g, l in
            let id = Self.freshId(t.part == .role ? t.id : t.label, in: g)
            let b = t.block(id: id)
            g.ghosts.removeAll { $0.id == slot }
            l.ghosts.removeAll { $0.id == slot }
            g.blocks.append(b)
            l.positions[id] = l.positions[slot] ?? GraphPoint(x: 0, y: 0)
            l.positions[slot] = nil
            for i in g.wires.indices {
                if g.wires[i].to.block == slot {
                    let t = g.block(g.wires[i].from.block)?.ports.output(g.wires[i].from.port)?.type ?? .untyped
                    g.wires[i].to = PortRef(id, b.ports.inputs.first { t.feeds($0.type) }!.name)
                }
                if g.wires[i].from.block == slot {
                    let t = g.block(g.wires[i].to.block)?.ports.input(g.wires[i].to.port)?.type ?? .untyped
                    g.wires[i].from = PortRef(id, b.ports.outputs.first { $0.type.feeds(t) }!.name)
                }
            }
            for i in g.frames.indices { g.frames[i].members = g.frames[i].members.map { $0 == slot ? id : $0 } }
            l.frames = FrameMembership.fitted(g, l)
            return id
        }
    }

    /// The model-file kinds a Finder drop accepts (research § 3.4: `.onnx` / `.gguf` → a local-file plug-in).
    static func modelKind(forFile url: URL) -> BlockKind? {
        switch url.pathExtension.lowercased() {
        case "onnx": return .small
        case "gguf": return .lm
        default: return nil
        }
    }

    /// A model file dropped from Finder: on a small-model or language-model block it becomes that block's local-file
    /// plug-in (the role's `model_file`, the PLUG-IN badge); on empty canvas it adds such a block at `p`.
    @discardableResult
    func plugIn(file url: URL, on target: BlockID?, at p: GraphPoint, relativeTo root: URL? = nil) throws -> BlockID {
        guard let kind = Self.modelKind(forFile: url) else {
            throw GraphEditError.noMatchingPorts("Only .onnx and .gguf model files can be dropped on the canvas (\(url.lastPathComponent)).")
        }
        let path: String = {
            guard let root else { return url.path }
            let r = root.standardizedFileURL.path, f = url.standardizedFileURL.path
            return f.hasPrefix(r + "/") ? String(f.dropFirst(r.count + 1)) : f
        }()
        let name = url.deletingPathExtension().lastPathComponent
        if let target {
            guard let b = graph.block(target) else { throw GraphEditError.unknownBlock(target) }
            guard [.small, .lm, .agent].contains(b.kind) else {
                throw GraphEditError.noMatchingPorts("\(b.label) is a \(b.kind.spoken): only a model block takes a model file.")
            }
            return try apply("Plug \(url.lastPathComponent) into \(b.label)") { g, _ in
                let i = g.blocks.firstIndex { $0.id == target }!
                g.blocks[i].tag = .plugIn
                g.blocks[i].properties["model_file"] = .string(path)
                if let role = g.blocks[i].typeRef?.name, let ri = g.roles.firstIndex(where: { $0.id == role }) { g.roles[ri].model = name }
                return target
            }
        }
        let t = kind == .small
            ? BlockTemplate(id: name, kind: .small, label: name, sub: "local file · \(url.lastPathComponent)", inputs: ["pairs"], outputs: ["changes"])
            : BlockTemplate(id: name, kind: .lm, label: name, sub: "local file · \(url.lastPathComponent)", inputs: ["verified"], outputs: ["warrant"])
        return try apply("Add \(url.lastPathComponent)") { g, l in
            let id = Self.freshId(name, in: g)
            var b = t.block(id: id)
            b.tag = .plugIn
            b.properties["model_file"] = .string(path)
            g.blocks.append(b)
            l.positions[id] = GraphPoint(x: CanvasMetrics.snap(p.x), y: CanvasMetrics.snap(p.y))
            l.frames = FrameMembership.fitted(g, l)
            return id
        }
    }

    /// A zone (a region with a data-class policy) or a lane round some blocks, as one undo step. Returns its id.
    @discardableResult
    func addFrame(_ kind: FrameKind, around members: [BlockID], dataClass: DataClass? = nil, name: String? = nil) throws -> FrameID {
        let ids = members.filter { id in graph.block(id) != nil || graph.ghosts.contains(where: { gh in gh.id == id }) }
        guard !ids.isEmpty else { throw GraphEditError.noMatchingPorts("Select one or more blocks to put in a \(kind.rawValue).") }
        guard kind == .zone || kind == .lane else { throw GraphEditError.noMatchingPorts("Budget and pattern frames come from the recipe file.") }
        let stem = kind == .zone ? "zone:\(dataClass?.rawValue ?? "data")" : "lane:\(name ?? "lane")"
        var id = stem, n = 2
        while graph.frame(id) != nil { id = "\(stem)-\(n)"; n += 1 }
        return try apply(kind == .zone ? "Add \(dataClass?.rawValue ?? "data") zone" : "Add lane") { g, l in
            var props: [String: JSONValue] = [:]
            if let c = dataClass { props["class"] = .string(c.rawValue) }
            g.frames.append(GraphFrame(id: id, kind: kind, members: ids.sorted(), properties: props))
            l.frames = FrameMembership.fitted(g, l)
            return id
        }
    }

    /// Remove a frame (zones and lanes; the recipe's own frames are the file's). Its blocks stay.
    func removeFrame(_ id: FrameID) throws {
        guard let f = graph.frame(id) else { throw GraphEditError.noMatchingPorts("No frame \(id).") }
        guard f.kind == .zone || f.kind == .lane else { throw GraphEditError.noMatchingPorts("The recipe's \(f.kind.rawValue) frame is edited in the file.") }
        try apply("Delete frame") { g, l in g.frames.removeAll { $0.id == id }; l.frames[id] = nil }
    }

    /// The YAML view's edit (§ 13.3 rule 3): the new graph replaces the old one in one undo step; positions of blocks
    /// whose stable ids survive are kept, new blocks are placed by Tidy, and frames refit. Canvas-only frames (zones,
    /// lanes) and ghosts the file cannot hold are carried over.
    func replace(with new: Graph, name: String = "Edit YAML") {
        _ = try? apply(name) { g, l in
            var next = new
            let ids = Set(next.blocks.map(\.id))
            for f in g.frames where (f.kind == .zone || f.kind == .lane) && next.frame(f.id) == nil {
                var f2 = f; f2.members = f.members.filter { ids.contains($0) }
                if !f2.members.isEmpty { next.frames.append(f2) }
            }
            if next.ghosts.isEmpty { next.ghosts = g.ghosts }
            g = next
            var nl = l.pruned(to: g)
            if !nl.unplaced(in: g).isEmpty { nl = TidyLayout().layout(g, existing: nl, scope: .unplaced) }
            nl.frames = FrameMembership.fitted(g, nl)
            l = nl
        }
    }
}

// MARK: - Problems (F2 feeds this; part 2 ships the protocol and a stub)

/// One problem on the canvas: what F2's checks will report (§ 8: an id, a sentence, where it shows).
public struct CanvasProblem: Identifiable, Equatable, Sendable {
    public enum Severity: String, Sendable { case error, warning }
    public let id: String
    public let check: String
    public let message: String
    public let blocks: [BlockID]
    public let wires: [WireID]
    public let severity: Severity
    public init(id: String, check: String, message: String, blocks: [BlockID] = [], wires: [WireID] = [], severity: Severity = .error) {
        self.id = id; self.check = check; self.message = message; self.blocks = blocks; self.wires = wires; self.severity = severity
    }
}

/// Where the canvas gets its problems. F2 provides the real one (C1–C17); until then `NoProblems`, and tests inject
/// `FixedProblems`.
public protocol CanvasProblemSource {
    func problems(in g: Graph) -> [CanvasProblem]
}

public struct NoProblems: CanvasProblemSource {
    public init() {}
    public func problems(in g: Graph) -> [CanvasProblem] { [] }
}

/// A fixed list, kept only while what it points at still exists.
public struct FixedProblems: CanvasProblemSource {
    public var list: [CanvasProblem]
    public init(_ list: [CanvasProblem]) { self.list = list }
    public func problems(in g: Graph) -> [CanvasProblem] {
        list.filter { p in p.blocks.allSatisfy { g.block($0) != nil } && p.wires.allSatisfy { g.wire($0) != nil } }
    }
}

// MARK: - ⌘K: find a block to add

/// The block palette's search (§ 14 "⌘K, type, Return"): templates whose label, sub-line, kind or id match the typed
/// letters in order (a subsequence; a match at a word start scores higher), optionally only those with an input the
/// given output type feeds (the palette opened by releasing a wire on empty canvas) or that fit a wire (insert).
public enum BlockSearch {
    public enum Filter: Equatable, Sendable {
        case none
        /// Has an input this type feeds.
        case takes(PortType)
        /// Has an input `from` feeds and an output that feeds `to` (dropping into a wire).
        case fits(from: PortType, to: PortType)
    }

    public static func accepts(_ t: BlockTemplate, _ f: Filter) -> Bool {
        let b = t.block(id: "_probe")
        switch f {
        case .none: return true
        case .takes(let o): return b.ports.inputs.contains { o.feeds($0.type) }
        case .fits(let o, let i): return b.ports.inputs.contains { o.feeds($0.type) } && b.ports.outputs.contains { $0.type.feeds(i) }
        }
    }

    /// Subsequence score of `q` in `s` (case-insensitive), nil when it does not match.
    public static func score(_ q: String, _ s: String) -> Int? {
        let q = Array(q.lowercased().filter { !$0.isWhitespace }), s = Array(s.lowercased())
        guard !q.isEmpty else { return 0 }
        var qi = 0, score = 0, prev = -2
        for (i, c) in s.enumerated() where qi < q.count && c == q[qi] {
            score += 1
            if i == prev + 1 { score += 2 }
            if i == 0 || !(s[i - 1].isLetter || s[i - 1].isNumber) { score += 3 }
            prev = i; qi += 1
        }
        return qi == q.count ? score : nil
    }

    /// Matching templates, best first; ties keep palette order. Empty text lists every accepted template.
    public static func results(_ query: String, in palette: [(section: String, items: [BlockTemplate])], filter: Filter = .none) -> [BlockTemplate] {
        let all = palette.flatMap(\.items).filter { accepts($0, filter) }
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return all }
        return all.enumerated().compactMap { i, t -> (Int, Int, BlockTemplate)? in
            let best = [t.label, t.sub ?? "", t.kind.spoken, t.id].compactMap { score(q, $0) }.max()
            return best.map { ($0, i, t) }
        }
        .sorted { $0.0 != $1.0 ? $0.0 > $1.0 : $0.1 < $1.1 }
        .map(\.2)
    }
}

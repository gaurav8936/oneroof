import Foundation

// LAB-2593 / LAB-2594 · V2 F1 · Canvas geometry (design reference V2 § 5, § 6.1, § 16; research § 3.5–3.6).
// Pure arithmetic, no AppKit or SwiftUI, so layout, wire paths and hit-testing are unit-tested and timed in
// OneRoofCore: block sizes come from the kind (no GeometryReader per block), ports sit on the block's edges, wires are
// cubic curves whose control points leave each port along its outward normal, and a uniform-grid spatial hash over the
// flattened curves answers "which wire is under the pointer" in O(1).

/// Sizes on the canvas, in points at 100 % (§ 5.1: a block is 124–170 × 58).
public enum CanvasMetrics {
    public static let blockHeight = 58.0
    public static func blockWidth(_ kind: BlockKind) -> Double {
        switch kind {
        case .gate, .finish: return 150
        case .person, .lm, .agent: return 160
        default: return 150
        }
    }
    public static let portDiameter = 10.0
    /// A port's hit target while a wire is being dragged (§ 16).
    public static let portDragTarget = 24.0
    /// Snap radius for a port-to-port drop (research § 3.4).
    public static let portSnap = 20.0
    /// A click within this distance (at 100 %) of a wire selects it (research § 3.5).
    public static let wireHitTolerance = 6.0
    /// A palette drop within this distance of a wire inserts into it.
    public static let wireDropTolerance = 12.0
    public static let grid = 8.0
    public static func snap(_ v: Double) -> Double { (v / grid).rounded() * grid }
}

public struct CanvasPoint: Equatable, Sendable, Hashable {
    public var x: Double, y: Double
    public init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
    public static func + (a: Self, b: Self) -> Self { Self(a.x + b.x, a.y + b.y) }
    public static func - (a: Self, b: Self) -> Self { Self(a.x - b.x, a.y - b.y) }
    public static func * (a: Self, k: Double) -> Self { Self(a.x * k, a.y * k) }
    public func distance(to p: Self) -> Double { ((x - p.x) * (x - p.x) + (y - p.y) * (y - p.y)).squareRoot() }
    public init(_ p: GraphPoint) { self.init(p.x, p.y) }
    public var graphPoint: GraphPoint { GraphPoint(x: x, y: y) }
}

public struct CanvasRect: Equatable, Sendable {
    public var x: Double, y: Double, width: Double, height: Double
    public init(x: Double, y: Double, width: Double, height: Double) { self.x = x; self.y = y; self.width = width; self.height = height }
    public init(_ r: GraphRect) { self.init(x: r.x, y: r.y, width: r.width, height: r.height) }
    public var graphRect: GraphRect { GraphRect(x: x, y: y, width: width, height: height) }
    public var minX: Double { x }; public var minY: Double { y }
    public var maxX: Double { x + width }; public var maxY: Double { y + height }
    public var mid: CanvasPoint { CanvasPoint(x + width / 2, y + height / 2) }
    public func intersects(_ o: CanvasRect) -> Bool { minX < o.maxX && o.minX < maxX && minY < o.maxY && o.minY < maxY }
    public func contains(_ o: CanvasRect) -> Bool { o.minX >= minX && o.maxX <= maxX && o.minY >= minY && o.maxY <= maxY }
    public func contains(_ p: CanvasPoint) -> Bool { p.x >= minX && p.x <= maxX && p.y >= minY && p.y <= maxY }
    public func insetBy(_ d: Double) -> CanvasRect { CanvasRect(x: x + d, y: y + d, width: width - 2 * d, height: height - 2 * d) }
    public func union(_ o: CanvasRect) -> CanvasRect {
        let x0 = min(minX, o.minX), y0 = min(minY, o.minY)
        return CanvasRect(x: x0, y: y0, width: max(maxX, o.maxX) - x0, height: max(maxY, o.maxY) - y0)
    }
}

/// Where a wire leaves or enters a block, and the direction it leaves in (outward from the block's edge).
public struct PortAnchor: Equatable, Sendable {
    public var point: CanvasPoint
    public var normal: CanvasPoint
    public var type: PortType
    public init(point: CanvasPoint, normal: CanvasPoint, type: PortType) { self.point = point; self.normal = normal; self.type = type }
}

/// The four routing hints of § 6.1 plus the send-back dip, read from the geometry.
public enum WireRoute: String, Sendable { case forward, down, rev, up, back }

/// One wire's cubic curve.
public struct WireCurve: Equatable, Sendable {
    public var p0: CanvasPoint, c1: CanvasPoint, c2: CanvasPoint, p1: CanvasPoint
    public var route: WireRoute

    public func point(at t: Double) -> CanvasPoint {
        let u = 1 - t
        let a = u * u * u, b = 3 * u * u * t, c = 3 * u * t * t, d = t * t * t
        return CanvasPoint(a * p0.x + b * c1.x + c * c2.x + d * p1.x, a * p0.y + b * c1.y + c * c2.y + d * p1.y)
    }

    /// The direction of travel at t (for the arrowhead).
    public func tangent(at t: Double) -> CanvasPoint {
        let u = 1 - t
        let a = 3 * u * u, b = 6 * u * t, c = 3 * t * t
        return CanvasPoint(a * (c1.x - p0.x) + b * (c2.x - c1.x) + c * (p1.x - c2.x),
                           a * (c1.y - p0.y) + b * (c2.y - c1.y) + c * (p1.y - c2.y))
    }

    /// The curve as `n` straight segments (n + 1 points).
    public func flattened(_ n: Int = WireIndex.segmentsPerWire) -> [CanvasPoint] { (0...n).map { point(at: Double($0) / Double(n)) } }

    /// Where the condition chip sits (§ 6.1: at the curve's middle).
    public var midpoint: CanvasPoint { point(at: 0.5) }

    /// Control points leave each end along its port's outward normal; a send-back also dips under the blocks.
    public static func between(_ a: PortAnchor, _ b: PortAnchor, sendBack: Bool) -> WireCurve {
        let dx = b.point.x - a.point.x, dy = b.point.y - a.point.y
        // Going against the normals (a reversed or a down wire) needs longer handles to make a clean U.
        let against = (dx * a.normal.x) < 0 || abs(dx) < 1
        let k = max(36, min(abs(dx) * 0.5 + abs(dy) * (against ? 0.35 : 0.15), 180))
        var c1 = a.point + a.normal * k, c2 = b.point + b.normal * k
        let route: WireRoute
        if sendBack {
            // Dips under both ends (§ 6.1: "below the blocks").
            let low = max(a.point.y, b.point.y) + 70
            c1 = CanvasPoint(a.point.x + a.normal.x * k, low)
            c2 = CanvasPoint(b.point.x + b.normal.x * k, low)
            route = .back
        } else if abs(dy) > CanvasMetrics.blockHeight * 0.75 && abs(dx) < CanvasMetrics.blockWidth(.code) {
            route = dy > 0 ? .down : .up
        } else {
            route = dx >= 0 ? .forward : .rev
        }
        return WireCurve(p0: a.point, c1: c1, c2: c2, p1: b.point, route: route)
    }

    /// Distance from `p` to the segment `a`–`b`.
    static func distance(_ p: CanvasPoint, _ a: CanvasPoint, _ b: CanvasPoint) -> Double {
        let vx = b.x - a.x, vy = b.y - a.y
        let len2 = vx * vx + vy * vy
        guard len2 > 0 else { return p.distance(to: a) }
        let t = max(0, min(1, ((p.x - a.x) * vx + (p.y - a.y) * vy) / len2))
        return p.distance(to: CanvasPoint(a.x + t * vx, a.y + t * vy))
    }
}

/// A uniform-grid spatial hash over every wire's flattened segments (research § 3.5: 64 pt cells, 16–24 segments a
/// wire). A query looks at the cells the tolerance circle touches and returns the nearest wire within it.
public struct WireIndex: Sendable {
    public static let cell = 64.0
    public static let segmentsPerWire = 20

    struct Segment: Sendable { let wire: Int; let a: CanvasPoint; let b: CanvasPoint }
    private struct Cell: Hashable, Sendable { let x: Int, y: Int }

    private var segments: [Segment] = []
    private var cells: [Cell: [Int]] = [:]
    private var ids: [WireID] = []
    public var segmentCount: Int { segments.count }

    public init(_ curves: [(WireID, WireCurve)]) {
        ids = curves.map(\.0)
        segments.reserveCapacity(curves.count * Self.segmentsPerWire)
        for (w, (_, c)) in curves.enumerated() {
            let pts = c.flattened()
            for i in 0..<(pts.count - 1) {
                let s = Segment(wire: w, a: pts[i], b: pts[i + 1])
                let si = segments.count
                segments.append(s)
                let x0 = Int((min(s.a.x, s.b.x) / Self.cell).rounded(.down)), x1 = Int((max(s.a.x, s.b.x) / Self.cell).rounded(.down))
                let y0 = Int((min(s.a.y, s.b.y) / Self.cell).rounded(.down)), y1 = Int((max(s.a.y, s.b.y) / Self.cell).rounded(.down))
                for cx in x0...x1 { for cy in y0...y1 { cells[Cell(x: cx, y: cy), default: []].append(si) } }
            }
        }
    }

    /// The nearest wire within `tolerance` of `p` (graph points), ties broken by wire id so the answer is stable.
    public func hit(_ p: CanvasPoint, tolerance: Double = CanvasMetrics.wireHitTolerance) -> WireID? {
        nearest(p, tolerance: tolerance)?.id
    }

    public func nearest(_ p: CanvasPoint, tolerance: Double) -> (id: WireID, distance: Double)? {
        let x0 = Int(((p.x - tolerance) / Self.cell).rounded(.down)), x1 = Int(((p.x + tolerance) / Self.cell).rounded(.down))
        let y0 = Int(((p.y - tolerance) / Self.cell).rounded(.down)), y1 = Int(((p.y + tolerance) / Self.cell).rounded(.down))
        var best: (Int, Double)?
        for cx in x0...x1 {
            for cy in y0...y1 {
                guard let list = cells[Cell(x: cx, y: cy)] else { continue }
                for si in list {
                    let s = segments[si]
                    let d = WireCurve.distance(p, s.a, s.b)
                    guard d <= tolerance else { continue }
                    if let b = best {
                        if d < b.1 - 1e-9 || (abs(d - b.1) <= 1e-9 && ids[s.wire] < ids[b.0]) { best = (s.wire, d) }
                    } else { best = (s.wire, d) }
                }
            }
        }
        return best.map { (ids[$0.0], $0.1) }
    }

    /// The same answer by looking at every segment (the reference the tests compare the index with).
    public func bruteForceHit(_ p: CanvasPoint, tolerance: Double = CanvasMetrics.wireHitTolerance) -> WireID? {
        var best: (Int, Double)?
        for s in segments {
            let d = WireCurve.distance(p, s.a, s.b)
            guard d <= tolerance else { continue }
            if let b = best {
                if d < b.1 - 1e-9 || (abs(d - b.1) <= 1e-9 && ids[s.wire] < ids[b.0]) { best = (s.wire, d) }
            } else { best = (s.wire, d) }
        }
        return best.map { ids[$0.0] }
    }
}

/// Everything the canvas draws, computed once per edit from the graph and its layout: block rectangles, which way each
/// block faces, port anchors, wire curves, frame rectangles and the wire index.
public struct CanvasScene: Sendable {
    public struct PlacedBlock: Sendable {
        public let block: Block
        public let rect: CanvasRect
        /// Inputs on the right and outputs on the left: the block sits in a return row read right to left (§ 6.1 rev).
        public let flipped: Bool
        public let isGhost: Bool
        public let inputs: [String: PortAnchor]
        public let outputs: [String: PortAnchor]
    }

    public let blocks: [PlacedBlock]
    public let blockIndex: [BlockID: Int]
    public let curves: [WireID: WireCurve]
    /// Wires in graph order (drawing order and the accessibility order of wires).
    public let wireOrder: [WireID]
    public let frames: [FrameID: CanvasRect]
    public let index: WireIndex
    public let bounds: CanvasRect

    public func placed(_ id: BlockID) -> PlacedBlock? { blockIndex[id].map { blocks[$0] } }

    /// Builds the scene. A block with no position is placed at the origin (Tidy places it; the canvas never guesses).
    public static func build(_ g: Graph, _ layout: GraphLayout) -> CanvasScene {
        let all = g.blocks.map { ($0, false) } + (g.ghosts + layout.ghosts.filter { gh in !g.ghosts.contains { $0.id == gh.id } }).map { ($0, true) }
        var rects: [BlockID: CanvasRect] = [:]
        for (b, _) in all {
            let p = layout.positions[b.id] ?? GraphPoint(x: 0, y: 0)
            rects[b.id] = CanvasRect(x: p.x, y: p.y, width: CanvasMetrics.blockWidth(b.kind), height: CanvasMetrics.blockHeight)
        }
        var outs: [BlockID: [BlockID]] = [:], ins: [BlockID: [BlockID]] = [:]
        for w in g.wires where !w.isSendBack && w.from.block != w.to.block {
            outs[w.from.block, default: []].append(w.to.block); ins[w.to.block, default: []].append(w.from.block)
        }
        func cx(_ id: BlockID) -> Double? { rects[id]?.mid.x }
        var placed: [PlacedBlock] = []
        var idx: [BlockID: Int] = [:]
        for (b, ghost) in all {
            let r = rects[b.id]!
            let flipped = Self.faces(b.id, outs: outs[b.id] ?? [], ins: ins[b.id] ?? [], cx: cx)
            func anchors(_ ports: [Port], input: Bool) -> [String: PortAnchor] {
                var out: [String: PortAnchor] = [:]
                let n = ports.count
                let leftEdge = input != flipped
                for (i, p) in ports.enumerated() {
                    let y = r.minY + r.height * Double(i + 1) / Double(n + 1)
                    out[p.name] = PortAnchor(point: CanvasPoint(leftEdge ? r.minX : r.maxX, y), normal: CanvasPoint(leftEdge ? -1 : 1, 0), type: p.type)
                }
                return out
            }
            idx[b.id] = placed.count
            placed.append(PlacedBlock(block: b, rect: r, flipped: flipped, isGhost: ghost,
                                      inputs: anchors(b.ports.inputs, input: true), outputs: anchors(b.ports.outputs, input: false)))
        }
        var curves: [WireID: WireCurve] = [:]
        var order: [WireID] = []
        for w in g.wires {
            guard let a = idx[w.from.block].map({ placed[$0] }), let b = idx[w.to.block].map({ placed[$0] }) else { continue }
            let pa = a.outputs[w.from.port] ?? Self.edge(a, output: true)
            let pb = b.inputs[w.to.port] ?? Self.edge(b, output: false)
            var c = WireCurve.between(pa, pb, sendBack: w.isSendBack)
            // A wire that would run through a block it does not join (a skip over a layer) dips under it instead;
            // Tidy adds no dummy nodes yet, so this is the router's one detour.
            if !w.isSendBack, Self.crosses(c, placed, except: [w.from.block, w.to.block]) {
                let detour = WireCurve.between(pa, pb, sendBack: true)
                c = WireCurve(p0: detour.p0, c1: detour.c1, c2: detour.c2, p1: detour.p1, route: c.route)
            }
            curves[w.id] = c
            order.append(w.id)
        }
        var frames: [FrameID: CanvasRect] = [:]
        for f in g.frames {
            if let r = layout.frames[f.id] { frames[f.id] = CanvasRect(r); continue }
            let rs = f.members.compactMap { rects[$0] }
            guard var u = rs.first else { continue }
            for r in rs.dropFirst() { u = u.union(r) }
            frames[f.id] = CanvasRect(x: u.x - 16, y: u.y - 28, width: u.width + 32, height: u.height + 44)
        }
        var bounds = placed.first?.rect ?? CanvasRect(x: 0, y: 0, width: 0, height: 0)
        for p in placed { bounds = bounds.union(p.rect) }
        for r in frames.values { bounds = bounds.union(r) }
        for c in curves.values where c.route == .back { bounds = bounds.union(CanvasRect(x: c.c1.x, y: c.c1.y, width: 1, height: 1)) }
        let index = WireIndex(order.map { ($0, curves[$0]!) })
        return CanvasScene(blocks: placed, blockIndex: idx, curves: curves, wireOrder: order, frames: frames, index: index, bounds: bounds)
    }

    /// Does the curve pass through any block other than its own ends?
    static func crosses(_ c: WireCurve, _ blocks: [PlacedBlock], except: Set<BlockID>) -> Bool {
        let xs = [c.p0.x, c.c1.x, c.c2.x, c.p1.x], ys = [c.p0.y, c.c1.y, c.c2.y, c.p1.y]
        let box = CanvasRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
        let near = blocks.filter { !except.contains($0.block.id) && $0.rect.intersects(box) }
        guard !near.isEmpty else { return false }
        let pts = c.flattened(12)
        return near.contains { b in let r = b.rect.insetBy(2); return pts.contains { r.contains($0) } }
    }

    /// A block faces backwards when the blocks it feeds sit to its left (or, with no outgoing wires, its feeders sit
    /// to its right): the return row of a folded recipe.
    static func faces(_ id: BlockID, outs: [BlockID], ins: [BlockID], cx: (BlockID) -> Double?) -> Bool {
        guard let me = cx(id) else { return false }
        let o = outs.compactMap(cx)
        if !o.isEmpty {
            let s = o.reduce(0) { $0 + ($1 - me) }
            if abs(s) > 1 { return s < 0 }
        }
        let s = ins.compactMap(cx).reduce(0) { $0 + (me - $1) }
        return s < -1
    }

    /// A wire's end on a port the block does not declare (a hand-edited file): the middle of the edge.
    static func edge(_ b: PlacedBlock, output: Bool) -> PortAnchor {
        let right = output != b.flipped
        return PortAnchor(point: CanvasPoint(right ? b.rect.maxX : b.rect.minX, b.rect.mid.y), normal: CanvasPoint(right ? 1 : -1, 0), type: .untyped)
    }

    /// The compatible input port nearest to `p` within `radius` (the drop end of a port-to-port drag).
    public func nearestInput(to p: CanvasPoint, from: PortRef, in g: Graph, radius: Double = CanvasMetrics.portSnap) -> PortRef? {
        var best: (PortRef, Double)?
        for b in blocks where b.block.id != from.block && !b.isGhost {
            for (name, a) in b.inputs.sorted(by: { $0.key < $1.key }) {
                let d = a.point.distance(to: p)
                guard d <= radius else { continue }
                let ref = PortRef(b.block.id, name)
                guard g.canWire(from, ref) else { continue }
                if best == nil || d < best!.1 { best = (ref, d) }
            }
        }
        return best?.0
    }

    /// Blocks whose rectangles meet `viewport` grown by `margin` (culling, research § 3.2).
    public func visible(in viewport: CanvasRect, margin: Double = 200) -> [PlacedBlock] {
        let v = CanvasRect(x: viewport.x - margin, y: viewport.y - margin, width: viewport.width + 2 * margin, height: viewport.height + 2 * margin)
        return blocks.filter { $0.rect.intersects(v) }
    }
}

// MARK: - Condition chips clear of blocks (LAB-2687)

public extension CanvasScene {
    /// About how big a chip with `text` is on the canvas (11 pt semibold, 6–7 pt side padding).
    static func chipSize(_ text: String) -> (width: Double, height: Double) { (Double(text.count) * 6.6 + 16, 18) }

    /// Where a wire's condition chip goes: the curve's middle when the chip clears every block there (the usual case,
    /// § 6.1), else the nearest point along the curve, then just above or below it, where it clears them. A short wire
    /// between two blocks puts its chip over the gap, never over the next block. With no clear place, the middle.
    func chipPoint(_ wire: WireID, text: String) -> CanvasPoint? {
        guard let c = curves[wire] else { return nil }
        let (w, h) = Self.chipSize(text)
        let rects = blocks.map { $0.rect.insetBy(-2) }
        func clear(_ p: CanvasPoint) -> Bool {
            let r = CanvasRect(x: p.x - w / 2, y: p.y - h / 2, width: w, height: h)
            return !rects.contains { $0.intersects(r) }
        }
        let mid = c.midpoint
        if clear(mid) { return mid }
        for t in [0.4, 0.6, 0.3, 0.7, 0.2, 0.8] where clear(c.point(at: t)) { return c.point(at: t) }
        for dy in [-(h + 4), h + 4, -(h * 2 + 8), h * 2 + 8, -(CanvasMetrics.blockHeight / 2 + h), CanvasMetrics.blockHeight / 2 + h] {
            let p = CanvasPoint(mid.x, mid.y + dy)
            if clear(p) { return p }
        }
        return mid
    }
}

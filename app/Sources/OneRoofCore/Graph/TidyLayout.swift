import Foundation

// LAB-2598 · V2 F1 · Tidy layout (design reference V2 § 16 "layered layout: longest path, two-row fold at 5 blocks,
// frames as clusters"; research § 4). Deterministic: the same graph gives byte-identical positions, because every
// choice is ordered by the graph's own block order and then by block id, never by a dictionary's order.
//
//  1. Send-back wires are left out of ranking; any other cycle is broken at its back edge (DFS in block order).
//  2. Layers by longest path from the sources.
//  3. Order within a layer: first-seen topological order, then 4 barycenter sweeps down and up (ties by the previous
//     order, then by id).
//  4. Columns fold every `foldAt` layers into the next band, drawn right to left on odd bands (the return row of § 6.1),
//     so a recipe reads as a serpentine: left to right, down, right to left.
//  5. Frames are drawn round their members (padding grows with nesting), after the blocks are placed.

/// The order blocks are read in: topological over forward wires (send-backs left out), ties by graph order. Blocks on
/// an unbroken cycle follow in graph order. VoiceOver reads a recipe in this order (§ 14).
public enum GraphOrder {
    public static func topological(_ g: Graph, includeGhosts: Bool = true) -> [BlockID] {
        let nodes = g.blocks.map(\.id) + (includeGhosts ? g.ghosts.map(\.id) : [])
        let pos = Dictionary(nodes.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        let edges = TidyLayout.acyclicEdges(g, nodes: nodes)
        var indeg = Array(repeating: 0, count: nodes.count)
        var outs = Array(repeating: [Int](), count: nodes.count)
        for (a, b) in edges { guard let i = pos[a], let j = pos[b] else { continue }; outs[i].append(j); indeg[j] += 1 }
        // A small binary heap by graph position keeps this O((V + E) log V) and deterministic.
        var heap = [Int]()
        func push(_ v: Int) { heap.append(v); var c = heap.count - 1; while c > 0 { let p = (c - 1) / 2; if heap[p] <= heap[c] { break }; heap.swapAt(p, c); c = p } }
        func pop() -> Int {
            let top = heap[0]; let last = heap.removeLast()
            if !heap.isEmpty {
                heap[0] = last; var p = 0
                while true {
                    let l = 2 * p + 1, r = l + 1; var m = p
                    if l < heap.count && heap[l] < heap[m] { m = l }
                    if r < heap.count && heap[r] < heap[m] { m = r }
                    if m == p { break }; heap.swapAt(p, m); p = m
                }
            }
            return top
        }
        for v in 0..<nodes.count where indeg[v] == 0 { push(v) }
        var out: [Int] = []
        var done = Array(repeating: false, count: nodes.count)
        while !heap.isEmpty {
            let v = pop(); out.append(v); done[v] = true
            for w in outs[v] { indeg[w] -= 1; if indeg[w] == 0 { push(w) } }
        }
        for v in 0..<nodes.count where !done[v] { out.append(v) }
        return out.map { nodes[$0] }
    }
}

public struct TidyLayout {
    public struct Options: Equatable, Sendable {
        /// Layers per row before the recipe folds into the next row (§ 16: 5; gap analysis § 4 Q1 suggests about 10).
        public var foldAt: Int
        public var columnGap: Double
        public var rowGap: Double
        public var bandGap: Double
        public var origin: GraphPoint
        public init(foldAt: Int = 5, columnGap: Double = 56, rowGap: Double = 44, bandGap: Double = 64, origin: GraphPoint = GraphPoint(x: 48, y: 64)) {
            self.foldAt = max(1, foldAt); self.columnGap = columnGap; self.rowGap = rowGap; self.bandGap = bandGap; self.origin = origin
        }
    }

    /// Which blocks Tidy moves: every block ("Tidy all", ⌘⇧L) or only those with no position (§ 13.3 rule 1:
    /// positions in the sidecar win).
    public enum Scope: Sendable { case all, unplaced }

    public var options: Options
    public init(_ options: Options = Options()) { self.options = options }

    /// Forward edges with every cycle broken: send-backs and self-wires left out, then DFS back edges dropped.
    static func acyclicEdges(_ g: Graph, nodes: [BlockID]) -> [(BlockID, BlockID)] {
        let known = Set(nodes)
        var adj: [BlockID: [BlockID]] = [:]
        var seenPair = Set<String>()
        var edges: [(BlockID, BlockID)] = []
        for w in g.wires where !w.isSendBack && w.from.block != w.to.block && known.contains(w.from.block) && known.contains(w.to.block) {
            let key = w.from.block + "\u{1}" + w.to.block
            guard seenPair.insert(key).inserted else { continue }
            adj[w.from.block, default: []].append(w.to.block)
            edges.append((w.from.block, w.to.block))
        }
        // Iterative DFS in node order; an edge to a node on the stack is a back edge.
        var state: [BlockID: Int] = [:]   // 1 on stack, 2 done
        var back = Set<String>()
        for root in nodes where state[root] == nil {
            var stack: [(BlockID, Int)] = [(root, 0)]
            state[root] = 1
            while let (v, i) = stack.last {
                let next = adj[v] ?? []
                if i < next.count {
                    stack[stack.count - 1].1 += 1
                    let w = next[i]
                    switch state[w] {
                    case nil: state[w] = 1; stack.append((w, 0))
                    case 1: back.insert(v + "\u{1}" + w)
                    default: break
                    }
                } else { state[v] = 2; stack.removeLast() }
            }
        }
        return edges.filter { !back.contains($0.0 + "\u{1}" + $0.1) }
    }

    /// Positions (snapped to the 8 pt grid) and frame rectangles for `g`. With `.unplaced`, blocks that already have a
    /// position keep it, and new blocks are placed where a full Tidy would put them, moved down until they overlap
    /// nothing.
    public func layout(_ g: Graph, existing: GraphLayout = GraphLayout(), scope: Scope = .all) -> GraphLayout {
        let nodes = g.blocks + g.ghosts
        let ids = nodes.map(\.id)
        let kind = Dictionary(nodes.map { ($0.id, $0.kind) }, uniquingKeysWith: { a, _ in a })
        let edges = Self.acyclicEdges(g, nodes: ids)
        let topo = GraphOrder.topological(g)
        let rowPitch = CanvasMetrics.blockHeight + options.rowGap

        // Weakly connected components, laid out one under the other: the recipe first (the largest, ties by its
        // first block's place in the graph), then side parts such as a gate nothing reaches yet.
        var parent = Dictionary(ids.map { ($0, $0) }, uniquingKeysWith: { a, _ in a })
        func find(_ v: BlockID) -> BlockID { var v = v; while parent[v]! != v { parent[v] = parent[parent[v]!]!; v = parent[v]! }; return v }
        for (a, b) in edges { let ra = find(a), rb = find(b); if ra != rb { parent[max(ra, rb)] = min(ra, rb) } }
        for w in g.wires where w.isSendBack && parent[w.from.block] != nil && parent[w.to.block] != nil {
            let ra = find(w.from.block), rb = find(w.to.block); if ra != rb { parent[max(ra, rb)] = min(ra, rb) }
        }
        var comps: [BlockID: [BlockID]] = [:]
        var compOrder: [BlockID] = []
        for v in topo { let r = find(v); if comps[r] == nil { compOrder.append(r) }; comps[r, default: []].append(v) }
        let firstIndex = Dictionary(ids.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        compOrder.sort { a, b in
            let ca = comps[a]!, cb = comps[b]!
            if ca.count != cb.count { return ca.count > cb.count }
            return (ca.compactMap { firstIndex[$0] }.min() ?? 0) < (cb.compactMap { firstIndex[$0] }.min() ?? 0)
        }

        var full: [BlockID: GraphPoint] = [:]
        var top = options.origin.y
        for r in compOrder {
            let members = comps[r]!
            let (pos, height) = place(members, edges: edges, kind: kind, top: top)
            for (k, v) in pos { full[k] = v }
            top += height + options.bandGap
        }

        var out = existing
        switch scope {
        case .all:
            out.positions = full
        case .unplaced:
            var taken: [CanvasRect] = []
            for v in ids { if let p = existing.positions[v] { taken.append(rect(p, kind[v] ?? .code)) } }
            for v in topo where existing.positions[v] == nil {
                var p = full[v] ?? options.origin
                var r = rect(p, kind[v] ?? .code)
                while taken.contains(where: { $0.insetBy(-4).intersects(r) }) { p.y += rowPitch; r = rect(p, kind[v] ?? .code) }
                out.positions[v] = p; taken.append(r)
            }
        }
        out.frames = frameRects(g, positions: out.positions, kind: kind)
        return out.pruned(to: g)
    }

    /// Layers, order and coordinates for one component, from `top`; returns positions and the height used.
    func place(_ topo: [BlockID], edges: [(BlockID, BlockID)], kind: [BlockID: BlockKind], top: Double) -> ([BlockID: GraphPoint], Double) {
        let inComp = Set(topo)
        var preds: [BlockID: [BlockID]] = [:], succs: [BlockID: [BlockID]] = [:]
        for (a, b) in edges where inComp.contains(a) && inComp.contains(b) { preds[b, default: []].append(a); succs[a, default: []].append(b) }

        // 2. Longest-path layers (topo is a topological order).
        var layer: [BlockID: Int] = [:]
        for v in topo { layer[v] = (preds[v] ?? []).map { (layer[$0] ?? 0) + 1 }.max() ?? 0 }
        let layerCount = (layer.values.max() ?? -1) + 1

        // 3. Order within layers: first-seen order, then barycenter sweeps.
        var layers = Array(repeating: [BlockID](), count: max(layerCount, 0))
        for v in topo { layers[layer[v]!].append(v) }
        var order: [BlockID: Int] = [:]
        for l in layers { for (i, v) in l.enumerated() { order[v] = i } }
        func sweep(_ range: [Int], _ neighbours: [BlockID: [BlockID]]) {
            for li in range {
                func bary(_ v: BlockID) -> Double {
                    let ns = (neighbours[v] ?? []).compactMap { order[$0] }
                    return ns.isEmpty ? Double(order[v]!) : Double(ns.reduce(0, +)) / Double(ns.count)
                }
                let keyed = layers[li].map { ($0, bary($0), order[$0]!) }
                layers[li] = keyed.sorted { a, b in
                    if a.1 != b.1 { return a.1 < b.1 }
                    if a.2 != b.2 { return a.2 < b.2 }
                    return a.0 < b.0
                }.map(\.0)
                for (i, v) in layers[li].enumerated() { order[v] = i }
            }
        }
        if layerCount > 1 {
            for _ in 0..<4 {
                sweep(Array(1..<layerCount), preds)
                sweep(Array((0..<(layerCount - 1)).reversed()), succs)
            }
        }

        // 4. Coordinates, folded into bands; odd bands run right to left.
        let fold = options.foldAt
        let colWidth = (topo.map { CanvasMetrics.blockWidth(kind[$0] ?? .code) }.max() ?? 150) + options.columnGap
        let rowPitch = CanvasMetrics.blockHeight + options.rowGap
        let bands = layerCount == 0 ? 0 : (layerCount + fold - 1) / fold
        var bandTop: [Double] = []
        var y = top
        for b in 0..<bands {
            bandTop.append(y)
            let rows = (b * fold..<min(layerCount, (b + 1) * fold)).map { layers[$0].count }.max() ?? 1
            y += Double(rows) * rowPitch - options.rowGap + (b == bands - 1 ? 0 : options.bandGap)
        }
        var out: [BlockID: GraphPoint] = [:]
        for (li, l) in layers.enumerated() {
            let band = li / fold, col = li % fold
            let x = options.origin.x + Double(band % 2 == 0 ? col : fold - 1 - col) * colWidth
            for (ri, v) in l.enumerated() {
                let w = CanvasMetrics.blockWidth(kind[v] ?? .code)
                // Narrower blocks sit centred in the column so wires stay straight.
                let px = x + (colWidth - options.columnGap - w) / 2
                out[v] = GraphPoint(x: CanvasMetrics.snap(px), y: CanvasMetrics.snap(bandTop[band] + Double(ri) * rowPitch))
            }
        }
        return (out, CanvasMetrics.snap(y - top))
    }

    func rect(_ p: GraphPoint, _ k: BlockKind) -> CanvasRect {
        CanvasRect(x: p.x, y: p.y, width: CanvasMetrics.blockWidth(k), height: CanvasMetrics.blockHeight)
    }

    /// 5. A frame is its members' box plus padding; a frame that holds another frame's members (or the same members, and
    /// comes later in the file, such as the budget round the pattern) gets 14 pt more per level, so frames never touch. The label sits in the extra top margin.
    func frameRects(_ g: Graph, positions: [BlockID: GraphPoint], kind: [BlockID: BlockKind]) -> [FrameID: GraphRect] {
        var out: [FrameID: GraphRect] = [:]
        let sets = g.frames.map { Set($0.members.filter { positions[$0] != nil }) }
        for (i, f) in g.frames.enumerated() where !sets[i].isEmpty {
            let depth = sets.enumerated().filter { $0.offset != i && !$0.element.isEmpty && ($0.element.isStrictSubset(of: sets[i]) || ($0.element == sets[i] && $0.offset < i)) }.count
            let pad = 16.0 + 14.0 * Double(depth)
            let rs = f.members.compactMap { m in positions[m].map { rect($0, kind[m] ?? .code) } }
            var u = rs[0]
            for r in rs.dropFirst() { u = u.union(r) }
            out[f.id] = GraphRect(x: u.x - pad, y: u.y - pad - 14, width: u.width + 2 * pad, height: u.height + 2 * pad + 14)
        }
        return out
    }

    /// Pairs of blocks whose rectangles overlap (the tests' "no overlap" check).
    public static func overlaps(_ g: Graph, _ l: GraphLayout) -> [(BlockID, BlockID)] {
        let rs: [(BlockID, CanvasRect)] = (g.blocks + g.ghosts).compactMap { b in
            l.positions[b.id].map { (b.id, CanvasRect(x: $0.x, y: $0.y, width: CanvasMetrics.blockWidth(b.kind), height: CanvasMetrics.blockHeight)) }
        }
        var out: [(BlockID, BlockID)] = []
        for i in 0..<rs.count { for j in (i + 1)..<rs.count where rs[i].1.intersects(rs[j].1) { out.append((rs[i].0, rs[j].0)) } }
        return out
    }
}

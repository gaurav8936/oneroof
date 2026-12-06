import Foundation

// LAB-2654 · V2 F9 batch 4 (gap analysis E15) · Copy and paste a block set as YAML text: from one workbench into
// another, into a pull-request comment and back. The text is the ProjectYAML subset every project file uses, so it
// reads in a comment and pastes back without loss:
//
//   # One Roof blocks: paste into a workbench (⌘V)
//   oneroof_blocks: 1
//   from: docket-change-to-action
//   blocks:                      every copied block as the graph holds it (kind, type, label, properties), with `at`,
//     - id: guard                its place relative to the set's top-left corner
//       …
//   roles: […]                   the roles the copied stages play
//   wires: […]                   only the wires with both ends in the set
//
// Pasting: when any pasted block or role id is already taken in the target, the whole set gets ONE prefix (`copy-`,
// then `copy2-` …) so the set stays readable as a unit; references inside the set (a wire's ends, a stage's role, a
// `waits_for` list, a role's `independent_of`) follow the new ids. The paste is one undo step. Ghosts and frames are
// not copied (a ghost is a suggestion on one canvas; a frame's budget belongs to its recipe).

public struct BlockClipboard: Equatable, Sendable {
    public static let header = "oneroof_blocks"
    public static let formatVersion = 1
    public static let comment = "# One Roof blocks: paste into a workbench (⌘V)"

    public var blocks: [Block]
    public var wires: [GraphWire]
    public var roles: [GraphRole]
    /// Each block's place relative to the set's top-left corner.
    public var positions: [BlockID: GraphPoint]
    /// The recipe the set was copied from (informative only).
    public var from: String?

    public init(blocks: [Block], wires: [GraphWire] = [], roles: [GraphRole] = [], positions: [BlockID: GraphPoint] = [:], from: String? = nil) {
        self.blocks = blocks; self.wires = wires; self.roles = roles; self.positions = positions; self.from = from
    }

    public struct Refusal: Error, LocalizedError, Equatable {
        public var message: String
        public var errorDescription: String? { message }
    }

    // MARK: Copy

    /// The blocks `ids` of `g` (ghosts are left out), the wires between them and the roles they play. nil when none
    /// of the ids is a block.
    public static func copy(_ ids: Set<BlockID>, from g: Graph, layout: GraphLayout) -> BlockClipboard? {
        let blocks = g.blocks.filter { ids.contains($0.id) }
        guard !blocks.isEmpty else { return nil }
        let set = Set(blocks.map(\.id))
        let wires = g.wires.filter { set.contains($0.from.block) && set.contains($0.to.block) }
        let roleNames = Set(blocks.compactMap { $0.typeRef?.part == .role ? $0.typeRef?.name : nil })
        let roles = g.roles.filter { roleNames.contains($0.id) }
        let pts = blocks.compactMap { b in layout.positions[b.id].map { (b.id, $0) } }
        let minX = pts.map(\.1.x).min() ?? 0, minY = pts.map(\.1.y).min() ?? 0
        var rel: [BlockID: GraphPoint] = [:]
        for (id, p) in pts { rel[id] = GraphPoint(x: p.x - minX, y: p.y - minY) }
        return BlockClipboard(blocks: blocks, wires: wires, roles: roles, positions: rel, from: g.settings["recipe"]?.string ?? g.settings["id"]?.string)
    }

    // MARK: Text

    static func json<T: Encodable>(_ v: T) -> JSONValue {
        let e = JSONEncoder(); e.outputFormatting = [.sortedKeys]
        return (try? e.encode(v)).flatMap { try? JSONValue(data: $0) } ?? .null
    }

    /// The set as YAML text (stable: the same set writes the same text).
    public var yaml: String {
        let bs: [JSONValue] = blocks.map { b in
            var o = Self.json(b).object
            o["ports"] = nil            // derived from the type, never written by hand (§ 5.3)
            if let p = positions[b.id] { o["at"] = .object(["x": .number(p.x), "y": .number(p.y)]) }
            return .object(o)
        }
        // The header line first (a reader looks for it), then the set's keys in reading order.
        var out = Self.comment + "\n\(Self.header): \(Self.formatVersion)\n"
        if let from { out += ProjectYAML.dump(.object(["from": .string(from)])) }
        out += ProjectYAML.dump(.object(["blocks": .array(bs)]))
        if !roles.isEmpty { out += ProjectYAML.dump(.object(["roles": .array(roles.map { Self.json($0) })])) }
        if !wires.isEmpty { out += ProjectYAML.dump(.object(["wires": .array(wires.map { Self.json($0) })])) }
        return out
    }

    /// Finds the block set in pasted text: the YAML itself, or a comment that holds it (a ```yaml fence, `> ` quote
    /// marks, words before and after). JSON is read too.
    public static func read(_ text: String) throws -> BlockClipboard {
        let body = extract(text)
        guard !body.isEmpty else { throw Refusal(message: "no One Roof blocks in the pasted text (it starts with `\(header): 1`)") }
        let v: JSONValue
        do { v = try ProjectYAML.parse(body) } catch {
            throw Refusal(message: "the pasted blocks do not read: \((error as? LocalizedError)?.errorDescription ?? "\(error)")")
        }
        guard let version = v[header]?.double else { throw Refusal(message: "no One Roof blocks in the pasted text (it starts with `\(header): 1`)") }
        guard Int(version) <= formatVersion else { throw Refusal(message: "the blocks were copied from a newer One Roof (format \(Int(version)))") }
        let d = JSONDecoder()
        var blocks: [Block] = [], positions: [BlockID: GraphPoint] = [:]
        for (i, bj) in (v["blocks"]?.array ?? []).enumerated() {
            var o = bj.object
            let at = o.removeValue(forKey: "at")
            o["ports"] = .object(["inputs": .array([]), "outputs": .array([])])
            guard var b = try? d.decode(Block.self, from: BuildPlaceFiles.data(.object(o))) else {
                throw Refusal(message: "block \(i + 1) (\(bj["id"]?.string ?? "no id")) does not read as a block")
            }
            let t = b.typeRef; b.typeRef = t        // derive the ports from the type again
            if let at, let x = at["x"]?.double, let y = at["y"]?.double { positions[b.id] = GraphPoint(x: x, y: y) }
            blocks.append(b)
        }
        guard !blocks.isEmpty else { throw Refusal(message: "the pasted text holds no blocks") }
        guard Set(blocks.map(\.id)).count == blocks.count else { throw Refusal(message: "the pasted blocks repeat an id") }
        var roles: [GraphRole] = [], wires: [GraphWire] = []
        for rj in v["roles"]?.array ?? [] {
            guard let r = try? d.decode(GraphRole.self, from: BuildPlaceFiles.data(rj)) else { throw Refusal(message: "role \(rj["id"]?.string ?? "?") does not read") }
            roles.append(r)
        }
        let ids = Set(blocks.map(\.id))
        for wj in v["wires"]?.array ?? [] {
            guard let w = try? d.decode(GraphWire.self, from: BuildPlaceFiles.data(wj)) else { throw Refusal(message: "wire \(wj["id"]?.string ?? "?") does not read") }
            guard ids.contains(w.from.block), ids.contains(w.to.block) else { throw Refusal(message: "wire \(w.id) leaves the pasted set") }
            wires.append(w)
        }
        return BlockClipboard(blocks: blocks, wires: wires, roles: roles, positions: positions, from: v["from"]?.string)
    }

    /// The YAML lines of a block set inside pasted text.
    static func extract(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("{") { return trimmed }
        var lines = text.components(separatedBy: .newlines).map { l -> String in
            // A quoted comment ("> oneroof_blocks: 1"): drop the quote marks.
            var s = Substring(l)
            while s.hasPrefix(">") { s = s.dropFirst(); if s.hasPrefix(" ") { s = s.dropFirst() } }
            return String(s)
        }
        guard let h = lines.firstIndex(where: { $0.hasPrefix(header + ":") }) else { return "" }
        // The set starts at its first top-level key (the header, or a key just above it in hand-edited text).
        let keys0 = [header, "from", "blocks", "roles", "wires"].map { $0 + ":" }
        var start = h
        while start > 0, keys0.contains(where: { lines[start - 1].hasPrefix($0) }) || lines[start - 1].hasPrefix(" ") || lines[start - 1].hasPrefix("-") { start -= 1 }
        lines = Array(lines[start...])
        if let fence = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("```") }) { lines = Array(lines[..<fence]) }
        // The set ends at the first line that is neither indented, a list item nor a top-level key of ours.
        let keys = [header, "from", "blocks", "roles", "wires"].map { $0 + ":" }
        var out: [String] = []
        for l in lines {
            if l.trimmingCharacters(in: .whitespaces).isEmpty || l.hasPrefix(" ") || l.hasPrefix("-") || l.hasPrefix("#") || keys.contains(where: { l.hasPrefix($0) }) {
                out.append(l)
            } else { break }
        }
        return out.joined(separator: "\n")
    }

    // MARK: Paste

    /// The prefix the set needs in `g` (nil when no id clashes): `copy-`, `copy2-` … the first that frees every id.
    public func prefix(in g: Graph) -> String? {
        let takenBlocks = Set((g.blocks + g.ghosts).map(\.id)), takenRoles = Set(g.roles.map(\.id))
        func clashes(_ p: String) -> Bool {
            blocks.contains { takenBlocks.contains(p + $0.id) } || roles.contains { r in
                takenRoles.contains(p + r.id) && g.role(p + r.id) != renamedRole(r, p)
            }
        }
        guard clashes("") else { return nil }
        var i = 1
        while true {
            let p = i == 1 ? "copy-" : "copy\(i)-"
            if !clashes(p) { return p }
            i += 1
        }
    }

    func renamedRole(_ r: GraphRole, _ p: String) -> GraphRole {
        var r2 = r
        r2.id = p + r.id
        r2.properties = Self.renaming(r.properties, roleMap(p))
        return r2
    }

    func blockMap(_ p: String) -> [String: String] { Dictionary(uniqueKeysWithValues: blocks.map { ($0.id, p + $0.id) }) }
    func roleMap(_ p: String) -> [String: String] { Dictionary(uniqueKeysWithValues: roles.map { ($0.id, p + $0.id) }) }

    /// String values (and strings in lists) that name an id of the set follow the rename (`waits_for`, `independent_of`).
    static func renaming(_ props: [String: JSONValue], _ map: [String: String]) -> [String: JSONValue] {
        func r(_ v: JSONValue) -> JSONValue {
            switch v {
            case .string(let s): return .string(map[s] ?? s)
            case .array(let a): return .array(a.map(r))
            default: return v
            }
        }
        guard !map.isEmpty else { return props }
        return props.mapValues(r)
    }

    /// The set with every block and role id prefixed (and every reference inside the set following).
    public func prefixed(_ p: String) -> BlockClipboard {
        guard !p.isEmpty else { return self }
        let bm = blockMap(p), rm = roleMap(p)
        let nb: [Block] = blocks.map { b in
            var t = b.typeRef
            if var tt = t {
                if tt.part == .role { tt.name = rm[tt.name] ?? tt.name } else if tt.name == b.id { tt.name = p + b.id }
                t = tt
            }
            var nb = Block(id: p + b.id, kind: b.kind, typeRef: t, label: b.label, sub: b.sub, tag: b.tag, properties: Self.renaming(b.properties, bm))
            nb.properties = Self.renaming(nb.properties, rm)
            return nb
        }
        let nw: [GraphWire] = wires.map { w in
            GraphWire(id: "\(bm[w.from.block] ?? w.from.block)>\(bm[w.to.block] ?? w.to.block)", from: PortRef(bm[w.from.block] ?? w.from.block, w.from.port),
                      to: PortRef(bm[w.to.block] ?? w.to.block, w.to.port), when: w.when, says: w.says, isSendBack: w.isSendBack,
                      source: w.source, properties: w.properties)
        }
        var np: [BlockID: GraphPoint] = [:]
        for (k, v) in positions { np[bm[k] ?? k] = v }
        return BlockClipboard(blocks: nb, wires: nw, roles: roles.map { renamedRole($0, p) }, positions: np, from: from)
    }
}

public extension GraphEditor {
    /// Pastes a block set with its top-left corner at `origin`, re-prefixed when an id clashes. ONE undo step. Returns
    /// the new block ids (and the prefix used, if any).
    @discardableResult
    func paste(_ clip: BlockClipboard, at origin: GraphPoint) throws -> (ids: [BlockID], prefix: String?) {
        let p = clip.prefix(in: graph)
        let set = clip.prefixed(p ?? "")
        let n = set.blocks.count
        let ids = try apply(n == 1 ? "Paste \(set.blocks[0].label)" : "Paste \(n) blocks") { g, l -> [BlockID] in
            for r in set.roles where g.role(r.id) == nil { g.roles.append(r) }
            g.blocks += set.blocks
            for w in set.wires {
                let id = GraphEditor.freshWireId(w.from.block, w.to.block, in: g)
                g.wires.append(GraphWire(id: id, from: w.from, to: w.to, when: w.when, says: w.says, isSendBack: w.isSendBack, source: w.source, properties: w.properties))
            }
            var unplaced = false
            for b in set.blocks {
                if let rp = set.positions[b.id] {
                    l.positions[b.id] = GraphPoint(x: CanvasMetrics.snap(origin.x + rp.x), y: CanvasMetrics.snap(origin.y + rp.y))
                } else { unplaced = true }
            }
            if unplaced { l = TidyLayout().layout(g, existing: l, scope: .unplaced) }
            return set.blocks.map(\.id)
        }
        return (ids, p)
    }
}

import Foundation

// LAB-2631 · V2 F9 · Parts library (D62, gap analysis E7 / W9, build plan item 52). A pattern frame saves as a
// versioned part, `parts/<id>.yaml` (JSON inside `.yaml`, D69), that recipes use as `<id>@v<N>`.
//
// How a use is written (no new top-level key, so the runner and the validator read the recipe unchanged): the part's
// stages, roles and transitions are copied into the recipe, and a group holds them with a link,
//
//     "groups": {"guard_check": {"stages": ["matcher", "guard"], "part": "guard-check@v1"}}
//
// plus `"part_prefix": "g2_"` when the copy's ids had to be prefixed to stay unique. The link is the pin: bumping the
// part to v2 changes no recipe; a recipe moves to v2 only when it updates (`PartsLibrary.update`). "Detach" drops the
// link and leaves the copy as the recipe's own stages. Editing a linked copy is allowed and shows as `edited` (an
// update would replace the edit; detach keeps it).
//
// The part file:
//
//     {"part": "guard-check", "name": "Guard check", "latest": 2,
//      "versions": [{"version": 1, "note": "…", "kind": "system", "format": 3, "roles": {…}, "stages": […], "transitions": […]}, …]}
//
// Each version's body is a recipe fragment, read by `RecipeCodec` like any recipe.

/// `guard-check@v2` (also read: `guard-check@2`).
public struct PartRef: Equatable, Hashable, Sendable, CustomStringConvertible {
    public var id: String
    public var version: Int
    public init(_ id: String, _ version: Int) { self.id = id; self.version = version }
    public init?(_ text: String) {
        let p = text.split(separator: "@", maxSplits: 1).map(String.init)
        guard p.count == 2, !p[0].isEmpty else { return nil }
        let v = p[1].hasPrefix("v") || p[1].hasPrefix("V") ? String(p[1].dropFirst()) : p[1]
        guard let n = Int(v), n > 0 else { return nil }
        id = p[0]; version = n
    }
    public var description: String { "\(id)@v\(version)" }
}

public struct PartVersion: Equatable, Sendable {
    public var version: Int
    public var note: String?
    /// The recipe fragment: `roles`, `stages`, `transitions`, `gates`, `kind`, `format`.
    public var body: [String: JSONValue]

    public init(version: Int, note: String? = nil, body: [String: JSONValue]) { self.version = version; self.note = note; self.body = body }

    /// The fragment as a graph (ids prefixed when `prefix` is not empty), read the way the recipe it lands in reads
    /// (`kind`: a builder recipe's model roles are agents).
    public func graph(id: String, prefix: String = "", kind: String? = nil) throws -> Graph {
        var root = Parts.renamed(body, prefix: prefix)
        root["recipe"] = .string(id)
        if let kind { root["kind"] = .string(kind) }
        if root["stages"] == nil { root["stages"] = .array([]) }
        let doc = DocNode.from(.object(root), flow: false)
        return try RecipeCodec.graph(from: doc)
    }

    var json: JSONValue {
        var o = body
        o["version"] = .number(Double(version))
        if let note { o["note"] = .string(note) }
        return .object(o)
    }
}

public struct Part: Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var summary: String?
    /// Oldest first.
    public var versions: [PartVersion]

    public init(id: String, name: String, summary: String? = nil, versions: [PartVersion] = []) {
        self.id = id; self.name = name; self.summary = summary; self.versions = versions
    }

    public var latest: Int { versions.map(\.version).max() ?? 0 }
    public func version(_ n: Int) -> PartVersion? { versions.first { $0.version == n } }

    public init(json: JSONValue) throws {
        guard let id = json["part"]?.string, !id.isEmpty else { throw GraphCodecError.notARecipe("a part file needs `part:` (its id)") }
        self.id = id
        name = json["name"]?.string ?? id
        summary = json["summary"]?.string
        versions = try json["versions"]?.array.map { v in
            guard let n = v["version"]?.double.map({ Int($0) }) else { throw GraphCodecError.notARecipe("part \(id): a version has no number") }
            var body = v.object
            body["version"] = nil
            let note = body.removeValue(forKey: "note")?.string
            return PartVersion(version: n, note: note, body: body)
        } ?? []
        versions.sort { $0.version < $1.version }
    }

    public var json: JSONValue {
        var o: [String: JSONValue] = ["part": .string(id), "name": .string(name), "latest": .number(Double(latest)),
                                      "versions": .array(versions.map(\.json))]
        if let summary { o["summary"] = .string(summary) }
        return .object(o)
    }

    /// Sorted keys, two-space indent, final newline: the same part writes the same bytes.
    public func data() throws -> Data {
        let d = try JSONSerialization.data(withJSONObject: json.any, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        return d + Data("\n".utf8)
    }
}

/// One use of a part in a recipe: the group frame that links it.
public struct PartUse: Equatable, Sendable {
    public var frame: FrameID
    public var ref: PartRef
    public var prefix: String
    public var members: [BlockID]
    /// The group's id in the file (`group:<instance>` → `<instance>`).
    public var instance: String { frame.hasPrefix("group:") ? String(frame.dropFirst(6)) : frame }
}

public enum PartStatus: Equatable, Sendable {
    /// Same as the pinned version, which is the latest.
    case current
    /// Same as the pinned version; a newer one exists (the recipe stays on its pin until it updates).
    case behind(latest: Int)
    /// The copy in the recipe differs from the pinned version (and the summary of how).
    case edited(String)
    /// No part file, or no such version.
    case missing
}

public extension Graph {
    /// The parts this recipe uses (groups with a `part` link), in frame order.
    var partUses: [PartUse] {
        frames.compactMap { f in
            guard f.id.hasPrefix("group:"), let s = f.properties[Parts.linkKey]?.string, let ref = PartRef(s) else { return nil }
            return PartUse(frame: f.id, ref: ref, prefix: f.properties[Parts.prefixKey]?.string ?? "", members: f.members)
        }
    }
}

public enum PartsError: Error, LocalizedError, Equatable {
    case notAFrame(String)
    case empty(String)
    case noSuchPart(String)
    case noSuchVersion(String)
    case badId(String)
    public var errorDescription: String? {
        switch self {
        case .notAFrame(let s), .empty(let s), .noSuchPart(let s), .noSuchVersion(let s), .badId(let s): return s
        }
    }
}

/// The pure part operations (graph in, graph out); `PartsLibrary` adds the files.
public enum Parts {
    public static let linkKey = "part"
    public static let prefixKey = "part_prefix"
    static let bodyKeys: Set<String> = ["roles", "stages", "transitions", "gates", "kind", "format", "pattern"]

    /// A part id people can type and a file can carry: lower case letters, digits, `-` and `_`.
    public static func isValidId(_ s: String) -> Bool {
        !s.isEmpty && s.unicodeScalars.allSatisfy { CharacterSet.lowercaseLetters.contains($0) || CharacterSet.decimalDigits.contains($0) || $0 == "-" || $0 == "_" }
            && s.unicodeScalars.allSatisfy(\.isASCII)
    }

    // MARK: Making a part

    /// The blocks a frame holds that can travel (stages and gates; the finish line and the end belong to the recipe).
    static func travelling(_ ids: [BlockID], in g: Graph) -> [BlockID] {
        ids.filter { id in g.block(id).map { $0.typeRef?.part == .role || $0.kind == .gate } ?? false }
    }

    /// The frame's blocks, the wires between them, the roles they play: a recipe fragment (a version's body).
    public static func body(of frame: FrameID, in g: Graph) throws -> [String: JSONValue] {
        guard let f = g.frame(frame), f.kind == .pattern else { throw PartsError.notAFrame("Only a pattern frame saves as a part") }
        return try body(of: f.members, in: g)
    }

    public static func body(of members: [BlockID], in g: Graph) throws -> [String: JSONValue] {
        let ids = travelling(members, in: g)
        guard !ids.isEmpty else { throw PartsError.empty("The frame holds no stage or gate") }
        let set = Set(ids)
        var frag = Graph()
        frag.blocks = ids.compactMap { g.block($0) }
        frag.wires = g.wires.filter { set.contains($0.from.block) && set.contains($0.to.block) }
        let roles = Set(frag.blocks.compactMap { $0.typeRef?.part == .role ? $0.typeRef?.name : nil })
        frag.roles = g.roles.filter { roles.contains($0.id) }
        frag.settings["recipe"] = .string("part")
        frag.settings["format"] = .number(Double(RecipeCodec.format(g)))
        if let k = g.settings["kind"] { frag.settings["kind"] = k }
        var o = try RecipeCodec.tree(from: frag).json.object
        o["recipe"] = nil
        return o.filter { bodyKeys.contains($0.key) }
    }

    // MARK: Renaming (a prefixed copy)

    /// The fragment with every stage, gate and role id prefixed, and every reference to them (transitions, gate
    /// answers, transition ids) following. Done on the file form so the codec derives labels and wire ids as for any
    /// recipe.
    static func renamed(_ body: [String: JSONValue], prefix: String) -> [String: JSONValue] {
        guard !prefix.isEmpty else { return body }
        var ids = Set<String>()
        for s in body["stages"]?.array ?? [] { if let i = s["id"]?.string { ids.insert(i) } }
        for gt in body["gates"]?.array ?? [] { if let i = gt["id"]?.string { ids.insert(i) } }
        let roles = Set(body["roles"]?.object.keys.map { $0 } ?? [])
        func id(_ s: String) -> String { ids.contains(s) ? prefix + s : s }
        func role(_ s: String) -> String { roles.contains(s) ? prefix + s : s }
        var o = body
        if case .object(let r)? = body["roles"] { o["roles"] = .object(Dictionary(uniqueKeysWithValues: r.map { (prefix + $0.key, $0.value) })) }
        o["stages"] = body["stages"].map { .array($0.array.map { s in
            var m = s.object
            if let i = m["id"]?.string { m["id"] = .string(id(i)) }
            if let r = m["role"]?.string { m["role"] = .string(role(r)) }
            return .object(m)
        }) }
        o["transitions"] = body["transitions"].map { .array($0.array.map { t in
            var m = t.object
            if let a = m["from"]?.string { m["from"] = .string(id(a)) }
            if let b = m["to"]?.string { m["to"] = .string(id(b)) }
            if m["id"] != nil, let a = m["from"]?.string, let b = m["to"]?.string { m["id"] = .string("\(a)>\(b)") }
            return .object(m)
        }) }
        o["gates"] = body["gates"].map { .array($0.array.map { gt in
            var m = gt.object
            if let i = m["id"]?.string { m["id"] = .string(id(i)) }
            for (k, v) in m where k == "next" || k.hasPrefix("on_") { if let s = v.string { m[k] = .string(id(s)) } }
            return .object(m)
        }) }
        return o
    }

    // MARK: Using a part

    /// Copies `version` of `part` into `g`, linked: a group frame `group:<instance>` holds the copy. Ids are prefixed
    /// (`<instance>_`) only when a stage, gate or (different) role of the same name is already there.
    @discardableResult
    public static func insert(_ part: Part, version: Int, into g: inout Graph, instance: String? = nil) throws -> PartUse {
        guard let v = part.version(version) else { throw PartsError.noSuchVersion("\(part.id) has no v\(version)") }
        let base = (instance ?? part.id).replacingOccurrences(of: "-", with: "_")
        var inst = base, n = 2
        while g.frame("group:" + inst) != nil { inst = "\(base)_\(n)"; n += 1 }
        let kind = g.settings["kind"]?.string
        let plain = try v.graph(id: part.id, kind: kind)
        let clash = plain.blocks.contains { b in g.block(b.id) != nil && travelling([b.id], in: plain).contains(b.id) }
            || plain.roles.contains { r in g.role(r.id).map { $0 != r } ?? false }
        let prefix = clash ? inst + "_" : ""
        let frag = prefix.isEmpty ? plain : try v.graph(id: part.id, prefix: prefix, kind: kind)
        let members = merge(frag, into: &g)
        var props: [String: JSONValue] = [linkKey: .string(PartRef(part.id, version).description)]
        if !prefix.isEmpty { props[prefixKey] = .string(prefix) }
        g.frames.append(GraphFrame(id: "group:" + inst, kind: .pattern, members: members, properties: props))
        return PartUse(frame: "group:" + inst, ref: PartRef(part.id, version), prefix: prefix, members: members)
    }

    /// Adds a fragment's stages, gates, internal wires and roles; returns the blocks added. A stage goes before the
    /// finish line and the end (the codec writes stages in block order).
    static func merge(_ frag: Graph, into g: inout Graph) -> [BlockID] {
        let ids = travelling(frag.blocks.map(\.id), in: frag)
        let set = Set(ids)
        for r in frag.roles where g.role(r.id) == nil { g.roles.append(r) }
        let tail = g.blocks.firstIndex { $0.kind == .finish } ?? g.blocks.count
        g.blocks.insert(contentsOf: ids.compactMap { frag.block($0) }, at: tail)
        var taken = Set(g.wires.map(\.id))
        for w in frag.wires where set.contains(w.from.block) && set.contains(w.to.block) {
            var id = w.id, k = 2
            while taken.contains(id) { id = "\(w.id)#\(k)"; k += 1 }
            taken.insert(id)
            g.wires.append(GraphWire(id: id, from: w.from, to: w.to, when: w.when, says: w.says, isSendBack: w.isSendBack,
                                     source: w.source, properties: w.properties))
        }
        return ids
    }

    /// Moves a use to another version of its part: the copy is replaced, the wires into and out of it are kept when
    /// their block and a port of the same name (or type) are still there, and the link names the new version. Returns
    /// the outside wires that had to go.
    @discardableResult
    public static func update(_ use: PartUse, to version: Int, part: Part, in g: inout Graph) throws -> [GraphWire] {
        guard let v = part.version(version) else { throw PartsError.noSuchVersion("\(part.id) has no v\(version)") }
        let frag = try v.graph(id: part.id, prefix: use.prefix, kind: g.settings["kind"]?.string)
        let old = Set(use.members)
        let outside = g.wires.filter { old.contains($0.from.block) != old.contains($0.to.block) }
        // Out with the old copy (and the roles only it played).
        let oldRoles = Set(use.members.compactMap { g.block($0)?.typeRef?.part == .role ? g.block($0)?.typeRef?.name : nil })
        g.wires.removeAll { old.contains($0.from.block) || old.contains($0.to.block) }
        g.blocks.removeAll { old.contains($0.id) }
        let stillPlayed = Set(g.blocks.compactMap { $0.typeRef?.part == .role ? $0.typeRef?.name : nil })
        g.roles.removeAll { oldRoles.contains($0.id) && !stillPlayed.contains($0.id) }
        for i in g.frames.indices where g.frames[i].id != use.frame { g.frames[i].members.removeAll { old.contains($0) && frag.block($0) == nil } }
        // In with the new.
        let members = merge(frag, into: &g)
        if let i = g.frames.firstIndex(where: { $0.id == use.frame }) {
            g.frames[i].members = members
            g.frames[i].properties[linkKey] = .string(PartRef(part.id, version).description)
        }
        // Reconnect the outside wires.
        var dropped: [GraphWire] = []
        for var w in outside {
            func fix(_ r: PortRef, input: Bool, other: PortRef) -> PortRef? {
                guard let b = g.block(r.block) else { return nil }
                let list = input ? b.ports.inputs : b.ports.outputs
                if list.contains(where: { $0.name == r.port }) { return r }
                let otherType = g.block(other.block).flatMap { input ? $0.ports.output(other.port)?.type : $0.ports.input(other.port)?.type }
                guard let t = otherType, let p = list.first(where: { input ? t.feeds($0.type) : $0.type.feeds(t) }) else { return nil }
                return PortRef(r.block, p.name)
            }
            guard let f = fix(w.from, input: false, other: w.to), let t = fix(w.to, input: true, other: w.from) else { dropped.append(w); continue }
            w.from = f; w.to = t
            g.wires.append(w)
        }
        return dropped
    }

    /// Unlinks a use: the copy stays as the recipe's own stages (a plain group), and no later version reaches it.
    public static func detach(_ use: PartUse, in g: inout Graph) {
        guard let i = g.frames.firstIndex(where: { $0.id == use.frame }) else { return }
        g.frames[i].properties[linkKey] = nil
        g.frames[i].properties[prefixKey] = nil
    }

    /// Where a use stands against its part: the same as its pin (current or behind) or edited, or missing.
    public static func status(_ use: PartUse, in g: Graph, part: Part?) -> PartStatus {
        guard let part, let v = part.version(use.ref.version),
              let expected = try? v.graph(id: part.id, prefix: use.prefix, kind: g.settings["kind"]?.string) else { return .missing }
        let d = difference(use, in: g, expected: expected)
        if !d.isEmpty { return .edited(d.summary) }
        return part.latest > use.ref.version ? .behind(latest: part.latest) : .current
    }

    /// The copy in the recipe against the pinned version (blocks, wires between them, their roles).
    public static func difference(_ use: PartUse, in g: Graph, expected: Graph) -> GraphDiff {
        func core(_ x: Graph, _ ids: [BlockID]) -> Graph {
            let set = Set(travelling(ids, in: x))
            var c = Graph()
            c.blocks = x.blocks.filter { set.contains($0.id) }
            c.wires = x.wires.filter { set.contains($0.from.block) && set.contains($0.to.block) }
            let roles = Set(c.blocks.compactMap { $0.typeRef?.part == .role ? $0.typeRef?.name : nil })
            c.roles = x.roles.filter { roles.contains($0.id) }
            return c
        }
        return GraphDiff(from: core(expected, expected.blocks.map(\.id)), to: core(g, use.members))
    }
}

/// A project's parts folder (`<project>/parts/`), and the recipes (`<project>/recipes/`) that use them.
public struct PartsLibrary: Sendable {
    public let project: URL
    public init(project: URL) { self.project = project }

    public var folder: URL { project.appendingPathComponent("parts") }
    public func url(for id: String) -> URL { folder.appendingPathComponent(id + ".yaml") }

    /// Every part, by id; files that do not read are skipped.
    public func list() -> [Part] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { ["yaml", "yml", "json"].contains($0.pathExtension) }
            .compactMap { try? read($0) }
            .sorted { $0.id < $1.id }
    }

    public func part(_ id: String) -> Part? { try? read(url(for: id)) }

    func read(_ url: URL) throws -> Part {
        let data = try Data(contentsOf: url)
        let text = String(decoding: data, as: UTF8.self)
        // JSON inside `.yaml` (D69); a hand-written YAML-syntax part reads through the same ordered tree as recipes.
        if let json = try? JSONValue(data: data) { return try Part(json: json) }
        return try Part(json: DocFile.parse(text).root.json)
    }

    public func write(_ p: Part) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try p.data().write(to: url(for: p.id), options: .atomic)
    }

    /// Saves `body` as the next version of part `id` (v1 for a new part). A body equal to the latest version saves
    /// nothing and returns that version. Recipes that use the part keep their pins.
    @discardableResult
    public func save(body: [String: JSONValue], as id: String, name: String? = nil, note: String? = nil) throws -> PartRef {
        guard Parts.isValidId(id) else { throw PartsError.badId("A part id uses lower-case letters, digits, - and _ (\"\(id)\")") }
        var p = part(id) ?? Part(id: id, name: name ?? id.replacingOccurrences(of: "-", with: " ").capitalized)
        if let name { p.name = name }
        if let last = p.version(p.latest), last.body == body { return PartRef(id, last.version) }
        let n = p.latest + 1
        p.versions.append(PartVersion(version: n, note: note, body: body))
        try write(p)
        return PartRef(id, n)
    }

    /// Saves a pattern frame of `g` as a part (a new version when the part exists), then links that frame to it: the
    /// frame becomes (or is joined by) the group `group:<id>` with `part: <id>@vN`. Returns the graph to save.
    public func save(frame: FrameID, of g: Graph, as id: String, name: String? = nil, note: String? = nil) throws -> (graph: Graph, ref: PartRef) {
        let body = try Parts.body(of: frame, in: g)
        let ref = try save(body: body, as: id, name: name, note: note)
        var out = g
        let link: JSONValue = .string(ref.description)
        if frame.hasPrefix("group:"), let i = out.frames.firstIndex(where: { $0.id == frame }) {
            out.frames[i].properties[Parts.linkKey] = link
            out.frames[i].members = Parts.travelling(out.frames[i].members, in: out)
        } else {
            let members = Parts.travelling(g.frame(frame)?.members ?? [], in: g)
            var inst = id.replacingOccurrences(of: "-", with: "_"), n = 2
            while out.frame("group:" + inst) != nil { inst = "\(id.replacingOccurrences(of: "-", with: "_"))_\(n)"; n += 1 }
            out.frames.append(GraphFrame(id: "group:" + inst, kind: .pattern, members: members, properties: [Parts.linkKey: link]))
        }
        return (out, ref)
    }

    /// The recipes in `recipes/` that use part `id`, with each use.
    public func users(of id: String) -> [(recipe: URL, use: PartUse)] {
        let dir = project.appendingPathComponent("recipes")
        let files = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
            .filter { ["yaml", "yml", "json"].contains($0.pathExtension) && !$0.lastPathComponent.contains(".layout.") && !$0.lastPathComponent.contains(".notes.") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        return files.flatMap { url -> [(recipe: URL, use: PartUse)] in
            guard let data = try? Data(contentsOf: url), let g = try? RecipeCodec().graph(from: data) else { return [] }
            return g.partUses.filter { $0.ref.id == id }.map { (url, $0) }
        }
    }

    public func status(_ use: PartUse, in g: Graph) -> PartStatus { Parts.status(use, in: g, part: part(use.ref.id)) }
}

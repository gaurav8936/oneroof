import Foundation

// LAB-2683 · V2 F3+ · Editing request and write blocks (their file form is in `RecipeCodec` / `RecipeV2`) and the
// retrieval block's settings (the build plan's F3 row "retrieval block settings"; gap analysis row 24: method chips
// BM25 / vector / hybrid, a k dial, an index). Every edit is one undo step on the editor's stack.

/// A retrieval block's settings, kept on its stage as `retrieval: {method, k, index}` (absent = BM25, top 4: what the
/// Acme shortlist does, so an untouched file keeps its bytes). LAB-2740: the emulator reads them (it ran top 4 already;
/// the default here said 5 until the runtime read the setting).
public struct RetrievalSettings: Equatable, Sendable {
    public enum Method: String, CaseIterable, Sendable {
        case bm25, vector, hybrid
        public var label: String { self == .bm25 ? "BM25" : rawValue.capitalized }
    }
    public var method: Method
    public var k: Int
    /// The index it searches (a data store's id); nil = the provisions the step is given.
    public var index: String?

    public init(method: Method = .bm25, k: Int = 4, index: String? = nil) { self.method = method; self.k = k; self.index = index }

    public static let key = "retrieval"
    public static let kRange = 1...50

    /// Is this a retrieval block: an engine part of type shortlist, or a step named for retrieval?
    public static func isRetrieval(_ b: Block, in g: Graph) -> Bool {
        guard b.typeRef?.part == .role else { return false }
        if b.properties[key] != nil { return true }
        let agent = g.role(b.typeRef?.name ?? "")?.agent ?? b.typeRef?.agent
        if let a = agent, EngineParts.named(a)?.type == "shortlist" { return true }
        let n = (b.typeRef?.name ?? b.id).lowercased()
        return n.contains("shortlist") || n.contains("retriev") || n.contains("search")
    }

    /// The block's settings, or the defaults.
    public static func of(_ b: Block) -> RetrievalSettings {
        guard case .object(let o)? = b.properties[key] else { return RetrievalSettings() }
        return RetrievalSettings(method: o["method"]?.string.flatMap(Method.init(rawValue:)) ?? .bm25,
                                 k: o["k"]?.double.map { Int($0) } ?? 4, index: o["index"]?.string)
    }

    public var json: JSONValue {
        var o: [String: JSONValue] = ["method": .string(method.rawValue), "k": .number(Double(k))]
        if let index { o["index"] = .string(index) }
        return .object(o)
    }

    /// "BM25 · top 5" · "Hybrid · top 8 · index provisions".
    public var line: String { ([method.label, "top \(k)"] + (index.map { ["index \($0)"] } ?? [])).joined(separator: " · ") }

    /// Why these settings cannot be used, or nil.
    public var refusal: String? {
        if !Self.kRange.contains(k) { return "k must be \(Self.kRange.lowerBound) to \(Self.kRange.upperBound)." }
        if method != .bm25 && (index ?? "").isEmpty { return "\(method.label) search needs an index of embeddings: name one." }
        return nil
    }
}

public extension GraphEditor {
    // MARK: Retrieval

    func setRetrieval(_ block: BlockID, _ s: RetrievalSettings) throws {
        guard let b = graph.block(block), RetrievalSettings.isRetrieval(b, in: graph) else { throw GraphEditError.unknownBlock(block) }
        if let why = s.refusal { throw GraphEditError.noMatchingPorts(why) }
        try setBlockProperty(block, RetrievalSettings.key, s.json, name: "Retrieve: \(s.line)")
    }

    // MARK: Write blocks

    private func writeBlock(_ id: BlockID) throws -> Block {
        guard let b = graph.block(id), b.typeRef?.part == .write else { throw GraphEditError.unknownBlock(id) }
        return b
    }

    /// The system a write goes to (a stand-in or connector id); it is also the block's one line.
    func setWriteSystem(_ block: BlockID, _ system: String) throws {
        _ = try writeBlock(block)
        let s = system.trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty else { throw GraphEditError.noMatchingPorts("A write names the system it writes to.") }
        try apply("Write to \(s)") { g, _ in
            let i = g.blocks.firstIndex { $0.id == block }!
            g.blocks[i].properties["system"] = .string(s)
            g.blocks[i].sub = s
        }
    }

    // MARK: Routed writes (LAB-2803)

    /// A routed write's systems by value (`route.systems`), in key order.
    static func writeRoute(_ b: Block) -> (by: String, systems: [(value: String, system: String)])? {
        guard let r = b.properties["route"], let m = r["systems"]?.object else { return nil }
        return (r["by"]?.string ?? "", m.keys.sorted().compactMap { k in m[k]?.string.map { (k, $0) } })
    }

    /// What a routed write reads to pick its system (`route.by`, e.g. `attachments.0.doc_type`). Refused when blank.
    func setWriteRouteBy(_ block: BlockID, _ by: String) throws {
        let b = try writeBlock(block)
        let v = by.trimmingCharacters(in: .whitespaces)
        guard !v.isEmpty else { throw GraphEditError.noMatchingPorts("A route reads a field of the case to pick the system, e.g. attachments.0.doc_type.") }
        var r = b.properties["route"]?.object ?? [:]
        r["by"] = .string(v)
        if r["systems"] == nil { r["systems"] = .object([:]) }
        try setRoute(block, .object(r), name: "Route by \(v)")
    }

    /// One value of the route and the system it goes to (nil removes the value). Removing the last value removes the
    /// route; a write left with neither a system nor a route is refused (it would write nowhere).
    func setWriteRouteSystem(_ block: BlockID, value: String, system: String?) throws {
        let b = try writeBlock(block)
        let k = value.trimmingCharacters(in: .whitespaces), sys = system?.trimmingCharacters(in: .whitespaces) ?? ""
        guard !k.isEmpty else { throw GraphEditError.noMatchingPorts("A route value needs a name (a document type, e.g. invoice).") }
        if system != nil && sys.isEmpty { throw GraphEditError.noMatchingPorts("Value \(k) needs the system it writes to.") }
        var r = b.properties["route"]?.object ?? [:]
        var m = r["systems"]?.object ?? [:]
        m[k] = sys.isEmpty ? nil : .string(sys)
        if m.isEmpty {
            guard let own = b.properties["system"]?.string, !own.isEmpty else {
                throw GraphEditError.noMatchingPorts("This is the route's last value and the write names no system: it would write nowhere. Set the system first.")
            }
            try setRoute(block, nil, name: "No route: write to \(own)")
            return
        }
        r["systems"] = .object(m)
        if r["by"] == nil { r["by"] = .string("attachments.0.doc_type") }
        try setRoute(block, .object(r), name: sys.isEmpty ? "Route: drop \(k)" : "Route: \(k) → \(sys)")
    }

    private func setRoute(_ block: BlockID, _ route: JSONValue?, name: String) throws {
        try apply(name) { g, _ in
            let i = g.blocks.firstIndex { $0.id == block }!
            g.blocks[i].properties["route"] = route
            g.blocks[i].sub = g.blocks[i].properties["system"]?.string ?? RecipeCodec.routedSub(route)
        }
    }

    /// The idempotency key: refused when blank (a retry could then write twice).
    func setWriteKey(_ block: BlockID, _ key: String) throws {
        _ = try writeBlock(block)
        let k = key.trimmingCharacters(in: .whitespaces)
        guard !k.isEmpty else { throw GraphEditError.noMatchingPorts("A write needs an idempotency key, so a retry never writes twice.") }
        try setBlockProperty(block, "key", .string(k), name: "Key \(k)")
    }

    /// The event the write happens after (`review.approve`, a stage id), or nil for none.
    func setWriteAfter(_ block: BlockID, _ after: String?) throws {
        _ = try writeBlock(block)
        let a = after?.trimmingCharacters(in: .whitespaces) ?? ""
        try setBlockProperty(block, "after", a.isEmpty ? nil : .string(a), name: a.isEmpty ? "Write whenever reached" : "Write after \(a)")
    }

    /// Adds, changes (a new source) or removes (nil) one field of the record the write sends.
    func setWriteField(_ block: BlockID, _ name: String, from source: String?) throws {
        let b = try writeBlock(block)
        let n = name.trimmingCharacters(in: .whitespaces), src = source?.trimmingCharacters(in: .whitespaces) ?? ""
        guard !n.isEmpty else { throw GraphEditError.noMatchingPorts("A field needs a name.") }
        var o: [String: JSONValue] = { if case .object(let o)? = b.properties["fields"] { return o }; return [:] }()
        o[n] = src.isEmpty ? nil : .string(src)
        try setBlockProperty(block, "fields", o.isEmpty ? nil : .object(o), name: src.isEmpty ? "Drop field \(n)" : "Field \(n) ← \(src)")
    }

    /// What a write can come after: every gate's answers (`gate.answer`) and every stage, in file order.
    static func writeEvents(in g: Graph) -> [String] {
        g.blocks.filter { $0.kind == .gate }.flatMap { b in b.ports.outputs.map { "\(b.id).\($0.name)" } }
            + g.blocks.filter { $0.typeRef?.part == .role }.map(\.id)
    }

    /// The event the wire into a write says it comes after (a gate answer wired into it), when `after` is not set.
    static func impliedAfter(_ block: BlockID, in g: Graph) -> String? {
        g.wires.first { $0.to.block == block && ($0.source == .gateAnswer || $0.source == .gateNext) }.map { "\($0.from.block).\($0.from.port)" }
    }

    /// LAB-2740 · The retrieval block's index as a drop slot: a data store dropped on it becomes the index, and the store
    /// reads into the block (one wire, the store's `read_by`). nil clears the index (the wire stays: a read is a read).
    /// One undo step. A name that is not a store of this recipe is refused.
    func setRetrievalIndex(_ block: BlockID, store: String?) throws {
        guard let b = graph.block(block), RetrievalSettings.isRetrieval(b, in: graph) else { throw GraphEditError.unknownBlock(block) }
        var s = RetrievalSettings.of(b)
        if let store {
            guard let st = graph.block(store), st.typeRef?.part == .store else {
                throw GraphEditError.noMatchingPorts("\(store) is not a data store of this recipe: drop a Register or Search index block on the slot.")
            }
            s.index = st.id
        } else { s.index = nil }
        if let why = s.refusal { throw GraphEditError.noMatchingPorts(why) }
        let settings = s
        try apply(store.map { "Search \($0)" } ?? "No index") { g, _ in
            let i = g.blocks.firstIndex { $0.id == block }!
            g.blocks[i].properties[RetrievalSettings.key] = settings.json
            if let store, !g.wires.contains(where: { $0.from.block == store && $0.to.block == block && $0.source == .reads }),
               let out = g.block(store)?.ports.outputs.first {
                let into = g.blocks[i].ports.inputs.first { out.type.feeds($0.type) }?.name ?? out.name
                g.wires.append(GraphWire(id: GraphEditor.freshWireId(store, block, in: g), from: PortRef(store, out.name), to: PortRef(block, into), source: .reads))
            }
        }
    }

    /// The data stores a retrieval index slot offers (the recipe's store blocks).
    static func stores(in g: Graph) -> [BlockID] { g.blocks.filter { $0.typeRef?.part == .store }.map(\.id) }

    // MARK: Data stores (LAB-2740)

    private func storeBlock(_ id: BlockID) throws -> Block {
        guard let b = graph.block(id), b.typeRef?.part == .store else { throw GraphEditError.unknownBlock(id) }
        return b
    }

    /// Where the store lives in the project (`data/register`); it is also the block's one line. Blank is refused.
    func setStorePath(_ block: BlockID, _ path: String) throws {
        _ = try storeBlock(block)
        let p = path.trimmingCharacters(in: .whitespaces)
        guard !p.isEmpty else { throw GraphEditError.noMatchingPorts("A data store names where it lives in the project (a folder or a file).") }
        guard !p.hasPrefix("/"), !p.contains("..") else { throw GraphEditError.noMatchingPorts("A store's path is inside the project (no leading / and no ..).") }
        try apply("Store at \(p)") { g, _ in
            let i = g.blocks.firstIndex { $0.id == block }!
            g.blocks[i].properties["path"] = .string(p)
            g.blocks[i].sub = p
        }
    }

    /// A register or a search index; the output port follows the kind.
    func setStoreKind(_ block: BlockID, _ kind: String) throws {
        let b = try storeBlock(block)
        guard EndBlockPorts.storeKinds.contains(kind) else { throw GraphEditError.noMatchingPorts("A store is one of \(EndBlockPorts.storeKinds.joined(separator: ", ")).") }
        guard b.properties["kind"]?.string != kind else { return }
        try apply("A \(kind)") { g, _ in
            let i = g.blocks.firstIndex { $0.id == block }!
            let old = g.blocks[i].ports.outputs.first?.name
            var t = g.blocks[i].typeRef!
            let d = EndBlockPorts.storeOutputs(kind)
            t.outputs = d.map(\.name); t.outputDecls = Dictionary(uniqueKeysWithValues: d.map { ($0.name, $0.decl) })
            g.blocks[i].typeRef = t
            g.blocks[i].properties["kind"] = .string(kind)
            for w in g.wires.indices where g.wires[w].from.block == block && g.wires[w].from.port == old { g.wires[w].from.port = d[0].name }
        }
    }

    // MARK: Request blocks

    func setRequestFrom(_ block: BlockID, _ from: String) throws {
        guard let b = graph.block(block), b.typeRef?.part == .data else { throw GraphEditError.unknownBlock(block) }
        guard RecipeV2.requestSources.contains(from) else {
            throw GraphEditError.noMatchingPorts("Work comes from one of \(RecipeV2.requestSources.joined(separator: ", ")).")
        }
        try apply("Start from \(from)") { g, _ in
            let i = g.blocks.firstIndex { $0.id == b.id }!
            g.blocks[i].properties["from"] = .string(from)
            g.blocks[i].sub = "from \(from)"
        }
    }
}

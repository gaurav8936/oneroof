import Foundation

// LAB-2683 · V2 F3+ · Editing request and write blocks (their file form is in `RecipeCodec` / `RecipeV2`) and the
// retrieval block's settings (the build plan's F3 row "retrieval block settings"; gap analysis row 24: method chips
// BM25 / vector / hybrid, a k dial, an index). Every edit is one undo step on the editor's stack.

/// A retrieval block's settings, kept on its stage as `retrieval: {method, k, index}` (absent = BM25, top 5: what the
/// Acme shortlist does, so an untouched file keeps its bytes).
public struct RetrievalSettings: Equatable, Sendable {
    public enum Method: String, CaseIterable, Sendable {
        case bm25, vector, hybrid
        public var label: String { self == .bm25 ? "BM25" : rawValue.capitalized }
    }
    public var method: Method
    public var k: Int
    /// The index it searches (a data store's id); nil = the provisions the step is given.
    public var index: String?

    public init(method: Method = .bm25, k: Int = 5, index: String? = nil) { self.method = method; self.k = k; self.index = index }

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
                                 k: o["k"]?.double.map { Int($0) } ?? 5, index: o["index"]?.string)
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

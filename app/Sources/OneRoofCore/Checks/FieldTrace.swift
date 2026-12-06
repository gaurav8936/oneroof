import Foundation

// LAB-2802 · polish · Per-field data classes traced along wires. LAB-2799 checked a field only on the block whose agent
// declares it. A field does not stay there: whatever a block is given travels with its output, so a field reaches every
// block downstream of where it enters. Here a field **enters** at each block whose agent declares it (`fields:` in
// `agents/*.yaml`: "this agent is given these fields"), and **reaches** every block those blocks feed along forward
// wires (send-backs and store reads are not followed: a send-back carries the verdict back, a read carries the store's
// rows). Its class is the strictest any declaring agent or any intent routed to the recipe gives it.
//
// LAB-2805 (owner, 5 Dec · D94): an intent's fields enter at the **request block**: the request carries them, so every
// block the request reaches is shown them, and C2 checks every model they reach. The request block is the recipe's
// request data block (`request`, from intake) when the graph draws one, else the role blocks the request enters
// (`GraphFacts.entries`). (Before D94 an intent field that no agent was given entered nowhere.) Blueprint v2: a code
// block may split its input (`field_routes` on its agent): a routed field then goes on only to the blocks named,
// never along the block's other wires. C2 reads the trace;
// the canvas draws it as per-field zones.

public struct FieldTrace: Equatable, Sendable {
    public struct Field: Equatable, Sendable, Identifiable {
        public var name: String
        /// The declared class ("" when nobody gives it one).
        public var dataClass: String
        /// Who gives the class: "an intent routed here marks it restricted" / "agent warrant-writer marks it confidential".
        public var source: String
        /// Blocks whose agent declares the field, in graph order.
        public var entries: [BlockID]
        /// Every block the field reaches (the entries first, then downstream in graph order).
        public var reached: [BlockID]
        public var id: String { name }
    }

    public var fields: [Field]
    public init(fields: [Field] = []) { self.fields = fields }

    public var isEmpty: Bool { fields.isEmpty }
    public func field(_ name: String) -> Field? { fields.first { $0.name == name } }
    /// The fields that reach a block, by name.
    public func fields(reaching b: BlockID) -> [Field] { fields.filter { $0.reached.contains(b) } }

    public static func trace(_ g: Graph, _ ctx: CheckContext) -> FieldTrace {
        let f = GraphFacts(g)
        let recipe = g.settings["recipe"]?.string ?? g.settings["id"]?.string ?? ""
        let fromIntents = ctx.intake?.fieldClasses(recipe: recipe, recipeUseCase: g.settings["use_case"]?.string) ?? [:]
        let blocks = f.checked(ctx)
        let order = Dictionary(blocks.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        var entries: [String: [BlockID]] = [:], own: [String: (cls: String, agent: String)] = [:]
        for b in blocks {
            guard let a = f.agent(of: b), let rec = ctx.agents[a] else { continue }
            for (name, c) in rec.fields {
                if !(entries[name]?.contains(b.id) ?? false) { entries[name, default: []].append(b.id) }
                if !c.isEmpty, ControlsModel.rank(c) > ControlsModel.rank(own[name]?.cls ?? "") || own[name] == nil { own[name] = (c, a) }
            }
        }
        // D94: the intent fields enter where the request enters.
        let requestBlocks = Self.requestBlocks(g, f, blocks)
        for (name, c) in fromIntents where !c.isEmpty {
            for b in requestBlocks where !(entries[name]?.contains(b) ?? false) { entries[name, default: []].append(b) }
        }
        var out: [Field] = []
        for name in entries.keys.sorted() {
            let ins = entries[name]!.sorted { (order[$0] ?? 0) < (order[$1] ?? 0) }
            var seen = Set(ins), stack = ins
            while let v = stack.popLast() {
                // Blueprint v2: a code block that splits its input names where this field goes next; it goes nowhere else.
                // Only a code block can split (a model block passes on what it is shown).
                if let b = f.blocks[v], b.kind == .code, let a = f.agent(of: b), let to = ctx.agents[a]?.fieldRoutes[name] {
                    for t in to where f.blocks[t] != nil && seen.insert(t).inserted { stack.append(t) }
                    continue
                }
                for w in f.outgoing[v] ?? [] where !w.isSendBack && seen.insert(w.to.block).inserted { stack.append(w.to.block) }
            }
            let downstream = seen.subtracting(ins).filter { order[$0] != nil }.sorted { order[$0]! < order[$1]! }
            let agentCls = own[name]?.cls ?? "", intentCls = fromIntents[name] ?? ""
            let cls = DataFields.stricter(agentCls.isEmpty ? nil : agentCls, intentCls)
            let shown = cls == "synthetic" ? "public" : cls
            let source: String
            if cls.isEmpty { source = "no class given" }
            else if agentCls.isEmpty || ControlsModel.rank(intentCls) > ControlsModel.rank(agentCls) { source = "an intent routed here marks it \(shown)" }
            else { source = "agent \(own[name]!.agent) marks it \(shown)" }
            out.append(Field(name: name, dataClass: cls, source: source, entries: ins, reached: ins + downstream))
        }
        return FieldTrace(fields: out)
    }

    /// D94: where the request enters the recipe: its request data block(s) (`request`, from intake), else the role
    /// blocks no other block feeds (`GraphFacts.entries`).
    static func requestBlocks(_ g: Graph, _ f: GraphFacts, _ blocks: [Block]) -> [BlockID] {
        let drawn = blocks.filter { b in
            b.typeRef?.part == .data && (b.id == "request" || b.typeRef?.name == "request" || b.typeRef?.outputs.contains("request") == true)
        }.map(\.id)
        return drawn.isEmpty ? f.entries.filter { id in blocks.contains { $0.id == id } } : drawn
    }
}

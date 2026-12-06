import Foundation

// LAB-2520 · V2 F2 · The lookups every check needs, built once per check run (each check is a walk over tens to a few
// hundred blocks; dictionaries keep a 200-block graph well under the 50 ms budget).

struct GraphFacts {
    let g: Graph
    let blocks: [BlockID: Block]
    let roles: [String: GraphRole]
    let outgoing: [BlockID: [GraphWire]]
    let incoming: [BlockID: [GraphWire]]
    let ghosts: Set<BlockID>

    init(_ g: Graph) {
        self.g = g
        var bs: [BlockID: Block] = [:]
        for b in g.blocks + g.ghosts where bs[b.id] == nil { bs[b.id] = b }
        blocks = bs
        roles = Dictionary(g.roles.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var o: [BlockID: [GraphWire]] = [:], i: [BlockID: [GraphWire]] = [:]
        // LAB-2740: a store's `read_by` wire is data, not flow: the walks (reach, entries, loops) never follow it.
        for w in g.wires where w.source != .reads { o[w.from.block, default: []].append(w); i[w.to.block, default: []].append(w) }
        outgoing = o; incoming = i
        ghosts = Set(g.ghosts.map(\.id))
    }

    /// The blocks a check looks at: the file's, plus the ghosts when they count (Rehearse, Save as live).
    func checked(_ ctx: CheckContext) -> [Block] { ctx.ghostsCount ? g.blocks + g.ghosts : g.blocks }

    func role(of b: Block) -> GraphRole? {
        guard b.typeRef?.part == .role, let n = b.typeRef?.name else { return nil }
        return roles[n]
    }
    func agent(of b: Block) -> String? { role(of: b)?.agent ?? b.typeRef?.agent }
    /// The model a block runs: its role's, else its agent file's.
    func model(of b: Block, _ ctx: CheckContext) -> String? {
        role(of: b)?.model ?? agent(of: b).flatMap { ctx.agents[$0]?.model }
    }
    /// The agent type (§ 9): the engine part's, else the agent file's.
    func agentType(of b: Block, _ ctx: CheckContext) -> String? {
        if let a = agent(of: b) { return EngineParts.named(a)?.type ?? ctx.agents[a]?.type }
        return nil
    }

    static func isModel(_ b: Block) -> Bool { [.small, .lm, .agent].contains(b.kind) }
    static func isLanguageModel(_ b: Block) -> Bool { [.lm, .agent].contains(b.kind) }

    /// A checker or judge (C1, C4): by its type when it has one, else by its role's name (builder crews) or an
    /// `independent_of` rule.
    func isCheckerOrJudge(_ b: Block, _ ctx: CheckContext) -> Bool {
        guard b.typeRef?.part == .role else { return false }
        if let t = agentType(of: b, ctx) { return t == "checker" || t == "judge" }
        if role(of: b)?.properties["independent_of"] != nil { return true }
        let n = (b.typeRef?.name ?? b.id).lowercased()
        return n.hasSuffix("checker") || n.contains("judge") || n == "reviewer" || n == "check"
    }

    /// The recipe's data class: its own `data_class`, else its use case's class in the customer's controls.
    func dataClass(_ ctx: CheckContext) -> String? {
        if let c = g.settings["data_class"]?.string { return c }
        // LAB-2799: a recipe that serves more use cases (`use_cases`) carries the strictest of their classes.
        let ucs = ([g.settings["use_case"]?.string].compactMap { $0 } + (g.settings["use_cases"]?.strings ?? []))
        guard !ucs.isEmpty else { return nil }
        return ucs.compactMap { ctx.controls?.dataClass(useCase: $0) }.max { ControlsModel.rank($0) < ControlsModel.rank($1) }
    }

    /// Where the request enters: role blocks no other block feeds (a send-back does not count; nor does a request
    /// block, LAB-2683, which is where the request comes from), else the first one.
    var entries: [BlockID] {
        let roleBlocks = g.blocks.filter { $0.typeRef?.part == .role }
        let e = roleBlocks.filter { b in
            !(incoming[b.id] ?? []).contains { !$0.isSendBack && $0.from.block != b.id && blocks[$0.from.block]?.typeRef?.part != .data }
        }.map(\.id)
        return e.isEmpty ? Array(roleBlocks.prefix(1).map(\.id)) : e
    }

    /// Every block reachable from `start` along wires (forward) or against them.
    func reach(from start: [BlockID], forward: Bool = true, through: ((Block) -> Bool)? = nil) -> Set<BlockID> {
        var seen = Set<BlockID>(), stack = start
        while let n = stack.popLast() {
            guard seen.insert(n).inserted else { continue }
            if let through, let b = blocks[n], !start.contains(n), !through(b) { continue }
            for w in (forward ? outgoing[n] : incoming[n]) ?? [] { stack.append(forward ? w.to.block : w.from.block) }
        }
        return seen
    }

    func label(_ id: BlockID) -> String { blocks[id]?.label ?? id }
}

extension Condition {
    /// Could this condition hold when `output` has `value` (and nothing else is known)? C9's coverage test.
    func mayHold(output o: String, value v: String) -> Bool {
        let lv = v.lowercased()
        switch self {
        case .outputIn(let x, let vs): return x != o || vs.contains { $0.lowercased() == lv }
        case .outputNot(let x, let vs): return x != o || !vs.contains { $0.lowercased() == lv }
        case .absent(let x): return x != o
        case .verdict(let vd): return o != "verdict" || vd.rawValue.lowercased() == lv
        case .all(let cs): return cs.allSatisfy { $0.mayHold(output: o, value: v) }
        case .any(let cs): return cs.contains { $0.mayHold(output: o, value: v) }
        default: return true
        }
    }

    /// Does the condition stop a loop by itself (rounds or budget left)?
    var limitsRounds: Bool {
        switch self {
        case .roundsLeft, .budgetLeft: return true
        case .all(let cs): return cs.contains { $0.limitsRounds }
        case .any(let cs): return cs.allSatisfy { $0.limitsRounds }
        default: return false
        }
    }

    /// Every output the condition reads.
    var outputsRead: [String] {
        switch self {
        case .outputIn(let o, _), .outputNot(let o, _), .compare(let o, _, _), .present(let o), .absent(let o): return [o]
        case .verdict: return ["verdict"]
        case .all(let cs), .any(let cs): return cs.flatMap(\.outputsRead)
        default: return []
        }
    }
}

extension Graph {
    /// Sets (or adds) the role's model: one graph edit for C1, C2 and C11's fixes.
    mutating func setModel(_ model: String, ofRole role: String) {
        if let i = roles.firstIndex(where: { $0.id == role }) { roles[i].model = model }
    }

    mutating func setProperty(_ key: String, _ value: JSONValue, ofBlock id: BlockID) {
        if let i = blocks.firstIndex(where: { $0.id == id }) { blocks[i].properties[key] = value }
    }
}

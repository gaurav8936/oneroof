import Foundation

// LAB-2592 / LAB-2595 / LAB-2596 · V2 F1 · Every canvas edit goes through here: the graph and its layout change
// together, the edit is checked (typed ports, § 5.3), and the state before it is registered on ONE UndoManager as a
// snapshot (research § 3.8: a Graph plus Layout of 200 blocks is tens of KB as a value, simpler and safer than inverse
// operations). One editor, and so one undo stack, per open file.

/// A block you can add from the palette (§ 4.1, Appendix A): its kind, label, one line, and the ports its type
/// declares. Codable so the palette can drag it (`Transferable` lives in the workbench module).
public struct BlockTemplate: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var id: String
    public var kind: BlockKind
    public var label: String
    public var sub: String?
    public var part: TypeRef.Part
    public var inputs: [String]
    public var outputs: [String]
    /// LAB-2683 · Palette › Patterns: a pattern (`PalettePatterns`) adds several blocks in a pattern frame, not one block.
    public var pattern: String?
    /// LAB-2683 · Palette › Models: the registry model the new block's role plays.
    public var model: String?
    /// LAB-2683 · Palette › Data and ends: where a request block's work comes from (`from`).
    public var from: String?
    /// LAB-2655 · F9 batch 4 · A project agent type's declared port types (by port name) and the type's id, which the
    /// new block's role carries (`type`) so the type's rule finds it.
    public var decls: [String: PortDecl]? = nil
    public var agentType: String? = nil
    public init(id: String, kind: BlockKind, label: String, sub: String? = nil, part: TypeRef.Part = .role, inputs: [String] = [], outputs: [String] = [],
                pattern: String? = nil, model: String? = nil, from: String? = nil, decls: [String: PortDecl]? = nil, agentType: String? = nil) {
        self.id = id; self.kind = kind; self.label = label; self.sub = sub; self.part = part; self.inputs = inputs; self.outputs = outputs
        self.pattern = pattern; self.model = model; self.from = from; self.decls = decls; self.agentType = agentType
    }

    /// The block this template makes, under `id`. A write block starts with a stand-in system and an idempotency key,
    /// a request block with where its work comes from, and both take `EndBlockPorts`' declared types for the default
    /// port names (LAB-2683), so they save in their minimal file form.
    public func block(id: BlockID) -> Block {
        var t = TypeRef(part, part == .role ? id : label, inputs: inputs, outputs: outputs)
        var props: [String: JSONValue] = [:]
        func declare(_ d: [NamedPortDecl], _ names: [String], into decls: inout [String: PortDecl]) {
            if names == d.map(\.name) { for p in d { decls[p.name] = p.decl } }
        }
        switch part {
        case .write:
            t.name = id
            declare(EndBlockPorts.writeInputs, inputs, into: &t.inputDecls)
            declare(EndBlockPorts.writeOutputs, outputs, into: &t.outputDecls)
            props = ["system": .string(GraphEditor.defaultWriteSystem), "key": .string("{case.id}:\(id)")]
        case .data:
            t.name = id
            declare(EndBlockPorts.requestOutputs, outputs, into: &t.outputDecls)
            props = ["from": .string(from ?? "intake")]
        case .store:
            // LAB-2740: a data store starts as a register in data/register (`from` carries the kind).
            t.name = id
            let kind = from ?? "register"
            declare(EndBlockPorts.storeOutputs(kind), outputs, into: &t.outputDecls)
            props = ["kind": .string(kind), "path": .string(kind == "index" ? "data/index" : "data/register")]
        default: break
        }
        if let decls {
            for n in inputs { if let d = decls[n] { t.inputDecls[n] = d } }
            for n in outputs { if let d = decls[n] { t.outputDecls[n] = d } }
        }
        return Block(id: id, kind: kind, typeRef: t, label: label, sub: sub, properties: props)
    }

    /// The role a template's block needs so the recipe stays valid: one for a block a registry model plays (Palette ›
    /// Models). Other role templates add none, as before.
    public func role(for id: BlockID) -> GraphRole? {
        if part == .role, let agentType {
            let by = kind == .code ? "code" : kind == .small ? "small-model" : kind == .person ? "person" : "model"
            return GraphRole(id: id, by: by, model: model, properties: ["type": .string(agentType)])
        }
        guard part == .role, let model else { return nil }
        return GraphRole(id: id, by: kind == .small ? "small-model" : "model", model: model)
    }

    /// The Designer's palette for a system or builder recipe (Appendix A): Patterns · Who plays a role · Engine parts ·
    /// Models (the project registry's pins) · Data and ends (request, schedule, write, finish line). The F1 preview
    /// keeps `recipePalette`.
    public static func designerPalette(models: [ModelEntry] = []) -> [(section: String, items: [BlockTemplate])] {
        let who = recipePalette[0].items.filter { [.code, .small, .lm, .agent, .person, .gate].contains($0.kind) }
        let modelItems = models.filter { $0.kind != "code" }.map { m -> BlockTemplate in
            let small = m.kind == "classic"
            let pin = m.versions.last.map { "pinned \($0)" } ?? "pinned by id"
            return BlockTemplate(id: "model.\(m.id)", kind: small ? .small : .lm, label: m.id, sub: "\(small ? "small trained model" : "language model") · \(pin)",
                                 inputs: small ? ["pairs"] : ["document"], outputs: small ? ["changes"] : ["fields"], model: m.id)
        }
        return [
            ("Patterns", PalettePatterns.all.map { p in
                BlockTemplate(id: "pattern.\(p.id)", kind: p.kind, label: p.title, sub: p.line, part: .role, pattern: p.id)
            }),
            ("Who plays a role", who),
            recipePalette[1],
            ("Models", modelItems),
            ("Data and ends", [
                BlockTemplate(id: "request", kind: .data, label: "Request", sub: "what starts the recipe · from intake", part: .data,
                              outputs: EndBlockPorts.requestOutputs.map(\.name), from: "intake"),
                BlockTemplate(id: "schedule", kind: .data, label: "Schedule", sub: "a timer starts it", part: .data,
                              outputs: EndBlockPorts.requestOutputs.map(\.name), from: "schedule"),
                // LAB-2740: data stores a step reads (a register, a search index).
                BlockTemplate(id: "register", kind: .data, label: "Register", sub: "a data store a step reads", part: .store,
                              outputs: EndBlockPorts.storeOutputs("register").map(\.name), from: "register"),
                BlockTemplate(id: "index", kind: .data, label: "Search index", sub: "what a retrieval step searches", part: .store,
                              outputs: EndBlockPorts.storeOutputs("index").map(\.name), from: "index"),
                BlockTemplate(id: "write", kind: .write, label: "Write", sub: "to a system, through the outbox", part: .write,
                              inputs: EndBlockPorts.writeInputs.map(\.name), outputs: EndBlockPorts.writeOutputs.map(\.name)),
                BlockTemplate(id: "finish", kind: .finish, label: "Finish line", sub: "a check that exits 0", part: .finish),
            ]),
        ]
    }

    /// The palette's "who plays a role" and engine-part sections for a recipe (Appendix A, recipe set).
    public static let recipePalette: [(section: String, items: [BlockTemplate])] = [
        ("Who plays a role", [
            BlockTemplate(id: "code", kind: .code, label: "Code step", sub: "exact, free", inputs: ["document"], outputs: ["fields"]),
            BlockTemplate(id: "small", kind: .small, label: "Small trained model", sub: "from the registry", inputs: ["pairs"], outputs: ["changes"]),
            BlockTemplate(id: "lm", kind: .lm, label: "Language model", sub: "reads, phrases, judges", inputs: ["verified"], outputs: ["warrant"]),
            BlockTemplate(id: "agent", kind: .agent, label: "Builder agent", sub: "a coding agent", inputs: ["scope"], outputs: ["handoff"]),
            BlockTemplate(id: "person", kind: .person, label: "Person", sub: "a review queue", inputs: ["warrant"], outputs: ["label"]),
            BlockTemplate(id: "gate", kind: .gate, label: "Gate", sub: "waits for a named person", part: .gate, outputs: ["approve", "reject"]),
            BlockTemplate(id: "data", kind: .data, label: "Data", sub: "an input or a store", part: .data, outputs: ["document"]),
            BlockTemplate(id: "write", kind: .write, label: "Write", sub: "outbox, idempotent", part: .write, inputs: ["record"], outputs: ["result"]),
            BlockTemplate(id: "finish", kind: .finish, label: "Finish line", sub: "a check that exits 0", part: .finish),
        ]),
        ("Engine parts", [
            BlockTemplate(id: "provision-cutter", kind: .code, label: "Provision cutter", sub: "sections + fingerprints", inputs: ["docket.old", "docket.new"], outputs: ["provisions"]),
            BlockTemplate(id: "guard", kind: .code, label: "Guard", sub: "numbers, duties, negation", inputs: ["pair_scores"], outputs: ["changes"]),
            BlockTemplate(id: "citation-verifier", kind: .code, label: "Citation verifier", sub: "span → fingerprint", inputs: ["citations"], outputs: ["verified"]),
            BlockTemplate(id: "mapper", kind: .code, label: "Mapper", sub: "change → register", inputs: ["changes"], outputs: ["affected"]),
            BlockTemplate(id: "router", kind: .code, label: "Router", sub: "owner by category", inputs: ["warrant"], outputs: ["queue"]),
        ]),
    ]
}

public enum GraphEditError: Error, Equatable, LocalizedError {
    case unknownBlock(BlockID), unknownWire(WireID), notAnOutput(PortRef), notAnInput(PortRef)
    case typeMismatch(from: PortType, to: PortType), sameBlock, duplicate(WireID)
    case noMatchingPorts(String)
    public var errorDescription: String? {
        switch self {
        case .unknownBlock(let b): return "No block \(b)."
        case .unknownWire(let w): return "No wire \(w)."
        case .notAnOutput(let p): return "\(p.block).\(p.port) is not an output."
        case .notAnInput(let p): return "\(p.block).\(p.port) is not an input."
        case .typeMismatch(let a, let b): return "An output of type \(a) cannot feed an input of type \(b)."
        case .sameBlock: return "A block cannot wire to itself."
        case .duplicate(let w): return "Already wired (\(w))."
        case .noMatchingPorts(let s): return s
        }
    }
}

/// V2 F7: an edit refused because the graph's structure is read-only here (`GraphEditor.structureLock`).
public struct GraphLockedError: Error, LocalizedError, Equatable, Sendable {
    public var message: String
    public init(message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// The graph and its layout as one undoable value.
public struct GraphSnapshot: Equatable, Sendable {
    public var graph: Graph
    public var layout: GraphLayout
    public init(graph: Graph, layout: GraphLayout) { self.graph = graph; self.layout = layout }
}

public final class GraphEditor {
    public private(set) var graph: Graph
    public private(set) var layout: GraphLayout
    public let undoManager: UndoManager
    /// Called after every change, including undo and redo.
    public var onChange: (() -> Void)?
    public private(set) var revision = 0
    /// Steps of undo available (the run bar's "14 steps of undo"), counted here because UndoManager has no count.
    public private(set) var undoDepth = 0
    /// V2 F7 (D63, the system map): while set, an edit that changes the graph (its structure) is refused with this
    /// reason (`GraphLockedError`); layout-only edits (move, tidy) still apply.
    public var structureLock: String?

    public init(graph: Graph, layout: GraphLayout = GraphLayout(), undoManager: UndoManager? = nil) {
        self.graph = graph; self.layout = layout
        let u = undoManager ?? UndoManager()
        // Groups are opened and closed per edit here, so the stack behaves the same in tests (no run loop) and the app.
        u.groupsByEvent = false
        u.levelsOfUndo = 200
        self.undoManager = u
    }

    public var snapshot: GraphSnapshot { GraphSnapshot(graph: graph, layout: layout) }

    /// Apply one named edit. On a throw nothing changes and nothing is registered.
    @discardableResult
    public func apply<T>(_ name: String, _ edit: (inout Graph, inout GraphLayout) throws -> T) throws -> T {
        var g = graph, l = layout
        let r = try edit(&g, &l)
        guard g != graph || l != layout else { return r }
        if let why = structureLock, g != graph {
            // A move that would carry a block into or out of a frame keeps the frames as they are (they stretch).
            guard g.blocks == graph.blocks, g.wires == graph.wires, g.frames.map(\.id) == graph.frames.map(\.id), l.positions != layout.positions else {
                throw GraphLockedError(message: why)
            }
            g = graph
            l.frames = FrameMembership.fitted(g, l)
            guard l != layout else { return r }
        }
        commit(GraphSnapshot(graph: g, layout: l), name: name)
        return r
    }

    private func commit(_ next: GraphSnapshot, name: String) {
        let before = snapshot
        undoManager.beginUndoGrouping()
        undoManager.registerUndo(withTarget: self) { $0.restore(before, name: name) }
        undoManager.setActionName(name)
        undoManager.endUndoGrouping()
        undoDepth = min(undoDepth + 1, undoManager.levelsOfUndo)
        set(next)
    }

    /// Undo and redo both come through here, each registering the other.
    private func restore(_ s: GraphSnapshot, name: String) {
        // Counted here, not in undo() / redo(), so the app's Edit menu (which calls the UndoManager directly through
        // the responder chain) keeps the run bar's count right too.
        if undoManager.isUndoing { undoDepth = max(0, undoDepth - 1) } else if undoManager.isRedoing { undoDepth += 1 }
        let current = snapshot
        undoManager.registerUndo(withTarget: self) { $0.restore(current, name: name) }
        undoManager.setActionName(name)
        set(s)
    }

    private func set(_ s: GraphSnapshot) {
        graph = s.graph; layout = s.layout; revision += 1
        onChange?()
    }

    public func undo() { if undoManager.canUndo { undoManager.undo() } }
    public func redo() { if undoManager.canRedo { undoManager.redo() } }

    // MARK: Edits

    /// Move blocks (a drag registers once, on its end; arrows move 8 pt, ⇧ arrows 40 pt). Positions snap to the grid.
    /// Frames follow their members, and a block dropped outside a frame leaves it (or inside one, joins it): part 2's
    /// `moveBlocks` in CanvasEditing.swift. The membership changes are returned for the warning line.
    @discardableResult
    public func move(_ moves: [BlockID: GraphPoint], name: String = "Move") -> [FrameMembership.Change] {
        moveBlocks(moves, name: name)
    }

    @discardableResult
    public func nudge(_ ids: [BlockID], dx: Double, dy: Double) -> [FrameMembership.Change] {
        var m: [BlockID: GraphPoint] = [:]
        for id in ids { if let p = layout.positions[id] { m[id] = GraphPoint(x: p.x + dx, y: p.y + dy) } }
        return move(m, name: ids.count == 1 ? "Move \(ids[0])" : "Move \(ids.count) blocks")
    }

    /// A fresh block id from a name: `guard`, then `guard-2`, `guard-3` …
    public static func freshId(_ base: String, in g: Graph) -> BlockID {
        let parts = base.lowercased().split { !($0.isLetter || $0.isNumber) }
        let stem = parts.isEmpty ? "block" : parts.joined(separator: "-")
        let taken = Set((g.blocks + g.ghosts).map(\.id))
        if !taken.contains(stem) { return stem }
        var i = 2
        while taken.contains("\(stem)-\(i)") { i += 1 }
        return "\(stem)-\(i)"
    }

    /// A fresh wire id in F0's form, `<from>><to>`, then `#2` … for repeats.
    public static func freshWireId(_ from: BlockID, _ to: BlockID, in g: Graph) -> WireID {
        let base = "\(from)>\(to)"
        let taken = Set(g.wires.map(\.id))
        if !taken.contains(base) { return base }
        var i = 2
        while taken.contains("\(base)#\(i)") { i += 1 }
        return "\(base)#\(i)"
    }

    /// Drop a palette block on the canvas (snapped to the grid).
    @discardableResult
    public func add(_ t: BlockTemplate, at p: GraphPoint) throws -> BlockID {
        try apply("Add \(t.label)") { g, l in
            let id = Self.freshId(t.part == .role ? t.id : t.label, in: g)
            g.blocks.append(t.block(id: id))
            if let r = t.role(for: id), g.role(id) == nil { g.roles.append(r) }
            l.positions[id] = GraphPoint(x: CanvasMetrics.snap(p.x), y: CanvasMetrics.snap(p.y))
            return id
        }
    }

    public func remove(_ ids: Set<BlockID>) {
        guard !ids.isEmpty else { return }
        _ = try? apply(ids.count == 1 ? "Delete \(ids.first!)" : "Delete \(ids.count) blocks") { g, l in
            g.blocks.removeAll { ids.contains($0.id) }
            g.ghosts.removeAll { ids.contains($0.id) }
            g.wires.removeAll { ids.contains($0.from.block) || ids.contains($0.to.block) }
            for i in g.frames.indices { g.frames[i].members.removeAll { ids.contains($0) } }
            l = l.pruned(to: g)
        }
    }

    public func removeWire(_ id: WireID) throws {
        guard graph.wire(id) != nil else { throw GraphEditError.unknownWire(id) }
        try apply("Delete wire") { g, _ in g.wires.removeAll { $0.id == id } }
    }

    /// Why `from` → `to` cannot be wired, or nil when it can (§ 5.3: same type or a declared widening).
    public static func refusal(_ from: PortRef, _ to: PortRef, in g: Graph) -> GraphEditError? {
        guard let a = g.block(from.block) else { return .unknownBlock(from.block) }
        guard let b = g.block(to.block) else { return .unknownBlock(to.block) }
        guard from.block != to.block else { return .sameBlock }
        guard let o = a.ports.output(from.port) else { return .notAnOutput(from) }
        guard let i = b.ports.input(to.port) else { return .notAnInput(to) }
        guard o.type.feeds(i.type) else { return .typeMismatch(from: o.type, to: i.type) }
        if let w = g.wires.first(where: { $0.from == from && $0.to == to }) { return .duplicate(w.id) }
        return nil
    }

    /// Does `to` already reach `from` along forward wires? Then a wire from → to closes a loop: a send-back.
    public static func reaches(_ start: BlockID, _ target: BlockID, in g: Graph) -> Bool {
        var seen: Set<BlockID> = [start], stack = [start]
        while let v = stack.popLast() {
            if v == target { return true }
            for w in g.wires where !w.isSendBack && w.from.block == v && seen.insert(w.to.block).inserted { stack.append(w.to.block) }
        }
        return false
    }

    /// Port-to-port wiring (§ 14: drag from an output port to an input port). A wire back to an upstream block is a
    /// send-back.
    @discardableResult
    public func connect(_ from: PortRef, _ to: PortRef, when: Condition? = nil, says: String? = nil) throws -> WireID {
        if let r = Self.refusal(from, to, in: graph) { throw r }
        return try apply("Wire \(from.block) → \(to.block)") { g, _ in
            let id = Self.freshWireId(from.block, to.block, in: g)
            // LAB-2740: a wire out of a data store is a read (the store's `read_by`), never a send-back.
            if g.block(from.block)?.typeRef?.part == .store {
                g.wires.append(GraphWire(id: id, from: from, to: to, source: .reads))
                return id
            }
            g.wires.append(GraphWire(id: id, from: from, to: to, when: when, says: says, isSendBack: Self.reaches(to.block, from.block, in: g)))
            return id
        }
    }

    /// Drop a palette block on a wire (§ 14 "Insert into a wire"): A → B becomes A → new → B, with the condition kept
    /// on the upstream half. Refused when the new block has no input the wire's output feeds, or no output that feeds
    /// the wire's input.
    @discardableResult
    public func insert(_ t: BlockTemplate, into wireId: WireID, at p: GraphPoint) throws -> BlockID {
        guard let w = graph.wire(wireId) else { throw GraphEditError.unknownWire(wireId) }
        guard let a = graph.block(w.from.block), let b = graph.block(w.to.block) else { throw GraphEditError.unknownBlock(w.from.block) }
        let probe = t.block(id: "_probe")
        let outType = a.ports.output(w.from.port)?.type ?? .untyped
        let inType = b.ports.input(w.to.port)?.type ?? .untyped
        guard let nIn = probe.ports.inputs.first(where: { outType.feeds($0.type) }) else {
            throw GraphEditError.noMatchingPorts("\(t.label) takes no \(outType): it cannot go on this wire.")
        }
        guard let nOut = probe.ports.outputs.first(where: { $0.type.feeds(inType) }) else {
            throw GraphEditError.noMatchingPorts("\(t.label) gives no \(inType): it cannot go on this wire.")
        }
        return try apply("Insert \(t.label)") { g, l in
            let id = Self.freshId(t.part == .role ? t.id : t.label, in: g)
            g.blocks.append(t.block(id: id))
            if let r = t.role(for: id), g.role(id) == nil { g.roles.append(r) }
            l.positions[id] = GraphPoint(x: CanvasMetrics.snap(p.x), y: CanvasMetrics.snap(p.y))
            let i = g.wires.firstIndex { $0.id == wireId }!
            var up = w
            up.to = PortRef(id, nIn.name)
            let down = GraphWire(id: "", from: PortRef(id, nOut.name), to: w.to, isSendBack: w.isSendBack)
            g.wires.remove(at: i)
            let upId = Self.freshWireId(up.from.block, id, in: g)
            g.wires.insert(GraphWire(id: upId, from: up.from, to: up.to, when: up.when, says: up.says, isSendBack: false, source: up.source, properties: up.properties), at: i)
            let downId = Self.freshWireId(id, down.to.block, in: g)
            g.wires.insert(GraphWire(id: downId, from: down.from, to: down.to, isSendBack: down.isSendBack), at: i + 1)
            for fi in g.frames.indices where g.frames[fi].members.contains(w.from.block) && g.frames[fi].members.contains(w.to.block) {
                g.frames[fi].members.append(id)
            }
            return id
        }
    }

    /// Tidy layout (⌘⇧L), one undo step.
    public func tidy(_ scope: TidyLayout.Scope = .all, options: TidyLayout.Options = .init()) {
        _ = try? apply(scope == .all ? "Tidy layout" : "Place new blocks") { g, l in
            l = TidyLayout(options).layout(g, existing: l, scope: scope)
        }
    }
}

// MARK: - Words for people (chips, VoiceOver)

public extension BlockKind {
    /// What VoiceOver says for the kind (§ 14: "small trained model").
    var spoken: String {
        switch self {
        case .code: return "code step"
        case .small: return "small trained model"
        case .lm: return "language model"
        case .agent: return "builder agent"
        case .person: return "person"
        case .gate: return "gate"
        case .data: return "data"
        case .write: return "write"
        case .finish: return "finish line"
        }
    }
    /// The glyph that backs the shape up (§ 5.1), for people who cannot see colour and for small sizes.
    var glyph: String {
        switch self {
        case .code: return "{}"
        case .small: return "◆"
        case .lm, .agent: return "✦"
        case .person: return "●"
        case .gate: return "◇"
        case .data: return "▤"
        case .write: return "⇥"
        case .finish: return "▶"
        }
    }
}

public extension Condition {
    /// The chip on a conditional wire (§ 6.1), e.g. `verdict = PASS`, `kind ∈ material · inserted`, `rounds left`.
    var chip: String {
        switch self {
        case .outputIn(let o, let vs): return vs.count == 1 ? "\(o) = \(vs[0])" : "\(o) ∈ \(vs.joined(separator: " · "))"
        case .outputNot(let o, let vs): return "\(o) ∉ \(vs.joined(separator: " · "))"
        case .compare(let o, let op, let v): return "\(o) \(op == .atLeast ? "≥" : "≤") \(v.formatted())"
        case .present(let o): return o
        case .absent(let o): return "no \(o)"
        case .verdict(let v): return "verdict = \(v.rawValue)"
        case .roundsLeft: return "rounds left"
        case .noRoundsLeft: return "no rounds left"
        case .budgetLeft: return "budget left"
        case .noBudgetLeft: return "over budget"
        case .gateAnswer(let a): return a
        case .all(let cs): return cs.map(\.chip).joined(separator: " · ")
        case .any(let cs): return cs.map(\.chip).joined(separator: " or ")
        }
    }
}

/// VoiceOver's sentences for a recipe (§ 14): "Step 4 of 9, matcher, small trained model, mock. In: pairs from
/// shortlist. Out: changes to guard." Steps are numbered in reading (topological) order.
public struct GraphSpeech {
    public let order: [BlockID]
    private let pos: [BlockID: Int]
    private let graph: Graph
    public init(_ g: Graph) {
        graph = g
        order = GraphOrder.topological(g)
        pos = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
    }
    public func index(_ id: BlockID) -> Int? { pos[id] }

    public func label(_ b: Block, ghost: Bool = false) -> String {
        let n = order.count, i = (pos[b.id] ?? 0) + 1
        return "Step \(i) of \(n), \(b.label), \(ghost ? "suggested " : "")\(b.kind.spoken)\(b.tag == .mock ? ", mock" : "")"
    }

    public func inputs(_ b: Block) -> String {
        let ws = graph.wires.filter { $0.to.block == b.id }
        guard !ws.isEmpty else { return b.ports.inputs.isEmpty ? "nothing" : b.ports.inputs.map { "\($0.type) unwired" }.joined(separator: ", ") }
        return ws.map { w in "\(b.ports.input(w.to.port)?.type.rawValue ?? w.to.port) from \(graph.block(w.from.block)?.label ?? w.from.block)" }.joined(separator: ", ")
    }

    public func outputs(_ b: Block) -> String {
        let ws = graph.wires.filter { $0.from.block == b.id }
        guard !ws.isEmpty else { return b.ports.outputs.isEmpty ? "nothing" : b.ports.outputs.map { "\($0.type) unwired" }.joined(separator: ", ") }
        return ws.map { w in "\(b.ports.output(w.from.port)?.type.rawValue ?? w.from.port) to \(graph.block(w.to.block)?.label ?? w.to.block)" }.joined(separator: ", ")
    }

    public func sentence(_ b: Block) -> String { "\(label(b)). In: \(inputs(b)). Out: \(outputs(b))." }

    public func wire(_ w: GraphWire) -> String {
        let a = graph.block(w.from.block)?.label ?? w.from.block, b = graph.block(w.to.block)?.label ?? w.to.block
        let kind = w.isSendBack ? "Send-back" : "Wire"
        return "\(kind) from \(a) to \(b)" + (w.when.map { ", when \($0.chip)" } ?? "")
    }
}

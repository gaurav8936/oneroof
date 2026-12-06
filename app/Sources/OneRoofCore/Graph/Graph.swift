import Foundation

// LAB-2478 · V2 F0 · Graph core (design reference V2 § 15). The canvas's model of one definition file: blocks with
// typed ports, wires with conditions, frames, and the ghosts the canvas suggests. It is a view of the file, never a
// second source of truth (§ 13): a codec (`GraphCodec`) builds it from the file and writes it back, and a layout
// sidecar (`GraphLayout`) holds only where things sit on the canvas.
//
// Beyond § 15 the graph keeps, so a save never drops anything: the recipe's roles (`roles`, a block points at its role
// through `typeRef`), the file's other settings (`settings`: id, name, lead, sources, record …), each block's, wire's
// and frame's other keys (`properties`), and the keys the canvas cannot draw (`unmodelled`, for the YAML-view banner
// of § 13.3 rule 4). See NOTES.md of the F0 unit for each deviation.

public typealias BlockID = String
public typealias WireID = String
public typealias FrameID = String
public typealias PatternID = String

/// Who plays a block, and so its shape (§ 5.1).
public enum BlockKind: String, Codable, Sendable, CaseIterable {
    case code, small, lm, agent, person, gate, data, write, finish

    /// The kind a role's `by` gives: code, a small trained model, a language model (an agent in a builder recipe), a
    /// person. Unknown values read as a language model, as the recipe reader does.
    public static func of(by: String?, builder: Bool) -> BlockKind {
        switch (by ?? "model").lowercased() {
        case "code": return .code
        case "small-model", "small", "small_model": return .small
        case "person", "people", "human": return .person
        default: return builder ? .agent : .lm
        }
    }
}

/// Where a block's work runs on the current target (the MOCK badge, § 5.2).
public enum RunTag: String, Codable, Sendable { case mock, real, plugIn = "plug-in" }

/// What a block is an instance of. Its ports are derived from it (§ 5.3: declared by the type, never by hand).
public struct TypeRef: Codable, Equatable, Sendable {
    /// LAB-2740: `store` is a data store a step reads (a register, a search index), drawn as a data block.
    public enum Part: String, Codable, Sendable { case role, gate, finish, end, data, write, store }
    public var part: Part
    /// The role that plays a stage (or the gate's id, `finish`, `end`).
    public var name: String
    /// Declared inputs: a stage's `inputs`, a gate's `shows`.
    public var inputs: [String]
    /// Declared outputs: a stage's `outputs`, a gate's `answers`.
    public var outputs: [String]
    /// The engine part (agent id) that plays the stage, e.g. `numbers-guard`: its declarations type the ports the file
    /// does not (format v3, `EngineParts`).
    public var agent: String?
    /// Port types and output values declared in the file (format v3), by port name.
    public var inputDecls: [String: PortDecl]
    public var outputDecls: [String: PortDecl]

    public init(_ part: Part, _ name: String, inputs: [String] = [], outputs: [String] = [], agent: String? = nil,
                inputDecls: [String: PortDecl] = [:], outputDecls: [String: PortDecl] = [:]) {
        self.part = part; self.name = name; self.inputs = inputs; self.outputs = outputs; self.agent = agent
        self.inputDecls = inputDecls; self.outputDecls = outputDecls
    }

    enum CodingKeys: String, CodingKey { case part, name, inputs, outputs, agent, inputDecls, outputDecls }

    /// F0's keys are enough (a ghost in an older sidecar still opens).
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        part = try c.decode(Part.self, forKey: .part)
        name = try c.decode(String.self, forKey: .name)
        inputs = try c.decodeIfPresent([String].self, forKey: .inputs) ?? []
        outputs = try c.decodeIfPresent([String].self, forKey: .outputs) ?? []
        agent = try c.decodeIfPresent(String.self, forKey: .agent)
        inputDecls = try c.decodeIfPresent([String: PortDecl].self, forKey: .inputDecls) ?? [:]
        outputDecls = try c.decodeIfPresent([String: PortDecl].self, forKey: .outputDecls) ?? [:]
    }

    public func encode(to e: Encoder) throws {
        var c = e.container(keyedBy: CodingKeys.self)
        try c.encode(part, forKey: .part); try c.encode(name, forKey: .name)
        try c.encode(inputs, forKey: .inputs); try c.encode(outputs, forKey: .outputs)
        try c.encodeIfPresent(agent, forKey: .agent)
        if !inputDecls.isEmpty { try c.encode(inputDecls, forKey: .inputDecls) }
        if !outputDecls.isEmpty { try c.encode(outputDecls, forKey: .outputDecls) }
    }

    /// Does the file declare any port's type (format v3)?
    public var isDeclared: Bool { !inputDecls.isEmpty || !outputDecls.isEmpty }
}

/// A typed input or output on a block.
public struct Port: Codable, Equatable, Sendable {
    public enum Direction: String, Codable, Sendable { case input, output }
    /// Where the port's type came from (see `PortTypes.swift`): the file, the engine part, or a guess from its name
    /// (files written before format v3 only).
    public enum Origin: String, Codable, Sendable { case declared, part, guessed, canvas }
    public let name: String
    public let type: PortType
    public let direction: Direction
    /// The output's declared values (a verdict: PASS, FAIL; the guard's change labels), which a condition picks from.
    public let values: [String]?
    public let origin: Origin

    public init(name: String, type: PortType, direction: Direction, values: [String]? = nil, origin: Origin = .canvas) {
        self.name = name; self.type = type; self.direction = direction; self.values = values; self.origin = origin
    }

    enum CodingKeys: String, CodingKey { case name, type, direction, values, origin }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        type = try c.decode(PortType.self, forKey: .type)
        direction = try c.decode(Direction.self, forKey: .direction)
        values = try c.decodeIfPresent([String].self, forKey: .values)
        origin = try c.decodeIfPresent(Origin.self, forKey: .origin) ?? .guessed
    }
}

public struct Ports: Codable, Equatable, Sendable {
    public var inputs: [Port]
    public var outputs: [Port]
    public init(inputs: [Port] = [], outputs: [Port] = []) { self.inputs = inputs; self.outputs = outputs }

    public func input(_ name: String) -> Port? { inputs.first { $0.name == name } }
    public func output(_ name: String) -> Port? { outputs.first { $0.name == name } }

    /// The ports a type declares (§ 5.3). A stage: its inputs and outputs, each typed by the file's declaration
    /// (format v3), else by its engine part, else (a file written before v3) guessed from its name. A gate: one input
    /// that takes the case, one output per answer (approve when none is declared). The finish line and the end: one
    /// input.
    public static func derive(_ t: TypeRef?) -> Ports {
        guard let t else { return Ports() }
        let part = EngineParts.named(t.agent)
        func port(_ n: String, _ d: Port.Direction) -> Port {
            if let decl = (d == .input ? t.inputDecls : t.outputDecls)[n] {
                return Port(name: n, type: decl.type, direction: d, values: decl.values, origin: .declared)
            }
            if let decl = d == .input ? part?.input(n) : part?.output(n) {
                return Port(name: n, type: decl.type, direction: d, values: decl.values, origin: .part)
            }
            let type = PortType.guessed(fromName: n)
            return Port(name: n, type: type, direction: d,
                        values: d == .output && type == .verdict && n.lowercased().hasSuffix("verdict") ? Condition.Verdict.allCases.map(\.rawValue) : nil,
                        origin: .guessed)
        }
        switch t.part {
        case .role, .data, .write, .store:
            return Ports(inputs: t.inputs.map { port($0, .input) }, outputs: t.outputs.map { port($0, .output) })
        case .gate:
            let answers = t.outputs.isEmpty ? ["approve"] : t.outputs
            return Ports(inputs: [Port(name: "in", type: .any, direction: .input)],
                         outputs: answers.map { Port(name: $0, type: .answer, direction: .output, values: [$0]) })
        case .finish, .end:
            return Ports(inputs: [Port(name: "in", type: .any, direction: .input)])
        }
    }
}

/// One part on the canvas (§ 5).
public struct Block: Codable, Identifiable, Equatable, Sendable {
    /// Stable: the stage id, gate id, `finish` or `end`.
    public let id: BlockID
    public var kind: BlockKind
    public var typeRef: TypeRef? { didSet { ports = Ports.derive(typeRef) } }
    public var label: String
    public var sub: String?
    /// Derived from `typeRef`, never edited by hand.
    public private(set) var ports: Ports
    public var tag: RunTag?
    /// The file entry's other keys (a stage's `procedure`, a gate's `asks` and `timeout`, the finish line's `check`).
    public var properties: [String: JSONValue]

    public init(id: BlockID, kind: BlockKind, typeRef: TypeRef?, label: String, sub: String? = nil, tag: RunTag? = nil,
                properties: [String: JSONValue] = [:]) {
        self.id = id; self.kind = kind; self.typeRef = typeRef; self.label = label; self.sub = sub; self.tag = tag
        self.properties = properties; self.ports = Ports.derive(typeRef)
    }
}

/// A role a recipe declares: who plays it (`by`), the agent and model, and its other keys (`does`, `writes` …).
public struct GraphRole: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var by: String?
    public var agent: String?
    public var model: String?
    public var properties: [String: JSONValue]
    public init(id: String, by: String? = nil, agent: String? = nil, model: String? = nil, properties: [String: JSONValue] = [:]) {
        self.id = id; self.by = by; self.agent = agent; self.model = model; self.properties = properties
    }
}

public struct PortRef: Codable, Equatable, Hashable, Sendable {
    public var block: BlockID
    public var port: String
    public init(_ block: BlockID, _ port: String) { self.block = block; self.port = port }
}

/// When work moves along a wire (§ 6.2), picked from the upstream block's declared outputs.
public indirect enum Condition: Codable, Equatable, Sendable {
    public enum Op: String, Codable, Sendable { case atLeast = ">=", atMost = "<=" }
    /// A verdict a condition tests (named apart from the Factory's `Verdict` file, which carries reasons).
    public enum Verdict: String, Codable, Sendable, CaseIterable { case pass = "PASS", fail = "FAIL" }

    /// The output is one of the values / none of them.
    case outputIn(String, [String])
    case outputNot(String, [String])
    case compare(String, Op, Double)
    /// The output was written / was not (not in § 15; recipes use `present: false`).
    case present(String)
    case absent(String)
    case verdict(Verdict)
    /// Rounds are left in the budget / none are (not in § 15; recipes use `rounds_left: false`).
    case roundsLeft
    case noRoundsLeft
    /// Within the budget's minutes and dollars / over it (`budget_left: false`, not in § 15).
    case budgetLeft
    case noBudgetLeft
    case gateAnswer(String)
    case all([Condition])
    case any([Condition])

    /// The output this condition reads, if one.
    public var output: String? {
        switch self {
        case .outputIn(let o, _), .outputNot(let o, _), .compare(let o, _, _), .present(let o), .absent(let o): return o
        case .verdict: return "verdict"
        case .all(let cs), .any(let cs): return cs.lazy.compactMap(\.output).first
        default: return nil
        }
    }
}

/// How a wire is written in the file: a transition, a gate's `on_<answer>` or `next`, or the finish line's `on_fail`.
public enum WireSource: String, Codable, Sendable {
    case transition, gateAnswer = "on", gateNext = "next", finishOnFail = "on_fail"
    /// V2 F3 (LAB-2612): a gate's `timeout.then` when it names a block (the review queue's SLA wire); `remind` draws none.
    case gateTimeout = "timeout"
    /// LAB-2740: a data store read by a step (the store's `read_by`): data, not flow; no work moves along it.
    case reads = "read_by"
}

/// A connection from an output port to an input port (§ 6).
public struct GraphWire: Codable, Identifiable, Equatable, Sendable {
    public let id: WireID
    public var from: PortRef
    public var to: PortRef
    public var when: Condition?
    /// The sentence people read; never decides anything.
    public var says: String?
    /// Goes back to an earlier block (dashed red; counts rounds).
    public var isSendBack: Bool
    public var source: WireSource
    /// The transition's other keys; `when` holds the condition keys the canvas does not model (e.g. `step: done`).
    public var properties: [String: JSONValue]

    public init(id: WireID, from: PortRef, to: PortRef, when: Condition? = nil, says: String? = nil, isSendBack: Bool = false,
                source: WireSource = .transition, properties: [String: JSONValue] = [:]) {
        self.id = id; self.from = from; self.to = to; self.when = when; self.says = says; self.isSendBack = isSendBack
        self.source = source; self.properties = properties
    }
}

public enum FrameKind: String, Codable, Sendable { case budget, pattern, lane, zone }   // zone: V2 F1 part 2 (a region with a policy)

/// A budget (§ 7): minutes, dollars, rounds, parallel parts, and any other limit the file sets (`per_case_usd`).
public struct Budget: Codable, Equatable, Sendable {
    public var values: [String: JSONValue]
    public init(_ values: [String: JSONValue] = [:]) { self.values = values }
    public var minutes: Double? { values["minutes"]?.double }
    public var dollars: Double? { values["dollars"]?.double }
    public var perCaseDollars: Double? { values["per_case_usd"]?.double }
    public var rounds: Int? { values["rounds"]?.double.map { Int($0) } }
    public var parallel: Int? { (values["parallel"] ?? values["max_parallel"])?.double.map { Int($0) } }
}

/// A box around blocks (§ 7): the recipe's budget, its pattern or one of its groups, or a lane.
public struct GraphFrame: Codable, Identifiable, Equatable, Sendable {
    public let id: FrameID
    public var kind: FrameKind
    public var members: [BlockID]
    public var budget: Budget?
    public var pattern: PatternID?
    /// A group's other keys (its coordinating `role`).
    public var properties: [String: JSONValue]

    public init(id: FrameID, kind: FrameKind, members: [BlockID], budget: Budget? = nil, pattern: PatternID? = nil,
                properties: [String: JSONValue] = [:]) {
        self.id = id; self.kind = kind; self.members = members; self.budget = budget; self.pattern = pattern; self.properties = properties
    }
}

public struct Graph: Codable, Equatable, Sendable {
    public var blocks: [Block]
    public var wires: [GraphWire]
    public var frames: [GraphFrame]
    /// Dashed suggestions: kept in the layout sidecar, never written to the definition file.
    public var ghosts: [Block]
    public var roles: [GraphRole]
    /// The file's settings that are not on the canvas (recipe id, name, kind, lead, sources, record …).
    public var settings: [String: JSONValue]
    /// Paths of keys the canvas does not model (`use_case`, `roles.guard.can_only`): kept on save, shown in the YAML view.
    public var unmodelled: [String]

    public init(blocks: [Block] = [], wires: [GraphWire] = [], frames: [GraphFrame] = [], ghosts: [Block] = [], roles: [GraphRole] = [],
                settings: [String: JSONValue] = [:], unmodelled: [String] = []) {
        self.blocks = blocks; self.wires = wires; self.frames = frames; self.ghosts = ghosts; self.roles = roles
        self.settings = settings; self.unmodelled = unmodelled
    }

    public func block(_ id: BlockID) -> Block? { blocks.first { $0.id == id } }
    public func wire(_ id: WireID) -> GraphWire? { wires.first { $0.id == id } }
    public func frame(_ id: FrameID) -> GraphFrame? { frames.first { $0.id == id } }
    public func role(_ id: String) -> GraphRole? { roles.first { $0.id == id } }

    /// Can `from` (an output) feed `to` (an input)? Same type or a declared widening (§ 5.3).
    public func canWire(_ from: PortRef, _ to: PortRef) -> Bool {
        guard let o = block(from.block)?.ports.output(from.port), let i = block(to.block)?.ports.input(to.port) else { return false }
        return o.type.feeds(i.type)
    }
}

// MARK: - Layout sidecar (§ 13.1)

public struct GraphPoint: Codable, Equatable, Sendable {
    public var x: Double, y: Double
    public init(x: Double, y: Double) { self.x = x; self.y = y }
}

public struct GraphRect: Codable, Equatable, Sendable {
    public var x: Double, y: Double, width: Double, height: Double
    public init(x: Double, y: Double, width: Double, height: Double) { self.x = x; self.y = y; self.width = width; self.height = height }
}

/// Where things sit on the canvas: block positions, frame rectangles, zoom, collapsed frames, and the ghosts. Deleting
/// it loses nothing but positions (Tidy rebuilds them).
public struct GraphLayout: Codable, Equatable, Sendable {
    public var positions: [BlockID: GraphPoint]
    public var frames: [FrameID: GraphRect]
    public var zoom: Double
    public var collapsed: Set<FrameID>
    public var ghosts: [Block]

    public init(positions: [BlockID: GraphPoint] = [:], frames: [FrameID: GraphRect] = [:], zoom: Double = 1,
                collapsed: Set<FrameID> = [], ghosts: [Block] = []) {
        self.positions = positions; self.frames = frames; self.zoom = zoom; self.collapsed = collapsed; self.ghosts = ghosts
    }

    enum CodingKeys: String, CodingKey { case version, positions, frames, zoom, collapsed, ghosts }
    public static let formatVersion = 1

    /// Missing keys read as empty, so an older or hand-written sidecar still opens.
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        positions = try c.decodeIfPresent([BlockID: GraphPoint].self, forKey: .positions) ?? [:]
        frames = try c.decodeIfPresent([FrameID: GraphRect].self, forKey: .frames) ?? [:]
        zoom = try c.decodeIfPresent(Double.self, forKey: .zoom) ?? 1
        collapsed = Set(try c.decodeIfPresent([FrameID].self, forKey: .collapsed) ?? [])
        ghosts = try c.decodeIfPresent([Block].self, forKey: .ghosts) ?? []
    }

    public func encode(to e: Encoder) throws {
        var c = e.container(keyedBy: CodingKeys.self)
        try c.encode(Self.formatVersion, forKey: .version)
        try c.encode(positions, forKey: .positions)
        try c.encode(frames, forKey: .frames)
        try c.encode(zoom, forKey: .zoom)
        try c.encode(collapsed.sorted(), forKey: .collapsed)
        if !ghosts.isEmpty { try c.encode(ghosts, forKey: .ghosts) }
    }

    /// Blocks with no position yet: the only ones Tidy places (§ 13.3 rule 1).
    public func unplaced(in g: Graph) -> [BlockID] { (g.blocks + g.ghosts).map(\.id).filter { positions[$0] == nil } }

    /// Without positions and rectangles of blocks and frames the graph no longer has.
    public func pruned(to g: Graph) -> GraphLayout {
        var l = self
        let ids = Set((g.blocks + g.ghosts).map(\.id)), fids = Set(g.frames.map(\.id))
        l.positions = positions.filter { ids.contains($0.key) }
        l.frames = frames.filter { fids.contains($0.key) }
        l.collapsed = collapsed.intersection(fids)
        return l
    }
}

public enum LayoutSidecar {
    /// `recipes/<name>.yaml` → `recipes/<name>.layout.json`.
    public static func url(for definition: URL) -> URL {
        let base = ["yaml", "yml", "json"].contains(definition.pathExtension) ? definition.deletingPathExtension() : definition
        return base.deletingLastPathComponent().appendingPathComponent(base.lastPathComponent + ".layout.json")
    }

    /// The sidecar, or an empty layout when there is none.
    public static func read(_ url: URL) throws -> GraphLayout {
        guard FileManager.default.fileExists(atPath: url.path) else { return GraphLayout() }
        return try JSONDecoder().decode(GraphLayout.self, from: Data(contentsOf: url))
    }

    /// Sorted keys and a final newline, so the same layout writes the same bytes.
    public static func data(_ l: GraphLayout) throws -> Data {
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try e.encode(l) + Data("\n".utf8)
    }

    public static func write(_ l: GraphLayout, to url: URL) throws {
        try data(l).write(to: url, options: .atomic)
    }
}

// MARK: - Codecs (§ 15)

/// Reads a definition file into a graph and writes it back. `preserving` is the file as it was: every key, comment
/// and line the graph did not change is kept as written.
public protocol GraphCodec {
    func graph(from file: Data) throws -> Graph
    func file(from graph: Graph, preserving original: Data?) throws -> Data
}

public enum GraphCodecError: Error, LocalizedError, Equatable {
    case unreadable(String)
    case notARecipe(String)
    case cannotWrite(String)
    public var errorDescription: String? {
        switch self {
        case .unreadable(let s), .notARecipe(let s), .cannotWrite(let s): return s
        }
    }
}

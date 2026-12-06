import Foundation

// LAB-2520 · LAB-2603 · V2 F2 · Canvas checks (design reference V2 § 8, § 15). A check is a pure, Sendable graph walk:
// it reads a `Graph` and a `CheckContext` (the registry, the team, the record, the target, the project's intake,
// controls, package, environments and training files) and returns `CanvasProblem`s, each pointing at blocks, wires, ports or
// files, with the `Fix`es the canvas offers. The same list (`CanvasChecks.standard`) runs in the canvas (off the main
// actor), in the loader (`SystemProjectChecks`), in the file rules (`RecipeV2.problems`, as check R0) and in the CLI
// (`oneroof-check`), so a design that passes on the canvas passes in CI.
//
// Two scopes: a recipe check reads one recipe's graph (C1–C2, C4–C14, R0); a project check reads the project's other
// files (C3 intake, C14 package, C15 environments, C16 controls, C17 training). C14 has both halves.

/// Where a problem shows (§ 8 "Shows on"): a block, a wire, one port of a block, a frame, or a project file.
public enum GraphRef: Hashable, Sendable, Codable, CustomStringConvertible {
    case block(BlockID)
    case wire(WireID)
    case port(BlockID, String)
    case frame(FrameID)
    /// A project file and, optionally, the key inside it (`intake/controls.yaml`, `intent_threshold`).
    case file(String, key: String?)

    /// The block a ref marks (a port's block too), for badges.
    public var block: BlockID? {
        switch self { case .block(let b), .port(let b, _): return b; default: return nil }
    }
    public var wire: WireID? { if case .wire(let w) = self { return w }; return nil }

    public var description: String {
        switch self {
        case .block(let b): return "block:\(b)"
        case .wire(let w): return "wire:\(w)"
        case .port(let b, let p): return "port:\(b).\(p)"
        case .frame(let f): return "frame:\(f)"
        case .file(let f, let k): return "file:\(f)" + (k.map { "#\($0)" } ?? "")
        }
    }

    public init(from decoder: Decoder) throws {
        let s = try decoder.singleValueContainer().decode(String.self)
        guard let colon = s.firstIndex(of: ":") else { throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: s)) }
        let kind = s[..<colon], rest = String(s[s.index(after: colon)...])
        switch kind {
        case "block": self = .block(rest)
        case "wire": self = .wire(rest)
        case "frame": self = .frame(rest)
        case "port":
            let dot = rest.firstIndex(of: ".") ?? rest.endIndex
            self = .port(String(rest[..<dot]), dot == rest.endIndex ? "" : String(rest[rest.index(after: dot)...]))
        case "file":
            if let h = rest.firstIndex(of: "#") { self = .file(String(rest[..<h]), key: String(rest[rest.index(after: h)...])) }
            else { self = .file(rest, key: nil) }
        default: throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: s))
        }
    }
    public func encode(to encoder: Encoder) throws { var c = encoder.singleValueContainer(); try c.encode(description) }
}

/// One edit to a project file (a project check's fix): set the value at a key path. A path segment `[id=x]` picks the
/// list item whose `id` is x. Applied by `ProjectFixes.apply`, keeping the file's other keys, order and comments.
public struct FileEdit: Equatable, Sendable, Codable {
    public var file: String
    public var path: [String]
    public var value: JSONValue
    public init(file: String, path: [String], value: JSONValue) { self.file = file; self.path = path; self.value = value }
}

/// A fix the canvas offers for a problem (§ 8 "Fix offered"). `safe` fixes change nothing a case does except to make
/// the design stricter or to say what it already does ("mark recorded only", "pin current", "clamp the budget"); they
/// are what "Fix all safe" applies. Every graph fix is one undoable step through `GraphEditor`.
public struct Fix: Identifiable, Sendable, Equatable {
    public enum Action: Sendable {
        /// Edits the graph (one undo step). New blocks are placed by Tidy.
        case graph(@Sendable (inout Graph) -> Void)
        /// Edits a project file.
        case file(FileEdit)
        /// Advice only: the person must choose (e.g. which agent from the record).
        case advice
    }
    public let id: String
    public let title: String
    public let safe: Bool
    public let action: Action

    public init(id: String, title: String, safe: Bool, action: Action) { self.id = id; self.title = title; self.safe = safe; self.action = action }

    public static func == (a: Fix, b: Fix) -> Bool { a.id == b.id && a.title == b.title && a.safe == b.safe }

    public var isGraphFix: Bool { if case .graph = action { return true }; return false }
}

/// What a check found (§ 15 `CanvasProblem`, plus a severity: § 8 draws errors red and C7 / C12-outside-Ship amber).
public struct CanvasProblem: Identifiable, Equatable, Sendable {
    public enum Severity: String, Codable, Sendable, Comparable {
        case error, warning
        public static func < (a: Severity, b: Severity) -> Bool { a == .error && b == .warning }
    }
    /// Stable: the check and what it points at (`C5:wire:interpreter>write`).
    public let id: String
    public let check: String
    public let severity: Severity
    public let at: [GraphRef]
    public let message: String
    public let fixes: [Fix]

    public init(check: String, severity: Severity = .error, at: [GraphRef], message: String, fixes: [Fix] = [], key: String? = nil) {
        self.check = check; self.severity = severity; self.at = at; self.message = message; self.fixes = fixes
        self.id = check + ":" + (key ?? at.map(\.description).joined(separator: ","))
    }

    /// A problem with an explicit id, on blocks and wires (the canvas part 2 stub's shape; tests and harnesses).
    public init(id: String, check: String, message: String, blocks: [BlockID] = [], wires: [WireID] = [], severity: Severity = .error) {
        self.id = id; self.check = check; self.severity = severity; self.message = message; self.fixes = []
        self.at = blocks.map(GraphRef.block) + wires.map(GraphRef.wire)
    }

    public var blocks: [BlockID] { at.compactMap(\.block) }
    public var wires: [WireID] { at.compactMap(\.wire) }
}

/// What a check reads besides the graph (§ 15: the registry, the team, the record, the target), plus the project files
/// the project checks read. Every part is optional: a check whose data is absent finds nothing.
public struct CheckContext: Sendable {
    /// Which workbench asks (C12 is a warning while designing, an error in Ship; ghosts count only for Rehearse).
    public enum Place: String, Sendable, Codable { case design, agents, factory, rehearse, ship }
    public var place: Place
    public var registry: CheckModelRegistry
    /// The agent files by id (the record: model, type, permissions, exam).
    public var agents: [String: AgentFileRecord]
    /// The golden sets (`evals/sets/<id>.yaml`) and, when a set lists them, the agents it examines.
    public var exams: [String: Set<String>]
    public var team: TeamRegistry?
    public var intake: IntakeModel?
    public var controls: ControlsModel?
    /// `package/manifest.yaml`.
    public var package: JSONValue?
    public var environments: EnvironmentsModel?
    public var training: TrainingModel?
    /// Mock / real / plug-in per block on the current target.
    public var target: [BlockID: RunTag]
    /// Scenarios H3 (LAB-2554): every exchanged file, read once, for the cross-place checks X1–X10. nil on the canvas
    /// (a recipe check never needs it); `CheckContext.loadWithCrossPlace(project:)` fills it.
    public var crossPlace: CrossPlaceFacts? = nil
    /// LAB-2798: the project's own port types (`types.yaml`); every check runs inside this scope, so R0 and the wire
    /// rules read this project's declarations and widenings, not another open project's.
    public var portTypes: PortTypeScope = .builtIn

    public init(place: Place = .factory, registry: CheckModelRegistry = CheckModelRegistry(), agents: [String: AgentFileRecord] = [:],
                exams: [String: Set<String>] = [:], team: TeamRegistry? = nil, intake: IntakeModel? = nil, controls: ControlsModel? = nil,
                package: JSONValue? = nil, environments: EnvironmentsModel? = nil, training: TrainingModel? = nil, target: [BlockID: RunTag] = [:]) {
        self.place = place; self.registry = registry; self.agents = agents; self.exams = exams; self.team = team; self.intake = intake
        self.controls = controls; self.package = package; self.environments = environments; self.training = training; self.target = target
    }

    /// Ghost blocks are allowed while designing; they count as problems only for Rehearse and Save as live (§ 8).
    public var ghostsCount: Bool { place == .rehearse || place == .ship }
}

/// A canvas check (§ 15). Pure: same graph and context, same problems.
public protocol CanvasCheck: Sendable {
    var id: String { get }
    /// The sentence (§ 8), which is also the test name: `test_C5_lmValueReachesWriteWithoutVerifier_fails`.
    var title: String { get }
    /// Problems in one recipe's graph.
    func run(_ g: Graph, _ ctx: CheckContext) -> [CanvasProblem]
    /// Problems in the project's other files.
    func runProject(_ ctx: CheckContext) -> [CanvasProblem]
}

public extension CanvasCheck {
    func run(_ g: Graph, _ ctx: CheckContext) -> [CanvasProblem] { [] }
    func runProject(_ ctx: CheckContext) -> [CanvasProblem] { [] }
}

/// The one list the canvas, the loader, the file rules and the CLI run.
public enum CanvasChecks {
    public static let standard: [any CanvasCheck] = [
        RecipeFileRules(),
        C1CheckerIsNotTheMaker(), C2RestrictedDataNeverReachesAHostedModel(), C3RestrictedIntentNeverWiredToARecipe(),
        C4CheckerWritesAVerdict(), C5LMValueReachesAWriteOnlyThroughAVerifier(), C6EveryLoopHasALimit(),
        C7EveryOutputIsRead(), C8EveryGateNamesAPersonOrRole(), C9EveryDeclaredValueHasAPath(), C10EveryBlockIsReachable(),
        C11EveryModelIsPinned(), C12AnAgentHasAnExam(),
        C13NestedBudgetsFit(), C14SecretsNeverInPinnedParts(), C15ARollbackPathAlwaysExists(), C16CustomerFloorsOnlyTighten(),
        C17TrainingComputeInsideTheDataBoundary(),
    ]

    /// The ids in order (R0, C1 … C17).
    public static var ids: [String] { standard.map(\.id) }

    /// Every recipe check on one graph, sorted: errors first, then by check order, then by id. Pure and Sendable: the
    /// canvas calls it off the main actor.
    public static func run(_ g: Graph, _ ctx: CheckContext, checks: [any CanvasCheck] = standard) -> [CanvasProblem] {
        ctx.portTypes.run { sorted(checks.flatMap { $0.run(g, ctx) }, checks: checks) }
    }

    /// Every project check.
    public static func runProject(_ ctx: CheckContext, checks: [any CanvasCheck] = standard) -> [CanvasProblem] {
        ctx.portTypes.run { sorted(checks.flatMap { $0.runProject(ctx) }, checks: checks) }
    }

    static func sorted(_ ps: [CanvasProblem], checks: [any CanvasCheck]) -> [CanvasProblem] {
        let order = Dictionary(checks.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        var seen = Set<String>()
        return ps.filter { seen.insert($0.id).inserted }.sorted {
            if $0.severity != $1.severity { return $0.severity < $1.severity }
            let a = order[$0.check] ?? .max, b = order[$1.check] ?? .max
            return a != b ? a < b : $0.id < $1.id
        }
    }

    /// The run bar's line (§ 4.1): "● Ready · 0 problems", "● 2 problems · 1 warning".
    public static func summary(_ ps: [CanvasProblem]) -> String {
        let e = ps.filter { $0.severity == .error }.count, w = ps.count - e
        if ps.isEmpty { return "● Ready · 0 problems" }
        var parts: [String] = []
        if e > 0 { parts.append("\(e) problem\(e == 1 ? "" : "s")") }
        if w > 0 { parts.append("\(w) warning\(w == 1 ? "" : "s")") }
        return "● " + parts.joined(separator: " · ")
    }
}

/// What the workbench reads to draw the run bar, the badges and the Problems rotor (lane C's rotor reads this
/// protocol). `WorkbenchModel` conforms; a headless harness can too.
public protocol CanvasProblemsSource: AnyObject {
    /// The current problems, sorted (errors first).
    var problems: [CanvasProblem] { get }
}

public extension CanvasProblemsSource {
    /// Problems that point at a block (or one of its ports).
    func problems(atBlock id: BlockID) -> [CanvasProblem] { problems.filter { $0.blocks.contains(id) } }
    /// Problems that point at a wire.
    func problems(atWire id: WireID) -> [CanvasProblem] { problems.filter { $0.wires.contains(id) } }
    /// The worst severity on a block, for its badge.
    func severity(ofBlock id: BlockID) -> CanvasProblem.Severity? { problems(atBlock: id).map(\.severity).min() }
    func severity(ofWire id: WireID) -> CanvasProblem.Severity? { problems(atWire: id).map(\.severity).min() }
}

/// A fixed list of problems as a check, kept only while what each points at still exists (tests, previews, a harness
/// replaying a run). Set it as a workbench's `checks` to show exactly these problems.
public struct FixedProblems: CanvasCheck {
    public let id = "fixed"
    public let title = "Fixed problems"
    public var list: [CanvasProblem]
    public init(_ list: [CanvasProblem]) { self.list = list }
    public func run(_ g: Graph, _ ctx: CheckContext) -> [CanvasProblem] {
        list.filter { p in p.blocks.allSatisfy { g.block($0) != nil } && p.wires.allSatisfy { g.wire($0) != nil } }
    }
}

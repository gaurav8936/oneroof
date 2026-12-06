import Foundation

// LAB-2655 · V2 F9 batch 4 (gap analysis E16) · The agent-type and port-type editor's model: a project declares its own
// port types (what a port carries) and agent types (a block's kind, its typed ports and a rule). A rule is built from a
// small set of check templates, each the project-scoped form of a standard check (F2):
//
//   followed-by       a block of this type must reach one of <targets> downstream (the Reader's rule; C5's spirit)
//   preceded-by       … must be reached from one of <targets> upstream
//   independent-of    … is never the same agent and model as a <target> block it is wired to (C1)
//   every-output-read every output of the block is wired (C7, for this type)
//   ends-with-person  every path from the block reaches a gate or a person before the finish line (the Router's rule)
//   model-pinned      the block's role names its model (C11, for this type)
//   at-most           at most <count> blocks of this type in one recipe
//
// Targets name agent types (built-in or the project's) or block kinds (`person`, `gate`, `code`, `small`, `lm` …).
// The file is `types.yaml` at the project root:
//
//   port_types:  [{id, carries, widens_to}]
//   agent_types: [{id, name, kind, line, takes: [{name, type, values}], gives: [...], rules: [{template, targets, count, severity}]}]
//
// The type appears in the Designer's palette (section "Your types"); a block made from it carries the type on its role
// (`roles.<id>.type`), which is how its rule finds it, along with an agent file's `type`. Each type with rules runs as
// one canvas check, id `T:<type>`, beside R0–C17 (the canvas, the loader and `oneroof-check`); a project without
// `types.yaml` runs exactly the standard list.

public struct ProjectPortType: Equatable, Sendable, Identifiable {
    public var id: String
    public var carries: String
    /// Declared widenings (LAB-2798): an output of this type may also feed an input of each listed type, in this
    /// project only (`widens_to` in `types.yaml`; the built-in `verified → citations` is the model).
    public var widensTo: [String]
    public init(id: String, carries: String, widensTo: [String] = []) { self.id = id; self.carries = carries; self.widensTo = widensTo }
}

/// The port types one project declares, as R0 and the canvas read them (LAB-2798). There is no process-wide list: a
/// check, a loader pass or a workbench edit runs inside its project's scope (`run`), so two projects open at once that
/// declare the same name with different meanings each resolve their own. Outside any scope only the built-ins count.
public struct PortTypeScope: Equatable, Sendable {
    public var types: [String: ProjectPortType]
    public init(_ ts: [ProjectPortType] = []) {
        var d: [String: ProjectPortType] = [:]
        for t in ts where d[t.id] == nil { d[t.id] = t }
        types = d
    }
    public static let builtIn = PortTypeScope()

    /// The scope the current call runs in (a task-local value: set by `run`, empty elsewhere).
    @TaskLocal public static var current = PortTypeScope()

    public var isEmpty: Bool { types.isEmpty }
    public func declares(_ t: PortType) -> Bool { types[t.rawValue] != nil }
    public func type(_ t: PortType) -> ProjectPortType? { types[t.rawValue] }
    public func widens(_ o: PortType, to i: PortType) -> Bool { types[o.rawValue]?.widensTo.contains(i.rawValue) ?? false }
    /// Is `t` a port type here (built-in or this project's)?
    public func isRegistered(_ t: PortType) -> Bool { run { t.isRegistered } }
    /// May an output of `o` feed an input of `i` here?
    public func feeds(_ o: PortType, _ i: PortType) -> Bool { run { o.feeds(i) } }

    /// Runs `body` with this scope as `current`.
    public func run<T>(_ body: () throws -> T) rethrows -> T { try Self.$current.withValue(self, operation: body) }
}

public enum RuleTemplate: String, CaseIterable, Sendable, Identifiable {
    case followedBy = "followed-by", precededBy = "preceded-by", independentOf = "independent-of", everyOutputRead = "every-output-read"
    case endsWithPerson = "ends-with-person", modelPinned = "model-pinned", atMost = "at-most"
    public var id: String { rawValue }
    /// Does the template read targets / a count?
    public var takesTargets: Bool { [.followedBy, .precededBy, .independentOf].contains(self) }
    public var takesCount: Bool { self == .atMost }
    /// The standard check it is the project-scoped form of.
    public var basedOn: String {
        switch self {
        case .followedBy: return "C5"
        case .precededBy: return "C10"
        case .independentOf: return "C1"
        case .everyOutputRead: return "C7"
        case .endsWithPerson: return "C8"
        case .modelPinned: return "C11"
        case .atMost: return "C13"
        }
    }
    public var title: String {
        switch self {
        case .followedBy: return "must be followed by"
        case .precededBy: return "must come after"
        case .independentOf: return "never the same agent and model as"
        case .everyOutputRead: return "every output is read"
        case .endsWithPerson: return "every path ends with a person"
        case .modelPinned: return "its model is pinned"
        case .atMost: return "at most N in a recipe"
        }
    }
}

public struct TypeRule: Equatable, Sendable {
    public var template: RuleTemplate
    public var targets: [String]
    public var count: Int?
    public var severity: CanvasProblem.Severity
    public init(_ template: RuleTemplate, targets: [String] = [], count: Int? = nil, severity: CanvasProblem.Severity = .error) {
        self.template = template; self.targets = targets; self.count = count; self.severity = severity
    }

    /// "must be followed by verifier or person".
    public var sentence: String {
        switch template {
        case .followedBy, .precededBy, .independentOf: return template.title + " " + (targets.isEmpty ? "(nothing chosen)" : targets.joined(separator: " or "))
        case .atMost: return "at most \(count ?? 1) in a recipe"
        default: return template.title
        }
    }
}

public struct ProjectAgentType: Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var kind: BlockKind
    public var line: String
    public var takes: [NamedPortDecl]
    public var gives: [NamedPortDecl]
    public var rules: [TypeRule]
    public init(id: String, name: String, kind: BlockKind, line: String = "", takes: [NamedPortDecl], gives: [NamedPortDecl], rules: [TypeRule] = []) {
        self.id = id; self.name = name; self.kind = kind; self.line = line; self.takes = takes; self.gives = gives; self.rules = rules
    }

    /// The rule as the gallery card reads it ("must be followed by verifier; every output is read").
    public var ruleLine: String { rules.isEmpty ? "no rule yet" : rules.map(\.sentence).joined(separator: "; ") }

    /// The palette item a block of this type is made from.
    public var template: BlockTemplate {
        var decls: [String: PortDecl] = [:]
        for p in takes + gives { decls[p.name] = p.decl }
        let sub = line.isEmpty ? "\(takes.map(\.decl.type.rawValue).joined(separator: ", ")) → \(gives.map(\.decl.type.rawValue).joined(separator: ", "))" : line
        return BlockTemplate(id: id, kind: kind, label: name, sub: sub, part: .role, inputs: takes.map(\.name), outputs: gives.map(\.name),
                             decls: decls, agentType: id)
    }

    /// The built-in shape of the same id (an `AgentType` the gallery lists).
    public var asAgentType: AgentType { AgentType(id: id, name: name, takes: takes.map(\.decl.type), gives: gives.map(\.decl.type), rule: ruleLine) }
}

public struct ProjectTypes: Equatable, Sendable {
    public static let file = "types.yaml"
    public var portTypes: [ProjectPortType]
    public var agentTypes: [ProjectAgentType]
    public init(portTypes: [ProjectPortType] = [], agentTypes: [ProjectAgentType] = []) { self.portTypes = portTypes; self.agentTypes = agentTypes }

    public struct Refusal: Error, LocalizedError, Equatable { public var message: String; public var errorDescription: String? { message } }

    public var isEmpty: Bool { portTypes.isEmpty && agentTypes.isEmpty }
    public func agentType(_ id: String) -> ProjectAgentType? { agentTypes.first { $0.id == id } }

    // MARK: Reading and writing

    public init(json v: JSONValue) {
        portTypes = (v["port_types"]?.array ?? []).compactMap { p in
            p["id"]?.string.map { ProjectPortType(id: $0, carries: p["carries"]?.string ?? "", widensTo: p["widens_to"]?.strings ?? []) }
        }
        func ports(_ a: JSONValue?) -> [NamedPortDecl] {
            (a?.array ?? []).compactMap { p in p["name"]?.string.map { NamedPortDecl($0, PortType(p["type"]?.string ?? "untyped"), values: p["values"]?.arrayValue?.compactMap(\.string)) } }
        }
        agentTypes = (v["agent_types"]?.array ?? []).compactMap { a in
            guard let id = a["id"]?.string else { return nil }
            let rj = a["rules"]?.arrayValue ?? (a["rule"].map { [$0] } ?? [])
            let rules: [TypeRule] = rj.compactMap { r in
                guard let t = r["template"]?.string.flatMap(RuleTemplate.init(rawValue:)) else { return nil }
                return TypeRule(t, targets: r["targets"]?.strings ?? [], count: r["count"]?.double.map { Int($0) },
                                severity: r["severity"]?.string == "warning" ? .warning : .error)
            }
            return ProjectAgentType(id: id, name: a["name"]?.string ?? id, kind: a["kind"]?.string.flatMap(BlockKind.init(rawValue:)) ?? .lm,
                                    line: a["line"]?.string ?? "", takes: ports(a["takes"]), gives: ports(a["gives"]), rules: rules)
        }
    }

    public var json: JSONValue {
        func ports(_ ps: [NamedPortDecl]) -> JSONValue {
            .array(ps.map { p in RecipeTypes.obj([("name", .string(p.name)), ("type", .string(p.decl.type.rawValue)), ("values", p.decl.values.map(RecipeTypes.arr))]) })
        }
        return .object([
            "port_types": .array(portTypes.map { p in
                RecipeTypes.obj([("id", .string(p.id)), ("carries", .string(p.carries)), ("widens_to", p.widensTo.isEmpty ? nil : RecipeTypes.arr(p.widensTo))])
            }),
            "agent_types": .array(agentTypes.map { a in
                RecipeTypes.obj([("id", .string(a.id)), ("name", .string(a.name)), ("kind", .string(a.kind.rawValue)), ("line", a.line.isEmpty ? nil : .string(a.line)),
                                 ("takes", ports(a.takes)), ("gives", ports(a.gives)),
                                 ("rules", .array(a.rules.map { r in
                                     RecipeTypes.obj([("template", .string(r.template.rawValue)), ("targets", r.targets.isEmpty ? nil : RecipeTypes.arr(r.targets)),
                                                      ("count", r.count.map { .number(Double($0)) }), ("severity", r.severity == .warning ? "warning" : nil)])
                                 }))])
            }),
        ])
    }

    /// The project's types (empty when it has no `types.yaml`). Pure: nothing is registered anywhere (LAB-2798); the
    /// port types count where `scope` is run.
    public static func load(project: String) -> ProjectTypes {
        guard let v = SystemProjectChecks.read(project, file) else { return ProjectTypes() }
        return ProjectTypes(json: v)
    }

    /// The scope R0 and the canvas read this project's port types in.
    public var scope: PortTypeScope { PortTypeScope(portTypes) }
    public static func scope(project: String) -> PortTypeScope { load(project: project).scope }

    /// Writes `types.yaml` (refused on a read-only project or when the types do not validate).
    public func save(project: String) throws {
        if SystemProjectChecks.read(project, "system.yaml")?["read_only"]?.bool == true {
            throw Refusal(message: "the project is read-only: copy it to a project of your own to declare types")
        }
        let problems = validate()
        if let first = problems.first { throw Refusal(message: first) }
        try BuildPlaceFiles.write(json, project: project, rel: Self.file)
        if FileManager.default.fileExists(atPath: (project as NSString).appendingPathComponent("data/MANIFEST.yaml")) {
            _ = try? ProjectManifest.refresh(project: project, paths: [Self.file],
                                             added: [Self.file: .init(path: Self.file, dataClass: "synthetic", source: "the project's agent and port types", licence: "same as the project")])
        }
    }

    // MARK: Where a port type is used (LAB-2799)

    /// Every place `id` is used: this file's agent types and widenings, and (with a project) the ports its recipes and
    /// agent files declare. A port type in use cannot be deleted or renamed.
    public func uses(ofPortType id: String, project: String? = nil) -> [String] {
        var out: [String] = []
        for a in agentTypes { for p in a.takes + a.gives where p.decl.type.rawValue == id { out.append("agent type \(a.id) (port \(p.name))") } }
        for p in portTypes where p.id != id && p.widensTo.contains(id) { out.append("port type \(p.id) widens to it") }
        guard let project else { return out }
        let fm = FileManager.default
        for dir in ["recipes", "agents"] {
            let files = ((try? fm.contentsOfDirectory(atPath: (project as NSString).appendingPathComponent(dir))) ?? [])
                .filter { $0.hasSuffix(".yaml") || $0.hasSuffix(".json") }.sorted()
            for f in files {
                guard let v = SystemProjectChecks.read(project, "\(dir)/\(f)") else { continue }
                var names: [String] = []
                Self.declaredPorts(v, type: id, into: &names)
                for n in names { out.append("\(dir)/\(f) (port \(n))") }
            }
        }
        return out
    }

    /// Port declarations (`{name, type}`) of `type` anywhere in a file.
    static func declaredPorts(_ v: JSONValue, type: String, into out: inout [String]) {
        switch v {
        case .object(let o):
            if o["type"]?.string == type, let n = o["name"]?.string { out.append(n) }
            for (_, c) in o.sorted(by: { $0.key < $1.key }) { declaredPorts(c, type: type, into: &out) }
        case .array(let a): for c in a { declaredPorts(c, type: type, into: &out) }
        default: break
        }
    }

    // MARK: Validation

    static let kindNames: Set<String> = Set(BlockKind.allCases.map(\.rawValue))

    func knownPort(_ t: PortType) -> Bool { PortType.registry[t] != nil || portTypes.contains { $0.id == t.rawValue } }

    /// Why the types cannot be saved (empty when they can).
    public func validate() -> [String] {
        var out: [String] = []
        var seen = Set<String>()
        for p in portTypes {
            if p.id.isEmpty || !p.id.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }) { out.append("port type \"\(p.id)\": an id is letters, digits, - and _") }
            if PortType.registry[PortType(p.id)] != nil { out.append("port type \(p.id) is a built-in type") }
            if !seen.insert("port:" + p.id).inserted { out.append("port type \(p.id) is declared twice") }
            if p.carries.trimmingCharacters(in: .whitespaces).isEmpty { out.append("port type \(p.id): say what it carries") }
            for w in p.widensTo where w == p.id || !knownPort(PortType(w)) { out.append("port type \(p.id) widens to \(w), which is not another port type") }
        }
        for a in agentTypes {
            if a.id.isEmpty || !a.id.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) { out.append("agent type \"\(a.id)\": an id is letters, digits, - and _") }
            if AgentType.named(a.id) != nil { out.append("agent type \(a.id) is a built-in type: pick another id") }
            if !seen.insert("agent:" + a.id).inserted { out.append("agent type \(a.id) is declared twice") }
            if a.takes.isEmpty || a.gives.isEmpty { out.append("agent type \(a.id) says what it takes and gives") }
            if ![.code, .small, .lm, .agent, .person].contains(a.kind) { out.append("agent type \(a.id): code, a small model, a language model, an agent or a person plays it") }
            let names = (a.takes + a.gives).map(\.name)
            if Set(names).count != names.count { out.append("agent type \(a.id) names a port twice") }
            for p in a.takes + a.gives where !knownPort(p.decl.type) { out.append("agent type \(a.id): port \(p.name) carries \(p.decl.type), which is not a port type") }
            for r in a.rules {
                if r.template.takesTargets && r.targets.isEmpty { out.append("agent type \(a.id): the rule \"\(r.template.title)\" names no target") }
                for t in r.targets where !Self.kindNames.contains(t) && AgentType.named(t) == nil && agentType(t) == nil {
                    out.append("agent type \(a.id): the rule names \(t), which is not an agent type or a block kind")
                }
                if r.template.takesCount && (r.count ?? 0) < 1 { out.append("agent type \(a.id): at most needs a count of 1 or more") }
            }
        }
        return out
    }

    // MARK: Palette and checks

    /// The Designer's palette section for the project's types.
    public var paletteSection: (section: String, items: [BlockTemplate])? {
        agentTypes.isEmpty ? nil : ("Your types", agentTypes.map(\.template))
    }

    /// One canvas check per type with rules (`T:<type>`).
    public var checks: [any CanvasCheck] {
        agentTypes.filter { !$0.rules.isEmpty }.map { TypeRuleCheck(type: $0, types: self) }
    }

    /// The standard list plus the project's type checks.
    public var allChecks: [any CanvasCheck] { CanvasChecks.standard + checks }
}

// MARK: - The rule as a canvas check

public struct TypeRuleCheck: CanvasCheck {
    public let type: ProjectAgentType
    public let types: ProjectTypes
    public var id: String { "T:\(type.id)" }
    public var title: String { "\(type.name): \(type.ruleLine)" }

    /// The type id a block plays: its role's `type`, else its agent file's `type`, else its engine part's type.
    public static func typeId(_ b: Block, _ g: Graph, _ ctx: CheckContext) -> String? {
        guard b.typeRef?.part == .role, let r = g.role(b.typeRef?.name ?? b.id) else { return nil }
        if let t = r.properties["type"]?.string { return t }
        if let a = r.agent, let t = ctx.agents[a]?.type { return t }
        return EngineParts.named(r.agent)?.type
    }

    func matches(_ b: Block, _ target: String, _ g: Graph, _ ctx: CheckContext) -> Bool {
        if ProjectTypes.kindNames.contains(target) { return b.kind.rawValue == target }
        return Self.typeId(b, g, ctx) == target
    }

    static func reach(from start: BlockID, in g: Graph, forward: Bool) -> [BlockID] {
        var seen: Set<BlockID> = [start], stack = [start], out: [BlockID] = []
        while let v = stack.popLast() {
            for w in g.wires where !w.isSendBack {
                let (a, b) = forward ? (w.from.block, w.to.block) : (w.to.block, w.from.block)
                if a == v, seen.insert(b).inserted { out.append(b); stack.append(b) }
            }
        }
        return out
    }

    public func run(_ g: Graph, _ ctx: CheckContext) -> [CanvasProblem] {
        let mine = g.blocks.filter { Self.typeId($0, g, ctx) == type.id }
        var out: [CanvasProblem] = []
        for rule in type.rules {
            let key = rule.template.rawValue
            switch rule.template {
            case .followedBy, .precededBy:
                for b in mine {
                    let near = Self.reach(from: b.id, in: g, forward: rule.template == .followedBy).compactMap(g.block)
                    if !near.contains(where: { n in rule.targets.contains { matches(n, $0, g, ctx) } }) {
                        out.append(CanvasProblem(check: id, severity: rule.severity, at: [.block(b.id)],
                                                 message: "\(b.label) is a \(type.name): it \(rule.sentence), and no such block is \(rule.template == .followedBy ? "after" : "before") it",
                                                 key: "\(key):\(b.id)"))
                    }
                }
            case .independentOf:
                for b in mine {
                    let rb = g.role(b.typeRef?.name ?? b.id)
                    for w in g.wires where w.from.block == b.id || w.to.block == b.id {
                        let other = w.from.block == b.id ? w.to.block : w.from.block
                        guard let o = g.block(other), rule.targets.contains(where: { matches(o, $0, g, ctx) }), let ro = g.role(o.typeRef?.name ?? o.id) else { continue }
                        if rb?.agent == ro.agent && rb?.model == ro.model && (rb?.agent != nil || rb?.model != nil) {
                            out.append(CanvasProblem(check: id, severity: rule.severity, at: [.block(b.id), .block(o.id)],
                                                     message: "\(b.label) and \(o.label) run the same agent and model: a \(type.name) is never the same as a \(rule.targets.joined(separator: " or "))",
                                                     key: "\(key):\(b.id):\(o.id)"))
                        }
                    }
                }
            case .everyOutputRead:
                for b in mine {
                    for p in b.ports.outputs where p.name != "result" && !g.wires.contains(where: { $0.from.block == b.id && $0.from.port == p.name }) {
                        out.append(CanvasProblem(check: id, severity: rule.severity, at: [.port(b.id, p.name)],
                                                 message: "\(b.label)'s \(p.name) is never read: every output of a \(type.name) is wired", key: "\(key):\(b.id).\(p.name)"))
                    }
                }
            case .endsWithPerson:
                for b in mine {
                    // A path that reaches the finish line, the end or a block with no way on, without a gate or a person.
                    var seen: Set<BlockID> = [b.id], stack = [b.id], bare = false
                    while let v = stack.popLast(), !bare {
                        let outs = g.wires.filter { $0.from.block == v && !$0.isSendBack }
                        if outs.isEmpty && v != b.id { bare = true; break }
                        if outs.isEmpty { bare = true; break }
                        for w in outs {
                            guard let n = g.block(w.to.block) else { continue }
                            if n.kind == .gate || n.kind == .person { continue }
                            if n.kind == .finish { bare = true; break }
                            if seen.insert(n.id).inserted { stack.append(n.id) }
                        }
                    }
                    if bare {
                        out.append(CanvasProblem(check: id, severity: rule.severity, at: [.block(b.id)],
                                                 message: "a path from \(b.label) reaches the end with no person: every case a \(type.name) handles ends with a person", key: "\(key):\(b.id)"))
                    }
                }
            case .modelPinned:
                for b in mine where b.kind != .code && b.kind != .person {
                    let m = g.role(b.typeRef?.name ?? b.id)?.model ?? ""
                    if m.isEmpty {
                        out.append(CanvasProblem(check: id, severity: rule.severity, at: [.block(b.id)], message: "\(b.label) is a \(type.name) with no model named: pin one", key: "\(key):\(b.id)"))
                    }
                }
            case .atMost:
                let n = rule.count ?? 1
                if mine.count > n {
                    out.append(CanvasProblem(check: id, severity: rule.severity, at: mine.map { .block($0.id) },
                                             message: "\(mine.count) blocks are \(type.name)s: a recipe holds at most \(n)", key: "\(key)"))
                }
            }
        }
        return out
    }
}

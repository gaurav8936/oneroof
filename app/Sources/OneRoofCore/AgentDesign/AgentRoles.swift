import Foundation

// LAB-2966 · Agent design 1 · Roles and contracts. A system designed in One Roof has an agent architecture you can see
// and run: an orchestrator (code: the DAG runner), a planner that splits the work, worker subagents that do one part
// each, and an adjudicator that decides quality calls and disagreements, with people at the gates. Each role has a
// typed input/output contract, a budget, its tools and a stop rule, derived from the system's recipe (stages, ports,
// transitions) and its agents (agents/*.yaml). Contracts are checked on every step the runner executes.
// Design: docs/architecture/agent-design/01_roles-and-contracts.md · decision docs/decisions/20261210_04_agent-design-architecture.md

/// What a role is for in the architecture.
public enum DesignRoleKind: String, Codable, CaseIterable, Sendable {
    /// Runs the plan: starts steps when their inputs are ready, enforces budgets, routes failures. Always code.
    case orchestrator
    /// Turns the request into a plan of parts (a scope list) the workers take one each.
    case planner
    /// Does one part and returns its declared outputs and a result.
    case worker
    /// Decides quality calls and disagreements, code checks first, then a rubric; hands the call to a person when unsure.
    case adjudicator
    /// A person at a gate (sign-off, open questions).
    case person

    public var title: String {
        switch self {
        case .orchestrator: return "Orchestrator"
        case .planner: return "Planner"
        case .worker: return "Worker"
        case .adjudicator: return "Adjudicator"
        case .person: return "Person"
        }
    }

    /// One line on who decides what.
    public var decides: String {
        switch self {
        case .orchestrator: return "what runs next, retries, and when a budget stops the run"
        case .planner: return "the parts and what each must say"
        case .worker: return "nothing beyond its own part"
        case .adjudicator: return "accept, revise once, or hand to a person, with the evidence"
        case .person: return "sign-off and anything the adjudicator hands up"
        }
    }
}

/// The types a port may carry (the recipe's port types), each with the JSON shape it must have.
public enum PortShape: String, Sendable {
    case label, fields, record, document, scope, result, request, any

    public init(type: String) { self = PortShape(rawValue: type) ?? .any }

    /// Does `v` have this port's shape? `nil` means the value is missing.
    public func accepts(_ v: JSONValue) -> Bool {
        switch self {
        case .label, .result: if case .string = v { return true }; return false
        case .document: if case .string = v { return true }; if case .object = v { return true }; return false
        case .fields: if case .object = v { return true }; if case .array = v { return true }; return false
        case .record: if case .null = v { return false }; if case .bool = v { return false }; return true
        case .scope: if case .array = v { return true }; return false
        case .request: if case .null = v { return false }; return true
        case .any: return true
        }
    }
}

public struct PortContract: Codable, Equatable, Sendable {
    public var name: String
    public var type: String
    /// For a result port: the values it may take.
    public var values: [String]?
    public var required: Bool
    public init(name: String, type: String, values: [String]? = nil, required: Bool = true) {
        self.name = name; self.type = type; self.values = values; self.required = required
    }
    public var shape: PortShape { PortShape(type: type) }
}

/// What a step may spend. Cost is in price-index units (see `TierPrices`), never dollars.
public struct RoleBudget: Codable, Equatable, Sendable {
    public var seconds: Double
    public var costUnits: Double
    public var retries: Int
    public init(seconds: Double, costUnits: Double, retries: Int) { self.seconds = seconds; self.costUnits = costUnits; self.retries = retries }
}

public struct ContractIssue: Equatable, Sendable, CustomStringConvertible {
    public var port: String
    public var problem: String
    public init(port: String, problem: String) { self.port = port; self.problem = problem }
    public var description: String { "\(port): \(problem)" }
}

/// One role's contract: who plays it, what it takes and returns, its budget, tools and stop rule.
public struct RoleContract: Codable, Equatable, Identifiable, Sendable {
    /// The stage id (a recipe block), or "orchestrator".
    public var id: String
    /// The recipe role name.
    public var role: String
    public var kind: DesignRoleKind
    /// code · model · person
    public var by: String
    public var agent: String
    public var model: String?
    public var taskType: String?
    public var does: String
    public var inputs: [PortContract]
    public var outputs: [PortContract]
    /// Tools the role may call (commands, files it reads as context).
    public var tools: [String]
    public var dataClasses: [String]
    public var budget: RoleBudget
    public var stopRule: String
    /// Where a failure or an escalate goes.
    public var escalatesTo: String
    /// A worker that runs once per item of this input (a planner's scope list): one subagent per part.
    public var fanOutOver: String?

    public init(id: String, role: String, kind: DesignRoleKind, by: String, agent: String, model: String? = nil, taskType: String? = nil,
                does: String = "", inputs: [PortContract] = [], outputs: [PortContract] = [], tools: [String] = [],
                dataClasses: [String] = [], budget: RoleBudget, stopRule: String, escalatesTo: String, fanOutOver: String? = nil) {
        self.id = id; self.role = role; self.kind = kind; self.by = by; self.agent = agent; self.model = model; self.taskType = taskType
        self.does = does; self.inputs = inputs; self.outputs = outputs; self.tools = tools; self.dataClasses = dataClasses
        self.budget = budget; self.stopRule = stopRule; self.escalatesTo = escalatesTo; self.fanOutOver = fanOutOver
    }

    /// The inputs a step is given: every required port present with its shape. A fan-out worker gets one item of its
    /// scope list under the same name.
    public func checkInputs(_ given: [String: JSONValue]) -> [ContractIssue] {
        var out: [ContractIssue] = []
        for p in inputs where p.required {
            guard let v = given[p.name], !v.isNull else { out.append(ContractIssue(port: p.name, problem: "missing")); continue }
            let shape: PortShape = (p.name == fanOutOver) ? .any : p.shape
            if !shape.accepts(v) { out.append(ContractIssue(port: p.name, problem: "expected \(p.type)")) }
        }
        return out
    }

    /// A step's answer `{result, outputs}`: the result is one of the declared values, and every declared output is there
    /// with its shape (a result of `escalate` or `ask` may leave the outputs empty).
    public func checkOutput(_ answer: JSONValue) -> [ContractIssue] {
        var out: [ContractIssue] = []
        let result = answer["result"]?.string ?? ""
        let resultPort = outputs.first { $0.type == "result" }
        let allowed = resultPort?.values ?? ["ok", "escalate"]
        if !allowed.contains(result) { out.append(ContractIssue(port: "result", problem: result.isEmpty ? "missing" : "\"\(result)\" is not one of \(allowed.joined(separator: ", "))")) }
        guard result == "ok" else { return out }
        let given = answer["outputs"]?.object ?? [:]
        for p in outputs where p.type != "result" && p.required {
            guard let v = given[p.name], !v.isNull else { out.append(ContractIssue(port: p.name, problem: "missing")); continue }
            if !p.shape.accepts(v) { out.append(ContractIssue(port: p.name, problem: "expected \(p.type)")) }
        }
        return out
    }
}

/// A gate in the architecture: a person who answers.
public struct DesignGate: Codable, Equatable, Sendable {
    public var id: String
    public var asks: String
    public var answers: [String]
    public init(id: String, asks: String, answers: [String]) { self.id = id; self.asks = asks; self.answers = answers }
}

/// A system's agent architecture: the orchestrator, planner, workers, adjudicators and gates, derived from its recipe.
public struct AgentArchitecture: Equatable, Sendable {
    public var recipeId: String
    public var recipeName: String
    public var roles: [RoleContract]
    public var gates: [DesignGate]
    /// Wiring and shape problems (an input no upstream step produces, no adjudicator, …).
    public var problems: [String]

    public var orchestrator: RoleContract? { roles.first { $0.kind == .orchestrator } }
    public var planners: [RoleContract] { roles.filter { $0.kind == .planner } }
    public var workers: [RoleContract] { roles.filter { $0.kind == .worker } }
    public var adjudicators: [RoleContract] { roles.filter { $0.kind == .adjudicator } }
    public func contract(_ id: String) -> RoleContract? { roles.first { $0.id == id } }

    static let plannerTaskTypes: Set<String> = ["plan"]
    static let plannerRoles: Set<String> = ["planner", "splitter"]
    static let adjudicatorTaskTypes: Set<String> = ["critique", "judge"]
    // LAB-3071: the documents recipes' citation prover checks every value against its quote (Invariants.verifiers).
    static let adjudicatorRoles: Set<String> = ["critic", "judge", "checker", "checks", "tester", "guard", "verifier", "prover"]
    /// LAB-3071 · What the case itself brings, so no step has to produce it: the request, its document (the intake's
    /// attachment) and the project's controls (intake/controls.defaults). The DAG runner is given them at the start.
    public static let caseInputs: Set<String> = ["request", "document", "controls"]

    /// Which kind a recipe role plays.
    public static func kind(role: String, def: JSONValue) -> DesignRoleKind {
        let task = def["task_type"]?.string ?? ""
        let by = def["by"]?.string ?? (def["command"] != nil ? "code" : "model")
        if by == "person" { return .person }
        if plannerTaskTypes.contains(task) || plannerRoles.contains(role) { return .planner }
        if adjudicatorTaskTypes.contains(task) || adjudicatorRoles.contains(role) { return .adjudicator }
        return .worker
    }

    /// The default budget for a role: code is cheap and quick; a model's cost follows its catalogue cost tier.
    static func budget(by: String, tier: String?, timeout: Double?, perCase: Double?) -> RoleBudget {
        if by == "code" { return RoleBudget(seconds: timeout ?? 20, costUnits: 0, retries: 1) }
        let units = TierPrices.units(forCostTier: tier) * 4   // about 4k tokens in and out
        let seconds: Double = (tier == "medium" || tier == "high") ? 60 : 30
        return RoleBudget(seconds: seconds, costUnits: units, retries: 1)
    }

    /// Derive the architecture from a system recipe (format 3: roles, stages, transitions, gates) and the project's
    /// agents and model catalogue.
    public static func derive(recipe: JSONValue, agents: [JSONValue] = [], models: [JSONValue] = []) -> AgentArchitecture {
        let roleDefs = recipe["roles"]?.object ?? [:]
        let agentById = Dictionary(agents.compactMap { a in a["id"]?.string.map { ($0, a) } }, uniquingKeysWith: { a, _ in a })
        let tierByModel = Dictionary(models.compactMap { m in m["id"]?.string.map { ($0, m["cost_tier"]?.string ?? "") } }, uniquingKeysWith: { a, _ in a })
        let perCase = recipe["budget"]?["per_case_usd"]?.double
        let gates = (recipe["gates"]?.array ?? []).map {
            DesignGate(id: $0["id"]?.string ?? "", asks: $0["asks"]?.string ?? "a person", answers: $0["answers"]?.strings ?? [])
        }
        let gateIds = Set(gates.map(\.id))
        let stages = recipe["stages"]?.array ?? []
        // Where an escalate goes from each stage (the recipe's transition on `escalate`), else the first gate.
        var escalateTo: [String: String] = [:]
        for t in recipe["transitions"]?.array ?? [] {
            guard let f = t["from"]?.string, let to = t["to"]?.string else { continue }
            let w = t["when"] ?? .null
            let vals = (w["equals"]?.strings ?? []) + (w["in"]?.strings ?? [])
            if vals.contains("escalate"), escalateTo[f] == nil, to != f { escalateTo[f] = to }
        }
        var roles: [RoleContract] = []
        var plannerScopes: Set<String> = []
        for st in stages {
            guard let id = st["id"]?.string else { continue }
            let roleName = st["role"]?.string ?? id
            let def = roleDefs[roleName] ?? .object([:])
            let agentId = def["agent"]?.string ?? roleName
            let agent = agentById[agentId] ?? .null
            let by = def["by"]?.string ?? (def["command"] != nil ? "code" : "model")
            let model = def["model"]?.string ?? agent["model"]?.string
            let kind = Self.kind(role: roleName, def: def)
            let ins = (st["inputs"]?.array ?? []).map { PortContract(name: $0["name"]?.string ?? "", type: $0["type"]?.string ?? "any") }
            let outs = (st["outputs"]?.array ?? []).map { PortContract(name: $0["name"]?.string ?? "", type: $0["type"]?.string ?? "any",
                                                                      values: $0["values"]?.strings) }
            if kind == .planner { for o in outs where o.type == "scope" { plannerScopes.insert(o.name) } }
            var tools = def["command"]?.strings ?? []
            tools += agent["tools_context"]?.strings ?? []
            let stop: String
            switch kind {
            case .planner: stop = "stops when every part has a plan item, or escalates when the request cannot be planned"
            case .adjudicator: stop = by == "code" ? "stops after one pass of its checks; any failure is evidence for the decision"
                                                   : "stops after one scored pass of the rubric; never blocks on its own"
            case .person: stop = "the person's answer"
            default: stop = "stops when its declared outputs are filled (result ok), or returns escalate; never past its budget"
            }
            roles.append(RoleContract(id: id, role: roleName, kind: kind, by: by, agent: agentId, model: model, taskType: def["task_type"]?.string,
                                      does: def["does"]?.string ?? "", inputs: ins, outputs: outs, tools: tools,
                                      dataClasses: agent["permissions"]?["data_classes"]?.strings ?? [],
                                      budget: budget(by: by, tier: model.flatMap { tierByModel[$0] }, timeout: def["timeout"]?.double, perCase: perCase),
                                      stopRule: stop, escalatesTo: escalateTo[id] ?? gates.first?.id ?? "a person"))
        }
        // A worker that takes a planner's scope list runs once per part.
        for i in roles.indices where roles[i].kind == .worker {
            if let p = roles[i].inputs.first(where: { $0.type == "scope" && plannerScopes.contains($0.name) }) { roles[i].fanOutOver = p.name }
        }
        let orchestrator = RoleContract(
            id: "orchestrator", role: "orchestrator", kind: .orchestrator, by: "code", agent: "one-roof-dag-runner",
            does: "Runs the plan as a DAG: starts each step when its inputs are ready, fans out per part, joins, retries once, enforces budgets, and hands failures to the adjudicator.",
            inputs: [PortContract(name: "request", type: "request")], outputs: [PortContract(name: "run", type: "record")],
            tools: ["DagRunner", "RunStaging", "ContextPacks"], budget: RoleBudget(seconds: (recipe["budget"]?["minutes"]?.double ?? 4) * 60,
                                                                                   costUnits: roles.map(\.budget.costUnits).reduce(0, +), retries: 0),
            stopRule: "stops when every reachable step is done, a step escalates, or the run budget is spent",
            escalatesTo: gates.first?.id ?? "a person")
        roles.insert(orchestrator, at: 0)

        // Wiring: every input is produced upstream (or is the request), names unique.
        var problems: [String] = []
        var produced: Set<String> = caseInputs
        for r in roles where r.kind != .orchestrator { for o in r.outputs { produced.insert(o.name) } }
        for r in roles where r.kind != .orchestrator {
            for i in r.inputs where !produced.contains(i.name) { problems.append("\(r.id): input \"\(i.name)\" is produced by no step") }
        }
        if roles.contains(where: { $0.kind == .adjudicator }) == false {
            problems.append("no adjudicator: every quality call falls to a person")
        }
        if roles.filter({ $0.kind == .worker }).isEmpty { problems.append("no worker") }
        for r in roles where !gateIds.isEmpty && r.escalatesTo != "end" && !gateIds.contains(r.escalatesTo) && roles.contains(where: { $0.id == r.escalatesTo }) == false && r.kind != .orchestrator {
            problems.append("\(r.id): escalates to \"\(r.escalatesTo)\", which is neither a gate nor a step")
        }
        return AgentArchitecture(recipeId: recipe["recipe"]?.string ?? recipe["id"]?.string ?? "", recipeName: recipe["name"]?.string ?? "",
                                 roles: roles, gates: gates, problems: problems)
    }
}

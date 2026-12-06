import Foundation

// LAB-2499 · E5 · Recipes v2 (design reference § 9): a crew defined as stages with inputs and outputs, groups, a lead,
// transitions decided by code, gates that wait for a person, the finish line, the budget, where work comes from and how
// a run is recorded. One format for builder recipes (they run as sessions on the objectives engine) and system recipes
// (they run on the emulator or a runtime). A v1 recipe (`AgentRecipe`) converts to an equivalent v2 recipe: its pattern
// is a preset of stages and transitions.
//
// Files: JSON in the recipes folder (a v2 file has "version" and "stages" keys; v1 files keep loading as v1), or the
// YAML subset below (system projects keep `recipes/<id>.yaml`). The YAML reader is a small private subset (block maps,
// block lists, inline `{…}` and `[…]`, quoted and plain scalars, comments) until the project's shared reader lands.

// MARK: - The format

public struct RecipeRoleV2: Equatable, Sendable {
    /// Who plays it: a language model run by an agent, code, or a small trained model.
    public enum By: String, Sendable, CaseIterable { case model, code, smallModel = "small-model" }

    public var id: String
    public var by: By
    /// The agent that runs it (builder recipes: claude, codex, kimi …; system recipes: an agent definition id).
    public var agent: String?
    public var model: String?
    /// What the role does, in one line; given to the agent with the task.
    public var does: String?
    public var writes: [String]
    /// A role this one must be independent of (a different agent and model): a check by the same agent proves little.
    public var independentOf: String?

    public init(id: String, by: By = .model, agent: String? = nil, model: String? = nil, does: String? = nil,
                writes: [String] = [], independentOf: String? = nil) {
        self.id = id; self.by = by; self.agent = agent; self.model = model; self.does = does; self.writes = writes
        self.independentOf = independentOf
    }

    /// The agent kind for a builder role (nil = not a session agent).
    public var agentKind: AgentKind? {
        guard by == .model, let a = agent?.lowercased() else { return nil }
        let cleaned = a.replacingOccurrences(of: "-code", with: "").replacingOccurrences(of: " code", with: "")
        return AgentKind(rawValue: cleaned) ?? (cleaned == "antigravity" ? .agy : nil)
    }
}

public struct RecipeStageV2: Equatable, Sendable {
    public var id: String
    /// The role that plays it (or `group`: a group of stages coordinated by one role).
    public var role: String?
    public var group: String?
    public var inputs: [String]
    public var outputs: [String]
    /// A file of instructions for the stage, relative to the recipe.
    public var procedure: String?
    /// Stages that must all be done before this one starts (a join, e.g. a judge after two answers).
    public var waitsFor: [String]
    /// One step per part the splitter wrote (`parts`), each in its own worktree.
    public var fanOut: Bool
    /// Format v3: the type of each input and the type and values of each output the file declares, by name.
    public var inputDecls: [String: PortDecl]
    public var outputDecls: [String: PortDecl]

    public init(id: String, role: String? = nil, group: String? = nil, inputs: [String] = [], outputs: [String] = [],
                procedure: String? = nil, waitsFor: [String] = [], fanOut: Bool = false,
                inputDecls: [String: PortDecl] = [:], outputDecls: [String: PortDecl] = [:]) {
        self.id = id; self.role = role; self.group = group; self.inputs = inputs; self.outputs = outputs
        self.procedure = procedure; self.waitsFor = waitsFor; self.fanOut = fanOut
        self.inputDecls = inputDecls; self.outputDecls = outputDecls
    }

    /// The values an output can take, as the file declares them (nil = any value).
    public func values(of output: String) -> [String]? { outputDecls[output]?.values }

    /// The stage answers with a verdict file (`VERDICT: PASS|FAIL`).
    public var givesVerdict: Bool { outputs.contains("verdict") }
}

public struct RecipeGroupV2: Equatable, Sendable {
    public var id: String
    public var stages: [String]
    /// The role that coordinates the group.
    public var role: String?
    /// The group's other keys, kept so a save never drops them (LAB-2673: a part link `part` / `part_prefix`, an async
    /// lane's `async`, the group's `budget`).
    public var extra: [String: JSONValue]
    public init(id: String, stages: [String], role: String? = nil, extra: [String: JSONValue] = [:]) {
        self.id = id; self.stages = stages; self.role = role; self.extra = extra
    }

    static func extra(_ v: JSONValue) -> [String: JSONValue] {
        guard case .object(var o) = v else { return [:] }
        for k in ["id", "stages", "role"] { o[k] = nil }
        return o
    }
}

/// A transition's condition, decided by code (§ 6.2; the full grammar since format v3, LAB-2586). Every part that is
/// set must hold; an empty condition always holds. In the file it is the transition's `when` map:
///
///     {output: kind, equals: material}          the output is this value (case-insensitive)
///     {output: kind, in: [material, deleted]}   … one of these values
///     {output: kind, not_in: [reworded]}        … none of these values
///     {output: score, at_least: 0.8}            … a number at least / at most (`at_most`)
///     {output: failing, present: true|false}    … was written (not empty) / was not
///     {verdict: PASS|FAIL}                      the stage's verdict
///     {rounds_left: true|false}                 rounds are left in the budget / none are
///     {budget_left: true|false}                 within the budget's minutes and dollars / over them
///     {gate_answer: approve}                    the gate the run came from (or the last one answered) said this
///     {all: [{…}, {…}]} · {any: [{…}, {…}]}     every / at least one sub-condition holds
public struct TransitionCondition: Equatable, Sendable {
    /// The keys a `when` map may hold.
    public static let keys: Set<String> = ["output", "equals", "in", "not_in", "at_least", "at_most", "present", "verdict",
                                           "rounds_left", "budget_left", "gate_answer", "all", "any"]

    /// An output of the `from` stage, tested by `equals`, `in`, `notIn`, `atLeast`, `atMost` or `present`.
    public var output: String?
    public var equals: String?
    public var `in`: [String]?
    public var notIn: [String]?
    public var atLeast: Double?
    public var atMost: Double?
    public var present: Bool?
    /// The `from` stage's verdict: PASS or FAIL.
    public var verdict: String?
    /// Rounds left in the budget (true) or none left (false).
    public var roundsLeft: Bool?
    /// Within the budget (true) or over it (false).
    public var budgetLeft: Bool?
    /// A gate's answer: the gate the transition leaves, else the gate answered last.
    public var gateAnswer: String?
    public var all: [TransitionCondition]?
    public var any: [TransitionCondition]?
    /// Keys in the file this grammar does not know (e.g. `step: done`, written before format v3): never evaluated; a
    /// format v3 file with any is refused by the validator.
    public var unknownKeys: [String]

    public init(output: String? = nil, equals: String? = nil, present: Bool? = nil, verdict: String? = nil, roundsLeft: Bool? = nil,
                in: [String]? = nil, notIn: [String]? = nil, atLeast: Double? = nil, atMost: Double? = nil, budgetLeft: Bool? = nil,
                gateAnswer: String? = nil, all: [TransitionCondition]? = nil, any: [TransitionCondition]? = nil, unknownKeys: [String] = []) {
        self.output = output; self.equals = equals; self.present = present; self.verdict = verdict; self.roundsLeft = roundsLeft
        self.in = `in`; self.notIn = notIn; self.atLeast = atLeast; self.atMost = atMost; self.budgetLeft = budgetLeft
        self.gateAnswer = gateAnswer; self.all = all; self.any = any; self.unknownKeys = unknownKeys
    }

    /// Nothing to test: the transition is always taken.
    public var isAlways: Bool {
        output == nil && verdict == nil && roundsLeft == nil && budgetLeft == nil && gateAnswer == nil && all == nil && any == nil
    }

    /// Tests that read the output's value (they need `output`).
    var testsOutput: Bool { equals != nil || self.in != nil || notIn != nil || atLeast != nil || atMost != nil || present != nil }

    /// Every output this condition (and its sub-conditions) reads.
    public var outputsRead: [String] {
        (output.map { [$0] } ?? []) + (all ?? []).flatMap(\.outputsRead) + (any ?? []).flatMap(\.outputsRead)
    }

    /// Every unknown key, with its path (`all[1].step`).
    public var allUnknownKeys: [String] {
        var out = unknownKeys
        for (k, subs) in [("all", all ?? []), ("any", any ?? [])] {
            for (i, c) in subs.enumerated() { out += c.allUnknownKeys.map { "\(k)[\(i)].\($0)" } }
        }
        return out
    }

    // MARK: Reading and writing (`when`)

    /// From the file's `when` (nil or not a map = always).
    public static func from(_ v: JSONValue?) -> TransitionCondition {
        guard let v, case .object(let o) = v else { return TransitionCondition() }
        func text(_ x: JSONValue?) -> String? {
            guard let x else { return nil }
            if let s = x.string { return s }
            if let b = x.bool { return b ? "true" : "false" }
            if let d = x.double { return d == d.rounded() && abs(d) < 1e15 ? String(Int(d)) : String(d) }
            return nil
        }
        func texts(_ x: JSONValue?) -> [String]? {
            guard let x else { return nil }
            if case .array(let a) = x { return a.compactMap(text) }
            return text(x).map { [$0] }
        }
        func number(_ x: JSONValue?) -> Double? { x?.double ?? x?.string.flatMap(Double.init) }
        func subs(_ x: JSONValue?) -> [TransitionCondition]? { x.map { $0.array.map(from) } }
        return TransitionCondition(output: o["output"]?.string, equals: text(o["equals"]), present: RecipeV2.bool(o["present"]),
                                   verdict: o["verdict"]?.string, roundsLeft: RecipeV2.bool(o["rounds_left"]),
                                   in: texts(o["in"]), notIn: texts(o["not_in"]), atLeast: number(o["at_least"]), atMost: number(o["at_most"]),
                                   budgetLeft: RecipeV2.bool(o["budget_left"]), gateAnswer: text(o["gate_answer"]),
                                   all: subs(o["all"]), any: subs(o["any"]), unknownKeys: o.keys.filter { !keys.contains($0) }.sorted())
    }

    /// A value as the file writes it: `true` / `false` as booleans, plain numbers as numbers, else text.
    public static func fileValue(_ s: String) -> JSONValue {
        if s == "true" || s == "false" { return .bool(s == "true") }
        if let d = Double(s), !s.hasPrefix("+"), !s.hasPrefix("."), !s.hasSuffix("."), s.allSatisfy({ "0123456789.-eE".contains($0) }) {
            return .number(d)
        }
        return .string(s)
    }

    /// The `when` map (unknown keys are not written: they were never part of the condition).
    public var json: JSONValue {
        var o: [String: JSONValue] = [:]
        if let output { o["output"] = .string(output) }
        if let equals { o["equals"] = Self.fileValue(equals) }
        if let v = self.in { o["in"] = .array(v.map(Self.fileValue)) }
        if let notIn { o["not_in"] = .array(notIn.map(Self.fileValue)) }
        if let atLeast { o["at_least"] = .number(atLeast) }
        if let atMost { o["at_most"] = .number(atMost) }
        if let present { o["present"] = .bool(present) }
        if let verdict { o["verdict"] = .string(verdict) }
        if let roundsLeft { o["rounds_left"] = .bool(roundsLeft) }
        if let budgetLeft { o["budget_left"] = .bool(budgetLeft) }
        if let gateAnswer { o["gate_answer"] = .string(gateAnswer) }
        if let all { o["all"] = .array(all.map(\.json)) }
        if let any { o["any"] = .array(any.map(\.json)) }
        return .object(o)
    }

    // MARK: The canvas's condition (§ 15), one to one

    /// The canvas's `Condition` for this one (nil = always). Unknown keys stay behind.
    public var condition: Condition? {
        var atoms: [Condition] = []
        if let o = output {
            if let e = equals { atoms.append(.outputIn(o, [e])) }
            if let v = self.in { atoms.append(.outputIn(o, v)) }
            if let v = notIn { atoms.append(.outputNot(o, v)) }
            if let n = atLeast { atoms.append(.compare(o, .atLeast, n)) }
            if let n = atMost { atoms.append(.compare(o, .atMost, n)) }
            if let p = present { atoms.append(p ? .present(o) : .absent(o)) }
        }
        if let v = verdict.flatMap({ Condition.Verdict(rawValue: $0.uppercased()) }) { atoms.append(.verdict(v)) }
        if let r = roundsLeft { atoms.append(r ? .roundsLeft : .noRoundsLeft) }
        if let b = budgetLeft { atoms.append(b ? .budgetLeft : .noBudgetLeft) }
        if let a = gateAnswer { atoms.append(.gateAnswer(a)) }
        if let cs = all { atoms.append(.all(cs.map { $0.condition ?? .all([]) })) }
        if let cs = any { atoms.append(.any(cs.map { $0.condition ?? .all([]) })) }
        switch atoms.count {
        case 0: return nil
        case 1: return atoms[0]
        default: return .all(atoms)
        }
    }

    /// From the canvas's `Condition` (the inverse of `condition`).
    public init(_ c: Condition?) {
        self.init()
        guard let c else { return }
        if !merge(c) { self = TransitionCondition(all: (c.allParts).map(TransitionCondition.init)) }
    }

    /// Lays one atom onto this condition; false when it does not fit the flat form (another output, a repeated key).
    private mutating func merge(_ c: Condition) -> Bool {
        func sameOutput(_ o: String) -> Bool { if output == nil { output = o; return true }; return output == o }
        switch c {
        case .outputIn(let o, let vs):
            guard sameOutput(o) else { return false }
            if vs.count == 1 { guard equals == nil else { return false }; equals = vs[0] } else { guard self.in == nil else { return false }; self.in = vs }
        case .outputNot(let o, let vs): guard sameOutput(o), notIn == nil else { return false }; notIn = vs
        case .compare(let o, let op, let n):
            guard sameOutput(o) else { return false }
            if op == .atLeast { guard atLeast == nil else { return false }; atLeast = n } else { guard atMost == nil else { return false }; atMost = n }
        case .present(let o), .absent(let o):
            guard sameOutput(o), present == nil else { return false }
            if case .present = c { present = true } else { present = false }
        case .verdict(let v): guard verdict == nil else { return false }; verdict = v.rawValue
        case .roundsLeft, .noRoundsLeft: guard roundsLeft == nil else { return false }; if case .roundsLeft = c { roundsLeft = true } else { roundsLeft = false }
        case .budgetLeft, .noBudgetLeft: guard budgetLeft == nil else { return false }; if case .budgetLeft = c { budgetLeft = true } else { budgetLeft = false }
        case .gateAnswer(let a): guard gateAnswer == nil else { return false }; gateAnswer = a
        case .any(let cs): guard any == nil else { return false }; any = cs.map(TransitionCondition.init)
        case .all(let cs):
            let saved = self
            for p in cs {
                if case .all = p { self = saved; return false }
                if !merge(p) { self = saved; return false }
            }
        }
        return true
    }
}

extension Condition {
    /// The parts of an `all`, or the condition itself.
    var allParts: [Condition] { if case .all(let cs) = self { return cs }; return [self] }
}

public struct RecipeTransitionV2: Equatable, Sendable {
    /// Stable wire id (format v3). Files written before v3 get `<from>><to>` on load, `#2`, `#3` … for repeats of the
    /// same pair in file order (F0's scheme, so layout sidecars stay valid); a re-targeted wire keeps its id.
    public var id: String
    public var from: String
    /// A stage, a gate, `finish` or `end`.
    public var to: String
    public var when: TransitionCondition
    /// The prose shown to people and agents. Never decides anything.
    public var says: String?
    public init(id: String = "", from: String, to: String, when: TransitionCondition = TransitionCondition(), says: String? = nil) {
        self.id = id; self.from = from; self.to = to; self.when = when; self.says = says
    }

    /// Gives every transition without an id its deterministic one (`<from>><to>`, `#2` … for repeats), never one an
    /// explicit id already uses.
    public static func withIds(_ ts: [RecipeTransitionV2]) -> [RecipeTransitionV2] {
        var used = Set(ts.map(\.id).filter { !$0.isEmpty }), seen: [String: Int] = [:]
        return ts.map { t in
            var t = t
            let base = "\(t.from)>\(t.to)"
            seen[base, default: 0] += 1
            guard t.id.isEmpty else { return t }
            var n = seen[base]!, id = n == 1 ? base : "\(base)#\(n)"
            while used.contains(id) { n += 1; id = "\(base)#\(n)" }
            used.insert(id); t.id = id
            return t
        }
    }
}

public struct RecipeGateV2: Equatable, Sendable {
    public var id: String
    /// Who answers: owner, a role or a person's name.
    public var asks: String
    /// What they see (outputs, the plan).
    public var shows: [String]
    public var answers: [String]
    /// Answer → where the run goes (a stage, `finish` or `end`).
    public var on: [String: String]
    /// Where `approve` goes when it has no `on_approve`.
    public var next: String?
    /// "24h", "30m"; nil = waits for ever.
    public var timeoutAfter: String?
    /// remind · end · a stage.
    public var timeoutThen: String?
    /// LAB-2738 · `timeout.reminders: n` with `then: remind`: how many reminders before the deputy takes the case (nil =
    /// one, the T0h policy; 0 = the deputy at the first timeout).
    public var timeoutReminders: Int?
    /// LAB-2738 · `timeout.deputy: <person id>`: who takes the case after the reminders (nil = the waiting reviewer's
    /// `escalates_to` in team.yaml, else the root reviewer).
    public var timeoutDeputy: String?

    public init(id: String, asks: String = "owner", shows: [String] = [], answers: [String] = ["approve"], on: [String: String] = [:],
                next: String? = nil, timeoutAfter: String? = nil, timeoutThen: String? = nil, timeoutReminders: Int? = nil, timeoutDeputy: String? = nil) {
        self.id = id; self.asks = asks; self.shows = shows; self.answers = answers; self.on = on; self.next = next
        self.timeoutAfter = timeoutAfter; self.timeoutThen = timeoutThen; self.timeoutReminders = timeoutReminders; self.timeoutDeputy = timeoutDeputy
    }

    /// Reminders before the deputy (the file's `reminders`, else 1).
    public var reminders: Int { max(0, timeoutReminders ?? 1) }

    /// Where an answer goes, or nil when the gate does not say.
    public func target(of answer: String) -> String? {
        on[answer] ?? (answer == "approve" ? next : nil)
    }
}

// LAB-2683 · V2 F3+ · Request and write blocks get a file form (format 3, additive: a file without them reads and
// writes exactly as before). Design reference V2 § 5.1 (request block, black write block), § 13.2 ("write block = an
// outbox write with an idempotency key"); Trials plan T0i/T0j (stand-ins record each write's system, fields, key and
// the event it came after).
//
//     "requests": [{"id": "request", "from": "intake", "outputs": [{"name": "request", "type": "request"}]}]
//     "writes":   [{"id": "tracker_task", "system": "compliance-tracker",
//                   "inputs": [{"name": "warrant", "type": "warrant"}],
//                   "fields": {"title": "warrant.title", "owner": "queue.owner"},
//                   "key": "{case.id}:tracker", "after": "review.approve"}]
//
// Both are wired like any block: a transition `{from: request, to: cutter}`, a gate's `on_approve: tracker_task`, a
// transition `{from: tracker_task, to: finish}`. A request with no `outputs` gives `request` (type request); a write
// with no `inputs` takes `record` (type record) and with no `outputs` gives `result` (values `ok`), so a minimal entry
// is `{id, from}` / `{id, system, key}`.

/// What starts a recipe (a request block, tab-shaped on the canvas).
public struct RecipeRequestV2: Equatable, Sendable {
    public var id: String
    /// Where the work arrives from (`RecipeV2.requestSources`).
    public var from: String
    public var outputs: [String]
    public var outputDecls: [String: PortDecl]
    public var says: String?

    public init(id: String, from: String = "intake", outputs: [String]? = nil, outputDecls: [String: PortDecl]? = nil, says: String? = nil) {
        self.id = id; self.from = from; self.says = says
        let d = EndBlockPorts.requestOutputs
        self.outputs = outputs ?? d.map(\.name)
        self.outputDecls = outputDecls ?? (outputs == nil ? Dictionary(uniqueKeysWithValues: d.map { ($0.name, $0.decl) }) : [:])
    }
}

/// LAB-2740 · A data store a step reads (a register of obligations and owners, a search index): `stores:` in the file.
///
///     "stores": [{"id": "register", "kind": "register", "path": "data/register", "read_by": ["mapper", "lookup"]}]
///
/// It is data, not flow: no transition goes into or out of it; `read_by` names the stages that read it (drawn as wires).
public struct RecipeStoreV2: Equatable, Sendable {
    public var id: String
    /// register · index
    public var kind: String
    /// Where it lives in the project (a folder or a file).
    public var path: String
    public var outputs: [String]
    public var outputDecls: [String: PortDecl]
    public var readBy: [String]
    public var says: String?

    public init(id: String, kind: String = "register", path: String, outputs: [String]? = nil, outputDecls: [String: PortDecl]? = nil,
                readBy: [String] = [], says: String? = nil) {
        self.id = id; self.kind = kind; self.path = path; self.readBy = readBy; self.says = says
        let d = EndBlockPorts.storeOutputs(kind)
        self.outputs = outputs ?? d.map(\.name)
        self.outputDecls = outputDecls ?? (outputs == nil ? Dictionary(uniqueKeysWithValues: d.map { ($0.name, $0.decl) }) : [:])
    }
}

/// One field a write sends: its name in the system and where its value comes from in the case (`warrant.title`).
public struct RecipeWriteField: Equatable, Sendable {
    public var name: String
    public var from: String
    public init(_ name: String, _ from: String) { self.name = name; self.from = from }
}

/// A write to a system, through the outbox (the black write block). `key` makes it idempotent: the outbox writes a
/// key once, so a retry or a replay never writes twice (Trials I4).
/// LAB-2754 · A write block's routing by a value on the case (see `RecipeWriteV2.route`).
public struct RecipeWriteRoute: Equatable, Sendable {
    /// Where the value is read (the field grammar of StandIns: `attachments.0.doc_type`, `record.doc_type`, …).
    public var by: String
    /// Value → system, in file order.
    public var systems: [(value: String, system: String)]
    public init(by: String, systems: [(value: String, system: String)]) { self.by = by; self.systems = systems }
    public static func == (a: Self, b: Self) -> Bool { a.by == b.by && a.systems.map(\.value) == b.systems.map(\.value) && a.systems.map(\.system) == b.systems.map(\.system) }
    public func system(for value: String?) -> String? { value.flatMap { v in systems.first { $0.value == v }?.system } }

    static func from(_ v: JSONValue?) -> RecipeWriteRoute? {
        guard let v, let by = v["by"]?.string else { return nil }
        let m = v["systems"]?.object ?? [:]
        return RecipeWriteRoute(by: by, systems: m.keys.sorted().compactMap { k in m[k]?.string.map { (k, $0) } })
    }
    var json: JSONValue { .object(["by": .string(by), "systems": .object(Dictionary(systems.map { ($0.value, JSONValue.string($0.system)) }, uniquingKeysWith: { a, _ in a }))]) }
}

public struct RecipeWriteV2: Equatable, Sendable {
    public var id: String
    /// The stand-in or connector id the write goes to (`compliance-tracker`, `records`).
    public var system: String
    public var inputs: [String]
    public var inputDecls: [String: PortDecl]
    public var outputs: [String]
    public var outputDecls: [String: PortDecl]
    /// The record's fields, mapped from the case, in file order.
    public var fields: [RecipeWriteField]
    /// The idempotency key (a template over the case, e.g. `{case.id}:tracker`).
    public var key: String
    /// The event the write happens after: `<gate>.<answer>` (e.g. `review.approve`) or a stage id. nil = whenever the
    /// run reaches it.
    public var after: String?
    public var says: String?
    /// LAB-2754 · `route: {by: attachments.0.doc_type, systems: {contract: contract-register, invoice: erp}}`: the system
    /// is chosen per case by a value on the case (the lab sends a record to one of three targets by document type); a
    /// value the map does not list goes to `system` (when there is one), else the write is blocked.
    public var route: RecipeWriteRoute?

    public init(id: String, system: String, inputs: [String]? = nil, inputDecls: [String: PortDecl]? = nil, outputs: [String]? = nil,
                outputDecls: [String: PortDecl]? = nil, fields: [RecipeWriteField] = [], key: String, after: String? = nil, says: String? = nil,
                route: RecipeWriteRoute? = nil) {
        self.id = id; self.system = system; self.fields = fields; self.key = key; self.after = after; self.says = says; self.route = route
        let di = EndBlockPorts.writeInputs, dout = EndBlockPorts.writeOutputs
        self.inputs = inputs ?? di.map(\.name)
        self.inputDecls = inputDecls ?? (inputs == nil ? Dictionary(uniqueKeysWithValues: di.map { ($0.name, $0.decl) }) : [:])
        self.outputs = outputs ?? dout.map(\.name)
        self.outputDecls = outputDecls ?? (outputs == nil ? Dictionary(uniqueKeysWithValues: dout.map { ($0.name, $0.decl) }) : [:])
    }

    /// `after` split into the gate and its answer (nil when it names a stage, or nothing).
    public var afterGateAnswer: (gate: String, answer: String)? {
        guard let a = after, let dot = a.firstIndex(of: ".") else { return nil }
        return (String(a[..<dot]), String(a[a.index(after: dot)...]))
    }
}

/// LAB-2671: the file text a recipe was parsed from. Two recipes are equal whatever text they came from.
public struct RecipeSourceText: Equatable, Sendable {
    public var text: String?
    public init(_ text: String? = nil) { self.text = text }
    public static func == (_: RecipeSourceText, _: RecipeSourceText) -> Bool { true }
}

public struct RecipeV2: Equatable, Sendable, Identifiable {
    public enum Kind: String, Sendable { case builder, system }

    /// The recipe file format this One Roof writes (`"format": 3` in the file; LAB-2582 · F0a). A file with no
    /// `format` key is format 2 (stages, written before F0a); v1 recipes (`AgentRecipe`, no stages) write `format: 1`.
    public static let formatVersion = 3
    /// The formats the reader accepts; a newer one is refused, never misread.
    public static let readableFormats = 2...3
    public static let maxParallel = AgentRecipe.maxParallelLanes
    public static let knownSources = ["linear", "typed-ask", "slack", "inbox", "automation"]
    /// Where a system recipe's work comes from (V2 F2): the system's own Intake, or any builder source when the
    /// Factory rehearses it.
    public static let systemSources = ["intake"] + knownSources
    /// How a system recipe's finish line ends (V2 F2): in a person's review, as a record, or as a report.
    public static let systemResults = ["review", "record", "report"]

    public var id: String
    public var name: String
    public var summary: String
    /// The recipe's own version: a run keeps the version it started with.
    public var version: Int
    /// The file format it was read in (2 or 3); written back as `formatVersion`.
    public var format: Int
    public var kind: Kind
    /// The preset the stages came from, if any.
    public var pattern: RecipePattern?
    public var lead: String?
    public var sources: [String]
    public var roles: [RecipeRoleV2]
    public var stages: [RecipeStageV2]
    public var groups: [RecipeGroupV2]
    public var transitions: [RecipeTransitionV2]
    public var gates: [RecipeGateV2]
    public var finishCheck: String
    public var finishTimeout: String
    /// qa · pr · report
    public var finishResult: String
    /// Where the work goes back to when the finish line fails and rounds are left (nil = the run ends).
    public var finishOnFail: String?
    public var budget: RecipeBudget
    public var recordTo: String
    /// required · optional
    public var handoff: String
    /// emulator · none
    public var rehearse: String?
    public var builtIn: Bool
    /// LAB-2683: what starts the recipe (request blocks) and what it writes (write blocks); empty in files without them.
    public var requests: [RecipeRequestV2] = []
    public var writes: [RecipeWriteV2] = []
    /// LAB-2740: the data stores the stages read (none in files without them).
    public var stores: [RecipeStoreV2] = []
    /// LAB-2671: the text the recipe was read from (`parse`), so its checks see the file as the codec does (keys this
    /// struct does not model, such as `recorded_only`, and no filled-in default `dollars`). Never part of equality.
    public var source = RecipeSourceText()

    /// Where a request block's work may come from: the system sources, plus a timer and the inbound channels.
    public static let requestSources = systemSources + ["schedule", "webhook", "email", "upload"]

    public init(id: String, name: String, summary: String = "", version: Int = 1, kind: Kind = .builder, pattern: RecipePattern? = nil,
                lead: String? = nil, sources: [String] = ["linear", "typed-ask"], roles: [RecipeRoleV2], stages: [RecipeStageV2],
                groups: [RecipeGroupV2] = [], transitions: [RecipeTransitionV2], gates: [RecipeGateV2] = [],
                finishCheck: String, finishTimeout: String = "15m", finishResult: String = "qa", finishOnFail: String? = nil,
                budget: RecipeBudget, recordTo: String = "agents", handoff: String = "required", rehearse: String? = nil, builtIn: Bool = false,
                format: Int = RecipeV2.formatVersion) {
        self.id = id; self.name = name; self.summary = summary; self.version = version; self.kind = kind; self.pattern = pattern
        self.lead = lead; self.sources = sources; self.roles = roles; self.stages = stages; self.groups = groups; self.format = format
        self.transitions = RecipeTransitionV2.withIds(transitions); self.gates = gates; self.finishCheck = finishCheck; self.finishTimeout = finishTimeout
        self.finishResult = finishResult; self.finishOnFail = finishOnFail; self.budget = budget; self.recordTo = recordTo
        self.handoff = handoff; self.rehearse = rehearse; self.builtIn = builtIn
    }

    public func role(_ id: String) -> RecipeRoleV2? { roles.first { $0.id == id } }
    public func stage(_ id: String) -> RecipeStageV2? { stages.first { $0.id == id } }
    public func gate(_ id: String) -> RecipeGateV2? { gates.first { $0.id == id } }
    public func group(_ id: String) -> RecipeGroupV2? { groups.first { $0.id == id } }
    public func request(_ id: String) -> RecipeRequestV2? { requests.first { $0.id == id } }
    public func write(_ id: String) -> RecipeWriteV2? { writes.first { $0.id == id } }
    public func store(_ id: String) -> RecipeStoreV2? { stores.first { $0.id == id } }

    /// The role that plays a stage (its own, or its group's coordinator).
    public func player(of stage: RecipeStageV2) -> RecipeRoleV2? {
        if let r = stage.role { return role(r) }
        if let g = stage.group.flatMap(group), let r = g.role { return role(r) }
        return nil
    }

    /// Stages that start a run: no forward transition or gate answer leads to them (a send-back to an earlier stage
    /// does not count). The lead's stage first.
    public var entryStages: [String] {
        let order = Dictionary(uniqueKeysWithValues: stages.enumerated().map { ($0.element.id, $0.offset) })
        // A gate sits where the first stage that leads to it sits.
        var gatePos: [String: Int] = [:]
        for t in transitions where gate(t.to) != nil { if let i = order[t.from] { gatePos[t.to] = min(gatePos[t.to] ?? i, i) } }
        func pos(_ n: String) -> Int? { order[n] ?? gatePos[n] }
        var forward = Set<String>()
        var edges = transitions.map { ($0.from, $0.to) }
        for g in gates { for a in g.answers { if let t = g.target(of: a) { edges.append((g.id, t)) } } }
        for (u, v) in edges { if let pu = pos(u), let pv = order[v], pu < pv { forward.insert(v) } }
        let entry = stages.map(\.id).filter { !forward.contains($0) }
        // With a lead, the run starts with the lead's stage alone; any other stage must be reached from it.
        guard let lead else { return entry }
        let leads = entry.filter { stage($0)?.role == lead }
        return leads.isEmpty ? entry : Array(leads.prefix(1))
    }

    /// One line for a library: kind · stages · budget.
    public var line: String {
        let money = budget.dollars == budget.dollars.rounded() ? "$\(Int(budget.dollars))" : String(format: "$%.2f", budget.dollars)
        let g = gates.isEmpty ? "" : " · \(gates.count) gate\(gates.count == 1 ? "" : "s")"
        return "\(kind == .builder ? "Builder" : "System") · \(stages.count) stage\(stages.count == 1 ? "" : "s")\(g) · up to \(budget.minutes) min, \(money)"
    }

    /// "15m" · "2h" · "90s" · "1d" → seconds; nil when it cannot be read.
    public static func seconds(_ s: String?) -> Double? {
        guard let s = s?.trimmingCharacters(in: .whitespaces).lowercased(), let unit = s.last else { return nil }
        let mult: Double
        switch unit {
        case "s": mult = 1
        case "m": mult = 60
        case "h": mult = 3600
        case "d": mult = 86_400
        default: return Double(s).map { $0 * 60 }   // a bare number = minutes
        }
        return Double(s.dropLast()).map { $0 * mult }
    }
}

// MARK: - The validator

extension RecipeV2 {
    static let validStageId: (String) -> Bool = { id in
        !id.isEmpty && id.allSatisfy { ($0.isLetter && $0.isLowercase) || $0.isNumber || $0 == "_" } && id.first!.isLetter
    }

    /// What is wrong with the recipe, in plain words; empty = it can run.
    public var problems: [String] {
        var out: [String] = []
        if id.isEmpty || id.contains(where: { !($0.isLetter || $0.isNumber || $0 == "-") }) { out.append("id must be letters, digits and dashes") }
        if name.trimmingCharacters(in: .whitespaces).isEmpty { out.append("no name") }
        if version < 1 { out.append("version must be 1 or more") }
        if !Self.readableFormats.contains(format) { out.append("recipe format \(format) cannot be read (this One Roof reads \(Self.readableFormats.lowerBound)–\(Self.readableFormats.upperBound))") }
        // LAB-2603 · V2 F2: a system recipe's work comes from Intake, its lead is who an escalation reaches (not the first
        // stage's player) and every case ends in a review; the builder rules below never applied to it.
        let sourcesAllowed = kind == .system ? Self.systemSources : Self.knownSources
        for s in sources where !sourcesAllowed.contains(s) { out.append("work cannot come from \(s) (one of \(sourcesAllowed.joined(separator: ", ")))") }

        // Roles
        if roles.isEmpty { out.append("no roles") }
        let roleIds = roles.map(\.id)
        if Set(roleIds).count != roleIds.count { out.append("two roles share a name") }
        for r in roles {
            if kind == .builder {
                if r.by != .model { out.append("role \(r.id): a builder recipe's roles are played by agents (by: model)") }
                else if r.agentKind == nil { out.append("role \(r.id): \(r.agent ?? "no agent") is not an agent One Roof can run") }
                else if r.agentKind == .shell { out.append("role \(r.id) is a plain shell, not an agent") }
            } else if r.by == .model && (r.agent ?? r.model) == nil {
                out.append("role \(r.id) is played by a model but names none")
            }
            if let other = r.independentOf {
                if let o = role(other) {
                    if o.id == r.id { out.append("role \(r.id) cannot be independent of itself") }
                    else if (o.agent ?? "").lowercased() == (r.agent ?? "").lowercased() && o.model == r.model && r.by == .model {
                        out.append("\(r.id) must be independent of \(other) but is the same agent and model; a check by the same agent proves little")
                    }
                } else { out.append("role \(r.id) is independent of \(other), which is not a role") }
            }
        }
        if let lead {
            if role(lead) == nil { out.append("the lead \(lead) is not a role") }
            else if kind == .builder, let first = entryStages.first, stage(first)?.role != lead {
                out.append("the lead \(lead) does not play the first stage (\(first))")
            }
        }

        // Stages and groups
        if stages.isEmpty { out.append("no stages") }
        let stageIds = stages.map(\.id)
        if Set(stageIds).count != stageIds.count { out.append("two stages share a name") }
        for s in stages {
            if !Self.validStageId(s.id) { out.append("stage id \"\(s.id)\": lower-case letters, digits and _ (starting with a letter)") }
            if s.role == nil && s.group == nil { out.append("stage \(s.id) names no role") }
            if s.role != nil && s.group != nil { out.append("stage \(s.id) names a role and a group; pick one") }
            if let r = s.role, role(r) == nil { out.append("stage \(s.id) is played by \(r), which is not a role") }
            if let g = s.group, group(g) == nil { out.append("stage \(s.id) is in group \(g), which does not exist") }
            for w in s.waitsFor where stage(w) == nil { out.append("stage \(s.id) waits for \(w), which is not a stage") }
            if s.fanOut && !stages.contains(where: { $0.outputs.contains("parts") }) {
                out.append("stage \(s.id) fans out, but no stage outputs the parts")
            }
        }
        for g in groups {
            for s in g.stages where stage(s) == nil { out.append("group \(g.id) holds \(s), which is not a stage") }
            if let r = g.role, role(r) == nil { out.append("group \(g.id) is coordinated by \(r), which is not a role") }
        }
        let gateIds = gates.map(\.id)
        if !Set(stageIds).isDisjoint(with: gateIds) { out.append("a gate and a stage share a name") }
        out += endBlockProblems(stageIds: stageIds, gateIds: gateIds)

        // Transitions
        func isTarget(_ t: String) -> Bool { t == "finish" || t == "end" || stage(t) != nil || gate(t) != nil || write(t) != nil }
        let ids = transitions.map(\.id).filter { !$0.isEmpty }
        for d in Set(ids) where ids.filter({ $0 == d }).count > 1 { out.append("two transitions share the id \(d)") }
        let answers = Set(gates.flatMap(\.answers))
        for t in transitions {
            let fromGate = gate(t.from)
            guard let from = stage(t.from) ?? fromGate.map({ RecipeStageV2(id: $0.id, outputs: $0.answers) }) ?? endBlockAsStage(t.from) else {
                out.append("a transition starts at \(t.from), which is not a stage"); continue
            }
            let at = "the transition from \(t.from) to \(t.to)"
            if request(t.to) != nil { out.append("a transition from \(t.from) goes to \(t.to), a request: a request only starts the recipe") }
            else if !isTarget(t.to) { out.append("a transition from \(t.from) goes to \(t.to), which is not a stage, a gate, a write, finish or end") }
            out += conditionProblems(t.when, at: at, from: from, answers: answers)
            if let toStage = stage(t.to), let fi = stageIds.firstIndex(of: t.from), let ti = stageIds.firstIndex(of: toStage.id), ti <= fi,
               t.when.roundsLeft != true {
                out.append("the transition from \(t.from) back to \(t.to) needs `rounds_left: true`, so the rounds in the budget stop it")
            }
        }
        // Declared port types (format v3) must be types One Roof knows.
        for s in stages {
            for (n, d) in s.inputDecls.sorted(by: { $0.key < $1.key }) + s.outputDecls.sorted(by: { $0.key < $1.key }) where !d.type.isRegistered {
                out.append("stage \(s.id): port \(n) is declared as \(d.type), which is not a port type")
            }
        }
        // Gates
        for g in gates {
            if g.answers.isEmpty { out.append("gate \(g.id) has no answers") }
            for a in g.answers {
                guard let t = g.target(of: a) else {
                    if !transitions.contains(where: { $0.from == g.id }) { out.append("gate \(g.id): the answer \(a) leads nowhere (add on_\(a)\(a == "approve" ? " or next" : ""))") }
                    continue
                }
                if !isTarget(t) { out.append("gate \(g.id): the answer \(a) goes to \(t), which is not a stage, finish or end") }
            }
            for k in g.on.keys where !g.answers.contains(k) { out.append("gate \(g.id) has on_\(k) but \(k) is not an answer") }
            if g.timeoutAfter != nil && Self.seconds(g.timeoutAfter) == nil { out.append("gate \(g.id): timeout after \(g.timeoutAfter!) cannot be read (e.g. 24h)") }
            if let then = g.timeoutThen, then != "remind", !isTarget(then) { out.append("gate \(g.id): on timeout, \(then) is not remind, end or a stage") }
            if let n = g.timeoutReminders, n < 0 || n > 20 { out.append("gate \(g.id): timeout reminders must be 0 to 20 (got \(n))") }
            if (g.timeoutReminders != nil || g.timeoutDeputy != nil) && (g.timeoutThen ?? "remind") != "remind" {
                out.append("gate \(g.id): reminders and deputy apply only when the timeout reminds (then: remind)")
            }
            if let d = g.timeoutDeputy, d.trimmingCharacters(in: .whitespaces).isEmpty { out.append("gate \(g.id): timeout deputy is empty (name a person, or leave it out)") }
            if !transitions.contains(where: { $0.to == g.id }) && !gates.contains(where: { o in o.id != g.id && o.answers.contains { o.target(of: $0) == g.id } }) {
                out.append("gate \(g.id) is never reached (no transition leads to it)")
            }
        }

        // Reachability: from the entry stages through transitions and gate answers.
        if !stages.isEmpty {
            var seen = Set<String>(), queue = entryStages + requests.map(\.id)
            if entryStages.isEmpty && requests.isEmpty { out.append("every stage has a transition into it; nothing can start") }
            while let n = queue.popLast() {
                guard seen.insert(n).inserted else { continue }
                for t in transitions where t.from == n { queue.append(t.to) }
                if let g = gate(n) { queue.append(contentsOf: g.answers.compactMap(g.target(of:))); if let th = g.timeoutThen, th != "remind" { queue.append(th) } }
            }
            for s in stageIds where !seen.contains(s) { out.append("stage \(s) can never be reached") }
            for g in gateIds where !seen.contains(g) && transitions.contains(where: { $0.to == g }) { out.append("gate \(g) can never be reached") }
            for w in writes where !seen.contains(w.id) { out.append("write \(w.id) can never be reached") }
            if !seen.contains("finish") && finishOnFail == nil { out.append("no path reaches the finish") }
        }

        // Finish line, budget, record
        if kind == .builder && finishCheck.trimmingCharacters(in: .whitespaces).isEmpty { out.append("no finish line check") }
        if kind == .system {
            if !Self.systemResults.contains(finishResult) { out.append("result must be \(Self.systemResults.joined(separator: ", ")) (a system recipe ends with a person or a record)") }
        } else if !["qa", "pr", "report"].contains(finishResult) { out.append("result must be qa, pr or report") }
        if Self.seconds(finishTimeout) == nil || Self.seconds(finishTimeout)! <= 0 { out.append("the finish line's timeout cannot be read (e.g. 15m)") }
        if let f = finishOnFail, stage(f) == nil { out.append("on a failed finish line the work goes to \(f), which is not a stage") }
        if budget.minutes <= 0 { out.append("budget needs minutes") }
        if budget.dollars <= 0 { out.append("budget needs a dollar cap") }
        if budget.rounds < 1 { out.append("rounds must be at least 1") }
        if budget.maxParallel < 1 || budget.maxParallel > Self.maxParallel { out.append("parallel parts must be 1 to \(Self.maxParallel)") }
        if transitions.contains(where: { $0.when.roundsLeft == true }) && budget.rounds < 2 { out.append("work can be sent back, so the budget needs at least 2 rounds") }
        if !["required", "optional"].contains(handoff) { out.append("handoff must be required or optional") }
        if let r = rehearse, !["emulator", "none"].contains(r) { out.append("rehearse must be emulator or none") }
        return out
    }

    public var canRun: Bool { problems.isEmpty }

    /// A request or write read as a stage, for the transitions that leave it (its outputs, their declared values).
    func endBlockAsStage(_ id: String) -> RecipeStageV2? {
        if let r = request(id) { return RecipeStageV2(id: r.id, outputs: r.outputs, outputDecls: r.outputDecls) }
        if let w = write(id) { return RecipeStageV2(id: w.id, inputs: w.inputs, outputs: w.outputs, inputDecls: w.inputDecls, outputDecls: w.outputDecls) }
        return nil
    }

    /// LAB-2683: what is wrong with the request and write blocks (ids, sources, systems, keys, `after`, ports).
    func endBlockProblems(stageIds: [String], gateIds: [String]) -> [String] {
        var out: [String] = []
        let taken = Set(stageIds + gateIds + ["finish", "end"])
        let ids = requests.map(\.id) + writes.map(\.id) + stores.map(\.id)
        for d in Set(ids) where ids.filter({ $0 == d }).count > 1 { out.append("two request or write blocks share the name \(d)") }
        // LAB-2740: a data store names where it lives and what kind it is, and only stages read it.
        for st in stores {
            if st.path.trimmingCharacters(in: .whitespaces).isEmpty { out.append("store \(st.id) names no path (where it lives in the project)") }
            if !EndBlockPorts.storeKinds.contains(st.kind) { out.append("store \(st.id): kind \(st.kind) is not a store kind (\(EndBlockPorts.storeKinds.joined(separator: ", ")))") }
            for r in st.readBy where stage(r) == nil { out.append("store \(st.id) is read by \(r), which is not a stage") }
            if transitions.contains(where: { $0.from == st.id || $0.to == st.id }) { out.append("store \(st.id) is data, not a step: no transition goes into or out of it (list the stages that read it in read_by)") }
            for (n, d) in st.outputDecls.sorted(by: { $0.key < $1.key }) where !d.type.isRegistered && d.type != .any {
                out.append("store \(st.id): port \(n) is declared as \(d.type), which is not a port type")
            }
        }
        for id in ids {
            if !Self.validStageId(id.replacingOccurrences(of: "-", with: "_")) {
                out.append("block id \"\(id)\": lower-case letters, digits, _ and - (starting with a letter)")
            }
            if taken.contains(id) { out.append("\(id) is a request or write and also a stage, a gate, finish or end; rename one") }
        }
        for r in requests {
            if !Self.requestSources.contains(r.from) { out.append("request \(r.id): work cannot come from \(r.from) (one of \(Self.requestSources.joined(separator: ", ")))") }
            if !transitions.contains(where: { $0.from == r.id }) { out.append("request \(r.id) leads nowhere (add a transition from it to the first stage)") }
            for (n, d) in r.outputDecls.sorted(by: { $0.key < $1.key }) where !d.type.isRegistered {
                out.append("request \(r.id): port \(n) is declared as \(d.type), which is not a port type")
            }
        }
        for w in writes {
            if w.system.trimmingCharacters(in: .whitespaces).isEmpty && (w.route?.systems.isEmpty ?? true) { out.append("write \(w.id) names no system (a stand-in or connector id)") }
            if let r = w.route {
                if r.by.trimmingCharacters(in: .whitespaces).isEmpty { out.append("write \(w.id): route needs `by` (where the value is read, e.g. attachments.0.doc_type)") }
                if r.systems.isEmpty { out.append("write \(w.id): route lists no systems (value: system)") }
                for (v, sys) in r.systems where sys.trimmingCharacters(in: .whitespaces).isEmpty { out.append("write \(w.id): route \(v) names no system") }
            }
            if w.key.trimmingCharacters(in: .whitespaces).isEmpty {
                out.append("write \(w.id) has no idempotency key (key), so a retry could write twice")
            }
            for f in w.fields where f.name.trimmingCharacters(in: .whitespaces).isEmpty || f.from.trimmingCharacters(in: .whitespaces).isEmpty {
                out.append("write \(w.id): every field needs a name and where its value comes from")
            }
            if let a = w.after {
                if let (g, ans) = w.afterGateAnswer {
                    if let gate = gate(g) {
                        if !gate.answers.contains(ans) { out.append("write \(w.id) comes after \(a), but \(g) has no answer \(ans) (\(gate.answers.joined(separator: ", ")))") }
                    } else { out.append("write \(w.id) comes after \(a), but \(g) is not a gate") }
                } else if stage(a) == nil { out.append("write \(w.id) comes after \(a), which is not a stage or a gate's answer (gate.answer)") }
            }
            if !transitions.contains(where: { $0.from == w.id }) { out.append("write \(w.id) leads nowhere (add a transition from it to finish or end)") }
            for (n, d) in (w.inputDecls.sorted(by: { $0.key < $1.key }) + w.outputDecls.sorted(by: { $0.key < $1.key })) where !d.type.isRegistered {
                out.append("write \(w.id): port \(n) is declared as \(d.type), which is not a port type")
            }
        }
        return out
    }

    /// What is wrong with one condition (and its sub-conditions), read against the stage (or gate) it leaves.
    func conditionProblems(_ c: TransitionCondition, at: String, from: RecipeStageV2, answers: Set<String>) -> [String] {
        var out: [String] = []
        if format >= 3 {
            for k in c.allUnknownKeys { out.append("\(at): `\(k)` is not a condition (format 3 reads output, equals, in, not_in, at_least, at_most, present, verdict, rounds_left, budget_left, gate_answer, all, any)") }
        }
        if let o = c.output {
            if !from.outputs.contains(o) { out.append("\(at) reads \(o), which \(from.id) does not output") }
            if !c.testsOutput { out.append("\(at) names \(o) but not what it must be (equals, in, not_in, at_least, at_most or present)") }
            if let declared = from.values(of: o) {
                let used = [c.equals].compactMap { $0 } + (c.in ?? []) + (c.notIn ?? [])
                for v in used where !declared.contains(where: { $0.lowercased() == v.lowercased() }) {
                    out.append("\(at): \(o) is never \(v) (\(from.id) declares \(declared.joined(separator: ", ")))")
                }
            }
        } else if c.testsOutput {
            out.append("\(at) tests a value but names no output")
        }
        if c.in?.isEmpty == true || c.notIn?.isEmpty == true { out.append("\(at): an empty list of values") }
        if let v = c.verdict {
            if !["PASS", "FAIL"].contains(v.uppercased()) { out.append("\(at): verdict must be PASS or FAIL") }
            if !from.givesVerdict { out.append("\(at) reads a verdict, but \(from.id) does not output one") }
        }
        if let a = c.gateAnswer, !answers.contains(a) { out.append("\(at): no gate has the answer \(a)") }
        for (k, subs) in [("all", c.all), ("any", c.any)] {
            guard let subs else { continue }
            if subs.isEmpty { out.append("\(at): `\(k)` lists no condition") }
            for sub in subs { out += conditionProblems(sub, at: at, from: from, answers: answers) }
        }
        return out
    }
}

// MARK: - From a v1 recipe (the pattern as a preset)

extension RecipeV2 {
    /// The v2 recipe a v1 recipe stands for: its pattern expanded into stages and transitions. Running it gives the same
    /// steps in the same order as the v1 runner.
    public static func from(_ v1: AgentRecipe) -> RecipeV2 {
        let roles = v1.roles.map { r -> RecipeRoleV2 in
            let other = v1.pattern.mustDiffer.first { $0.1 == r.name }?.0
            return RecipeRoleV2(id: r.name, agent: r.agent.rawValue, model: r.model, does: r.does, writes: r.writes, independentOf: other)
        }
        let verdictOut = ["handoff", "verdict"], plain = ["handoff"]
        var stages: [RecipeStageV2] = [], trans: [RecipeTransitionV2] = []
        var onFail: String?
        switch v1.pattern {
        case .makerChecker, .loopUntilCheck:
            let make = v1.pattern == .makerChecker ? "maker" : "builder"
            stages = [RecipeStageV2(id: make, role: make, inputs: ["task", "checker.reasons"], outputs: plain),
                      RecipeStageV2(id: "checker", role: "checker", inputs: ["handoff"], outputs: verdictOut)]
            trans = [RecipeTransitionV2(from: make, to: "checker"),
                     RecipeTransitionV2(from: "checker", to: make, when: TransitionCondition(verdict: "FAIL", roundsLeft: true), says: "Send back with the checker's reasons."),
                     RecipeTransitionV2(from: "checker", to: "end", when: TransitionCondition(verdict: "FAIL", roundsLeft: false), says: "Checker said FAIL with no rounds left."),
                     RecipeTransitionV2(from: "checker", to: "finish", when: TransitionCondition(verdict: "PASS"))]
            onFail = make
        case .pipeline:
            stages = [RecipeStageV2(id: "planner", role: "planner", inputs: ["task"], outputs: plain),
                      RecipeStageV2(id: "builder", role: "builder", inputs: ["handoff"], outputs: plain),
                      RecipeStageV2(id: "tester", role: "tester", inputs: ["handoff"], outputs: verdictOut),
                      RecipeStageV2(id: "writer", role: "writer", inputs: ["handoff"], outputs: plain)]
            trans = [RecipeTransitionV2(from: "planner", to: "builder"), RecipeTransitionV2(from: "builder", to: "tester"),
                     RecipeTransitionV2(from: "tester", to: "writer", when: TransitionCondition(verdict: "PASS")),
                     RecipeTransitionV2(from: "tester", to: "end", when: TransitionCondition(verdict: "FAIL"), says: "The tester said FAIL."),
                     RecipeTransitionV2(from: "writer", to: "finish")]
        case .twoAnswersJudge:
            stages = [RecipeStageV2(id: "first", role: "first", inputs: ["task"], outputs: plain),
                      RecipeStageV2(id: "second", role: "second", inputs: ["task"], outputs: plain),
                      RecipeStageV2(id: "judge", role: "judge", inputs: ["first.handoff", "second.handoff"], outputs: verdictOut + ["pick"], waitsFor: ["first", "second"])]
            trans = [RecipeTransitionV2(from: "first", to: "judge"), RecipeTransitionV2(from: "second", to: "judge"),
                     RecipeTransitionV2(from: "judge", to: "finish", when: TransitionCondition(verdict: "PASS")),
                     RecipeTransitionV2(from: "judge", to: "end", when: TransitionCondition(verdict: "FAIL"), says: "The judge said FAIL.")]
        case .fanOutMerge:
            stages = [RecipeStageV2(id: "splitter", role: "splitter", inputs: ["task"], outputs: ["handoff", "parts"]),
                      RecipeStageV2(id: "worker", role: "worker", inputs: ["part"], outputs: plain, fanOut: true),
                      RecipeStageV2(id: "merger", role: "merger", inputs: ["worker.handoff"], outputs: plain, waitsFor: ["worker"])]
            trans = [RecipeTransitionV2(from: "splitter", to: "worker", when: TransitionCondition(output: "parts", present: true)),
                     RecipeTransitionV2(from: "splitter", to: "end", when: TransitionCondition(output: "parts", present: false), says: "The splitter wrote no usable parts."),
                     RecipeTransitionV2(from: "worker", to: "merger"), RecipeTransitionV2(from: "merger", to: "finish")]
        }
        return RecipeV2(id: v1.id, name: v1.name, summary: v1.summary, version: 1, kind: .builder, pattern: v1.pattern,
                        roles: roles, stages: stages, transitions: trans, finishCheck: v1.finishLine.check,
                        finishResult: v1.finishLine.result, finishOnFail: v1.pattern == .loopUntilCheck || v1.pattern == .makerChecker ? onFail : nil,
                        budget: v1.budget, builtIn: v1.builtIn)
    }
}

// MARK: - The transition engine (code decides; `says` is only text)

/// Where a v2 run is: what each stage produced, the verdicts, the round, gate answers and the money and time spent.
public struct RecipeRunState: Codable, Equatable, Sendable {
    /// Stages finished, in order, with repeats (a send-back runs a stage again).
    public var completed: [String] = []
    /// "<stage>.<output>" → value.
    public var outputs: [String: String] = [:]
    /// Stage → PASS or FAIL (the newest).
    public var verdicts: [String: String] = [:]
    /// Stage → the reasons its newest verdict gave.
    public var reasons: [String: [String]] = [:]
    public var round: Int = 1
    public var sendBacks: Int = 0
    /// Gate → the answer given.
    public var gateAnswers: [String: String] = [:]
    /// The gate answered last (a `gate_answer` condition on a stage's transition reads it).
    public var lastGate: String?
    /// Stages started and not finished yet.
    public var active: [String] = []
    /// Stages a transition asked for that still wait for others (`waits_for`).
    public var pending: [String] = []
    public var minutes: Double = 0
    public var dollars: Double = 0

    public init() {}

    public func times(_ stage: String) -> Int { completed.filter { $0 == stage }.count }
}

public enum TransitionEngine {
    public enum Next: Equatable, Sendable {
        /// Start these stages now.
        case start([String])
        /// Pause until a person answers this gate.
        case gate(String)
        /// Every stage is done: run the finish line.
        case finish
        /// The run ends here, with the reason.
        case end(String)
        /// Nothing to do yet (another stage is still running, or a join waits).
        case wait
    }

    /// The stages a run starts with.
    public static func start(_ r: RecipeV2, state: inout RecipeRunState) -> Next {
        let e = r.entryStages
        // A stage that waits for others starts only when they are done.
        let ready = e.filter { (r.stage($0)?.waitsFor ?? []).isEmpty }
        state.active = ready
        return ready.isEmpty ? .end("no stage can start") : .start(ready)
    }

    /// Over the budget, in plain words (nil = within it).
    public static func overBudget(_ r: RecipeV2, _ s: RecipeRunState) -> String? {
        if s.minutes > Double(r.budget.minutes) { return "Out of budget: \(r.budget.minutes) minutes spent; the run stopped." }
        if s.dollars > r.budget.dollars { return String(format: "Out of budget: $%.2f of $%.0f spent; the run stopped.", s.dollars, r.budget.dollars) }
        return nil
    }

    /// Does a condition hold for the stage (or gate) the run is leaving? Every part that is set must hold; values
    /// compare case-insensitively; an output is present when it was written and is not empty.
    public static func holds(_ c: TransitionCondition, from stage: String, recipe r: RecipeV2, state s: RecipeRunState) -> Bool {
        if let o = c.output {
            let v = s.outputs["\(stage).\(o)"]?.trimmingCharacters(in: .whitespacesAndNewlines)
            let has = !(v ?? "").isEmpty
            let low = (v ?? "").lowercased()
            if let p = c.present, p != has { return false }
            if let e = c.equals, low != e.lowercased() { return false }
            if let vs = c.in, !vs.contains(where: { $0.lowercased() == low }) { return false }
            if let vs = c.notIn, vs.contains(where: { $0.lowercased() == low }) { return false }
            if c.atLeast != nil || c.atMost != nil {
                guard let n = v.flatMap(Double.init) else { return false }
                if let m = c.atLeast, n < m { return false }
                if let m = c.atMost, n > m { return false }
            }
        }
        if let want = c.verdict, (s.verdicts[stage] ?? "").uppercased() != want.uppercased() { return false }
        if let left = c.roundsLeft, (s.round < r.budget.rounds) != left { return false }
        if let left = c.budgetLeft, (overBudget(r, s) == nil) != left { return false }
        if let a = c.gateAnswer {
            let gate = r.gate(stage) != nil ? stage : s.lastGate
            guard let g = gate, (s.gateAnswers[g] ?? "").lowercased() == a.lowercased() else { return false }
        }
        if let cs = c.all, !cs.allSatisfy({ holds($0, from: stage, recipe: r, state: s) }) { return false }
        if let cs = c.any, !cs.contains(where: { holds($0, from: stage, recipe: r, state: s) }) { return false }
        return true
    }

    /// A stage finished (its outputs and verdict already in `state`): where the run goes next.
    public static func after(_ r: RecipeV2, state s: inout RecipeRunState, finished stage: String) -> Next {
        s.completed.append(stage)
        s.active.removeAll { $0 == stage }
        if let why = overBudget(r, s) { return .end(why) }
        let outgoing = r.transitions.filter { $0.from == stage }
        guard let t = outgoing.first(where: { holds($0.when, from: stage, recipe: r, state: s) }) else {
            if outgoing.isEmpty && (!s.active.isEmpty || !s.pending.isEmpty) { return releasePending(r, &s) ?? .wait }
            if let v = s.verdicts[stage], v.uppercased() == "FAIL" {
                return .end("\(stage) said FAIL: " + (s.reasons[stage] ?? []).joined(separator: "; "))
            }
            return .end("No transition from \(stage) applies (its outputs: \((r.stage(stage)?.outputs ?? r.write(stage)?.outputs)?.joined(separator: ", ") ?? "none")).")
        }
        return go(r, state: &s, to: t.to, from: stage, says: t.says)
    }

    /// A person answered a gate.
    public static func answer(_ r: RecipeV2, state s: inout RecipeRunState, gate id: String, answer: String) -> Next {
        guard let g = r.gate(id) else { return .end("The gate \(id) is not in the recipe.") }
        guard g.answers.contains(answer) else { return .end("\(answer) is not an answer to \(id) (\(g.answers.joined(separator: ", ")))") }
        s.gateAnswers[id] = answer
        s.lastGate = id
        if let to = g.target(of: answer) { return go(r, state: &s, to: to, from: id, says: "\(g.asks) answered \(answer)") }
        // No `on_<answer>`: a transition from the gate whose condition holds (e.g. `gate_answer: approve`).
        if let t = r.transitions.first(where: { $0.from == id && holds($0.when, from: id, recipe: r, state: s) }) {
            return go(r, state: &s, to: t.to, from: id, says: t.says ?? "\(g.asks) answered \(answer)")
        }
        return .end("The gate \(id) says nothing about \(answer).")
    }

    /// A gate waited too long: remind (stay), end, or go on to a stage.
    public static func timedOut(_ r: RecipeV2, state s: inout RecipeRunState, gate id: String, since: Date, now: Date = Date()) -> Next? {
        guard let g = r.gate(id), let secs = RecipeV2.seconds(g.timeoutAfter), now.timeIntervalSince(since) >= secs else { return nil }
        switch g.timeoutThen ?? "remind" {
        case "remind": return .gate(id)
        case "end": return .end("Nobody answered \(id) in \(g.timeoutAfter!).")
        case let to: return go(r, state: &s, to: to, from: id, says: "timed out")
        }
    }

    /// The finish line failed: back to `finishOnFail` while rounds are left, else the end.
    public static func finishFailed(_ r: RecipeV2, state s: inout RecipeRunState, reason: String) -> Next {
        guard let to = r.finishOnFail, s.round < r.budget.rounds else { return .end(reason) }
        s.reasons["finish"] = [reason]
        return go(r, state: &s, to: to, from: "finish", says: reason)
    }

    static func go(_ r: RecipeV2, state s: inout RecipeRunState, to: String, from: String, says: String?) -> Next {
        switch to {
        case "finish":
            return s.active.isEmpty && s.pending.isEmpty ? .finish : .wait
        case "end":
            let why = (s.reasons[from] ?? []).joined(separator: "; ")
            return .end([says ?? "Ended at \(from).", why].filter { !$0.isEmpty }.joined(separator: " "))
        default:
            if r.gate(to) != nil { return .gate(to) }
            // LAB-2683: a write block is not a step a part plays: the run hands it to the outbox (Trials' stand-ins record
            // it) and goes on along its own transitions; its `result` reads ok.
            if r.write(to) != nil {
                s.outputs["\(to).result"] = "ok"
                return after(r, state: &s, finished: to)
            }
            guard let st = r.stage(to) else { return .end("\(to) is not a stage.") }
            if s.completed.contains(to) && !st.waitsFor.contains(from) && s.times(to) >= s.round {
                // Sent back: a new round.
                s.round += 1; s.sendBacks += 1
            }
            if !st.waitsFor.isEmpty && !st.waitsFor.allSatisfy({ w in s.times(w) >= max(1, s.times(to) + 1) }) {
                if !s.pending.contains(to) { s.pending.append(to) }
                return .wait
            }
            s.pending.removeAll { $0 == to }
            s.active.append(to)
            return .start([to])
        }
    }

    /// A join whose stages are now all done.
    static func releasePending(_ r: RecipeV2, _ s: inout RecipeRunState) -> Next? {
        for p in s.pending {
            guard let st = r.stage(p), st.waitsFor.allSatisfy({ s.times($0) >= s.times(p) + 1 }) else { continue }
            s.pending.removeAll { $0 == p }; s.active.append(p)
            return .start([p])
        }
        return nil
    }
}

// MARK: - Steps for the objectives engine (builder recipes)

public enum RecipeV2Compiler {
    public static func stepId(_ stage: String, run: Int) -> String { run <= 1 ? stage : "\(stage)-\(run)" }

    /// The stage a step id stands for (`build-2` → `build`).
    public static func stage(ofStep id: String) -> String {
        guard let dash = id.lastIndex(of: "-"), Int(id[id.index(after: dash)...]) != nil else { return id }
        return String(id[..<dash])
    }

    /// Why a recipe cannot run as sessions on this Mac (plus the recipe's own problems).
    public static func problems(_ r: RecipeV2, task: FactoryTask, unavailable: Set<AgentKind> = []) -> [String] {
        var out = r.problems
        if r.kind == .system { out.append("a system recipe runs on the emulator or a runtime, not as sessions; rehearse it in the Emulator") }
        if task.title.trimmingCharacters(in: .whitespaces).isEmpty { out.append("the task has no title") }
        for role in r.roles { if let k = role.agentKind, unavailable.contains(k) {
            out.append("role \(role.id) uses \(k.displayName), which is not signed in on this Mac; sign it in or edit the recipe")
        } }
        return out
    }

    /// The step for one stage's `n`-th run.
    public static func step(_ r: RecipeV2, stage: String, n: Int, task: FactoryTask, worktree: String, runDir: String,
                            after: [String], state: RecipeRunState) -> PlanStep? {
        guard let st = r.stage(stage), let role = r.player(of: st) else { return nil }
        let id = stepId(stage, run: n)
        let reads = after.map { "\(runDir)/\($0).handoff.md" }
        let kind = st.givesVerdict ? "review" : (role.writes.isEmpty ? "research" : "code")
        return PlanStep(id: id, title: "\(stage.replacingOccurrences(of: "_", with: " ").capitalized)\(n > 1 ? " (round \(n))" : "")",
                        kind: kind, agent: role.agentKind?.rawValue ?? role.agent ?? "claude", account: nil, model: role.model,
                        depends: after.isEmpty ? nil : after, done_when: role.does, cost: nil, skill: nil, repo: worktree,
                        prompt: prompt(r, stage: st, role: role, stepId: id, task: task, worktree: worktree, runDir: runDir,
                                       reads: reads, n: n, state: state))
    }

    static func prompt(_ r: RecipeV2, stage st: RecipeStageV2, role: RecipeRoleV2, stepId: String, task: FactoryTask, worktree: String,
                       runDir: String, reads: [String], n: Int, state: RecipeRunState) -> String {
        var out = ["You are the \(role.id) on a One Roof Factory crew: recipe \"\(r.name)\" (version \(r.version)), stage \(st.id)."]
        if let d = role.does { out.append("Your job: \(d)") }
        out.append("Task: \(task.label)")
        if !task.details.isEmpty { out.append("Details:\n\(task.details)") }
        out.append("Done when: \(task.doneWhen.isEmpty ? "the finish line check passes" : task.doneWhen)")
        if !r.finishCheck.isEmpty { out.append("Finish line (One Roof runs it after the crew): `\(r.finishCheck)` in the worktree.") }
        if let p = st.procedure { out.append("Follow the procedure in \(p).") }
        if !st.inputs.isEmpty {
            var lines = st.inputs.map { "- \($0)" + (state.outputs[$0].map { ": \($0)" } ?? "") }
            for i in st.inputs where i.hasSuffix(".reasons") || i == "last_verdict.reasons" {
                let src = i.split(separator: ".").first.map(String.init) ?? ""
                if let rs = state.reasons[src] ?? state.reasons.values.first, !rs.isEmpty { lines.append(contentsOf: rs.map { "  - \($0)" }) }
            }
            out.append("Your inputs:\n" + lines.joined(separator: "\n"))
        }
        out.append("Work only in the worktree \(worktree)."
                   + (role.writes.isEmpty ? " You are read only: do not change any file except your handoff, outputs and verdict." : " Commit your changes there with a clear message."))
        if !reads.isEmpty { out.append("Read first, the handoff(s) before you:\n" + reads.map { "- \($0)" }.joined(separator: "\n")) }
        if n > 1, let back = state.reasons.values.first(where: { !$0.isEmpty }) {
            out.append("This is round \(n). The last check did not pass. Fix these, and nothing else:\n" + back.map { "- \($0)" }.joined(separator: "\n"))
        }
        let declared = st.outputs.filter { !["handoff", "verdict", "parts"].contains($0) }
        if !declared.isEmpty {
            out.append("Write your outputs to \(runDir)/\(stepId).outputs.json as one JSON object with exactly these keys: "
                       + declared.map { "\"\($0)\"" }.joined(separator: ", ") + ". Short string values; One Roof's code reads them to decide where the work goes next.")
        }
        if st.outputs.contains("parts") {
            out.append("Split the task into parts that touch different files. Write them to \(runDir)/parts.json as a JSON list: [{\"id\": \"p1\", \"title\": \"…\", \"ask\": \"what to do\", \"files\": [\"path\", …]}, …]. At most \(FanOut.maxParts) parts.")
        }
        if r.handoff == "required" || st.outputs.contains("handoff") {
            out.append("When you finish, write the handoff for the next stage to \(runDir)/\(stepId).handoff.md with exactly these four headings: "
                       + Handoff.sections.map { "`## \($0)`" }.joined(separator: ", ") + ". Write `none` where there is nothing.")
        }
        if st.givesVerdict {
            out.append("Then write your verdict to \(runDir)/\(stepId).verdict: a line `VERDICT: PASS` or `VERDICT: FAIL`, then one `- reason` line per point, each citing evidence. FAIL only for a real defect against the task.")
        }
        return out.joined(separator: "\n\n")
    }

    /// The outputs a finished step wrote (`<runDir>/<step>.outputs.json`), as strings.
    public static func readOutputs(runDir: String, step: String) -> [String: String] {
        guard let d = FileManager.default.contents(atPath: "\(runDir)/\(step).outputs.json"),
              let v = try? JSONValue(data: d) else { return [:] }
        return v.object.compactMapValues { x in
            switch x {
            case .string(let s): return s
            case .number(let n): return n == n.rounded() ? String(Int(n)) : String(n)
            case .bool(let b): return b ? "true" : "false"
            case .null: return nil
            default: return x.text
            }
        }
    }
}

// MARK: - Reading and writing (JSON and the YAML subset)

extension RecipeV2 {
    public enum ParseError: Error, LocalizedError, Equatable {
        case notARecipe(String)
        public var errorDescription: String? { if case .notARecipe(let s) = self { return s }; return nil }
    }

    /// From JSON or YAML text.
    public static func parse(_ text: String) throws -> RecipeV2 {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let tree: JSONValue
        if trimmed.hasPrefix("{") {
            guard let v = try? JSONValue(data: Data(trimmed.utf8)) else { throw ParseError.notARecipe("the JSON cannot be read") }
            tree = v
        } else {
            tree = try RecipeYAML.parse(text)
        }
        var r = try from(tree: tree)
        r.source = RecipeSourceText(text)
        return r
    }

    /// Is this file a v2 recipe (has stages) rather than v1?
    public static func isV2(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasPrefix("{") { return (try? JSONValue(data: Data(t.utf8)))?["stages"] != nil }
        return t.split(separator: "\n").contains { $0.hasPrefix("stages:") }
    }

    static func strings(_ v: JSONValue?) -> [String] {
        guard let v else { return [] }
        if case .string(let s) = v { return [s] }
        return v.array.compactMap { $0.string ?? $0["name"]?.string ?? ($0.double.map { String($0) }) }
    }

    /// Format v3 port entries: `{"name": …, "type": …, "values": […]}` items of a stage's `inputs` / `outputs`, by name
    /// (plain names declare nothing).
    static func portDecls(_ v: JSONValue?) -> [String: PortDecl] {
        var out: [String: PortDecl] = [:]
        for item in v?.array ?? [] {
            guard let n = item["name"]?.string, let t = item["type"]?.string else { continue }
            out[n] = PortDecl(PortType(t), values: item["values"].map(strings))
        }
        return out
    }

    /// A stage's port list as the file writes it: plain names, or `{name, type, values}` for a declared port.
    static func portList(_ names: [String], _ decls: [String: PortDecl]) -> JSONValue {
        .array(names.map { n in
            guard let d = decls[n] else { return .string(n) }
            var o: [String: JSONValue] = ["name": .string(n), "type": .string(d.type.rawValue)]
            if let vs = d.values { o["values"] = .array(vs.map { .string($0) }) }
            return .object(o)
        })
    }

    static func bool(_ v: JSONValue?) -> Bool? {
        guard let v else { return nil }
        if let b = v.bool { return b }
        if let s = v.string?.lowercased() { return s == "true" || s == "yes" ? true : s == "false" || s == "no" ? false : nil }
        return nil
    }

    public static func from(tree t: JSONValue) throws -> RecipeV2 {
        guard case .object = t else { throw ParseError.notARecipe("a recipe is a map of keys") }
        guard let id = (t["recipe"] ?? t["id"])?.string else { throw ParseError.notARecipe("no `recipe:` id") }
        guard let stagesV = t["stages"] else { throw ParseError.notARecipe("no stages (a v1 recipe? load it with AgentRecipes)") }
        let format = t["format"]?.double.map { Int($0) } ?? 2
        guard format <= formatVersion else {
            throw ParseError.notARecipe("written in recipe format \(format) by a newer One Roof (this one reads \(readableFormats.lowerBound)–\(readableFormats.upperBound)); update One Roof to use it")
        }

        func role(_ id: String, _ v: JSONValue) -> RecipeRoleV2 {
            RecipeRoleV2(id: id, by: RecipeRoleV2.By(rawValue: v["by"]?.string ?? "model") ?? .model, agent: v["agent"]?.string,
                         model: v["model"]?.string, does: v["does"]?.string, writes: strings(v["writes"]),
                         independentOf: v["independent_of"]?.string)
        }
        var roles: [RecipeRoleV2] = []
        if let rv = t["roles"] {
            if case .object(let o) = rv {
                // Keep the file's order where we can: JSON objects lose it, so sort by first appearance in stages, then name.
                let order = stagesV.array.compactMap { $0["role"]?.string }
                roles = o.keys.sorted { a, b in
                    let ia = order.firstIndex(of: a) ?? Int.max, ib = order.firstIndex(of: b) ?? Int.max
                    return ia != ib ? ia < ib : a < b
                }.map { role($0, o[$0]!) }
            } else {
                roles = rv.array.compactMap { v in v["id"]?.string.map { role($0, v) } }
            }
        }
        let stages = stagesV.array.compactMap { v -> RecipeStageV2? in
            guard let sid = v["id"]?.string else { return nil }
            return RecipeStageV2(id: sid, role: v["role"]?.string, group: v["group"]?.string, inputs: strings(v["inputs"]),
                                 outputs: strings(v["outputs"]), procedure: v["procedure"]?.string,
                                 waitsFor: strings(v["waits_for"]), fanOut: bool(v["fan_out"]) ?? false,
                                 inputDecls: portDecls(v["inputs"]), outputDecls: portDecls(v["outputs"]))
        }
        var groups: [RecipeGroupV2] = []
        if let gv = t["groups"] {
            if case .object(let o) = gv {
                groups = o.keys.sorted().map { RecipeGroupV2(id: $0, stages: strings(o[$0]!["stages"]), role: o[$0]!["role"]?.string, extra: RecipeGroupV2.extra(o[$0]!)) }
            } else {
                groups = gv.array.compactMap { v in v["id"]?.string.map { RecipeGroupV2(id: $0, stages: strings(v["stages"]), role: v["role"]?.string, extra: RecipeGroupV2.extra(v)) } }
            }
        }
        let transitions = (t["transitions"]?.array ?? []).compactMap { v -> RecipeTransitionV2? in
            guard let from = v["from"]?.string, let to = v["to"]?.string else { return nil }
            return RecipeTransitionV2(id: v["id"]?.string ?? "", from: from, to: to, when: TransitionCondition.from(v["when"]), says: v["says"]?.string)
        }
        let gates = (t["gates"]?.array ?? []).compactMap { v -> RecipeGateV2? in
            guard let gid = v["id"]?.string else { return nil }
            var on: [String: String] = [:]
            for (k, x) in v.object where k.hasPrefix("on_") { if let s = x.string { on[String(k.dropFirst(3))] = s } }
            return RecipeGateV2(id: gid, asks: v["asks"]?.string ?? "owner", shows: strings(v["shows"]),
                                answers: strings(v["answers"]).isEmpty ? ["approve"] : strings(v["answers"]), on: on,
                                next: v["next"]?.string, timeoutAfter: v["timeout"]?["after"]?.string, timeoutThen: v["timeout"]?["then"]?.string,
                                timeoutReminders: v["timeout"]?["reminders"]?.double.map { Int($0) }, timeoutDeputy: v["timeout"]?["deputy"]?.string)
        }
        let f = t["finish_line"], b = t["budget"], rec = t["record"]
        let budget = RecipeBudget(minutes: Int(b?["minutes"]?.double ?? 60), dollars: b?["dollars"]?.double ?? 10,
                                  rounds: Int(b?["rounds"]?.double ?? 1), maxParallel: Int((b?["parallel"] ?? b?["max_parallel"])?.double ?? 1))
        var recipe = RecipeV2(id: id, name: t["name"]?.string ?? id, summary: t["summary"]?.string ?? "", version: Int(t["version"]?.double ?? 1),
                        kind: Kind(rawValue: t["kind"]?.string ?? "builder") ?? .builder,
                        pattern: t["pattern"]?.string.flatMap(RecipePattern.init(fileName:)), lead: t["lead"]?.string,
                        sources: t["sources"] == nil ? ["linear", "typed-ask"] : strings(t["sources"]),
                        roles: roles, stages: stages, groups: groups, transitions: transitions, gates: gates,
                        finishCheck: f?["check"]?.string ?? "", finishTimeout: f?["timeout"]?.string ?? "15m",
                        finishResult: f?["result"]?.string ?? "qa", finishOnFail: f?["on_fail"]?.string,
                        budget: budget, recordTo: rec?["to"]?.string ?? "agents", handoff: rec?["handoff"]?.string ?? "required",
                        rehearse: t["rehearse"]?.string, format: format)
        // LAB-2683: request and write blocks (absent keys = none; ports default as `EndBlockPorts` says).
        recipe.requests = (t["requests"]?.array ?? []).compactMap { v -> RecipeRequestV2? in
            guard let rid = v["id"]?.string else { return nil }
            return RecipeRequestV2(id: rid, from: v["from"]?.string ?? "intake", outputs: v["outputs"].map(strings),
                                   outputDecls: v["outputs"].map(portDecls), says: v["says"]?.string)
        }
        recipe.stores = (t["stores"]?.array ?? []).compactMap { v -> RecipeStoreV2? in
            guard let sid = v["id"]?.string else { return nil }
            return RecipeStoreV2(id: sid, kind: v["kind"]?.string ?? "register", path: v["path"]?.string ?? "", outputs: v["outputs"].map(strings),
                                 outputDecls: v["outputs"].map(portDecls), readBy: strings(v["read_by"]), says: v["says"]?.string)
        }
        recipe.writes = (t["writes"]?.array ?? []).compactMap { v -> RecipeWriteV2? in
            guard let wid = v["id"]?.string else { return nil }
            return RecipeWriteV2(id: wid, system: v["system"]?.string ?? "", inputs: v["inputs"].map(strings), inputDecls: v["inputs"].map(portDecls),
                                 outputs: v["outputs"].map(strings), outputDecls: v["outputs"].map(portDecls),
                                 fields: writeFields(v["fields"]), key: v["key"]?.string ?? "", after: v["after"]?.string, says: v["says"]?.string,
                                 route: RecipeWriteRoute.from(v["route"]))
        }
        return recipe
    }

    /// A write's `fields`: a map `{name: source}` (in file order where the reader kept it), or a list of `{name, from}`.
    static func writeFields(_ v: JSONValue?) -> [RecipeWriteField] {
        guard let v else { return [] }
        if case .object(let o) = v { return o.keys.sorted().map { RecipeWriteField($0, o[$0]?.string ?? "") } }
        return v.array.compactMap { f in f["name"]?.string.map { RecipeWriteField($0, f["from"]?.string ?? "") } }
    }

    /// The recipe as a JSON tree in the file format (keys as in § 9.2).
    public var tree: JSONValue {
        func s(_ x: String?) -> JSONValue? { x.map { .string($0) } }
        func arr(_ xs: [String]) -> JSONValue { .array(xs.map { .string($0) }) }
        func obj(_ pairs: [(String, JSONValue?)]) -> JSONValue {
            var o: [String: JSONValue] = [:]
            for (k, v) in pairs { if let v { o[k] = v } }
            return .object(o)
        }
        var roleObj: [String: JSONValue] = [:]
        for r in roles {
            roleObj[r.id] = obj([("by", .string(r.by.rawValue)), ("agent", s(r.agent)), ("model", s(r.model)), ("does", s(r.does)),
                                 ("writes", r.writes.isEmpty ? nil : arr(r.writes)), ("independent_of", s(r.independentOf))])
        }
        let stagesT = JSONValue.array(stages.map { st in
            obj([("id", .string(st.id)), ("role", s(st.role)), ("group", s(st.group)), ("inputs", st.inputs.isEmpty ? nil : Self.portList(st.inputs, st.inputDecls)),
                 ("outputs", st.outputs.isEmpty ? nil : Self.portList(st.outputs, st.outputDecls)), ("procedure", s(st.procedure)),
                 ("waits_for", st.waitsFor.isEmpty ? nil : arr(st.waitsFor)), ("fan_out", st.fanOut ? .bool(true) : nil)])
        })
        let transT = JSONValue.array(RecipeTransitionV2.withIds(transitions).map { t in
            obj([("id", .string(t.id)), ("from", .string(t.from)), ("to", .string(t.to)), ("when", t.when.isAlways ? nil : t.when.json), ("says", s(t.says))])
        })
        let gatesT = JSONValue.array(gates.map { g in
            var pairs: [(String, JSONValue?)] = [("id", .string(g.id)), ("asks", .string(g.asks)), ("shows", g.shows.isEmpty ? nil : arr(g.shows)),
                                                 ("answers", arr(g.answers)), ("next", s(g.next))]
            for (k, v) in g.on { pairs.append(("on_\(k)", .string(v))) }
            if g.timeoutAfter != nil || g.timeoutThen != nil || g.timeoutReminders != nil || g.timeoutDeputy != nil {
                pairs.append(("timeout", obj([("after", s(g.timeoutAfter)), ("then", s(g.timeoutThen)),
                                              ("reminders", g.timeoutReminders.map { .number(Double($0)) }), ("deputy", s(g.timeoutDeputy))])))
            }
            return obj(pairs)
        })
        return obj([("recipe", .string(id)), ("format", .number(Double(Self.formatVersion))), ("name", .string(name)), ("summary", summary.isEmpty ? nil : .string(summary)),
                    ("version", .number(Double(version))), ("kind", .string(kind.rawValue)), ("pattern", s(pattern?.fileName)),
                    ("lead", s(lead)), ("sources", arr(sources)), ("roles", .object(roleObj)), ("stages", stagesT),
                    ("groups", groups.isEmpty ? nil : .object(Dictionary(uniqueKeysWithValues: groups.map { g in (g.id, obj([("stages", arr(g.stages)), ("role", s(g.role))] + g.extra.sorted { $0.key < $1.key }.map { ($0.key, Optional($0.value)) })) }))),
                    ("transitions", transT), ("gates", gates.isEmpty ? nil : gatesT),
                    ("finish_line", obj([("check", .string(finishCheck)), ("timeout", .string(finishTimeout)), ("result", .string(finishResult)), ("on_fail", s(finishOnFail))])),
                    ("budget", obj([("minutes", .number(Double(budget.minutes))), ("dollars", .number(budget.dollars)),
                                    ("rounds", .number(Double(budget.rounds))), ("parallel", .number(Double(budget.maxParallel)))])),
                    ("record", obj([("to", .string(recordTo)), ("handoff", .string(handoff))])), ("rehearse", s(rehearse)),
                    ("requests", requests.isEmpty ? nil : .array(requests.map(Self.requestTree))),
                    ("stores", stores.isEmpty ? nil : .array(stores.map(Self.storeTree))),
                    ("writes", writes.isEmpty ? nil : .array(writes.map(Self.writeTree)))])
    }

    /// A request block as the file writes it; default ports are left out.
    static func requestTree(_ r: RecipeRequestV2) -> JSONValue {
        var o: [String: JSONValue] = ["id": .string(r.id), "from": .string(r.from)]
        if !EndBlockPorts.isDefault(r.outputs, r.outputDecls, EndBlockPorts.requestOutputs) { o["outputs"] = portList(r.outputs, r.outputDecls) }
        if let x = r.says { o["says"] = .string(x) }
        return .object(o)
    }

    /// LAB-2740: a data store as the file writes it; default ports are left out.
    static func storeTree(_ st: RecipeStoreV2) -> JSONValue {
        var o: [String: JSONValue] = ["id": .string(st.id), "kind": .string(st.kind), "path": .string(st.path)]
        if !EndBlockPorts.isDefault(st.outputs, st.outputDecls, EndBlockPorts.storeOutputs(st.kind)) { o["outputs"] = portList(st.outputs, st.outputDecls) }
        if !st.readBy.isEmpty { o["read_by"] = .array(st.readBy.map { .string($0) }) }
        if let x = st.says { o["says"] = .string(x) }
        return .object(o)
    }

    /// A write block as the file writes it; default ports are left out.
    static func writeTree(_ w: RecipeWriteV2) -> JSONValue {
        var o: [String: JSONValue] = ["id": .string(w.id), "key": .string(w.key)]
        // LAB-2795: a routed write with no fallback system leaves `system` out (the route names every system).
        if !w.system.isEmpty || w.route == nil { o["system"] = .string(w.system) }
        if !EndBlockPorts.isDefault(w.inputs, w.inputDecls, EndBlockPorts.writeInputs) { o["inputs"] = portList(w.inputs, w.inputDecls) }
        if !EndBlockPorts.isDefault(w.outputs, w.outputDecls, EndBlockPorts.writeOutputs) { o["outputs"] = portList(w.outputs, w.outputDecls) }
        if !w.fields.isEmpty { o["fields"] = .object(Dictionary(w.fields.map { ($0.name, JSONValue.string($0.from)) }, uniquingKeysWith: { a, _ in a })) }
        if let x = w.after { o["after"] = .string(x) }
        if let x = w.says { o["says"] = .string(x) }
        if let r = w.route { o["route"] = r.json }
        return .object(o)
    }

    /// Pretty JSON with sorted keys: the file you save in the recipes folder.
    public var json: String { tree.pretty }
}

extension RecipePattern {
    /// The name used in recipe files (`maker-checker`, `fan-out-merge` …).
    public var fileName: String {
        switch self {
        case .makerChecker: return "maker-checker"
        case .pipeline: return "pipeline"
        case .fanOutMerge: return "fan-out-merge"
        case .twoAnswersJudge: return "two-answers-judge"
        case .loopUntilCheck: return "loop-until-check"
        }
    }

    public init?(fileName: String) {
        guard let p = RecipePattern.allCases.first(where: { $0.fileName == fileName || $0.rawValue == fileName }) else { return nil }
        self = p
    }
}

/// The YAML subset recipe files use: block maps, block lists ("- "), inline `{a: b}` and `[a, b]`, quoted and plain
/// scalars, `#` comments. No anchors, no multi-line scalars. It reads into the ordered `DocNode` tree (LAB-2478 · V2
/// F0), which keeps key order, comments and each line as written so the canvas can save the file back; `parse` gives
/// the plain `JSONValue` the recipe reader uses.
enum RecipeYAML {
    struct Line {
        let indent: Int; let text: String; let number: Int
        /// The line as written, without its indentation (comment included).
        let raw: String
        /// Whole-line comments and blank lines (as "") just above it; its own `# …`.
        let comments: [String]; let trailing: String?
    }

    static func parse(_ text: String) throws -> JSONValue { try parseDocument(text).root.json }

    static func parseDocument(_ text: String) throws -> DocFile {
        var lines: [Line] = []
        var pending: [String] = []
        var parts = text.components(separatedBy: "\n")
        let endsWithNewline = text.hasSuffix("\n")
        if endsWithNewline { parts.removeLast() }
        for (i, raw) in parts.enumerated() {
            let noComment = stripComment(raw)
            let trimmed = noComment.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed == "---" { pending.append(raw.trimmingCharacters(in: .whitespaces)); continue }
            let indent = noComment.prefix { $0 == " " }.count
            let comment = String(raw.dropFirst(noComment.count)).trimmingCharacters(in: .whitespaces)
            lines.append(Line(indent: indent, text: trimmed, number: i + 1, raw: String(raw.dropFirst(indent)),
                              comments: pending, trailing: comment.isEmpty ? nil : comment))
            pending = []
        }
        var i = 0
        guard !lines.isEmpty else { return DocFile(root: .map([]), syntax: .yaml, ending: endsWithNewline ? "\n" : "", trailer: pending) }
        let root = try block(&lines, &i, indent: lines[0].indent)
        return DocFile(root: root, syntax: .yaml, ending: endsWithNewline ? "\n" : "", trailer: pending)
    }

    static func stripComment(_ s: String) -> String {
        var inQuote: Character?
        var prev: Character = " "
        for (n, c) in s.enumerated() {
            if let q = inQuote { if c == q { inQuote = nil } }
            else if c == "\"" || c == "'" { inQuote = c }
            else if c == "#" && (prev == " " || n == 0) { return String(s.prefix(n)) }
            prev = c
        }
        return s
    }

    static func block(_ lines: inout [Line], _ i: inout Int, indent: Int) throws -> DocNode {
        if lines[i].text.hasPrefix("- ") || lines[i].text == "-" {
            var out: [DocNode] = []
            while i < lines.count, lines[i].indent == indent, lines[i].text.hasPrefix("- ") || lines[i].text == "-" {
                let l = lines[i]
                let rest = l.text == "-" ? "" : String(l.text.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                let restRaw = l.text == "-" ? "" : String(l.raw.dropFirst(2).drop { $0 == " " })
                let itemIndent = indent + 2
                if rest.isEmpty {
                    i += 1
                    guard i < lines.count, lines[i].indent > indent else { out.append(DocNode(.scalar(.null), comments: l.comments, trailing: l.trailing)); continue }
                    var item = try block(&lines, &i, indent: lines[i].indent)
                    item.comments = l.comments; item.trailing = l.trailing
                    out.append(item)
                } else if isKeyLine(rest) {
                    // A map item: the rest is its first key, following lines at the item's indent continue it.
                    lines[i] = Line(indent: itemIndent, text: rest, number: l.number, raw: restRaw, comments: l.comments, trailing: l.trailing)
                    out.append(try block(&lines, &i, indent: itemIndent))
                } else {
                    var item = try scalar(rest, line: l.number)
                    item.comments = l.comments; item.trailing = l.trailing; item.line = restRaw
                    out.append(item); i += 1
                }
            }
            return .list(out)
        }
        var out: [DocEntry] = []
        while i < lines.count, lines[i].indent == indent, !lines[i].text.hasPrefix("- ") {
            let l = lines[i]
            guard let colon = keyColon(l.text) else { throw RecipeV2.ParseError.notARecipe("line \(l.number): expected `key: value`") }
            let key = unquote(String(l.text[..<colon]).trimmingCharacters(in: .whitespaces))
            let rest = String(l.text[l.text.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            i += 1
            if rest.isEmpty {
                if i < lines.count, lines[i].indent > indent || (lines[i].indent == indent && lines[i].text.hasPrefix("- ")) {
                    out.append(DocEntry(key, try block(&lines, &i, indent: lines[i].indent), comments: l.comments, trailing: l.trailing))
                } else { out.append(DocEntry(key, .scalar(.null), comments: l.comments, trailing: l.trailing, line: l.raw)) }
            } else {
                out.append(DocEntry(key, try scalar(rest, line: l.number), comments: l.comments, trailing: l.trailing, line: l.raw))
            }
        }
        if i < lines.count, lines[i].indent > indent { throw RecipeV2.ParseError.notARecipe("line \(lines[i].number): unexpected indent") }
        return .map(out)
    }

    static func isKeyLine(_ s: String) -> Bool {
        guard let c = keyColon(s) else { return false }
        let key = s[..<c]
        return !key.isEmpty && !key.hasPrefix("{") && !key.hasPrefix("[") && !key.hasPrefix("\"") || (key.hasPrefix("\"") && key.hasSuffix("\""))
    }

    /// The colon that ends a key: the first `: ` (or a final `:`) outside quotes and brackets.
    static func keyColon(_ s: String) -> String.Index? {
        var depth = 0, inQuote: Character?
        var idx = s.startIndex
        while idx < s.endIndex {
            let c = s[idx]
            if let q = inQuote { if c == q { inQuote = nil } }
            else if c == "\"" || c == "'" { inQuote = c }
            else if c == "{" || c == "[" { depth += 1 }
            else if c == "}" || c == "]" { depth -= 1 }
            else if c == ":" && depth == 0 {
                let next = s.index(after: idx)
                if next == s.endIndex || s[next] == " " { return idx }
            }
            idx = s.index(after: idx)
        }
        return nil
    }

    static func unquote(_ s: String) -> String {
        if s.count >= 2, let f = s.first, f == s.last, f == "\"" || f == "'" { return String(s.dropFirst().dropLast()) }
        return s
    }

    static func scalar(_ s: String, line: Int) throws -> DocNode {
        if s.hasPrefix("{") || s.hasPrefix("[") {
            var idx = s.startIndex
            var v = try flow(s, &idx, line: line)
            v.raw = s
            return v
        }
        return DocNode(.scalar(plain(s)), raw: s)
    }

    static func plain(_ raw: String) -> JSONValue {
        let s = raw.trimmingCharacters(in: .whitespaces)
        if s.count >= 2, let f = s.first, f == s.last, f == "\"" || f == "'" {
            return .string(String(s.dropFirst().dropLast()).replacingOccurrences(of: "\\\"", with: "\""))
        }
        switch s.lowercased() {
        case "true", "yes": return .bool(true)
        case "false", "no": return .bool(false)
        case "null", "~", "": return .null
        default: break
        }
        if let n = Double(s), !s.hasPrefix("+"), s.first != "." { return .number(n) }
        return .string(s)
    }

    static func flow(_ s: String, _ i: inout String.Index, line: Int) throws -> DocNode {
        func skip() { while i < s.endIndex, s[i] == " " { i = s.index(after: i) } }
        skip()
        guard i < s.endIndex else { return .scalar(.null) }
        if s[i] == "{" {
            i = s.index(after: i); var o: [DocEntry] = []
            while true {
                skip()
                guard i < s.endIndex else { throw RecipeV2.ParseError.notARecipe("line \(line): `{` not closed") }
                if s[i] == "}" { i = s.index(after: i); return .map(o, flow: true) }
                var key = ""
                while i < s.endIndex, s[i] != ":" { key.append(s[i]); i = s.index(after: i) }
                guard i < s.endIndex else { throw RecipeV2.ParseError.notARecipe("line \(line): expected `key: value` in `{…}`") }
                i = s.index(after: i)
                o.append(DocEntry(unquote(key.trimmingCharacters(in: .whitespaces)), try flow(s, &i, line: line)))
                skip()
                if i < s.endIndex, s[i] == "," { i = s.index(after: i) }
            }
        }
        if s[i] == "[" {
            i = s.index(after: i); var a: [DocNode] = []
            while true {
                skip()
                guard i < s.endIndex else { throw RecipeV2.ParseError.notARecipe("line \(line): `[` not closed") }
                if s[i] == "]" { i = s.index(after: i); return .list(a, flow: true) }
                a.append(try flow(s, &i, line: line))
                skip()
                if i < s.endIndex, s[i] == "," { i = s.index(after: i) }
            }
        }
        // A scalar inside flow: up to `,` `}` `]` outside quotes.
        var out = "", inQuote: Character?
        while i < s.endIndex {
            let c = s[i]
            if let q = inQuote { out.append(c); if c == q { inQuote = nil } }
            else if c == "\"" || c == "'" { inQuote = c; out.append(c) }
            else if c == "," || c == "}" || c == "]" { break }
            else { out.append(c) }
            i = s.index(after: i)
        }
        return DocNode(.scalar(plain(out)), raw: out.trimmingCharacters(in: .whitespaces))
    }
}

// MARK: - The library

public enum RecipesV2 {
    /// Built-in v2 recipes: a builder crew with a spec gate (§ 9.2) and a system crew to rehearse on the emulator.
    public static let builtIn: [RecipeV2] = [buildAndCheck, docketChangeToAction]

    public static let buildAndCheck = RecipeV2(
        id: "build-and-check", name: "Triage, build, check (with a spec gate)",
        summary: "The lead triages the ticket; large work waits for an approved spec; the maker builds; an independent checker passes or sends it back.",
        version: 3, kind: .builder, pattern: .makerChecker, lead: "lead", sources: ["linear", "typed-ask"],
        roles: [RecipeRoleV2(id: "lead", agent: "claude", model: "sonnet", does: "Read the ticket and the code; say the scope (small or large), what done means, and a short plan.", writes: []),
                RecipeRoleV2(id: "maker", agent: "claude", model: "opus", does: "Build the change in the worktree, with tests.", writes: ["worktree"]),
                RecipeRoleV2(id: "checker", agent: "codex", does: "Review the maker's diff against done-when: bugs, missing tests, scope creep. Pass, or list exactly what to fix.", writes: [], independentOf: "maker")],
        stages: [RecipeStageV2(id: "triage", role: "lead", inputs: ["ticket.title", "ticket.description"], outputs: ["scope", "done_when", "plan"], procedure: "procedures/triage.md"),
                 RecipeStageV2(id: "build", role: "maker", inputs: ["triage.scope", "triage.done_when", "checker.reasons"], outputs: ["handoff"]),
                 RecipeStageV2(id: "check", role: "checker", inputs: ["handoff", "triage.done_when"], outputs: ["verdict"])],
        transitions: [RecipeTransitionV2(from: "triage", to: "spec_gate", when: TransitionCondition(output: "scope", equals: "large"), says: "Large work needs an approved spec first."),
                      RecipeTransitionV2(from: "build", to: "check", says: "Every build is checked by someone else."),
                      RecipeTransitionV2(from: "triage", to: "build", when: TransitionCondition(output: "done_when", present: true), says: "The ticket says what done means."),
                      RecipeTransitionV2(from: "triage", to: "end", when: TransitionCondition(output: "done_when", present: false), says: "The ticket does not say what done means; ask for it first."),
                      RecipeTransitionV2(from: "check", to: "build", when: TransitionCondition(verdict: "FAIL", roundsLeft: true), says: "Send back with the checker's reasons."),
                      RecipeTransitionV2(from: "check", to: "end", when: TransitionCondition(verdict: "FAIL", roundsLeft: false), says: "The checker still says FAIL and no rounds are left."),
                      RecipeTransitionV2(from: "check", to: "finish", when: TransitionCondition(verdict: "PASS"))],
        gates: [RecipeGateV2(id: "spec_gate", asks: "owner", shows: ["triage.scope", "triage.plan"], answers: ["approve", "change", "cancel"],
                             on: ["change": "triage", "cancel": "end"], next: "build", timeoutAfter: "24h", timeoutThen: "remind")],
        finishCheck: "swift test", finishTimeout: "15m", finishResult: "qa", finishOnFail: "build",
        budget: RecipeBudget(minutes: 90, dollars: 15, rounds: 3), rehearse: "none", builtIn: true)

    public static let docketChangeToAction = RecipeV2(
        id: "docket-change-to-action", name: "Rule change to action (system crew)",
        summary: "Compare two versions of a rule, find what changed that matters, map it to the obligations it touches, write the warrant, route to an owner.",
        version: 1, kind: .system, pattern: .pipeline, lead: nil, sources: ["inbox", "automation"],
        roles: [RecipeRoleV2(id: "cutter", by: .code, does: "Cut both versions into provisions and fingerprint them."),
                RecipeRoleV2(id: "shortlist", by: .code, does: "Pair old and new provisions by keywords (BM25)."),
                RecipeRoleV2(id: "matcher", by: .smallModel, model: "cross-encoder-3way", does: "Label each pair: same, changed, or changed in a way that matters."),
                RecipeRoleV2(id: "guard", by: .code, does: "Check numbers, durations, money and duty words; it can only escalate."),
                RecipeRoleV2(id: "mapper", by: .code, does: "Map each change to the obligations on the register; unmapped is a finding."),
                RecipeRoleV2(id: "checker", by: .code, does: "Re-fetch every cited span and compare its fingerprint."),
                RecipeRoleV2(id: "interpreter", by: .model, agent: "warrant-writer", model: "small-hosted", does: "Write the warrant: what changed, why it matters, the citations."),
                RecipeRoleV2(id: "router", by: .code, does: "Route each obligation hit to its owner's review queue.")],
        stages: [RecipeStageV2(id: "cut", role: "cutter", inputs: ["docket.old", "docket.new"], outputs: ["provisions"]),
                 RecipeStageV2(id: "shortlist", role: "shortlist", inputs: ["cut.provisions"], outputs: ["pairs"]),
                 RecipeStageV2(id: "match", role: "matcher", inputs: ["shortlist.pairs"], outputs: ["labels"]),
                 RecipeStageV2(id: "guard", role: "guard", inputs: ["match.labels"], outputs: ["escalations"]),
                 RecipeStageV2(id: "map", role: "mapper", inputs: ["match.labels", "register"], outputs: ["hits", "unmapped"]),
                 RecipeStageV2(id: "verify", role: "checker", inputs: ["map.hits"], outputs: ["verdict"]),
                 RecipeStageV2(id: "interpret", role: "interpreter", inputs: ["map.hits", "guard.escalations"], outputs: ["warrant"]),
                 RecipeStageV2(id: "route", role: "router", inputs: ["map.hits", "interpret.warrant"], outputs: ["routed"])],
        transitions: [RecipeTransitionV2(from: "cut", to: "shortlist"), RecipeTransitionV2(from: "shortlist", to: "match"),
                      RecipeTransitionV2(from: "match", to: "guard"), RecipeTransitionV2(from: "guard", to: "map"),
                      RecipeTransitionV2(from: "map", to: "verify"),
                      RecipeTransitionV2(from: "verify", to: "interpret", when: TransitionCondition(verdict: "PASS")),
                      RecipeTransitionV2(from: "verify", to: "end", when: TransitionCondition(verdict: "FAIL"), says: "A citation does not match its source: the case goes to a person."),
                      RecipeTransitionV2(from: "interpret", to: "route"), RecipeTransitionV2(from: "route", to: "finish")],
        finishCheck: "", finishTimeout: "5m", finishResult: "report",
        budget: RecipeBudget(minutes: 10, dollars: 0.5, rounds: 1), recordTo: "agents", handoff: "optional", rehearse: "emulator", builtIn: true)

    public struct Loaded: Equatable, Sendable {
        public var recipes: [RecipeV2]
        public var skipped: [String]
    }

    /// Built-ins plus your own v2 files in the recipes folder (`.json` with stages, or `.yaml`/`.yml`). v1 files are
    /// left to `AgentRecipes.load`.
    public static func load(from dir: URL = AgentRecipes.folder) -> Loaded {
        var out = builtIn, skipped: [String] = []
        let files = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
            .filter { ["json", "yaml", "yml"].contains($0.pathExtension) }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        for f in files {
            guard let text = try? String(contentsOf: f, encoding: .utf8) else { skipped.append("\(f.lastPathComponent): cannot read"); continue }
            guard RecipeV2.isV2(text) else { continue }
            do {
                var r = try RecipeV2.parse(text)
                if out.contains(where: { $0.id == r.id }) { skipped.append("\(f.lastPathComponent): id \(r.id) is already used"); continue }
                r.builtIn = false
                out.append(r)
            } catch { skipped.append("\(f.lastPathComponent): \(error.localizedDescription)") }
        }
        return Loaded(recipes: out, skipped: skipped)
    }

    /// The file in the recipes folder that holds your v2 recipe `id` (nil for a built-in or no such file): the Factory's
    /// Designer opens builder recipes from it (LAB-2683).
    public static func fileURL(for id: String, in dir: URL = AgentRecipes.folder) -> URL? {
        let files = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
            .filter { ["json", "yaml", "yml"].contains($0.pathExtension) }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        return files.first { f in
            guard let text = try? String(contentsOf: f, encoding: .utf8), RecipeV2.isV2(text) else { return false }
            return (try? RecipeV2.parse(text))?.id == id
        }
    }

    /// Every recipe as v2: the v2 library plus each v1 recipe converted (for one Factory list).
    public static func all(from dir: URL = AgentRecipes.folder) -> [RecipeV2] {
        let v2 = load(from: dir).recipes
        let v1 = AgentRecipes.load(from: dir).recipes.filter { r in !v2.contains { $0.id == r.id } }.map(RecipeV2.from)
        return v2 + v1
    }

    /// Save as your own v2 recipe (`<id>.json`); refuses a built-in's id and a recipe with problems.
    @discardableResult
    public static func save(_ r: RecipeV2, in dir: URL = AgentRecipes.folder) throws -> URL {
        var problems = r.problems
        if builtIn.contains(where: { $0.id == r.id }) || AgentRecipes.builtIn.contains(where: { $0.id == r.id }) {
            problems.insert("the id \(r.id) belongs to a built-in recipe; give yours its own id", at: 0)
        }
        guard problems.isEmpty else { throw NSError(domain: "Recipe", code: 1, userInfo: [NSLocalizedDescriptionKey: problems.joined(separator: "; ")]) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("\(r.id).json")
        var copy = r; copy.builtIn = false
        try Data(copy.json.utf8).write(to: url, options: .atomic)
        return url
    }
}

// MARK: - Work in flight (§ 9.5)

/// One stage of one run: when it started and ended.
public struct StageSpan: Codable, Equatable, Sendable {
    public var stage: String
    public var step: String
    public var start: Date
    public var end: Date?
    /// PASS, FAIL, an answer, or nil.
    public var result: String?
    public init(stage: String, step: String, start: Date, end: Date? = nil, result: String? = nil) {
        self.stage = stage; self.step = step; self.start = start; self.end = end; self.result = result
    }
}

/// The board on the Factory overview: per recipe and per stage, what is in flight and how the work moves.
public struct WorkInFlight: Equatable, Sendable {
    public struct Stage: Equatable, Sendable {
        public var stage: String
        /// Runs in this stage now.
        public var now: Int
        /// Median minutes in the stage, over `n` finished spans.
        public var medianMinutes: Double?
        public var n: Int
        public var isGate: Bool
    }

    public struct Recipe: Equatable, Sendable {
        public var recipeId: String
        public var recipeName: String
        public var runs: Int
        public var inFlight: Int
        public var stages: [Stage]
        /// Runs waiting on a person now, and the median wait so far (minutes).
        public var waitingAtGates: Int
        public var medianGateWait: Double?
        /// Send-backs per run, over `runs`.
        public var reworkRate: Double?
        public var passRate: Rate
        public var dollarsPerPass: Double?
        public var budgetStops: Int
        /// The stage where time is highest (with enough spans), else nil.
        public var bottleneck: String?
    }

    public var recipes: [Recipe]

    static func median(_ xs: [Double]) -> Double? {
        guard !xs.isEmpty else { return nil }
        let s = xs.sorted(); let m = s.count / 2
        return s.count % 2 == 1 ? s[m] : (s[m - 1] + s[m]) / 2
    }

    public static func of(_ runs: [FactoryRun], now: Date = Date()) -> WorkInFlight {
        var out: [Recipe] = []
        for (rid, list) in Dictionary(grouping: runs, by: \.recipeId).sorted(by: { $0.key < $1.key }) {
            var stageOrder: [String] = [], spans: [String: [Double]] = [:], nowIn: [String: Int] = [:], gates = Set<String>()
            var gateWaits: [Double] = [], waiting = 0
            for r in list {
                let log = r.v2?.spans ?? []
                for s in log {
                    if !stageOrder.contains(s.stage) { stageOrder.append(s.stage) }
                    if let e = s.end { spans[s.stage, default: []].append(e.timeIntervalSince(s.start) / 60) }
                    else if !r.status.finished { nowIn[s.stage, default: 0] += 1 }
                }
                if log.isEmpty && !r.status.finished {
                    let label = r.status == .review ? "approval" : "running"
                    if !stageOrder.contains(label) { stageOrder.append(label) }
                    nowIn[label, default: 0] += 1
                }
                if r.status == .waitingGate, let g = r.v2?.gate {
                    waiting += 1; gates.insert(g)
                    if !stageOrder.contains(g) { stageOrder.append(g) }
                    nowIn[g, default: 0] += 1
                    if let since = r.v2?.gateSince { gateWaits.append(now.timeIntervalSince(since) / 60) }
                }
                for s in r.v2?.gateSpans ?? [] { gates.insert(s.stage); if let e = s.end { gateWaits.append(e.timeIntervalSince(s.start) / 60) } }
            }
            let finished = list.filter { $0.status.finished }
            let passed = finished.filter { $0.status == .passed }
            let money = passed.compactMap(\.dollars)
            let stages = stageOrder.map { st in
                Stage(stage: st, now: nowIn[st] ?? 0, medianMinutes: median(spans[st] ?? []), n: spans[st]?.count ?? 0, isGate: gates.contains(st))
            }
            let sendBacks = list.map { Double($0.v2?.state.sendBacks ?? max(0, $0.round - 1)) }
            let bottleneck = stages.filter { $0.n >= AgentMatrix.minRecords }.max { ($0.medianMinutes ?? 0) < ($1.medianMinutes ?? 0) }?.stage
            out.append(Recipe(recipeId: rid, recipeName: list.first?.recipeName ?? rid, runs: list.count,
                              inFlight: list.filter { !$0.status.finished }.count, stages: stages, waitingAtGates: waiting,
                              medianGateWait: median(gateWaits), reworkRate: list.isEmpty ? nil : sendBacks.reduce(0, +) / Double(list.count),
                              passRate: Rate(passed.count, finished.count),
                              dollarsPerPass: money.isEmpty || money.count != passed.count ? nil : money.reduce(0, +) / Double(money.count),
                              budgetStops: list.filter { ($0.outcome ?? "").hasPrefix("Out of budget") }.count, bottleneck: bottleneck))
        }
        return WorkInFlight(recipes: out)
    }
}

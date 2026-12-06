import Foundation

// LAB-2640 · V2 F9 batch 3 (build plan item 63, gap analysis E9 (a)) · Import a factory blueprint (the
// software-factory format compared in docs/architecture/studio/07_design-reference.md § 9.6) as a draft recipe:
// stages become role blocks, the foreman's first stage leads, groups stay groups, gates stay gates, scorers become the
// finish line. What has no safe meaning in a recipe is not guessed: it becomes a **ghost** (a dashed suggestion the
// person confirms) or a **decision to make**, listed with the blueprint's own words:
//   • a stage whose worker is not an agent One Roof knows → a ghost block ("who plays it?");
//   • a transition whose prose condition picks between branches → the wire keeps the prose in `says` and has no
//     condition until the person picks one (recipes decide transitions by code, D13);
//   • a gate outcome with nowhere to go → listed, so C9 holds the draft until it is routed;
//   • no budget (blueprints have none) → listed, so C6 holds any loop until a round limit is set.
// After the fixes (`confirm`, `decide`, `route`, `setBudget`) the draft passes the canvas checks.
//
// Format: this importer's reading of the format's public description (its sources are named in the design reference
// § 9.6 and in the batch notes): stages with a worker, inputs, outputs and a procedure; groups coordinated by one
// worker; a foreman; prose transitions; gates that pause for a person; scorers. The keys (`name`, `foreman`,
// `stages[].worker`, `transitions[].when`, `gates[].pause_for`, `scorers`) are not copied from any vendor file;
// `example` is written for this repo.

public struct FactoryBlueprintImport: Equatable, Sendable {
    /// One thing the importer would not guess.
    public struct Unknown: Equatable, Sendable, Identifiable {
        public enum Kind: String, Sendable { case worker, condition, gateRoute = "gate route", budget, lead }
        public var id: String { "\(kind.rawValue):\(target)" }
        public var kind: Kind
        /// The block, wire or gate answer it is about.
        public var target: String
        /// The blueprint's words.
        public var said: String
    }

    public var graph: Graph
    public var unknowns: [Unknown]
    public var recipeId: String
    /// The blueprint's own keys the importer did not use (shown, never dropped silently).
    public var ignored: [String]
    /// The blueprint's stage order (a confirmed ghost goes back to its place, so a forward wire stays forward).
    public var stageOrder: [String] = []

    public struct Refusal: Error, LocalizedError, Equatable { public var message: String; public var errorDescription: String? { message } }

    /// Agents One Roof can run as a builder role (the blueprint's worker names map onto these).
    public static let knownAgents: [String: String] = ["claude": "claude", "claude-code": "claude", "codex": "codex", "openai-codex": "codex",
                                                       "kimi": "kimi", "gemini": "gemini", "gemini-cli": "gemini", "antigravity": "antigravity"]

    static func port(_ name: String) -> JSONValue {
        let t: PortType = name == "verdict" ? .verdict : name == "ticket" ? .request : name == "scope" || name == "done_when" ? .scope
            : name == "patch" || name == "handoff" || name == "repro" ? .handoff : PortType.guessed(fromName: name)
        return RecipeTypes.port(name, t, t == .verdict ? ["PASS", "FAIL"] : nil)
    }

    /// Reads a blueprint (YAML subset or JSON) into a draft recipe graph.
    public static func read(_ text: String, knownAgents extra: Set<String> = []) throws -> FactoryBlueprintImport {
        let v: JSONValue
        do { v = try DocFile.parse(text).root.json } catch { throw Refusal(message: "the blueprint does not read: \((error as? LocalizedError)?.errorDescription ?? "\(error)")") }
        guard let name = v["name"]?.string, let stages = v["stages"]?.array, !stages.isEmpty else {
            throw Refusal(message: "not a factory blueprint: it needs a name and stages")
        }
        let id = name.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }.reduce("") { $0 + String($1) }
        var unknowns: [Unknown] = []
        func agent(_ w: JSONValue?) -> (agent: String?, model: String?, raw: String) {
            let raw = w?["agent"]?.string ?? w?.string ?? ""
            let a = knownAgents[raw.lowercased()] ?? (extra.contains(raw) ? raw : nil)
            return (a, w?["model"]?.string, raw)
        }
        var roles: [String: JSONValue] = [:], stageJ: [JSONValue] = [], ghostStages: [(String, String, JSONValue)] = []
        let stageNames = stages.compactMap { $0["name"]?.string }
        for s in stages {
            guard let sn = s["name"]?.string else { continue }
            let w = agent(s["worker"])
            var extraKeys: [String: JSONValue] = [:]
            if let p = s["procedure"]?.string { extraKeys["procedure"] = .string(p) }
            let ins = (s["inputs"]?.strings ?? []).map(port), outs = (s["outputs"]?.strings ?? []).map(port)
            let st = RecipeTypes.stage(sn, sn, ins: ins, outs: outs, extraKeys)
            if let a = w.agent {
                roles[sn] = RecipeTypes.role("model", agent: a, model: w.model, ["does": .string(s["does"]?.string ?? "the \(sn) stage of \(name)")])
                stageJ.append(st)
            } else {
                ghostStages.append((sn, w.raw, st))
                unknowns.append(Unknown(kind: .worker, target: sn, said: w.raw.isEmpty ? "no worker named" : "worker \(w.raw)\(w.model.map { " (\($0))" } ?? "") is not an agent One Roof runs"))
            }
        }
        // The foreman: a recipe's lead plays its first stage (R0), so the first stage's role leads; a foreman whose
        // worker is not that stage's worker is listed.
        let lead = stageNames.first ?? ""
        if let f = v["foreman"] {
            let fw = agent(f["worker"] ?? f), first = agent(stages.first?["worker"])
            if fw.agent == nil || fw.agent != first.agent {
                unknowns.append(Unknown(kind: .lead, target: "lead", said: "foreman \(fw.raw) is not the first stage's worker; the lead is \(lead) (its first stage) until you pick"))
            }
        }
        // Transitions: prose stays in `says`; a branch decided by prose has no condition yet.
        let gates = v["gates"]?.array ?? []
        let gateNames = Set(gates.compactMap { $0["name"]?.string })
        func target(_ s: String) -> String { ["done", "finish", "merged", "complete"].contains(s.lowercased()) ? "finish" : ["stop", "cancel", "end"].contains(s.lowercased()) ? "end" : s }
        let trs = v["transitions"]?.array ?? []
        var outCount: [String: Int] = [:]
        for t in trs { if let f = t["from"]?.string { outCount[f, default: 0] += 1 } }
        var trJ: [JSONValue] = []
        for t in trs {
            guard let f = t["from"]?.string, let to = t["to"]?.string.map(target) else { continue }
            let prose = t["when"]?.string
            trJ.append(RecipeTypes.tr(f, to, nil, prose))
            if let prose, (outCount[f] ?? 0) > 1 { unknowns.append(Unknown(kind: .condition, target: "\(f)>\(to)", said: prose)) }
        }
        // Gates: answers kept; routes the blueprint gives (`on: {approve: fix}`) kept; the rest listed.
        var gateJ: [JSONValue] = []
        for g in gates {
            guard let gn = g["name"]?.string else { continue }
            let answers = g["outcomes"]?.strings ?? ["approve", "reject"]
            var pairs: [(String, JSONValue?)] = [("id", .string(gn)), ("asks", .string(g["pause_for"]?.string ?? "owner")), ("answers", RecipeTypes.arr(answers))]
            if let shows = g["shows"]?.strings { pairs.append(("shows", RecipeTypes.arr(shows))) }
            for a in answers {
                if let to = g["on"]?[a]?.string { pairs.append(("on_\(a)", .string(target(to)))) }
                else { unknowns.append(Unknown(kind: .gateRoute, target: "\(gn).\(a)", said: g["asks"]?.string ?? "the gate's \(a) outcome")) }
            }
            if let ask = g["asks"]?.string { pairs.append(("says", .string(ask))) }
            gateJ.append(RecipeTypes.obj(pairs))
        }
        var groups: [String: JSONValue] = [:]
        for g in v["groups"]?.array ?? [] {
            guard let gn = g["name"]?.string else { continue }
            groups[gn] = RecipeTypes.obj([("stages", RecipeTypes.arr(g["stages"]?.strings ?? [])), ("role", g["coordinator"]?.string == "foreman" && roles[lead] != nil ? JSONValue.string(lead) : nil)])
        }
        let check = v["scorers"]?.array.first?["command"]?.string ?? "the blueprint's scorers"
        unknowns.append(Unknown(kind: .budget, target: "budget", said: "blueprints set no budget: minutes, dollars and rounds are yours to set"))
        let tree = RecipeTypes.top(id, name, kind: "builder", pattern: nil, lead: lead, sources: ["linear", "typed-ask"], roles: roles, stages: stageJ,
                                   transitions: trJ.filter { t in !ghostStages.contains { $0.0 == t["from"]?.string || $0.0 == t["to"]?.string } },
                                   gates: gateJ, groups: groups.isEmpty ? nil : groups, finish: RecipeTypes.obj([("check", .string(check)), ("result", "qa")]),
                                   budget: .object([:]), summary: v["description"]?.string ?? "Imported from a factory blueprint.")
        var g = try RecipeCodec().graph(from: BuildPlaceFiles.data(tree))
        g.frames.removeAll { $0.kind == .budget && ($0.budget?.values.isEmpty ?? true) }
        // Ghost stages and the wires to and from them (kept in the layout sidecar until confirmed, § 13.2).
        for (sn, raw, st) in ghostStages {
            let ins = (st["inputs"]?.array ?? []).compactMap { $0["name"]?.string }, outs = (st["outputs"]?.array ?? []).compactMap { $0["name"]?.string }
            var tr = TypeRef(.role, sn, inputs: ins, outputs: outs)
            for i in st["inputs"]?.array ?? [] { if let n = i["name"]?.string, let t = i["type"]?.string { tr.inputDecls[n] = PortDecl(PortType(t)) } }
            for o in st["outputs"]?.array ?? [] { if let n = o["name"]?.string, let t = o["type"]?.string { tr.outputDecls[n] = PortDecl(PortType(t), values: o["values"]?.strings) } }
            g.ghosts.append(Block(id: sn, kind: .agent, typeRef: tr, label: "\(sn) · who plays it?", sub: raw.isEmpty ? "no worker" : "blueprint worker: \(raw)",
                                  properties: ["blueprint_worker": .string(raw)]))
        }
        for t in trJ {
            guard let f = t["from"]?.string, let to = t["to"]?.string, ghostStages.contains(where: { $0.0 == f || $0.0 == to }) else { continue }
            let fb = (g.blocks + g.ghosts).first { $0.id == f }, tb = (g.blocks + g.ghosts).first { $0.id == to }
            guard let fp = fb?.ports.outputs.first(where: { o in tb?.ports.inputs.contains { $0.name == o.name } == true })?.name ?? fb?.ports.outputs.first?.name,
                  let tp = tb?.ports.inputs.first(where: { $0.name == fp })?.name ?? tb?.ports.inputs.first?.name else { continue }
            g.wires.append(GraphWire(id: "\(f)>\(to)", from: PortRef(f, fp), to: PortRef(to, tp), says: t["says"]?.string,
                                     isSendBack: stageNames.firstIndex(of: to).map { $0 < (stageNames.firstIndex(of: f) ?? 0) } ?? false))
        }
        let used: Set<String> = ["name", "description", "foreman", "stages", "groups", "transitions", "gates", "scorers"]
        return FactoryBlueprintImport(graph: g, unknowns: unknowns, recipeId: id, ignored: v.object.keys.filter { !used.contains($0) }.sorted(), stageOrder: stageNames)
    }

    /// What is left to fix, in the blueprint's words.
    public var open: [Unknown] { unknowns }

    // MARK: Fixes

    /// Confirms a ghost stage with an agent (and model): it becomes a role block in the file.
    public mutating func confirm(_ stage: String, agent: String, model: String? = nil) throws {
        guard let i = graph.ghosts.firstIndex(where: { $0.id == stage }) else { throw Refusal(message: "\(stage) is not a ghost") }
        var b = graph.ghosts.remove(at: i)
        b.label = stage; b.sub = agent
        b.properties["blueprint_worker"] = nil
        let mine = stageOrder.firstIndex(of: stage) ?? Int.max
        let at = graph.blocks.firstIndex { (stageOrder.firstIndex(of: $0.id) ?? -1) > mine || $0.typeRef?.part != .role } ?? graph.blocks.count
        graph.blocks.insert(b, at: at)
        let rat = graph.roles.firstIndex { (stageOrder.firstIndex(of: $0.id) ?? -1) > mine } ?? graph.roles.count
        graph.roles.insert(GraphRole(id: stage, by: "model", agent: agent, model: model, properties: ["does": .string("the \(stage) stage")]), at: rat)
        unknowns.removeAll { $0.kind == .worker && $0.target == stage }
    }

    /// Sets a branch's condition (decided by code, the prose stays in `says`).
    public mutating func decide(_ wire: WireID, _ c: Condition) throws {
        guard let i = graph.wires.firstIndex(where: { $0.id == wire }) else { throw Refusal(message: "no wire \(wire)") }
        graph.wires[i].when = c
        unknowns.removeAll { $0.kind == .condition && $0.target == wire }
    }

    /// Routes a gate's answer to a block (`finish`, `end`, or a stage).
    public mutating func route(gate: String, answer: String, to block: BlockID) throws {
        guard graph.block(gate) != nil, graph.block(block) != nil || ["finish", "end"].contains(block) else { throw Refusal(message: "no gate \(gate) or block \(block)") }
        let wid = "\(gate).\(answer)>\(block)"
        graph.wires.removeAll { $0.from.block == gate && $0.from.port == answer }
        graph.wires.append(GraphWire(id: wid, from: PortRef(gate, answer), to: PortRef(block, graph.block(block)?.ports.inputs.first?.name ?? "in"), source: .gateAnswer))
        unknowns.removeAll { $0.kind == .gateRoute && $0.target == "\(gate).\(answer)" }
    }

    /// Sets the budget frame round every stage.
    public mutating func setBudget(minutes: Double, dollars: Double, rounds: Int) {
        graph.frames.removeAll { $0.kind == .budget }
        graph.frames.append(GraphFrame(id: "budget", kind: .budget, members: graph.blocks.map(\.id),
                                       budget: Budget(["minutes": .number(minutes), "dollars": .number(dollars), "rounds": .number(Double(rounds))])))
        unknowns.removeAll { $0.kind == .budget }
    }

    /// Fits the draft to a project: the model a stage's role runs (one the project's catalogue holds).
    public mutating func setModel(_ stage: String, _ model: String) throws {
        guard let i = graph.roles.firstIndex(where: { $0.id == stage }) else { throw Refusal(message: "no role \(stage)") }
        graph.roles[i].model = model
    }

    /// Fits the draft to a project: who a gate asks (a role card or person on its team, C8).
    public mutating func setAsks(_ gate: String, _ who: String) throws {
        guard let i = graph.blocks.firstIndex(where: { $0.id == gate && $0.kind == .gate }) else { throw Refusal(message: "no gate \(gate)") }
        graph.blocks[i].properties["asks"] = .string(who)
    }

    /// Picks the lead role.
    public mutating func setLead(_ role: String) throws {
        guard graph.role(role) != nil else { throw Refusal(message: "no role \(role)") }
        graph.settings["lead"] = .string(role)
        unknowns.removeAll { $0.kind == .lead }
    }

    /// Writes the draft: `recipes/<id>.yaml` and its layout sidecar (with the ghosts still open).
    @discardableResult
    public func save(project: String) throws -> String {
        try Templates.writable(project)
        let rel = "recipes/\(recipeId).yaml"
        let url = URL(fileURLWithPath: project).appendingPathComponent(rel)
        if FileManager.default.fileExists(atPath: url.path) { throw Refusal(message: "\(rel) exists: rename the blueprint or remove the recipe first") }
        var fileGraph = graph
        let ghostIds = Set(graph.ghosts.map(\.id))
        fileGraph.wires.removeAll { ghostIds.contains($0.from.block) || ghostIds.contains($0.to.block) }
        fileGraph.ghosts = []
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try RecipeCodec().file(from: fileGraph, preserving: nil).write(to: url, options: .atomic)
        // The ghosts and their wires go to the layout sidecar (§ 13.2), where the Designer reads them back.
        try CanvasSidecars.writeLayout(graph, GraphLayout(ghosts: graph.ghosts), definition: url)
        _ = try? ProjectManifest.refresh(project: project, paths: [rel, LayoutSidecar.url(for: url).path.replacingOccurrences(of: project + "/", with: "")])
        return rel
    }

    // MARK: The example

    /// A small factory blueprint written for this repo from the public description (see the header): a bug-fix
    /// factory with a foreman, four stages (one worker One Roof does not know), a group, prose transitions, a gate whose
    /// outcomes have nowhere to go yet, and a scorer.
    public static let example = """
    # A factory blueprint written for One Roof's importer from the format's public description (summarised, with its
    # sources, in docs/architecture/studio/07_design-reference.md section 9.6). No vendor file was copied.
    name: bug-fix-factory
    description: Take a bug report from triage to a reviewed fix.
    foreman:
      worker: claude-code
      reports_to: linear
    stages:
      - name: triage
        worker: {agent: claude-code, model: claude-sonnet-4-5}
        inputs: [ticket]
        outputs: [scope]
        procedure: procedures/triage.md
      - name: reproduce
        worker: {agent: repro-bot, model: in-house-repro}
        inputs: [scope]
        outputs: [repro]
      - name: fix
        worker: {agent: claude-code, model: claude-opus-4-5}
        inputs: [repro]
        outputs: [patch]
      - name: review
        worker: {agent: codex}
        inputs: [patch]
        outputs: [verdict]
    groups:
      - name: build
        stages: [reproduce, fix]
        coordinator: foreman
    transitions:
      - from: triage
        to: reproduce
        when: "the scope is small enough to reproduce locally"
      - from: triage
        to: spec_approval
        when: "the change looks large"
      - from: reproduce
        to: fix
        when: "a failing test reproduces the bug"
      - from: fix
        to: review
      - from: review
        to: fix
        when: "the reviewer asks for changes"
      - from: review
        to: done
        when: "the reviewer approves"
    gates:
      - name: spec_approval
        pause_for: owner
        asks: "Approve the plan for a large change?"
        shows: [scope]
        outcomes: [approve, reject]
    scorers:
      - name: tests-pass
        command: make test
    """
}

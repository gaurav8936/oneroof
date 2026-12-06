import Foundation

// LAB-2653 · V2 F9 batch 4 (gap analysis E9 (a)) · Import from existing code: a lab's pipeline (the engine's lab
// plug-in definition), a Python state-graph definition (nodes, edges, conditional edges) and a crew definition (agents
// and tasks, as YAML) become a draft recipe. The rule is the factory blueprint importer's (batch 3): what has no safe
// meaning in a recipe is never guessed. It becomes a **ghost** (a dashed block the person confirms) or a **decision**,
// listed in the source's own words:
//   • a node or task nobody can tell is code, a model or a person → a ghost ("who plays it?");
//   • a branch decided by a function at run time with no route map → listed (the wire keeps the function's name);
//   • two plain edges out of one node (they run in parallel there; a recipe transition picks one) → listed;
//   • a model nobody pinned → listed (C11 holds it);
//   • a loop with no round limit, and the missing budget → listed (C6 holds it);
//   • tools, hooks and a run-time manager → listed and kept in the role's keys.
//
// Formats (each read from its public description; the examples below are written for this repo, nothing is copied):
//   lab-pipeline   a lab plug-in: `Lab(name=…, title=…, signal=…, situation=…, frames=…, reasoning=…, routing=…,
//                  citation_verifier=…, build_graph=…)`; the engine's graph is observer → reasoner → executor → learner
//   state-graph    Python: `g = StateGraph(State)`, `g.add_node("name", fn)`, `g.add_edge("a", "b")`, START / END,
//                  `g.add_conditional_edges("a", fn, {"key": "b"})`, `g.set_entry_point`, `compile(interrupt_before=[…])`
//   crew           YAML: `agents: {key: {role, goal, backstory, llm, tools}}`, `tasks: {key: {description,
//                  expected_output, agent, context, human_input}}`, `process: sequential | hierarchical`
// Their names stay neutral here (NeutralSourceTests); the notes name the projects the formats come from.

public struct CodeImport: Equatable, Sendable {
    public enum Format: String, Sendable, CaseIterable, Identifiable {
        case labPipeline = "lab-pipeline", stateGraph = "state-graph", crew
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .labPipeline: return "Lab pipeline (a lab plug-in)"
            case .stateGraph: return "Python state graph (nodes and edges)"
            case .crew: return "Crew definition (agents and tasks)"
            }
        }
    }

    /// One thing the importer would not guess.
    public struct Unknown: Equatable, Sendable, Identifiable {
        public enum Kind: String, Sendable { case player = "who plays it", model, condition, fanOut = "fan-out", route, budget, tool, hook, process }
        public var id: String { "\(kind.rawValue):\(target)" }
        public var kind: Kind
        public var target: String
        public var said: String
    }

    public struct Refusal: Error, LocalizedError, Equatable { public var message: String; public var errorDescription: String? { message } }

    public var format: Format
    public var graph: Graph
    public var unknowns: [Unknown]
    public var recipeId: String
    public var title: String
    /// Keys or calls the importer did not use (shown, never dropped silently).
    public var ignored: [String]
    /// The source's order of steps (a confirmed ghost goes back to its place).
    public var order: [String]

    // MARK: Detect and read

    /// Which format a text is, from its content (and its file name when given).
    public static func detect(_ text: String, filename: String? = nil) -> Format? {
        let code = PythonText.stripComments(text)
        if code.range(of: #"\bLab\s*\("#, options: .regularExpression) != nil, code.contains("slug") || code.contains("title") { return .labPipeline }
        if code.contains(".add_node(") || code.contains("StateGraph(") { return .stateGraph }
        if let v = try? ProjectYAML.parse(text), CrewReader.isCrew(v) { return .crew }
        if let f = filename?.lowercased(), f.hasSuffix("tasks.yaml") || f.hasSuffix("agents.yaml") { return .crew }
        return nil
    }

    /// Reads a definition into a draft recipe. `name` names the recipe (default: from the source).
    public static func read(_ text: String, format: Format? = nil, name: String? = nil, filename: String? = nil) throws -> CodeImport {
        guard let f = format ?? detect(text, filename: filename) else {
            throw Refusal(message: "not a definition One Roof reads: a lab plug-in, a Python state graph or a crew (agents and tasks)")
        }
        switch f {
        case .labPipeline: return try LabPipelineReader.read(text, name: name)
        case .stateGraph: return try StateGraphReader.read(text, name: name)
        case .crew: return try CrewReader.read(text, name: name)
        }
    }

    /// A crew kept in two files (the usual `config/agents.yaml` and `config/tasks.yaml`).
    public static func readCrew(agents: String, tasks: String, name: String? = nil) throws -> CodeImport {
        let a: JSONValue, t: JSONValue
        do { a = try ProjectYAML.parse(agents); t = try ProjectYAML.parse(tasks) } catch {
            throw Refusal(message: "the crew does not read: \((error as? LocalizedError)?.errorDescription ?? "\(error)")")
        }
        return try CrewReader.build(.object(["agents": a["agents"] ?? a, "tasks": t["tasks"] ?? t]), name: name,
                                    textOrder: CrewReader.keyOrder(tasks, under: t["tasks"] != nil ? "tasks" : nil))
    }

    // MARK: Shared building

    static func slug(_ s: String) -> String {
        let parts = s.lowercased().split { !($0.isLetter || $0.isNumber) }
        return parts.isEmpty ? "imported" : parts.joined(separator: "-")
    }

    /// Ids a recipe reads: letters, digits, `_` and `-` (a node called "write report" becomes `write_report`).
    static func stepId(_ s: String) -> String {
        let parts = s.split { !($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }
        return parts.isEmpty ? "step" : parts.joined(separator: "_")
    }

    /// The finished draft from a recipe tree and the steps that are ghosts (with their stage JSON and why).
    static func assemble(format: Format, id: String, title: String, tree: JSONValue, ghosts: [(id: String, kind: BlockKind, said: String, stage: JSONValue)],
                         ghostWires: [(from: String, to: String, says: String?)], order: [String], unknowns: [Unknown], ignored: [String]) throws -> CodeImport {
        var g: Graph
        do { g = try RecipeCodec().graph(from: BuildPlaceFiles.data(tree)) } catch {
            throw Refusal(message: "the draft does not read as a recipe: \((error as? LocalizedError)?.errorDescription ?? "\(error)")")
        }
        g.frames.removeAll { $0.kind == .budget && ($0.budget?.values.isEmpty ?? true) }
        for gh in ghosts {
            let ins = gh.stage["inputs"]?.array ?? [], outs = gh.stage["outputs"]?.array ?? []
            var tr = TypeRef(.role, gh.id, inputs: ins.compactMap { $0["name"]?.string }, outputs: outs.compactMap { $0["name"]?.string })
            for i in ins { if let n = i["name"]?.string, let t = i["type"]?.string { tr.inputDecls[n] = PortDecl(PortType(t)) } }
            for o in outs { if let n = o["name"]?.string, let t = o["type"]?.string { tr.outputDecls[n] = PortDecl(PortType(t), values: o["values"]?.strings) } }
            var props: [String: JSONValue] = ["imported_from": .string(format.rawValue)]
            for (k, v) in gh.stage.object where !["id", "role", "inputs", "outputs"].contains(k) { props[k] = v }
            g.ghosts.append(Block(id: gh.id, kind: gh.kind, typeRef: tr, label: "\(gh.id) · who plays it?", sub: gh.said, properties: props))
        }
        for w in ghostWires {
            let all = g.blocks + g.ghosts
            guard let fb = all.first(where: { $0.id == w.from }), let tb = all.first(where: { $0.id == w.to }),
                  let fp = fb.ports.outputs.first(where: { o in tb.ports.inputs.contains { $0.name == o.name } })?.name ?? fb.ports.outputs.first?.name,
                  let tp = tb.ports.inputs.first(where: { $0.name == fp })?.name ?? tb.ports.inputs.first?.name else { continue }
            let back = (order.firstIndex(of: w.to) ?? Int.max) <= (order.firstIndex(of: w.from) ?? -1)
            g.wires.append(GraphWire(id: GraphEditor.freshWireId(w.from, w.to, in: g), from: PortRef(w.from, fp), to: PortRef(w.to, tp), says: w.says, isSendBack: back))
        }
        return CodeImport(format: format, graph: g, unknowns: unknowns, recipeId: id, title: title, ignored: ignored, order: order)
    }

    // MARK: Fixes

    /// Confirms a ghost step: who plays it (code, a small model, a language model, a builder agent) and, for a model,
    /// which one. It becomes a role block in the file.
    public mutating func confirm(_ step: String, as kind: BlockKind, model: String? = nil, agent: String? = nil) throws {
        guard let i = graph.ghosts.firstIndex(where: { $0.id == step }) else { throw Refusal(message: "\(step) is not a ghost") }
        guard [.code, .small, .lm, .agent].contains(kind) else { throw Refusal(message: "a step is played by code, a small model, a language model or an agent") }
        var b = graph.ghosts.remove(at: i)
        b.kind = kind; b.label = step; b.sub = model ?? (kind == .code ? "code" : nil)
        b.properties["imported_from"] = nil
        let mine = order.firstIndex(of: step) ?? Int.max
        let at = graph.blocks.firstIndex { (order.firstIndex(of: $0.id) ?? -1) > mine || $0.typeRef?.part != .role } ?? graph.blocks.count
        graph.blocks.insert(b, at: at)
        let by = kind == .code ? "code" : kind == .small ? "small-model" : "model"
        graph.roles.removeAll { $0.id == step }
        graph.roles.append(GraphRole(id: step, by: by, agent: agent, model: kind == .code ? nil : model, properties: ["does": .string("the \(step) step")]))
        unknowns.removeAll { $0.kind == .player && $0.target == step }
        if kind != .code && model == nil && agent == nil { unknowns.append(Unknown(kind: .model, target: step, said: "no model named for \(step)")) }
    }

    /// Pins the model a step's role runs.
    public mutating func setModel(_ step: String, _ model: String) throws {
        guard let i = graph.roles.firstIndex(where: { $0.id == step }) else { throw Refusal(message: "no role \(step)") }
        graph.roles[i].model = model
        unknowns.removeAll { $0.kind == .model && $0.target == step }
    }

    /// Sets a branch's condition (decided by code; the source's words stay in `says`).
    public mutating func decide(_ wire: WireID, _ c: Condition) throws {
        guard let i = graph.wires.firstIndex(where: { $0.id == wire }) else { throw Refusal(message: "no wire \(wire)") }
        graph.wires[i].when = graph.wires[i].isSendBack ? .all([c, .roundsLeft]) : c
        unknowns.removeAll { ($0.kind == .condition || $0.kind == .fanOut || $0.kind == .route) && $0.target == wire }
    }

    /// Draws a wire the source left to run time (a route function with no map): `from` → `to`, optionally conditional.
    public mutating func connect(_ from: String, to: String, when: Condition? = nil) throws {
        guard let fb = graph.block(from), let tb = graph.block(to) else { throw Refusal(message: "no block \(graph.block(from) == nil ? from : to)") }
        guard let o = fb.ports.outputs.first(where: { o in tb.ports.inputs.contains { $0.name == o.name } }) ?? fb.ports.outputs.first(where: { $0.name != "result" }) ?? fb.ports.outputs.first,
              let i = tb.ports.inputs.first(where: { $0.name == o.name }) ?? tb.ports.inputs.first, o.type.feeds(i.type) else {
            throw Refusal(message: "\(from) has no output \(to) can take")
        }
        let back = (order.firstIndex(of: to) ?? Int.max) <= (order.firstIndex(of: from) ?? -1)
        graph.wires.append(GraphWire(id: GraphEditor.freshWireId(from, to, in: graph), from: PortRef(from, o.name), to: PortRef(to, i.name),
                                     when: back ? .all([when, .roundsLeft].compactMap { $0 }) : when, isSendBack: back))
        unknowns.removeAll { $0.kind == .route && $0.target == from }
    }

    /// Removes a wire the person does not want (one branch of a fan-out).
    public mutating func removeWire(_ wire: WireID) throws {
        guard graph.wire(wire) != nil else { throw Refusal(message: "no wire \(wire)") }
        let from = graph.wire(wire)?.from.block
        graph.wires.removeAll { $0.id == wire }
        unknowns.removeAll { ($0.kind == .fanOut && ($0.target == wire || $0.target == from)) || $0.target == wire }
    }

    /// The budget frame round every block (minutes, dollars and the round limit loops count).
    public mutating func setBudget(minutes: Double, dollars: Double, rounds: Int) {
        graph.frames.removeAll { $0.kind == .budget }
        graph.frames.append(GraphFrame(id: "budget", kind: .budget, members: graph.blocks.map(\.id),
                                       budget: Budget(["minutes": .number(minutes), "dollars": .number(dollars), "rounds": .number(Double(rounds))])))
        unknowns.removeAll { $0.kind == .budget }
    }

    /// Marks a listed note (a tool, a hook, a run-time manager) as read: it stays in the role's keys.
    public mutating func acknowledge(_ id: String) { unknowns.removeAll { $0.id == id && [.tool, .hook, .process].contains($0.kind) } }

    /// The file graph (ghosts and their wires left out: they live in the layout sidecar).
    public var fileGraph: Graph {
        var g = graph
        let gids = Set(g.ghosts.map(\.id))
        g.wires.removeAll { gids.contains($0.from.block) || gids.contains($0.to.block) }
        g.ghosts = []
        return g
    }

    /// Writes the draft: `recipes/<id>.yaml` and its layout sidecar (with the ghosts still open). Refused on a
    /// read-only project or a taken id.
    @discardableResult
    public func save(project: String, id: String? = nil) throws -> String {
        if SystemProjectChecks.read(project, "system.yaml")?["read_only"]?.bool == true {
            throw Refusal(message: "the project is read-only: copy it to a project of your own to import into it")
        }
        let rid = id ?? recipeId
        let rel = "recipes/\(rid).yaml"
        let url = URL(fileURLWithPath: project).appendingPathComponent(rel)
        if FileManager.default.fileExists(atPath: url.path) { throw Refusal(message: "\(rel) exists: pick another id") }
        var fg = fileGraph
        if rid != recipeId { fg.settings["recipe"] = .string(rid) }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try RecipeCodec().file(from: fg, preserving: nil).write(to: url, options: .atomic)
        try CanvasSidecars.writeLayout(graph, GraphLayout(ghosts: graph.ghosts), definition: url)
        let layoutRel = "recipes/" + LayoutSidecar.url(for: url).lastPathComponent
        _ = try? ProjectManifest.refresh(project: project, paths: [rel, layoutRel],
                                         added: [rel: .init(path: rel, dataClass: "synthetic", source: "imported from a \(format.rawValue) definition", licence: "same as the source"),
                                                 layoutRel: .init(path: layoutRel, dataClass: "synthetic", source: "imported from a \(format.rawValue) definition", licence: "same as the source")])
        return rel
    }

    // MARK: Examples (written for this repo from each format's public description)

    public static let examples: [Format: String] = [
        .labPipeline: """
        # A lab plug-in for a made-up "tariff watch" lab. The engine runs its usual four nodes;
        # this lab supplies signal, situation and routing hooks but no reasoning hook yet.
        from labs_core.plugin import Lab

        from tariff_watch.hooks import TariffSignals, TariffSituation, route_to_owner

        LAB = Lab(
            name="tariff-watch",
            title="Tariff watch",
            slug="tariff-watch",
            case_api=True,
            signal=TariffSignals(),
            situation=TariffSituation(),
            routing=route_to_owner,
            mcp_tools=lambda: [],
            data_dirs={"tariffs": "data/tariffs"},
        )
        """,
        .stateGraph: """
        # A small support-desk graph: classify, look things up, draft a reply, a person checks it.
        from langgraph.graph import StateGraph, START, END

        from desk.nodes import classify_ticket, search_docs, draft_reply, grade_reply, escalate

        builder = StateGraph(DeskState)
        builder.add_node("classify", classify_ticket)
        builder.add_node("search", search_docs)
        builder.add_node("draft", draft_reply)
        builder.add_node("grade", grade_reply)
        builder.add_node("triage", escalate)
        builder.add_node("human_review", lambda s: s)

        builder.add_edge(START, "classify")
        builder.add_conditional_edges("classify", pick_route, {"question": "search", "complaint": "triage"})
        builder.add_edge("search", "draft")
        builder.add_edge("draft", "grade")
        builder.add_conditional_edges("grade", is_good_enough, {"retry": "draft", "ok": "human_review"})
        builder.add_conditional_edges("triage", who_handles)
        builder.add_edge("human_review", END)

        graph = builder.compile(interrupt_before=["human_review"])
        """,
        .crew: """
        # A two-agent research crew: one researches, one writes; a person reads the draft.
        process: sequential
        agents:
          researcher:
            role: Market researcher
            goal: Find the three facts that matter about the topic
            backstory: Reads widely and cites everything.
            llm: anthropic/claude-sonnet-4-5
            tools: [web_search, read_url]
          writer:
            role: Writer
            goal: Turn the facts into a one-page brief
            backstory: Writes plainly.
        tasks:
          research_task:
            description: Research the topic and list the key facts with sources.
            expected_output: Three facts, each with a source link.
            agent: researcher
          write_task:
            description: Write a one-page brief from the facts.
            expected_output: A one-page brief in Markdown.
            agent: writer
            context: [research_task]
            human_input: true
          publish_task:
            description: Publish the brief to the team wiki.
            expected_output: The page's address.
            agent: publisher
        """,
    ]
}

// MARK: - Python text

enum PythonText {
    /// The text without `#` comments (a `#` inside quotes is kept).
    static func stripComments(_ text: String) -> String {
        text.components(separatedBy: "\n").map { line -> String in
            var out = "", quote: Character? = nil
            for ch in line {
                if let q = quote { out.append(ch); if ch == q { quote = nil }; continue }
                if ch == "\"" || ch == "'" { quote = ch; out.append(ch); continue }
                if ch == "#" { break }
                out.append(ch)
            }
            return out
        }.joined(separator: "\n")
    }

    static func matches(_ pattern: String, _ text: String) -> [[String?]] {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else { return [] }
        return re.matches(in: text, range: NSRange(text.startIndex..., in: text)).map { m in
            (0..<m.numberOfRanges).map { i in Range(m.range(at: i), in: text).map { String(text[$0]) } }
        }
    }

    /// A quoted string's contents, or the bare word (START, END, a function name).
    static func unquote(_ s: String) -> String {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.count >= 2, let f = t.first, f == "\"" || f == "'", t.last == f { return String(t.dropFirst().dropLast()) }
        return t
    }

    /// The items of a Python list literal `["a", 'b', END]`.
    static func list(_ s: String) -> [String] {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.hasPrefix("["), t.hasSuffix("]") else { return [unquote(t)] }
        return t.dropFirst().dropLast().split(separator: ",").map { unquote(String($0)) }.filter { !$0.isEmpty }
    }

    /// The pairs of a Python dict literal `{"a": "b", "c": END}`.
    static func dict(_ s: String) -> [(String, String)] {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.hasPrefix("{"), t.hasSuffix("}") else { return [] }
        return t.dropFirst().dropLast().split(separator: ",").compactMap { pair in
            let kv = pair.split(separator: ":", maxSplits: 1)
            guard kv.count == 2 else { return nil }
            return (unquote(String(kv[0])), unquote(String(kv[1])))
        }
    }

    /// `name=value` arguments of the first call to `callee(…)` (one level of nesting; values as written).
    static func keywordArguments(of callee: String, in text: String) -> [(String, String)]? {
        guard let r = text.range(of: callee + "(") ?? text.range(of: callee + " (") else { return nil }
        var depth = 1, i = r.upperBound, args = "", quote: Character? = nil
        while i < text.endIndex, depth > 0 {
            let ch = text[i]
            if let q = quote { if ch == q { quote = nil } } else if ch == "\"" || ch == "'" { quote = ch }
            else if "([{".contains(ch) { depth += 1 } else if ")]}".contains(ch) { depth -= 1 }
            if depth > 0 { args.append(ch) }
            i = text.index(after: i)
        }
        // Split on top-level commas.
        var parts: [String] = [], cur = "", d = 0
        quote = nil
        for ch in args {
            if let q = quote { if ch == q { quote = nil } } else if ch == "\"" || ch == "'" { quote = ch }
            else if "([{".contains(ch) { d += 1 } else if ")]}".contains(ch) { d -= 1 }
            if ch == ",", d == 0, quote == nil { parts.append(cur); cur = ""; continue }
            cur.append(ch)
        }
        parts.append(cur)
        return parts.compactMap { p in
            let kv = p.split(separator: "=", maxSplits: 1)
            guard kv.count == 2 else { return nil }
            let k = kv[0].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !k.isEmpty, k.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }) else { return nil }
            return (k, kv[1].trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }
}

// MARK: - Python state graph

enum StateGraphReader {
    /// Words in a node's name or function that say who plays it. Anything else is a ghost.
    static let lmWords = ["llm", "model", "chat", "agent", "reason", "draft", "write", "summar", "generat", "answer", "plan", "critic", "judge", "grade", "classif", "reply", "respond", "think"]
    static let codeWords = ["tool", "fetch", "retriev", "search", "parse", "route", "router", "validat", "load", "save", "format", "score", "compute", "verify", "lookup", "store", "index"]
    static let personWords = ["human", "review", "approv", "feedback", "person", "manual"]

    static func kind(_ name: String, _ fn: String?) -> BlockKind? {
        let s = (name + " " + (fn ?? "")).lowercased()
        if personWords.contains(where: s.contains) { return .person }
        if lmWords.contains(where: s.contains) { return .lm }
        if codeWords.contains(where: s.contains) { return .code }
        return nil
    }

    struct Edge { var from: String; var to: String; var key: String?; var router: String? }

    static func read(_ text: String, name: String?) throws -> CodeImport {
        let code = PythonText.stripComments(text)
        var nodes: [(id: String, fn: String?)] = []
        for m in PythonText.matches(#"\.add_node\(\s*(["'][^"']+["']|[A-Za-z_][\w\.]*)\s*(?:,\s*([A-Za-z_][\w\.]*|lambda[^\n)]*))?"#, code) {
            guard let a = m[1] else { continue }
            let quoted = a.hasPrefix("\"") || a.hasPrefix("'")
            let id = CodeImport.stepId(PythonText.unquote(a))
            let fn = quoted ? m[2].map { $0.hasPrefix("lambda") ? "lambda" : $0 } : a
            if !nodes.contains(where: { $0.id == id }) { nodes.append((id, fn)) }
        }
        guard !nodes.isEmpty else { throw CodeImport.Refusal(message: "no add_node calls: not a state graph") }
        let ids = Set(nodes.map(\.id))
        func ref(_ s: String) -> String {
            let u = PythonText.unquote(s)
            return u == "START" ? "START" : u == "END" ? "END" : CodeImport.stepId(u)
        }
        var edges: [Edge] = [], joins: [String: [String]] = [:], unknowns: [CodeImport.Unknown] = [], ignored: [String] = []
        for m in PythonText.matches(#"\.add_edge\(\s*(\[[^\]]*\]|["'][^"']+["']|START|END)\s*,\s*(["'][^"']+["']|START|END)\s*\)"#, code) {
            guard let a = m[1], let b = m[2] else { continue }
            let to = ref(b)
            let froms = PythonText.list(a).map(ref)
            if froms.count > 1 { joins[to, default: []] += froms }
            for f in froms { edges.append(Edge(from: f, to: to)) }
        }
        for m in PythonText.matches(#"\.add_conditional_edges\(\s*(["'][^"']+["']|START)\s*,\s*([A-Za-z_][\w\.]*|lambda[^,]*)\s*(?:,\s*(\{[^}]*\}|\[[^\]]*\]))?\s*\)"#, code) {
            guard let a = m[1], let fn = m[2] else { continue }
            let from = ref(a)
            if let mapping = m[3] {
                if mapping.hasPrefix("{") { for (k, v) in PythonText.dict(mapping) { edges.append(Edge(from: from, to: ref(v), key: k, router: fn)) } }
                else { for v in PythonText.list(mapping) { edges.append(Edge(from: from, to: ref(v), key: v, router: fn)) } }
            } else {
                unknowns.append(.init(kind: .route, target: from, said: "\(fn) picks the next node at run time; no route map is written, so no wire is drawn"))
            }
        }
        for m in PythonText.matches(#"\.set_entry_point\(\s*(["'][^"']+["'])\s*\)"#, code) { if let a = m[1] { edges.append(Edge(from: "START", to: ref(a))) } }
        for m in PythonText.matches(#"\.set_finish_point\(\s*(["'][^"']+["'])\s*\)"#, code) { if let a = m[1] { edges.append(Edge(from: ref(a), to: "END")) } }
        var interrupts = Set<String>()
        for m in PythonText.matches(#"interrupt_before\s*=\s*(\[[^\]]*\])"#, code) { if let a = m[1] { interrupts.formUnion(PythonText.list(a).map(ref)) } }
        for m in PythonText.matches(#"\.(add_sequence|set_conditional_entry_point|add_node_with_retry)\("#, code) { if let c = m[1] { ignored.append("\(c)(…)") } }

        let entry = edges.first { $0.from == "START" }?.to ?? nodes[0].id
        // Reading order: from the entry, breadth first along edges, then any node not reached.
        var order: [String] = [], queue = [entry]
        while !queue.isEmpty {
            let n = queue.removeFirst()
            guard ids.contains(n), !order.contains(n) else { continue }
            order.append(n)
            queue += edges.filter { $0.from == n }.map(\.to)
        }
        order += nodes.map(\.id).filter { !order.contains($0) }

        let fnOf = Dictionary(nodes.map { ($0.id, $0.fn) }, uniquingKeysWith: { a, _ in a })
        // People: a node named for a person, or one the graph pauses before (interrupt_before) → a gate.
        var gateIds = Set<String>(), ghosts: [(id: String, kind: BlockKind, said: String, stage: JSONValue)] = []
        var roles: [String: JSONValue] = [:], stages: [JSONValue] = []
        let routerOuts = Dictionary(grouping: edges.filter { $0.key != nil }, by: \.from).mapValues { es in es.compactMap(\.key) }
        func ports(_ id: String) -> (ins: [JSONValue], outs: [JSONValue]) {
            var outs = [RecipeTypes.port("state", .untyped)]
            if let keys = routerOuts[id] { outs.append(RecipeTypes.port("route", .untyped, keys)) }
            return ([RecipeTypes.port("state", .untyped)], outs)
        }
        for id in order {
            let fn = fnOf[id] ?? nil
            let k: BlockKind? = interrupts.contains(id) ? .person : kind(id, fn)
            let (ins, outs) = ports(id)
            var extra: [String: JSONValue] = [:]
            if let fn { extra["function"] = .string(fn) }
            if k == .person { gateIds.insert(id); continue }
            let st = RecipeTypes.stage(id, id, ins: ins, outs: outs, extra)
            guard let k else {
                ghosts.append((id, .lm, "function \(fn ?? "none"): code, a model or a person?", st))
                unknowns.append(.init(kind: .player, target: id, said: "node \(id) runs \(fn ?? "a function") — the name does not say whether code, a model or a person plays it"))
                continue
            }
            stages.append(st)
            if k == .code { roles[id] = RecipeTypes.role("code", ["does": .string("node \(id) (\(fn ?? "function"))")]) }
            else {
                roles[id] = RecipeTypes.role("model", ["does": .string("node \(id) (\(fn ?? "function"))")])
                unknowns.append(.init(kind: .model, target: id, said: "node \(id) calls a model the code does not pin"))
            }
        }
        let ghostIds = Set(ghosts.map(\.id))
        func target(_ to: String) -> String { to == "END" ? "finish" : to }
        // Transitions (and gate routes) from the edges.
        var trs: [JSONValue] = [], ghostWires: [(from: String, to: String, says: String?)] = [], gates: [JSONValue] = []
        let outCount = Dictionary(grouping: edges.filter { $0.from != "START" && $0.key == nil }, by: \.from).mapValues(\.count)
        var hasLoop = false
        for e in edges where e.from != "START" && !gateIds.contains(e.from) {
            let to = target(e.to)
            let back = (order.firstIndex(of: e.to) ?? Int.max) <= (order.firstIndex(of: e.from) ?? -1)
            if ghostIds.contains(e.from) || ghostIds.contains(e.to) { ghostWires.append((e.from, to, e.router.map { "\($0) → \(e.key ?? "")" })); continue }
            var when: JSONValue? = nil
            if let key = e.key { when = RecipeTypes.obj([("output", "route"), ("equals", .string(key)), ("rounds_left", back ? .bool(true) : nil)]) }
            else if back { when = RecipeTypes.obj([("rounds_left", .bool(true))]) }
            if back { hasLoop = true }
            trs.append(RecipeTypes.tr(e.from, to, when, e.router.map { "\($0) says \(e.key ?? "")" }))
            if e.key == nil, (outCount[e.from] ?? 0) > 1 {
                unknowns.append(.init(kind: .fanOut, target: "\(e.from)>\(to)", said: "\(e.from) has \(outCount[e.from]!) plain edges: they run in parallel there, a recipe transition picks one"))
            }
        }
        for gid in order where gateIds.contains(gid) {
            var next = edges.first { $0.from == gid }.map { target($0.to) } ?? "finish"
            if ghostIds.contains(next) { ghostWires.append((gid, next, nil)); next = "finish" }
            gates.append(RecipeTypes.obj([("id", .string(gid)), ("asks", "a person"), ("shows", RecipeTypes.arr(["state"])), ("answers", RecipeTypes.arr(["approve", "reject"])),
                                          ("on_approve", .string(next)), ("on_reject", "end"),
                                          ("says", .string(interrupts.contains(gid) ? "the graph pauses before \(gid) for a person" : "node \(gid) is a person's step"))]))
        }
        for (to, froms) in joins {
            guard let i = stages.firstIndex(where: { $0["id"]?.string == to }) else { continue }
            stages[i] = stages[i].setting(["waits_for": RecipeTypes.arr(froms)])
        }
        unknowns.append(.init(kind: .budget, target: "budget", said: hasLoop ? "the graph loops and sets no limit: give rounds, minutes and dollars" : "the code sets no budget: minutes and dollars are yours to set"))
        let lead = order.first { !ghostIds.contains($0) && !gateIds.contains($0) } ?? order[0]
        let title = name ?? PythonText.matches(#"(\w+)\s*=\s*StateGraph\("#, code).first?[1].map { "\($0) graph" } ?? "Imported state graph"
        let id = CodeImport.slug(title)
        let tree = RecipeTypes.top(id, title, kind: "system", pattern: nil, lead: lead, sources: ["intake"], roles: roles, stages: stages,
                                   transitions: trs, gates: gates, finish: RecipeTypes.obj([("check", "the graph reaches END"), ("result", "record")]),
                                   budget: .object([:]), summary: "Imported from a Python state graph (\(nodes.count) nodes, \(edges.count) edges).")
        return try CodeImport.assemble(format: .stateGraph, id: id, title: title, tree: tree, ghosts: ghosts, ghostWires: ghostWires, order: order,
                                       unknowns: unknowns, ignored: ignored)
    }
}

// MARK: - Lab pipeline

enum LabPipelineReader {
    /// The hooks the engine's four nodes call, and what each node needs.
    static let known: Set<String> = ["name", "title", "slug", "version", "service_name", "build_graph", "case_api", "investigate_request",
                                     "signal", "situation", "frames", "reasoning", "routing", "citation_verifier", "adjudicator_prompt"]

    static func read(_ text: String, name: String?) throws -> CodeImport {
        let code = PythonText.stripComments(text)
        guard let args = PythonText.keywordArguments(of: "Lab", in: code) else { throw CodeImport.Refusal(message: "no Lab(…) call: not a lab plug-in") }
        let kw = Dictionary(args, uniquingKeysWith: { a, _ in a })
        func has(_ k: String) -> Bool { kw[k].map { $0 != "None" } ?? false }
        let labName = kw["name"].map(PythonText.unquote) ?? "lab"
        let title = name ?? kw["title"].map(PythonText.unquote) ?? labName
        // A lab with its own graph (build_graph names a function and the file adds nodes) is read as a state graph.
        if has("build_graph"), code.contains(".add_node(") {
            var imp = try StateGraphReader.read(text, name: title)
            imp.format = .labPipeline
            imp.ignored += args.map(\.0).filter { !known.contains($0) }.map { "Lab.\($0)" }
            return imp
        }
        var unknowns: [CodeImport.Unknown] = []
        var roles: [String: JSONValue] = [:], stages: [JSONValue] = [], ghosts: [(id: String, kind: BlockKind, said: String, stage: JSONValue)] = []
        func p(_ n: String, _ t: PortType) -> JSONValue { RecipeTypes.port(n, t) }
        // The engine's pipeline: observer → reasoner → executor → learner (labs-core graph/pipeline), each fed by hooks.
        let plan: [(id: String, kind: BlockKind, hooks: [String], ins: [JSONValue], outs: [JSONValue], does: String)] = [
            ("observer", .code, ["signal", "situation"], [p("request", .request)], [p("signals", .fields)], "inputs → signals → the situation (the lab's signal and situation hooks)"),
            ("reasoner", .lm, ["reasoning", "frames"], [p("signals", .fields)], [p("warrant", .warrant), p("citations", .citations)], "frames and evidence rounds → a hypothesis and its warrant"),
            ("executor", .code, ["citation_verifier", "routing"], [p("citations", .citations), p("warrant", .warrant)], [p("verified", .verified), p("queue", .queue)],
             "proves every citation and routes the case to a reviewer"),
            ("learner", .code, [], [p("verified", .verified)], [p("record", .record)], "writes what the case taught to the record"),
        ]
        let defaults: Set<String> = ["citation_verifier", "routing"]       // the engine has its own
        for s in plan {
            var extra: [String: JSONValue] = [:]
            let given = s.hooks.filter(has)
            for h in given { extra["hook_\(h)"] = .string(kw[h] ?? "") }
            let st = RecipeTypes.stage(s.id, s.id, ins: s.ins, outs: s.outs, extra)
            let needed = s.hooks.filter { !defaults.contains($0) }
            if !needed.isEmpty, needed.allSatisfy({ !has($0) }) {
                ghosts.append((s.id, s.kind, "the lab gives no \(needed.joined(separator: " or ")) hook", st))
                unknowns.append(.init(kind: .player, target: s.id, said: "\(s.id) needs the lab's \(needed.joined(separator: " or ")) hook, and this lab gives none"))
                continue
            }
            stages.append(st)
            roles[s.id] = RecipeTypes.role(s.kind == .lm ? "model" : "code", ["does": .string(s.does)])
            if s.kind == .lm { unknowns.append(.init(kind: .model, target: s.id, said: "the engine takes the model per run (run_investigation(model=…)); pin one for the recipe")) }
        }
        if !has("routing") { unknowns.append(.init(kind: .hook, target: "routing", said: "no routing hook: every case goes to reviewer \"unassigned\"")) }
        for h in ["frames", "adjudicator_prompt"] where has(h) && !stages.contains(where: { $0["hook_\(h)"] != nil }) {
            unknowns.append(.init(kind: .hook, target: h, said: "\(h) = \(kw[h] ?? "") is kept as a key of the reasoner"))
        }
        let ghostIds = Set(ghosts.map(\.id))
        let order = plan.map(\.id)
        var trs: [JSONValue] = [], ghostWires: [(from: String, to: String, says: String?)] = []
        for (a, b) in zip(order, order.dropFirst() + ["finish"]) {
            if ghostIds.contains(a) || ghostIds.contains(b) { ghostWires.append((a, b, nil)) } else { trs.append(RecipeTypes.tr(a, b)) }
        }
        unknowns.append(.init(kind: .budget, target: "budget", said: "the lab sets no budget per case: minutes and dollars are yours to set"))
        let id = CodeImport.slug(labName)
        let ignored = args.map(\.0).filter { !known.contains($0) }.map { "Lab.\($0)" }
        let tree = RecipeTypes.top(id, title, kind: "system", pattern: "pipeline", lead: order.first { !ghostIds.contains($0) } ?? "learner", sources: ["intake"],
                                   roles: roles, stages: stages, transitions: trs,
                                   finish: RecipeTypes.obj([("check", .string("a case written to the record and routed to \(has("routing") ? "the reviewer \(kw["routing"]!) names" : "a reviewer")")), ("result", "record")]),
                                   budget: .object([:]), summary: "Imported from the lab plug-in \(labName) (the engine's four-node pipeline).")
        return try CodeImport.assemble(format: .labPipeline, id: id, title: title, tree: tree, ghosts: ghosts, ghostWires: ghostWires, order: order, unknowns: unknowns, ignored: ignored)
    }
}

// MARK: - Crew

enum CrewReader {
    static func isCrew(_ v: JSONValue) -> Bool {
        if v["tasks"]?.object.isEmpty == false || v["agents"]?.object.isEmpty == false { return true }
        let o = v.object
        return !o.isEmpty && o.values.allSatisfy { $0["description"] != nil && $0["expected_output"] != nil }
    }

    static func read(_ text: String, name: String?) throws -> CodeImport {
        let v: JSONValue
        do { v = try ProjectYAML.parse(text) } catch { throw CodeImport.Refusal(message: "the crew does not read: \((error as? LocalizedError)?.errorDescription ?? "\(error)")") }
        guard isCrew(v) else { throw CodeImport.Refusal(message: "not a crew: it needs tasks (with description and expected_output) and agents") }
        return try build(v, name: name, textOrder: keyOrder(text, under: v["tasks"] != nil ? "tasks" : nil))
    }

    /// The keys of a map in the order the text writes them (top level, or under `section:`).
    static func keyOrder(_ text: String, under section: String?) -> [String] {
        var inSection = section == nil, indent: Int? = section == nil ? 0 : nil, out: [String] = []
        for line in text.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            let pre = line.prefix { $0 == " " }.count
            if let s = section, pre == 0 { inSection = line.hasPrefix(s + ":"); continue }
            guard inSection else { continue }
            if indent == nil { indent = pre }
            guard pre == indent, !trimmed.hasPrefix("-"), let colon = trimmed.firstIndex(of: ":") else { continue }
            out.append(PythonText.unquote(String(trimmed[..<colon])))
        }
        return out
    }

    /// Keys in the order the file writes them (ProjectYAML keeps no order, so the text is read again for it).
    static func ordered(_ m: [String: JSONValue], hint: [String]) -> [String] {
        hint.filter { m[$0] != nil } + m.keys.sorted().filter { !hint.contains($0) }
    }

    static func build(_ v: JSONValue, name: String?, textOrder: [String] = []) throws -> CodeImport {
        let agents = v["agents"]?.object ?? [:]
        let tasksMap = v["tasks"]?.object ?? (v["agents"] == nil ? v.object : [:])
        guard !tasksMap.isEmpty else { throw CodeImport.Refusal(message: "the crew has no tasks") }
        // Task order: a task's `context` comes before it; otherwise by name (YAML maps carry no order here).
        var order: [String] = []
        func visit(_ t: String, _ path: Set<String>) {
            guard !order.contains(t), !path.contains(t), let task = tasksMap[t] else { return }
            for c in task["context"]?.strings ?? [] { visit(c, path.union([t])) }
            order.append(t)
        }
        for t in ordered(tasksMap, hint: textOrder) { visit(t, []) }
        var unknowns: [CodeImport.Unknown] = [], roles: [String: JSONValue] = [:], stages: [JSONValue] = [], gates: [JSONValue] = []
        var ghosts: [(id: String, kind: BlockKind, said: String, stage: JSONValue)] = []
        let doc = RecipeTypes.port("context", .document), out = RecipeTypes.port("output", .document)
        var rolesUsed = Set<String>()
        for t in order {
            let task = tasksMap[t]!
            let sid = CodeImport.stepId(t)
            let agentKey = task["agent"]?.string
            var extra: [String: JSONValue] = ["does": .string(task["description"]?.string ?? t)]
            if let e = task["expected_output"]?.string { extra["expected_output"] = .string(e) }
            if let c = task["context"]?.strings, !c.isEmpty { extra["context"] = RecipeTypes.arr(c.map(CodeImport.stepId)) }
            guard let ak = agentKey, let a = agents[ak] else {
                let st = RecipeTypes.stage(sid, sid, ins: [doc], outs: [out], extra)
                ghosts.append((sid, .lm, agentKey.map { "agent \($0) is not in the crew" } ?? "no agent named", st))
                unknowns.append(.init(kind: .player, target: sid, said: agentKey.map { "task \(t) names agent \($0), which the crew does not define" } ?? "task \(t) names no agent"))
                continue
            }
            let rid = CodeImport.stepId(ak)
            stages.append(RecipeTypes.stage(sid, rid, ins: [doc], outs: [out], extra))
            if !rolesUsed.contains(rid) {
                rolesUsed.insert(rid)
                var re: [String: JSONValue] = ["does": .string(a["goal"]?.string ?? a["role"]?.string ?? ak)]
                if let r = a["role"]?.string { re["title"] = .string(r) }
                if let b = a["backstory"]?.string { re["backstory"] = .string(b) }
                if let tools = a["tools"]?.strings, !tools.isEmpty {
                    re["tools"] = RecipeTypes.arr(tools)
                    unknowns.append(.init(kind: .tool, target: rid, said: "\(ak) uses tools \(tools.joined(separator: ", ")): give the role its permissions in the agent builder"))
                }
                let model = a["llm"]?.string
                roles[rid] = RecipeTypes.role("model", model: model, re)
                if model == nil { unknowns.append(.init(kind: .model, target: rid, said: "agent \(ak) names no llm (the crew's default model is not written down)")) }
            }
            if task["human_input"]?.bool == true {
                gates.append(RecipeTypes.obj([("id", .string("\(sid)_review")), ("asks", "a person"), ("shows", RecipeTypes.arr(["output"])),
                                              ("answers", RecipeTypes.arr(["approve", "reject"])), ("on_reject", "end"),
                                              ("says", .string("human_input: a person reads \(t)'s output"))]))
            }
        }
        let ghostIds = Set(ghosts.map(\.id))
        let sids = order.map(CodeImport.stepId)
        // Sequential: each task hands to the next (through its review gate when it has one).
        var trs: [JSONValue] = [], ghostWires: [(from: String, to: String, says: String?)] = []
        for (i, s) in sids.enumerated() {
            let next = i + 1 < sids.count ? sids[i + 1] : "finish"
            let gate = gates.firstIndex { $0["id"]?.string == "\(s)_review" }
            if let gi = gate {
                gates[gi] = gates[gi].setting(["on_approve": .string(ghostIds.contains(next) ? "finish" : next)])
                if ghostIds.contains(next) { ghostWires.append(("\(s)_review", next, nil)) }
                if !ghostIds.contains(s) { trs.append(RecipeTypes.tr(s, "\(s)_review")) }
                continue
            }
            if ghostIds.contains(s) || ghostIds.contains(next) { ghostWires.append((s, next, nil)) } else { trs.append(RecipeTypes.tr(s, next)) }
        }
        if v["process"]?.string?.lowercased() == "hierarchical" {
            unknowns.append(.init(kind: .process, target: "process", said: "a manager model picks the order at run time\(v["manager_llm"]?.string.map { " (\($0))" } ?? ""); the draft keeps the written order"))
        }
        unknowns.append(.init(kind: .budget, target: "budget", said: "the crew sets no budget: minutes and dollars are yours to set"))
        let title = name ?? v["name"]?.string ?? "Imported crew"
        let id = CodeImport.slug(title)
        let lead = stages.first?["role"]?.string ?? sids.first ?? "lead"
        let tree = RecipeTypes.top(id, title, kind: "system", pattern: nil, lead: lead, sources: ["intake"], roles: roles, stages: stages, transitions: trs, gates: gates,
                                   finish: RecipeTypes.obj([("check", .string(tasksMap[order.last!]?["expected_output"]?.string ?? "the last task's output")), ("result", "record")]),
                                   budget: .object([:]), summary: "Imported from a crew (\(agents.count) agents, \(tasksMap.count) tasks).")
        var imp = try CodeImport.assemble(format: .crew, id: id, title: title, tree: tree, ghosts: ghosts, ghostWires: ghostWires, order: sids,
                                          unknowns: unknowns, ignored: v.object.keys.filter { !["agents", "tasks", "process", "manager_llm", "name"].contains($0) }.sorted())
        imp.ignored += agents.keys.filter { !rolesUsed.contains(CodeImport.stepId($0)) }.sorted().map { "agent \($0) (no task)" }
        return imp
    }
}

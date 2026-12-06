import Foundation

// LAB-2622 · LAB-2623 · LAB-2642 · LAB-2523 · V2 F5 · Agents Build: the agent builder (design reference V2 § 9, § 9.3,
// § 11.4, D31, D38; screens 03-1 and 00-2). The agent sits in the middle and its six parts are slots around it:
// Model, Harness, Instructions, Context (tools and data), Permissions, Exam. A type picker sets the agent type (§ 9);
// changing type re-checks the slots (an Interpreter without a citations input is refused). A second model dropped on
// the Model slot is compared side by side on the samples; nothing changes until one is picked (D38), and C2 runs on the
// Model slot for every recipe the agent plays in. The Instructions slot is a prompt strip: sections reorder, context
// chips (`{{name}}` or `{{name:type}}`) are type-checked against the agent's inputs and context, and an edit makes a
// new version (the file's `version`, with the earlier text kept in `instructions_history`). Permissions are tiles:
// read / write / call × resources; a write beyond what the agent's recipes write turns red.
//
// The builder edits `agents/<id>.yaml` (D69 JSON) and, when a model is picked, the `model` of every recipe role the
// agent plays, so the files stay in step. Saves lay the new values over the files as written (`ProjectEdits`).

public enum AgentSlot: String, CaseIterable, Sendable, Identifiable {
    case model, harness, instructions, context, permissions, exam
    public var id: String { rawValue }
    public var title: String { rawValue.capitalized }
}

public struct AgentSlotState: Equatable, Sendable {
    public var slot: AgentSlot
    public var filled: Bool
    public var value: String
    /// A problem on the slot (red), e.g. "missing" on an empty Exam.
    public var problem: String?
    /// The slot's wire chip ("plays it", "citations", "missing").
    public var chip: String?
}

/// One model as the Model slot shows it.
public struct ModelSlotInfo: Equatable, Sendable {
    public var model: String
    public var kind: String
    public var serving: String
    public var allowed: [String]
    public var costTier: String
    /// On the emulator: "mock · recorded replies" or "real".
    public var onTarget: String
    public var hosted: Bool
}

/// The data check on the Model slot (C2): passes, or why not.
public struct ModelDataCheck: Equatable, Sendable {
    public var passes: Bool
    public var headline: String
    public var detail: String
    public var problems: [String]
}

/// Two models side by side on the samples that reach this agent (D38).
public struct ModelCompare: Equatable, Sendable {
    public struct Row: Equatable, Sendable, Identifiable {
        public var id: String { sample }
        public var sample: String
        public var current: String
        public var candidate: String
    }
    public var current: ModelSlotInfo
    public var candidate: ModelSlotInfo
    public var currentCheck: ModelDataCheck
    public var candidateCheck: ModelDataCheck
    public var rows: [Row]
}

public struct PromptSection: Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var body: String
}

/// A context chip in the prompt and what it resolves to.
public struct PromptChip: Equatable, Sendable, Identifiable {
    public var id: String { "\(section):\(name)" }
    public var section: String
    public var name: String
    public var declared: PortType?
    /// The type it resolves to: an input port's type, or `context` for a tools-and-context item.
    public var resolved: String?
    public var ok: Bool
    public var problem: String?
}

public struct PermissionTile: Equatable, Sendable, Identifiable {
    public enum Verb: String, CaseIterable, Sendable { case read, write, call }
    public var id: String { verb.rawValue + ":" + resource }
    public var verb: Verb
    public var resource: String
    public var on: Bool
    /// A write beyond what the agent's recipes write (red).
    public var beyondRecipe: Bool
    public var why: String?
}

/// LAB-2735 · "Compare with vN": an earlier prompt against the current one, line by line.
public struct PromptVersionDiff: Equatable, Sendable {
    public enum Change: String, Sendable { case same, removed, added }
    public struct Line: Equatable, Sendable, Identifiable {
        public var id: Int
        public var change: Change
        public var text: String
    }
    public var from: Int
    public var to: Int
    public var lines: [Line]
    /// The current text is unsaved (the edit makes version `to + 1` on save).
    public var edited: Bool

    public init(from: Int, to: Int, old: String, new: String, edited: Bool = false) {
        self.from = from; self.to = to; self.edited = edited
        let a = Self.split(old), b = Self.split(new)
        var out: [Line] = []
        // A longest-common-subsequence walk keeps the lines in reading order.
        let n = a.count, m = b.count
        var lcs = Array(repeating: Array(repeating: 0, count: m + 1), count: n + 1)
        for i in stride(from: n - 1, through: 0, by: -1) {
            for j in stride(from: m - 1, through: 0, by: -1) {
                lcs[i][j] = a[i] == b[j] ? lcs[i + 1][j + 1] + 1 : max(lcs[i + 1][j], lcs[i][j + 1])
            }
        }
        var i = 0, j = 0
        while i < n || j < m {
            if i < n, j < m, a[i] == b[j] { out.append(Line(id: out.count, change: .same, text: a[i])); i += 1; j += 1 }
            else if j < m, i == n || lcs[i][j + 1] >= lcs[i + 1][j] { out.append(Line(id: out.count, change: .added, text: b[j])); j += 1 }
            else { out.append(Line(id: out.count, change: .removed, text: a[i])); i += 1 }
        }
        lines = out
    }

    /// Sections (`## ` headings) and sentences, so a reworded clause shows as one line.
    static func split(_ s: String) -> [String] {
        s.components(separatedBy: "\n").flatMap { l -> [String] in
            let t = l.trimmingCharacters(in: .whitespaces)
            if t.isEmpty { return [] }
            if t.hasPrefix("#") || t.hasPrefix("-") || t.hasPrefix("*") { return [t] }
            return t.replacingOccurrences(of: ". ", with: ".\n").replacingOccurrences(of: "; ", with: ";\n").components(separatedBy: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
    }

    public var added: Int { lines.filter { $0.change == .added }.count }
    public var removed: Int { lines.filter { $0.change == .removed }.count }
    /// "v1 → v2: 1 line added, 1 removed" · "v1 → v2: the same text".
    public var summary: String {
        let head = "v\(from) → v\(to)\(edited ? " (unsaved)" : "")"
        if added == 0 && removed == 0 { return "\(head): the same text" }
        return "\(head): \(added) line\(added == 1 ? "" : "s") added, \(removed) removed"
    }
}

public struct AgentRefusal: Error, Equatable, Sendable, LocalizedError {
    public var message: String
    public init(_ m: String) { message = m }
    public var errorDescription: String? { message }
}

public struct AgentBuilder: Sendable {
    public private(set) var project: SystemProject
    public let agentId: String
    /// `agents/<file>` (relative).
    public let file: String
    public private(set) var agent: JSONValue
    /// Recipe files edited alongside (a picked model), by relative path.
    public private(set) var recipeEdits: [String: JSONValue] = [:]
    public private(set) var dirty = false
    /// The prompt strip was edited since the last save (the save makes a new version).
    public private(set) var instructionsEdited = false
    var originalInstructions: String
    /// A prompt kept in its own Markdown file: the new text, written on save.
    var promptFileText: String?
    /// The model being compared on the Model slot (nothing changes until it is picked).
    public var comparing: String?
    /// LAB-2735: the model catalogue as edited here (the Model slot's fallback ladder), written to `models.yaml` on save.
    public private(set) var catalogueEdit: ModelCatalogueDesign?

    public init(project: SystemProject, agent id: String) throws {
        guard let f = project.folder("agents").first(where: { ($0.value["id"]?.string ?? SystemProject.stem($0.path)) == id }) else {
            throw AgentRefusal("no agent \(id) in \(project.root)/agents")
        }
        self.project = project; agentId = id; file = f.path; agent = f.value
        originalInstructions = f.value["instructions"]?.string ?? ""
    }

    public static func load(_ root: String, agent: String, readOnly: Bool = false) throws -> AgentBuilder {
        try AgentBuilder(project: SystemProject.load(root, readOnly: readOnly), agent: agent)
    }

    /// Agent ids in the project, system agents (§ 9.1) first.
    public static func agents(_ p: SystemProject) -> [String] {
        p.agents.compactMap { $0["id"]?.string }.sorted()
    }

    // MARK: Reading

    public var type: AgentType? { agent["type"]?.string.flatMap(AgentType.named) }
    /// The fourteen types of § 9 (system, then builder crews), the picker's chips.
    public static var pickerTypes: [AgentType] { Array(AgentType.all.prefix(14)) }
    public var model: String { agent["model"]?.string ?? "" }
    public var version: Int { Int(agent["version"]?.double ?? 1) }
    public var inputs: [(name: String, type: PortType)] {
        (agent["ports"]?["inputs"]?.array ?? []).compactMap { p in p["name"]?.string.map { ($0, PortType(rawValue: p["type"]?.string ?? "") ?? .any) } }
    }
    public var outputs: [(name: String, type: PortType)] {
        (agent["ports"]?["outputs"]?.array ?? []).compactMap { p in p["name"]?.string.map { ($0, PortType(rawValue: p["type"]?.string ?? "") ?? .any) } }
    }
    public var toolsContext: [String] { agent["tools_context"]?.strings ?? [] }
    public var dataClasses: [String] { agent["permissions"]?["data_classes"]?.strings ?? [] }
    var registry: CheckModelRegistry { CheckModelRegistry(json: project.any("models")) }

    /// The recipes (file, role) this agent plays.
    public var uses: [(file: String, recipe: String, role: String)] {
        project.folder("recipes").flatMap { r -> [(String, String, String)] in
            let v = recipeEdits[r.path] ?? r.value
            let id = v["recipe"]?.string ?? v["id"]?.string ?? SystemProject.stem(r.path)
            return (v["roles"]?.object ?? [:]).sorted { $0.key < $1.key }.compactMap { k, def in def["agent"]?.string == agentId ? (r.path, id, k) : nil }
        }
    }

    /// "v3 · draft · used by docket-change-to-action".
    public var versionLine: String {
        let u = Array(Set(uses.map(\.recipe))).sorted()
        return "v\(version) · \(dirty ? "edited" : (agent["status"]?.string ?? "draft")) · " + (u.isEmpty ? "in no recipe yet" : "used by " + u.joined(separator: ", "))
    }

    public func slot(_ s: AgentSlot) -> AgentSlotState {
        switch s {
        case .model:
            let m = model
            return AgentSlotState(slot: s, filled: !m.isEmpty, value: m.isEmpty ? "drop a model" : m, problem: modelCheck(m).passes ? nil : "data check fails", chip: "plays it")
        case .harness:
            let h = agent["harness"]?.string ?? ""
            return AgentSlotState(slot: s, filled: !h.isEmpty, value: h.isEmpty ? "drop a harness" : h, problem: nil, chip: nil)
        case .instructions:
            let strip = promptStrip
            let bad = chips.filter { !$0.ok }
            let file = instructionsFile
            return AgentSlotState(slot: s, filled: !strip.isEmpty, value: file.map { "\($0) · \(strip.count) sections" } ?? "\(strip.count) section\(strip.count == 1 ? "" : "s") · v\(version)",
                                  problem: bad.isEmpty ? nil : (bad.count == 1 ? "1 chip does not fit" : "\(bad.count) chips do not fit"), chip: nil)
        case .context:
            let first = inputs.first.map { "\($0.name) \($0.type.rawValue)" }
            let v = ([first].compactMap { $0 } + toolsContext).prefix(2).joined(separator: " · ")
            return AgentSlotState(slot: s, filled: !inputs.isEmpty || !toolsContext.isEmpty, value: v.isEmpty ? "drop tools or data" : v,
                                  problem: typeProblem(type), chip: type?.takes.first.map { $0 == .any ? "input" : $0.rawValue })
        case .permissions:
            let writes = agent["permissions"]?["writes"]?.strings ?? []
            let red = tiles.filter { $0.on && $0.beyondRecipe }
            return AgentSlotState(slot: s, filled: true, value: writes.isEmpty ? "writes nothing" : (writes == ["case"] ? "writes to its case only" : "writes " + writes.joined(separator: ", ")),
                                  problem: red.isEmpty ? nil : "writes beyond its recipe: " + red.map(\.resource).joined(separator: ", "), chip: nil)
        case .exam:
            let e = agent["exam"]?.string ?? ""
            let known = project.evalSets.contains { $0.definition["id"]?.string == e }
            return AgentSlotState(slot: s, filled: !e.isEmpty, value: e.isEmpty ? "drop an eval set" : e,
                                  problem: e.isEmpty ? "no exam attached: an agent without an exam can be rehearsed but never promoted in Ship" : (known ? nil : "\(e) is not an eval set in evals/sets"),
                                  chip: e.isEmpty ? "missing" : nil)
        }
    }

    /// The run bar's problems: every slot problem, errors before warnings.
    public var problems: [String] {
        AgentSlot.allCases.compactMap { s -> String? in slot(s).problem.map { "\(s.title): \($0)" } }
    }

    // MARK: Type (§ 9, D31)

    /// Why this agent does not fit a type (nil = it fits): every kind of thing the type takes must be an input.
    public func typeProblem(_ t: AgentType?) -> String? {
        guard let t else { return nil }
        let have = inputs.map(\.type)
        let missing = t.takes.filter { need in need != .any && !have.contains { $0 == need || $0.feeds(need) } }
        guard !missing.isEmpty else { return nil }
        return "a\(t.name.first.map { "AEIOU".contains($0) } == true ? "n" : "") \(t.name) takes \(missing.map(\.rawValue).joined(separator: ", ")): this agent has no \(missing.map(\.rawValue).joined(separator: " or ")) input"
    }

    public mutating func setType(_ id: String) throws {
        guard let t = AgentType.named(id) else { throw AgentRefusal("\(id) is not an agent type") }
        if let p = typeProblem(t) { throw AgentRefusal("refused: " + p + " (add it in Context first)") }
        agent = agent.setting(["type": .string(t.id)])
        dirty = true
    }

    // MARK: Model slot (D38, C2)

    public func info(_ model: String) -> ModelSlotInfo {
        let e = registry.entry(model)
        let mock = agent["emulator"]?["mock"]?.string
        let recorded = recordings.count
        let onTarget = mock != nil ? (model == self.model ? "mock · recorded replies" + (recorded > 0 ? " (\(recorded))" : "") : "mock · no recordings for this model") : (agent["emulator"]?["runs"]?.string ?? "real")
        return ModelSlotInfo(model: model, kind: e?.kind ?? "not in models.yaml", serving: e?.serving ?? "", allowed: e?.dataClasses ?? [],
                             costTier: project.models.first { $0["id"]?.string == e?.id }?["cost_tier"]?.string ?? "unknown",
                             onTarget: onTarget, hosted: e?.isHosted ?? false)
    }

    /// The models the palette offers (`models.yaml`), code last.
    public var catalogue: [ModelSlotInfo] { registry.models.filter { $0.kind != "code" }.map { info($0.id) } }

    /// C2 on the Model slot: the model in every recipe role this agent plays (the canvas check itself), and the model's
    /// allowed data classes against what the agent may see.
    public func modelCheck(_ candidate: String) -> ModelDataCheck {
        guard !candidate.isEmpty else { return ModelDataCheck(passes: false, headline: "No model", detail: "drop a model on the slot", problems: ["no model"]) }
        var problems: [String] = []
        let ctx = CheckContext.load(project: project.root, place: .agents)
        for u in uses {
            guard let v = recipeEdits[u.file] ?? project.files[u.file], let data = try? JSONSerialization.data(withJSONObject: v.any),
                  var g = try? RecipeCodec().graph(from: data) else { continue }
            g.setModel(candidate, ofRole: u.role)
            let blocks = Set(g.blocks.filter { $0.typeRef?.name == u.role }.map(\.id))
            for p in C2RestrictedDataNeverReachesAHostedModel().run(g, ctx) where !blocks.isDisjoint(with: p.blocks) {
                problems.append("\(u.recipe): \(p.message)")
            }
        }
        let e = registry.entry(candidate)
        if let e, !e.dataClasses.isEmpty {
            let missing = dataClasses.filter { c in !e.dataClasses.contains(c) && !(c == "synthetic" && e.dataClasses.contains("public")) }
            if !missing.isEmpty { problems.append("\(agentId) may see \(missing.joined(separator: ", ")) data; \(e.id) is allowed \(e.dataClasses.joined(separator: ", ")) only") }
        } else if e == nil && !registry.isEmpty {
            problems.append("\(candidate) is not in models.yaml")
        }
        let seen = dataClasses.isEmpty ? "the data its recipes carry" : dataClasses.joined(separator: " and ") + " data"
        if problems.isEmpty {
            let hostedNote = (e?.isHosted ?? false) ? " If an input became restricted, a hosted model would be refused here and you'd be asked for an open-weight one." : ""
            return ModelDataCheck(passes: true, headline: "Data check passes", detail: "This agent only sees \(seen).\(hostedNote)", problems: [])
        }
        return ModelDataCheck(passes: false, headline: "Data check fails (C2)", detail: problems.joined(separator: "\n"), problems: problems)
    }

    /// How many samples reach this agent (its recordings, at most 12), for the Model slot's line.
    public var recordingsCount: Int { min(12, recordings.count) }

    /// This agent's recordings (the mock's replies), by sample.
    var recordings: [JSONValue] {
        guard let mock = agent["emulator"]?["mock"]?.string else { return [] }
        return project.files["data/" + mock]?.array ?? project.files[mock]?.array ?? []
    }

    /// Both models on the samples that reach this agent (its recordings), side by side. The candidate has no recording
    /// of its own, so its column says how it would run; nothing is invented.
    public func compare(_ candidate: String) -> ModelCompare {
        let candidateCheck = modelCheck(candidate)
        let rows = recordings.prefix(12).map { r -> ModelCompare.Row in
            let ref: JSONValue = r["input_ref"] ?? .null
            var sample = "?"
            if let req = ref["request"]?.string { sample = req }
            else if let doc = ref["document"]?.string { sample = ref["field"]?.string.map { "\(doc) · \($0)" } ?? doc }
            else if let docket = ref["docket"]?.string { sample = docket }          // LAB-2646: keyed by its docket pair
            else if let req = ref["facts_of"]?.string { sample = req }
            else if let k = r["key"]?.string { sample = String(k.suffix(8)) }
            let output: JSONValue = r["output"] ?? .null
            let out: String = output["text"]?.string ?? output.text
            return .init(sample: sample, current: String(out.prefix(140)),
                         candidate: candidateCheck.passes ? "no recorded reply for \(candidate): switch on a plug-in slot (Emulator) to run it for real" : "refused by the data check: never run")
        }
        return ModelCompare(current: info(model), candidate: info(candidate), currentCheck: modelCheck(model), candidateCheck: candidateCheck, rows: rows)
    }

    /// Pick a model for the slot: refused when its data check fails. The recipes' roles follow.
    public mutating func pick(_ candidate: String) throws {
        let check = modelCheck(candidate)
        guard check.passes else { throw AgentRefusal("C2 refuses \(candidate): " + check.problems.joined(separator: "; ")) }
        agent = agent.setting(["model": .string(candidate)])
        for u in uses {
            guard let v = recipeEdits[u.file] ?? project.files[u.file], case .object(var roles)? = v["roles"], let def = roles[u.role] else { continue }
            if def["model"] != nil { roles[u.role] = def.setting(["model": .string(candidate)]) }
            recipeEdits[u.file] = v.setting(["roles": .object(roles)])
        }
        comparing = nil
        dirty = true
    }

    // MARK: The fallback ladder on the Model slot (LAB-2735; F9 batch 2's gateway ladder)

    /// The catalogue as this builder sees it: edited here, else `models.yaml` as saved.
    public var catalogueDesign: ModelCatalogueDesign { catalogueEdit ?? ModelCatalogueDesign.load(project: project.root, readOnly: project.readOnly) }

    /// The models a gateway call for this agent's model falls back to, in order (empty = no ladder).
    public var fallbackLadder: [String] { catalogueDesign.ladder(for: model)?.rungs ?? [] }

    /// Why `rung` cannot go under the last model of this agent's ladder (nil = it can): the gateway's own rule (a rung may
    /// see every class the one above it sees, so a fallback never widens where data goes) and the Model slot's data check
    /// (C2 on every recipe role this agent plays, and the agent's own data classes).
    public func fallbackRefusal(_ rung: String) -> String? {
        let cat = catalogueDesign
        guard cat.model(model) != nil else { return "\(model) is not in models.yaml, so it has no ladder" }
        if rung == model { return "a model can't fall back to itself" }
        if fallbackLadder.contains(rung) { return "\(rung) is already on \(model)'s ladder" }
        if let why = cat.rungRefusal(rung, under: ([model] + fallbackLadder).last!) { return why }
        let check = modelCheck(rung)
        if !check.passes { return "C2 refuses \(rung) as a fallback for \(agentId): " + check.problems.joined(separator: "; ") }
        return nil
    }

    /// The models that could go next on the ladder (the catalogue's, minus code and those refused), for the palette.
    public var fallbackCandidates: [String] {
        catalogueDesign.models.filter { $0.kind != "code" }.map(\.id).filter { fallbackRefusal($0) == nil }
    }

    /// Adds a rung under the ladder's last model (the ladder and the default breaker start when there is none).
    public mutating func addFallback(_ rung: String) throws {
        if let why = fallbackRefusal(rung) { throw AgentRefusal(why) }
        var cat = catalogueDesign
        do { try cat.addRung(rung, to: model) } catch { throw AgentRefusal((error as? LocalizedError)?.errorDescription ?? "\(error)") }
        catalogueEdit = cat
        dirty = true
    }

    /// Takes a rung off (refused when the rung under it could not then catch for the one above).
    public mutating func removeFallback(_ rung: String) throws {
        var cat = catalogueDesign
        do { try cat.removeRung(rung, from: model) } catch { throw AgentRefusal((error as? LocalizedError)?.errorDescription ?? "\(error)") }
        catalogueEdit = cat
        dirty = true
    }

    /// Replays outcomes through the ladder and its breaker (no model is called): which model served each call.
    public func fallbackReplay(_ calls: [GatewayBreaker.Call]) -> [GatewayBreaker.Served] {
        let cat = catalogueDesign
        var g = GatewayBreaker(ladder: cat.ladder(for: model) ?? FallbackLadder(primary: model, rungs: []), breaker: cat.breaker ?? CircuitBreaker())
        return g.run(calls)
    }

    // MARK: Compare with an earlier version (LAB-2735)

    /// The versions this agent's prompt has (the earlier ones in `instructions_history`, then the current one).
    public var promptVersions: [Int] {
        let earlier = (agent["instructions_history"]?.array ?? []).compactMap { $0["version"]?.double.map { Int($0) } }
        return Array(Set(earlier + [version])).sorted()
    }

    /// The prompt as it was at version `v` (the current text for the current version; nil when it was never kept).
    public func instructions(at v: Int) -> String? {
        if v == version { return instructionsEdited ? (instructionsFile.flatMap { project.text($0) } ?? originalInstructions) : instructionsText }
        return (agent["instructions_history"]?.array ?? []).last { $0["version"]?.double.map { Int($0) } == v }?["instructions"]?.string
    }

    /// The prompt of version `v` against the current one, line by line (same, removed, added), and a one-line summary.
    public func compare(version v: Int) -> PromptVersionDiff? {
        guard let old = instructions(at: v) else { return nil }
        return PromptVersionDiff(from: v, to: instructionsEdited ? version + 1 : version, old: old, new: instructionsText, edited: instructionsEdited)
    }

    // MARK: Harness, context, exam, data classes

    public mutating func setHarness(_ h: String) { agent = agent.setting(["harness": .string(h)]); dirty = true }

    public mutating func addContext(_ item: String) {
        guard !toolsContext.contains(item) else { return }
        agent = agent.setting(["tools_context": .array((toolsContext + [item]).map { .string($0) })]); dirty = true
    }

    public mutating func removeContext(_ item: String) {
        agent = agent.setting(["tools_context": .array(toolsContext.filter { $0 != item }.map { .string($0) })]); dirty = true
    }

    /// Add a typed input (the Context slot's "data" side).
    public mutating func addInput(_ name: String, _ type: PortType) throws {
        guard !inputs.contains(where: { $0.name == name }) else { throw AgentRefusal("\(agentId) already has an input called \(name)") }
        var ports = agent["ports"]?.object ?? [:]
        ports["inputs"] = .array((agent["ports"]?["inputs"]?.array ?? []) + [.object(["name": .string(name), "type": .string(type.rawValue)])])
        agent = agent.setting(["ports": .object(ports)]); dirty = true
    }

    public mutating func setExam(_ set: String?) throws {
        if let s = set, !project.evalSets.contains(where: { $0.definition["id"]?.string == s }) { throw AgentRefusal("\(s) is not an eval set in evals/sets") }
        agent = set.map { agent.setting(["exam": .string($0)]) } ?? agent.removing("exam"); dirty = true
    }

    public var examSets: [String] { project.evalSets.compactMap { $0.definition["id"]?.string } }

    // MARK: Prompt strip (LAB-2622)

    /// `instructions` naming a Markdown file in the project (`prompts/warrant.md`) is read from it.
    public var instructionsFile: String? {
        let s = agent["instructions"]?.string ?? ""
        guard s.hasSuffix(".md"), !s.contains("\n"), project.text(s) != nil else { return nil }
        return s
    }

    var instructionsText: String { promptFileText ?? instructionsFile.flatMap { project.text($0) } ?? (agent["instructions"]?.string ?? "") }

    enum PromptStyle: Equatable { case headings, lines, clauses }

    static func style(_ text: String) -> PromptStyle {
        if text.components(separatedBy: "\n").contains(where: { $0.hasPrefix("## ") }) { return .headings }
        if text.trimmingCharacters(in: .whitespacesAndNewlines).contains("\n") { return .lines }
        return .clauses
    }

    /// The instructions as sections: `## ` headings, else lines, else the clauses of one sentence (split on `;` and `. `).
    public static func sections(_ text: String) -> [PromptSection] {
        switch style(text) {
        case .headings:
            var out: [PromptSection] = []
            var title: String?, body: [String] = []
            func flush() {
                guard title != nil || !body.joined().trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                out.append(PromptSection(id: "s\(out.count + 1)", title: title ?? "Opening", body: body.joined(separator: "\n").trimmingCharacters(in: .newlines)))
            }
            for line in text.components(separatedBy: "\n") {
                if line.hasPrefix("## ") { flush(); title = String(line.dropFirst(3)); body = [] } else { body.append(line) }
            }
            flush()
            return out
        case .lines:
            return text.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.enumerated()
                .map { PromptSection(id: "s\($0.offset + 1)", title: "Line \($0.offset + 1)", body: $0.element) }
        case .clauses:
            var parts: [String] = []
            var cur = ""
            for ch in text {
                if ch == ";" { parts.append(cur); cur = ""; continue }
                cur.append(ch)
                if cur.hasSuffix(". ") { parts.append(String(cur.dropLast(2))); cur = "" }
            }
            parts.append(cur)
            let clean = parts.map { $0.trimmingCharacters(in: .whitespaces) }.map { $0.hasSuffix(".") ? String($0.dropLast()) : $0 }.filter { !$0.isEmpty }
            return clean.enumerated().map { PromptSection(id: "s\($0.offset + 1)", title: "Part \($0.offset + 1)", body: $0.element) }
        }
    }

    /// Sections back to text, in the style they came in.
    static func render(_ sections: [PromptSection], like original: String) -> String {
        switch style(original) {
        case .headings: return sections.map { "## \($0.title)\n\($0.body)" }.joined(separator: "\n\n") + (original.hasSuffix("\n") ? "\n" : "")
        case .lines: return sections.map(\.body).joined(separator: "\n")
        case .clauses: return sections.map(\.body).joined(separator: "; ") + (sections.isEmpty ? "" : ".")
        }
    }

    public var promptStrip: [PromptSection] { Self.sections(instructionsText) }

    mutating func writeInstructions(_ sections: [PromptSection]) {
        var orig = instructionsText
        // A strip with more than one section written back as clauses keeps the clause style; headings stay headings.
        if Self.style(orig) == .clauses && sections.contains(where: { $0.body.contains("\n") }) { orig = "## a\n" }
        let text = Self.render(sections, like: orig)
        if instructionsFile != nil {
            promptFileText = text
        } else {
            agent = agent.setting(["instructions": .string(text)])
        }
        instructionsEdited = text != (instructionsFile.flatMap { project.text($0) } ?? originalInstructions)
        dirty = true
    }

    public mutating func moveSection(_ id: String, to index: Int) {
        var s = promptStrip
        guard let from = s.firstIndex(where: { $0.id == id }) else { return }
        let x = s.remove(at: from)
        s.insert(x, at: min(max(0, index), s.count))
        writeInstructions(s)
    }

    public mutating func editSection(_ id: String, body: String) {
        var s = promptStrip
        guard let i = s.firstIndex(where: { $0.id == id }) else { return }
        s[i].body = body.trimmingCharacters(in: .whitespacesAndNewlines)
        writeInstructions(s.filter { !$0.body.isEmpty })
    }

    public mutating func addSection(_ body: String) {
        let b = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !b.isEmpty else { return }
        writeInstructions(promptStrip + [PromptSection(id: "s\(promptStrip.count + 1)", title: "Part \(promptStrip.count + 1)", body: b)])
    }

    /// Every `{{name}}` / `{{name:type}}` in the prompt, resolved against the inputs and the tools-and-context list.
    public var chips: [PromptChip] {
        let re = try! NSRegularExpression(pattern: #"\{\{\s*([A-Za-z0-9_ .\-]+?)\s*(?::\s*([a-z_]+)\s*)?\}\}"#)
        let ins = Dictionary(inputs.map { ($0.name.lowercased(), $0.type) }, uniquingKeysWith: { a, _ in a })
        let ctx = Set(toolsContext.map { $0.lowercased() })
        return promptStrip.flatMap { s -> [PromptChip] in
            let body = s.body as NSString
            return re.matches(in: s.body, range: NSRange(location: 0, length: body.length)).map { m in
                let name = body.substring(with: m.range(at: 1))
                let declared = m.range(at: 2).location == NSNotFound ? nil : PortType(rawValue: body.substring(with: m.range(at: 2)))
                let declaredRaw = m.range(at: 2).location == NSNotFound ? nil : body.substring(with: m.range(at: 2))
                if let t = ins[name.lowercased()] {
                    if let raw = declaredRaw {
                        guard let d = declared else { return PromptChip(section: s.id, name: name, declared: nil, resolved: t.rawValue, ok: false, problem: "\(raw) is not a port type") }
                        let ok = t == d || t.feeds(d)
                        return PromptChip(section: s.id, name: name, declared: d, resolved: t.rawValue, ok: ok,
                                          problem: ok ? nil : "\(name) is \(t.rawValue), not \(d.rawValue)")
                    }
                    return PromptChip(section: s.id, name: name, declared: nil, resolved: t.rawValue, ok: true, problem: nil)
                }
                if ctx.contains(name.lowercased()) {
                    let ok = declaredRaw == nil
                    return PromptChip(section: s.id, name: name, declared: declared, resolved: "context", ok: ok,
                                      problem: ok ? nil : "\(name) is a tools-and-context item, not a typed input")
                }
                return PromptChip(section: s.id, name: name, declared: declared, resolved: nil, ok: false,
                                  problem: "\(name) is not an input or a context item of \(agentId)")
            }
        }
    }

    // MARK: Permission tiles (LAB-2623)

    /// What the agent's recipes let it write: the outputs of every stage it plays, and its case (each step writes its
    /// work record into the case). nil = it plays in no recipe (nothing to compare with).
    public var recipeWrites: Set<String>? {
        let us = uses
        guard !us.isEmpty else { return nil }
        var out: Set<String> = ["case"]
        for u in us {
            guard let v = recipeEdits[u.file] ?? project.files[u.file] else { continue }
            for st in v["stages"]?.array ?? [] where (st["role"]?.string ?? st["id"]?.string) == u.role {
                for o in st["outputs"]?.array ?? [] {
                    if let n = o["name"]?.string ?? o.string { out.insert(n) }
                    if let t = o["type"]?.string { out.insert(t) }
                }
            }
            if let to = v["record"]?["to"]?.string { out.insert(to) }
        }
        return out
    }

    /// The resources the tiles cover: the agent's reads and writes, its recipes' writes, and the usual places.
    public var resources: [String] {
        let p = agent["permissions"]
        var all = (p?["reads"]?.strings ?? []) + (p?["writes"]?.strings ?? []) + Array(recipeWrites ?? [])
        all += ["case", "register", "outbox"]
        var seen = Set<String>()
        return all.filter { $0 != "result" && seen.insert($0).inserted }.sorted()
    }

    /// Tools the agent may call: `permissions.calls` when set, else every tools-and-context item.
    public var calls: [String] { agent["permissions"]?["calls"]?.strings ?? toolsContext }

    public var tiles: [PermissionTile] {
        let p = agent["permissions"]
        let reads = Set(p?["reads"]?.strings ?? []), writes = Set(p?["writes"]?.strings ?? [])
        let rw = recipeWrites
        var out: [PermissionTile] = []
        for r in resources {
            out.append(PermissionTile(verb: .read, resource: r, on: reads.contains(r), beyondRecipe: false, why: nil))
            let beyond = writes.contains(r) && rw.map { !$0.contains(r) } == true
            out.append(PermissionTile(verb: .write, resource: r, on: writes.contains(r), beyondRecipe: beyond,
                                      why: beyond ? "no recipe \(agentId) plays in writes \(r): its stages write \(rw!.sorted().joined(separator: ", "))" : nil))
        }
        let callable = Set(calls)
        for t in Array(Set(toolsContext + calls)).sorted() {
            out.append(PermissionTile(verb: .call, resource: t, on: callable.contains(t), beyondRecipe: false, why: nil))
        }
        return out
    }

    public mutating func setTile(_ verb: PermissionTile.Verb, _ resource: String, on: Bool) {
        var p = agent["permissions"]?.object ?? [:]
        let key = verb == .read ? "reads" : verb == .write ? "writes" : "calls"
        var list = verb == .call ? calls : (p[key]?.strings ?? [])
        if on { if !list.contains(resource) { list.append(resource) } } else { list.removeAll { $0 == resource } }
        p[key] = .array(list.map { .string($0) })
        agent = agent.setting(["permissions": .object(p)]); dirty = true
    }

    public mutating func setDataClass(_ c: String, on: Bool) {
        var p = agent["permissions"]?.object ?? [:]
        var list = dataClasses
        if on { if !list.contains(c) { list.append(c) } } else { list.removeAll { $0 == c } }
        p["data_classes"] = .array(list.map { .string($0) })
        agent = agent.setting(["permissions": .object(p)]); dirty = true
    }

    // MARK: Per-field data classes (LAB-2802)

    /// The fields this agent is given (`fields:`), field → its own class ("" when it gives none).
    public var fields: [String: String] { DataFields.read(agent["fields"]) }

    /// Declares a field the agent is given, at a class ("" or nil: no class of its own), or removes it. An unknown class
    /// is refused; the canvas's C2 then traces the field from this agent's block to every block downstream.
    public mutating func setField(_ field: String, class cls: String?, remove: Bool = false) throws {
        let name = field.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { throw AgentRefusal("a field needs a name") }
        let c = cls?.trimmingCharacters(in: .whitespaces) ?? ""
        guard c.isEmpty || DataFields.classes.contains(c) else {
            throw AgentRefusal("field \(name) has class \(c), which is not one of \(DataFields.classes.joined(separator: ", "))")
        }
        var o = agent["fields"]?.object ?? [:]
        if remove { o[name] = nil } else { o[name] = c.isEmpty ? .null : .string(c) }
        agent = o.isEmpty ? agent.removing("fields") : agent.setting(["fields": .object(o)])
        dirty = true
    }

    // MARK: Saving

    /// What `save()` writes: the agent value, the JSON files and the plain-text files (prompt).
    func pending() -> (agent: JSONValue, files: [String: JSONValue], extra: [String: String]) {
        var a = agent
        var extra: [String: String] = [:]
        if let f = instructionsFile, let t = promptFileText { extra[f] = t }
        if instructionsEdited {
            var history = a["instructions_history"]?.array ?? []
            history.append(.object(["version": .number(Double(version)),
                                    "instructions": .string(instructionsFile.flatMap { project.text($0) } ?? originalInstructions)]))
            a = a.setting(["version": .number(Double(version + 1)), "instructions_history": .array(history)])
        }
        var files: [String: JSONValue] = [file: a]
        for (k, v) in recipeEdits { files[k] = v }
        return (a, files, extra)
    }

    /// Trials T3e: the bytes `save()` would write, file by file (nothing written), for the Save-as-live hold and drafts.
    public func pendingChanges() throws -> [String: Data?] {
        let (_, files, extra) = pending()
        var out: [String: Data?] = [:]
        for (rel, v) in files { if let t = try ProjectEdits.text(project: project.root, rel: rel, value: v) { out[rel] = Data(t.utf8) } }
        for (rel, t) in extra { out[rel] = Data(t.utf8) }
        if let cat = catalogueEdit { out[ModelCatalogueDesign.file] = Data(cat.text.utf8) }   // LAB-2735: the ladder
        return out
    }

    /// LAB-2763 · Trials T3c: a saved draft (`.oneroof/drafts/…`, what `pendingChanges` wrote) taken as unsaved edits: the
    /// agent file as edited (its version already raised when the prompt changed), recipe files a model pick touched,
    /// and the prompt's own Markdown file. Returns the files it took (a draft equal to the saved file is left out).
    public mutating func adoptDraft(_ drafts: [String: Data]) -> [String] {
        var took: [String] = []
        for (rel, data) in drafts.sorted(by: { $0.key < $1.key }) {
            if rel == file {
                guard let v = try? ImpactSnapshot.parse(data, path: rel), v != agent else { continue }
                agent = v; took.append(rel)
            } else if rel.hasPrefix("recipes/") {
                // A recipe draft is this place's only alongside its agent file's draft (the Factory drafts recipes too).
                guard drafts[file] != nil, uses.contains(where: { $0.file == rel }), let v = try? ImpactSnapshot.parse(data, path: rel), v != project.files[rel] else { continue }
                recipeEdits[rel] = v; took.append(rel)
            } else if rel == instructionsFile {
                let text = String(decoding: data, as: UTF8.self)
                guard text != project.text(rel) else { continue }
                promptFileText = text; took.append(rel)
            }
        }
        if !took.isEmpty { dirty = true }
        return took
    }

    /// The files a draft of this agent may hold (the agent file, the recipes it plays in, its prompt file).
    public var draftFiles: [String] {
        var out = [file] + Array(Set(uses.map(\.file))).sorted()
        if let f = instructionsFile { out.append(f) }
        return out
    }

    /// Write the agent file (a prompt edit makes a new version) and any recipe the model pick touched.
    @discardableResult
    public mutating func save() throws -> [String] {
        let (a, files, extra) = pending()
        if project.readOnly { throw ProjectEdits.SaveError.readOnly(project.root) }
        var written = try ProjectEdits.save(files, project: project.root)
        // LAB-2735: the Model slot's fallback ladder lives in models.yaml (F9 batch 2's gateway).
        if let cat = catalogueEdit {
            do { written += try cat.save(project: project.root) } catch { throw AgentRefusal((error as? LocalizedError)?.errorDescription ?? "\(error)") }
            catalogueEdit = nil
        }
        for (rel, text) in extra.sorted(by: { $0.key < $1.key }) {
            try text.write(toFile: (project.root as NSString).appendingPathComponent(rel), atomically: true, encoding: .utf8)
            written.append(rel)
        }
        project.files[file] = a
        for (k, v) in files where k != file { project.files[k] = v }
        agent = a
        originalInstructions = a["instructions"]?.string ?? ""
        recipeEdits = [:]; promptFileText = nil
        dirty = false; instructionsEdited = false
        return written.sorted()
    }
}

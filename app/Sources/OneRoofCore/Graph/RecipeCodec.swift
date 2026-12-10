import Foundation

// LAB-2478 · V2 F0 · Recipe ⇄ graph (design reference V2 § 13.2). A recipe file (`recipes/<id>.yaml`, JSON syntax or
// the YAML subset, read by the recipe parser into the ordered `DocNode` tree) becomes a graph:
//
//   stages[] (with role)        → role blocks; the role's `by` sets the shape, the stage's inputs/outputs the ports
//   gates[]                     → gate blocks; each `on_<answer>` / `next` → a wire with a gate-answer condition
//   finish_line                 → the `finish` block; `on_fail` → a send-back wire from it
//   transitions[] {from, to}    → wires; `when` → the condition, `says` → the sentence
//   a transition to `end`       → the `end` block (written nowhere: it only exists while a wire goes to it)
//   pattern, groups[]           → pattern frames; budget → the budget frame
//   roles                       → `Graph.roles`; everything else → `Graph.settings`
//   requests[] (LAB-2683)       → request blocks (tab shape, part `data`): what starts the recipe
//   writes[] (LAB-2683)         → write blocks (black, part `write`): system, fields, key, after
//
// Writing goes the other way and lays the result over the original file (`DocTree.merge`), so keys, order, comments
// and the lines nobody changed stay as written. An unchanged graph gives the original bytes back.

// MARK: - Conditions in the file (`when`)

extension Condition {
    /// A transition's `when`: the condition (nil = always) and the keys it does not model, in file order.
    ///
    ///     {output: kind, equals: material}         → .outputIn(kind, [material])
    ///     {output: kind, in: [material, deleted]}  → .outputIn(kind, [material, deleted])
    ///     {output: kind, not_in: [cosmetic]}       → .outputNot(kind, [cosmetic])
    ///     {output: score, at_least: 0.8}           → .compare(score, >=, 0.8)   (at_most: <=)
    ///     {output: failing, present: true|false}   → .present(failing) | .absent(failing)
    ///     {verdict: FAIL, rounds_left: true}       → .all([.verdict(.fail), .roundsLeft])
    ///     {budget_left: true|false} · {gate_answer: approve} · {all: […]} · {any: […]}
    ///
    /// The same grammar as the runtime's `TransitionCondition` (format v3), one to one: `TransitionCondition.condition`
    /// and `TransitionCondition(_:)` convert between them.
    public static func decode(_ when: DocNode?) -> (condition: Condition?, rest: [DocEntry]) {
        guard let when, when.isMap else { return (nil, when.map { [DocEntry("", $0)] } ?? []) }
        let output = when["output"]?.scalarValue?.string
        var atoms: [Condition] = [], rest: [DocEntry] = [], usedOutput = false
        func text(_ n: DocNode) -> String? { n.scalarValue?.string }
        func texts(_ n: DocNode) -> [String]? {
            if let t = text(n), !n.isList { return [t] }
            let xs = n.items.compactMap(text)
            return xs.count == n.items.count ? xs : nil
        }
        for e in when.entries {
            var atom: Condition?
            switch e.key {
            case "output": continue
            case "equals": if let o = output, let v = text(e.value) { atom = .outputIn(o, [v]) }
            case "in": if let o = output, let vs = texts(e.value) { atom = .outputIn(o, vs) }
            case "not_in": if let o = output, let vs = texts(e.value) { atom = .outputNot(o, vs) }
            case "at_least": if let o = output, let n = e.value.scalarValue?.double { atom = .compare(o, .atLeast, n) }
            case "at_most": if let o = output, let n = e.value.scalarValue?.double { atom = .compare(o, .atMost, n) }
            case "present": if let o = output, let b = RecipeV2.bool(e.value.scalarValue) { atom = b ? .present(o) : .absent(o) }
            case "verdict": if let v = text(e.value).flatMap({ Verdict(rawValue: $0.uppercased()) }) { atom = .verdict(v) }
            case "rounds_left": if let b = RecipeV2.bool(e.value.scalarValue) { atom = b ? .roundsLeft : .noRoundsLeft }
            case "budget_left": if let b = RecipeV2.bool(e.value.scalarValue) { atom = b ? .budgetLeft : .noBudgetLeft }
            case "gate_answer": if let a = text(e.value) { atom = .gateAnswer(a) }
            case "all", "any":
                let subs = e.value.items.map { decode($0) }
                if e.value.isList, subs.allSatisfy({ $0.condition != nil && $0.rest.isEmpty }) {
                    let cs = subs.compactMap(\.condition)
                    atom = e.key == "all" ? .all(cs) : .any(cs)
                }
            default: break
            }
            if let atom { atoms.append(atom); if atom.output != nil && e.key != "verdict" { usedOutput = true } }
            else { rest.append(e) }
        }
        if !usedOutput, let o = when.entries.first(where: { $0.key == "output" }) { rest.insert(o, at: 0) }
        switch atoms.count {
        case 0: return (nil, rest)
        case 1: return (atoms[0], rest)
        default: return (.all(atoms), rest)
        }
    }

    /// The `when` map for this condition (the inverse of `decode`). An `all` whose parts name different outputs, or
    /// repeat a key, is written as `{all: […]}`.
    public var fileForm: DocNode { .map(pairs.map { DocEntry($0.0, $0.1) }, flow: true) }

    var pairs: [(String, DocNode)] {
        func value(_ s: String) -> DocNode {
            if s == "true" || s == "false" { return .scalar(.bool(s == "true")) }
            if let d = Double(s), !s.hasPrefix("+"), !s.hasPrefix("."), !s.hasSuffix("."), s.allSatisfy({ "0123456789.-eE".contains($0) }) {
                return .scalar(.number(d))
            }
            return .string(s)
        }
        switch self {
        case .outputIn(let o, let vs) where vs.count == 1: return [("output", .string(o)), ("equals", value(vs[0]))]
        case .outputIn(let o, let vs): return [("output", .string(o)), ("in", .list(vs.map(value), flow: true))]
        case .outputNot(let o, let vs): return [("output", .string(o)), ("not_in", .list(vs.map(value), flow: true))]
        case .compare(let o, let op, let n): return [("output", .string(o)), (op == .atLeast ? "at_least" : "at_most", .scalar(.number(n)))]
        case .present(let o): return [("output", .string(o)), ("present", .scalar(.bool(true)))]
        case .absent(let o): return [("output", .string(o)), ("present", .scalar(.bool(false)))]
        case .verdict(let v): return [("verdict", .string(v.rawValue))]
        case .roundsLeft: return [("rounds_left", .scalar(.bool(true)))]
        case .noRoundsLeft: return [("rounds_left", .scalar(.bool(false)))]
        case .budgetLeft: return [("budget_left", .scalar(.bool(true)))]
        case .noBudgetLeft: return [("budget_left", .scalar(.bool(false)))]
        case .gateAnswer(let a): return [("gate_answer", .string(a))]
        case .any(let cs): return [("any", .list(cs.map(\.fileForm), flow: true))]
        case .all(let cs):
            var out: [(String, DocNode)] = []
            for c in cs {
                if case .all = c { return [("all", .list(cs.map(\.fileForm), flow: true))] }
                for (k, v) in c.pairs {
                    if let i = out.firstIndex(where: { $0.0 == k }) {
                        // One output read twice (equals and present) is fine; anything else needs the long form.
                        guard k == "output", DocTree.equivalent(out[i].1, v) else { return [("all", .list(cs.map(\.fileForm), flow: true))] }
                    } else { out.append((k, v)) }
                }
            }
            return out
        }
    }
}

// MARK: - The codec

public struct RecipeCodec: GraphCodec {
    /// The syntax of a file written with no original (a new recipe): JSON like the reference project, or YAML.
    public var newFileSyntax: DocFile.Syntax

    public init(newFileSyntax: DocFile.Syntax = .json(indent: 2)) { self.newFileSyntax = newFileSyntax }

    public func graph(from file: Data) throws -> Graph {
        guard let text = String(data: file, encoding: .utf8) else { throw GraphCodecError.unreadable("the file is not UTF-8 text") }
        let doc: DocFile
        do { doc = try DocFile.parse(text) } catch { throw GraphCodecError.unreadable(error.localizedDescription) }
        return try Self.graph(from: doc.root)
    }

    public func file(from graph: Graph, preserving original: Data?) throws -> Data {
        let desired = try Self.tree(from: graph)
        guard let original else { return Data(DocFile(root: desired, syntax: newFileSyntax).text.utf8) }
        guard let text = String(data: original, encoding: .utf8), let old = try? DocFile.parse(text) else {
            throw GraphCodecError.cannotWrite("the file on disk cannot be read, so saving would lose it; fix it in the YAML view first")
        }
        let merged = DocTree.merge(old.root, desired)
        if merged == old.root { return original }
        var f = old
        f.root = merged
        return Data(f.text.utf8)
    }

    /// The recipe the graph stands for, read by the recipe reader (the runner's and the validator's view of it).
    public static func recipe(from g: Graph) throws -> RecipeV2 { try RecipeV2.from(tree: tree(from: g).json) }

    // MARK: Files on disk

    /// A recipe and its layout sidecar; the graph's ghosts come from the sidecar.
    public func load(_ url: URL) throws -> (graph: Graph, layout: GraphLayout) {
        var g = try graph(from: Data(contentsOf: url))
        let layout = try LayoutSidecar.read(LayoutSidecar.url(for: url))
        g.ghosts = layout.ghosts
        return (g, layout)
    }

    /// Writes the recipe (only when its bytes change) and the sidecar (positions of blocks still there, the ghosts).
    public func save(_ g: Graph, layout: GraphLayout, to url: URL) throws {
        let fm = FileManager.default
        let original = fm.fileExists(atPath: url.path) ? try Data(contentsOf: url) : nil
        let data = try file(from: g, preserving: original)
        if data != original { try data.write(to: url, options: .atomic) }
        var l = layout.pruned(to: g)
        l.ghosts = g.ghosts
        try LayoutSidecar.write(l, to: LayoutSidecar.url(for: url))
    }

    // MARK: Vocabulary (§ 9.2 and the keys the runtime reads)

    static let topOrder = ["recipe", "id", "format", "name", "summary", "version", "kind", "pattern", "pattern_stages", "use_case", "data_class",
                           "lead", "sources", "requests", "stores", "roles", "stages", "groups", "transitions", "gates", "writes", "finish_line", "budget", "record", "rehearse"]
    static let knownTop: Set<String> = ["recipe", "id", "format", "name", "summary", "version", "kind", "pattern", "pattern_stages", "data_class",
                                        "lead", "sources", "requests", "stores", "roles", "stages", "groups", "transitions", "gates", "writes", "finish_line", "budget",
                                        "record", "rehearse"]
    static let canvasTop: Set<String> = ["pattern", "pattern_stages", "roles", "stages", "groups", "transitions", "gates", "finish_line", "budget",
                                         "requests", "writes", "stores"]
    // LAB-2683: request and write block entries.
    static let requestOrder = ["id", "from", "use_case", "outputs", "says"]
    /// LAB-2795: `route` (a write routed by a value on the case, LAB-2754) sits right after `system`, which it replaces
    /// or backs up.
    static let writeOrder = ["id", "system", "route", "inputs", "outputs", "fields", "key", "after", "says"]
    // LAB-2740: data store entries.
    static let storeOrder = ["id", "kind", "path", "outputs", "read_by", "says"]
    /// LAB-2799: a store block's property holding `read_by` names that match no block (kept for save, shown as problems).
    public static let missingReaders = "_read_by_missing"
    static let roleOrder = ["id", "role", "by", "agent", "model", "task_type", "does", "writes", "independent_of"]
    static let stageOrder = ["id", "role", "group", "inputs", "outputs", "procedure", "waits_for", "fan_out", "recorded_only", "retries", "timeout", "retrieval"]
    static let transitionOrder = ["id", "from", "to", "when", "says"]
    static let portOrder = ["name", "type", "values"]
    static let gateOrder = ["id", "asks", "who", "shows", "answers", "next"]
    static let gateKnown: Set<String> = ["id", "asks", "who", "shows", "answers", "next", "timeout"]
    static let finishOrder = ["check", "timeout", "result", "on_fail"]
    static let budgetOrder = ["minutes", "dollars", "rounds", "parallel", "max_parallel", "stages"]
    static let whenKnown: Set<String> = ["output", "equals", "in", "not_in", "at_least", "at_most", "present", "verdict", "rounds_left",
                                         "budget_left", "gate_answer", "all", "any"]

    static func strings(_ n: DocNode?) -> [String] {
        guard let n else { return [] }
        if let s = n.scalarValue?.string, !n.isList { return [s] }
        return n.items.compactMap { $0.scalarValue?.string ?? $0["name"]?.scalarValue?.string }
    }

    /// Format v3 port entries (`{name, type, values}`) of a stage's `inputs` / `outputs`, by name.
    static func portDecls(_ n: DocNode?) -> [String: PortDecl] {
        var out: [String: PortDecl] = [:]
        for it in n?.items ?? [] where it.isMap {
            guard let name = it["name"]?.scalarValue?.string, let t = it["type"]?.scalarValue?.string else { continue }
            out[name] = PortDecl(PortType(t), values: it["values"].map(strings))
        }
        return out
    }

    /// A stage's port list: plain names, or `{name, type, values}` for a declared port.
    static func portList(_ names: [String], _ decls: [String: PortDecl]) -> DocNode {
        guard names.contains(where: { decls[$0] != nil }) else { return .strings(names) }
        return .list(names.map { n in
            guard let d = decls[n] else { return .string(n) }
            var es = [DocEntry("name", .string(n)), DocEntry("type", .string(d.type.rawValue))]
            if let vs = d.values { es.append(DocEntry("values", .strings(vs))) }
            return .map(es, flow: true)
        })
    }

    /// The file's format (no `format` key = 2, written before F0a).
    static func format(_ g: Graph) -> Int { g.settings["format"]?.double.map { Int($0) } ?? 2 }

    static func json(_ es: [DocEntry], except: Set<String>) -> [String: JSONValue] {
        var o: [String: JSONValue] = [:]
        for e in es where !except.contains(e.key) { o[e.key] = e.value.json }
        return o
    }

    // MARK: File → graph

    static func graph(from root: DocNode) throws -> Graph {
        guard root.isMap else { throw GraphCodecError.notARecipe("a recipe is a map of keys") }
        guard (root["recipe"] ?? root["id"])?.scalarValue?.string != nil else { throw GraphCodecError.notARecipe("no `recipe:` id") }
        guard let stagesNode = root["stages"], stagesNode.isList else {
            throw GraphCodecError.notARecipe("no stages (a v1 recipe? load it with AgentRecipes)")
        }
        if let f = root["format"]?.scalarValue?.double, Int(f) > RecipeV2.formatVersion {
            throw GraphCodecError.notARecipe("written in recipe format \(Int(f)) by a newer One Roof; update One Roof to open it")
        }
        let builder = (root["kind"]?.scalarValue?.string ?? "builder") == "builder"
        var unmodelled: [String] = []
        func unknown(_ es: [DocEntry], _ known: Set<String>, _ path: String) {
            for e in es where !known.contains(e.key) { unmodelled.append(path + e.key) }
        }

        var g = Graph()
        for e in root.entries where !canvasTop.contains(e.key) { g.settings[e.key] = e.value.json }
        unknown(root.entries, knownTop, "")

        // Roles: a map by id (§ 9.2) or a list of maps with `id` (or `role`), which then stays in `properties`.
        if let rn = root["roles"] {
            // LAB-3005: `task_type` is a model role's studio task type (StudioTaskTypes.swift).
            let roleKnown: Set<String> = ["by", "agent", "model", "task_type", "does", "writes", "independent_of", "id", "role"]
            if rn.isMap {
                for e in rn.entries {
                    g.roles.append(role(e.key, e.value)); unknown(e.value.entries, roleKnown, "roles.\(e.key).")
                }
            } else {
                for (i, it) in rn.items.enumerated() {
                    let id = (it["id"] ?? it["role"])?.scalarValue?.string ?? "role\(i + 1)"
                    g.roles.append(role(id, it, keepId: true)); unknown(it.entries, roleKnown, "roles.\(id).")
                }
            }
        }

        // Groups (before stages: a stage played by a group takes the group's role).
        var groupRole: [String: String] = [:]
        var groupFrames: [GraphFrame] = []
        if let gn = root["groups"] {
            let list: [(String, DocNode)] = gn.isMap ? gn.entries.map { ($0.key, $0.value) }
                : gn.items.enumerated().map { (($0.element["id"]?.scalarValue?.string) ?? "group\($0.offset + 1)", $0.element) }
            for (gid, v) in list {
                if let r = v["role"]?.scalarValue?.string { groupRole[gid] = r }
                var props = json(v.entries, except: ["stages", "budget"])
                if gn.isMap { props["id"] = nil }
                // V2 F3 (LAB-2611): a group with `async` settings is an async lane (its chunk dial), drawn as a lane.
                groupFrames.append(GraphFrame(id: "group:" + gid, kind: v["async"] != nil ? .lane : .pattern, members: strings(v["stages"]),
                                         budget: v["budget"].map { Budget($0.json.object) }, properties: props))
                // V2 F9 (LAB-2631): a group's `part` / `part_prefix` link it to a part (Parts.swift); kept as properties.
                // V2 F3 (LAB-2611): `async` makes the group an async lane.
                unknown(v.entries, ["id", "stages", "role", "budget", "async", Parts.linkKey, Parts.prefixKey], "groups.\(gid).")
            }
        }

        // Stages → role blocks.
        var stageIds: [String] = []
        for (i, it) in stagesNode.items.enumerated() {
            guard let id = it["id"]?.scalarValue?.string else { throw GraphCodecError.notARecipe("stage \(i + 1) has no id") }
            let roleName = it["role"]?.scalarValue?.string
            let player = (roleName ?? it["group"]?.scalarValue?.string.flatMap { groupRole[$0] }).flatMap { g.role($0) }
            var props = json(it.entries, except: ["id", "role", "inputs", "outputs"])
            for k in ["inputs", "outputs"] where it[k] != nil && strings(it[k]).isEmpty { props[k] = it[k]!.json }
            let sub = [player?.agent, player?.model].compactMap { $0 }.joined(separator: " · ")
            for k in ["inputs", "outputs"] {
                for (j, p) in (it[k]?.items ?? []).enumerated() where p.isMap {
                    unknown(p.entries, Set(portOrder), "stages.\(id).\(k)[\(j)].")
                }
            }
            g.blocks.append(Block(id: id, kind: BlockKind.of(by: player?.by, builder: builder),
                                  typeRef: TypeRef(.role, roleName ?? "", inputs: strings(it["inputs"]), outputs: strings(it["outputs"]),
                                                   agent: player?.agent, inputDecls: portDecls(it["inputs"]), outputDecls: portDecls(it["outputs"])),
                                  label: id.replacingOccurrences(of: "_", with: " "), sub: sub.isEmpty ? nil : sub, properties: props))
            stageIds.append(id)
            unknown(it.entries, Set(stageOrder), "stages.\(id).")
        }

        // Transitions → wires (ports chosen once every block exists).
        struct Pending { var id: String; var from: String; var fromPort: String?; var to: String; var when: Condition?; var says: String?; var source: WireSource; var props: [String: JSONValue] }
        var pending: [Pending] = []
        var seen: [String: Int] = [:]
        func wireId(_ base: String) -> String { seen[base, default: 0] += 1; return seen[base]! == 1 ? base : "\(base)#\(seen[base]!)" }
        // Stable ids (format v3): a transition's own `id`, else the deterministic `<from>><to>` (`#2` … for repeats).
        let transitionItems = root["transitions"]?.items ?? []
        let ids = RecipeTransitionV2.withIds(transitionItems.map { it in
            RecipeTransitionV2(id: it["id"]?.scalarValue?.string ?? "", from: it["from"]?.scalarValue?.string ?? "", to: it["to"]?.scalarValue?.string ?? "")
        }).map(\.id)
        for (i, it) in transitionItems.enumerated() {
            guard let from = it["from"]?.scalarValue?.string, let to = it["to"]?.scalarValue?.string else {
                throw GraphCodecError.notARecipe("transition \(i + 1) needs from and to")
            }
            let (cond, rest) = Condition.decode(it["when"])
            var props = json(it.entries, except: Set(transitionOrder))
            if !rest.isEmpty {
                if rest.count == 1, rest[0].key.isEmpty { props["when"] = rest[0].value.json }
                else { props["when"] = .object(Dictionary(rest.map { ($0.key, $0.value.json) }, uniquingKeysWith: { _, b in b })) }
                unmodelled += rest.filter { !$0.key.isEmpty }.map { "transitions[\(i)].when.\($0.key)" }
            }
            unknown(it.entries, Set(transitionOrder), "transitions[\(i)].")
            pending.append(Pending(id: ids[i], from: from, fromPort: nil, to: to, when: cond, says: it["says"]?.scalarValue?.string,
                                   source: .transition, props: props))
        }

        // Gates → gate blocks; their answers → wires.
        for (i, it) in (root["gates"]?.items ?? []).enumerated() {
            guard let gid = it["id"]?.scalarValue?.string else { throw GraphCodecError.notARecipe("gate \(i + 1) has no id") }
            var props = json(it.entries, except: ["id", "shows", "answers", "next"])
            for k in ["shows", "answers"] where it[k] != nil && strings(it[k]).isEmpty { props[k] = it[k]!.json }
            for e in it.entries {
                let answer: String, source: WireSource
                if e.key == "next" { answer = "approve"; source = .gateNext }
                else if e.key.hasPrefix("on_") { answer = String(e.key.dropFirst(3)); source = .gateAnswer }
                else { continue }
                guard let to = e.value.scalarValue?.string else { continue }
                props[e.key] = nil
                pending.append(Pending(id: wireId("\(gid).\(e.key)"), from: gid, fromPort: answer, to: to, when: .gateAnswer(answer),
                                       says: nil, source: source, props: [:]))
            }
            // V2 F3 (LAB-2612): the SLA's `timeout.then`, when it names where the case goes, is a wire too.
            if let then = it["timeout"]?["then"]?.scalarValue?.string, then != "remind", !then.isEmpty {
                pending.append(Pending(id: wireId("\(gid).timeout"), from: gid, fromPort: "timeout", to: then, when: nil,
                                       says: it["timeout"]?["after"]?.scalarValue?.string.map { "no answer within \($0)" }, source: .gateTimeout, props: [:]))
            }
            unknown(it.entries.filter { !$0.key.hasPrefix("on_") }, gateKnown, "gates.\(gid).")
            g.blocks.append(Block(id: gid, kind: .gate, typeRef: TypeRef(.gate, gid, inputs: strings(it["shows"]), outputs: strings(it["answers"])),
                                  label: gid.replacingOccurrences(of: "_", with: " "), sub: it["asks"]?.scalarValue?.string, properties: props))
        }

        // The finish line and the end.
        let finish = root["finish_line"]
        if let finish {
            if let to = finish["on_fail"]?.scalarValue?.string {
                pending.append(Pending(id: wireId("finish.on_fail"), from: "finish", fromPort: "in", to: to, when: .all([.verdict(.fail), .roundsLeft]),
                                       says: nil, source: .finishOnFail, props: [:]))
            }
            unknown(finish.entries, Set(finishOrder), "finish_line.")
        }
        if finish != nil || pending.contains(where: { $0.to == "finish" }) {
            g.blocks.append(Block(id: "finish", kind: .finish, typeRef: TypeRef(.finish, "finish"), label: "Finish line",
                                  sub: finish?["check"]?.scalarValue?.string, properties: json(finish?.entries ?? [], except: ["on_fail"])))
        }
        if pending.contains(where: { $0.to == "end" }) {
            g.blocks.append(Block(id: "end", kind: .finish, typeRef: TypeRef(.end, "end"), label: "End"))
        }

        // Request and write blocks (LAB-2683). Requests go first (they start the recipe), writes after the gates.
        var requestBlocks: [Block] = []
        for (i, it) in (root["requests"]?.items ?? []).enumerated() {
            guard let rid = it["id"]?.scalarValue?.string else { throw GraphCodecError.notARecipe("request \(i + 1) has no id") }
            let d = EndBlockPorts.requestOutputs
            let names = it["outputs"].map(strings) ?? d.map(\.name)
            let decls = it["outputs"].map(portDecls) ?? Dictionary(uniqueKeysWithValues: d.map { ($0.name, $0.decl) })
            unknown(it.entries, Set(requestOrder), "requests.\(rid).")
            requestBlocks.append(Block(id: rid, kind: .data, typeRef: TypeRef(.data, rid, outputs: names, outputDecls: decls),
                                       label: rid.replacingOccurrences(of: "_", with: " "),
                                       sub: it["from"]?.scalarValue?.string.map { "from \($0)" }, properties: json(it.entries, except: ["id", "outputs"])))
        }
        // LAB-2740: data stores, after the requests (data blocks); `read_by` becomes their wires once the stages exist.
        var storeBlocks: [Block] = []
        var storeReaders: [(store: String, port: String, reader: String)] = []
        for (i, it) in (root["stores"]?.items ?? []).enumerated() {
            guard let sid = it["id"]?.scalarValue?.string else { throw GraphCodecError.notARecipe("store \(i + 1) has no id") }
            let kind = it["kind"]?.scalarValue?.string ?? "register"
            let d = EndBlockPorts.storeOutputs(kind)
            let names = it["outputs"].map(strings) ?? d.map(\.name)
            let decls = it["outputs"].map(portDecls) ?? Dictionary(uniqueKeysWithValues: d.map { ($0.name, $0.decl) })
            unknown(it.entries, Set(storeOrder), "stores.\(sid).")
            storeBlocks.append(Block(id: sid, kind: .data, typeRef: TypeRef(.store, sid, outputs: names, outputDecls: decls),
                                     label: sid.replacingOccurrences(of: "_", with: " "), sub: it["path"]?.scalarValue?.string,
                                     properties: json(it.entries, except: ["id", "outputs", "read_by"])))
            for r in strings(it["read_by"]) { storeReaders.append((sid, names.first ?? kind, r)) }
        }
        g.blocks.insert(contentsOf: requestBlocks + storeBlocks, at: 0)
        for (i, it) in (root["writes"]?.items ?? []).enumerated() {
            guard let wid = it["id"]?.scalarValue?.string else { throw GraphCodecError.notARecipe("write \(i + 1) has no id") }
            let di = EndBlockPorts.writeInputs, dout = EndBlockPorts.writeOutputs
            let t = TypeRef(.write, wid, inputs: it["inputs"].map(strings) ?? di.map(\.name), outputs: it["outputs"].map(strings) ?? dout.map(\.name),
                            inputDecls: it["inputs"].map(portDecls) ?? Dictionary(uniqueKeysWithValues: di.map { ($0.name, $0.decl) }),
                            outputDecls: it["outputs"].map(portDecls) ?? Dictionary(uniqueKeysWithValues: dout.map { ($0.name, $0.decl) }))
            unknown(it.entries, Set(writeOrder), "writes.\(wid).")
            let at = g.blocks.firstIndex { $0.kind == .finish } ?? g.blocks.endIndex
            g.blocks.insert(Block(id: wid, kind: .write, typeRef: t, label: wid.replacingOccurrences(of: "_", with: " "),
                                  sub: it["system"]?.scalarValue?.string ?? routedSub(it["route"]?.json), properties: json(it.entries, except: ["id", "inputs", "outputs"])), at: at)
        }

        // Ports and send-backs.
        let order = Dictionary(stageIds.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { a, _ in a })
        var gatePos: [String: Int] = [:]
        for p in pending where p.source == .transition { if let i = order[p.from] { gatePos[p.to] = min(gatePos[p.to] ?? i, i) } }
        func pos(_ n: String) -> Int? { order[n] ?? gatePos[n] ?? (n == "finish" ? Int.max : nil) }
        for p in pending {
            let (fp, tp) = ports(from: g.block(p.from), preferred: p.fromPort ?? p.when?.output, to: g.block(p.to))
            let back = order[p.to] != nil && (pos(p.from).map { order[p.to]! <= $0 } ?? false)
            g.wires.append(GraphWire(id: p.id, from: PortRef(p.from, fp), to: PortRef(p.to, tp), when: p.when, says: p.says,
                                isSendBack: back, source: p.source, properties: p.props))
        }

        // LAB-2740: a store's readers, as wires into the input its kind feeds (else the reader's edge).
        for (sid, port, reader) in storeReaders {
            guard let rb = g.block(reader), let out = g.block(sid)?.ports.output(port) else {
                // LAB-2799: a reader that names no block is kept (written back on save) and shown as a problem (R0
                // "store … is read by …, which is not a stage"), never silently dropped.
                unmodelled.append("stores.\(sid).read_by")
                if let i = g.blocks.firstIndex(where: { $0.id == sid }) {
                    var missing = g.blocks[i].properties[Self.missingReaders]?.strings ?? []
                    if !missing.contains(reader) { missing.append(reader) }
                    g.blocks[i].properties[Self.missingReaders] = .array(missing.map { .string($0) })
                }
                continue
            }
            let into = rb.ports.inputs.first { out.type.feeds($0.type) || $0.name == port }?.name ?? port
            g.wires.append(GraphWire(id: "reads:\(sid)>\(reader)", from: PortRef(sid, port), to: PortRef(reader, into), source: .reads))
        }

        // Frames: the pattern, the groups, the budget.
        // V2 F3 (LAB-2670): a frame that holds only some stages lists them (`pattern_stages`, `budget.stages`); no list = all.
        if let p = root["pattern"]?.scalarValue?.string {
            let listed = root["pattern_stages"].map(strings)
            g.frames.append(GraphFrame(id: "pattern", kind: .pattern, members: listed ?? stageIds, pattern: p))
        }
        g.frames += groupFrames
        if let b = root["budget"] {
            var values = b.json.object
            let listed = values.removeValue(forKey: "stages").map { $0.strings }
            g.frames.append(GraphFrame(id: "budget", kind: .budget, members: listed ?? stageIds, budget: Budget(values)))
            unknown(b.entries, Set(budgetOrder), "budget.")
        }
        if let r = root["record"] { unknown(r.entries, ["to", "handoff"], "record.") }
        g.unmodelled = unmodelled
        return g
    }

    static func role(_ id: String, _ n: DocNode, keepId: Bool = false) -> GraphRole {
        var props = json(n.entries, except: ["by", "agent", "model"])
        if !keepId { props["id"] = nil }
        return GraphRole(id: id, by: n["by"]?.scalarValue?.string, agent: n["agent"]?.scalarValue?.string,
                         model: n["model"]?.scalarValue?.string, properties: props)
    }

    /// The ports a wire joins: the output it reads (or one the target takes as input), and the matching input.
    static func ports(from a: Block?, preferred: String?, to b: Block?) -> (String, String) {
        let outs = a?.ports.outputs ?? [], ins = b?.ports.inputs ?? []
        func last(_ s: String) -> String { String(s.split(separator: ".").last ?? Substring(s)) }
        func takes(_ o: Port) -> Port? { ins.first { $0.name == o.name || last($0.name) == last(o.name) } }
        let out: String
        // A step's `result` is how it ended, not what it passes on: the wire leaves from the data the target takes.
        if let p = preferred, let rp = a?.ports.output(p), rp.type == .result, let data = outs.first(where: { o in o.type != .result && (takes(o) != nil || ins.contains { $0.type == .any }) }) {
            out = data.name
        } else if let p = preferred, a?.ports.output(p) != nil || a?.kind == .gate || a?.id == "finish" { out = p }
        else { out = outs.first(where: { takes($0) != nil })?.name ?? outs.first?.name ?? "out" }
        let input = outs.first(where: { $0.name == out }).flatMap(takes)?.name
            ?? ins.first(where: { p in outs.first { $0.name == out }.map { $0.type.feeds(p.type) } ?? false })?.name
            ?? ins.first?.name ?? "in"
        return (out, input)
    }

    // MARK: Graph → file

    /// Entries in the canonical order, then any others sorted.
    /// LAB-2795 · a routed write's subtitle: the systems it may write to ("routed: contract-register · erp · vendor-risk").
    static func routedSub(_ route: JSONValue?) -> String? {
        guard let m = route?["systems"]?.object, !m.isEmpty else { return nil }
        var seen = Set<String>()   // LAB-2803: two values may route to one system; it is named once
        return "routed: " + m.keys.sorted().compactMap { m[$0]?.string }.filter { seen.insert($0).inserted }.joined(separator: " · ")
    }

    static func ordered(_ values: [String: DocNode], _ order: [String]) -> [DocEntry] {
        order.compactMap { k in values[k].map { DocEntry(k, $0) } } + values.keys.filter { !order.contains($0) }.sorted().map { DocEntry($0, values[$0]!) }
    }

    static func nodes(_ o: [String: JSONValue], flow: Bool = true) -> [String: DocNode] { o.mapValues { DocNode.from($0, flow: flow) } }

    static func tree(from g: Graph) throws -> DocNode {
        var top = nodes(g.settings, flow: false)
        let stages = g.blocks.filter { $0.typeRef?.part == .role }
        let gates = g.blocks.filter { $0.kind == .gate }
        // Ghosts are suggestions (§ 13.2): neither they nor a wire touching one is written to the file (the sidecar keeps them).
        let ghostIds = Set(g.ghosts.map(\.id))
        let wires = g.wires.filter { !ghostIds.contains($0.from.block) && !ghostIds.contains($0.to.block) }

        // Roles: a list when they were a list (each keeps its `id`/`role` key), else a map by id.
        if !g.roles.isEmpty || top["roles"] != nil {
            let asList = g.roles.contains { $0.properties["id"] != nil || $0.properties["role"] != nil }
            func body(_ r: GraphRole) -> DocNode {
                var v = nodes(r.properties)
                if let x = r.by { v["by"] = .string(x) }
                if let x = r.agent { v["agent"] = .string(x) }
                if let x = r.model { v["model"] = .string(x) }
                return .map(ordered(v, roleOrder), flow: !asList)
            }
            top["roles"] = asList ? .list(g.roles.map(body)) : .map(g.roles.map { DocEntry($0.id, body($0)) })
        }

        // Stages.
        top["stages"] = .list(stages.map { b in
            var v = nodes(b.properties)
            v["id"] = .string(b.id)
            if let t = b.typeRef {
                if !t.name.isEmpty { v["role"] = .string(t.name) }
                if !t.inputs.isEmpty { v["inputs"] = portList(t.inputs, t.inputDecls) }
                if !t.outputs.isEmpty { v["outputs"] = portList(t.outputs, t.outputDecls) }
            }
            return .map(ordered(v, stageOrder))
        })

        // Groups.
        let groups = g.frames.filter { $0.id.hasPrefix("group:") }
        if !groups.isEmpty {
            let asList = groups.contains { $0.properties["id"] != nil }
            func body(_ f: GraphFrame) -> DocNode {
                var v = nodes(f.properties)
                v["stages"] = .strings(f.members)
                if let b = f.budget { v["budget"] = .map(ordered(nodes(b.values), budgetOrder), flow: true) }
                return .map(ordered(v, ["id", "stages", "role", "budget"]), flow: !asList)
            }
            top["groups"] = asList ? .list(groups.map(body)) : .map(groups.map { DocEntry(String($0.id.dropFirst(6)), body($0)) })
        }

        // Transitions (format v3 writes each wire's stable id; older files keep theirs derived, so they save unchanged).
        let transitions = wires.filter { $0.source == .transition }
        let writeIds = format(g) >= 3
        if !transitions.isEmpty || top["transitions"] != nil {
            top["transitions"] = .list(transitions.map { w in
                var v = nodes(w.properties)
                v["from"] = .string(w.from.block); v["to"] = .string(w.to.block)
                if writeIds { v["id"] = .string(w.id) }
                var when = w.when?.fileForm.entries ?? []
                if let extra = w.properties["when"] {
                    if case .object(let o) = extra { when += o.keys.sorted().map { DocEntry($0, .from(o[$0]!, flow: true)) } }
                    else if when.isEmpty { v["when"] = .from(extra, flow: true) }
                }
                if !when.isEmpty { v["when"] = .map(when, flow: true) } else if case .object = w.properties["when"] { v["when"] = nil }
                if let s = w.says { v["says"] = .string(s) }
                return .map(ordered(v, transitionOrder))
            })
        }

        // Gates: their answers' wires become `next` / `on_<answer>`, in wire order.
        if !gates.isEmpty || top["gates"] != nil {
            top["gates"] = .list(try gates.map { b in
                var v = nodes(b.properties)
                v["id"] = .string(b.id)
                if let t = b.typeRef {
                    if !t.inputs.isEmpty { v["shows"] = .strings(t.inputs) }
                    if !t.outputs.isEmpty { v["answers"] = .strings(t.outputs) }
                }
                var answerKeys: [String] = []
                for w in wires where w.from.block == b.id && (w.source == .gateAnswer || w.source == .gateNext) {
                    let key = w.source == .gateNext ? "next" : "on_" + w.from.port
                    guard v[key] == nil else { throw GraphCodecError.cannotWrite("gate \(b.id) has two wires for \(w.from.port)") }
                    v[key] = .string(w.to.block); answerKeys.append(key)
                }
                // The SLA wire writes `timeout.then`; a gate whose wire was removed falls back to `remind`.
                if case .object(var t)? = b.properties["timeout"] {
                    let then = wires.first { $0.from.block == b.id && $0.source == .gateTimeout }?.to.block
                    let old = t["then"]?.string
                    if let then, then != old { t["then"] = .string(then) }
                    else if then == nil, let old, old != "remind" { t["then"] = .string("remind") }
                    v["timeout"] = .map(ordered(nodes(t), ["after", "then"]), flow: true)
                } else if let w = wires.first(where: { $0.from.block == b.id && $0.source == .gateTimeout }) {
                    v["timeout"] = .map([DocEntry("then", .string(w.to.block))], flow: true)
                }
                return .map(ordered(v, gateOrder + answerKeys.filter { !gateOrder.contains($0) }))
            })
        }

        // Request and write blocks (LAB-2683): ports left out when they are the defaults, so a minimal entry stays minimal.
        let requests = g.blocks.filter { $0.typeRef?.part == .data }
        if !requests.isEmpty {
            top["requests"] = .list(requests.map { b in
                var v = nodes(b.properties)
                v["id"] = .string(b.id)
                if v["from"] == nil { v["from"] = .string("intake") }
                if let t = b.typeRef, !EndBlockPorts.isDefault(t.outputs, t.outputDecls, EndBlockPorts.requestOutputs) {
                    v["outputs"] = portList(t.outputs, t.outputDecls)
                }
                return .map(ordered(v, requestOrder))
            })
        }
        // LAB-2740: data stores, their readers from the wires out of them.
        let stores = g.blocks.filter { $0.typeRef?.part == .store }
        if !stores.isEmpty {
            top["stores"] = .list(stores.map { b in
                var props = b.properties
                let missing = props.removeValue(forKey: Self.missingReaders)?.strings ?? []
                var v = nodes(props)
                v["id"] = .string(b.id)
                let kind = b.properties["kind"]?.string ?? "register"
                if v["kind"] == nil { v["kind"] = .string(kind) }
                if v["path"] == nil { v["path"] = .string("") }
                if let t = b.typeRef, !EndBlockPorts.isDefault(t.outputs, t.outputDecls, EndBlockPorts.storeOutputs(kind)) {
                    v["outputs"] = portList(t.outputs, t.outputDecls)
                }
                var readers: [String] = []
                for w in wires where w.from.block == b.id && w.source == .reads && !readers.contains(w.to.block) { readers.append(w.to.block) }
                for r in missing where !readers.contains(r) { readers.append(r) }   // LAB-2799: kept, not dropped
                if !readers.isEmpty { v["read_by"] = .strings(readers) }
                return .map(ordered(v, storeOrder))
            })
        }
        let writes = g.blocks.filter { $0.typeRef?.part == .write }
        if !writes.isEmpty {
            top["writes"] = .list(writes.map { b in
                var v = nodes(b.properties)
                v["id"] = .string(b.id)
                if let t = b.typeRef {
                    if !EndBlockPorts.isDefault(t.inputs, t.inputDecls, EndBlockPorts.writeInputs) { v["inputs"] = portList(t.inputs, t.inputDecls) }
                    if !EndBlockPorts.isDefault(t.outputs, t.outputDecls, EndBlockPorts.writeOutputs) { v["outputs"] = portList(t.outputs, t.outputDecls) }
                }
                return .map(ordered(v, writeOrder))
            })
        }

        // The finish line.
        if let f = g.block("finish"), f.kind == .finish {
            var v = nodes(f.properties)
            if let w = wires.first(where: { $0.source == .finishOnFail }) { v["on_fail"] = .string(w.to.block) }
            if !v.isEmpty { top["finish_line"] = .map(ordered(v, finishOrder), flow: false) }
        }

        // Frames. A whole-recipe frame that holds only some blocks lists them (V2 F3, LAB-2670); holding every stage, it
        // writes no list, so files saved before keep their bytes.
        let fileOrder = stages.map(\.id) + gates.map(\.id)
        func members(_ f: GraphFrame) -> [String]? {
            let held = Set(f.members)
            let listed = fileOrder.filter { held.contains($0) }
            return listed == stages.map(\.id) ? nil : listed
        }
        if let pf = g.frame("pattern"), let p = pf.pattern {
            top["pattern"] = .string(p)
            if let m = members(pf) { top["pattern_stages"] = .strings(m) }
        }
        if let bf = g.frame("budget"), let b = bf.budget {
            var values = nodes(b.values)
            if let m = members(bf) { values["stages"] = .strings(m) }
            top["budget"] = .map(ordered(values, budgetOrder), flow: true)
        }

        return .map(ordered(top, topOrder))
    }
}

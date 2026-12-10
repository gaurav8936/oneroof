import Foundation

// LAB-2603 · V2 F2 · Canvas checks C1–C12 (design reference V2 § 8) and R0, the recipe file's own rules. Each is a pure
// struct; `CanvasChecks.standard` lists them in order. Fixes marked safe change nothing a case does beyond making the
// design stricter or saying what it already does; the others need a person's choice.

/// R0 · The recipe file's own rules (`RecipeV2.problems`: ids, roles, transitions, gates, finish line, budget), so the
/// loader's rules and the canvas checks are one list.
public struct RecipeFileRules: CanvasCheck {
    public let id = "R0"
    public let title = "The recipe file is valid"
    public init() {}
    public func run(_ g: Graph, _ ctx: CheckContext) -> [CanvasProblem] {
        guard g.blocks.contains(where: { $0.typeRef?.part == .role }) else { return [] }
        do {
            // LAB-2799: a store's problem points at the store block, so its inspector and badge show it.
            let stores = g.blocks.filter { $0.typeRef?.part == .store }.map(\.id)
            let file = try RecipeCodec.recipe(from: g).problems.map { m in
                let at: [GraphRef] = stores.first { m.hasPrefix("store \($0) ") }.map { [.block($0)] } ?? []
                return CanvasProblem(check: id, at: at, message: m, key: m)
            }
            // LAB-2802: the declared wire types join (measured clean on Acme and the F8 example before it was added).
            let wires = RecipeWireTypes.mismatches(g).map { w in
                CanvasProblem(check: id, at: [.wire(w.wire)], message: w.message,
                              fixes: [Fix(id: "R0.wire.\(w.wire)", title: "Declare \(w.to.block).\(w.to.port) as \(w.fromType), or add a widening \(w.fromType) → \(w.toType) in types.yaml",
                                          safe: false, action: .advice)],
                              key: "wire:\(w.wire)")
            }
            // LAB-3005: a model role's studio task type is one of the eight; archetype 4's model roles must say theirs.
            let types = StudioTaskTypes.problems(g).map { t in
                CanvasProblem(check: id, severity: t.severity, at: g.blocks.filter { $0.typeRef?.part == .role && $0.typeRef?.name == t.role }.map { .block($0.id) },
                              message: t.message, key: "task_type:\(t.role)")
            }
            return file + wires + types
        } catch {
            let m = "the recipe cannot be read: \((error as? LocalizedError)?.errorDescription ?? "\(error)")"
            return [CanvasProblem(check: id, at: [], message: m, key: "unreadable")]
        }
    }
}

/// C1 · Checker is not the maker (agent and model must differ).
public struct C1CheckerIsNotTheMaker: CanvasCheck {
    public let id = "C1"
    public let title = "Checker is not the maker"
    public init() {}
    public func run(_ g: Graph, _ ctx: CheckContext) -> [CanvasProblem] {
        let f = GraphFacts(g)
        var pairs: [(Block, Block)] = []
        for b in f.checked(ctx) where b.typeRef?.part == .role {
            if let other = f.role(of: b)?.properties["independent_of"]?.string {
                pairs += f.checked(ctx).filter { $0.id != b.id && f.role(of: $0)?.id == other }.map { (b, $0) }
            }
            if f.isCheckerOrJudge(b, ctx) {
                for w in f.incoming[b.id] ?? [] where !w.isSendBack {
                    if let m = f.blocks[w.from.block], m.id != b.id, GraphFacts.isModel(m) { pairs.append((b, m)) }
                }
            }
        }
        var out: [CanvasProblem] = []
        for (c, m) in pairs {
            let ca = f.agent(of: c)?.lowercased(), ma = f.agent(of: m)?.lowercased()
            let cm = f.model(of: c, ctx), mm = f.model(of: m, ctx)
            guard (ca ?? "") == (ma ?? ""), cm == mm, ca != nil || cm != nil else { continue }
            let who = [ca, cm].compactMap { $0 }.joined(separator: " on ")
            let role = f.role(of: c)?.id ?? c.id
            var fixes: [Fix] = ctx.registry.models.filter { $0.id != mm && $0.kind != "code" }.prefix(3).map { e in
                Fix(id: "C1.model.\(c.id).\(e.id)", title: "Check with \(e.id) instead", safe: false,
                    action: .graph { g in g.setModel(e.id, ofRole: role) })
            }
            fixes.append(Fix(id: "C1.record.\(c.id)", title: "Pick another agent from the record", safe: false, action: .advice))
            out.append(CanvasProblem(check: id, at: [.block(c.id), .block(m.id)],
                               message: "\(c.label) checks \(m.label)'s work with the same agent and model (\(who)); a check by the maker proves little",
                               fixes: fixes))
        }
        return out
    }
}

/// C2 · Restricted data never reaches a hosted model (generalised: a model never sees a class it may not).
public struct C2RestrictedDataNeverReachesAHostedModel: CanvasCheck {
    public let id = "C2"
    public let title = "Restricted data never reaches a hosted model"
    public init() {}
    public func run(_ g: Graph, _ ctx: CheckContext) -> [CanvasProblem] {
        let f = GraphFacts(g)
        let fields = fieldProblems(g, f, ctx)   // LAB-2799: per field, where a field is declared
        guard let raw = f.dataClass(ctx) else { return fields }
        let cls = raw == "synthetic" ? "public" : raw
        var out: [CanvasProblem] = []
        for b in f.checked(ctx) where GraphFacts.isModel(b) {
            guard let model = f.model(of: b, ctx) else { continue }
            let entry = ctx.registry.entry(model)
            let modelId = entry?.id ?? model
            var why: [String] = []
            if let e = entry, !e.dataClasses.isEmpty, !e.dataClasses.contains(cls) { why.append("the registry lets \(e.id) see \(e.dataClasses.joined(separator: ", ")) only") }
            if let allowed = ctx.controls?.allowedModels(cls), !allowed.contains(modelId) { why.append("the customer's controls allow \(allowed.isEmpty ? "no model" : allowed.joined(separator: ", ")) for \(cls) data") }
            if let a = f.agent(of: b), let rec = ctx.agents[a], !rec.dataClasses.isEmpty, !rec.dataClasses.contains(cls), !(cls == "public" && rec.dataClasses.contains("synthetic")) {
                why.append("agent \(a) may see \(rec.dataClasses.joined(separator: ", ")) only")
            }
            guard !why.isEmpty else { continue }
            let hosted = entry?.isHosted ?? false
            let role = f.role(of: b)?.id ?? b.id
            let allowed = ctx.controls?.allowedModels(cls)
            var fixes: [Fix] = ctx.registry.models.filter { e in
                !e.isHosted && e.kind != "code" && e.dataClasses.contains(cls) && (allowed?.contains(e.id) ?? true)
            }.prefix(2).map { e in
                Fix(id: "C2.swap.\(b.id).\(e.id)", title: "Swap to \(e.id) (\(e.kind), runs inside)", safe: false, action: .graph { g in g.setModel(e.id, ofRole: role) })
            }
            fixes.append(Fix(id: "C2.drop.\(b.id)", title: "Drop the \(cls) field before this block", safe: false, action: .advice))
            out.append(CanvasProblem(check: id, at: [.block(b.id)] + (f.incoming[b.id] ?? []).map { .wire($0.id) },
                               message: "\(cls.capitalized) data reaches \(b.label) on \(modelId)\(hosted ? ", a hosted model" : ""): " + why.joined(separator: "; "),
                               fixes: fixes, key: "block:\(b.id)"))
        }
        // A field stricter than the recipe's class is its own problem; one no stricter is already covered above.
        return out + fields.filter { p in ControlsModel.rank(p.id.split(separator: ":").last.map(String.init) ?? "") > ControlsModel.rank(cls) }
    }

    /// Why `model` (on agent `a`) may not see `cls`, or [] when it may.
    func why(_ cls: String, model: String, agent a: String?, _ ctx: CheckContext) -> [String] {
        let entry = ctx.registry.entry(model)
        let modelId = entry?.id ?? model
        var why: [String] = []
        if let e = entry, !e.dataClasses.isEmpty, !e.dataClasses.contains(cls) { why.append("the registry lets \(e.id) see \(e.dataClasses.joined(separator: ", ")) only") }
        if let allowed = ctx.controls?.allowedModels(cls), !allowed.contains(modelId) { why.append("the customer's controls allow \(allowed.isEmpty ? "no model" : allowed.joined(separator: ", ")) for \(cls) data") }
        if let a, let rec = ctx.agents[a], !rec.dataClasses.isEmpty, !rec.dataClasses.contains(cls), !(cls == "public" && rec.dataClasses.contains("synthetic")) {
            why.append("agent \(a) may see \(rec.dataClasses.joined(separator: ", ")) only")
        }
        return why
    }

    /// LAB-2799 · per-field data classes, LAB-2802 traced along wires (`FieldTrace`): every model block a field reaches
    /// (where an agent is given it, and every block downstream), at the strictest class an agent or a routed intent
    /// gives it. Key `field:<block>:<field>:<class>`.
    func fieldProblems(_ g: Graph, _ f: GraphFacts, _ ctx: CheckContext) -> [CanvasProblem] {
        let trace = FieldTrace.trace(g, ctx)
        guard !trace.isEmpty else { return [] }
        var out: [CanvasProblem] = []
        for b in f.checked(ctx) where GraphFacts.isModel(b) {
            guard let model = f.model(of: b, ctx) else { continue }
            for field in trace.fields(reaching: b.id) where !field.dataClass.isEmpty {
                let cls = field.dataClass == "synthetic" ? "public" : field.dataClass
                let reasons = why(cls, model: model, agent: f.agent(of: b), ctx)
                guard !reasons.isEmpty else { continue }
                let entered = field.entries.contains(b.id) ? "" : "; it enters at " + field.entries.compactMap { f.blocks[$0]?.label }.joined(separator: ", ")
                out.append(CanvasProblem(check: id, at: [.block(b.id)],
                                         message: "Field \(field.name) (\(cls): \(field.source)\(entered)) reaches \(b.label) on \(ctx.registry.entry(model)?.id ?? model): " + reasons.joined(separator: "; "),
                                         fixes: [Fix(id: "C2.field.\(b.id).\(field.name)", title: "Drop \(field.name) before this block, or give it a model that may see \(cls) data", safe: false, action: .advice)],
                                         key: "field:\(b.id):\(field.name):\(cls)"))
            }
        }
        return out
    }
}

/// C3 · A restricted intent is never wired to a recipe (Intake: the lock card and its wire).
public struct C3RestrictedIntentNeverWiredToARecipe: CanvasCheck {
    public let id = "C3"
    public let title = "A restricted intent is never wired to a recipe"
    public init() {}
    public func runProject(_ ctx: CheckContext) -> [CanvasProblem] {
        guard let intake = ctx.intake else { return [] }
        let restricted = intake.restrictedIntents
        var out: [CanvasProblem] = []
        for uc in intake.useCases {
            guard let recipe = uc.recipe, !recipe.isEmpty else { continue }
            if uc.restricted {
                out.append(CanvasProblem(check: id, at: [.file("intake/use_cases.json", key: "use_cases[id=\(uc.id)].recipe")],
                                   message: "use case \(uc.id) is restricted but routes to recipe \(recipe)",
                                   fixes: [Fix(id: "C3.person.\(uc.id)", title: "Send \(uc.id) to a person", safe: true,
                                               action: .file(FileEdit(file: "intake/use_cases.json", path: ["use_cases", "[id=\(uc.id)]", "recipe"], value: .null)))]))
            }
            let ucIntents = uc.intents + intake.intents.filter { $0.useCase == uc.id && !uc.intents.contains($0.id) }.map(\.id)
            for i in ucIntents {
                guard let why = restricted[i] else { continue }
                var fixes: [Fix] = []
                if intake.intents.contains(where: { $0.id == i }) {
                    fixes.append(Fix(id: "C3.person.\(i)", title: "Wire \(i) to a person", safe: true,
                                     action: .file(FileEdit(file: "intake/contract.json", path: ["intents", "[id=\(i)]", "decision"], value: .string("person")))))
                }
                out.append(CanvasProblem(check: id, at: [.file("intake/use_cases.json", key: "use_cases[id=\(uc.id)].intents")],
                                   message: "intent \(i) is restricted (\(why)) but use case \(uc.id) routes it to recipe \(recipe)", fixes: fixes,
                                   key: "intent:\(i):\(uc.id)"))
            }
        }
        // V2 F5 (LAB-2618): a lock card wired to a recipe on the contract board. An intent a restriction names, or one in
        // a restricted use case, must not route, in either intent file.
        let restrictedUC = Set(intake.useCases.filter(\.restricted).map(\.id))
        let locks = Dictionary(intake.restrictions.flatMap { r in r.intents.map { ($0, r) } }, uniquingKeysWith: { a, _ in a })
        for (file, list) in [("intake/intents.json", intake.runtimeIntents), ("intake/contract.json", intake.intents)] {
            for i in list where i.decision == "route" {
                let why: String
                if let r = locks[i.id] { why = "restriction \(r.id) says \(r.decision)" }
                else if let uc = i.useCase, restrictedUC.contains(uc) { why = "its use case \(uc) is restricted" }
                else { continue }
                let back = locks[i.id]?.decision ?? "person"
                out.append(CanvasProblem(check: id, at: [.file(file, key: "intents[id=\(i.id)].decision")],
                                   message: "intent \(i.id) is a lock (\(why)) but is wired to \(i.recipe.map { "recipe \($0)" } ?? "a recipe")",
                                   fixes: [Fix(id: "C3.lock.\(file).\(i.id)", title: "Wire \(i.id) to \(back == "refuse" ? "a refusal" : "a person")", safe: true,
                                               action: .file(FileEdit(file: file, path: ["intents", "[id=\(i.id)]", "decision"], value: .string(back))))],
                                   key: "lock:\(file):\(i.id)"))
            }
        }
        return out
    }
}

/// C4 · A checker or judge writes a verdict.
public struct C4CheckerWritesAVerdict: CanvasCheck {
    public let id = "C4"
    public let title = "A checker or judge writes a verdict"
    public init() {}
    public func run(_ g: Graph, _ ctx: CheckContext) -> [CanvasProblem] {
        let f = GraphFacts(g)
        return f.checked(ctx).filter { f.isCheckerOrJudge($0, ctx) && !$0.ports.outputs.contains { $0.type == .verdict } }.map { b in
            let bid = b.id
            return CanvasProblem(check: id, at: [.block(b.id)], message: "\(b.label) checks work but writes no verdict (PASS or FAIL with reasons)",
                           fixes: [Fix(id: "C4.verdict.\(b.id)", title: "Add the verdict output", safe: true, action: .graph { g in
                               guard let i = g.blocks.firstIndex(where: { $0.id == bid }), var t = g.blocks[i].typeRef else { return }
                               if !t.outputs.contains("verdict") { t.outputs.append("verdict") }
                               if t.isDeclared { t.outputDecls["verdict"] = PortDecl(.verdict, values: Condition.Verdict.allCases.map(\.rawValue)) }
                               g.blocks[i].typeRef = t
                           })])
        }
    }
}

/// C5 · A language model's value reaches a write only through a verifier (or a gate).
public struct C5LMValueReachesAWriteOnlyThroughAVerifier: CanvasCheck {
    public let id = "C5"
    public let title = "A language model's value reaches a write only through a verifier"
    public init() {}
    static let verifierTypes: Set<String> = EndBlockPorts.verifierTypes

    public func run(_ g: Graph, _ ctx: CheckContext) -> [CanvasProblem] {
        let f = GraphFacts(g)
        func isWrite(_ b: Block) -> Bool { b.kind == .write || b.typeRef?.part == .write }
        guard f.checked(ctx).contains(where: isWrite) else { return [] }
        func verifies(_ b: Block) -> Bool {
            if [.gate, .person].contains(b.kind) { return true }
            if let t = f.agentType(of: b, ctx) { return Self.verifierTypes.contains(t) }
            return (b.typeRef?.name ?? b.id).lowercased().contains("verif")
        }
        var out: [CanvasProblem] = []
        for lm in f.checked(ctx) where GraphFacts.isLanguageModel(lm) {
            var seen = Set<BlockID>([lm.id]), stack = [lm.id]
            while let n = stack.popLast() {
                for w in f.outgoing[n] ?? [] {
                    guard let to = f.blocks[w.to.block] else { continue }
                    if isWrite(to) {
                        let wid = w.id, toId = to.id
                        let port = w.from.port
                        out.append(CanvasProblem(check: id, at: [.wire(w.id), .block(lm.id)],
                                           message: "\(lm.label)'s value reaches \(to.label) without a verifier or a gate in between",
                                           fixes: [Fix(id: "C5.verifier.\(w.id)", title: "Insert a verifier before \(to.label)", safe: false, action: .graph { g in
                                               Self.insertVerifier(&g, wire: wid, port: port, before: toId)
                                           }),
                                                   Fix(id: "C5.review.\(w.id)", title: "Send it to review instead", safe: false, action: .advice)],
                                           key: "wire:\(w.id)<\(lm.id)"))
                        continue
                    }
                    if verifies(to) || !seen.insert(to.id).inserted { continue }
                    stack.append(to.id)
                }
            }
        }
        return out
    }

    /// Splits the wire with a code verifier that passes the same port on.
    static func insertVerifier(_ g: inout Graph, wire: WireID, port: String, before: BlockID) {
        guard let wi = g.wires.firstIndex(where: { $0.id == wire }) else { return }
        let vid = GraphEditor.freshId("verifier", in: g)
        let type = g.block(g.wires[wi].from.block)?.ports.output(port)?.type
        var t = TypeRef(.role, vid, inputs: [port], outputs: [port])
        if let type { t.inputDecls[port] = PortDecl(type); t.outputDecls[port] = PortDecl(type) }
        g.roles.append(GraphRole(id: vid, by: "code", properties: ["does": .string("re-fetch and prove the value against its source")]))
        g.blocks.append(Block(id: vid, kind: .code, typeRef: t, label: "verifier", sub: "proves the value"))
        let old = g.wires[wi]
        g.wires[wi].to = PortRef(vid, port)
        let inPort = g.block(before).flatMap { b in b.ports.inputs.first { $0.name == old.to.port } }?.name ?? old.to.port
        g.wires.append(GraphWire(id: GraphEditor.freshWireId(vid, before, in: g), from: PortRef(vid, port), to: PortRef(before, inPort)))
    }
}

/// C6 · Every loop has a round limit or a budget.
public struct C6EveryLoopHasALimit: CanvasCheck {
    public let id = "C6"
    public let title = "Every loop has a round limit or a budget"
    public init() {}
    public func run(_ g: Graph, _ ctx: CheckContext) -> [CanvasProblem] {
        let f = GraphFacts(g)
        // Back edges of a depth-first walk from the entries (then from anything left), in file order: one per loop.
        var state: [BlockID: Int] = [:]   // 1 on the stack, 2 done
        var stack: [BlockID] = []
        var loops: [(GraphWire, [BlockID])] = []
        func visit(_ n: BlockID) {
            state[n] = 1; stack.append(n)
            for w in f.outgoing[n] ?? [] {
                let to = w.to.block
                if state[to] == 1 {
                    let i = stack.lastIndex(of: to) ?? 0
                    loops.append((w, Array(stack[i...])))
                } else if state[to] == nil, f.blocks[to] != nil { visit(to) }
            }
            stack.removeLast(); state[n] = 2
        }
        for e in f.entries + g.blocks.map(\.id) where state[e] == nil { visit(e) }
        // Send-back wires a forward walk does not see as back edges still name a loop.
        let backIds = Set(loops.map(\.0.id))
        for w in g.wires where w.isSendBack && !backIds.contains(w.id) {
            let path = f.reach(from: [w.to.block]).contains(w.from.block) ? [w.to.block, w.from.block] : [w.from.block]
            loops.append((w, path))
        }

        let budgets = g.frames.filter { fr in
            guard let b = fr.budget else { return false }
            return b.rounds != nil || b.minutes != nil || b.dollars != nil || b.perCaseDollars != nil
        }
        var out: [CanvasProblem] = []
        for (w, members) in loops {
            if w.when?.limitsRounds == true { continue }
            // A loop through a gate or a person waits for someone each round: it cannot spin unattended.
            if members.contains(where: { [.gate, .person].contains(f.blocks[$0]?.kind) }) { continue }
            let roleMembers = members.filter { f.blocks[$0]?.typeRef?.part == .role }
            if budgets.contains(where: { fr in roleMembers.allSatisfy(fr.members.contains) }) { continue }
            let ids = members
            out.append(CanvasProblem(check: id, at: [.wire(w.id)] + members.map { .block($0) },
                               message: "the loop \(members.map(f.label).joined(separator: " → ")) → \(f.label(w.to.block)) has no round limit or budget",
                               fixes: [Fix(id: "C6.budget.\(w.id)", title: "Wrap it in a budget frame (3 rounds)", safe: true, action: .graph { g in
                                   if let i = g.frames.firstIndex(where: { $0.id == "budget" }) {
                                       for m in ids where !g.frames[i].members.contains(m) { g.frames[i].members.append(m) }
                                       var b = g.frames[i].budget ?? Budget()
                                       if b.rounds == nil { b.values["rounds"] = .number(3) }
                                       g.frames[i].budget = b
                                   } else {
                                       g.frames.append(GraphFrame(id: "budget", kind: .budget, members: ids, budget: Budget(["rounds": .number(3)])))
                                   }
                               })], key: "wire:\(w.id)"))
        }
        return out
    }
}

/// C7 · Every output is read or explicitly dropped ("recorded only"). A warning (amber port).
public struct C7EveryOutputIsRead: CanvasCheck {
    public let id = "C7"
    public let title = "Every output is read or explicitly dropped"
    public static let recordedKey = "recorded_only"
    public init() {}
    public func run(_ g: Graph, _ ctx: CheckContext) -> [CanvasProblem] {
        let f = GraphFacts(g)
        func last(_ s: String) -> String { String(s.split(separator: ".").last ?? Substring(s)) }
        var out: [CanvasProblem] = []
        // Who takes each port name as an input (a gate also takes what it shows); a port is read when one of them sits
        // downstream. The downstream walk runs only for ports nothing else reads.
        var takers: [String: Set<BlockID>] = [:]
        for b in g.blocks + g.ghosts {
            for p in b.ports.inputs { takers[last(p.name), default: []].insert(b.id) }
            if b.typeRef?.part == .gate { for s in b.typeRef?.inputs ?? [] { takers[last(s), default: []].insert(b.id) } }
        }
        for b in f.checked(ctx) where b.typeRef?.part == .role {
            let recorded = Set(b.properties[Self.recordedKey]?.array.compactMap(\.string) ?? [])
            let wires = f.outgoing[b.id] ?? []
            let readByCondition = Set(wires.flatMap { $0.when?.outputsRead ?? [] })
            var downstream: Set<BlockID>?
            for p in b.ports.outputs where p.type != .result {
                if recorded.contains(p.name) || readByCondition.contains(p.name) || wires.contains(where: { $0.from.port == p.name }) { continue }
                if let t = takers[last(p.name)], !t.subtracting([b.id]).isEmpty {
                    if downstream == nil { downstream = f.reach(from: [b.id]).subtracting([b.id]) }
                    if !t.isDisjoint(with: downstream!) { continue }
                }
                if p.type == .handoff && !wires.isEmpty { continue }   // a builder crew's handoff goes on with the work
                let bid = b.id, name = p.name
                out.append(CanvasProblem(check: id, severity: .warning, at: [.port(b.id, p.name)],
                                   message: "\(b.label)'s \(p.name) is never read; wire it, or mark it recorded only",
                                   fixes: [Fix(id: "C7.recorded.\(b.id).\(p.name)", title: "Mark \(p.name) recorded only", safe: true, action: .graph { g in
                                       guard let i = g.blocks.firstIndex(where: { $0.id == bid }) else { return }
                                       var xs = g.blocks[i].properties[Self.recordedKey]?.array ?? []
                                       if !xs.contains(.string(name)) { xs.append(.string(name)) }
                                       g.blocks[i].properties[Self.recordedKey] = .array(xs)
                                   })]))
            }
        }
        return out
    }
}

/// C8 · Every gate names a person or role (resolved against the team registry's role cards).
public struct C8EveryGateNamesAPersonOrRole: CanvasCheck {
    public let id = "C8"
    public let title = "Every gate names a person or role"
    public init() {}
    public func run(_ g: Graph, _ ctx: CheckContext) -> [CanvasProblem] {
        let f = GraphFacts(g)
        var out: [CanvasProblem] = []
        for b in f.checked(ctx) where b.kind == .gate || b.kind == .person {
            let who = (b.properties["who"]?.string ?? b.properties["asks"]?.string ?? b.sub ?? "").trimmingCharacters(in: .whitespaces)
            let bid = b.id
            var fixes: [Fix] {
                (ctx.team?.roles ?? []).map { r in
                    Fix(id: "C8.who.\(bid).\(r.id)", title: "Ask the \(r.name) (\(r.people.count) on the team)", safe: false,
                        action: .graph { g in g.setProperty("who", .string(r.id), ofBlock: bid) })
                } + [Fix(id: "C8.team.\(bid)", title: "Pick from the team", safe: false, action: .advice)]
            }
            if who.isEmpty {
                out.append(CanvasProblem(check: id, at: [.block(b.id)], message: "\(b.label) names no person or role", fixes: fixes))
            } else if let team = ctx.team, team.resolve(who) == nil {
                out.append(CanvasProblem(check: id, at: [.block(b.id)], message: "\(b.label) asks “\(who)”, who is no role card or person on the team", fixes: fixes))
            }
        }
        return out
    }
}

/// C9 · Every declared value has a path (an "otherwise").
public struct C9EveryDeclaredValueHasAPath: CanvasCheck {
    public let id = "C9"
    public let title = "Every declared value has a path"
    public init() {}
    public func run(_ g: Graph, _ ctx: CheckContext) -> [CanvasProblem] {
        let f = GraphFacts(g)
        var out: [CanvasProblem] = []
        for b in f.checked(ctx) {
            let wires = f.outgoing[b.id] ?? []
            if b.kind == .gate {
                for a in b.ports.outputs.map(\.name) where !wires.contains(where: { $0.from.port == a || $0.when == .gateAnswer(a) }) {
                    if wires.contains(where: { $0.source == .transition }) { continue }   // a gate's own transitions decide
                    out.append(CanvasProblem(check: id, at: [.port(b.id, a)], message: "\(b.label): the answer \(a) leads nowhere",
                                       fixes: [Fix(id: "C9.answer.\(b.id).\(a)", title: "Send \(a) to the end (recorded, not sent on)", safe: false,
                                                   action: .graph { g in Self.addOtherwise(&g, from: b.id, port: a, when: .gateAnswer(a), to: "end") })]))
                }
                continue
            }
            let conditional = wires.filter { $0.source == .transition }
            guard !conditional.isEmpty, !conditional.contains(where: { $0.when == nil }) else { continue }
            let read = Array(Set(conditional.flatMap { $0.when?.outputsRead ?? [] })).sorted()
            for o in read {
                guard let values = b.ports.output(o)?.values ?? (o == "verdict" ? Condition.Verdict.allCases.map(\.rawValue) : nil) else { continue }
                let missing = values.filter { v in !conditional.contains { $0.when?.mayHold(output: o, value: v) ?? true } }
                guard !missing.isEmpty else { continue }
                let bid = b.id, port = b.ports.outputs.first { $0.type != .result }?.name ?? o
                out.append(CanvasProblem(check: id, at: [.port(b.id, o)] + conditional.map { .wire($0.id) },
                                   message: "\(b.label): when \(o) is \(missing.joined(separator: " or ")), no wire moves the work on; add an otherwise",
                                   fixes: [Fix(id: "C9.otherwise.\(b.id).\(o)", title: "Add an otherwise: \(missing.joined(separator: ", ")) to the end (recorded, not sent on)", safe: false,
                                               action: .graph { g in Self.addOtherwise(&g, from: bid, port: port, when: .outputIn(o, missing), to: "end") })],
                                   key: "port:\(b.id).\(o)"))
            }
        }
        return out
    }

    /// An explicit "recorded, not sent on" wire to the end block (added when missing).
    static func addOtherwise(_ g: inout Graph, from: BlockID, port: String, when: Condition, to: BlockID) {
        if g.block(to) == nil { g.blocks.append(Block(id: to, kind: .finish, typeRef: TypeRef(.end, to), label: "End")) }
        let src: WireSource = g.block(from)?.kind == .gate ? .gateAnswer : .transition
        g.wires.append(GraphWire(id: GraphEditor.freshWireId(from, to, in: g), from: PortRef(from, port), to: PortRef(to, "in"), when: when,
                                 says: "recorded, not sent on", source: src))
    }
}

/// C10 · Every block is reachable from the request and reaches a finish.
public struct C10EveryBlockIsReachable: CanvasCheck {
    public let id = "C10"
    public let title = "Every block is reachable from the request and reaches a finish"
    public init() {}
    public func run(_ g: Graph, _ ctx: CheckContext) -> [CanvasProblem] {
        let f = GraphFacts(g)
        let blocks = f.checked(ctx)
        guard blocks.contains(where: { $0.typeRef?.part == .role }) else { return [] }
        // LAB-2683: a request block is where the request enters, so it and what it feeds are reached.
        let fromRequest = f.reach(from: f.entries + blocks.filter { $0.typeRef?.part == .data }.map(\.id))
        let finishes = blocks.filter { $0.kind == .finish }.map(\.id)
        let toFinish = f.reach(from: finishes, forward: false)
        var out: [CanvasProblem] = []
        for b in blocks {
            let ghost = f.ghosts.contains(b.id)
            var why: [String] = []
            if ghost { why.append("is a ghost (a suggestion): confirm it or delete it before Rehearse") }
            else if b.typeRef?.part == .store {
                // LAB-2740: a data store is not on the path; it counts when a step reads it.
                if !g.wires.contains(where: { $0.from.block == b.id && $0.source == .reads }) { why.append("is a data store no step reads (wire it into the step that reads it)") }
            } else {
                if !fromRequest.contains(b.id) { why.append("cannot be reached from the request") }
                if b.kind != .finish && !finishes.isEmpty && !toFinish.contains(b.id) { why.append("never reaches a finish") }
                if finishes.isEmpty && b.typeRef?.part == .role && (f.outgoing[b.id] ?? []).isEmpty { why.append("never reaches a finish (the recipe has none)") }
            }
            guard !why.isEmpty else { continue }
            let bid = b.id
            out.append(CanvasProblem(check: id, at: [.block(b.id)], message: "\(b.label) " + why.joined(separator: " and "),
                               fixes: [Fix(id: "C10.delete.\(b.id)", title: "Delete \(b.label)", safe: false, action: .graph { g in
                                   g.blocks.removeAll { $0.id == bid }; g.ghosts.removeAll { $0.id == bid }
                                   g.wires.removeAll { $0.from.block == bid || $0.to.block == bid }
                                   for i in g.frames.indices { g.frames[i].members.removeAll { $0 == bid } }
                               }), Fix(id: "C10.wire.\(b.id)", title: "Wire it", safe: false, action: .advice)]))
        }
        return out
    }
}

/// C11 · Every model is pinned to a registry version.
public struct C11EveryModelIsPinned: CanvasCheck {
    public let id = "C11"
    public let title = "Every model is pinned"
    public init() {}
    public func run(_ g: Graph, _ ctx: CheckContext) -> [CanvasProblem] {
        let f = GraphFacts(g)
        var out: [CanvasProblem] = []
        for b in f.checked(ctx) where GraphFacts.isModel(b) {
            let role = f.role(of: b)?.id ?? b.id
            guard let model = f.model(of: b, ctx) else {
                // A builder crew's agent runs its CLI's own model; a system block must name one.
                if b.kind != .agent { out.append(CanvasProblem(check: id, at: [.block(b.id)], message: "\(b.label) is played by a model but names none",
                                                         fixes: [Fix(id: "C11.pick.\(b.id)", title: "Pick a model from the registry", safe: false, action: .advice)])) }
                continue
            }
            // Scenarios H3 (LAB-2555): with a package that pins models, a bare id is pinned by the package (X3 agrees).
            switch ctx.registry.pin(model, packagePins: ctx.packageModelPins) {
            case .pinned: continue
            case .floating(let current):
                let fixes: [Fix] = current.map { cur in
                    let pinned = (ctx.registry.entry(model)?.id ?? model) + "@" + cur
                    return [Fix(id: "C11.pin.\(b.id)", title: "Pin current (\(pinned))", safe: true, action: .graph { g in g.setModel(pinned, ofRole: role) })]
                } ?? [Fix(id: "C11.pick.\(b.id)", title: "Pick a version from the registry", safe: false, action: .advice)]
                out.append(CanvasProblem(check: id, at: [.block(b.id)], message: "\(b.label) runs \(model), which floats; pin it to a registry version", fixes: fixes))
            case .notInRegistry:
                out.append(CanvasProblem(check: id, at: [.block(b.id)], message: "\(b.label) runs \(model), which is not in the model registry",
                                   fixes: [Fix(id: "C11.pick.\(b.id)", title: "Pick a model from the registry", safe: false, action: .advice)]))
            case .unknownVersion(let v):
                let cur = ctx.registry.entry(model)?.current
                let pinned = (ctx.registry.entry(model)?.id ?? model) + "@" + (cur ?? "")
                out.append(CanvasProblem(check: id, at: [.block(b.id)], message: "\(b.label) runs \(model): the registry has no version \(v)",
                                   fixes: cur == nil ? [] : [Fix(id: "C11.pin.\(b.id)", title: "Pin current (\(pinned))", safe: true, action: .graph { g in g.setModel(pinned, ofRole: role) })]))
            }
        }
        return out
    }
}

/// C12 · An agent has an exam before Ship (a warning while designing, an error in Ship).
public struct C12AnAgentHasAnExam: CanvasCheck {
    public let id = "C12"
    public let title = "An agent has an exam before Ship"
    public init() {}
    public func run(_ g: Graph, _ ctx: CheckContext) -> [CanvasProblem] {
        let f = GraphFacts(g)
        let severity: CanvasProblem.Severity = ctx.place == .ship ? .error : .warning
        var out: [CanvasProblem] = []
        for b in f.checked(ctx) where GraphFacts.isModel(b) {
            let agent = f.agent(of: b)
            let named = f.role(of: b)?.properties["exam"]?.string ?? agent.flatMap { ctx.agents[$0]?.exam }
            let listed = agent.flatMap { a in ctx.exams.first { $0.value.contains(a) }?.key }
            let role = f.role(of: b)?.id ?? b.id
            let fixes: [Fix] = ctx.exams.keys.sorted().prefix(3).map { s in
                Fix(id: "C12.exam.\(b.id).\(s)", title: "Examine it with \(s)", safe: false, action: .graph { g in
                    if let i = g.roles.firstIndex(where: { $0.id == role }) { g.roles[i].properties["exam"] = .string(s) }
                })
            } + [Fix(id: "C12.drop.\(b.id)", title: "Drop an eval set on its Exam slot", safe: false, action: .advice)]
            if let n = named {
                if !ctx.exams.isEmpty && ctx.exams[n] == nil {
                    out.append(CanvasProblem(check: id, severity: severity, at: [.block(b.id)], message: "\(b.label)'s exam \(n) is not a golden set in this project", fixes: fixes))
                }
            } else if listed == nil {
                out.append(CanvasProblem(check: id, severity: severity, at: [.block(b.id)],
                                   message: "\(b.label) has no exam\(ctx.place == .ship ? "; it cannot ship" : " yet (needed before Ship)")", fixes: fixes))
            }
        }
        return out
    }
}

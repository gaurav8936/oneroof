import Foundation

// LAB-2610 · V2 F3 · The eight recipe types (nine since Trials T7j) (design reference V2 § 10, canvas "Recipe types") and the empty recipe
// (§ 11.3). A type is a template: blocks, wires, frames and checks, written as a recipe file (format 3) and read back
// through `RecipeCodec`, so a new recipe from a type is exactly the file the canvas saves. Each card shows a small graph
// and a cost-mix bar (the share of steps played by code, a small trained model, a language model, a person).
//
// The system-crew types reuse the engine parts the emulator runs (`EngineParts`: their declared ports and values), so a
// new recipe from one checks clean against a project that has those parts (Acme 2015); the builder-crew types declare
// their ports in the file (§ 9.2 agent types) and name agents One Roof can run (claude, codex, kimi).

/// What share of a recipe's steps each kind of player takes (§ 10 "cost mix bar").
public struct CostMix: Equatable, Sendable {
    public var code: Int, small: Int, lm: Int, person: Int
    public init(code: Int = 0, small: Int = 0, lm: Int = 0, person: Int = 0) { self.code = code; self.small = small; self.lm = lm; self.person = person }

    /// Role blocks by who plays them; gates and person blocks count as a person. Ghosts are not counted.
    public static func of(_ g: Graph) -> CostMix {
        var m = CostMix()
        for b in g.blocks {
            switch b.kind {
            case .code: if b.typeRef?.part == .role { m.code += 1 }
            case .small: m.small += 1
            case .lm, .agent: m.lm += 1
            case .person, .gate: m.person += 1
            default: break
            }
        }
        return m
    }

    public var total: Int { code + small + lm + person }
    /// "5 code · 1 small · 1 language model · 1 person" (the card's line).
    public var line: String { "\(code) code · \(small) small · \(lm) language model · \(person) person" }
    /// The language model's share of the steps (the Library card's "18 % of cost is language model" stands in for this
    /// until a run record gives real cost).
    public var lmShare: Double { total == 0 ? 0 : Double(lm) / Double(total) }
}

public struct RecipeType: Identifiable, Equatable, Sendable {
    public enum Crew: String, Sendable { case system, builder }
    public let id: String
    public let title: String
    /// The card's one line (§ 10 canvas).
    public let line: String
    public let crew: Crew
    public let whenToUse: String
    /// The short chip name used in the empty recipe's "Start from a type" row.
    public let chip: String
}

public enum RecipeTypes {
    public static let all: [RecipeType] = [
        RecipeType(id: "rule-change-to-action", title: "Rule change → action", line: "compare two versions of a rule, map what changed, tell the owner",
                   crew: .system, whenToUse: "a document changes something you must do", chip: "Rule change → action"),
        RecipeType(id: "documents-to-record", title: "Documents → record (escalation ladder)", line: "read a document, prove each field, escalate only what fails",
                   crew: .system, whenToUse: "turn documents into structured records cheaply", chip: "Documents → record"),
        RecipeType(id: "lookup-no-model", title: "Lookup, no model", line: "a question the register can answer exactly",
                   crew: .system, whenToUse: "anything code can answer; no model at all", chip: "Lookup, no model"),
        // LAB-3004 · Archetype 4 (initiative "Intelligent model routing"): a request plus a playbook become a reviewed HTML
        // proposal. Every model block says its studio task type (`task_type`, StudioTaskTypes.swift).
        RecipeType(id: "playbook-to-html", title: "Playbook → HTML", line: "turn a request and a playbook into a checked HTML proposal a person signs off",
                   crew: .system, whenToUse: "a designed document written to a playbook, with questions when facts are missing", chip: "Playbook → HTML"),
        RecipeType(id: "two-answers-judge", title: "Two answers → judge", line: "a high-stakes reading where two independent views beat one",
                   crew: .system, whenToUse: "high-stakes answers where you want disagreement surfaced", chip: "Two answers → judge"),
        RecipeType(id: "maker-checker", title: "Maker → checker", line: "one agent builds, a different one checks, until PASS",
                   crew: .builder, whenToUse: "any build where a second opinion is cheap", chip: "Maker → checker"),
        RecipeType(id: "plan-build-test-write-up", title: "Plan → build → test → write-up", line: "a ticket from plan to the write-up, in a straight line",
                   crew: .builder, whenToUse: "tickets with a clear done-when", chip: "Plan → build → test"),
        RecipeType(id: "fan-out-merge", title: "Fan-out → merge", line: "a list of small bugs, in parallel worktrees",
                   crew: .builder, whenToUse: "big changes that split cleanly", chip: "Fan-out → merge"),
        RecipeType(id: "fix-until-pass", title: "Fix until the tests pass", line: "loop on the finish line, within a round limit",
                   crew: .builder, whenToUse: "a failing test with a known command", chip: "Fix until green"),
        // Trials T7j (LAB-2576, Q2): the ninth type. Its finish line is the Trials runner's verdict, all-mock.
        RecipeType(id: "fix-until-trials-pass", title: "Fix until the trials pass", line: "loop until every trial passes all-mock, within 3 rounds",
                   crew: .builder, whenToUse: "a red trial set and a change that should turn it green", chip: "Fix until the trials pass"),
    ]

    public static func named(_ id: String) -> RecipeType? { all.first { $0.id == id } }

    // MARK: Files

    /// The recipe file a type gives, as written by the canvas (`RecipeCodec`, JSON, two-space indent): the bytes a new
    /// recipe from this type saves.
    public static func file(_ type: RecipeType, id: String, name: String? = nil) throws -> Data {
        let g = try graph(type, id: id, name: name)
        return try RecipeCodec().file(from: g, preserving: nil)
    }

    /// The type's graph for a new recipe `id` (positions are the caller's: Tidy places them).
    public static func graph(_ type: RecipeType, id: String, name: String? = nil) throws -> Graph {
        let text = tree(type, id: id, name: name ?? type.title).pretty
        return try RecipeCodec().graph(from: Data(text.utf8))
    }

    // MARK: The empty recipe (§ 11.3, canvas "empty recipe")

    /// A new recipe with no stages: the request block (from Intake), three ghost slots (a reader, a check, a write),
    /// wired, and a finish line, inside a budget frame. Ghosts and their wires live in the layout sidecar until they are
    /// filled (§ 13.2). LAB-2683: the request is a real block (`requests:` in the file) and the write slot is a write
    /// block's slot, so filling it gives the black write block.
    public static func empty(id: String, name: String? = nil) -> Graph {
        var g = Graph()
        g.settings = ["recipe": .string(id), "format": .number(Double(RecipeV2.formatVersion)), "name": .string(name ?? id),
                      "summary": .string(""), "version": .number(1), "kind": .string("system"),
                      "sources": .array([.string("intake")]), "record": .object(["to": .string("agents"), "handoff": .string("required")]),
                      "rehearse": .string("emulator")]
        func ghost(_ id: String, _ kind: BlockKind, _ label: String, _ sub: String, ins: [(String, PortType)], outs: [(String, PortType)]) -> Block {
            var t = TypeRef(.role, id, inputs: ins.map(\.0), outputs: outs.map(\.0))
            for (n, ty) in ins { t.inputDecls[n] = PortDecl(ty) }
            for (n, ty) in outs { t.outputDecls[n] = PortDecl(ty) }
            return Block(id: id, kind: kind, typeRef: t, label: label, sub: sub)
        }
        g.ghosts = [
            ghost("reader", .lm, "drop a reader", "reads the document", ins: [("document", .document)], outs: [("fields", .fields)]),
            ghost("field_check", .code, "drop a check", "checks its fields", ins: [("fields", .fields)], outs: [("record", .record)]),
        ]
        let write = Block(id: "write", kind: .write, typeRef: TypeRef(.write, "write", inputs: EndBlockPorts.writeInputs.map(\.name),
                                                                       outputs: EndBlockPorts.writeOutputs.map(\.name),
                                                                       inputDecls: Dictionary(uniqueKeysWithValues: EndBlockPorts.writeInputs.map { ($0.name, $0.decl) }),
                                                                       outputDecls: Dictionary(uniqueKeysWithValues: EndBlockPorts.writeOutputs.map { ($0.name, $0.decl) })),
                          label: "drop a write", sub: "where it lands")
        g.ghosts.append(write)
        let request = Block(id: "request", kind: .data, typeRef: TypeRef(.data, "request", outputs: ["request"], outputDecls: ["request": PortDecl(.request)]),
                            label: "request", sub: "from intake", properties: ["from": .string("intake")])
        g.blocks = [request, Block(id: "finish", kind: .finish, typeRef: TypeRef(.finish, "finish"), label: "Finish line", sub: "record_schema_check",
                          properties: ["check": .string("record_schema_check"), "result": .string("record")])]
        g.wires = [
            GraphWire(id: "request>reader", from: PortRef("request", "request"), to: PortRef("reader", "document")),
            GraphWire(id: "reader>field_check", from: PortRef("reader", "fields"), to: PortRef("field_check", "fields")),
            GraphWire(id: "field_check>write", from: PortRef("field_check", "record"), to: PortRef("write", "record")),
            GraphWire(id: "write>finish", from: PortRef("write", "result"), to: PortRef("finish", "in")),
        ]
        g.frames = [GraphFrame(id: "budget", kind: .budget, members: ["reader", "field_check", "write", "finish"],
                               budget: Budget(["minutes": .number(4), "per_case_usd": .number(0.03), "rounds": .number(1)]))]
        return g
    }

    /// What stands between a design and Rehearse (canvas "empty recipe": "3 problems before this can rehearse"): open
    /// slots, nothing that writes the result, no block that checks a model's output. Ghosts are allowed while designing.
    public static func readiness(_ g: Graph) -> [String] {
        var out: [String] = []
        if !g.ghosts.isEmpty { out.append("\(g.ghosts.count) open slot\(g.ghosts.count == 1 ? "" : "s")") }
        let stages = g.blocks.filter { $0.typeRef?.part == .role }
        if stages.isEmpty { out.append("no stages yet") }
        let writes = g.blocks.contains { $0.typeRef?.part == .write } || stages.contains { b in
            b.kind == .write || b.ports.outputs.contains { [.record, .queue].contains($0.type) }
                || g.role(b.typeRef?.name ?? "")?.properties["writes"] != nil
        }
        if !writes { out.append("nothing writes the result") }
        let models = stages.filter { [.small, .lm, .agent].contains($0.kind) }
        if !models.isEmpty || !g.ghosts.filter({ [.small, .lm, .agent].contains($0.kind) }).isEmpty {
            let checked = models.contains { m in
                g.wires.contains { w in w.from.block == m.id && (g.block(w.to.block).map { [.code, .gate, .person].contains($0.kind) } ?? false) }
            }
            if !checked { out.append("no block checks a model's output") }
        }
        return out
    }

    // MARK: Templates

    typealias J = JSONValue
    static func obj(_ pairs: [(String, J?)]) -> J {
        var o: [String: J] = [:]
        for (k, v) in pairs { if let v { o[k] = v } }
        return .object(o)
    }
    static func arr(_ xs: [String]) -> J { .array(xs.map { .string($0) }) }
    static func port(_ name: String, _ type: PortType, _ values: [String]? = nil) -> J {
        obj([("name", .string(name)), ("type", .string(type.rawValue)), ("values", values.map(arr))])
    }
    static func role(_ by: String, agent: String? = nil, model: String? = nil, _ extra: [String: J] = [:]) -> J {
        obj([("by", .string(by)), ("agent", agent.map { .string($0) }), ("model", model.map { .string($0) })]).merging(extra)
    }
    static func stage(_ id: String, _ role: String, ins: [J], outs: [J], _ extra: [String: J] = [:]) -> J {
        obj([("id", .string(id)), ("role", .string(role)), ("inputs", .array(ins)), ("outputs", .array(outs))]).merging(extra)
    }
    /// A stage played by an engine part: its declared ports (all, or only the named inputs).
    static func part(_ id: String, _ role: String, _ agent: String, only: [String]? = nil, _ extra: [String: J] = [:]) -> J {
        let p = EngineParts.named(agent)!
        let ins = p.inputs.filter { only?.contains($0.name) ?? true }.map { port($0.name, $0.decl.type, $0.decl.values) }
        let outs = p.outputs.map { port($0.name, $0.decl.type, $0.decl.values) }
        return stage(id, role, ins: ins, outs: outs, extra)
    }
    static func tr(_ from: String, _ to: String, _ when: J? = nil, _ says: String? = nil) -> J {
        obj([("id", .string("\(from)>\(to)")), ("from", .string(from)), ("to", .string(to)), ("when", when), ("says", says.map { .string($0) })])
    }
    static func result(_ v: String) -> J { obj([("output", "result"), ("equals", .string(v))]) }
    static func results(_ vs: [String]) -> J { obj([("output", "result"), ("in", arr(vs))]) }
    static func verdict(_ v: String, roundsLeft: Bool? = nil) -> J {
        obj([("verdict", .string(v)), ("rounds_left", roundsLeft.map { .bool($0) })])
    }
    static let verdictPort = port("verdict", .verdict, ["PASS", "FAIL"])
    /// The review queue every system crew ends in (Acme 2015's `review` gate, asked of the owning reviewer).
    static func review(shows: [String], answers: [String] = ["approve", "correct", "reject", "escalate"]) -> J {
        var pairs: [(String, J?)] = [("id", "review"), ("asks", "the owning reviewer"), ("shows", arr(shows)), ("answers", arr(answers))]
        for a in answers {
            pairs.append(("on_\(a)", .string(a == "reject" ? "end" : a == "escalate" ? "review" : "finish")))
        }
        pairs.append(("timeout", obj([("after", "72h"), ("then", "remind")])))
        return obj(pairs)
    }
    static func top(_ id: String, _ name: String, kind: String, pattern: String?, lead: String?, sources: [String], roles: [String: J],
                    stages: [J], transitions: [J], gates: [J] = [], groups: [String: J]? = nil, finish: J, budget: J, summary: String) -> J {
        obj([("recipe", .string(id)), ("format", .number(Double(RecipeV2.formatVersion))), ("name", .string(name)), ("summary", .string(summary)),
             ("version", 1), ("kind", .string(kind)), ("pattern", pattern.map { .string($0) }), ("lead", lead.map { .string($0) }),
             ("sources", arr(sources)), ("roles", .object(roles)), ("stages", .array(stages)), ("groups", groups.map { .object($0) }),
             ("transitions", .array(transitions)), ("gates", gates.isEmpty ? nil : .array(gates)), ("finish_line", finish), ("budget", budget),
             ("record", obj([("to", "agents"), ("handoff", "required")])), ("rehearse", kind == "system" ? "emulator" : "none")])
    }

    static func tree(_ type: RecipeType, id: String, name: String) -> J {
        let summary = type.line.prefix(1).uppercased() + type.line.dropFirst() + "."
        switch type.id {
        case "rule-change-to-action":
            return top(id, name, kind: "system", pattern: "pipeline", lead: "router", sources: ["intake"], roles: [
                "cutter": role("code", agent: "provision-cutter"), "shortlist": role("code", agent: "bm25-shortlist"),
                "matcher": role("small-model", agent: "matcher", model: "ed-minilm-l6-3way"), "guard": role("code", agent: "numbers-guard"),
                "mapper": role("code", agent: "obligation-mapper"), "checker": role("code", agent: "citation-checker"),
                "interpreter": role("model", agent: "warrant-writer", model: "claude-haiku-4-5"), "router": role("code", agent: "reviewer-router"),
            ], stages: [
                part("cutter", "cutter", "provision-cutter"), part("shortlist", "shortlist", "bm25-shortlist"),
                part("matcher", "matcher", "matcher"), part("guard", "guard", "numbers-guard"),
                part("mapper", "mapper", "obligation-mapper", ["recorded_only": arr(["unmapped"])]),
                part("checker", "checker", "citation-checker", ["recorded_only": arr(["escalate"])]),
                part("interpreter", "interpreter", "warrant-writer"), part("router", "router", "reviewer-router", only: ["warrant", "affected"]),
            ], transitions: [
                tr("cutter", "shortlist", result("ok")), tr("shortlist", "matcher", result("ok")),
                tr("matcher", "guard", result("ok")), tr("matcher", "review", result("escalate"), "No recording for this input: a person decides."),
                tr("guard", "mapper", results(["ok", "escalate"]), "The guard can only escalate: every change goes on."),
                tr("mapper", "checker", result("ok")), tr("checker", "interpreter", results(["ok", "escalate"]), "The warrant is always written."),
                tr("interpreter", "router", result("ok")), tr("interpreter", "review", result("escalate"), "No recording for this input: a person decides."),
                tr("router", "review", result("ok"), "The owner's reviewer reads the warrant."),
            ], gates: [review(shows: ["warrant", "citations"])],
            finish: obj([("check", "a warrant with old and new citations in the owning reviewer's queue"), ("result", "review")]),
            budget: obj([("minutes", 2), ("per_case_usd", 0.05)]), summary: summary)

        case "documents-to-record":
            return top(id, name, kind: "system", pattern: "escalation-ladder", lead: "router", sources: ["intake"], roles: [
                "fast_reader": role("model", agent: "fast-reader", model: "claude-haiku-4-5"), "prover": role("code", agent: "citation-prover"),
                "rules": role("code", agent: "customer-floors"), "strong_reader": role("model", agent: "strong-reader", model: "claude-sonnet-4-5"),
                "router": role("code", agent: "field-review-router"),
            ], stages: [
                part("fast_reader", "fast_reader", "fast-reader"), part("prover", "prover", "citation-prover"),
                part("rules", "rules", "customer-floors"), part("strong_reader", "strong_reader", "strong-reader"),
                part("router", "router", "field-review-router"),
            ], transitions: [
                tr("fast_reader", "prover", result("ok")), tr("fast_reader", "review", result("escalate"), "No recording for this input: a person decides."),
                tr("prover", "rules", result("ok")),
                tr("rules", "strong_reader", obj([("output", "failing"), ("present", true)]), "Only the fields below their floor go to the stronger reader."),
                tr("rules", "router", obj([("output", "failing"), ("present", false)]), "Every field proved."),
                tr("strong_reader", "router", results(["ok", "skipped"])),
                tr("strong_reader", "review", result("escalate"), "No recording for this input: a person decides."),
                tr("router", "review", result("ok"), "Every failing field is in a review queue: a person decides."),
            ], gates: [review(shows: ["fields"])],
            finish: obj([("check", "every failing field in a review queue"), ("result", "review")]),
            budget: obj([("minutes", 2), ("per_case_usd", 0.03)]), summary: summary)

        case "lookup-no-model":
            return top(id, name, kind: "system", pattern: "pipeline", lead: "router", sources: ["intake"], roles: [
                "lookup": role("code", agent: "register-lookup"), "router": role("code", agent: "reviewer-router"),
            ], stages: [
                part("lookup", "lookup", "register-lookup"), part("router", "router", "reviewer-router", only: ["obligations"]),
            ], transitions: [
                tr("lookup", "router", result("ok")), tr("router", "review", result("ok"), "A reviewer confirms the answer before it is sent."),
            ], gates: [review(shows: ["obligations"])],
            finish: obj([("check", "matching obligations with owners, confirmed by a reviewer"), ("result", "review")]),
            budget: obj([("minutes", 1), ("per_case_usd", 0)]), summary: summary)

        case "playbook-to-html":
            return playbookToHTML(id, name, summary: summary)

        case "two-answers-judge":
            return top(id, name, kind: "system", pattern: "two-answers-judge", lead: "judge", sources: ["intake"], roles: [
                "first_reader": role("model", agent: "first-reader", model: "claude-haiku-4-5", ["does": "Read the document and give every field."]),
                "second_reader": role("model", agent: "second-reader", model: "moonshot/kimi-k3", ["does": "Read it again, independently, with another model."]),
                "judge": role("model", agent: "answer-judge", model: "claude-sonnet-4-5", ["does": "Pick or combine the two answers; FAIL when they cannot be reconciled."]),
                "verifier": role("code", ["does": "Prove every field against its span in the document."]),
            ], stages: [
                stage("first_reader", "first_reader", ins: [port("document", .document)], outs: [port("fields", .fields)]),
                stage("second_reader", "second_reader", ins: [port("document", .document)], outs: [port("fields", .fields)]),
                stage("judge", "judge", ins: [port("fields", .fields)], outs: [port("fields", .fields), verdictPort],
                      ["waits_for": arr(["first_reader", "second_reader"])]),
                stage("verifier", "verifier", ins: [port("fields", .fields), port("verdict", .verdict)], outs: [port("proved", .fields)]),
            ], transitions: [
                tr("first_reader", "judge"), tr("second_reader", "judge"),
                tr("judge", "verifier", verdict("PASS"), "The judge picked or combined an answer."),
                tr("judge", "review", verdict("FAIL"), "The two answers disagree: a person decides."),
                tr("verifier", "finish"),
            ], gates: [review(shows: ["fields"], answers: ["approve", "reject"])],
            finish: obj([("check", "every field proved against its span"), ("result", "record")]),
            budget: obj([("minutes", 3), ("per_case_usd", 0.08)]), summary: summary)

        case "maker-checker":
            return top(id, name, kind: "builder", pattern: "maker-checker", lead: "maker", sources: ["linear", "typed-ask"], roles: [
                "maker": role("model", agent: "claude", ["does": "Build the change in the worktree, with tests."]),
                "checker": role("model", agent: "codex", ["does": "Review the diff against done-when; PASS, or list what to fix.", "independent_of": "maker"]),
            ], stages: [
                stage("build", "maker", ins: [port("scope", .scope), port("verdict", .verdict)], outs: [port("handoff", .handoff)]),
                stage("check", "checker", ins: [port("handoff", .handoff)], outs: [verdictPort]),
            ], transitions: [
                tr("build", "check", nil, "Every build is checked by someone else."),
                tr("check", "finish", verdict("PASS")),
                tr("check", "build", verdict("FAIL", roundsLeft: true), "Send back with the checker's reasons."),
                tr("check", "end", verdict("FAIL", roundsLeft: false), "Still FAIL and no rounds left."),
            ], finish: obj([("check", "swift test"), ("timeout", "15m"), ("result", "qa")]),
            budget: obj([("minutes", 60), ("dollars", 4), ("rounds", 3)]), summary: summary)

        case "plan-build-test-write-up":
            return top(id, name, kind: "builder", pattern: "pipeline", lead: "planner", sources: ["linear", "typed-ask"], roles: [
                "planner": role("model", agent: "claude", ["does": "Read the ticket; say the scope, what done means and a short plan."]),
                "builder": role("model", agent: "claude", ["does": "Build the change in the worktree, with tests."]),
                "tester": role("model", agent: "codex", ["does": "Run the tests and try the change; PASS or FAIL with reasons."]),
                "writer": role("model", agent: "kimi", ["does": "Write up what changed, why, and how it was tested."]),
            ], stages: [
                stage("plan", "planner", ins: [port("ticket", .request)], outs: [port("scope", .scope)]),
                stage("build", "builder", ins: [port("scope", .scope), port("verdict", .verdict)], outs: [port("handoff", .handoff)]),
                stage("test", "tester", ins: [port("handoff", .handoff)], outs: [verdictPort]),
                stage("write_up", "writer", ins: [port("verdict", .verdict), port("handoff", .handoff)], outs: [port("write_up", .record)]),
            ], transitions: [
                tr("plan", "build"), tr("build", "test"),
                tr("test", "write_up", verdict("PASS")),
                tr("test", "build", verdict("FAIL", roundsLeft: true), "Send back with the tester's reasons."),
                tr("test", "end", verdict("FAIL", roundsLeft: false), "Still FAIL and no rounds left."),
                tr("write_up", "finish"),
            ], finish: obj([("check", "swift test"), ("timeout", "15m"), ("result", "qa")]),
            budget: obj([("minutes", 120), ("dollars", 4), ("rounds", 3)]), summary: summary)

        case "fix-until-trials-pass":
            // Trials T7j: the checker is the headless Trials runner, all-mock, writing a Factory verdict file. The fixer
            // may change the system, never a scenario's expectations (accepting new behaviour is a person's signed click).
            return top(id, name, kind: "builder", pattern: "loop-until-check", lead: "fixer", sources: ["linear", "typed-ask"], roles: [
                "fixer": role("model", agent: "claude", ["does": "Make the failing trials pass by changing the system, never a scenario's expectations."]),
            ], stages: [
                stage("fix", "fixer", ins: [port("ticket", .request), port("verdict", .verdict)], outs: [port("handoff", .handoff)]),
            ], transitions: [
                tr("fix", "finish", nil, "Run the trials all-mock."),
            ], finish: obj([("check", "roof trials run --mode mock --verdict trials.verdict"), ("timeout", "10m"), ("result", "qa"), ("on_fail", "fix")]),
            budget: obj([("minutes", 45), ("dollars", 3), ("rounds", 3)]), summary: summary)
        case "fan-out-merge":
            let worker = { (n: Int) -> J in
                stage("worker_\(n)", "worker_\(n)", ins: [port("parts", .scope)], outs: [port("handoff", .handoff)])
            }
            return top(id, name, kind: "builder", pattern: "fan-out-merge", lead: "splitter", sources: ["linear", "typed-ask"], roles: [
                "splitter": role("model", agent: "claude", ["does": "Split the work into at most 12 parts that do not touch the same files."]),
                "worker_1": role("model", agent: "claude", ["does": "Do one part in its own worktree."]),
                "worker_2": role("model", agent: "codex", ["does": "Do one part in its own worktree."]),
                "worker_3": role("model", agent: "kimi", ["does": "Do one part in its own worktree."]),
                "merger": role("model", agent: "claude", ["does": "Merge the branches and run the whole test suite."]),
            ], stages: [
                stage("split", "splitter", ins: [port("ticket", .request)], outs: [port("parts", .scope)]),
                worker(1), worker(2), worker(3),
                stage("merge", "merger", ins: [port("handoff", .handoff)], outs: [port("branch", .record)],
                      ["waits_for": arr(["worker_1", "worker_2", "worker_3"])]),
            ], transitions: [
                tr("split", "worker_1"), tr("split", "worker_2"), tr("split", "worker_3"),
                tr("worker_1", "merge"), tr("worker_2", "merge"), tr("worker_3", "merge"), tr("merge", "finish"),
            ], groups: ["lanes": obj([("stages", arr(["worker_1", "worker_2", "worker_3"]))])],
            finish: obj([("check", "swift test"), ("timeout", "20m"), ("result", "pr")]),
            budget: obj([("minutes", 120), ("dollars", 4), ("rounds", 1), ("parallel", 3)]), summary: summary)

        default: // fix-until-pass
            return top(id, name, kind: "builder", pattern: "loop-until-check", lead: "fixer", sources: ["linear", "typed-ask"], roles: [
                "fixer": role("model", agent: "claude", ["does": "Make the failing test pass without weakening it."]),
            ], stages: [
                stage("fix", "fixer", ins: [port("ticket", .request), port("verdict", .verdict)], outs: [port("handoff", .handoff)]),
            ], transitions: [
                tr("fix", "finish", nil, "Run the tests."),
            ], finish: obj([("check", "swift test"), ("timeout", "15m"), ("result", "qa"), ("on_fail", "fix")]),
            budget: obj([("minutes", 60), ("dollars", 4), ("rounds", 5)]), summary: summary)
        }
    }

    // MARK: Archetype 4 · playbook → HTML (LAB-3004)

    /// The agents archetype 4's recipe names, by role (their files, recordings and tools come from the stand-in source,
    /// `examples/proposal-desk`).
    public static let playbookAgents: [String: String] = [
        "classifier": "request-classifier", "fact_extractor": "fact-extractor", "matcher": "playbook-matcher", "router": "proposal-router",
        "planner": "section-planner", "answerer": "playbook-answerer", "writer": "section-writer", "html_builder": "html-generator",
        "checks": "html-checks", "critic": "proposal-critic", "cover_note": "cover-note-writer",
    ]

    /// The eight steps of the initiative's run (intake → playbook match → plan → questions → write → HTML → checks →
    /// sign-off). Every model block carries its studio task type; the code checks come before the rubric critique; a
    /// person answers the questions and signs off.
    static func playbookToHTML(_ id: String, _ name: String, summary: String) -> J {
        let haiku = "claude-haiku-4-5", sonnet = "claude-sonnet-4-5"
        func model(_ agent: String, _ m: String, _ task: StudioTaskType, _ does: String) -> J {
            role("model", agent: agent, model: m, ["task_type": .string(task.rawValue), "does": .string(does)])
        }
        func command(_ agent: String, _ tool: String, _ does: String) -> J {
            role("code", agent: agent, ["kind": "command", "command": arr([tool]), "timeout": 20, "does": .string(does)])
        }
        let ok = ["ok", "escalate"]
        func res(_ values: [String] = ok) -> J { port("result", .result, values) }
        // The questions step is a person until human tools exist (LAB-2984: ask, choose, confirm as Tools-place blocks).
        let questions = obj([("id", "questions"), ("asks", "the owning reviewer"), ("shows", arr(["open_points", "answers"])),
                             ("answers", arr(["approve", "reject"])), ("on_approve", "write"), ("on_reject", "end"),
                             ("says", "TODO LAB-2984: a human tool (ask, choose, confirm) replaces this person step. Until then the owning reviewer answers the open points here: approve = answered, go on and write; reject = send the request back."),
                             ("timeout", obj([("after", "48h"), ("then", "remind")]))])
        return top(id, name, kind: "system", pattern: StudioTaskTypes.requiredPattern, lead: "router", sources: ["intake"], roles: [
            "classifier": model("request-classifier", haiku, .classify, "Label the request: proposal kind, segment and urgency."),
            "fact_extractor": model("fact-extractor", haiku, .extract, "Pull the facts: customer, services, budget, deadline, constraints; list what is missing."),
            "matcher": command("playbook-matcher", "tools/playbook-match.py", "Pick the playbook and its version for the kind, and say why."),
            "router": role("code", agent: "proposal-router", ["does": "Choose the reviewer who answers the questions and signs off."]),
            "planner": model("section-planner", sonnet, .plan, "Turn the playbook into a section plan for this customer, with what each section must say."),
            "answerer": model("playbook-answerer", haiku, .answerFromSource, "Settle open points the playbook itself answers; ask a person only what it cannot."),
            "writer": model("section-writer", sonnet, .writeSection, "Write each section against its plan item, using only the request's facts and the price list."),
            "html_builder": model("html-generator", sonnet, .generateHTML, "Assemble the sections into HTML with the brand template."),
            "checks": command("html-checks", "tools/html-checks.py", "Code checks: valid HTML, required sections, prices only from the list, no placeholders, length."),
            "critic": model("proposal-critic", haiku, .critique, "Score the proposal against the rubric (a different model from the writer)."),
            "cover_note": model("cover-note-writer", haiku, .summarise, "Write the short cover note the reviewer reads first."),
        ], stages: [
            stage("classify", "classifier", ins: [port("request", .request)], outs: [port("kind", .label), port("segment", .label), res()]),
            stage("extract", "fact_extractor", ins: [port("request", .request)], outs: [port("facts", .fields), port("missing", .fields), res()]),
            stage("match", "matcher", ins: [port("kind", .label), port("segment", .label), port("facts", .fields)], outs: [port("playbook", .document), res()],
                  ["waits_for": arr(["classify", "extract"])]),
            stage("plan", "planner", ins: [port("playbook", .document), port("facts", .fields), port("missing", .fields)],
                  outs: [port("section_plan", .scope), port("open_points", .fields), res()]),
            stage("answer", "answerer", ins: [port("open_points", .fields), port("playbook", .document)],
                  outs: [port("answers", .fields), res(["ok", "ask", "escalate"])]),
            stage("write", "writer", ins: [port("section_plan", .scope), port("facts", .fields), port("answers", .fields)],
                  outs: [port("sections", .record), res()]),
            stage("html", "html_builder", ins: [port("sections", .record)], outs: [port("html", .document), res()]),
            stage("check", "checks", ins: [port("html", .document)], outs: [port("failures", .fields), res()]),
            stage("critique", "critic", ins: [port("failures", .fields), port("html", .document)], outs: [port("scores", .fields), res()]),
            stage("cover", "cover_note", ins: [port("scores", .fields), port("html", .document)], outs: [port("cover_note", .record), res()]),
            stage("route", "router", ins: [port("cover_note", .record)], outs: [port("queue", .queue), res(["ok"])]),
        ], transitions: [
            tr("classify", "match", result("ok")), tr("extract", "match", result("ok")),
            tr("classify", "review", result("escalate"), "No recording for this input: a person decides."),
            tr("extract", "review", result("escalate"), "No recording for this input: a person decides."),
            tr("match", "plan", result("ok")),
            tr("match", "review", result("escalate"), "No playbook fits this kind: a person decides."),
            tr("plan", "answer", result("ok")),
            tr("plan", "review", result("escalate"), "No recording for this input: a person decides."),
            tr("answer", "write", result("ok"), "The playbook settles every open point."),
            tr("answer", "questions", result("ask"), "Facts are missing or the playbook asks for a choice: ask the person."),
            tr("answer", "review", result("escalate"), "No recording for this input: a person decides."),
            tr("write", "html", result("ok")),
            tr("write", "review", result("escalate"), "No recording for this input: a person decides."),
            tr("html", "check", result("ok")),
            tr("html", "review", result("escalate"), "No recording for this input: a person decides."),
            tr("check", "critique", result("ok"), "Code checks first; the rubric critique only after they pass."),
            tr("check", "review", result("escalate"), "A code check failed: a person sees the failures."),
            tr("critique", "cover", results(["ok", "escalate"]), "The critique informs the reviewer; it never blocks on its own."),
            tr("cover", "route", results(["ok", "escalate"])),
            tr("route", "review", result("ok"), "Every proposal ends with a person."),
        ], gates: [review(shows: ["html", "failures", "scores", "cover_note"]), questions],
        finish: obj([("check", "a checked HTML proposal, signed off by a person"), ("result", "review")]),
        budget: obj([("minutes", 4), ("per_case_usd", 0.25)]), summary: summary)
    }
}

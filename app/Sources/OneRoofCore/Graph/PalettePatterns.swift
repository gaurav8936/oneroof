import Foundation

// LAB-2683 · V2 F3+ · The palette's Patterns section (design reference V2 Appendix A, recipe set: maker → checker,
// escalation ladder, two answers → judge, fan-out → merge). A pattern is several blocks, their roles and the wires
// between them, dropped as one undo step inside a pattern frame (a group in the file, `groups.<id>.stages`), so it
// saves like any group. The person wires it into the recipe and picks the models; the checks say what is missing.

public struct PalettePattern: Identifiable, Equatable, Sendable {
    public struct Step: Equatable, Sendable {
        public var id: String
        public var kind: BlockKind
        public var inputs: [(String, PortType)]
        public var outputs: [(String, PortType, [String]?)]
        public var extra: [String: JSONValue]
        public var does: String
        public static func == (a: Step, b: Step) -> Bool {
            a.id == b.id && a.kind == b.kind && a.inputs.map(\.0) == b.inputs.map(\.0) && a.outputs.map(\.0) == b.outputs.map(\.0)
        }
    }
    public struct Link: Equatable, Sendable {
        public var from: String, out: String, to: String, input: String
        public var when: Condition?
        public var says: String?
        public var back: Bool
    }
    public let id: String
    public let title: String
    public let line: String
    /// The palette row's shape: the pattern's main player.
    public let kind: BlockKind
    public let steps: [Step]
    public let links: [Link]
}

public enum PalettePatterns {
    static func step(_ id: String, _ kind: BlockKind, ins: [(String, PortType)], outs: [(String, PortType, [String]?)],
                     _ does: String, _ extra: [String: JSONValue] = [:]) -> PalettePattern.Step {
        PalettePattern.Step(id: id, kind: kind, inputs: ins, outputs: outs, extra: extra, does: does)
    }
    static func link(_ f: String, _ o: String, _ t: String, _ i: String, when: Condition? = nil, says: String? = nil, back: Bool = false) -> PalettePattern.Link {
        PalettePattern.Link(from: f, out: o, to: t, input: i, when: when, says: says, back: back)
    }
    static let pf = ["PASS", "FAIL"]

    public static let all: [PalettePattern] = [
        PalettePattern(id: "maker-checker", title: "Maker → checker", line: "one makes, another checks until PASS", kind: .lm, steps: [
            step("maker", .lm, ins: [("scope", .scope), ("reasons", .verdict)], outs: [("handoff", .handoff, nil)], "Make the change and hand it off."),
            step("checker", .lm, ins: [("handoff", .handoff)], outs: [("verdict", .verdict, pf)], "Check the handoff; PASS or FAIL with reasons.",
                 ["independent_of": .string("maker")]),
        ], links: [
            link("maker", "handoff", "checker", "handoff"),
            link("checker", "verdict", "maker", "reasons", when: .all([.verdict(.fail), .roundsLeft]), says: "Send back with the checker's reasons.", back: true),
        ]),
        PalettePattern(id: "escalation-ladder", title: "Escalation ladder", line: "a cheap read, proved; only what fails goes up", kind: .lm, steps: [
            step("reader", .lm, ins: [("document", .document)], outs: [("fields", .fields, nil)], "Read the fields, each with its span."),
            step("field_check", .code, ins: [("fields", .fields)], outs: [("failing", .fields, nil)], "Prove each field against its floor."),
            step("strong_reader", .lm, ins: [("failing", .fields)], outs: [("fields", .fields, nil)], "Read only the fields below their floor."),
        ], links: [
            link("reader", "fields", "field_check", "fields"),
            link("field_check", "failing", "strong_reader", "failing", when: .present("failing"), says: "Only the fields below their floor go up."),
        ]),
        PalettePattern(id: "two-answers-judge", title: "Two answers → judge", line: "two independent reads, a judge picks", kind: .lm, steps: [
            step("first", .lm, ins: [("document", .document)], outs: [("fields", .fields, nil)], "Answer on your own."),
            step("second", .lm, ins: [("document", .document)], outs: [("fields", .fields, nil)], "Answer on your own, with another model."),
            step("judge", .lm, ins: [("first.fields", .fields), ("second.fields", .fields)], outs: [("verdict", .verdict, pf)],
                 "Compare the two answers; PASS when they agree.", ["independent_of": .string("first")]),
        ], links: [
            link("first", "fields", "judge", "first.fields"),
            link("second", "fields", "judge", "second.fields"),
        ]),
        PalettePattern(id: "fan-out-merge", title: "Fan-out → merge", line: "split, work in parallel, merge", kind: .agent, steps: [
            step("splitter", .lm, ins: [("scope", .scope)], outs: [("parts", .scope, nil)], "Split the work into parts that touch different files."),
            step("worker", .lm, ins: [("part", .scope)], outs: [("handoff", .handoff, nil)], "Do one part.", ["fan_out": .bool(true)]),
            step("merger", .lm, ins: [("worker.handoff", .handoff)], outs: [("handoff", .handoff, nil)], "Merge the parts.",
                 ["waits_for": .array([.string("worker")])]),
        ], links: [
            link("splitter", "parts", "worker", "part", when: .present("parts")),
            link("worker", "handoff", "merger", "worker.handoff"),
        ]),
        // LAB-3009: the model-router block before a model block, its check, and the way back up when the check fails.
        PalettePattern(id: "model-router", title: "Model router", line: "Train's router picks the model; a failed check goes one rung up", kind: .code, steps: [
            step("model_router", .code, ins: [("request", .request), ("verdict", .verdict)], outs: [("model", .label, nil)],
                 "Pick the model for the next block from Train's router; fall back to the incumbent; on a failed check, escalate.",
                 ["kind": .string(ModelRouterBlock.kind), "routes": .string("routed_model"), "router": .string(ModelRouterBlock.defaultRouter)]),
            step("routed_model", .lm, ins: [("model", .label), ("request", .request)], outs: [("answer", .answer, nil)],
                 "Do the step with the model the router chose.", ["task_type": .string(StudioTaskType.classify.rawValue)]),
            step("routed_check", .code, ins: [("answer", .answer)], outs: [("verdict", .verdict, pf)], "Check the answer; FAIL sends it back to the router."),
        ], links: [
            link("model_router", "model", "routed_model", "model"),
            link("routed_model", "answer", "routed_check", "answer"),
            link("routed_check", "verdict", "model_router", "verdict", when: .verdict(.fail), says: "Escalate: the router picks the strongest model not yet tried.", back: true),
        ]),
    ]

    public static func named(_ id: String) -> PalettePattern? { all.first { $0.id == id } }
}

public extension GraphEditor {
    /// Drops a pattern at `p`: its blocks (ids made unique with `_2` …), their roles, the wires between them and a
    /// pattern frame round them, as ONE undo step. Returns the frame's id. In a builder recipe the model players become
    /// builder agents.
    @discardableResult
    func addPattern(_ id: String, at p: GraphPoint) throws -> FrameID {
        guard let pat = PalettePatterns.named(id) else { throw GraphEditError.noMatchingPorts("No pattern \(id).") }
        return try apply("Add \(pat.title)") { g, l in
            let builder = (g.settings["kind"]?.string ?? "builder") == "builder"
            let taken = Set((g.blocks + g.ghosts).map(\.id) + g.roles.map(\.id))
            var suffix = 1
            func name(_ s: String) -> String { suffix == 1 ? s : "\(s)_\(suffix)" }
            while pat.steps.contains(where: { taken.contains(name($0.id)) }) { suffix += 1 }
            var gid = "group:" + name(id.replacingOccurrences(of: "-", with: "_"))
            while g.frame(gid) != nil { gid += "_" }
            let x0 = CanvasMetrics.snap(p.x), y0 = CanvasMetrics.snap(p.y)
            for (i, s) in pat.steps.enumerated() {
                let bid = name(s.id)
                var t = TypeRef(.role, bid, inputs: s.inputs.map(\.0), outputs: s.outputs.map(\.0))
                for (n, ty) in s.inputs { t.inputDecls[n] = PortDecl(ty) }
                for (n, ty, vs) in s.outputs { t.outputDecls[n] = PortDecl(ty, values: vs) }
                var props = s.extra
                props["independent_of"] = nil
                if case .array(let ws)? = props["waits_for"] { props["waits_for"] = .array(ws.compactMap { $0.string.map { .string(name($0)) } }) }
                let kind: BlockKind = s.kind == .code ? .code : (builder ? .agent : .lm)
                g.blocks.append(Block(id: bid, kind: kind, typeRef: t, label: bid.replacingOccurrences(of: "_", with: " "), properties: props))
                var rp: [String: JSONValue] = ["does": .string(s.does)]
                // LAB-3009: a part's own settings live on its role (the recipe file), where the emulator reads them.
                for k in ["kind", "routes", "router", "task_type"] { if let v = s.extra[k] { rp[k] = k == "routes" ? .string(name(v.string ?? "")) : v } }
                if let other = s.extra["independent_of"]?.string { rp["independent_of"] = .string(name(other)) }
                g.roles.append(GraphRole(id: bid, by: s.kind == .code ? "code" : "model", properties: rp))
                // Two answers sit one above the other; the rest go left to right.
                let col = pat.id == "two-answers-judge" ? (i < 2 ? 0 : 1) : i
                let row = pat.id == "two-answers-judge" && i == 1 ? 1 : 0
                l.positions[bid] = GraphPoint(x: x0 + Double(col) * 210, y: y0 + Double(row) * (CanvasMetrics.blockHeight + 44))
            }
            for k in pat.links {
                let a = name(k.from), b = name(k.to)
                g.wires.append(GraphWire(id: GraphEditor.freshWireId(a, b, in: g), from: PortRef(a, k.out), to: PortRef(b, k.input),
                                         when: k.when, says: k.says, isSendBack: k.back))
            }
            g.frames.append(GraphFrame(id: gid, kind: .pattern, members: pat.steps.map { name($0.id) }))
            l.frames = FrameMembership.fitted(g, l)
            return gid
        }
    }
}

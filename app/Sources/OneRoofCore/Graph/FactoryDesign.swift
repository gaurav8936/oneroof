import Foundation

// LAB-2607 – LAB-2612 · LAB-2670 · V2 F3 · Factory Build, the pure half: every Designer edit as ONE undo step on the
// editor's stack (the wire's condition, "otherwise", says; who plays a block; retries and timeout badges; the async
// lane's chunk dial; the review queue's Who / Shows / Answers / SLA; the recipe's settings; filling a slot), the D61
// fold and collapsible frames, a block's evidence read from the project's files, and the Library's summaries
// (cards, shared parts, uses). No AppKit or SwiftUI: the workbench and the app draw it.

// MARK: - The Designer's edits

public extension GraphEditor {
    /// The wire's condition (§ 6.2 "Move it when"); nil = always.
    func setCondition(_ wire: WireID, _ c: Condition?) throws {
        guard graph.wire(wire) != nil else { throw GraphEditError.unknownWire(wire) }
        try apply("Change condition") { g, _ in
            let i = g.wires.firstIndex { $0.id == wire }!
            g.wires[i].when = c
            // A file key the canvas did not model (format 2's `step: done`) is replaced by the picked condition.
            if c != nil { g.wires[i].properties["when"] = nil }
        }
    }

    /// The sentence people read (`says`): never decides anything. Blank removes it.
    func setSays(_ wire: WireID, _ s: String?) throws {
        guard graph.wire(wire) != nil else { throw GraphEditError.unknownWire(wire) }
        let text = s?.trimmingCharacters(in: .whitespacesAndNewlines)
        try apply("Change what the wire says") { g, _ in
            let i = g.wires.firstIndex { $0.id == wire }!
            g.wires[i].says = (text?.isEmpty ?? true) ? nil : text
        }
    }

    /// Where the values no wire takes go (§ 6.2 "Otherwise"): one wire from `block` that holds when `output` is one of
    /// `values`, to `target` (`end` = "recorded, not sent on"). Adds the end block when it is missing.
    @discardableResult
    func addOtherwise(from block: BlockID, output: String, values: [String], to target: BlockID = "end") throws -> WireID {
        guard let b = graph.block(block) else { throw GraphEditError.unknownBlock(block) }
        guard !values.isEmpty else { throw GraphEditError.noMatchingPorts("Every value of \(output) already has a path.") }
        let isGate = b.kind == .gate
        return try apply(target == "end" ? "Record the rest, not sent on" : "Send the rest to \(target)") { g, _ in
            if g.block(target) == nil {
                guard target == "end" else { throw GraphEditError.unknownBlock(target) }
                g.blocks.append(Block(id: "end", kind: .finish, typeRef: TypeRef(.end, "end"), label: "End"))
            }
            let port = isGate ? output : (b.ports.outputs.first { $0.type != .result }?.name ?? output)
            let to = g.block(target)?.ports.inputs.first?.name ?? "in"
            let id = Self.freshWireId(block, target, in: g)
            let when: Condition = isGate ? .gateAnswer(output) : .outputIn(output, values)
            g.wires.append(GraphWire(id: id, from: PortRef(block, port), to: PortRef(target, to), when: when,
                                     says: target == "end" ? "recorded, not sent on" : nil, source: isGate ? .gateAnswer : .transition))
            return id
        }
    }

    /// Moves the end of a wire to another block (its first input the wire's type feeds, else its first input).
    func retarget(_ wire: WireID, to target: BlockID) throws {
        guard let w = graph.wire(wire) else { throw GraphEditError.unknownWire(wire) }
        guard let b = graph.block(target) else { throw GraphEditError.unknownBlock(target) }
        let type = graph.block(w.from.block)?.ports.output(w.from.port)?.type ?? .untyped
        let input = b.ports.inputs.first { type.feeds($0.type) }?.name ?? b.ports.inputs.first?.name ?? "in"
        try apply("Send it to \(b.label)") { g, _ in
            let i = g.wires.firstIndex { $0.id == wire }!
            g.wires[i].to = PortRef(target, input)
            g.wires[i].isSendBack = Self.reaches(target, w.from.block, in: g)
        }
    }

    // MARK: Blocks

    /// Who plays a block (§ 11.3 Designer "Plays it"): code, a small trained model, a language model or a person, and
    /// the model from the registry. The shape follows (§ 5.1).
    func setPlayer(_ block: BlockID, by: String, model: String?) throws {
        guard let b = graph.block(block), let role = b.typeRef?.name, b.typeRef?.part == .role else { throw GraphEditError.unknownBlock(block) }
        let builder = (graph.settings["kind"]?.string ?? "builder") == "builder"
        try apply("Plays it: \(model ?? by)") { g, _ in
            if let ri = g.roles.firstIndex(where: { $0.id == role }) {
                g.roles[ri].by = by
                g.roles[ri].model = by == "code" ? nil : (model ?? g.roles[ri].model)
            } else {
                g.roles.append(GraphRole(id: role, by: by, model: by == "code" ? nil : model))
            }
            let i = g.blocks.firstIndex { $0.id == block }!
            g.blocks[i].kind = BlockKind.of(by: by, builder: builder)
            let r = g.role(role)
            let sub = [r?.agent, r?.model].compactMap { $0 }.joined(separator: " · ")
            g.blocks[i].sub = sub.isEmpty ? nil : sub
        }
    }

    /// A key on the block's entry in the file (`retries`, `timeout`, `who` …); nil removes it.
    func setBlockProperty(_ block: BlockID, _ key: String, _ value: JSONValue?, name: String? = nil) throws {
        guard graph.block(block) != nil else { throw GraphEditError.unknownBlock(block) }
        try apply(name ?? "Change \(key)") { g, _ in
            let i = g.blocks.firstIndex { $0.id == block }!
            g.blocks[i].properties[key] = value
        }
    }

    /// The retry badge (gap analysis row 15, "↻ n"): 0 removes it.
    func setRetries(_ block: BlockID, _ n: Int) throws {
        try setBlockProperty(block, "retries", n > 0 ? .number(Double(n)) : nil, name: n > 0 ? "Retry \(n) times" : "No retries")
    }

    /// The timeout badge ("⏱ 30s"); nil or blank removes it. Refused when it cannot be read (e.g. "30s", "5m", "2h").
    func setTimeout(_ block: BlockID, _ s: String?) throws {
        let t = s?.trimmingCharacters(in: .whitespaces) ?? ""
        if !t.isEmpty && RecipeV2.seconds(t) == nil { throw GraphEditError.noMatchingPorts("A timeout reads like 30s, 5m or 2h.") }
        try setBlockProperty(block, "timeout", t.isEmpty ? nil : .string(t), name: t.isEmpty ? "No timeout" : "Time out after \(t)")
    }

    /// The system a newly filled write block names until the person picks one (Trials' records stand-in).
    public static let defaultWriteSystem = "records"

    /// Fills an empty slot (a ghost) with a block of this kind that keeps the slot's ports, wires, frames and place,
    /// and the role that plays it (so the file stays valid: § 13.2). A model block takes `model` (from the registry).
    @discardableResult
    func fillSlot(_ slot: BlockID, as kind: BlockKind, model: String? = nil) throws -> BlockID {
        guard let ghost = graph.ghosts.first(where: { $0.id == slot }) ?? layout.ghosts.first(where: { $0.id == slot }) else {
            throw GraphEditError.unknownBlock(slot)
        }
        let builder = (graph.settings["kind"]?.string ?? "builder") == "builder"
        let by: String = {
            switch kind {
            case .code, .write, .data: return "code"
            case .small: return "small-model"
            case .person, .gate: return "person"
            default: return "model"
            }
        }()
        let label = ghost.label.replacingOccurrences(of: "drop a ", with: "")
        return try apply("Fill \(label) with a \(kind.spoken)") { g, l in
            var id = ghost.id
            if g.block(id) != nil { id = Self.freshId(id, in: g) }
            var t = ghost.typeRef ?? TypeRef(.role, id)
            t.name = id
            g.ghosts.removeAll { $0.id == slot }
            l.ghosts.removeAll { $0.id == slot }
            if kind == .write {
                // LAB-2683: a write slot filled as a write is the black write block (`writes:` in the file), with a
                // stand-in system and an idempotency key to edit in the inspector; it has no role.
                t.part = .write
                var props = ghost.properties
                if props["system"] == nil { props["system"] = .string(Self.defaultWriteSystem) }
                if props["key"] == nil { props["key"] = .string("{case.id}:\(id)") }
                g.blocks.append(Block(id: id, kind: .write, typeRef: t, label: label, sub: props["system"]?.string, properties: props))
            } else {
                t.part = .role
                g.blocks.append(Block(id: id, kind: BlockKind.of(by: by, builder: builder), typeRef: t, label: label,
                                      sub: by == "code" ? nil : model, properties: ghost.properties))
            }
            if kind != .write, g.role(id) == nil {
                g.roles.append(GraphRole(id: id, by: by, model: [.small, .lm, .agent].contains(kind) ? model : nil,
                                         properties: label == "write" ? ["writes": .array([.string("outbox")])] : [:]))
            }
            if id != slot {
                l.positions[id] = l.positions[slot]; l.positions[slot] = nil
                for i in g.wires.indices {
                    if g.wires[i].from.block == slot { g.wires[i].from.block = id }
                    if g.wires[i].to.block == slot { g.wires[i].to.block = id }
                }
                for i in g.frames.indices { g.frames[i].members = g.frames[i].members.map { $0 == slot ? id : $0 } }
            }
            return id
        }
    }

    // MARK: The review queue (gate) slots: Who, Shows, Answers, SLA (LAB-2612)

    /// Who answers: a role card or person id (`who`), kept beside the file's `asks` sentence.
    func setGateWho(_ gate: BlockID, _ who: String?) throws {
        let w = who?.trimmingCharacters(in: .whitespaces) ?? ""
        try setBlockProperty(gate, "who", w.isEmpty ? nil : .string(w), name: w.isEmpty ? "Ask no one" : "Ask \(w)")
    }

    /// What the person sees (`shows`).
    func setGateShows(_ gate: BlockID, _ shows: [String]) throws {
        guard let b = graph.block(gate), b.kind == .gate else { throw GraphEditError.unknownBlock(gate) }
        try apply("Show \(shows.joined(separator: ", "))") { g, _ in
            let i = g.blocks.firstIndex { $0.id == gate }!
            g.blocks[i].typeRef?.inputs = shows
        }
    }

    /// The answers the person can give. A removed answer takes its wire with it; a new one is wired to `end` until it
    /// is sent somewhere (so every answer has a wire, C9).
    func setGateAnswers(_ gate: BlockID, _ answers: [String]) throws {
        guard let b = graph.block(gate), b.kind == .gate else { throw GraphEditError.unknownBlock(gate) }
        let clean = answers.map { $0.trimmingCharacters(in: .whitespaces).lowercased().replacingOccurrences(of: " ", with: "_") }.filter { !$0.isEmpty }
        guard !clean.isEmpty, Set(clean).count == clean.count else { throw GraphEditError.noMatchingPorts("A queue needs one or more different answers.") }
        try apply("Answers: \(clean.joined(separator: ", "))") { g, _ in
            let i = g.blocks.firstIndex { $0.id == gate }!
            let old = g.blocks[i].typeRef?.outputs ?? []
            g.blocks[i].typeRef?.outputs = clean
            g.wires.removeAll { w in w.from.block == gate && (w.source == .gateAnswer || w.source == .gateNext) && !clean.contains(w.from.port) }
            for a in clean where !old.contains(a) && !g.wires.contains(where: { $0.from.block == gate && $0.from.port == a }) {
                if g.block("end") == nil { g.blocks.append(Block(id: "end", kind: .finish, typeRef: TypeRef(.end, "end"), label: "End")) }
                g.wires.append(GraphWire(id: "\(gate).on_\(a)", from: PortRef(gate, a), to: PortRef("end", "in"), when: .gateAnswer(a), source: .gateAnswer))
            }
        }
    }

    /// Where an answer sends the case (`on_<answer>`).
    func setAnswerTarget(_ gate: BlockID, answer: String, to target: BlockID) throws {
        guard let b = graph.block(gate), b.kind == .gate else { throw GraphEditError.unknownBlock(gate) }
        guard target == "end" || target == "finish" || graph.block(target) != nil else { throw GraphEditError.unknownBlock(target) }
        try apply("\(answer.capitalized) goes to \(target)") { g, _ in
            if g.block(target) == nil {
                g.blocks.append(target == "end" ? Block(id: "end", kind: .finish, typeRef: TypeRef(.end, "end"), label: "End")
                                : Block(id: "finish", kind: .finish, typeRef: TypeRef(.finish, "finish"), label: "Finish line"))
            }
            let to = g.block(target)?.ports.inputs.first?.name ?? "in"
            if let i = g.wires.firstIndex(where: { $0.from.block == gate && ($0.source == .gateAnswer || $0.source == .gateNext) && $0.from.port == answer }) {
                g.wires[i].to = PortRef(target, to)
                g.wires[i].isSendBack = target == gate ? false : Self.reaches(target, gate, in: g)
            } else {
                var wid = "\(gate).on_\(answer)", n = 2
                while g.wire(wid) != nil { wid = "\(gate).on_\(answer)#\(n)"; n += 1 }
                g.wires.append(GraphWire(id: wid, from: PortRef(gate, answer), to: PortRef(target, to), when: .gateAnswer(answer), source: .gateAnswer))
            }
        }
    }

    /// The SLA (`timeout.after`) and where an unanswered case goes (`timeout.then`): `remind` (no wire) or a block,
    /// drawn as the timeout wire.
    func setSLA(_ gate: BlockID, after: String?, then target: String) throws {
        guard let b = graph.block(gate), b.kind == .gate else { throw GraphEditError.unknownBlock(gate) }
        let a = after?.trimmingCharacters(in: .whitespaces) ?? ""
        if !a.isEmpty && RecipeV2.seconds(a) == nil { throw GraphEditError.noMatchingPorts("An SLA reads like 4h, 24h or 3d.") }
        guard target == "remind" || target == "end" || target == "finish" || graph.block(target) != nil else { throw GraphEditError.unknownBlock(target) }
        try apply(a.isEmpty ? "No SLA" : "SLA \(a), then \(target)") { g, _ in
            let i = g.blocks.firstIndex { $0.id == gate }!
            g.wires.removeAll { $0.from.block == gate && $0.source == .gateTimeout }
            if a.isEmpty { g.blocks[i].properties["timeout"] = nil; return }
            var t = g.blocks[i].properties["timeout"]?.object ?? [:]
            t["after"] = .string(a); t["then"] = .string(target)
            g.blocks[i].properties["timeout"] = .object(t)
            guard target != "remind" else { return }
            if g.block(target) == nil && target == "end" { g.blocks.append(Block(id: "end", kind: .finish, typeRef: TypeRef(.end, "end"), label: "End")) }
            let to = g.block(target)?.ports.inputs.first?.name ?? "in"
            g.wires.append(GraphWire(id: "\(gate).timeout", from: PortRef(gate, "timeout"), to: PortRef(target, to), says: "no answer within \(a)",
                                     isSendBack: Self.reaches(target, gate, in: g) && target != gate, source: .gateTimeout))
        }
    }

    // MARK: Frames: budget, async lane (LAB-2611)

    /// One budget value on a frame (`minutes`, `per_case_usd`, `dollars`, `rounds`); nil removes it. The recipe's own
    /// budget frame is added (round every stage) the first time a value is set.
    func setBudget(_ frame: FrameID, _ key: String, _ value: Double?) throws {
        guard graph.frame(frame) != nil || frame == "budget" else { throw GraphEditError.noMatchingPorts("No frame \(frame).") }
        try apply("Budget \(key)") { g, l in
            if g.frame(frame) == nil {
                g.frames.append(GraphFrame(id: "budget", kind: .budget, members: g.blocks.filter { $0.typeRef?.part == .role }.map(\.id), budget: Budget()))
                l.frames = FrameMembership.fitted(g, l)
            }
            let i = g.frames.firstIndex { $0.id == frame }!
            var b = g.frames[i].budget ?? Budget()
            b.values[key] = value.map { .number($0) }
            g.frames[i].budget = b
        }
    }

    /// Put blocks in an async lane (a group with `async` settings: chunk size, overlap, unit). One undo step.
    @discardableResult
    func makeAsyncLane(_ members: [BlockID], chunk: Int = 8, overlap: Int = 1, unit: String = "pages") throws -> FrameID {
        let stages = members.filter { graph.block($0)?.typeRef?.part == .role }
        guard !stages.isEmpty else { throw GraphEditError.noMatchingPorts("Select one or more steps to run in an async lane.") }
        var gid = "async", n = 2
        while graph.frame("group:\(gid)") != nil { gid = "async_\(n)"; n += 1 }
        let fid = "group:\(gid)"
        return try apply("Run in an async lane") { g, l in
            g.frames.append(GraphFrame(id: fid, kind: .lane, members: stages,
                                       properties: ["async": .object(["chunk": .number(Double(chunk)), "overlap": .number(Double(overlap)), "unit": .string(unit)])]))
            l.frames = FrameMembership.fitted(g, l)
            return fid
        }
    }

    /// The async lane's chunk dial ("8 pages, 1 overlap").
    func setChunk(_ frame: FrameID, chunk: Int, overlap: Int, unit: String? = nil) throws {
        guard let f = graph.frame(frame), f.properties["async"] != nil else { throw GraphEditError.noMatchingPorts("\(frame) is not an async lane.") }
        guard chunk >= 1, overlap >= 0, overlap < chunk else { throw GraphEditError.noMatchingPorts("A chunk is 1 or more, and the overlap is smaller than the chunk.") }
        try apply("Chunk \(chunk), overlap \(overlap)") { g, _ in
            let i = g.frames.firstIndex { $0.id == frame }!
            var a = g.frames[i].properties["async"]?.object ?? [:]
            a["chunk"] = .number(Double(chunk)); a["overlap"] = .number(Double(overlap))
            if let unit { a["unit"] = .string(unit) }
            g.frames[i].properties["async"] = .object(a)
        }
    }

    // MARK: The recipe's settings (§ 11.3 empty recipe inspector)

    /// A top-level key of the recipe (`name`, `summary`, `kind`, `use_case`, `data_class`, `lead`); nil or blank removes it.
    func setSetting(_ key: String, _ value: JSONValue?) throws {
        let v: JSONValue? = (value?.string?.trimmingCharacters(in: .whitespaces).isEmpty ?? false) ? nil : value
        try apply("Change \(key.replacingOccurrences(of: "_", with: " "))") { g, _ in
            g.settings[key] = v
            if key == "kind", let k = v?.string {
                // Who plays each block keeps its shape in the other kind of crew (§ 5.1: an agent in a builder crew).
                for i in g.blocks.indices where g.blocks[i].typeRef?.part == .role {
                    let by = g.role(g.blocks[i].typeRef?.name ?? "")?.by
                    g.blocks[i].kind = BlockKind.of(by: by, builder: k == "builder")
                }
            }
        }
    }

    /// The finish line's `check`, `result` or `timeout`; adds the finish line when the recipe has none.
    func setFinish(_ key: String, _ value: String?) throws {
        let v = value?.trimmingCharacters(in: .whitespaces) ?? ""
        try apply("Finish line \(key)") { g, _ in
            if g.block("finish") == nil {
                g.blocks.append(Block(id: "finish", kind: .finish, typeRef: TypeRef(.finish, "finish"), label: "Finish line"))
            }
            let i = g.blocks.firstIndex { $0.id == "finish" }!
            g.blocks[i].properties[key] = v.isEmpty ? nil : .string(v)
            if key == "check" { g.blocks[i].sub = v.isEmpty ? nil : v }
        }
    }
}

public extension GraphEditor {
    /// "Start from a type" on an open recipe (§ 10): the type's blocks replace the graph in one undo step, laid out
    /// with `options`; the recipe keeps its id, name and file.
    func startFrom(_ next: Graph, name: String, options: TidyLayout.Options) {
        _ = try? apply(name) { g, l in
            g = next
            l = TidyLayout(options).layout(next)
        }
    }
}

// MARK: - The wire inspector's reading of a wire (LAB-2609)

public enum WireReading {
    /// One declared value the wire does not take, and where it goes instead (no targets: no path, C9 refuses).
    public struct Route: Equatable, Sendable {
        public let value: String
        public let targets: [BlockID]
    }

    /// Could `c` hold when `output` is `value`? (C9's coverage test, public for the inspector.)
    public static func admits(_ c: Condition?, output: String, value: String) -> Bool { c?.mayHold(output: output, value: value) ?? true }

    /// The outputs a condition reads.
    public static func reads(_ c: Condition?) -> [String] { c?.outputsRead ?? [] }

    /// The output the wire's condition reads (or, with none, the block's first declared output with values), the
    /// values it does not take, and where each of those goes along the block's other wires (§ 6.2 "Otherwise").
    public static func otherwise(_ wire: WireID, in g: Graph) -> (output: String, values: [String], routes: [Route])? {
        guard let w = g.wire(wire), let b = g.block(w.from.block) else { return nil }
        if b.kind == .gate {
            let answers = b.ports.outputs.map(\.name)
            let others = g.wires.filter { $0.from.block == b.id && $0.id != wire && $0.source != .gateTimeout }
            let rest = answers.filter { a in a != w.from.port && w.when != .gateAnswer(a) }
            return ("answer", answers, rest.map { a in Route(value: a, targets: others.filter { $0.from.port == a || $0.when == .gateAnswer(a) }.map(\.to.block)) })
        }
        guard let o = reads(w.when).first ?? b.ports.outputs.first(where: { $0.values != nil && $0.type != .result })?.name ?? b.ports.outputs.first(where: { $0.values != nil })?.name,
              let values = b.ports.output(o)?.values ?? (o == "verdict" ? Condition.Verdict.allCases.map(\.rawValue) : nil) else { return nil }
        let others = g.wires.filter { $0.from.block == b.id && $0.id != wire && $0.source == .transition }
        let rest = values.filter { !admits(w.when, output: o, value: $0) }
        let routes = (w.when == nil ? [] : rest).map { v in Route(value: v, targets: others.filter { admits($0.when, output: o, value: v) }.map(\.to.block)) }
        return (o, values, routes)
    }

    /// The wire as the recipe file writes it (the inspector's live text): a transition's `{id, from, to, when, says}`,
    /// a gate answer's `on_<answer>`, the SLA's `timeout.then`, the finish line's `on_fail`.
    public static func fileText(_ w: GraphWire) -> String {
        let root: DocNode
        switch w.source {
        case .transition:
            var es = [DocEntry("from", .string(w.from.block)), DocEntry("to", .string(w.to.block))]
            if let c = w.when { es.append(DocEntry("when", c.fileForm)) }
            if let s = w.says { es.append(DocEntry("says", .string(s))) }
            root = .map(es)
        case .gateAnswer: root = .map([DocEntry("on_" + w.from.port, .string(w.to.block))])
        case .gateNext: root = .map([DocEntry("next", .string(w.to.block))])
        case .gateTimeout: root = .map([DocEntry("timeout", .map([DocEntry("then", .string(w.to.block))], flow: true))])
        case .finishOnFail: root = .map([DocEntry("on_fail", .string(w.to.block))])
        case .reads: root = .map([DocEntry("read_by", .list([.string(w.to.block)]))])   // LAB-2740: a store's reader
        }
        return DocFile(root: root, syntax: .json(indent: 2)).text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - D61: the two-row fold and collapsible frames

public extension TidyLayout.Options {
    /// D61: a recipe stays in two rows (folding at half its layers, so up to about 10 blocks read as two rows); a longer
    /// one scrolls sideways and collapses its groups into frames instead of adding rows. User positions still win.
    static func d61(for g: Graph) -> TidyLayout.Options {
        TidyLayout.Options(foldAt: max(3, Int((Double(D61.layers(g)) / 2).rounded(.up))))
    }
}

public enum D61 {
    /// Blocks past which a recipe's groups start collapsed (D61: "about 10").
    public static let collapseAbove = 10

    /// Longest-path layers over forward wires (send-backs and cycles left out), as Tidy counts them.
    public static func layers(_ g: Graph) -> Int {
        let ids = (g.blocks + g.ghosts).map(\.id)
        guard !ids.isEmpty else { return 0 }
        let edges = TidyLayout.acyclicEdges(g, nodes: ids)
        var layer = Dictionary(ids.map { ($0, 0) }, uniquingKeysWith: { a, _ in a })
        for id in GraphOrder.topological(g) {
            for (a, b) in edges where a == id { layer[b] = max(layer[b] ?? 0, (layer[a] ?? 0) + 1) }
        }
        return (layer.values.max() ?? 0) + 1
    }

    /// The frames a recipe opens with collapsed when nobody has chosen: its groups (pattern groups and async lanes),
    /// once the recipe has more than `collapseAbove` blocks.
    public static func defaultCollapsed(_ g: Graph) -> Set<FrameID> {
        guard g.blocks.count + g.ghosts.count > collapseAbove else { return [] }
        return Set(g.frames.filter { $0.id.hasPrefix("group:") && $0.members.count >= 2 }.map(\.id))
    }

    /// Can this frame be collapsed? Groups, lanes and zones; never the whole recipe's budget or pattern.
    public static func collapsible(_ f: GraphFrame) -> Bool { f.id != "budget" && f.id != "pattern" && !f.members.isEmpty }
}

/// The graph as drawn with some frames collapsed (D61): each collapsed frame becomes one block that stands for its
/// members; wires to and from members are drawn to it, wires inside it are hidden. The graph itself never changes.
public enum FrameCollapse {
    public static let prefix = "collapsed:"
    public static func proxyId(_ f: FrameID) -> BlockID { prefix + f }
    public static func frame(ofProxy id: BlockID) -> FrameID? { id.hasPrefix(prefix) ? String(id.dropFirst(prefix.count)) : nil }

    public static func display(_ g: Graph, _ l: GraphLayout, collapsed: Set<FrameID>) -> (Graph, GraphLayout) {
        let frames = g.frames.filter { collapsed.contains($0.id) && D61.collapsible($0) }
        guard !frames.isEmpty else { return (g, l) }
        var out = g, ol = l
        let rects = FrameMembership.current(g, l)
        var owner: [BlockID: BlockID] = [:]
        for f in frames {
            let proxy = proxyId(f.id)
            for m in f.members where owner[m] == nil { owner[m] = proxy }
            let kinds = f.members.compactMap { id in g.block(id)?.kind ?? g.ghosts.first { $0.id == id }?.kind }
            let kind = kinds.first ?? .code
            let label = f.id.hasPrefix("group:") ? String(f.id.dropFirst(6)).replacingOccurrences(of: "_", with: " ") : f.id
            out.blocks.append(Block(id: proxy, kind: kind, typeRef: nil, label: "▸ " + label, sub: "\(f.members.count) blocks · collapsed"))
            let r = rects[f.id]
            ol.positions[proxy] = GraphPoint(x: CanvasMetrics.snap((r?.x ?? 0) + 16), y: CanvasMetrics.snap((r?.y ?? 0) + 28))
        }
        let hidden = Set(owner.keys)
        out.blocks.removeAll { hidden.contains($0.id) }
        out.ghosts.removeAll { hidden.contains($0.id) }
        out.wires = g.wires.compactMap { w in
            var w2 = w
            if let p = owner[w.from.block] { w2.from = PortRef(p, w.from.port) }
            if let p = owner[w.to.block] { w2.to = PortRef(p, w.to.port) }
            return w2.from.block == w2.to.block ? nil : w2
        }
        let gone = Set(frames.map(\.id))
        out.frames = g.frames.filter { !gone.contains($0.id) }.map { f in
            var f2 = f
            var seen = Set<BlockID>()
            f2.members = f.members.map { owner[$0] ?? $0 }.filter { seen.insert($0).inserted }
            return f2
        }
        for id in gone { ol.frames[id] = nil }
        for id in hidden { ol.positions[id] = nil }
        // Frames that held members refit round the proxies.
        for f in out.frames where f.members.contains(where: { $0.hasPrefix(prefix) }) { ol.frames[f.id] = nil }
        let fitted = FrameMembership.fitted(out, ol)
        for f in out.frames where ol.frames[f.id] == nil { ol.frames[f.id] = fitted[f.id] }
        return (out, ol)
    }
}

// MARK: - A block's evidence, read from the project (§ 11.3 Designer inspector)

/// What the inspector shows for a block beyond its ports: who plays it, how it is served, which data it may see,
/// whether it runs from recordings on the emulator, and the evidence for the choice. Every line comes from a project
/// file (the agent file, the model registry, `train/datasets.yaml`, the recordings); nothing is invented.
public struct BlockEvidence: Equatable, Sendable {
    public var playsIt: String
    public var serving: String?
    public var dataClasses: [String]
    /// "mock · 81 of 81 recorded" when the emulator answers from recordings.
    public var onEmulator: String?
    /// "f1 0.857 · fine-tuned cross-encoder" lines, newest last.
    public var evidence: [String]
    public var exam: String?
    public var agent: String?
    /// LAB-3005: the model block's studio task type (the role's `task_type`, else its agent file's), as written.
    public var taskType: String?

    public static func of(_ b: Block, in g: Graph, project: String?, registry: CheckModelRegistry = CheckModelRegistry()) -> BlockEvidence {
        let role = b.typeRef.flatMap { g.role($0.name) }
        let agentId = role?.agent ?? b.typeRef?.agent
        let agent = project.flatMap { p in agentId.flatMap { SystemProjectChecks.read(p, "agents/\($0).yaml") } }
        let model = role?.model ?? agent?["model"]?.string
        let entry = model.flatMap(registry.entry)
        var plays: String
        switch b.kind {
        case .code: plays = "code" + (agentId.map { " · \($0)" } ?? "")
        case .small, .lm, .agent: plays = (model ?? "no model yet") + (entry.map { e in e.versions.last.map { " · v\($0)" } ?? " · registry" } ?? "")
        case .person, .gate: plays = b.properties["who"]?.string ?? b.properties["asks"]?.string ?? b.sub ?? "nobody yet"
        default: plays = b.kind.spoken
        }
        if [.small, .lm, .agent].contains(b.kind), let a = agentId { plays += " · \(a)" }
        let serving = agent?["serving"]?.string ?? entry?.serving
        let classes = agent?["permissions"]?["data_classes"]?.array.compactMap(\.string) ?? entry?.dataClasses ?? []
        var emulator: String?
        if let mock = agent?["emulator"]?["mock"]?.string, let p = project {
            let path = (p as NSString).appendingPathComponent("data/" + mock)
            let n = (try? String(contentsOfFile: path, encoding: .utf8))?.split(separator: "\n").filter { !$0.isEmpty }.count
            emulator = "mock · " + (n.map { "\($0) recorded" } ?? "no recordings yet")
        } else if agent?["emulator"]?["no_recordings"] != nil {
            emulator = "real code · no recordings needed"
        }
        var lines: [String] = []
        if let p = project, let hist = SystemProjectChecks.read(p, "train/datasets.yaml")?["history"]?.array {
            for h in hist where [agentId, role?.id, model].compactMap({ $0 }).contains(h["model"]?.string ?? "") {
                var parts: [String] = []
                if let f = h["f1"]?.double { parts.append("F1 \(f.formatted(.number.precision(.fractionLength(0...3))))") }
                if let fa = h["false_alarms"]?.double { parts.append("false alarms \(fa.formatted(.number.precision(.fractionLength(0...3))))") }
                if let r = h["round"]?.string { parts.append(r) }
                if !parts.isEmpty { lines.append(parts.joined(separator: " · ")) }
            }
        }
        return BlockEvidence(playsIt: plays, serving: serving, dataClasses: classes, onEmulator: emulator, evidence: lines,
                             exam: role?.properties["exam"]?.string ?? agent?["exam"]?.string, agent: agentId,
                             taskType: [.small, .lm, .agent].contains(b.kind) ? (role?.taskTypeValue ?? agent?[StudioTaskType.key]?.string) : nil)
    }
}

// MARK: - The Library (§ 11.3 Library; LAB-2607)

/// One card in the Library: a recipe, its graph drawn small, and the facts on the card.
public struct LibraryCard: Identifiable, Equatable, Sendable {
    public enum Status: String, Sendable { case live, draft, unproven }
    public let id: String
    public let name: String
    public let crew: RecipeType.Crew
    public let status: Status
    public let graph: Graph
    public let layout: GraphLayout
    public let costMix: CostMix
    /// "4 of 9 blocks are models · 1 language model" and the like.
    public let line: String
    /// The use cases and intents that route to this recipe (Intake's contract).
    public let usedBy: [String]
    /// Where the file is (nil for a builder crew from the recipes folder or a type).
    public let file: String?
    public let pattern: String?
}

/// A part recipes share (design: "the guard and citation verifier are used by 2 recipes; a change shows both"): a saved
/// part from `parts/<id>.yaml` (F9, D62) or an engine part (an agent) several system crews name.
public struct SharedPart: Identifiable, Equatable, Sendable {
    public let id: String
    public let label: String
    public let recipes: [String]
    /// A saved part (`parts/<id>.yaml`, used as `part: <id>@vN`), not an engine part.
    public let isPart: Bool
    public init(id: String, label: String, recipes: [String], isPart: Bool = false) {
        self.id = id; self.label = label; self.recipes = recipes; self.isPart = isPart
    }
}

/// Where shared parts come from: the project's parts library (`ProjectPartsSharing`), engine parts named by more than
/// one recipe (`EnginePartSharing`), or both (`CombinedSharing`, the Library's default).
public protocol SharedPartsSource: Sendable {
    func parts(_ cards: [LibraryCard]) -> [SharedPart]
}

public struct EnginePartSharing: SharedPartsSource {
    public init() {}
    public func parts(_ cards: [LibraryCard]) -> [SharedPart] {
        var users: [String: [String]] = [:]
        // System crews' engine parts only: a builder crew's agent (claude, codex) is a runner, not a part.
        for c in cards where c.crew == .system {
            for a in Set(c.graph.roles.compactMap(\.agent)) where !a.isEmpty { users[a, default: []].append(c.id) }
        }
        return users.filter { $0.value.count > 1 }.keys.sorted().map { SharedPart(id: $0, label: $0, recipes: users[$0]!.sorted()) }
    }
}

/// The project's saved parts (lane C's `PartsLibrary`): every part in `parts/`, with the recipes that link it and the
/// versions they pin ("lanes@v2"), so a change to the part shows every recipe it reaches.
public struct ProjectPartsSharing: SharedPartsSource {
    public let project: URL
    public init(project: URL) { self.project = project }
    public func parts(_ cards: [LibraryCard]) -> [SharedPart] {
        PartsLibrary(project: project).list().map { p in
            let users = cards.filter { c in c.graph.partUses.contains { $0.ref.id == p.id } }
            let pins = Set(users.flatMap { c in c.graph.partUses.filter { $0.ref.id == p.id }.map(\.ref.version) }).sorted()
            let label = "\(p.id)@v" + (pins.isEmpty ? "\(p.latest)" : pins.map(String.init).joined(separator: ", v"))
            return SharedPart(id: "part:" + p.id, label: label, recipes: users.map(\.id).sorted(), isPart: true)
        }
    }
}

public struct CombinedSharing: SharedPartsSource {
    public let sources: [any SharedPartsSource]
    public init(_ sources: [any SharedPartsSource]) { self.sources = sources }
    public func parts(_ cards: [LibraryCard]) -> [SharedPart] { sources.flatMap { $0.parts(cards) } }
}

public enum FactoryLibrary {
    /// The project's recipes (`recipes/*.yaml`), each read through the codec with its layout sidecar (Tidy, D61, places
    /// what has no position), checked against the project's context.
    public static func systemCards(project: String, context: CheckContext? = nil) -> [LibraryCard] {
        let dir = URL(fileURLWithPath: project).appendingPathComponent("recipes")
        let files = ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [])
            .filter { $0.hasSuffix(".yaml") || $0.hasSuffix(".yml") }.sorted()
        let ctx = context ?? CheckContext.load(project: project)
        return files.compactMap { f -> LibraryCard? in
            let url = dir.appendingPathComponent(f)
            guard let data = try? Data(contentsOf: url), var g = try? RecipeCodec().graph(from: data) else { return nil }
            let side = (try? CanvasSidecars.readLayout(definition: url)) ?? (layout: GraphLayout(), canvasFrames: [])
            g.ghosts = side.layout.ghosts
            g = CanvasSidecars.merging(side.canvasFrames, into: g)
            return card(g, layout: side.layout, file: "recipes/\(f)", context: ctx, intake: ctx.intake)
        }
    }

    /// A card for a recipe graph (a builder crew from the recipes folder, or any graph).
    public static func card(_ g: Graph, layout: GraphLayout = GraphLayout(), file: String? = nil, context: CheckContext = CheckContext(),
                            intake: IntakeModel? = nil) -> LibraryCard {
        let id = g.settings["recipe"]?.string ?? g.settings["id"]?.string ?? "recipe"
        let crew: RecipeType.Crew = (g.settings["kind"]?.string ?? "builder") == "system" ? .system : .builder
        let placed = layout.unplaced(in: g).isEmpty ? layout : TidyLayout(.d61(for: g)).layout(g, existing: layout, scope: .unplaced)
        let errors = CanvasChecks.run(g, context).filter { $0.severity == .error }
        let status: LibraryCard.Status
        if let s = g.settings["status"]?.string, let st = LibraryCard.Status(rawValue: s) { status = st }
        else if !errors.isEmpty || !g.ghosts.isEmpty { status = .draft }
        else if crew == .system { status = g.settings["rehearse"]?.string == "emulator" ? .live : .draft }
        else { status = .unproven }
        let mix = CostMix.of(g)
        let stages = g.blocks.filter { $0.typeRef?.part == .role }
        let models = stages.filter { [.small, .lm, .agent].contains($0.kind) }.count
        var line = models == 0 ? "no model at all · \(mix.code) code step\(mix.code == 1 ? "" : "s")"
            : "\(models) of \(stages.count) steps are models · \(mix.lm) language model\(mix.lm == 1 ? "" : "s")"
        let pattern = g.frame("pattern")?.pattern
        if let p = pattern { line += " · \(p.replacingOccurrences(of: "-", with: " "))" }
        if let r = g.frame("budget")?.budget?.rounds, r > 1 { line += " · round limit \(r)" }
        var used: [String] = []
        if let intake {
            for uc in intake.useCases where uc.recipe == id {
                let intents = uc.intents + intake.intents.filter { $0.useCase == uc.id && !uc.intents.contains($0.id) }.map(\.id)
                used.append("\(uc.id) · \(intents.count) intent\(intents.count == 1 ? "" : "s")")
            }
        }
        if used.isEmpty, let uc = g.settings["use_case"]?.string { used.append(uc) }
        return LibraryCard(id: id, name: g.settings["name"]?.string ?? id, crew: crew, status: status, graph: g, layout: placed, costMix: mix,
                           line: line, usedBy: used, file: file, pattern: pattern)
    }

    /// "maker → checker ×2, escalation ladder ×1" (the strip's pattern counts).
    public static func patternCounts(_ cards: [LibraryCard]) -> [(String, Int)] {
        var n: [String: Int] = [:]
        for c in cards { if let p = c.pattern { n[p, default: 0] += 1 } }
        return n.keys.sorted { n[$0]! != n[$1]! ? n[$0]! > n[$1]! : $0 < $1 }.map { ($0.replacingOccurrences(of: "-", with: " "), n[$0]!) }
    }

    /// A recipe id that no file in `project/recipes` uses yet: `stem`, `stem-2` …
    public static func freshId(_ stem: String, project: String) -> String {
        let dir = (project as NSString).appendingPathComponent("recipes")
        func taken(_ id: String) -> Bool { FileManager.default.fileExists(atPath: (dir as NSString).appendingPathComponent(id + ".yaml")) }
        if !taken(stem) { return stem }
        var i = 2
        while taken("\(stem)-\(i)") { i += 1 }
        return "\(stem)-\(i)"
    }
}

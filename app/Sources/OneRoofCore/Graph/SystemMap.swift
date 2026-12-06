import Foundation

// LAB-2629 · V2 F7 · The emulator's system map (design reference V2 § 11.8, D42, decision D63): the whole system as ONE
// graph: intake (requests → input gate → recogniser → allowed? → decision) → each recipe as a collapsible frame →
// gates, people and writes. Its structure is read-only (every recipe is edited in its own workbench); its settings are
// edited here and written to the file that owns them:
//   • a model block's slot (mock / real / command) → the emulator's slot store (`PUT /emulator/slots/<agent>`, kept in
//     the emulator's `state.json`);
//   • a block's data-class zone → the owner's layout sidecar `canvas_frames` (a recipe block: `recipes/<name>.layout.json`,
//     so the recipe's own canvas shows the same zone; an intake block: `intake/contract.layout.json`).
// Block ids: intake steps are `intake.<step>`, exactly the `block_id` F4a's trace stamps on intake steps
// (`EmulatorEngine.traceStep`), so Rehearse and Replay light intake on the map too; a recipe's block is
// `<recipe>/<block>` (two recipes may both have a `checker`); a collapsed recipe is `recipe:<id>`.
// The data boundary (`ZoneBoundary`) finds every wire that leaves a restricted (or confidential) zone for a less
// strict place.

public struct SystemMap {
    public struct Recipe: Equatable {
        public var id: String
        public var name: String
        /// The definition file (`recipes/<name>.yaml`), nil for one built in memory.
        public var url: URL?
        public var graph: Graph
        public var useCase: String?
        /// The recipe's declared `data_class` (C2), drawn as a zone round the whole recipe.
        public var dataClass: DataClass?
        public init(id: String, name: String, url: URL?, graph: Graph, useCase: String?, dataClass: DataClass?) {
            self.id = id; self.name = name; self.url = url; self.graph = graph; self.useCase = useCase; self.dataClass = dataClass
        }
    }

    public let projectRoot: String
    public let projectName: String
    public let readOnly: Bool
    public var recipes: [Recipe]
    /// Zones drawn round intake blocks (`intake/contract.layout.json`).
    public var intakeZones: [GraphFrame]
    /// Intake facts for the block subtitles.
    public var gateChecks: Int
    public var channels: [String]
    /// Use cases with no recipe (restricted: a person handles them).
    public var personUseCases: [String]

    public static let intakeSteps: [(id: String, label: String, kind: BlockKind, sub: String, inputs: [String], outputs: [String])] = [
        ("intake.schema", "requests", .data, "schema check", [], ["request"]),
        ("intake.input_gate", "input gate", .code, "checks · real", ["request"], ["request", "safety"]),
        ("intake.intent_scoring", "recogniser", .code, "intent scoring · rules", ["request"], ["scores"]),
        ("intake.refinement", "refinement", .small, "near misses only · when switched on", ["scores"], ["scores"]),
        ("intake.allowed", "allowed?", .code, "restrictions · controls", ["scores", "safety"], ["present"]),
        ("intake.decision", "decision", .code, "route · person · refuse", ["present"], ["decision"]),
    ]
    public static let refused: BlockID = "intake.refused"
    public static let person: BlockID = "intake.person"
    /// The intake definition whose sidecar holds intake zones.
    public static let intakeDefinition = "intake/contract.json"

    public init(projectRoot: String, projectName: String, readOnly: Bool, recipes: [Recipe], intakeZones: [GraphFrame] = [],
                gateChecks: Int = 0, channels: [String] = [], personUseCases: [String] = []) {
        self.projectRoot = projectRoot; self.projectName = projectName; self.readOnly = readOnly; self.recipes = recipes
        self.intakeZones = intakeZones; self.gateChecks = gateChecks; self.channels = channels; self.personUseCases = personUseCases
    }

    /// Every recipe file of the project (with its zones), its intake facts and zones.
    public static func load(project p: SystemProject) throws -> SystemMap {
        var recipes: [Recipe] = []
        let codec = RecipeCodec()
        for (path, _) in p.folder("recipes") where !path.hasSuffix(".layout.json") && !path.hasSuffix(".notes.json") {
            let url = URL(fileURLWithPath: p.root).appendingPathComponent(path)
            guard let data = try? Data(contentsOf: url), var g = try? codec.graph(from: data) else { continue }
            let side = (try? CanvasSidecars.readLayout(definition: url))?.canvasFrames ?? []
            g = CanvasSidecars.merging(side, into: g)
            let id = g.settings["recipe"]?.string ?? SystemProject.stem(path)
            let dc = g.settings["data_class"]?.string.flatMap(DataClass.init(rawValue:))
            recipes.append(Recipe(id: id, name: g.settings["name"]?.string ?? id, url: url, graph: g,
                                  useCase: g.settings["use_case"]?.string, dataClass: dc))
        }
        let intakeURL = URL(fileURLWithPath: p.root).appendingPathComponent(intakeDefinition)
        let zones = ((try? CanvasSidecars.readLayout(definition: intakeURL))?.canvasFrames ?? []).filter { $0.kind == .zone }
        let checks = (p.inputGate["checks"]?.array.count) ?? (p.inputGate.object.isEmpty ? 0 : p.inputGate.object.count)
        let channels = Array(Set(p.useCases.flatMap { $0["channels"]?.strings ?? [] })).sorted()
        let personUCs = p.useCases.filter { $0["recipe"] == nil || $0["recipe"] == .null }.compactMap { $0["id"]?.string }
        let ro = p.readOnly || p.system["read_only"]?.bool == true
        return SystemMap(projectRoot: p.root, projectName: p.name, readOnly: ro, recipes: recipes, intakeZones: zones,
                         gateChecks: checks, channels: channels, personUseCases: personUCs)
    }

    // MARK: Ids

    public static func id(recipe: String, block: BlockID) -> BlockID { "\(recipe)/\(block)" }
    public static func collapsedId(_ recipe: String) -> BlockID { "recipe:\(recipe)" }
    public static func frameId(_ recipe: String) -> FrameID { "recipe:\(recipe)" }

    /// A map id → (its recipe, the block's id in the recipe); intake ids have no recipe.
    public static func split(_ mapId: BlockID) -> (recipe: String?, block: BlockID) {
        if mapId.hasPrefix("recipe:") { return (String(mapId.dropFirst(7)), mapId) }
        guard !mapId.hasPrefix("intake."), let i = mapId.firstIndex(of: "/") else { return (nil, mapId) }
        return (String(mapId[..<i]), String(mapId[mapId.index(after: i)...]))
    }

    /// A trace step's `block_id` (F4a) on the map: `intake.*` as is, a recipe step under its recipe.
    public static func mapId(traceBlock: String, recipe: String?) -> BlockID {
        if traceBlock.hasPrefix("intake.") { return traceBlock }
        return recipe.map { id(recipe: $0, block: traceBlock) } ?? traceBlock
    }

    public func recipe(_ id: String) -> Recipe? { recipes.first { $0.id == id } }

    // MARK: The graph

    /// The map as one graph. A recipe in `collapsed` is one block (`recipe:<id>`) with the intake wire into it.
    public func graph(collapsed: Set<String> = []) -> Graph {
        var g = Graph(settings: ["recipe": .string("system-map"), "name": .string(projectName), "kind": "system-map"])
        for s in Self.intakeSteps {
            var sub = s.sub
            if s.id == "intake.input_gate", gateChecks > 0 { sub = "\(gateChecks) checks · real" }
            if s.id == "intake.schema", !channels.isEmpty { sub = channels.joined(separator: " · ") }
            g.blocks.append(Block(id: s.id, kind: s.kind, typeRef: TypeRef(.role, s.id, inputs: s.inputs, outputs: s.outputs,
                                                                         agent: s.id == "intake.refinement" ? "intent-refiner" : nil),
                                  label: s.label, sub: sub, tag: s.kind == .small ? .mock : nil, properties: ["owner": .string(Self.intakeDefinition)]))
        }
        g.blocks.append(Block(id: Self.refused, kind: .finish, typeRef: TypeRef(.end, Self.refused), label: "refused", sub: "the input gate or a restriction"))
        g.blocks.append(Block(id: Self.person, kind: .person, typeRef: TypeRef(.role, Self.person, inputs: ["request"], outputs: []),
                              label: "with a person", sub: personUseCases.isEmpty ? "restricted requests" : personUseCases.joined(separator: " · ")))
        func w(_ id: String, _ a: BlockID, _ ap: String, _ b: BlockID, _ bp: String, _ when: Condition? = nil, _ says: String? = nil) {
            g.wires.append(GraphWire(id: id, from: PortRef(a, ap), to: PortRef(b, bp), when: when, says: says))
        }
        w("intake.schema>intake.input_gate", "intake.schema", "request", "intake.input_gate", "request")
        w("intake.input_gate>intake.intent_scoring", "intake.input_gate", "request", "intake.intent_scoring", "request")
        w("intake.intent_scoring>intake.allowed", "intake.intent_scoring", "scores", "intake.allowed", "scores")
        w("intake.intent_scoring>intake.refinement", "intake.intent_scoring", "scores", "intake.refinement", "scores", .outputIn("scores", ["near miss"]), "a near miss, when refinement is on")
        w("intake.refinement>intake.allowed", "intake.refinement", "scores", "intake.allowed", "scores")
        w("intake.allowed>intake.decision", "intake.allowed", "present", "intake.decision", "present")
        w("intake.decision>intake.refused", "intake.decision", "decision", Self.refused, "in", .outputIn("decision", ["refuse"]))
        w("intake.decision>intake.person", "intake.decision", "decision", Self.person, "request", .outputIn("decision", ["person"]))

        var zoneFrames: [GraphFrame] = intakeZones
        for r in recipes {
            if collapsed.contains(r.id) {
                let bid = Self.collapsedId(r.id)
                g.blocks.append(Block(id: bid, kind: .agent, typeRef: TypeRef(.role, bid, inputs: ["case"], outputs: ["result"]),
                                      label: r.id, sub: "\(r.graph.blocks.count) blocks · collapsed", properties: ["recipe": .string(r.id)]))
                w("intake.decision>\(bid)", "intake.decision", "decision", bid, "case", .outputIn("decision", ["route"]), r.useCase.map { "use case \($0)" })
                if let dc = r.dataClass {
                    zoneFrames.append(GraphFrame(id: "zone:\(r.id)", kind: .zone, members: [bid], properties: ["class": .string(dc.rawValue), "derived": true]))
                }
                for z in r.graph.frames where z.kind == .zone {
                    zoneFrames.append(GraphFrame(id: Self.id(recipe: r.id, block: z.id), kind: .zone, members: z.members.isEmpty ? [] : [bid], properties: z.properties))
                }
                continue
            }
            let ns = { (b: BlockID) in Self.id(recipe: r.id, block: b) }
            for b in r.graph.blocks {
                var nb = Block(id: ns(b.id), kind: b.kind, typeRef: b.typeRef, label: b.label, sub: b.sub, tag: b.tag, properties: b.properties)
                nb.properties["recipe"] = .string(r.id)
                g.blocks.append(nb)
            }
            for x in r.graph.wires {
                g.wires.append(GraphWire(id: ns(x.id), from: PortRef(ns(x.from.block), x.from.port), to: PortRef(ns(x.to.block), x.to.port),
                                         when: x.when, says: x.says, isSendBack: x.isSendBack, source: x.source, properties: x.properties))
            }
            if let entry = RuntimeCaseSource.entry(r.graph), let eb = r.graph.block(entry) {
                w("intake.decision>\(ns(entry))", "intake.decision", "decision", ns(entry), eb.ports.inputs.first?.name ?? "in",
                  .outputIn("decision", ["route"]), r.useCase.map { "use case \($0)" })
            }
            let members = r.graph.blocks.map { ns($0.id) }
            g.frames.append(GraphFrame(id: Self.frameId(r.id), kind: .pattern, members: members, pattern: r.id,
                                       properties: ["recipe": .string(r.id)]))
            if let dc = r.dataClass {
                zoneFrames.append(GraphFrame(id: "zone:\(r.id)", kind: .zone, members: members, properties: ["class": .string(dc.rawValue), "derived": true]))
            }
            for z in r.graph.frames where z.kind == .zone {
                zoneFrames.append(GraphFrame(id: Self.id(recipe: r.id, block: z.id), kind: .zone, members: z.members.map(ns), properties: z.properties))
            }
        }
        g.frames += zoneFrames.filter { !$0.members.isEmpty }
        return g
    }

    // MARK: The layout

    /// Intake as a column on the left (outcomes under it), each recipe laid out by its own Tidy and stacked to the right
    /// in its frame, so recipes never interleave (one Tidy over the whole map mixes their frames).
    public func layout(collapsed: Set<String> = [], for g: Graph? = nil) -> GraphLayout {
        let g = g ?? graph(collapsed: collapsed)
        var pos: [BlockID: GraphPoint] = [:]
        let rowGap = CanvasMetrics.blockHeight + 34
        var y = 40.0
        for s in Self.intakeSteps { pos[s.id] = GraphPoint(x: 0, y: y); y += rowGap }
        y += 30
        pos[Self.person] = GraphPoint(x: 0, y: y); y += rowGap
        pos[Self.refused] = GraphPoint(x: 0, y: y)
        let x0 = CanvasMetrics.blockWidth(.code) + 200
        var cursor = 40.0
        for r in recipes {
            if collapsed.contains(r.id) {
                pos[Self.collapsedId(r.id)] = GraphPoint(x: x0, y: cursor)
                cursor += CanvasMetrics.blockHeight + 90
                continue
            }
            let rl = TidyLayout().layout(r.graph)
            let pts = r.graph.blocks.compactMap { rl.positions[$0.id] }
            let minX = pts.map(\.x).min() ?? 0, minY = pts.map(\.y).min() ?? 0, maxY = pts.map(\.y).max() ?? 0
            for b in r.graph.blocks {
                guard let p = rl.positions[b.id] else { continue }
                pos[Self.id(recipe: r.id, block: b.id)] = GraphPoint(x: CanvasMetrics.snap(x0 + p.x - minX), y: CanvasMetrics.snap(cursor + p.y - minY))
            }
            cursor += maxY - minY + CanvasMetrics.blockHeight + 150
        }
        var l = GraphLayout(positions: pos.filter { g.block($0.key) != nil })
        l.frames = FrameMembership.fitted(g, l)
        return l
    }

    // MARK: Settings: zones

    /// The data class a block's zone gives it here (the strictest zone it is in), nil when none.
    public static func zoneClass(of block: BlockID, in g: Graph) -> DataClass? {
        ZoneBoundary.strictest(g.frames.filter { $0.kind == .zone && $0.members.contains(block) }.compactMap(\.dataClass))
    }

    /// The file a block's zone is written to.
    public func zoneFile(for mapId: BlockID) -> URL? {
        let (r, b) = Self.split(mapId)
        if let r { return b.hasPrefix("recipe:") ? nil : recipe(r)?.url.map(LayoutSidecar.url(for:)) }
        return LayoutSidecar.url(for: URL(fileURLWithPath: projectRoot).appendingPathComponent(Self.intakeDefinition))
    }

    /// Puts a block in the `zone:<class>` zone of its owner (or takes it out of every zone, `nil`) and writes the owner's
    /// layout sidecar. A recipe's declared `data_class` zone is the recipe file's and is not changed here.
    public mutating func setZone(_ mapId: BlockID, _ dc: DataClass?) throws {
        guard !readOnly else { throw InFlightError("\(projectName) is a read-only reference: copy it to change its zones") }
        let (rid, local) = Self.split(mapId)
        if let rid {
            guard !local.hasPrefix("recipe:"), let i = recipes.firstIndex(where: { $0.id == rid }), let url = recipes[i].url else {
                throw InFlightError("open the recipe to set zones inside it")
            }
            var g = recipes[i].graph
            g.frames = Self.rezoned(g.frames, block: local, dc)
            let layout = (try? CanvasSidecars.readLayout(definition: url))?.layout ?? GraphLayout()
            try CanvasSidecars.writeLayout(g, layout, definition: url)
            recipes[i].graph = g
        } else {
            let url = URL(fileURLWithPath: projectRoot).appendingPathComponent(Self.intakeDefinition)
            let intake = Graph(blocks: graph().blocks.filter { $0.id.hasPrefix("intake.") }, frames: Self.rezoned(intakeZones, block: local, dc))
            let layout = (try? CanvasSidecars.readLayout(definition: url))?.layout ?? GraphLayout()
            try CanvasSidecars.writeLayout(intake, layout, definition: url)
            intakeZones = intake.frames.filter { $0.kind == .zone }
        }
    }

    /// Frames with `block` out of every zone, then in `zone:<class>` (created when missing); empty zones dropped.
    static func rezoned(_ frames: [GraphFrame], block: BlockID, _ dc: DataClass?) -> [GraphFrame] {
        var out = frames.map { f -> GraphFrame in
            guard f.kind == .zone else { return f }
            var f2 = f; f2.members.removeAll { $0 == block }; return f2
        }
        if let dc {
            let id = "zone:\(dc.rawValue)"
            if let i = out.firstIndex(where: { $0.kind == .zone && $0.id == id }) { out[i].members.append(block) }
            else { out.append(GraphFrame(id: id, kind: .zone, members: [block], properties: ["class": .string(dc.rawValue)])) }
        }
        return out.filter { $0.kind != .zone || !$0.members.isEmpty }
    }
}

// MARK: - The data boundary

/// Every flow that leaves a restricted or confidential zone for a less strict place (no zone counts as public).
public enum ZoneBoundary {
    public struct Flow: Equatable, Sendable, Identifiable {
        public var id: WireID { wire }
        public var wire: WireID
        public var from: BlockID
        public var to: BlockID
        public var zone: FrameID
        public var fromClass: DataClass
        /// nil: the target is in no zone.
        public var toClass: DataClass?
        public var chip: String { "\(fromClass.rawValue) → \(toClass?.rawValue ?? "no zone")" }
    }

    public static func rank(_ c: DataClass?) -> Int {
        switch c {
        case .restricted: return 3
        case .confidential: return 2
        case .synthetic: return 1
        case .public, nil: return 0
        }
    }

    public static func strictest(_ cs: [DataClass]) -> DataClass? { cs.max { rank($0) < rank($1) } }

    /// The flows out of zones at least as strict as `floor` (default confidential), restricted first.
    public static func flows(_ g: Graph, floor: DataClass = .confidential) -> [Flow] {
        let zones = g.frames.filter { $0.kind == .zone && $0.dataClass != nil }
        func zone(_ b: BlockID) -> GraphFrame? {
            zones.filter { $0.members.contains(b) }.max { rank($0.dataClass) < rank($1.dataClass) }
        }
        var out: [Flow] = []
        for w in g.wires {
            guard let z = zone(w.from.block), let fc = z.dataClass, rank(fc) >= rank(floor) else { continue }
            let tc = zone(w.to.block)?.dataClass
            if rank(tc) < rank(fc) {
                out.append(Flow(wire: w.id, from: w.from.block, to: w.to.block, zone: z.id, fromClass: fc, toClass: tc))
            }
        }
        return out.sorted { (rank($0.fromClass), $1.wire) > (rank($1.fromClass), $0.wire) }
    }
}

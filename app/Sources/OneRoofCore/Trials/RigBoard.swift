import Foundation

// LAB-2706 · LAB-2707 · LAB-2708 · Trials T2b–T2d · the rig workbench's board (design 08_trials § 3.1, § 5.2, § 9; handoff
// screen 02_rig). What the Rig tab draws, computed from the project's files, the rig (`trials/rig.yaml`, T2a), the
// cross-place checks and the newest stored run, never from a new run:
//
//   lanes     SOURCES (request sources) · CLOCK · THE SYSTEM (F7's map with every place collapsed: the intake contract,
//             each recipe, the model slots, the package) · CAST (one block per gate the cast plays) · STAND-INS
//   kinds     the four new ones (place ▣, probe ◎, fault ϟ, scenario ❏) plus the around-the-system kinds, each with its
//             colours as theme tokens (`ThemeTokens.rig(_:)`, RigTokens.swift)
//   tags      PASS / FAIL from the newest stored run (a place by its map heat, a probe or fault by its scenarios)
//   problems  every cross-place problem (X1–X12) drawn on the blocks and wires its `GraphRef`s name
//   contract  the inspector of a wire between places: what it sends, what the receiver accepts, the data class on both
//             sides, pins and package, the probes on it and the scenarios that crossed it (stored-run paths)
//   layout    positions only, in `trials/rig.layout.json` (D67, `GraphLayout`'s format); the structure stays the map's

/// A rig block's kind (§ 3.1 and the palette's "around the system").
public enum RigKind: String, CaseIterable, Sendable {
    /// The four new kinds (§ 3.1).
    case place, probe, fault, scenario
    /// Around the system: a request source, the clock, a cast binding, a stand-in system, a model slot.
    case source, clock, cast, standIn = "stand-in", slot

    public var glyph: String {
        switch self {
        case .place: return "▣"
        case .probe: return "◎"
        case .fault: return "ϟ"
        case .scenario: return "❏"
        case .source: return "≡"
        case .clock: return "◷"
        case .cast: return "◉"
        case .standIn: return "⇥"
        case .slot: return "◆"
        }
    }
    /// The SF Symbol views draw (the app's glyph list has no ▣ ◎ ϟ ❏, so views use symbols; `glyph` is for text).
    public var symbol: String {
        switch self {
        case .place: return "square.inset.filled"
        case .probe: return "scope"
        case .fault: return "bolt.fill"
        case .scenario: return "doc.text.fill"
        case .source: return "list.bullet.rectangle"
        case .clock: return "clock"
        case .cast: return "person.fill"
        case .standIn: return "arrow.right.to.line"
        case .slot: return "diamond.fill"
        }
    }
    /// One of the four kinds § 3.1 adds to the V2 shape language.
    public var isNew: Bool { [.place, .probe, .fault, .scenario].contains(self) }
    public var title: String { self == .standIn ? "stand-in" : rawValue }
}

/// The rig's lanes, left to right (the clock sits under the sources).
public enum RigLane: String, CaseIterable, Sendable {
    case sources, clock, system, cast, standIns = "stand-ins"
    public var title: String {
        switch self {
        case .sources: return "SOURCES"
        case .clock: return "CLOCK"
        case .system: return "THE SYSTEM"
        case .cast: return "CAST"
        case .standIns: return "STAND-INS"
        }
    }
}

/// The result tag on a block, from the newest stored run (§ 3.1: solid green, solid red).
public enum RigTag: String, Sendable { case pass = "PASS", fail = "FAIL" }

public struct RigBlock: Identifiable, Equatable, Sendable {
    public var id: String
    public var kind: RigKind
    /// nil for probes and faults: they sit on the block or wire they are pinned to.
    public var lane: RigLane?
    public var label: String
    public var sub: String
    public var tag: RigTag?
    /// A small badge besides the tag: DRAFT (X11), MOCK (a mocked model slot).
    public var badge: String?
    /// The file that owns it (a recipe file, `intake/contract.json`, the rig).
    public var file: String?
    /// For a probe or a fault: the block or wire (`from>to`) it is pinned to.
    public var attachedTo: String?
    /// The scenarios behind it (a probe's, a fault's, a stand-in's).
    public var scenarios: [ScenarioID] = []
    /// System-map ids it stands for (a recipe place: `recipe:<id>`; the contract: the intake steps), for heat and problems.
    public var mapBlocks: [String] = []
    /// A stand-in's writes in the newest stored run (Trials T0i), one line each: `r01 · compliance-tracker · tracker_task · …`.
    public var writes: [String] = []

    public init(id: String, kind: RigKind, lane: RigLane?, label: String, sub: String, tag: RigTag? = nil, badge: String? = nil, file: String? = nil,
                attachedTo: String? = nil, scenarios: [ScenarioID] = [], mapBlocks: [String] = []) {
        self.id = id; self.kind = kind; self.lane = lane; self.label = label; self.sub = sub; self.tag = tag; self.badge = badge; self.file = file
        self.attachedTo = attachedTo; self.scenarios = scenarios; self.mapBlocks = mapBlocks
    }
}

public struct RigWire: Identifiable, Equatable, Sendable {
    public var id: String { "\(from)>\(to)" }
    public var from: String
    public var to: String
    public var label: String?
    public var dashed: Bool
    /// A wire between two places: a contract (§ 5.2), with an inspector.
    public var isContract: Bool
}

/// The contract inspector's facts for one wire (§ 5.2).
public struct RigContract: Equatable, Sendable {
    public var wire: String
    public var title: String
    public var sends: String
    public var accepts: String
    public var classFrom: String?
    public var classTo: String?
    public var classesOK: Bool
    public var pins: [String]
    public var pinsOK: Bool
    public var probes: [RigBlock]
    /// Scenarios whose stored-run path crossed the wire (or, with no stored run, those expected to).
    public var scenarios: [ScenarioID]
    /// "run #2" or "expected (no stored run)".
    public var scenariosFrom: String
    /// Scenarios in that run.
    public var total: Int
    public var problems: [CanvasProblem]
    public var holds: Bool { classesOK && pinsOK && !problems.contains { $0.severity == .error } }
}

/// One invariant in the panel: on or off per the rig, and the newest run's results.
public struct RigInvariantRow: Identifiable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var on: Bool
    /// Scenarios whose result reports it.
    public var checked: Int
    public var failed: [ScenarioID]
    public var line: String
}

public struct RigBoard: Equatable, Sendable {
    public static let layoutFile = "trials/rig.layout.json"
    public static let blockSize = (width: 200.0, height: 56.0)
    public static let attachmentSize = (width: 164.0, height: 48.0)

    public static let invariantTitles: [String: String] = [
        "I1": "nothing restricted or confidential reaches a hosted model",
        "I2": "a language model's value reaches a write only through a verifier or a gate",
        "I3": "every case ends at a person, a refusal or a finish line",
        "I4": "every write happens at most once",
        "I5": "no mock answers without a recording; an undeclared miss fails all-mock",
        "I6": "every step says who decided",
        "I7": "within the recipe's own budget",
    ]

    public var project: String
    public var readOnly: Bool
    public var rig: Rig
    /// Is `trials/rig.yaml` on disk (else the board shows the pulled rig)?
    public var rigOnDisk: Bool
    public var blocks: [RigBlock]
    public var wires: [RigWire]
    public var problems: [CanvasProblem]
    public var blockProblems: [String: [CanvasProblem]]
    public var wireProblems: [String: [CanvasProblem]]
    /// The cross-place check ids that ran, in order.
    public var checkIds: [String]
    public var run: StoredRun?
    /// Every contract wire's inspector, by wire id.
    public var contracts: [String: RigContract]
    public var invariants: [RigInvariantRow]

    public func block(_ id: String) -> RigBlock? { blocks.first { $0.id == id } }
    public func wire(_ id: String) -> RigWire? { wires.first { $0.id == id } }
    public func blocks(in lane: RigLane) -> [RigBlock] { blocks.filter { $0.lane == lane } }
    public func attachments(to target: String) -> [RigBlock] { blocks.filter { $0.attachedTo == target } }
    public var errors: Int { problems.filter { $0.severity == .error }.count }

    /// The header line: "Acme 2015 · 3 recipes · 1 cast · 1 stand-in · 6 probes".
    public var countLine: String {
        func n(_ k: RigKind, _ one: String, _ many: String) -> String {
            let c = blocks.filter { $0.kind == k }.count
            return "\(c) \(c == 1 ? one : many)"
        }
        let recipes = blocks.filter { $0.id.hasPrefix("place:recipe:") }.count
        return [project, "\(recipes) recipe\(recipes == 1 ? "" : "s")", n(.cast, "cast", "cast"), n(.standIn, "stand-in", "stand-ins"),
                n(.probe, "probe", "probes"), n(.fault, "fault", "faults")].joined(separator: " · ")
    }

    // MARK: Ids

    public static func placeId(recipe: String) -> String { "place:recipe:\(recipe)" }
    public static let contractId = "place:contract"
    public static let packageId = "place:package"
    public static func slotId(_ agent: String) -> String { "slot:\(agent)" }
    public static func castId(_ gate: String) -> String { "cast:\(gate)" }
    public static func standInId(_ system: String) -> String { "standin:\(system)" }
    public static func sourceId(_ id: String) -> String { "source:\(id)" }
    public static let clockId = "clock"
    public static func wireId(_ from: String, _ to: String) -> String { "\(from)>\(to)" }

    // MARK: Building

    /// The board for a project: its rig (or the pulled one), the cross-place checks on `context` (which must carry
    /// `crossPlace`), and the newest stored run.
    public static func build(project p: SystemProject, context ctx: CheckContext, run: StoredRun?, map: SystemMap? = nil,
                             checks: [any CanvasCheck] = CrossPlaceChecks.standard) -> RigBoard {
        let onDisk = Rig.load(p)
        let rig = onDisk ?? Rig.pull(p)
        let f = ctx.crossPlace
        let map = map ?? (try? SystemMap.load(project: p))
        let heat = run.map(TrialsOverview.heat) ?? [:]
        let scenarios = f?.scenarios.scenarios ?? []
        func result(_ ids: [ScenarioID]) -> RigTag? {
            guard let run else { return nil }
            let ran = ids.compactMap { run.scenario($0) }.filter { $0.result != "skipped" }
            if ran.isEmpty { return nil }
            return ran.contains { $0.failed } ? .fail : .pass
        }
        func heatTag(_ ids: [String]) -> RigTag? {
            let hs = ids.compactMap { heat[$0] }
            if hs.contains(where: { !$0.failedHere.isEmpty }) { return .fail }
            return hs.contains { $0.scenarios > 0 } ? .pass : nil
        }
        // Which recipe each scenario reaches (routes only).
        var reach: [ScenarioID: String] = [:]
        if let f { for s in scenarios { let r = CrossPlaceChecks.reach(s, f); if r.routes, let rid = r.recipe { reach[s.id] = rid } } }
        let fileOf: [ScenarioID: String] = f?.scenarioFiles ?? [:]

        var blocks: [RigBlock] = []
        var wires: [RigWire] = []
        func wire(_ a: String, _ b: String, _ label: String? = nil, dashed: Bool = false) {
            guard !wires.contains(where: { $0.from == a && $0.to == b }) else { return }
            let contract = a.hasPrefix("place:") && b.hasPrefix("place:")
            wires.append(RigWire(from: a, to: b, label: label, dashed: dashed, isContract: contract))
        }

        // Sources.
        let sources = rig.sources.isEmpty ? [Rig.Source(id: "samples", kind: "samples", from: nil, requests: [])] : rig.sources
        for s in sources {
            blocks.append(RigBlock(id: sourceId(s.id), kind: .source, lane: .sources, label: "request source",
                                   sub: s.requests.isEmpty ? "no samples yet" : "\(s.kind) · \(s.requests.count) request\(s.requests.count == 1 ? "" : "s")",
                                   file: s.from ?? Rig.file))
        }
        // The clock.
        blocks.append(RigBlock(id: clockId, kind: .clock, lane: .clock, label: "clock",
                               sub: "\(rig.clock.mode) · today \(rig.clock.today ?? "the real date")", file: Rig.file))

        // The places: the contract, each recipe (collapsed), the model slots, the package.
        let intakeIds = SystemMap.intakeSteps.map(\.id) + [SystemMap.refused, SystemMap.person]
        let contract = rig.places.contract
        blocks.append(RigBlock(id: contractId, kind: .place, lane: .system, label: "Intake contract",
                               sub: contract.map { "\($0.useCases.count) use cases · \($0.intents.count) intents" } ?? "no contract yet",
                               tag: heatTag(intakeIds), file: contract?.file ?? "intake/contract.json", mapBlocks: intakeIds))
        for s in sources { wire(sourceId(s.id), contractId, "requests") }
        let recipeFacts = f?.recipes ?? []
        for r in rig.places.recipes {
            let facts = recipeFacts.first { $0.file == r.file } ?? recipeFacts.first { $0.id == r.id }
            let draft = facts?.json["status"]?.string == "draft"
            let n = map?.recipe(r.id)?.graph.blocks.count ?? facts?.stages.count ?? 0
            let v = r.version.map { "v\($0)" } ?? "unpinned"
            let pid = placeId(recipe: r.id)
            blocks.append(RigBlock(id: pid, kind: .place, lane: .system, label: r.id, sub: "recipe \(v) · \(n) blocks",
                                   tag: heatTag([SystemMap.collapsedId(r.id)]), badge: draft ? "DRAFT" : nil, file: r.file,
                                   mapBlocks: [SystemMap.collapsedId(r.id)]))
            let intents = routedIntents(to: r.id, f)
            wire(contractId, pid, intents.first.map { $0 + (intents.count > 1 ? " +\(intents.count - 1)" : "") } ?? r.useCase)
        }
        for m in rig.places.modelSlots {
            let sid = slotId(m.agent)
            blocks.append(RigBlock(id: sid, kind: .slot, lane: .system, label: "\(m.agent) slot",
                                   sub: "\(m.mock != nil ? "mock" : "real") · \(m.pin.map { "\($0) pinned" } ?? "unpinned")",
                                   badge: m.mock != nil ? "MOCK" : nil, file: "agents/\(m.agent).yaml", mapBlocks: m.plays))
            for play in m.plays {
                if play.hasPrefix("intake.") { wire(sid, contractId, "plays \(play.dropFirst(7))", dashed: true); continue }
                let (rid, local) = SystemMap.split(play)
                if let rid, rig.places.recipes.contains(where: { $0.id == rid }) { wire(sid, placeId(recipe: rid), "plays \(local)", dashed: true) }
            }
        }
        if let pkg = rig.places.package {
            let pinned = rig.places.modelSlots.filter { $0.pin != nil }.count
            blocks.append(RigBlock(id: packageId, kind: .place, lane: .system, label: "package",
                                   sub: "\(pkg.name ?? "package") · \(pkg.version ?? "no version") · \(pinned) of \(rig.places.modelSlots.count) slots pinned",
                                   file: pkg.file))
        }

        // The cast: one block per gate the cast plays ("any gate" for people who play every gate).
        var gates: [String: [String]] = [:]
        for b in rig.cast?.people ?? [] {
            for g in b.plays ?? ["any gate"] { gates[g, default: []].append(b.who) }
        }
        for g in gates.keys.sorted() {
            let people = gates[g]!
            blocks.append(RigBlock(id: castId(g), kind: .cast, lane: .cast, label: "\(g) · cast",
                                   sub: "\(people.count) \(people.count == 1 ? "person" : "people") · first match", file: rig.cast?.file))
            wire(clockId, castId(g), "fast-forward gates", dashed: true)
        }
        for r in rig.places.recipes {
            guard let facts = recipeFacts.first(where: { $0.file == r.file }) ?? recipeFacts.first(where: { $0.id == r.id }) else { continue }
            for g in facts.gates.compactMap({ $0["id"]?.string }) {
                if gates[g] != nil { wire(placeId(recipe: r.id), castId(g), "asks \(g)") }
                else if gates["any gate"] != nil { wire(placeId(recipe: r.id), castId("any gate"), "asks \(g)") }
            }
        }

        // Stand-ins: the rig's, plus any system a recipe's write block names (format v3 write blocks, LAB-2683).
        var standIns = rig.standIns
        for r in recipeFacts {
            for sys in (r.json["writes"]?.array ?? []).flatMap(StandIns.systems(ofWrite:)) + StandIns.committerSystems(r.json)
            where !standIns.contains(where: { $0.system == sys }) {
                standIns.append(Rig.StandIn(system: sys, records: "writes", namedBy: [r.file]))
            }
        }
        let idOfFile = Dictionary(fileOf.map { ($0.value, $0.key) }, uniquingKeysWith: { a, _ in a })
        for s in standIns {
            // The writes the newest run's stand-in recorded (Trials T0i), and the scenarios that wrote them.
            var writes: [String] = [], writers: [ScenarioID] = []
            for sc in run?.scenarios ?? [] {
                for w in (sc.evidence?.writes ?? []).compactMap(StandInWrite.init(json:)) where w.system == s.system {
                    writes.append("\(sc.code ?? sc.id) · " + StandIns.line(w))
                    if !writers.contains(sc.id) { writers.append(sc.id) }
                }
            }
            var named = s.namedBy.compactMap { idOfFile[$0] }
            for w in writers where !named.contains(w) { named.append(w) }
            let what = run == nil ? "\(s.namedBy.count) file\(s.namedBy.count == 1 ? "" : "s")" : "\(writes.count) write\(writes.count == 1 ? "" : "s") in run #\(run!.number)"
            var blk = RigBlock(id: standInId(s.system), kind: .standIn, lane: .standIns, label: "\(s.system) stand-in",
                               sub: "records \(s.records) · \(what)", tag: result(named), file: Rig.file, scenarios: named)
            blk.writes = writes
            blocks.append(blk)
            var from = Set(named.compactMap { reach[$0] })
            for r in recipeFacts where (r.json["writes"]?.array ?? []).flatMap(StandIns.systems(ofWrite:)).contains(s.system) || StandIns.committerSystems(r.json).contains(s.system) { from.insert(r.id) }
            for rid in from.sorted() where rig.places.recipes.contains(where: { $0.id == rid }) { wire(placeId(recipe: rid), standInId(s.system), "writes") }
        }

        // Probes, aggregated per kind and target: routed_to on the contract wire into its recipe; asks on the cast
        // block of its gate; writes on the stand-in; never on the recipe place. Path and budget probes are counted in
        // the place's inspector, so the canvas stays readable.
        var probes: [String: RigBlock] = [:]
        func probe(_ kind: String, _ target: String, label: String, sub: String, _ sid: ScenarioID) {
            let id = "probe:\(kind):\(target)"
            if probes[id] == nil {
                probes[id] = RigBlock(id: id, kind: .probe, lane: nil, label: label, sub: sub, file: fileOf[sid], attachedTo: target)
            }
            if !probes[id]!.scenarios.contains(sid) { probes[id]!.scenarios.append(sid) }
        }
        for s in scenarios where !s.isFault {
            if let rid = reach[s.id], rig.places.recipes.contains(where: { $0.id == rid }) {
                probe("route", wireId(contractId, placeId(recipe: rid)), label: "expect route", sub: "intent → \(rid)", s.id)
            }
            for pr in s.probes ?? [] {
                switch pr.kind {
                case .asks:
                    let gate = pr.value.string ?? pr.value["gate"]?.string ?? "review"
                    let target = gates[gate] != nil ? castId(gate) : gates["any gate"] != nil ? castId("any gate") : nil
                    if let target { probe("asks", target, label: "expect asks", sub: "\(gate) answers", s.id) }
                case .writes:
                    for sys in Rig.writeSystems(.object(["then": .array([pr.json])])) where standIns.contains(where: { $0.system == sys }) {
                        probe("writes", standInId(sys), label: "expect writes", sub: "\(sys) · once", s.id)
                    }
                case .never:
                    if let rid = reach[s.id], rig.places.recipes.contains(where: { $0.id == rid }) {
                        let restricted = pr.value["restricted_to_hosted"]?.bool == true
                        probe("never", placeId(recipe: rid), label: restricted ? "invariant" : "never",
                              sub: restricted ? "no restricted → hosted" : "blocks it avoids", s.id)
                    }
                default: break
                }
            }
        }
        blocks += probes.values.sorted { $0.id < $1.id }.map { var b = $0; b.tag = result(b.scenarios); b.sub += " · \(b.scenarios.count)"; return b }

        // Faults: each fault a fault scenario injects, pinned to the model slot (or recipe place) it hits.
        for s in scenarios {
            for (i, fl) in (s.extra["faults"]?.array ?? []).enumerated() {
                guard let at = fl["at"]?.string else { continue }
                let kind = fl["kind"]?.string ?? "fault"
                let rid = reach[s.id]
                let slot = rig.places.modelSlots.first { $0.agent == at || $0.plays.contains(rid.map { SystemMap.id(recipe: $0, block: at) } ?? at) || $0.plays.contains { $0.hasSuffix("/" + at) } }
                let target = slot.map { slotId($0.agent) } ?? rid.map { placeId(recipe: $0) } ?? contractId
                blocks.append(RigBlock(id: "fault:\(s.id):\(i)", kind: .fault, lane: nil, label: "\(at) \(kind.replacingOccurrences(of: "_", with: " "))",
                                       sub: s.extra["code"]?.string ?? s.id, tag: result([s.id]), file: fileOf[s.id], attachedTo: target, scenarios: [s.id]))
            }
        }

        // Problems: the cross-place checks, drawn on what their refs name.
        let problems = CrossPlaceChecks.run(ctx, checks: checks)
        var blockProblems: [String: [CanvasProblem]] = [:], wireProblems: [String: [CanvasProblem]] = [:]
        for p in problems {
            let (bs, ws) = targets(p, blocks: blocks, wires: wires, rig: rig, recipes: recipeFacts, fileOf: fileOf)
            for b in bs { blockProblems[b, default: []].append(p) }
            for w in ws { wireProblems[w, default: []].append(p) }
        }

        var board = RigBoard(project: p.name, readOnly: p.readOnly || p.system["read_only"]?.bool == true, rig: rig, rigOnDisk: onDisk != nil,
                             blocks: blocks, wires: wires, problems: problems, blockProblems: blockProblems, wireProblems: wireProblems,
                             checkIds: checks.map(\.id), run: run, contracts: [:], invariants: [])
        for w in wires where w.isContract { board.contracts[w.id] = board.contract(w, ctx: ctx, map: map, project: p, reach: reach) }
        board.invariants = invariantRows(rig, run)
        return board
    }

    /// The intents a contract sends to a recipe: those naming it, or whose use case names it.
    static func routedIntents(to recipe: String, _ f: CrossPlaceFacts?) -> [String] {
        guard let f else { return [] }
        let ucRecipe = Dictionary(f.useCases.compactMap { u in u["id"]?.string.map { ($0, u["recipe"]?.string) } }, uniquingKeysWith: { a, _ in a })
        return f.intents.filter { i in
            (i["decision"]?.string ?? "route") == "route" && (i["recipe"]?.string ?? i["use_case"]?.string.flatMap { ucRecipe[$0] ?? nil }) == recipe
        }.compactMap { $0["id"]?.string }
    }

    /// The rig blocks and wires a problem's refs name. A file names the place that owns it; a recipe-local block names
    /// its recipe's place; a wire is marked when both its ends are named (X1 on contract → recipe, X12 on recipe →
    /// stand-in), and X11 marks the contract wire into the recipe it flags (the handoff's red wire).
    static func targets(_ p: CanvasProblem, blocks: [RigBlock], wires: [RigWire], rig: Rig, recipes: [CrossPlaceFacts.Recipe],
                        fileOf: [ScenarioID: String]) -> (Set<String>, Set<String>) {
        var out = Set<String>()
        let have = Set(blocks.map(\.id))
        func add(_ id: String) { if have.contains(id) { out.insert(id) } }
        var namedRecipes: [String] = []
        let castFile = rig.cast?.file ?? Cast.file
        // The systems a problem's write refs name (`recipes/<f>` key `writes.<id>.system`, X12), and its message up to
        // any "(stand-ins: …)" list, so a stand-in is matched by the write, not by the list of the ones that exist.
        var writeSystems: [String] = []
        for ref in p.at {
            guard case .file(let file, let key?) = ref, key.hasPrefix("writes."), let r = recipes.first(where: { $0.file == file }) else { continue }
            let wid = key.dropFirst("writes.".count).split(separator: ".").first.map(String.init) ?? ""
            if let w = (r.json["writes"]?.array ?? []).first(where: { $0["id"]?.string == wid }) { writeSystems += StandIns.systems(ofWrite: w) }   // LAB-2795: routed too
        }
        let said = p.message.components(separatedBy: "(stand-ins:").first ?? p.message
        func standInsNamed() -> [RigBlock] {
            blocks.filter { b in
                guard b.kind == .standIn else { return false }
                let sys = String(b.id.dropFirst("standin:".count))
                return writeSystems.contains(sys) || said.contains(sys)
            }
        }
        for ref in p.at {
            switch ref {
            case .file(let file, let key):
                if file.hasPrefix("recipes/") {
                    if let r = recipes.first(where: { $0.file == file }) { add(placeId(recipe: r.id)); namedRecipes.append(r.id) }
                    else if let r = rig.places.recipes.first(where: { $0.file == file }) { add(placeId(recipe: r.id)); namedRecipes.append(r.id) }
                } else if file.hasPrefix("intake/") {
                    add(contractId)
                } else if file.hasPrefix("agents/") {
                    let agent = SystemProject.stem(file)
                    add(slotId(agent))
                } else if file.hasPrefix("package/") || file == "models.yaml" {
                    add(packageId)
                } else if file.hasPrefix("data/recordings/") {
                    let rec = String(file.dropFirst("data/".count))
                    for m in rig.places.modelSlots where m.mock == rec { add(slotId(m.agent)) }
                } else if file == castFile {
                    blocks.filter { $0.kind == .cast }.forEach { add($0.id) }
                } else if X11RecipesInTheRigArePinned.rigFiles.contains(file) {
                    let k = key ?? ""
                    if let r = k.range(of: "places.recipes[id="), let end = k[r.upperBound...].firstIndex(of: "]") {
                        let rid = String(k[r.upperBound..<end]); add(placeId(recipe: rid)); namedRecipes.append(rid)
                    } else if k.hasPrefix("stand_ins") {
                        // X12 names the rig's stand_ins and the system in its message: mark that stand-in, else all of them.
                        let named = standInsNamed()
                        (named.isEmpty ? blocks.filter { $0.kind == .standIn } : named).forEach { add($0.id) }
                    } else if k.hasPrefix("places.model_slots") {
                        for m in rig.places.modelSlots where k.contains(m.agent) { add(slotId(m.agent)) }
                    } else if k.hasPrefix("sources") { blocks.filter { $0.kind == .source }.forEach { add($0.id) }
                    } else if k.hasPrefix("clock") { add(clockId)
                    } else if k.hasPrefix("cast") { blocks.filter { $0.kind == .cast }.forEach { add($0.id) } }
                } else if let sid = fileOf.first(where: { $0.value == file })?.key {
                    blocks.filter { ($0.kind == .probe || $0.kind == .fault || $0.kind == .standIn) && $0.scenarios.contains(sid) }.forEach { add($0.id) }
                }
                // A stand-in a message names (X12 on a write block's system).
                if let k = key, k.contains("system") || k.contains("writes") { standInsNamed().forEach { add($0.id) } }
            case .block(let b), .port(let b, _):
                if b.hasPrefix("recipe:") { add(placeId(recipe: String(b.dropFirst(7)))) }
                else if b.hasPrefix("intake.") { add(contractId) }
                else if let rid = SystemMap.split(b).recipe { add(placeId(recipe: rid)) }
                else if let rid = namedRecipes.last { add(placeId(recipe: rid)) }
            case .wire(let w):
                if have.isEmpty == false, let rid = SystemMap.split(w).recipe { add(placeId(recipe: rid)) }
            case .frame: break
            }
        }
        var ws = Set(wires.filter { out.contains($0.from) && out.contains($0.to) }.map(\.id))
        if p.check == "X11" { for rid in namedRecipes { ws.insert(wireId(contractId, placeId(recipe: rid))) } }
        ws = ws.filter { id in wires.contains { $0.id == id } }
        return (out, ws)
    }

    // MARK: The contract inspector

    func contract(_ w: RigWire, ctx: CheckContext, map: SystemMap?, project p: SystemProject, reach: [ScenarioID: String]) -> RigContract {
        let f = ctx.crossPlace
        let fromName = block(w.from)?.label ?? w.from, toName = block(w.to)?.label ?? w.to
        var sends = "the case", accepts = "the case"
        var classFrom: String?, classTo: String?
        var pins: [String] = [], pinsOK = true
        var expected: [ScenarioID] = []
        var crossing: (ScenarioID) -> Bool = { _ in false }
        if w.from == Self.contractId, w.to.hasPrefix("place:recipe:") {
            let rid = String(w.to.dropFirst("place:recipe:".count))
            let intents = Self.routedIntents(to: rid, f)
            sends = "request · " + (intents.isEmpty ? "no intent routes here" : intents.joined(separator: ", "))
            let facts = f?.recipesById[rid]
            if let g = map?.recipe(rid)?.graph, let entry = RuntimeCaseSource.entry(g), let b = g.block(entry) {
                let ins = b.ports.inputs.map { "\($0.name)" }.joined(separator: ", ")
                accepts = "\(ins.isEmpty ? "the case" : ins) at \(b.label)" + (facts?.useCase.map { " · use case \($0)" } ?? "")
            } else if let uc = facts?.useCase { accepts = "use case \(uc)" }
            // Data class: the strictest class of the use cases routing here, against the recipe's own (or its use case's).
            let routedUCs = (f?.intents ?? []).filter { intents.contains($0["id"]?.string ?? "") }.compactMap { $0["use_case"]?.string }
            let ucs = Set((f?.useCases ?? []).filter { $0["recipe"]?.string == rid }.compactMap { $0["id"]?.string } + routedUCs)
            let senders = ucs.compactMap { ctx.controls?.dataClass(useCase: $0) }
            classFrom = senders.max { ControlsModel.rank($0) < ControlsModel.rank($1) }
            classTo = facts?.json["data_class"]?.string ?? facts?.useCase.flatMap { ctx.controls?.dataClass(useCase: $0) } ?? classFrom
            // Pins: the rig's pin against the file, a draft, the package, the model slots that play in the recipe.
            let place = rig.places.recipes.first { $0.id == rid }
            let fv = facts?.json["version"]?.double.map { Int($0) }
            let draft = facts?.json["status"]?.string == "draft"
            if let v = place?.version {
                pins.append("recipe v\(v)" + (fv.map { $0 == v ? (draft ? "" : " ✓") : " · the file is v\($0)" } ?? " · the file has no version") + (draft ? " · draft" : ""))
                pinsOK = pinsOK && fv == v && !draft
            } else { pins.append("recipe not pinned in the rig"); pinsOK = false }
            if let c = rig.places.contract { pins.append("contract \(c.intents.count) intents") }
            if let pkg = rig.places.package {
                let snap = PackageSnapshot.newest(project: p.root)
                let held = snap.map { $0.recipes[rid] != nil }
                pins.append("in package \(pkg.version ?? "?")" + (held == nil ? " · no package composed yet" : held! ? " ✓" : " · not in the last package"))
                if held == false { pinsOK = false }
            }
            let slots = rig.places.modelSlots.filter { $0.plays.contains { $0.hasPrefix(rid + "/") } }
            if !slots.isEmpty {
                let unpinned = slots.filter { $0.pin == nil }
                pins.append("\(slots.count - unpinned.count) of \(slots.count) model slot\(slots.count == 1 ? "" : "s") pinned" + (unpinned.isEmpty ? " ✓" : ""))
                pinsOK = pinsOK && unpinned.isEmpty
            }
            expected = reach.filter { $0.value == rid }.map(\.key).sorted()
            crossing = { sid in self.run?.scenario(sid).map { TrialsOverview.blocks($0).contains(SystemMap.collapsedId(rid)) } ?? false }
        } else {
            sends = w.label ?? "the case"
            accepts = block(w.to).map { "\($0.label) · \($0.sub)" } ?? w.to
            expected = block(w.to)?.scenarios ?? []
            crossing = { sid in expected.contains(sid) }
        }
        let scenarios: [ScenarioID], from: String
        if let run {
            scenarios = run.scenarios.map(\.id).filter(crossing)
            from = "run #\(run.number)"
        } else {
            scenarios = expected
            from = "expected (no stored run)"
        }
        let ok = classFrom == nil || classTo == nil || ControlsModel.rank(classTo!) >= ControlsModel.rank(classFrom!)
        return RigContract(wire: w.id, title: "\(fromName) → \(toName)", sends: sends, accepts: accepts, classFrom: classFrom, classTo: classTo,
                           classesOK: ok, pins: pins, pinsOK: pinsOK, probes: attachments(to: w.id), scenarios: scenarios, scenariosFrom: from,
                           total: run?.total ?? expected.count, problems: wireProblems[w.id] ?? [])
    }

    // MARK: The invariants panel

    static func invariantRows(_ rig: Rig, _ run: StoredRun?) -> [RigInvariantRow] {
        Rig.invariantIds.map { id in
            let title = invariantTitles[id] ?? Invariants.all.first { $0.id == id }?.title ?? id
            let on = rig.isOn(id)
            var checked = 0, failed: [ScenarioID] = []
            for s in run?.scenarios ?? [] {
                guard let r = s.rules.first(where: { $0.id == id }) else { continue }
                checked += 1
                if !r.ok { failed.append(s.id) }
            }
            let line: String
            if !on { line = "off in the rig: no run checks it" }
            else if run == nil { line = "no stored run yet" }
            else if checked == 0 { line = id == "I4" ? "runs once the stand-ins record writes (Trials T0i)" : "not reported by run #\(run!.number)" }
            else if failed.isEmpty { line = "held in \(checked) of \(checked) · run #\(run!.number)" }
            else { line = "failed in \(failed.count) of \(checked): " + failed.prefix(3).joined(separator: ", ") }
            return RigInvariantRow(id: id, title: title, on: on, checked: checked, failed: failed, line: line)
        }
    }

    // MARK: The layout (D67)

    /// Where each block sits when the sidecar says nothing: lanes left to right, a row per recipe, attachments beside
    /// what they are pinned to.
    public func defaultLayout() -> GraphLayout {
        let W = Self.blockSize.width, H = Self.blockSize.height
        let xContract = 260.0, xRecipe = 640.0, xSlot = 880.0, xCast = 1150.0, xStand = 1400.0
        var pos: [String: GraphPoint] = [:]
        var y = 120.0
        var rowY: [String: Double] = [:]
        let recipes = blocks.filter { $0.id.hasPrefix("place:recipe:") }
        let slots = blocks.filter { $0.kind == .slot }
        var placedSlots = Set<String>()
        for r in recipes {
            rowY[r.id] = y
            pos[r.id] = GraphPoint(x: xRecipe, y: y)
            let mine = slots.filter { s in s.mapBlocks.contains { $0.hasPrefix(String(r.id.dropFirst("place:recipe:".count)) + "/") } }
            for (k, s) in mine.enumerated() where !placedSlots.contains(s.id) { pos[s.id] = GraphPoint(x: xSlot, y: y + Double(k) * (H + 18)); placedSlots.insert(s.id) }
            // Attachments under the recipe: its never probes, then faults on it or on its slots.
            var under = blocks.filter { $0.attachedTo == r.id }
            under += blocks.filter { b in b.kind == .fault && mine.contains { $0.id == b.attachedTo } }
            for (k, a) in under.enumerated() { pos[a.id] = GraphPoint(x: xRecipe + 18, y: y + H + 22 + Double(k) * (Self.attachmentSize.height + 14)) }
            let rows = max(Double(mine.count) * (H + 18), H + 22 + Double(under.count) * (Self.attachmentSize.height + 14))
            y += max(rows, H) + 70
        }
        if let pkg = block(Self.packageId) { pos[pkg.id] = GraphPoint(x: xRecipe, y: y); y += H + 40 }
        var spare = y
        for s in slots where !placedSlots.contains(s.id) {
            if s.mapBlocks.contains(where: { $0.hasPrefix("intake.") }) { continue }
            pos[s.id] = GraphPoint(x: xSlot, y: spare); spare += H + 18
        }
        let top = 120.0, bottom = max(y, spare)
        let contractY = max(top, ((recipes.first.flatMap { rowY[$0.id] } ?? top) + (recipes.last.flatMap { rowY[$0.id] } ?? top)) / 2)
        pos[Self.contractId] = GraphPoint(x: xContract, y: contractY)
        var cy = contractY + H + 26
        for s in slots where s.mapBlocks.contains(where: { $0.hasPrefix("intake.") }) && pos[s.id] == nil { pos[s.id] = GraphPoint(x: xContract, y: cy); cy += H + 18 }
        for b in blocks where b.attachedTo == Self.contractId && pos[b.id] == nil { pos[b.id] = GraphPoint(x: xContract + 18, y: cy); cy += Self.attachmentSize.height + 14 }
        // Route probes sit above their wire, between the contract and the recipe.
        for b in blocks where b.id.hasPrefix("probe:route:") {
            let to = String(b.attachedTo?.split(separator: ">").last ?? "")
            let ry = rowY[to] ?? contractY
            pos[b.id] = GraphPoint(x: xContract + W + 8, y: ry - Self.attachmentSize.height - 14)
        }
        // Sources and the clock on the left.
        var sy = contractY
        for b in blocks(in: .sources) { pos[b.id] = GraphPoint(x: 0, y: sy); sy += H + 18 }
        pos[Self.clockId] = GraphPoint(x: 0, y: max(sy + 90, contractY + 170))
        // Cast and stand-ins: at the row of the first recipe that reaches them, attachments under each.
        func column(_ lane: RigLane, _ x: Double) {
            var next = top
            for b in blocks(in: lane) {
                let from = wires.filter { $0.to == b.id && $0.from.hasPrefix("place:recipe:") }.compactMap { rowY[$0.from] }.min() ?? next
                let yy = max(from, next)
                pos[b.id] = GraphPoint(x: x, y: yy)
                var ay = yy + H + 22
                for a in attachments(to: b.id) { pos[a.id] = GraphPoint(x: x + 18, y: ay); ay += Self.attachmentSize.height + 14 }
                next = ay + 30
            }
        }
        column(.cast, xCast)
        column(.standIns, xStand)
        // Anything left (a fault with no target placed) goes under the system.
        var ly = bottom + 20
        for b in blocks where pos[b.id] == nil { pos[b.id] = GraphPoint(x: xRecipe + 18, y: ly); ly += Self.attachmentSize.height + 14 }
        return GraphLayout(positions: pos)
    }

    /// The sidecar's positions over the defaults (a block the sidecar does not know sits where the default puts it).
    public func layout(saved: GraphLayout?) -> GraphLayout {
        var l = defaultLayout()
        guard let saved else { return l }
        for (k, v) in saved.positions where block(k) != nil { l.positions[k] = v }
        l.zoom = saved.zoom
        return l
    }

    /// Each lane's rectangle: its blocks and their attachments, padded, with room for the title.
    public func laneRects(_ l: GraphLayout) -> [(lane: RigLane, rect: GraphRect)] {
        RigLane.allCases.compactMap { lane in
            let members = blocks(in: lane)
            guard !members.isEmpty else { return nil }
            var rects: [GraphRect] = []
            for b in members {
                guard let p = l.positions[b.id] else { continue }
                rects.append(GraphRect(x: p.x, y: p.y, width: Self.blockSize.width, height: Self.blockSize.height))
                if lane != .system {
                    for a in attachments(to: b.id) { if let q = l.positions[a.id] { rects.append(GraphRect(x: q.x, y: q.y, width: Self.attachmentSize.width, height: Self.attachmentSize.height)) } }
                }
            }
            guard let minX = rects.map(\.x).min(), let minY = rects.map(\.y).min(),
                  let maxX = rects.map({ $0.x + $0.width }).max(), let maxY = rects.map({ $0.y + $0.height }).max() else { return nil }
            return (lane, GraphRect(x: minX - 16, y: minY - 40, width: maxX - minX + 32, height: maxY - minY + 56))
        }
    }

    /// The size of a block on the canvas (attachments are smaller).
    public func size(of id: String) -> (width: Double, height: Double) {
        guard let b = block(id) else { return Self.blockSize }
        return b.lane == nil ? Self.attachmentSize : Self.blockSize
    }
}

public extension Scenario {
    /// A fault story (`faults:` in the file, or the `fault` tag).
    var isFault: Bool { extra["faults"] != nil || (tags ?? []).contains("fault") }
}

// MARK: - The layout sidecar

/// `trials/rig.layout.json` (D67): positions only, in `GraphLayout`'s format (the `layout` schema already covers
/// `trials/*.layout.json`), so deleting it loses nothing but positions.
public enum RigLayoutFile {
    public static func url(_ projectRoot: String) -> URL { URL(fileURLWithPath: projectRoot).appendingPathComponent(RigBoard.layoutFile) }

    public static func read(_ projectRoot: String) -> GraphLayout? {
        guard let d = try? Data(contentsOf: url(projectRoot)) else { return nil }
        return try? JSONDecoder().decode(GraphLayout.self, from: d)
    }

    public static func encode(_ l: GraphLayout) throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        var d = try e.encode(GraphLayout(positions: l.positions, zoom: l.zoom))
        d.append(0x0A)
        return d
    }

    public static func write(_ l: GraphLayout, projectRoot: String) throws {
        let u = url(projectRoot)
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encode(l).write(to: u, options: .atomic)
    }
}

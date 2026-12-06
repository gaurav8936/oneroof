import Foundation

// LAB-2562 · Trials T2e (SCN-H5a) · The scenario workbench (design 08_trials § 5.3, the handoff's 03_scenario): one
// story built by dragging. Pure logic here; the page is `OneRoofWorkbench/Trials/ScenarioWorkbenchPage.swift`.
//
//   Given / When / Then strip   plain words, read from the scenario as it is now
//   expected path band          the request, Intake, the recipe's stages, its gates (with who answers) and the systems
//                               it writes to, in order: what the story should pass through
//   then · probes band          pink probes hung from the stop or wire where their proof lives
//   probe inspector             the selected probe's fields, matchers for `writes`, the last six results, its YAML
//
// Every gesture is one named step on ONE snapshot undo stack (`SnapshotUndo`, LAB-2591), shared by Graph and YAML. A
// drop is (palette item, target); the inspector edits a probe's fields by path. Each has a keyboard path (D44):
// `ScenarioWorkbench.Key` selects a palette item and a target and places it, moves and deletes probes, undoes and
// redoes, so nothing needs a pointer. The file is written by `ScenarioCodec.yaml` with given / when / then, exactly as a
// hand-written story (Acme's r01 is rebuilt by drops alone in `ScenarioWorkbenchTests`).

/// What the palette offers (§ 5.3): inputs, cast, expectations, steps.
public enum ScenarioPaletteItem: Equatable, Hashable, Sendable {
    /// Request from a sample (`data/requests/<id>.json`).
    case sample(String)
    /// Request you write: an inline request (channel, sender, text).
    case written
    /// Follow-up request on the same case, later (Trials T0m).
    case followUp(String)
    /// A person from the team, dropped on the gate they answer.
    case person(String)
    /// An expectation.
    case probe(Probe.Kind)
    /// Wait: the person answers after this long (dropped on a cast answer).
    case wait
    /// Inject a fault at a block (mock and mixed only, D59).
    case fault(Fault.Kind)

    public var title: String {
        switch self {
        case .sample(let s): return "Request from a sample · \(s)"
        case .written: return "Request you write"
        case .followUp(let s): return "Follow-up request · \(s)"
        case .person(let p): return p
        case .probe(let k): return ScenarioWorkbench.probeTitle(k)
        case .wait: return "Wait"
        case .fault(let k): return "Inject a fault · \(k.rawValue)"
        }
    }
}

/// Where something can be dropped.
public enum ScenarioDropTarget: Equatable, Hashable, Sendable {
    /// The Given box (a request).
    case given
    /// A stop on the expected path: `intake`, a recipe stage id, a gate id, `system:<id>`.
    case stop(String)
    /// A recipe transition (`guard>mapper`), or a gate's branch (`review.on_approve`).
    case wire(String)
    /// The probes band itself (a probe about the whole story: within, never, expect path).
    case probes
    /// A cast answer already in the story (by index in `when.people`).
    case answer(Int)
}

public struct ScenarioWorkbenchError: Error, LocalizedError, Equatable {
    public var message: String
    public init(_ m: String) { message = m }
    public var errorDescription: String? { message }
}

public final class ScenarioWorkbench {
    // MARK: Bands

    /// A stop on the expected path band.
    public struct Stop: Equatable, Sendable, Identifiable {
        public enum Kind: String, Sendable { case request, intake, stage, gate, system }
        public var id: String
        public var kind: Kind
        public var label: String
        /// The second line: the sample, the intents, the agent, who answers, the write.
        public var sub: String
        /// The path names `expect_path.passes` uses for this stop (Intake's three steps, a stage's id).
        public var passes: [String]
    }

    /// A wire the path band draws (between consecutive stops, a recipe transition, or a gate's branch).
    public struct Wire: Equatable, Sendable, Identifiable {
        public var id: String
        public var from: String
        public var to: String
        /// The transition's condition as written in the recipe (`{output: result, in: [ok, escalate]}`).
        public var when: JSONValue?
        public var says: String?
    }

    /// A probe as the band shows it.
    public struct ProbeChip: Equatable, Sendable, Identifiable {
        public var index: Int
        public var kind: Probe.Kind
        public var label: String
        public var sub: String
        /// The stop it hangs from (nil: the whole story, drawn under the band's middle).
        public var anchor: String?
        public var status: ProbeResult.Status?
        public var id: Int { index }
    }

    /// A cast answer as a data block wired into its gate.
    public struct AnswerChip: Equatable, Sendable, Identifiable {
        public var index: Int
        public var who: String
        public var name: String
        public var gate: String?
        public var answer: String
        public var after: String?
        public var id: Int { index }
    }

    // MARK: State

    public let project: SystemProject
    /// The story: one snapshot undo stack for every gesture, Graph and YAML alike.
    public let undo: SnapshotUndo<Scenario>
    public var scenario: Scenario { undo.value }
    /// What was last saved or opened (nil: a new story).
    public private(set) var saved: Scenario?
    /// The file it was opened from or saved to, relative to the project.
    public private(set) var file: String?
    /// The comment lines on top of the file, kept on save.
    public private(set) var header: [String] = []
    /// The run store the last six results come from (nil: none shown).
    public var store: RunStore?

    // Keyboard path (D44).
    public private(set) var paletteSelection: Int?
    public private(set) var targetSelection: Int?
    public var selectedProbe: Int?

    public init(project: SystemProject, scenario: Scenario, file: String? = nil, header: [String] = [], store: RunStore? = nil) {
        self.project = project
        self.undo = SnapshotUndo(scenario)
        self.file = file; self.header = header; self.store = store
        self.saved = file == nil ? nil : scenario
    }

    /// A new story with the given id: given / when / then spelling, safe on the emulator only until said otherwise.
    public static func new(project: SystemProject, id: ScenarioID, store: RunStore? = nil) -> ScenarioWorkbench {
        let s = Scenario(id: id, safeOn: [.emulator], probes: [], spelling: Scenario.Spelling(given: true, givenList: true, when: true))
        return ScenarioWorkbench(project: project, scenario: s, header: ["# Built on the scenario workbench (Trials T2e)."], store: store)
    }

    /// Opens `rel` (a scenario file of the project). A story written with `expect:` opens with given / when / then.
    public static func open(project: SystemProject, file rel: String, store: RunStore? = nil) throws -> ScenarioWorkbench {
        let path = (project.root as NSString).appendingPathComponent(rel)
        let text = try String(contentsOfFile: path, encoding: .utf8)
        var s = try ScenarioCodec.parse(text, file: rel)
        if s.spelling == nil { s.spelling = Scenario.Spelling(given: true, givenList: true, when: true) }
        if s.probes == nil { s.probes = [] }
        let head = text.split(separator: "\n", omittingEmptySubsequences: false).prefix { $0.hasPrefix("#") }.map(String.init)
        return ScenarioWorkbench(project: project, scenario: s, file: rel, header: head, store: store)
    }

    public var isDirty: Bool { saved != scenario }
    public var probes: [Probe] { scenario.probes ?? [] }
    public var people: [JSONValue] { scenario.extra["people"]?.array ?? [] }

    // MARK: The project's facts the bands read

    var sample: JSONValue? {
        guard case .sample(let id, _) = scenario.request else { return nil }
        return project.file("data/requests/\(id).json")
    }

    /// The recipe the story routes to: the routed_to probe's, else the sample's expected answer, else the traces' use case.
    public var recipe: JSONValue? {
        var id: String?
        if let r = probes.first(where: { $0.kind == .routedTo })?.value["recipe"]?.string { id = String(r.split(separator: "@").first ?? "") }
        id = id ?? sample?["expected"]?["recipe"]?.string
        if id == nil, let uc = scenario.traces?.useCase { id = project.recipes.first { $0["use_case"]?.string == uc }?["recipe"]?.string }
        guard let id else { return nil }
        return project.recipes.first { ($0["recipe"]?.string ?? $0["id"]?.string) == id }
    }

    var recipeId: String? { recipe.flatMap { $0["recipe"]?.string ?? $0["id"]?.string } }

    /// Team people: id → name (team.yaml), for the cast palette and the answer blocks.
    public var team: [(id: String, name: String)] {
        (project.file("team.yaml")?["people"]?.array ?? []).compactMap { p in p["id"]?.string.map { ($0, p["name"]?.string ?? $0) } }
    }
    func name(_ who: String) -> String { team.first { $0.id == who }?.name ?? who }

    /// The intake steps `expect_path.passes` names before a recipe (the emulator's trace names).
    public static let intakeSteps = ["input gate", "intent scoring", "decision"]

    /// The expected path: request → Intake → the recipe's stages → its gates → the systems it writes to.
    public var stops: [Stop] {
        var out: [Stop] = []
        let req: String
        switch scenario.request {
        case .sample(let id, _)?: req = "sample \(id)"
        case .inline?: req = "written request"
        case nil: req = "drop a request"
        }
        out.append(Stop(id: "request", kind: .request, label: "Request", sub: req, passes: []))
        let intents = (sample?["expected"]?["intents_present"]?.array.compactMap(\.string) ?? scenario.traces?.intents ?? []).joined(separator: ", ")
        out.append(Stop(id: "intake", kind: .intake, label: "Intake", sub: intents.isEmpty ? "decision" : intents, passes: Self.intakeSteps))
        guard let r = recipe else { return out }
        let roles = r["roles"]?.object ?? [:]
        for st in r["stages"]?.array ?? [] {
            guard let id = st["id"]?.string else { continue }
            let agent = st["role"]?.string.flatMap { roles[$0]?["agent"]?.string } ?? ""
            out.append(Stop(id: id, kind: .stage, label: id, sub: agent, passes: [id]))
        }
        for g in r["gates"]?.array ?? [] {
            guard let id = g["id"]?.string else { continue }
            let p = people.first { $0["at"]?.string == id }
            let sub = p.map { "\(name($0["who"]?.string ?? "?")): " + ($0["answer"]?.string ?? "?") }
            out.append(Stop(id: id, kind: .gate, label: id, sub: sub ?? "the cast answers", passes: []))
        }
        var systems: [String] = []
        for w in r["writes"]?.array ?? [] { if let s = w["system"]?.string, !systems.contains(s) { systems.append(s) } }
        for s in systems { out.append(Stop(id: "system:\(s)", kind: .system, label: s, sub: "stand-in", passes: [])) }
        return out
    }

    /// The recipe's transitions and each gate's branches, as drop targets for the path probe's wires.
    public var wires: [Wire] {
        guard let r = recipe else { return [] }
        var out: [Wire] = (r["transitions"]?.array ?? []).compactMap { t in
            guard let f = t["from"]?.string, let to = t["to"]?.string else { return nil }
            return Wire(id: t["id"]?.string ?? "\(f)>\(to)", from: f, to: to, when: t["when"], says: t["says"]?.string)
        }
        for g in r["gates"]?.array ?? [] {
            guard let gid = g["id"]?.string else { continue }
            for (k, v) in g.object.sorted(by: { $0.key < $1.key }) where k.hasPrefix("on_") {
                out.append(Wire(id: "\(gid).\(k)", from: gid, to: v.string ?? "", when: nil, says: nil))
            }
        }
        return out
    }

    /// Every drop target in reading order: Given, the stops, the wires, the probes band, the answers (the keyboard
    /// path walks this list).
    public var targets: [ScenarioDropTarget] {
        [.given] + stops.filter { $0.kind != .request }.map { .stop($0.id) } + wires.map { .wire($0.id) } + [.probes]
            + people.indices.map { .answer($0) }
    }

    /// The palette (§ 5.3): the project's samples, written, follow-up, the team, every expectation, wait and fault.
    public var palette: [ScenarioPaletteItem] {
        let samples = project.files.keys.filter { $0.hasPrefix("data/requests/") && $0.hasSuffix(".json") }
            .map { (($0 as NSString).lastPathComponent as NSString).deletingPathExtension }.sorted()
        return samples.map { .sample($0) } + [.written] + samples.prefix(1).map { .followUp($0) } + team.map { .person($0.id) }
            + [.probe(.routedTo), .probe(.asks), .probe(.writes), .probe(.never), .probe(.within), .probe(.expectPath), .probe(.tap),
               .probe(.toPerson), .probe(.refused)]
            + [.wait, .fault(.timeout)]
    }

    // MARK: Strip

    public static func probeTitle(_ k: Probe.Kind) -> String {
        switch k {
        case .routedTo: return "Routed to"
        case .asks: return "Asks"
        case .writes: return "Writes"
        case .never: return "Never"
        case .within: return "Within"
        case .tap: return "Tap"
        case .expectPath: return "Expect path"
        case .toPerson: return "To a person"
        case .refused: return "Refused"
        case .followUp: return "Follow-up"
        }
    }

    /// Given / When / Then in plain words.
    public var strip: (given: String, when: String, then: String) {
        var given: String
        switch scenario.request {
        case .sample(let id, _)?:
            let text = sample?["text"]?.string.map { $0.count > 90 ? String($0.prefix(89)) + "…" : $0 }
            given = "Sample \(id)" + (text.map { ": \($0)" } ?? "")
        case .inline(let v)?: given = "A request you wrote" + (v["text"]?.string.map { ": \($0)" } ?? "")
        case nil: given = "No request yet: drop one from Inputs."
        }
        let more = scenario.extra[ProbeCompiler.givenMoreKey]?.array.count ?? 0
        if more > 0 { given += "; then \(more) follow-up\(more == 1 ? "" : "s") on the same case" }
        var when = ["It runs on the rig"]
        if people.isEmpty { when.append("the cast answers") }
        for p in people {
            let who = p["who"]?.string ?? "?"
            when.append("\(name(who)) answers \(p["answer"]?.string ?? "?")" + (p["at"]?.string.map { " at \($0)" } ?? "")
                        + (p["after"].map { " after \($0.string ?? $0.text)" } ?? ""))
        }
        for f in scenario.extra["faults"]?.array ?? [] { when.append("a \(f["kind"]?.string ?? "?") fault at \(f["at"]?.string ?? "?")") }
        let then = probes.isEmpty ? "No probes yet: drag an expectation onto a block or a wire." : probes.map(Self.sentence).joined(separator: "; ")
        return (given + ".", when.joined(separator: "; ") + ".", then + ".")
    }

    static func list(_ v: JSONValue?) -> [String] { v?.string.map { [$0] } ?? v?.array.compactMap(\.string) ?? [] }

    /// One probe in plain words.
    public static func sentence(_ p: Probe) -> String {
        let v = p.value
        switch p.kind {
        case .routedTo:
            let intents = list(v["intents"] ?? v["intent"]).joined(separator: ", ")
            return "routed to \(v["recipe"]?.string ?? "a recipe")" + (intents.isEmpty ? "" : " for \(intents)")
        case .asks:
            let g = v.string ?? v["gate"]?.string ?? "a gate"
            var s = "asks a person at \(g)"
            if let q = v["queue"]?.string { s += " (queue \(q))" }
            if v["escalated"]?.bool == true { s += ", escalated" }
            if let st = v["after_people"]?["state"]?.string { s += ", then \(st)" }
            return s
        case .writes:
            let n = v["count"]?.double.map { Int($0) }
            return "\(n.map { $0 == 1 ? "one write" : "\($0) writes" } ?? "writes") to \(v["system"]?.string ?? "a system")"
                + (v["after"]?.string.map { " after \($0)" } ?? "") + (v["fields"]?.object.isEmpty == false ? " with \(v["fields"]!.object.count) field(s) checked" : "")
        case .never:
            var parts: [String] = []
            let blocks = list(v.string != nil || v.array.count > 0 ? v : v["blocks"])
            if !blocks.isEmpty { parts.append("never passes \(blocks.joined(separator: ", "))") }
            if v["restricted_to_hosted"]?.bool == true { parts.append("nothing restricted reaches a hosted model") }
            return parts.isEmpty ? "never …" : parts.joined(separator: ", ")
        case .within:
            var parts: [String] = []
            if let s = v["seconds"]?.double { parts.append("\(Probe.flow(.number(s))) s") }
            if let d = v["dollars"]?.double { parts.append("$\(Probe.flow(.number(d)))") }
            if let m = v["model_calls"]?.double { parts.append("\(Int(m)) model call\(m == 1 ? "" : "s")") }
            if let h = v["hosted_calls"]?.double { parts.append("\(Int(h)) hosted") }
            return "within " + (parts.isEmpty ? "budget" : parts.joined(separator: ", "))
        case .expectPath:
            let n = (v.array.isEmpty ? v["passes"]?.array.count : v.array.count) ?? 0
            let w = v["wires"]?.array.count ?? 0
            return "passes \(n) block\(n == 1 ? "" : "s") in order" + (w > 0 ? " over \(w) pinned wire\(w == 1 ? "" : "s")" : "")
        default: return p.text
        }
    }

    // MARK: Bands for the view

    /// The probes band: each probe hung from its stop.
    public var probeChips: [ProbeChip] {
        let last = lastResults()
        let ids = Set(stops.map(\.id))
        return probes.enumerated().map { i, p in
            let v = p.value
            var anchor: String?
            switch p.kind {
            case .routedTo, .toPerson, .refused: anchor = "intake"
            case .asks: anchor = v.string ?? v["gate"]?.string
            case .writes: anchor = v["system"]?.string.map { "system:\($0)" }
            case .never: anchor = Self.list(v.string != nil || !v.array.isEmpty ? v : v["blocks"]).first
            case .tap: anchor = v.string.map { String($0.split(separator: ".").first ?? "") }
            case .followUp: anchor = "request"
            case .within, .expectPath: anchor = nil
            }
            if let a = anchor, !ids.contains(a) { anchor = nil }
            return ProbeChip(index: i, kind: p.kind, label: Self.probeTitle(p.kind).lowercased(), sub: Self.chipSub(p), anchor: anchor,
                             status: last[p.text]?.first ?? nil)
        }
    }

    static func chipSub(_ p: Probe) -> String {
        let v = p.value
        switch p.kind {
        case .routedTo: return v["recipe"]?.string ?? ""
        case .asks: return v.string ?? v["gate"]?.string ?? ""
        case .writes: return [v["system"]?.string, v["count"]?.double.map { "×\(Int($0))" }].compactMap { $0 }.joined(separator: " · ")
        case .never: return sentence(p).replacingOccurrences(of: "never passes ", with: "")
        case .within: return sentence(p).replacingOccurrences(of: "within ", with: "")
        case .expectPath: return sentence(p)
        default: return Probe.flow(v)
        }
    }

    /// The cast answers, as data blocks wired into their gates.
    public var answerChips: [AnswerChip] {
        people.enumerated().map { i, p in
            let who = p["who"]?.string ?? "?"
            return AnswerChip(index: i, who: who, name: name(who), gate: p["at"]?.string, answer: p["answer"]?.string ?? "?",
                              after: p["after"].map { $0.string ?? $0.text })
        }
    }

    // MARK: Drops

    /// Drops `item` on `target`: one named undo step. Returns the probe's index when a probe was added or changed.
    @discardableResult
    public func drop(_ item: ScenarioPaletteItem, on target: ScenarioDropTarget) throws -> Int? {
        switch (item, target) {
        case (.sample(let id), .given):
            guard let s = project.file("data/requests/\(id).json") else { throw ScenarioWorkbenchError("no sample \(id) in data/requests/") }
            undo.apply("Request from sample \(id)") { sc in
                sc.request = .sample(id, overrides: [:])
                let exp = s["expected"]
                var t = sc.traces ?? Traces()
                t.useCase = exp?["use_case"]?.string ?? t.useCase
                t.intents = exp?["intents_present"]?.array.compactMap(\.string) ?? t.intents
                t.source = ScenarioSource(kind: "sample", ref: "data/requests/\(id).json")
                sc.traces = t
                if sc.tags == nil { sc.tags = ["sample"] + (exp?["decision"]?.string.map { [$0] } ?? []) }
            }
            return nil
        case (.written, .given):
            undo.apply("Request you write") { $0.request = .inline(.object(["channel": .string("email"), "sender": .string("someone@example.com"), "text": .string("")])) }
            return nil
        case (.followUp(let id), .given):
            guard scenario.request != nil else { throw ScenarioWorkbenchError("a follow-up joins the first request's case: drop a request first") }
            undo.apply("Follow-up request \(id)") { sc in
                var more = sc.extra[ProbeCompiler.givenMoreKey]?.array ?? []
                more.append(.object(["request": .object(["sample": .string(id)]), "after": .string("1h")]))
                sc.extra[ProbeCompiler.givenMoreKey] = .array(more)
            }
            return nil
        case (.person(let who), .stop(let gate)):
            guard stops.first(where: { $0.id == gate })?.kind == .gate else { throw ScenarioWorkbenchError("\(name(who)) answers at a gate: drop them on one") }
            guard team.contains(where: { $0.id == who }) else { throw ScenarioWorkbenchError("\(who) is not in team.yaml") }
            let answer = Self.castAnswer(project, who: who) ?? "approve"
            undo.apply("\(name(who)) answers at \(gate)") { sc in
                var a = sc.extra["people"]?.array ?? []
                a.append(.object(["who": .string(who), "at": .string(gate), "answer": .string(answer)]))
                sc.extra["people"] = .array(a)
            }
            return nil
        case (.wait, .answer(let i)):
            guard people.indices.contains(i) else { throw ScenarioWorkbenchError("no answer \(i)") }
            try setPerson(i, "after", "2h")
            return nil
        case (.fault(let k), .stop(let at)):
            undo.apply("Inject \(k.rawValue) at \(at)") { sc in
                var a = sc.extra["faults"]?.array ?? []
                a.append(.object(["at": .string(at), "kind": .string(k.rawValue)]))
                sc.extra["faults"] = .array(a)
            }
            return nil
        case (.probe(.expectPath), .wire(let wid)):
            return try pinWire(wid)
        case (.probe(let k), _):
            let value = try probeValue(k, on: target)
            let i = probes.count
            undo.apply("Add probe \(k.rawValue)") { sc in sc.probes = (sc.probes ?? []) + [Probe(kind: k, value: value)] }
            selectedProbe = i
            return i
        default:
            throw ScenarioWorkbenchError("\(item.title) cannot go there")
        }
    }

    /// What a probe reads where it lands (the inspector then fills the rest).
    func probeValue(_ k: Probe.Kind, on target: ScenarioDropTarget) throws -> JSONValue {
        let stop: Stop? = { if case .stop(let id) = target { return stops.first { $0.id == id } }; return nil }()
        switch k {
        case .routedTo:
            guard stop?.kind == .intake || stop?.kind == .stage else { throw ScenarioWorkbenchError("routed to hangs from Intake (or a recipe stage)") }
            var o: [String: JSONValue] = [:]
            let intents = sample?["expected"]?["intents_present"]?.array.compactMap(\.string) ?? scenario.traces?.intents ?? []
            if !intents.isEmpty { o["intents"] = .array(intents.map { .string($0) }) }
            if let r = recipe, let id = recipeId { o["recipe"] = .string(id + (r["version"]?.double.map { "@\(Int($0))" } ?? "")) }
            return .object(o)
        case .asks:
            guard let s = stop, s.kind == .gate else { throw ScenarioWorkbenchError("asks hangs from a gate") }
            return .object(["gate": .string(s.id)])
        case .writes:
            guard let s = stop, s.kind == .system else { throw ScenarioWorkbenchError("writes hangs from a system (a stand-in)") }
            let system = String(s.id.dropFirst("system:".count))
            var o: [String: JSONValue] = ["system": .string(system), "count": .number(1)]
            if let w = recipe?["writes"]?.array.first(where: { $0["system"]?.string == system }), let wid = w["id"]?.string,
               let g = recipe?["gates"]?.array.first(where: { g in g.object.contains { $0.key.hasPrefix("on_") && $0.value.string == wid } }),
               let gid = g["id"]?.string, let branch = g.object.first(where: { $0.key.hasPrefix("on_") && $0.value.string == wid })?.key {
                o["after"] = .string("\(gid).\(branch)")
            }
            return .object(o)
        case .never:
            if let s = stop, s.kind == .stage { return .object(["blocks": .array([.string(s.id)])]) }
            guard target == .probes else { throw ScenarioWorkbenchError("never hangs from a recipe block, or the probes band") }
            return .object([:])
        case .within, .expectPath:
            guard target == .probes else { throw ScenarioWorkbenchError("\(Self.probeTitle(k).lowercased()) is about the whole story: drop it on the probes band") }
            if k == .within { return .object([:]) }
            return .object(["passes": .array(stops.flatMap(\.passes).map { .string($0) })])
        case .tap:
            guard let s = stop, s.kind == .stage else { throw ScenarioWorkbenchError("a tap reads a recipe block's output") }
            return .string("\(s.id).output")
        case .toPerson, .refused:
            guard stop?.kind == .intake else { throw ScenarioWorkbenchError("\(Self.probeTitle(k).lowercased()) hangs from Intake") }
            let intents = sample?["expected"]?["intents_present"]?.array.compactMap(\.string) ?? []
            return .object(intents.isEmpty ? [:] : ["intents": .array(intents.map { .string($0) })])
        case .followUp:
            throw ScenarioWorkbenchError("a follow-up probe comes with a follow-up request")
        }
    }

    /// An expect-path probe dropped on a wire pins it: the transition (with the recipe's own condition) or the gate's
    /// branch joins the path probe's `wires` (made on the band if there is none yet).
    func pinWire(_ wid: String) throws -> Int {
        guard let w = wires.first(where: { $0.id == wid }) else { throw ScenarioWorkbenchError("no wire \(wid)") }
        let entry: JSONValue
        if wid.contains(".on_") { entry = .object(["id": .string(wid)]) } else {
            var o: [String: JSONValue] = ["from": .string(w.from), "to": .string(w.to)]
            if let c = w.when { o["when"] = c }
            entry = .object(o)
        }
        let at = probes.firstIndex { $0.kind == .expectPath }
        let base = try at.map { probes[$0].value } ?? probeValue(.expectPath, on: .probes)
        var o = base.object
        if case .array(let a) = base { o = ["passes": .array(a)] }
        var ws = o["wires"]?.array ?? []
        guard !ws.contains(entry) else { return at ?? probes.count }
        ws.append(entry); o["wires"] = .array(ws)
        let i = at ?? probes.count
        undo.apply("Pin wire \(wid)") { sc in
            var ps = sc.probes ?? []
            if at != nil { ps[i].value = .object(o) } else { ps.append(Probe(kind: .expectPath, value: .object(o))) }
            sc.probes = ps
        }
        selectedProbe = i
        return i
    }

    /// The answer the person's first cast rule gives (what they would say anyway), as the drop's default.
    static func castAnswer(_ p: SystemProject, who: String) -> String? {
        let (cast, _) = Cast.load(p)
        return cast.member(who)?.rules.first?.answer
    }

    // MARK: Inspector

    /// The selected probe's fields, as rows (`steps.matcher.mode = mock`), for the inspector and VoiceOver.
    public struct Inspector: Equatable, Sendable {
        public var index: Int
        public var kind: Probe.Kind
        public var title: String
        public var rows: [(key: String, value: String)]
        /// The probe as YAML, live.
        public var yaml: String
        /// The last six stored results, newest first (nil: the probe did not exist yet in that run).
        public var lastSix: [ProbeResult.Status?]
        /// For `writes`: the systems a write can go to, and the events it can come after.
        public var systems: [String]
        public var afterEvents: [String]
        public static func == (a: Inspector, b: Inspector) -> Bool {
            a.index == b.index && a.kind == b.kind && a.title == b.title && a.yaml == b.yaml && a.lastSix == b.lastSix
                && a.rows.map { "\($0.key)=\($0.value)" } == b.rows.map { "\($0.key)=\($0.value)" } && a.systems == b.systems && a.afterEvents == b.afterEvents
        }
    }

    public func inspector(_ i: Int? = nil) -> Inspector? {
        guard let i = i ?? selectedProbe, probes.indices.contains(i) else { return nil }
        let p = probes[i]
        var rows: [(String, String)] = []
        func walk(_ v: JSONValue, _ path: String) {
            if case .object(let o) = v, !o.isEmpty {
                for k in o.keys.sorted() { walk(o[k]!, path.isEmpty ? k : path + "." + k) }
            } else { rows.append((path.isEmpty ? p.kind.rawValue : path, Probe.flow(v))) }
        }
        walk(p.value, "")
        let systems = (recipe?["writes"]?.array ?? []).compactMap { $0["system"]?.string }
        let after = wires.filter { $0.id.contains(".on_") }.map(\.id)
        return Inspector(index: i, kind: p.kind, title: Self.sentence(p), rows: rows, yaml: ProjectYAML.dump(.array([p.json])),
                         lastSix: lastSix(p), systems: Array(NSOrderedSet(array: systems)) as? [String] ?? systems, afterEvents: after)
    }

    /// Text typed into a field: a number, true/false, null, `[a, b]`, else text.
    public static func value(_ text: String) -> JSONValue {
        let t = text.trimmingCharacters(in: .whitespaces)
        if t == "true" { return .bool(true) }
        if t == "false" { return .bool(false) }
        if t == "null" { return .null }
        if let n = Double(t), !t.isEmpty, t.first != "+" { return .number(n) }
        if t.hasPrefix("["), t.hasSuffix("]") {
            let inner = t.dropFirst().dropLast().trimmingCharacters(in: .whitespaces)
            return .array(inner.isEmpty ? [] : inner.split(separator: ",").map { value(String($0)) })
        }
        if t.count >= 2, t.hasPrefix("\""), t.hasSuffix("\"") { return .string(String(t.dropFirst().dropLast())) }
        return .string(t)
    }

    static func setting(_ v: JSONValue, _ path: [String], _ new: JSONValue?) -> JSONValue {
        guard let k = path.first else { return new ?? .null }
        var o = v.object
        if path.count == 1 { o[k] = new } else {
            let child = setting(o[k] ?? .object([:]), Array(path.dropFirst()), new)
            o[k] = child.object.isEmpty && new == nil ? nil : child
        }
        return .object(o)
    }

    /// Sets a field of probe `i` by path (`steps.matcher.mode`) from typed text; an empty text removes it.
    public func setField(_ i: Int, _ path: String, _ text: String) throws {
        guard probes.indices.contains(i) else { throw ScenarioWorkbenchError("no probe \(i)") }
        let parts = path.split(separator: ".").map(String.init)
        guard !parts.isEmpty else { throw ScenarioWorkbenchError("a field needs a name") }
        var base = probes[i].value
        if case .string(let g) = base, probes[i].kind == .asks { base = .object(["gate": .string(g)]) }
        let new = text.trimmingCharacters(in: .whitespaces).isEmpty ? nil : Self.value(text)
        let v = Self.setting(base, parts, new)
        undo.apply("Set \(probes[i].kind.rawValue) \(path)") { sc in sc.probes![i].value = v }
        selectedProbe = i
    }

    /// A `writes` field matcher (§ 5.3): equals, mentions, after an event, count.
    public enum Matcher: String, CaseIterable, Sendable { case equals, mentions, after, count }

    public func setMatcher(_ i: Int, field: String, _ m: Matcher, _ value: String) throws {
        guard probes.indices.contains(i), probes[i].kind == .writes else { throw ScenarioWorkbenchError("field matchers are for writes") }
        switch m {
        case .equals: try setField(i, "fields.\(field)", "\"= \(value)\"")
        case .mentions: try setField(i, "fields.\(field)", "\"mentions \(value)\"")
        case .after: try setField(i, "after", value)
        case .count: try setField(i, "count", value)
        }
    }

    /// Sets a cast answer's field (`answer`, `note`, `after`, `at`); empty removes it.
    public func setPerson(_ i: Int, _ key: String, _ text: String) throws {
        guard people.indices.contains(i) else { throw ScenarioWorkbenchError("no answer \(i)") }
        if key == "answer", !(ScriptedAnswer.answers + [ScriptedAnswer.noAnswer]).contains(text) {
            throw ScenarioWorkbenchError("an answer is one of " + (ScriptedAnswer.answers + [ScriptedAnswer.noAnswer]).joined(separator: ", "))
        }
        let t = text.trimmingCharacters(in: .whitespaces)
        undo.apply("Set \(key) for \(name(people[i]["who"]?.string ?? "?"))") { sc in
            var a = sc.extra["people"]!.array
            var o = a[i].object
            o[key] = t.isEmpty ? nil : .string(t)
            a[i] = .object(o)
            sc.extra["people"] = .array(a)
        }
    }

    /// The story's header fields: id, code, title, tags (`[a, b]`), safe_on (`[emulator, staging]`).
    public func setHeader(_ key: String, _ text: String) throws {
        let t = text.trimmingCharacters(in: .whitespaces)
        switch key {
        case "id":
            guard !t.isEmpty, t.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) else { throw ScenarioWorkbenchError("an id is letters, digits and dashes") }
            undo.apply("Rename the story") { $0.id = t }
        case "title": undo.apply("Set the title") { $0.title = t.isEmpty ? nil : t }
        case "code": undo.apply("Set the code") { $0.extra["code"] = t.isEmpty ? nil : .string(t) }
        case "tags": undo.apply("Set the tags") { $0.tags = Self.list(Self.value(t)) }
        case "safe_on":
            let kinds = try Self.list(Self.value(t)).map { k -> TargetKind in
                guard let x = TargetKind(rawValue: k) else { throw ScenarioWorkbenchError("safe_on takes emulator, staging, customer") }
                return x
            }
            undo.apply("Set where it is safe") { $0.safeOn = kinds }
        default: throw ScenarioWorkbenchError("\(key) is not a header field (id, code, title, tags, safe_on)")
        }
    }

    public func removeProbe(_ i: Int) {
        guard probes.indices.contains(i) else { return }
        undo.apply("Remove probe \(probes[i].kind.rawValue)") { $0.probes!.remove(at: i) }
        selectedProbe = probes.isEmpty ? nil : min(i, probes.count - 1)
    }

    public func moveProbe(_ i: Int, by d: Int) {
        let j = i + d
        guard probes.indices.contains(i), probes.indices.contains(j) else { return }
        undo.apply("Move probe \(probes[i].kind.rawValue)") { $0.probes!.swapAt(i, j) }
        selectedProbe = j
    }

    public func removeAnswer(_ i: Int) {
        guard people.indices.contains(i) else { return }
        undo.apply("Remove \(name(people[i]["who"]?.string ?? "?"))'s answer") { sc in
            var a = sc.extra["people"]!.array; a.remove(at: i)
            sc.extra["people"] = a.isEmpty ? nil : .array(a)
        }
    }

    // MARK: Keyboard (D44)

    /// Every gesture without a pointer: pick a palette item, pick a target, place it; move, delete, undo, redo.
    public enum Key: Equatable, Sendable {
        case palette(Int), target(Int), place, nextTarget, previousTarget, selectProbe(Int), moveUp, moveDown, delete, undo, redo
    }

    @discardableResult
    public func perform(_ k: Key) throws -> Int? {
        switch k {
        case .palette(let i):
            guard palette.indices.contains(i) else { throw ScenarioWorkbenchError("no palette item \(i)") }
            paletteSelection = i
        case .target(let i):
            guard targets.indices.contains(i) else { throw ScenarioWorkbenchError("no target \(i)") }
            targetSelection = i
        case .nextTarget: targetSelection = min((targetSelection ?? -1) + 1, targets.count - 1)
        case .previousTarget: targetSelection = max((targetSelection ?? 1) - 1, 0)
        case .place:
            guard let p = paletteSelection, let t = targetSelection, palette.indices.contains(p), targets.indices.contains(t) else {
                throw ScenarioWorkbenchError("pick a palette item and a target first")
            }
            return try drop(palette[p], on: targets[t])
        case .selectProbe(let i): selectedProbe = probes.indices.contains(i) ? i : nil
        case .moveUp: if let i = selectedProbe { moveProbe(i, by: -1) }
        case .moveDown: if let i = selectedProbe { moveProbe(i, by: 1) }
        case .delete: if let i = selectedProbe { removeProbe(i) }
        case .undo: undo.undo()
        case .redo: undo.redo()
        }
        return nil
    }

    /// Index of a palette item / target (the keyboard path's lookups, and the page's).
    public func paletteIndex(_ item: ScenarioPaletteItem) -> Int? { palette.firstIndex(of: item) }
    public func targetIndex(_ t: ScenarioDropTarget) -> Int? { targets.firstIndex(of: t) }

    // MARK: Graph | YAML

    /// The story as its file says it (without the header comment).
    public var yaml: String { ScenarioCodec.yaml(scenario) }

    /// The YAML view's text applied: one undo step named "Edit YAML"; text that does not read changes nothing.
    public func applyYAML(_ text: String) throws {
        var s = try ScenarioCodec.parse(text)
        if s.spelling == nil { s.spelling = Scenario.Spelling(given: true, givenList: true, when: true) }
        if s.probes == nil { s.probes = [] }
        undo.set("Edit YAML", to: s)
    }

    // MARK: Results

    /// probe text → its status in each of the last six stored runs, newest first.
    func lastResults() -> [String: [ProbeResult.Status?]] {
        guard let store else { return [:] }
        var out: [String: [ProbeResult.Status?]] = [:]
        let runs = store.numbers().suffix(6).reversed().compactMap { try? store.load($0, evidence: false) }
        for p in probes {
            out[p.text] = runs.map { r in r.scenario(scenario.id)?.probes?.first { $0.probe == p.text }?.status }
        }
        return out
    }

    public func lastSix(_ p: Probe) -> [ProbeResult.Status?] { lastResults()[p.text] ?? [] }

    /// Runs the story as it is now, all-mock on a fresh emulator (nothing stored).
    public func run() throws -> ScenarioRun {
        let s = try ScenarioCodec.parse(yaml)
        return ScenarioRunner(project: project, parallel: false).run(s)
    }

    // MARK: Save

    /// Writes `trials/scenarios/<id>.yaml` (or the file it was opened from), header comment kept. A reference refuses.
    /// The text written must read back as the same story, or nothing is written.
    @discardableResult
    public func save() throws -> String {
        guard !project.readOnly else { throw ScenarioWorkbenchError("read-only reference: make your own copy") }
        let rel = file ?? "trials/scenarios/\(scenario.id).yaml"
        let text = (header.isEmpty ? "" : header.joined(separator: "\n") + "\n") + yaml
        let back = try ScenarioCodec.parse(text, file: rel)
        guard ScenarioCodec.encode(back) == ScenarioCodec.encode(scenario) else { throw ScenarioWorkbenchError("the story would not read back the same: not saved") }
        let path = (project.root as NSString).appendingPathComponent(rel)
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try text.write(toFile: path, atomically: true, encoding: .utf8)
        file = rel; saved = scenario
        return rel
    }

    public func revert() { if let s = saved { undo.set("Revert", to: s) } }
}

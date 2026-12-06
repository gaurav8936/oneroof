import Foundation

// LAB-2705 · Trials T2a · The rig (D72; design 08_trials § 3, § 5.2, § 16): `trials/rig.yaml`, what surrounds the system
// map. The structure (places and wires) is F7's locked system map (D63); the rig file holds only what sits around it
// and the pins it was stitched against, so it cannot become a second graph that drifts from the project:
//
//   places       the parts of the system at the versions the rig was pulled at: the contract (use cases, intents),
//                the recipes (id, file, version, use case), the model slots (agent, model, the package's pin, how
//                it is mocked, what a miss does, the map blocks it plays) and the package (name, version)
//   sources      where requests come from (the sample requests)
//   cast         the cast file and who plays which gates
//   stand_ins    the outside systems a scenario expects writes to (recorded, never really written; Trials T0i)
//   clock        virtual by default; `start` (people's time starts here) and `today` (the calendar date a part reads,
//                e.g. a document rule's `max_age_days`; nil = the real date)
//   invariants   I1–I7 on or off
//
// The file is JSON inside `.yaml` (D69), written in the exporter's style (`json.dumps(indent=2, ensure_ascii=False)`),
// so `tools/export-reference.py` writes the same bytes. **Pull in from the project** (`Rig.pull`, `roof trials rig
// --pull`) builds it from the project files; the runner reads `clock` and `invariants`.

public struct Rig: Equatable, Sendable {
    public struct Contract: Equatable, Sendable {
        public init(file: String, useCases: [String], intents: [String]) { self.file = file; self.useCases = useCases; self.intents = intents }
        public var file: String
        public var useCases: [String]
        public var intents: [String]
    }
    public struct RecipePlace: Equatable, Sendable {
        public init(id: String, file: String, version: Int?, useCase: String?) { self.id = id; self.file = file; self.version = version; self.useCase = useCase }
        public var id: String
        public var file: String
        public var version: Int?
        public var useCase: String?
    }
    public struct ModelSlot: Equatable, Sendable {
        public init(agent: String, model: String?, pin: String?, mock: String?, onMissing: String?, noRecordings: String?, plays: [String]) { self.agent = agent; self.model = model; self.pin = pin; self.mock = mock; self.onMissing = onMissing; self.noRecordings = noRecordings; self.plays = plays }
        public var agent: String
        public var model: String?
        /// The package's pin for the model (`package/manifest.yaml` `models:`); nil = not pinned.
        public var pin: String?
        /// The recordings file (`emulator.mock`, relative to `data/`); nil = no mock.
        public var mock: String?
        public var onMissing: String?
        /// `emulator.no_recordings`: a declared gap (I5).
        public var noRecordings: String?
        /// System-map ids of the blocks it plays (`<recipe>/<block>`, `intake.refinement`).
        public var plays: [String]
    }
    public struct Package: Equatable, Sendable {
        public init(file: String, name: String?, version: String?) { self.file = file; self.name = name; self.version = version }
        public var file: String
        public var name: String?
        public var version: String?
    }
    public struct Places: Equatable, Sendable {
        public init(contract: Contract?, recipes: [RecipePlace], modelSlots: [ModelSlot], package: Package?) { self.contract = contract; self.recipes = recipes; self.modelSlots = modelSlots; self.package = package }
        public var contract: Contract?
        public var recipes: [RecipePlace]
        public var modelSlots: [ModelSlot]
        public var package: Package?
    }
    public struct Source: Equatable, Sendable {
        public init(id: String, kind: String, from: String?, requests: [String]) { self.id = id; self.kind = kind; self.from = from; self.requests = requests }
        public var id: String
        public var kind: String
        public var from: String?
        public var requests: [String]
    }
    public struct CastBinding: Equatable, Sendable {
        public init(who: String, plays: [String]?) { self.who = who; self.plays = plays }
        public var who: String
        /// nil = any gate.
        public var plays: [String]?
    }
    public struct CastPlace: Equatable, Sendable {
        public init(file: String, people: [CastBinding]) { self.file = file; self.people = people }
        public var file: String
        public var people: [CastBinding]
    }
    public struct StandIn: Equatable, Sendable {
        public init(system: String, records: String, namedBy: [String]) { self.system = system; self.records = records; self.namedBy = namedBy }
        public var system: String
        /// What the stand-in does: `writes` (records every write; nothing leaves the run).
        public var records: String
        /// The files that name it (a scenario's `writes` probe, a recipe's write block).
        public var namedBy: [String]
    }
    public struct Clock: Equatable, Sendable {
        public init(mode: String, start: String?, today: String?) { self.mode = mode; self.start = start; self.today = today }
        /// `virtual` (people's time costs no wall time) or `wall`.
        public var mode: String
        public var start: String?
        /// `YYYY-MM-DD`: the date a part reads as today.
        public var today: String?

        public static let defaultStart = "2015-01-01T00:00:00Z"
        public var startDate: Date? { start.flatMap { ISO8601DateFormatter().date(from: $0) } }
        /// `today` at 00:00 UTC.
        public var todayDate: Date? { today.flatMap(Rig.day) }
    }

    public static let file = "trials/rig.yaml"
    public static let format = 1
    public static let invariantIds = ["I1", "I2", "I3", "I4", "I5", "I6", "I7"]

    public var system: String?
    public var places: Places
    public var sources: [Source]
    public var cast: CastPlace?
    public var standIns: [StandIn]
    public var clock: Clock
    /// Invariant id → on. A missing id is on.
    public var invariants: [String: Bool]
    /// Keys this version does not know, kept as written (written back after the known ones, in file order).
    public var extra: [(String, JSONValue)] = []

    public init(system: String? = nil, places: Places = Places(contract: nil, recipes: [], modelSlots: [], package: nil), sources: [Source] = [],
                cast: CastPlace? = nil, standIns: [StandIn] = [], clock: Clock = Clock(mode: "virtual", start: Clock.defaultStart, today: nil),
                invariants: [String: Bool] = Dictionary(uniqueKeysWithValues: Rig.invariantIds.map { ($0, true) })) {
        self.system = system; self.places = places; self.sources = sources; self.cast = cast; self.standIns = standIns
        self.clock = clock; self.invariants = invariants
    }

    public static func == (a: Rig, b: Rig) -> Bool {
        a.system == b.system && a.places == b.places && a.sources == b.sources && a.cast == b.cast && a.standIns == b.standIns
            && a.clock == b.clock && a.invariants == b.invariants && a.extra.map(\.0) == b.extra.map(\.0) && a.extra.map(\.1) == b.extra.map(\.1)
    }

    /// Is this invariant on (absent = on)?
    public func isOn(_ invariant: String) -> Bool { invariants[invariant] ?? true }

    static func day(_ s: String) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "UTC"); f.dateFormat = "yyyy-MM-dd"
        guard s.count == 10, let d = f.date(from: s) else { return nil }
        return d
    }

    // MARK: Load

    /// LAB-2690 Q2 (owner, 5 Dec · D95): scripted stand-ins for a builder crew's agents, so One Roof's own builder
    /// recipes can be put through Trials without starting a paid agent. `builder: {roles: {<role>: <command>},
    /// finish_lines: {<recipe>: <command>}}`; a command is a path (relative to the project) or an argv list, run on the
    /// plug-in slot contract (one JSON request on stdin, one JSON answer on stdout). A role stand-in answers
    /// `{result, outputs…, verdict}`; a finish-line stand-in answers `{verdict: PASS|FAIL, reasons}` (a recorded verdict).
    public struct BuilderStandIns: Equatable, Sendable {
        public var roles: [String: [String]] = [:]
        public var finishLines: [String: [String]] = [:]
        public var isEmpty: Bool { roles.isEmpty && finishLines.isEmpty }
    }

    /// D95: the rig's builder stand-ins (kept with the keys this version reads as extra), nil when it declares none.
    public var builder: BuilderStandIns? {
        guard let v = extra.first(where: { $0.0 == "builder" })?.1 else { return nil }
        func argv(_ x: JSONValue) -> [String]? {
            if let s = x.string { let a = s.split(separator: " ").map(String.init); return a.isEmpty ? nil : a }
            let a = x.array.compactMap(\.string); return a.isEmpty ? nil : a
        }
        var b = BuilderStandIns()
        for (k, x) in v["roles"]?.object ?? [:] { if let a = argv(x) { b.roles[k] = a } }
        for (k, x) in v["finish_lines"]?.object ?? [:] { if let a = argv(x) { b.finishLines[k] = a } }
        return b.isEmpty ? nil : b
    }

    /// The project's rig (`trials/rig.yaml`), nil when it has none or it does not read.
    public static func load(_ p: SystemProject) -> Rig? {
        guard let v = p.files[file] ?? p.files["trials/rig.yml"] ?? p.files["trials/rig.json"] else { return nil }
        return try? RigCodec.decode(v)
    }
}

// MARK: - Codec

/// `trials/rig.yaml` ⇄ `Rig`. Decoding refuses what is wrong with one line per problem; encoding writes the keys in a
/// fixed order in the exporter's JSON style, so an unchanged rig comes back byte for byte.
public enum RigCodec {
    public struct Problem: Error, LocalizedError, Equatable {
        public var messages: [String]
        public var errorDescription: String? { messages.joined(separator: "; ") }
    }

    static let known = ["rig", "system", "places", "sources", "cast", "stand_ins", "clock", "invariants"]

    public static func decode(text: String) throws -> Rig {
        try decode(try ProjectYAML.parse(text))
    }

    public static func decode(_ v: JSONValue) throws -> Rig {
        guard case .object(let o) = v else { throw Problem(messages: ["the rig is an object (JSON in .yaml, D69)"]) }
        var bad: [String] = []
        if let f = o["rig"], f.double.map({ Int($0) }) != Rig.format { bad.append("rig: format \(f.text) is not \(Rig.format)") }
        func strings(_ v: JSONValue?) -> [String] { v?.array.compactMap(\.string) ?? [] }
        func int(_ v: JSONValue?) -> Int? { v?.double.map { Int($0) } }
        func str(_ v: JSONValue?) -> String? { v?.string }

        var rig = Rig()
        rig.system = str(o["system"])
        let pl = o["places"] ?? .object([:])
        if let c = pl["contract"], c != .null {
            rig.places.contract = Rig.Contract(file: str(c["file"]) ?? "intake/contract.json", useCases: strings(c["use_cases"]), intents: strings(c["intents"]))
        }
        rig.places.recipes = (pl["recipes"]?.array ?? []).enumerated().compactMap { i, r in
            guard let id = str(r["id"]), let file = str(r["file"]) else { bad.append("places.recipes[\(i)]: needs id and file"); return nil }
            return Rig.RecipePlace(id: id, file: file, version: int(r["version"]), useCase: str(r["use_case"]))
        }
        rig.places.modelSlots = (pl["model_slots"]?.array ?? []).enumerated().compactMap { i, m in
            guard let a = str(m["agent"]) else { bad.append("places.model_slots[\(i)]: needs agent"); return nil }
            return Rig.ModelSlot(agent: a, model: str(m["model"]), pin: str(m["pin"]), mock: str(m["mock"]), onMissing: str(m["on_missing"]),
                                 noRecordings: str(m["no_recordings"]), plays: strings(m["plays"]))
        }
        if let p = pl["package"], p != .null {
            rig.places.package = Rig.Package(file: str(p["file"]) ?? "package/manifest.yaml", name: str(p["name"]), version: str(p["version"]))
        }
        rig.sources = (o["sources"]?.array ?? []).enumerated().compactMap { i, s in
            guard let id = str(s["id"]) else { bad.append("sources[\(i)]: needs id"); return nil }
            return Rig.Source(id: id, kind: str(s["kind"]) ?? "samples", from: str(s["from"]), requests: strings(s["requests"]))
        }
        if let c = o["cast"], c != .null {
            rig.cast = Rig.CastPlace(file: str(c["file"]) ?? Cast.file, people: (c["people"]?.array ?? []).enumerated().compactMap { i, p in
                guard let who = str(p["who"]) else { bad.append("cast.people[\(i)]: needs who"); return nil }
                return Rig.CastBinding(who: who, plays: p["plays"].flatMap { $0 == .null ? nil : ($0.string.map { [$0] } ?? $0.array.compactMap(\.string)) })
            })
        }
        rig.standIns = (o["stand_ins"]?.array ?? []).enumerated().compactMap { i, s in
            guard let sys = str(s["system"]) else { bad.append("stand_ins[\(i)]: needs system"); return nil }
            return Rig.StandIn(system: sys, records: str(s["records"]) ?? "writes", namedBy: strings(s["named_by"]))
        }
        let c = o["clock"] ?? .object([:])
        rig.clock = Rig.Clock(mode: str(c["mode"]) ?? "virtual", start: c["start"] == nil ? Rig.Clock.defaultStart : str(c["start"]), today: str(c["today"]))
        if !["virtual", "wall"].contains(rig.clock.mode) { bad.append("clock.mode \(rig.clock.mode) is not virtual or wall") }
        if let s = rig.clock.start, rig.clock.startDate == nil { bad.append("clock.start \(s) is not an ISO 8601 time (2015-01-01T00:00:00Z)") }
        if let t = rig.clock.today, rig.clock.todayDate == nil { bad.append("clock.today \(t) is not a date (YYYY-MM-DD)") }
        if case .object(let inv)? = o["invariants"] {
            var m: [String: Bool] = [:]
            for (k, v) in inv {
                guard Rig.invariantIds.contains(k) else { bad.append("invariants.\(k) is not one of " + Rig.invariantIds.joined(separator: ", ")); continue }
                guard case .bool(let b) = v else { bad.append("invariants.\(k) is true or false"); continue }
                m[k] = b
            }
            rig.invariants = m
        } else if o["invariants"] != nil, o["invariants"] != .null {
            bad.append("invariants is a map of I1–I7 to true or false")
        }
        rig.extra = o.keys.filter { !known.contains($0) }.sorted().map { ($0, o[$0]!) }
        if !bad.isEmpty { throw Problem(messages: bad) }
        return rig
    }

    // MARK: Encode

    /// The rig as an ordered tree: known keys in a fixed order, optional keys only when set.
    public static func node(_ r: Rig) -> DocNode {
        func s(_ x: String) -> DocNode { .string(x) }
        func opt(_ e: inout [DocEntry], _ k: String, _ v: String?) { if let v { e.append(DocEntry(k, s(v))) } }
        func strs(_ xs: [String]) -> DocNode { .list(xs.map(s)) }
        var top: [DocEntry] = [DocEntry("rig", .scalar(.number(Double(Rig.format))))]
        opt(&top, "system", r.system)
        var places: [DocEntry] = []
        if let c = r.places.contract {
            places.append(DocEntry("contract", .map([DocEntry("file", s(c.file)), DocEntry("use_cases", strs(c.useCases)), DocEntry("intents", strs(c.intents))])))
        }
        places.append(DocEntry("recipes", .list(r.places.recipes.map { x in
            var e = [DocEntry("id", s(x.id)), DocEntry("file", s(x.file))]
            if let v = x.version { e.append(DocEntry("version", .scalar(.number(Double(v))))) }
            opt(&e, "use_case", x.useCase)
            return .map(e)
        })))
        places.append(DocEntry("model_slots", .list(r.places.modelSlots.map { m in
            var e = [DocEntry("agent", s(m.agent))]
            opt(&e, "model", m.model)
            e.append(DocEntry("pin", m.pin.map(s) ?? .scalar(.null)))
            opt(&e, "mock", m.mock); opt(&e, "on_missing", m.onMissing); opt(&e, "no_recordings", m.noRecordings)
            e.append(DocEntry("plays", strs(m.plays)))
            return .map(e)
        })))
        if let p = r.places.package {
            var e = [DocEntry("file", s(p.file))]
            opt(&e, "name", p.name); opt(&e, "version", p.version)
            places.append(DocEntry("package", .map(e)))
        }
        top.append(DocEntry("places", .map(places)))
        top.append(DocEntry("sources", .list(r.sources.map { x in
            var e = [DocEntry("id", s(x.id)), DocEntry("kind", s(x.kind))]
            opt(&e, "from", x.from)
            e.append(DocEntry("requests", strs(x.requests)))
            return .map(e)
        })))
        if let c = r.cast {
            top.append(DocEntry("cast", .map([DocEntry("file", s(c.file)), DocEntry("people", .list(c.people.map { b in
                .map([DocEntry("who", s(b.who)), DocEntry("plays", b.plays.map(strs) ?? .scalar(.null))])
            }))])))
        }
        top.append(DocEntry("stand_ins", .list(r.standIns.map { x in
            .map([DocEntry("system", s(x.system)), DocEntry("records", s(x.records)), DocEntry("named_by", strs(x.namedBy))])
        })))
        var clock = [DocEntry("mode", s(r.clock.mode))]
        clock.append(DocEntry("start", r.clock.start.map(s) ?? .scalar(.null)))
        clock.append(DocEntry("today", r.clock.today.map(s) ?? .scalar(.null)))
        top.append(DocEntry("clock", .map(clock)))
        top.append(DocEntry("invariants", .map(Rig.invariantIds.filter { r.invariants[$0] != nil }.map { DocEntry($0, .scalar(.bool(r.invariants[$0]!))) })))
        for (k, v) in r.extra { top.append(DocEntry(k, DocNode.from(v))) }
        return .map(top)
    }

    /// The file's text: JSON, two-space indent, one newline at the end (the exporter's `write_json`).
    public static func encode(_ r: Rig) -> String { DocFile(root: node(r), syntax: .json(indent: 2)).text }
}

// MARK: - Pull in from the project

public extension Rig {
    /// **Pull in from the project:** the rig the project's files describe, places at their current versions. Kept in
    /// step with `tools/reference_scenarios.py` `rig_json`, which writes the same file for a reference at export.
    static func pull(_ p: SystemProject) -> Rig {
        var rig = Rig()
        rig.system = p.system["id"]?.string

        // The contract: its use cases and intents, by id.
        if let c = p.files["intake/contract.json"] {
            rig.places.contract = Contract(file: "intake/contract.json", useCases: (c["use_cases"]?.array ?? []).compactMap { $0["id"]?.string },
                                           intents: (c["intents"]?.array ?? []).compactMap { $0["id"]?.string })
        }
        // Recipes: every recipe file (not its layout or notes sidecars), in file order.
        var recipeFiles: [(path: String, value: JSONValue)] = []
        for (path, v) in p.folder("recipes") where !path.hasSuffix(".layout.json") && !path.hasSuffix(".notes.json") {
            guard case .object = v, v["stages"] != nil || v["roles"] != nil else { continue }
            recipeFiles.append((path, v))
        }
        rig.places.recipes = recipeFiles.map { f in
            RecipePlace(id: f.value["id"]?.string ?? SystemProject.stem(f.path), file: f.path, version: f.value["version"]?.double.map { Int($0) },
                        useCase: f.value["use_case"]?.string)
        }
        // Model slots: every agent the emulator mocks (or that declares it has no recordings), with the package's pin
        // for its model and the map blocks it plays.
        let pins = p.manifest["models"]?.object ?? [:]
        var plays: [String: [String]] = [:]
        for f in recipeFiles {
            let rid = f.value["id"]?.string ?? SystemProject.stem(f.path)
            for st in f.value["stages"]?.array ?? [] {
                guard let sid = st["id"]?.string else { continue }
                let role = st["role"]?.string ?? sid
                if let a = f.value["roles"]?[role]?["agent"]?.string { plays[a, default: []].append(SystemMap.id(recipe: rid, block: sid)) }
            }
        }
        for (path, a) in p.folder("agents") {
            let id = a["id"]?.string ?? SystemProject.stem(path)
            let e = a["emulator"] ?? .null
            guard e["mock"]?.string != nil || e["no_recordings"]?.string != nil else { continue }
            var mine = plays[id] ?? []
            if mine.isEmpty, a["type"]?.string == "intent-recogniser" { mine = ["intake.refinement"] }
            let model = a["model"]?.string
            rig.places.modelSlots.append(ModelSlot(agent: id, model: model, pin: model.flatMap { pins[$0]?.string }, mock: e["mock"]?.string,
                                                   onMissing: e["on_missing"]?.string, noRecordings: e["no_recordings"]?.string.flatMap { $0.isEmpty ? nil : $0 },
                                                   plays: mine))
        }
        if p.files["package/manifest.yaml"] != nil {
            rig.places.package = Package(file: "package/manifest.yaml", name: p.manifest["name"]?.string, version: p.manifest["version"]?.string)
        }
        // Sources: the sample requests.
        let samples = p.folder("data/requests").compactMap { $0.value["id"]?.string ?? SystemProject.stem($0.path) }
        if !samples.isEmpty { rig.sources = [Source(id: "samples", kind: "samples", from: "data/requests", requests: samples)] }
        // The cast: who plays which gates.
        if let c = TrialsLayout.cast(p) {
            let (cast, _) = Cast.parse(c.value, known: nil)
            rig.cast = CastPlace(file: c.file, people: cast.members.map { CastBinding(who: $0.who, plays: $0.plays) })
        }
        // Stand-ins: every outside system a scenario expects writes to, with the files that name it.
        var named: [String: Set<String>] = [:]
        for (path, v) in p.files where TrialsLayout.storyLayout(path) == .trials {
            for sys in Self.writeSystems(v) { named[sys, default: []].insert(path) }
        }
        // Trials T0i (LAB-2698): and every system a recipe's write block writes to (X12: every write has a stand-in).
        for (path, v) in p.folder("recipes") {
            for sys in (v["writes"]?.array ?? []).flatMap(StandIns.systems(ofWrite:)) + StandIns.committerSystems(v) { named[sys, default: []].insert(path) }
        }
        rig.standIns = named.keys.sorted().map { StandIn(system: $0, records: "writes", namedBy: named[$0]!.sorted()) }
        // The clock: virtual, from the fixed start; today = the register profile's reference date when it has one.
        rig.clock = Clock(mode: "virtual", start: Clock.defaultStart, today: p.register("profile")?["eval_reference_date"]?.string)
        return rig
    }

    /// The systems a story's `writes` probes (and `expect.outcome.writes`) name, as written in the file.
    static func writeSystems(_ story: JSONValue) -> [String] {
        var out: [String] = []
        func add(_ w: JSONValue?) {
            for item in w?.arrayValue ?? (w.map { [$0] } ?? []) { if let s = item["system"]?.string, !out.contains(s) { out.append(s) } }
        }
        for t in story["then"]?.array ?? [] { add(t["writes"]) }
        add(story["expect"]?["outcome"]?["writes"])
        return out
    }

    /// The rig file as pulled, for writing.
    static func pulledText(_ p: SystemProject) -> String { RigCodec.encode(pull(p)) }
}

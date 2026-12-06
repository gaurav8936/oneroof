import Foundation

// LAB-2651 · V2 F6 · Evals › Exam runs: which golden sets × which versions × when, drawn as blocks. Golden sets (each a
// frozen version or the working one) wire into the versions they examine (registry versions, package versions); the
// versions wire into trigger blocks (manual, every composed package, every new registry version, a schedule, "N new
// verdicts"); every trigger ends in the exam run. The plan is a file (`evals/runs.yaml`). `due(…)` says which cells a
// set of events fires, `run(…)` runs them on the emulator (labelled mock: they rehearse, never promote, D18) and
// keeps each result in `evals/exam-runs.json`, so the matrix shows the last result per set × version.

public struct ExamTrigger: Equatable, Sendable, Identifiable, Codable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case manual, onPackage = "on_package", onModelVersion = "on_model_version", schedule, onVerdicts = "on_verdicts"
        public var title: String {
            switch self {
            case .manual: return "run by hand"
            case .onPackage: return "every package"
            case .onModelVersion: return "every new model version"
            case .schedule: return "on a schedule"
            case .onVerdicts: return "new verdicts"
            }
        }
    }
    public var id: String
    public var kind: Kind
    /// schedule: the hour of day (local) it runs; onVerdicts: how many new verdicts fire it.
    public var hour: Int?
    public var every: Int?

    public init(id: String, kind: Kind, hour: Int? = nil, every: Int? = nil) { self.id = id; self.kind = kind; self.hour = hour; self.every = every }

    public var label: String {
        switch kind {
        case .schedule: return "daily at \(String(format: "%02d:00", hour ?? 2))"
        case .onVerdicts: return "every \(every ?? 50) new verdicts"
        default: return kind.title
        }
    }
}

/// Something that happened, which a trigger may answer.
public enum ExamEvent: Equatable, Sendable {
    case manual(setId: String?, versionId: String?)
    case packageComposed(String)
    case modelVersion(String)
    case clock(Date)
    case verdicts(Int)
}

public struct ExamRunPlan: Equatable, Sendable {
    public struct SetRef: Equatable, Sendable, Identifiable, Codable {
        public var id: String { self.set + (version.map { ".v\($0)" } ?? "") }
        public var set: String
        /// A frozen version, nil for the working set.
        public var version: Int?
        public init(set: String, version: Int? = nil) { self.set = set; self.version = version }
        public var label: String { "\(set) \(version.map { "v\($0)" } ?? "· working")" }
    }
    public struct VersionRef: Equatable, Sendable, Identifiable, Codable {
        public enum Kind: String, Codable, Sendable { case model, package }
        public var id: String { "\(kind.rawValue):\(name)" }
        public var kind: Kind
        /// `matcher v2`, `acme-2015 0.5.0`.
        public var name: String
        public init(kind: Kind, name: String) { self.kind = kind; self.name = name }
    }
    /// One planned exam: a set on a version, fired by a trigger.
    public struct Cell: Equatable, Sendable, Identifiable {
        public var id: String { "\(set.id)×\(version.id)" }
        public var set: SetRef
        public var version: VersionRef
    }
    public struct Result: Equatable, Sendable, Codable {
        public var set: String
        public var version: String
        public var trigger: String
        public var at: String
        public var passed: Bool
        public var mode: String
        public var runId: String
    }

    public var sets: [SetRef]
    public var versions: [VersionRef]
    public var triggers: [ExamTrigger]
    /// Which sets examine which versions (`set.id → [version.id]`); empty = every set on every version.
    public var pairs: [String: [String]]
    public var results: [Result]
    /// The last hour a schedule fired (so a clock event fires it once a day).
    public var lastScheduled: [String: String]

    public init(sets: [SetRef], versions: [VersionRef], triggers: [ExamTrigger], pairs: [String: [String]] = [:], results: [Result] = [], lastScheduled: [String: String] = [:]) {
        self.sets = sets; self.versions = versions; self.triggers = triggers; self.pairs = pairs; self.results = results; self.lastScheduled = lastScheduled
    }

    public static let file = "evals/runs.yaml"
    public static let resultsFile = "evals/exam-runs.json"

    public var cells: [Cell] {
        sets.flatMap { s in versions.filter { v in pairs[s.id].map { $0.contains(v.id) } ?? true }.map { Cell(set: s, version: $0) } }
    }

    public func last(_ c: Cell) -> Result? { results.last { $0.set == c.set.id && $0.version == c.version.id } }

    // MARK: When (triggers)

    /// The cells an event fires (each at most once), given the plan's triggers.
    public mutating func due(_ e: ExamEvent, calendar: Calendar = .current) -> [Cell] {
        var out: [Cell] = []
        for t in triggers {
            switch (t.kind, e) {
            case (.manual, .manual(let s, let v)):
                out += cells.filter { (s == nil || $0.set.id == s) && (v == nil || $0.version.id == v) }
            case (.onPackage, .packageComposed(let name)):
                out += cells.filter { $0.version.kind == .package && ($0.version.name == name || $0.version.name.hasSuffix(" " + name)) }
            case (.onModelVersion, .modelVersion(let name)):
                out += cells.filter { $0.version.kind == .model && $0.version.name == name }
            case (.schedule, .clock(let now)):
                let h = calendar.component(.hour, from: now)
                let day = ISO8601DateFormatter().string(from: calendar.startOfDay(for: now))
                if h >= (t.hour ?? 2), lastScheduled[t.id] != day { lastScheduled[t.id] = day; out += cells }
            case (.onVerdicts, .verdicts(let n)):
                if n >= (t.every ?? 50) { out += cells }
            default: break
            }
        }
        var seen = Set<String>()
        return out.filter { seen.insert($0.id).inserted }
    }

    /// Runs the cells on the emulator (the version's slot is not changed here: Train plugs a model in, Ship pins it);
    /// each run is labelled with its mode and kept.
    @discardableResult
    public mutating func run(_ cells: [Cell], trigger: String, engine: EmulatorEngine, at date: Date = Date()) -> [Result] {
        var out: [Result] = []
        for c in cells {
            let r = engine.call("POST", "/evals/\(c.set.set)/run")
            let res = Result(set: c.set.id, version: c.version.id, trigger: trigger, at: ISO8601DateFormatter().string(from: date),
                             passed: r["passed"]?.bool ?? false, mode: r["mode"]?.string ?? "emulator (mock)", runId: r["id"]?.string ?? "")
            results.append(res); out.append(res)
        }
        return out
    }

    // MARK: The canvas

    public static func setBlock(_ s: SetRef) -> BlockID { "set.\(s.id)" }
    public static func versionBlock(_ v: VersionRef) -> BlockID { "version.\(v.id)" }
    public static func triggerBlock(_ t: ExamTrigger) -> BlockID { "trigger.\(t.id)" }

    public func graph() -> Graph {
        var blocks: [Block] = [], wires: [GraphWire] = []
        func block(_ id: String, _ kind: BlockKind, _ label: String, _ sub: String, inputs: [String] = [], outputs: [String] = ["out"], part: TypeRef.Part = .data) -> Block {
            Block(id: id, kind: kind, typeRef: TypeRef(part, id, inputs: inputs, outputs: outputs,
                                                       inputDecls: Dictionary(uniqueKeysWithValues: inputs.map { ($0, PortDecl(.any)) }),
                                                       outputDecls: Dictionary(uniqueKeysWithValues: outputs.map { ($0, PortDecl(.any)) })),
                  label: label, sub: sub)
        }
        for s in sets { blocks.append(block(Self.setBlock(s), .data, "golden set \(s.set)", s.version.map { "v\($0) · frozen" } ?? "working · not frozen")) }
        for v in versions {
            let passed = results.filter { $0.version == v.id }
            blocks.append(block(Self.versionBlock(v), v.kind == .model ? .small : .data, v.name, passed.isEmpty ? "\(v.kind.rawValue) · not run" : "\(passed.filter(\.passed).count) of \(passed.count) runs passed",
                                inputs: ["sets"], part: v.kind == .model ? .role : .data))
        }
        for t in triggers { blocks.append(block(Self.triggerBlock(t), .gate, t.kind.title, t.label, outputs: ["fire"], part: .gate)) }
        blocks.append(Block(id: "exam_run", kind: .finish, typeRef: TypeRef(.finish, "exam_run"), label: "exam run", sub: "\(cells.count) set × version"))
        for c in cells {
            wires.append(GraphWire(id: "w.\(c.id)", from: PortRef(Self.setBlock(c.set), "out"), to: PortRef(Self.versionBlock(c.version), "sets")))
        }
        for v in versions {
            for t in triggers where Self.triggerFits(t, v) {
                wires.append(GraphWire(id: "w.\(v.id).\(t.id)", from: PortRef(Self.versionBlock(v), "out"), to: PortRef(Self.triggerBlock(t), "in")))
            }
        }
        for t in triggers { wires.append(GraphWire(id: "w.\(t.id).run", from: PortRef(Self.triggerBlock(t), "fire"), to: PortRef("exam_run", "in"))) }
        let frames = [GraphFrame(id: "lane:sets", kind: .lane, members: sets.map(Self.setBlock), properties: ["title": "WHICH GOLDEN SETS"]),
                      GraphFrame(id: "lane:versions", kind: .lane, members: versions.map(Self.versionBlock), properties: ["title": "WHICH VERSIONS"]),
                      GraphFrame(id: "lane:when", kind: .lane, members: triggers.map(Self.triggerBlock), properties: ["title": "WHEN"])]
        return Graph(blocks: blocks, wires: wires, frames: frames, settings: ["exam_runs": "plan"])
    }

    /// A package trigger fires only for package versions; a model-version trigger only for models.
    static func triggerFits(_ t: ExamTrigger, _ v: VersionRef) -> Bool {
        switch t.kind {
        case .onPackage: return v.kind == .package
        case .onModelVersion: return v.kind == .model
        default: return true
        }
    }

    // MARK: Files

    public var json: JSONValue {
        let enc = JSONEncoder()
        func j<T: Encodable>(_ v: T) -> JSONValue { (try? enc.encode(v)).flatMap { try? JSONValue(data: $0) } ?? .null }
        return .object(["sets": j(sets), "versions": j(versions), "triggers": j(triggers), "pairs": j(pairs), "last_scheduled": j(lastScheduled)])
    }

    public func save(project: String) throws {
        try BuildPlaceFiles.write(json, project: project, rel: Self.file)
        let enc = JSONEncoder()
        let rs = (try? enc.encode(results)).flatMap { try? JSONValue(data: $0) } ?? .array([])
        try BuildPlaceFiles.write(.object(["results": rs]), project: project, rel: Self.resultsFile)
    }

    /// The saved plan, else a default: every set (working and newest frozen), the registry's newest model versions and
    /// the package's version, with "every package", "every new model version", "daily at 02:00" and "by hand".
    public static func load(project: String) -> ExamRunPlan {
        let dec = JSONDecoder()
        func d<T: Decodable>(_ t: T.Type, _ v: JSONValue?) -> T? {
            guard let v, let data = try? JSONSerialization.data(withJSONObject: v.any, options: [.fragmentsAllowed]) else { return nil }
            return try? dec.decode(t, from: data)
        }
        let results = d([Result].self, SystemProjectChecks.read(project, resultsFile)?["results"]) ?? []
        if let saved = SystemProjectChecks.read(project, file), let s = d([SetRef].self, saved["sets"]), let v = d([VersionRef].self, saved["versions"]),
           let t = d([ExamTrigger].self, saved["triggers"]) {
            return ExamRunPlan(sets: s, versions: v, triggers: t, pairs: d([String: [String]].self, saved["pairs"]) ?? [:], results: results,
                               lastScheduled: d([String: String].self, saved["last_scheduled"]) ?? [:])
        }
        let dir = (project as NSString).appendingPathComponent("evals/sets")
        let ids = ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).filter { $0.hasSuffix(".yaml") }.map { ($0 as NSString).deletingPathExtension }.sorted()
        var sets: [SetRef] = []
        for id in ids {
            if let v = GoldenSetDesign.frozenVersions(project: project, set: id).last { sets.append(SetRef(set: id, version: v)) } else { sets.append(SetRef(set: id)) }
        }
        var versions: [VersionRef] = []
        let reg = PipelineRunner.registry(project: project).all()
        for name in Set(reg.map(\.name)).sorted() {
            if let v = reg.filter({ $0.name == name }).max(by: { $0.version < $1.version }) { versions.append(VersionRef(kind: .model, name: "\(name) v\(v.version)")) }
        }
        let m = SystemProjectChecks.read(project, "package/manifest.yaml")
        versions.append(VersionRef(kind: .package, name: "\(m?["name"]?.string ?? "package") \(m?["version"]?.string ?? "")"))
        return ExamRunPlan(sets: sets, versions: versions,
                           triggers: [ExamTrigger(id: "package", kind: .onPackage), ExamTrigger(id: "model", kind: .onModelVersion),
                                      ExamTrigger(id: "nightly", kind: .schedule, hour: 2), ExamTrigger(id: "manual", kind: .manual)],
                           results: results)
    }
}

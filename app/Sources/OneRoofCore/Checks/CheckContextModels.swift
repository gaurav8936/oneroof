import Foundation

// LAB-2520 · LAB-2641 · V2 F2 · What the checks read besides the graph, each built from a project's files. Every model
// is plain data (Sendable), read once per run; a missing file gives an empty or nil model and its check finds nothing.
//
// Two models are new and minimal, because nothing in a project held their data before F2 (see the F2 notes):
//   - `EnvironmentsModel` (`ship/environments.yaml`) for C15, until F11's Ship › Path workbench;
//   - `TrainingModel.zones` (`train/zones.yaml`) for C17, until F6's compute zones.

// MARK: Model registry (C2, C11)

public struct ModelEntry: Equatable, Sendable {
    public var id: String
    /// closed · open-weight · classic · code.
    public var kind: String
    /// gateway · inference-server · onnx-cpu · in-process …
    public var serving: String
    public var dataClasses: [String]
    /// Registry versions, oldest first; empty = the id itself is the pin (Acme's ids are dated model names).
    public var versions: [String]
    public init(id: String, kind: String, serving: String = "", dataClasses: [String] = [], versions: [String] = []) {
        self.id = id; self.kind = kind; self.serving = serving; self.dataClasses = dataClasses; self.versions = versions
    }

    /// A model someone else runs: data sent to it leaves the boundary (C2).
    public var isHosted: Bool { kind == "closed" || ["gateway", "hosted", "api", "cloud"].contains(serving) }
    /// The version "pin current" writes.
    public var current: String? { versions.last }
}

public struct CheckModelRegistry: Equatable, Sendable {
    public var models: [ModelEntry]
    public init(_ models: [ModelEntry] = []) { self.models = models }
    public var isEmpty: Bool { models.isEmpty }

    /// `models.yaml`: `{"models": [{"id", "kind", "serving", "data_classes", "versions"?}]}`.
    public init(json: JSONValue?) {
        models = (json?["models"]?.array ?? []).compactMap { m in
            guard let id = m["id"]?.string else { return nil }
            return ModelEntry(id: id, kind: m["kind"]?.string ?? "", serving: m["serving"]?.string ?? "",
                              dataClasses: m["data_classes"]?.array.compactMap(\.string) ?? [],
                              versions: m["versions"]?.array.compactMap(\.string) ?? [])
        }
    }

    /// The entry a model reference names (`id` or `id@version`).
    public func entry(_ ref: String) -> ModelEntry? {
        let id = ref.split(separator: "@", maxSplits: 1).first.map(String.init) ?? ref
        return models.first { $0.id == id }
    }

    public enum Pin: Equatable, Sendable {
        case pinned
        /// Names a floating alias (`latest`) or an id whose registry entry has versions.
        case floating(current: String?)
        case notInRegistry
        case unknownVersion(String)
    }

    /// Is a model reference pinned to a registry version (C11)?
    public func pin(_ ref: String) -> Pin {
        let parts = ref.split(separator: "@", maxSplits: 1).map(String.init)
        let lower = ref.lowercased()
        let alias = lower == "latest" || lower.hasSuffix("-latest") || lower.hasSuffix("@latest") || lower.hasSuffix(":latest")
        guard let e = entry(ref) else {
            if alias { return .floating(current: nil) }
            return isEmpty ? .pinned : .notInRegistry
        }
        if parts.count == 2 {
            if parts[1].lowercased() == "latest" { return .floating(current: e.current) }
            return e.versions.isEmpty || e.versions.contains(parts[1]) ? .pinned : .unknownVersion(parts[1])
        }
        return e.versions.isEmpty && !alias ? .pinned : .floating(current: e.current)
    }
}

// MARK: Agent files (the record: C1, C2, C11, C12)

public struct AgentFileRecord: Equatable, Sendable {
    public var id: String
    public var type: String?
    public var model: String?
    /// `permissions.data_classes`: what the agent may be shown.
    public var dataClasses: [String]
    /// The golden set that examines it (`exam`).
    public var exam: String?
    /// LAB-2799 · per-field data classes: the fields the agent is given (`fields:`), each with its class when the agent
    /// file declares one ("" when the class comes from the intents that route here). Empty: nothing declared.
    public var fields: [String: String] = [:]
    /// Blueprint v2 · `field_routes: {<field>: [<block>, …]}` on a code agent that splits its input: the field leaves this
    /// block only to the blocks named (the renewals desk's `split_schedule` hands the fees to `price` alone). The
    /// field trace follows it; the emulator enforces the cut (the readers' inputs hold no cut text, tested).
    public var fieldRoutes: [String: [String]] = [:]
    public init(id: String, type: String? = nil, model: String? = nil, dataClasses: [String] = [], exam: String? = nil, fields: [String: String] = [:],
                fieldRoutes: [String: [String]] = [:]) {
        self.id = id; self.type = type; self.model = model; self.dataClasses = dataClasses; self.exam = exam; self.fields = fields
        self.fieldRoutes = fieldRoutes
    }
    public init?(json a: JSONValue) {
        guard let id = a["id"]?.string else { return nil }
        self.init(id: id, type: a["type"]?.string, model: a["model"]?.string,
                  dataClasses: a["permissions"]?["data_classes"]?.array.compactMap(\.string) ?? [], exam: a["exam"]?.string,
                  fields: DataFields.read(a["fields"]),
                  fieldRoutes: (a["field_routes"]?.object ?? [:]).mapValues { $0.array.compactMap(\.string) })
    }
}

// MARK: Intake (C3)

public struct IntakeModel: Equatable, Sendable {
    public struct UseCase: Equatable, Sendable { public var id: String; public var recipe: String?; public var restricted: Bool; public var intents: [String] }
    public struct Intent: Equatable, Sendable {
        public var id: String; public var useCase: String?; public var decision: String
        /// V2 F5: the recipe the intent names and its own confidence dial (`intents.json`).
        public var recipe: String? = nil
        public var threshold: Double? = nil
        /// LAB-2799 · per-field data classes: the request's fields this intent carries, each with its class (`fields:`).
        public var fields: [String: String] = [:]
        public init(id: String, useCase: String?, decision: String, recipe: String? = nil, threshold: Double? = nil, fields: [String: String] = [:]) {
            self.id = id; self.useCase = useCase; self.decision = decision; self.recipe = recipe; self.threshold = threshold; self.fields = fields
        }
    }
    public struct Restriction: Equatable, Sendable { public var id: String; public var intents: [String]; public var decision: String }
    public var useCases: [UseCase]
    public var intents: [Intent]
    public var restrictions: [Restriction]
    /// V2 F5: the intents as the runtime reads them (`intake/intents.json`), when the project has that file. C3 and C16
    /// read these too, so the contract board cannot wire a lock to a recipe or drop a dial below its floor there.
    public var runtimeIntents: [Intent] = []
    public init(useCases: [UseCase] = [], intents: [Intent] = [], restrictions: [Restriction] = [], runtimeIntents: [Intent] = []) {
        self.useCases = useCases; self.intents = intents; self.restrictions = restrictions; self.runtimeIntents = runtimeIntents
    }

    /// From `intake/use_cases.json`, `intake/contract.json` (intents and their decisions) and `intake/restrictions.yaml`.
    public init(useCases u: JSONValue?, contract c: JSONValue?, restrictions r: JSONValue?, intentsFile i: JSONValue? = nil) {
        runtimeIntents = (i?["intents"]?.array ?? []).compactMap { x in
            guard let id = x["id"]?.string else { return nil }
            let d = x["decision"]?.string ?? (x["restricted"]?.bool == true ? (x["restriction"]?.string ?? "person") : "route")
            return Intent(id: id, useCase: x["use_case"]?.string, decision: d, recipe: x["recipe"]?.string, threshold: x["threshold"]?.double,
                          fields: DataFields.read(x["fields"]))
        }
        useCases = (u?["use_cases"]?.array ?? []).compactMap { x in
            guard let id = x["id"]?.string else { return nil }
            return UseCase(id: id, recipe: x["recipe"]?.string, restricted: x["restricted"]?.bool ?? false,
                           intents: x["intents"]?.array.compactMap(\.string) ?? [])
        }
        intents = (c?["intents"]?.array ?? []).compactMap { x in
            guard let id = x["id"]?.string else { return nil }
            return Intent(id: id, useCase: x["use_case"]?.string, decision: x["decision"]?.string ?? "route", recipe: x["recipe"]?.string,
                          threshold: x["threshold"]?.double, fields: DataFields.read(x["fields"]))
        }
        restrictions = (r?["restrictions"]?.array ?? []).compactMap { x in
            guard let id = x["id"]?.string else { return nil }
            return Restriction(id: id, intents: x["intents"]?.array.compactMap(\.string) ?? [], decision: x["decision"]?.string ?? "person")
        }
    }

    /// LAB-2799: the class each field has in the requests that reach `recipe` (the strictest any intent routed there
    /// declares). An intent reaches a recipe when it names it, or its use case names it, or (named by neither) its use
    /// case is the recipe's own `use_case`. Both intent files are read; the runtime's wins where they differ.
    public func fieldClasses(recipe: String, recipeUseCase: String?) -> [String: String] {
        var out: [String: String] = [:]
        let byUC = Dictionary(useCases.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var seen = Set<String>()
        for i in runtimeIntents + intents where seen.insert(i.id).inserted && i.decision == "route" && !i.fields.isEmpty {
            let target = i.recipe ?? i.useCase.flatMap { byUC[$0]?.recipe }
            guard target == recipe || (target == nil && i.useCase != nil && i.useCase == recipeUseCase) else { continue }
            for (f, c) in i.fields where !c.isEmpty { out[f] = DataFields.stricter(out[f], c) }
        }
        return out
    }

    /// Intents a restriction or the contract sends to a person or refuses: never routed to a recipe.
    public var restrictedIntents: [String: String] {
        var out: [String: String] = [:]
        for i in intents where i.decision != "route" { out[i.id] = "the contract says \(i.decision)" }
        for r in restrictions { for i in r.intents { out[i] = "restriction \(r.id) says \(r.decision)" } }
        return out
    }
}

// MARK: Per-field data classes (LAB-2799)

/// The minimal file form for per-field data classes: a `fields:` block on an intent (`intake/intents.json`,
/// `intake/contract.json`) or an agent (`agents/<id>.yaml`), a map from a field name to its class:
///
///   "fields": {"account_number": "restricted", "amount": "internal"}      (an intent: the request carries these)
///   "fields": {"account_number": null, "notes": "confidential"}           (an agent: it is given these)
///
/// C2 checks per field where it is declared: a model block whose agent is given a field must be allowed the field's
/// class (the agent's own, else the strictest an intent routed to the recipe gives it). Nothing else changes: a
/// project that declares no fields is checked per recipe, exactly as before.
public enum DataFields {
    public static let classes = ["public", "internal", "confidential", "restricted", "synthetic"]

    /// `{field: class}` (a null or missing class reads as ""); a list of names reads as fields without a class.
    public static func read(_ v: JSONValue?) -> [String: String] {
        if case .array(let names)? = v { return Dictionary(names.compactMap { $0.string.map { ($0, "") } }, uniquingKeysWith: { a, _ in a }) }
        guard case .object(let o)? = v else { return [:] }
        var out: [String: String] = [:]
        for (k, c) in o { out[k] = c.string ?? "" }
        return out
    }

    public static func stricter(_ a: String?, _ b: String) -> String {
        guard let a, !a.isEmpty else { return b }
        return ControlsModel.rank(b) > ControlsModel.rank(a) ? b : a
    }

    /// Why a `fields:` block is wrong (an unknown class).
    public static func problems(_ v: JSONValue?, owner: String) -> [String] {
        read(v).sorted { $0.key < $1.key }.compactMap { f, c in
            c.isEmpty || classes.contains(c) ? nil : "\(owner): field \(f) has class \(c), which is not one of \(classes.joined(separator: ", "))"
        }
    }
}

// MARK: Controls (C2, C13, C16)

/// The customer's controls: the defaults the system ships (`intake/controls.defaults.yaml`) and the customer's own
/// (`intake/controls.yaml`, optional), which may only tighten them.
public struct ControlsModel: Equatable, Sendable {
    public static let defaultsFile = "intake/controls.defaults.yaml"
    public static let customerFile = "intake/controls.yaml"
    public var defaults: JSONValue
    public var customer: JSONValue?
    public init(defaults: JSONValue, customer: JSONValue? = nil) { self.defaults = defaults; self.customer = customer }

    /// What applies: the customer's value where set, else the default's.
    public func value(_ key: String) -> JSONValue? { customer?[key] ?? defaults[key] }
    public func dataClass(useCase: String) -> String? { customer?["data_classes"]?[useCase]?.string ?? defaults["data_classes"]?[useCase]?.string }
    public func allowedModels(_ dataClass: String) -> [String]? {
        (customer?["allowed_models"]?[dataClass] ?? defaults["allowed_models"]?[dataClass])?.array.compactMap(\.string)
    }

    /// How strict a data class is (a class may only move up; synthetic counts as public).
    public static func rank(_ dataClass: String) -> Int {
        switch dataClass.lowercased() { case "public", "synthetic": return 0; case "internal": return 1; case "confidential": return 2; case "restricted": return 3; default: return 1 }
    }
}

// MARK: Environments (C14, C15) · minimal model, new in F2

/// `ship/environments.yaml` (new in F2; F11 draws it as Ship › Path): where a package runs, what promotes to what,
/// and where each environment rolls back to. Secrets sit here, by reference, never in pinned parts.
///
///     {"environments": [{"id": "staging", "kind": "staging", "promotes_to": ["prod"], "rollback": "previous-freight",
///                        "secrets": [{"name": "ANTHROPIC_API_KEY", "ref": "cluster-secret:acme/anthropic"}], "config": {…}}]}
public struct EnvironmentsModel: Equatable, Sendable {
    public static let file = "ship/environments.yaml"
    /// The rollback that needs no other environment: the freight this environment ran before.
    public static let previousFreight = "previous-freight"
    public struct Environment: Equatable, Sendable {
        public var id: String
        public var kind: String
        public var promotesTo: [String]
        public var rollback: String?
        public var config: JSONValue?
    }
    public var environments: [Environment]
    public init(_ environments: [Environment]) { self.environments = environments }
    public init?(json: JSONValue?) {
        guard let list = json?["environments"]?.array else { return nil }
        environments = list.compactMap { e in
            guard let id = e["id"]?.string else { return nil }
            return Environment(id: id, kind: e["kind"]?.string ?? id, promotesTo: e["promotes_to"]?.array.compactMap(\.string) ?? [],
                               rollback: e["rollback"]?.string, config: e["config"])
        }
    }
}

// MARK: Training (C17) · zones are a minimal model, new in F2

/// Training jobs (`train/jobs/*.yaml`), datasets (`train/datasets.yaml`) and the compute zones a job may run in
/// (`train/zones.yaml`, new in F2; F6 draws them as compute zones on the pipeline).
///
///     {"zones": [{"id": "thisMac", "location": "local", "allows": ["public", "synthetic", "confidential"]},
///                {"id": "modal", "location": "hosted", "allows": ["public", "synthetic"]}]}
public struct TrainingModel: Equatable, Sendable {
    public static let zonesFile = "train/zones.yaml"
    public struct Job: Equatable, Sendable {
        public var id: String
        public var file: String
        public var target: String?
        public var dataset: String?
        public var dataClass: String?
    }
    public struct Zone: Equatable, Sendable {
        public var id: String
        public var location: String
        public var allows: [String]
    }
    public var jobs: [Job]
    /// Dataset id → data class.
    public var datasets: [String: String]
    /// nil = the project names no zones (C17 then finds nothing).
    public var zones: [Zone]?
    public init(jobs: [Job] = [], datasets: [String: String] = [:], zones: [Zone]? = nil) { self.jobs = jobs; self.datasets = datasets; self.zones = zones }

    /// The strictest class a job touches: its own and its dataset's.
    public func dataClass(of j: Job) -> String? {
        [j.dataClass, j.dataset.flatMap { datasets[$0] }].compactMap { $0 }.max { ControlsModel.rank($0) < ControlsModel.rank($1) }
    }
}

// MARK: Reading a project

public extension CheckContext {
    /// Everything the checks read from a system project's files (JSON-syntax YAML, as `SystemProjectChecks` reads).
    static func load(project: String, place: Place = .factory) -> CheckContext {
        let read = { (rel: String) in SystemProjectChecks.read(project, rel) }
        let fm = FileManager.default
        func list(_ dir: String) -> [String] {
            ((try? fm.contentsOfDirectory(atPath: (project as NSString).appendingPathComponent(dir))) ?? [])
                .filter { $0.hasSuffix(".yaml") || $0.hasSuffix(".json") }.sorted()
        }
        var agents: [String: AgentFileRecord] = [:]
        for f in list("agents") { if let a = read("agents/\(f)").flatMap(AgentFileRecord.init(json:)) { agents[a.id] = a } }
        var exams: [String: Set<String>] = [:]
        for f in list("evals/sets") {
            guard let s = read("evals/sets/\(f)") else { continue }
            let id = s["id"]?.string ?? (f as NSString).deletingPathExtension
            exams[id] = Set(s["agents"]?.array.compactMap(\.string) ?? [])
        }
        let controls = read(ControlsModel.defaultsFile).map { ControlsModel(defaults: $0, customer: read(ControlsModel.customerFile)) }
        let hasIntake = ["intake/use_cases.json", "intake/contract.json", "intake/restrictions.yaml"].contains { read($0) != nil }
        let intake = hasIntake ? IntakeModel(useCases: read("intake/use_cases.json"), contract: read("intake/contract.json"),
                                             restrictions: read("intake/restrictions.yaml"), intentsFile: read("intake/intents.json")) : nil
        var jobs: [TrainingModel.Job] = []
        for f in list("train/jobs") {
            guard let j = read("train/jobs/\(f)") else { continue }
            jobs.append(.init(id: j["id"]?.string ?? (f as NSString).deletingPathExtension, file: "train/jobs/\(f)",
                              target: j["target"]?.string, dataset: j["dataset"]?.string, dataClass: j["data_class"]?.string))
        }
        var datasets: [String: String] = [:]
        for d in read("train/datasets.yaml")?["datasets"]?.array ?? [] { if let id = d["id"]?.string, let c = d["class"]?.string { datasets[id] = c } }
        let zones = read(TrainingModel.zonesFile)?["zones"]?.array.compactMap { z -> TrainingModel.Zone? in
            guard let id = z["id"]?.string else { return nil }
            return .init(id: id, location: z["location"]?.string ?? "", allows: z["allows"]?.array.compactMap(\.string) ?? [])
        }
        var ctx = CheckContext(place: place, registry: CheckModelRegistry(json: read("models.yaml")), agents: agents, exams: exams,
                            team: TeamRegistry.load(project: project), intake: intake, controls: controls,
                            package: read("package/manifest.yaml"), environments: EnvironmentsModel(json: read(EnvironmentsModel.file)),
                            training: (jobs.isEmpty && datasets.isEmpty && zones == nil) ? nil : TrainingModel(jobs: jobs, datasets: datasets, zones: zones))
        ctx.portTypes = ProjectTypes.scope(project: project)   // LAB-2798
        return ctx
    }
}

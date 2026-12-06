import Foundation

// LAB-2626 · V2 F6 · Train Build: the training pipeline (design reference V2 § 11.6, D40, screen 05-1). A pipeline is a
// recipe for making a model: data blocks (record export, label next, synthetic, hard negatives) → mix and split (by
// docket, so nothing leaks) → the method, inside a **compute zone** → the exam (with a **held-out lane** of kinds the
// method never sees) → the registry → **plug into the emulator**. A budget frame holds it all. The method inspector is
// the **cheapest-first ladder**: classic model (CPU, minutes) → fine-tune (LoRA, GPU) → preference / RL (needs N
// verdicts) → distil and quantise; an exam fail sends the pipeline one rung up, never skips one.
//
// The data boundary is C17's: a dataset may sit only in a zone that may hold its class. Dropping a restricted dataset
// into a hosted zone (or moving the method to a hosted zone while restricted data feeds it) is refused with C17's own
// message. The pipeline is a file (`train/pipelines/<id>.yaml`) plus the job it implies (`train/jobs/<id>.yaml`), so
// the project-level C17 check (F2) sees the same arrangement the canvas does.

// MARK: - Compute zones

public struct ComputeZone: Equatable, Sendable, Identifiable {
    public var id: String
    /// local, hosted, customer.
    public var location: String
    /// The data classes it may hold.
    public var allows: [String]
    public var gpu: Bool

    public init(id: String, location: String, allows: [String], gpu: Bool) { self.id = id; self.location = location; self.allows = allows; self.gpu = gpu }

    /// The F2 defaults (`DataBoundary`): this Mac takes public, synthetic, confidential; a hosted GPU only public and
    /// synthetic; inside the customer anything.
    public static let defaults: [ComputeZone] = [
        ComputeZone(id: "thisMac", location: "local", allows: ["public", "synthetic", "confidential"], gpu: false),
        ComputeZone(id: "hostedGPU", location: "hosted", allows: ["public", "synthetic"], gpu: true),
        ComputeZone(id: "customer", location: "customer", allows: ["public", "synthetic", "confidential", "restricted"], gpu: true),
    ]

    /// `train/zones.yaml` when the project names zones, else the defaults.
    public static func load(project: String) -> [ComputeZone] {
        guard let list = SystemProjectChecks.read(project, TrainingModel.zonesFile)?["zones"]?.array, !list.isEmpty else { return defaults }
        return list.compactMap { z in
            guard let id = z["id"]?.string else { return nil }
            let loc = z["location"]?.string ?? "local"
            return ComputeZone(id: id, location: loc, allows: z["allows"]?.array.compactMap(\.string) ?? [],
                               gpu: z["gpu"]?.bool ?? (loc != "local"))
        }
    }

    public var title: String {
        switch id {
        case "thisMac": return "This Mac"
        case "hostedGPU": return "Hosted GPU"
        case "customer": return "Inside the customer"
        default: return id
        }
    }

    /// The strictest class it may hold (the zone frame's colour).
    public var strictest: DataClass? {
        allows.compactMap(DataClass.init(rawValue:)).max { ControlsModel.rank($0.rawValue) < ControlsModel.rank($1.rawValue) }
    }

    /// C17's rule, synthetic and public counting as one.
    public func allows(_ cls: String) -> Bool {
        allows.contains(cls) || (cls == "synthetic" && allows.contains("public")) || (cls == "public" && allows.contains("synthetic"))
    }
}

// MARK: - The method ladder (cheapest first)

public enum MethodRung: String, Codable, CaseIterable, Sendable {
    case classic, fineTune = "finetune", preference, distil

    public var title: String {
        switch self {
        case .classic: return "Classic model"
        case .fineTune: return "Fine-tune (LoRA)"
        case .preference: return "Preference / RL"
        case .distil: return "Distil and quantise"
        }
    }
    public var compute: String {
        switch self {
        case .classic: return "CPU · ~1 min"
        case .fineTune: return "GPU · ~40 min"
        case .preference: return "GPU · ~2 h"
        case .distil: return "GPU · ~30 min"
        }
    }
    /// Dollars a run (a classic model on this Mac is free; GPU rungs at the hosted rate the project would pay).
    public var costPerRun: Double {
        switch self { case .classic: return 0; case .fineTune: return 3.10; case .preference: return 18; case .distil: return 2.40 }
    }
    public var needsGPU: Bool { self != .classic }
    /// Reviewer verdicts a rung needs before it can run.
    public var needsVerdicts: Int { self == .preference ? 300 : 0 }
    public var template: String { self == .fineTune ? "finetune" : rawValue }
    public var blockKind: BlockKind { self == .classic ? .small : .lm }
}

public enum MethodLadder {
    /// The cheapest rung that has not failed the exam and whose needs are met.
    public static func pick(failed: Set<MethodRung>, verdicts: Int) -> MethodRung? {
        MethodRung.allCases.first { !failed.contains($0) && verdicts >= $0.needsVerdicts }
    }

    /// Why the current rung, in one paragraph (the inspector's "why not the next one").
    public static func why(_ current: MethodRung, failed: Set<MethodRung>, verdicts: Int, lastExam: String?) -> String {
        let next = MethodRung.allCases.drop { $0 != current }.dropFirst().first
        if failed.isEmpty, current == .classic {
            return (lastExam.map { "The last classic run: \($0). " } ?? "") + "Train moves up the ladder only when the exam says the cheaper method can't."
                + (next.map { " \($0.title) costs $\(String(format: "%.2f", $0.costPerRun)) a run and needs a GPU." } ?? "")
        }
        let tried = MethodRung.allCases.filter(failed.contains).map(\.title).joined(separator: ", ")
        var s = "\(tried) failed the exam, so the pipeline moved up to \(current.title)."
        if current == .preference || next == .preference, verdicts < MethodRung.preference.needsVerdicts {
            s += " Preference / RL needs \(MethodRung.preference.needsVerdicts) verdicts; there are \(verdicts)."
        }
        return s
    }
}

// MARK: - The pipeline

public struct PipelineDataset: Equatable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case recordExport = "record_export", labelNext = "label_next", synthetic, hardNegatives = "hard_negatives"
        /// LAB-2803: the labels a labelling queue collected (`train/labelling/<id>-labels.jsonl`, `LabelsSource`).
        case labels
        /// LAB-2804: a features-only pack of the lab's recorded pairs (`train/packs/<name>.json`, `MatcherPack`).
        case pack
        public var title: String {
            switch self {
            case .labels: return "collected labels"
            case .pack: return "lab pairs (features)"
            case .recordExport: return "record export"
            case .labelNext: return "label next"
            case .synthetic: return "synthetic"
            case .hardNegatives: return "hard negatives"
            }
        }
    }
    public var id: String
    public var kind: Kind
    /// The dataset id in `train/datasets.yaml`.
    public var name: String
    public var dataClass: String
    public var items: Int
    /// The content-hash version (`DatasetVersion`), shown as a chip: `@1a2b3c4d5e6f`.
    public var version: String?
    public var note: String

    public init(id: String, kind: Kind, name: String, dataClass: String, items: Int, version: String? = nil, note: String = "") {
        self.id = id; self.kind = kind; self.name = name; self.dataClass = dataClass; self.items = items; self.version = version; self.note = note
    }

    public var chip: String { "\(name)\(version.map { "@" + $0.prefix(8) } ?? "") · \(dataClass) · \(items)" }
}

public struct TrainingPipeline: Equatable, Sendable {
    public var id: String
    /// The block the pipeline makes a model for, and its recipe.
    public var block: String
    public var recipe: String
    public var datasets: [PipelineDataset]
    /// Kinds the method never sees (they are the exam's held-out lane).
    public var heldOut: [String]
    public var zones: [ComputeZone]
    /// Where the method runs.
    public var zone: String
    public var method: MethodRung
    public var failed: Set<MethodRung>
    /// Reviewer verdicts on record (preference / RL needs 300).
    public var verdicts: Int
    public var examSet: String
    /// The exam's bar: held-out agreement with the teacher, on its lower bound (D39).
    public var bar: Double
    public var budgetMinutes: Double
    public var budgetDollars: Double
    public var registryName: String
    /// The emulator slot the new version plugs into (the agent id).
    public var slot: String
    /// The last run's one line (shown on the run bar).
    public var lastRun: String?

    public init(id: String, block: String, recipe: String, datasets: [PipelineDataset], heldOut: [String], zones: [ComputeZone] = ComputeZone.defaults,
                zone: String = "thisMac", method: MethodRung = .classic, failed: Set<MethodRung> = [], verdicts: Int = 0, examSet: String,
                bar: Double = 0.70, budgetMinutes: Double = 30, budgetDollars: Double = 0, registryName: String, slot: String, lastRun: String? = nil) {
        self.id = id; self.block = block; self.recipe = recipe; self.datasets = datasets; self.heldOut = heldOut; self.zones = zones
        self.zone = zone; self.method = method; self.failed = failed; self.verdicts = verdicts; self.examSet = examSet; self.bar = bar
        self.budgetMinutes = budgetMinutes; self.budgetDollars = budgetDollars; self.registryName = registryName; self.slot = slot; self.lastRun = lastRun
    }

    public var file: String { "train/pipelines/\(id).yaml" }
    public var jobFile: String { "train/jobs/\(id).yaml" }
    public var methodZone: ComputeZone? { zones.first { $0.id == zone } }

    /// The strictest class the method touches.
    public var dataClass: String? {
        datasets.map(\.dataClass).max { ControlsModel.rank($0) < ControlsModel.rank($1) }
    }

    // MARK: The data boundary (C17)

    /// C17 on this arrangement: one job per dataset feeding the method in its zone.
    public func boundaryProblems(_ ds: [PipelineDataset]? = nil, zone z: String? = nil) -> [CanvasProblem] {
        let all = ds ?? datasets
        let target = z ?? zone
        var classes: [String: String] = [:]
        for d in all { classes[d.name] = d.dataClass }
        let jobs = all.map { TrainingModel.Job(id: "\(id):\(d(of: $0))", file: jobFile, target: target, dataset: $0.name, dataClass: $0.dataClass) }
        let model = TrainingModel(jobs: jobs, datasets: classes, zones: zones.map { .init(id: $0.id, location: $0.location, allows: $0.allows) })
        return C17TrainingComputeInsideTheDataBoundary().runProject(CheckContext(training: model))
    }
    private func d(of p: PipelineDataset) -> String { p.id }

    public enum Refusal: Error, LocalizedError, Equatable {
        case boundary(String)
        case unknownZone(String)
        case needs(String)
        public var errorDescription: String? {
            switch self { case .boundary(let s), .unknownZone(let s), .needs(let s): return s }
        }
    }

    /// Drops a dataset on the pipeline: refused (C17) when the method's zone may not hold its class.
    public mutating func add(_ ds: PipelineDataset) throws {
        let p = boundaryProblems(datasets + [ds]).filter { $0.message.contains(ds.dataClass) }
        if let first = p.first { throw Refusal.boundary("C17 refuses: \(first.message)") }
        datasets.append(ds)
    }

    public mutating func remove(dataset id: String) { datasets.removeAll { $0.id == id } }

    /// Moves the method to another compute zone: refused (C17) when a dataset's class may not go there, or when the
    /// rung needs a GPU the zone does not have.
    public mutating func move(to z: String) throws {
        guard let target = zones.first(where: { $0.id == z }) else { throw Refusal.unknownZone("\(z) is not a compute zone") }
        if let first = boundaryProblems(zone: z).first { throw Refusal.boundary("C17 refuses: \(first.message)") }
        if method.needsGPU && !target.gpu { throw Refusal.needs("\(method.title) needs a GPU; \(target.title) has none") }
        zone = z
    }

    /// An exam fail: the method moves one rung up (cheapest first), into a GPU zone the data allows when it needs one.
    @discardableResult
    public mutating func nextMethodUp() -> MethodRung? {
        failed.insert(method)
        guard let next = MethodLadder.pick(failed: failed, verdicts: verdicts) else { return nil }
        method = next
        if next.needsGPU, methodZone?.gpu != true, let z = zones.first(where: { $0.gpu && boundaryProblems(zone: $0.id).isEmpty }) { zone = z.id }
        if next.costPerRun > budgetDollars { budgetDollars = next.costPerRun }
        return next
    }

    /// Everything that stops a run: the boundary, a GPU rung in a zone without one, a hosted run without a dollar cap,
    /// verdicts a rung needs, a held-out kind that is also trained on.
    public var problems: [String] {
        var out = boundaryProblems().map { "C17: \($0.message)" }
        if method.needsGPU && methodZone?.gpu != true { out.append("\(method.title) needs a GPU; \(methodZone?.title ?? zone) has none") }
        if methodZone?.location == "hosted" && budgetDollars <= 0 { out.append("a hosted run needs a dollar cap in the budget frame") }
        if verdicts < method.needsVerdicts { out.append("\(method.title) needs \(method.needsVerdicts) verdicts; there are \(verdicts)") }
        if method.costPerRun > budgetDollars + 1e-9 { out.append("\(method.title) costs $\(String(format: "%.2f", method.costPerRun)) a run; the budget allows $\(String(format: "%.2f", budgetDollars))") }
        if heldOut.isEmpty { out.append("no held-out lane: the exam would grade on data the method trained on") }
        return out
    }

    // MARK: The canvas

    public func graph() -> Graph {
        var blocks: [Block] = [], wires: [GraphWire] = []
        func data(_ id: String, _ kind: BlockKind, _ label: String, _ sub: String, out: String = "rows", inputs: [String] = []) -> Block {
            Block(id: id, kind: kind, typeRef: TypeRef(kind == .data ? .data : .role, id, inputs: inputs, outputs: [out],
                                                       inputDecls: Dictionary(uniqueKeysWithValues: inputs.map { ($0, PortDecl(.any)) }), outputDecls: [out: PortDecl(.any)]),
                  label: label, sub: sub)
        }
        for ds in datasets {
            let kind: BlockKind = ds.kind == .labelNext ? .person : .data
            blocks.append(data("data.\(ds.id)", kind, ds.kind.title, ds.version.map { "@\($0.prefix(8)) · \(ds.dataClass) · \(ds.items)" } ?? "\(ds.dataClass) · \(ds.note.isEmpty ? "\(ds.items)" : ds.note)"))
            wires.append(GraphWire(id: "w.\(ds.id).mix", from: PortRef("data.\(ds.id)", "rows"), to: PortRef("mix", "rows")))
        }
        blocks.append(data("mix", .code, "mix + split", "by docket · no leakage", out: "pairs", inputs: ["rows"]))
        blocks.append(data("held_out", .data, "held out", heldOut.isEmpty ? "none · add one" : heldOut.joined(separator: ", ") + " · never trained on", out: "rows"))
        blocks.append(Block(id: "method", kind: method.blockKind, typeRef: TypeRef(.role, "method", inputs: ["pairs"], outputs: ["model"],
                                                                                   inputDecls: ["pairs": PortDecl(.any)], outputDecls: ["model": PortDecl(.any)]),
                            label: method.title.lowercased(), sub: method.compute))
        blocks.append(Block(id: "exam", kind: .gate, typeRef: TypeRef(.gate, "exam", outputs: ["pass", "fail"]), label: "exam", sub: "\(examSet) · ≥ \(Measure.fmt(bar)) lower bound"))
        blocks.append(Block(id: "registry", kind: .write, typeRef: TypeRef(.write, "registry", inputs: ["model"], inputDecls: ["model": PortDecl(.any)]),
                            label: "registry", sub: "\(registryName) · a new version"))
        blocks.append(Block(id: "plug", kind: .finish, typeRef: TypeRef(.finish, "plug"), label: "plug into emulator", sub: "try in the system"))
        var pairs = GraphWire(id: "w.mix.method", from: PortRef("mix", "pairs"), to: PortRef("method", "pairs"))
        pairs.properties["chip"] = "pairs"
        wires.append(pairs)
        wires.append(GraphWire(id: "w.method.exam", from: PortRef("method", "model"), to: PortRef("exam", "in")))
        wires.append(GraphWire(id: "w.held.exam", from: PortRef("held_out", "rows"), to: PortRef("exam", "in")))
        var pass = GraphWire(id: "w.exam.registry", from: PortRef("exam", "pass"), to: PortRef("registry", "model"))
        pass.properties["chip"] = "pass"
        wires.append(pass)
        var fail = GraphWire(id: "w.exam.fail", from: PortRef("exam", "fail"), to: PortRef("method", "pairs"), isSendBack: true)
        fail.properties["chip"] = "fail → next method up"
        wires.append(fail)
        // The registry's write and the plug-in are one step to the person; the finish line takes the new version.
        wires.append(GraphWire(id: "w.registry.plug", from: PortRef("registry", "model"), to: PortRef("plug", "in")))
        var frames = [GraphFrame(id: "lane:data", kind: .lane, members: datasets.map { "data.\($0.id)" }, properties: ["title": "DATA"]),
                      GraphFrame(id: "lane:held_out", kind: .lane, members: ["held_out"], properties: ["title": "HELD OUT"])]
        if let z = methodZone {
            var props: [String: JSONValue] = ["title": .string("COMPUTE · \(z.title.uppercased()) · \(z.location.uppercased())")]
            if let s = z.strictest { props["class"] = .string(s.rawValue) }
            frames.append(GraphFrame(id: "zone:compute", kind: .zone, members: ["method"], properties: props))
        }
        frames.append(GraphFrame(id: "budget", kind: .budget, members: blocks.map(\.id),
                                 budget: Budget(["minutes": .number(budgetMinutes), "dollars": .number(budgetDollars)])))
        return Graph(blocks: blocks, wires: wires, frames: frames, settings: ["pipeline": .string(id), "for": .string("\(block) in \(recipe)")])
    }

    // MARK: Files

    public func json() -> JSONValue {
        .object([
            "id": .string(id), "for": .object(["block": .string(block), "recipe": .string(recipe)]),
            "datasets": .array(datasets.map { d in
                var o: [String: JSONValue] = ["id": .string(d.id), "kind": .string(d.kind.rawValue), "dataset": .string(d.name),
                                              "class": .string(d.dataClass), "items": .number(Double(d.items))]
                if let v = d.version { o["version"] = .string(v) }
                if !d.note.isEmpty { o["note"] = .string(d.note) }
                return .object(o)
            }),
            "held_out": .array(heldOut.map { .string($0) }), "zone": .string(zone), "method": .string(method.rawValue),
            "failed": .array(MethodRung.allCases.filter(failed.contains).map { .string($0.rawValue) }),
            "exam": .object(["set": .string(examSet), "bar": .number(bar), "measure": "held-out agreement, lower bound"]),
            "budget": .object(["minutes": .number(budgetMinutes), "dollars": .number(budgetDollars)]),
            "registry": .string(registryName), "plug_into": .string(slot),
        ])
    }

    /// The job the pipeline implies, in F2's job shape (C17 reads it like any job).
    public func jobJSON() -> JSONValue {
        .object(["id": .string(id), "template": .string(method.template), "dataset": .string(datasets.first { $0.kind == .synthetic }?.name ?? datasets.first?.name ?? ""),
                 "data_class": .string(dataClass ?? "public"), "target": .string(zone),
                 "command": .string("oneroof train pipeline \(id) (in process: classic model on CPU)"),
                 "budget": .object(["minutes": .number(budgetMinutes), "dollars": .number(budgetDollars)]), "pipeline": .string(file)])
    }

    public func save(project: String) throws {
        try BuildPlaceFiles.write(json(), project: project, rel: file)
        try BuildPlaceFiles.write(jobJSON(), project: project, rel: jobFile)
    }

    /// The pipeline for the matcher, from the project's files: the saved pipeline when there is one, else the default
    /// built from `train/datasets.yaml` (dataset chips hashed from the files), the record and the label-next queue.
    public static func load(project: String, id: String = "matcher-v2", verdicts: Int = 0, labelNext: Int = 0) -> TrainingPipeline {
        let zones = ComputeZone.load(project: project)
        let defs = SystemProjectChecks.read(project, "train/datasets.yaml")?["datasets"]?.array ?? []
        func chip(_ name: String) -> (String?, Int, String, [String]) {
            guard let d = defs.first(where: { $0["id"]?.string == name }) else { return (nil, 0, "public", []) }
            let files = (d["files"]?.array.compactMap(\.string) ?? []).map { (project as NSString).appendingPathComponent($0) }
            let v = DatasetVersion.make(name: name, files: files, dataClass: d["class"]?.string ?? "public")
            return (v?.hash, v?.items ?? 0, d["class"]?.string ?? "public", d["held_out_kinds"]?.array.compactMap(\.string) ?? [])
        }
        if let saved = SystemProjectChecks.read(project, "train/pipelines/\(id).yaml") {
            let ds = (saved["datasets"]?.array ?? []).compactMap { d -> PipelineDataset? in
                guard let k = d["kind"]?.string.flatMap(PipelineDataset.Kind.init(rawValue:)), let name = d["dataset"]?.string else { return nil }
                if k == .labels {   // LAB-2803: counted from the labels file as it is now
                    let n = LabelsSource.trainLabels(project: project, file: name).count
                    return PipelineDataset(id: d["id"]?.string ?? "labels", kind: .labels, name: name, dataClass: d["class"]?.string ?? "confidential", items: n,
                                           version: FileManager.default.contents(atPath: (project as NSString).appendingPathComponent(name)).map(ProjectManifest.sha256),
                                           note: d["note"]?.string ?? "")
                }
                if k == .pack {   // LAB-2804: counted from the pack as it is now
                    let path = (project as NSString).appendingPathComponent(name)
                    return PipelineDataset(id: d["id"]?.string ?? "pack", kind: .pack, name: name, dataClass: d["class"]?.string ?? "public",
                                           items: MatcherPack.load(path: path)?.rows.count ?? 0,
                                           version: FileManager.default.contents(atPath: path).map(ProjectManifest.sha256), note: d["note"]?.string ?? "")
                }
                let c = chip(name)
                return PipelineDataset(id: d["id"]?.string ?? k.rawValue, kind: k, name: name, dataClass: d["class"]?.string ?? c.2,
                                       items: c.0 == nil ? Int(d["items"]?.double ?? 0) : c.1, version: c.0 ?? d["version"]?.string, note: d["note"]?.string ?? "")
            }
            return TrainingPipeline(id: id, block: saved["for"]?["block"]?.string ?? "matcher", recipe: saved["for"]?["recipe"]?.string ?? "docket-change-to-action",
                                    datasets: ds, heldOut: saved["held_out"]?.array.compactMap(\.string) ?? [], zones: zones,
                                    zone: saved["zone"]?.string ?? "thisMac", method: saved["method"]?.string.flatMap(MethodRung.init(rawValue:)) ?? .classic,
                                    failed: Set(saved["failed"]?.array.compactMap { $0.string.flatMap(MethodRung.init(rawValue:)) } ?? []), verdicts: verdicts,
                                    examSet: saved["exam"]?["set"]?.string ?? "dockets", bar: saved["exam"]?["bar"]?.double ?? 0.70,
                                    budgetMinutes: saved["budget"]?["minutes"]?.double ?? 30, budgetDollars: saved["budget"]?["dollars"]?.double ?? 0,
                                    registryName: saved["registry"]?.string ?? "matcher", slot: saved["plug_into"]?.string ?? "matcher")
        }
        let pairsName = defs.first { ($0["id"]?.string ?? "").contains("matcher") }?["id"]?.string ?? "matcher-pairs"
        let c = chip(pairsName)
        let job = SystemProjectChecks.read(project, "train/jobs/matcher-finetune.yaml")
        return TrainingPipeline(
            id: id, block: "matcher", recipe: "docket-change-to-action",
            datasets: [
                PipelineDataset(id: "record_export", kind: .recordExport, name: "record-export", dataClass: "confidential", items: 0, note: "scrubbed, de-duplicated"),
                PipelineDataset(id: "label_next", kind: .labelNext, name: "label-next", dataClass: "confidential", items: labelNext, note: "disagreements first"),
                PipelineDataset(id: "pairs", kind: .synthetic, name: pairsName, dataClass: c.2, items: c.1, version: c.0, note: "the cross-encoder's labels"),
            ] + [LabelsSource.dataset(project: project, queue: LabellingQueue.load(project: project))].compactMap { $0 }   // LAB-2803, only once labels exist
              + packDatasets(project: project),   // LAB-2804, only when the project holds a pack
            heldOut: c.3.isEmpty ? ["NERC"] : c.3, zones: zones, zone: zones.first { $0.location == "local" }?.id ?? "thisMac", verdicts: verdicts,
            examSet: "dockets", budgetMinutes: job?["budget"]?["minutes"]?.double ?? 30, registryName: "matcher", slot: "matcher")
    }
}

extension TrainingPipeline {
    /// LAB-2804: one dataset per features-only pack in `train/packs/` (none in Acme's reference, so its pipeline is unchanged).
    static func packDatasets(project: String) -> [PipelineDataset] {
        MatcherPack.files(project: project).compactMap { rel in
            let path = (project as NSString).appendingPathComponent(rel)
            guard let pack = MatcherPack.load(path: path) else { return nil }
            return PipelineDataset(id: "pack." + pack.name, kind: .pack, name: rel, dataClass: pack.dataClass, items: pack.rows.count,
                                   version: FileManager.default.contents(atPath: path).map(ProjectManifest.sha256), note: "features only · the lab's recorded answers")
        }
    }
}

// MARK: - Running a pipeline (classic rung, on this Mac)

public struct PipelineRunResult: Equatable, Sendable {
    public var trainPairs: Int
    public var examPairs: Int
    public var heldOutDockets: [String]
    /// Held-out agreement with the teacher's label.
    public var agreement: Rate
    /// Of the held-out pairs the teacher called material, how many the model called material.
    public var materialRecall: Rate
    public var verdict: BarVerdict
    public var bar: Double
    public var weightsPath: String?
    public var registered: ModelVersion?
    public var plugged: Bool
    public var seconds: Double
    public var refused: String?
    /// LAB-2803: what the collected labels did (nil when the pipeline reads none).
    public var labels: LabelUse? = nil
    /// LAB-2804: pairs kept out of training (the role's conformance fixtures, the samples' dockets), rows from packs,
    /// the fitted temperature, and the held-out calibration error (bootstrap interval).
    public var excludedFixtures = 0
    public var excludedSampleDockets = 0
    public var packRows = 0
    public var temperature: Double?
    public var ece: Measure?

    public var line: String {
        if let r = refused { return r }
        var out = baseLine
        if excludedFixtures + excludedSampleDockets > 0 {
            out += " · kept out of training: \(excludedFixtures) fixture pair(s), \(excludedSampleDockets) pair(s) on the samples' dockets"
        }
        if packRows > 0 { out += " · \(packRows) pack row(s)" }
        if let l = labels { out += " · " + l.line }
        return out
    }

    var baseLine: String {
        let a = Measure(agreement)?.line ?? "—"
        switch verdict {
        case .passes:
            return "held-out agreement \(a) · bar \(Measure.fmt(bar)) · registered \(registered.map { "\($0.name) v\($0.version)" } ?? "—")\(plugged ? " · plugged into the emulator" : "")"
        default:
            return "held-out agreement \(a) · bar \(Measure.fmt(bar)) · \(verdict.rawValue): the exam sends it one rung up"
        }
    }
}

public enum PipelineRunner {
    /// The registry a project's pipelines write: `train/registry.json` in the project (Ship pins from it). The first
    /// time, the model the recipe already names becomes v1, so the new one is v2.
    public static func registry(project: String) -> ModelRegistry { ModelRegistry(file: (project as NSString).appendingPathComponent("train/registry.json")) }

    /// Trains the classic rung on CPU, examines it on the held-out dockets, registers it when it clears the bar, writes
    /// the predictor and plugs it into the emulator's slot. Only the classic rung runs here; a GPU rung is refused with
    /// what it would need (One Roof starts jobs on this Mac only, F2 `TrainJob.problems`).
    public static func run(_ p: TrainingPipeline, project: String, engine: EmulatorEngine, readOnly: Bool = false,
                           python: String = "/usr/bin/env", now: Date = Date()) -> PipelineRunResult {
        let t0 = Date()
        var res = PipelineRunResult(trainPairs: 0, examPairs: 0, heldOutDockets: [], agreement: Rate(0, 0), materialRecall: Rate(0, 0),
                                    verdict: .noData, bar: p.bar, weightsPath: nil, registered: nil, plugged: false, seconds: 0, refused: nil)
        if readOnly { res.refused = "The reference is read-only: copy it to a new project to train."; return res }
        if let first = p.problems.first { res.refused = "Not run: \(first)"; return res }
        guard p.method == .classic else {
            res.refused = "\(p.method.title) runs on a GPU in \(p.methodZone?.title ?? p.zone): One Roof starts jobs on this Mac only; copy the job's command to that zone's console"
            return res
        }
        var all = MatcherDataset.pairs(engine: engine, role: p.slot)
        // LAB-2803: each collected-labels dataset the pipeline reads puts the people's labels on the training pairs.
        for ds in p.datasets where ds.kind == .labels {
            let (relabelled, use) = LabelsSource.apply(LabelsSource.trainLabels(project: project, file: ds.name), to: all, engine: engine, heldOut: p.heldOut)
            all = relabelled
            res.labels = use
        }
        let (split, exam) = MatcherDataset.split(all, heldOut: p.heldOut)
        // LAB-2804: the plug-in exam (conformance fixtures) and the trials' inputs (the samples' dockets) never train.
        let ex = MatcherDataset.Exclusions.load(engine: engine, role: p.slot).apply(split)
        let train = ex.kept
        res.excludedFixtures = ex.fixtures; res.excludedSampleDockets = ex.samples
        var extra: [MatcherRow] = []
        for ds in p.datasets where ds.kind == .pack {
            if let pack = MatcherPack.load(path: (project as NSString).appendingPathComponent(ds.name)) { extra += pack.training(heldOut: p.heldOut) }
        }
        res.packRows = extra.count
        res.trainPairs = train.count; res.examPairs = exam.count
        res.heldOutDockets = Array(Set(exam.map(\.docket))).sorted()
        guard !train.isEmpty, !exam.isEmpty else { res.refused = "Not run: \(train.isEmpty ? "no training pairs" : "no held-out pairs") in \(p.datasets.first { $0.kind == .synthetic }?.name ?? "the dataset")"; return res }
        let model = ClassicMatcherModel.train(train, extra: extra, dataset: p.datasets.first { $0.kind == .synthetic }.map { "\($0.name)@\($0.version?.prefix(12) ?? "")" } ?? "")
        res.temperature = model.temperature
        var agree = 0, matN = 0, matK = 0
        var calib: [(confidence: Double, correct: Bool)] = []
        for e in exam {
            let (got, scores) = model.predict(old: e.old, new: e.new)
            if got == e.label { agree += 1 }
            if e.label == "material" { matN += 1; if got == "material" { matK += 1 } }
            calib.append((scores.values.max() ?? 0, got == e.label))
        }
        res.agreement = Rate(agree, exam.count)
        res.materialRecall = Rate(matK, matN)
        res.ece = Measure.ece(calib)
        res.verdict = BarVerdict.judge(Measure(res.agreement), bar: p.bar, .atLeast)
        guard res.verdict == .passes else { res.seconds = Date().timeIntervalSince(t0); return res }

        // Registry: v1 is the model the recipe names today (models.yaml), so the trained one is v2.
        let reg = registry(project: project)
        if !reg.all().contains(where: { $0.name == p.registryName }) {
            let current = SystemProjectChecks.read(project, "models.yaml")?["models"]?.array.first { ($0["kind"]?.string ?? "") == "classic" }
            let id = current?["id"]?.string ?? "ed-minilm-l6-3way", ver = current?["versions"]?.array.last?.string ?? "int8-23MB"
            reg.register(name: p.registryName, artifact: "models.yaml:\(id)@\(ver)", dataset: nil, job: nil, exams: [:], now: now)
        }
        let next = (reg.all().filter { $0.name == p.registryName }.map(\.version).max() ?? 0) + 1
        let dir = (project as NSString).appendingPathComponent("train/models/\(p.registryName)-v\(next)")
        do {
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]
            try e.encode(model).write(to: URL(fileURLWithPath: dir + "/weights.json"), options: .atomic)
            try Data(ClassicMatcherModel.predictorScript.utf8).write(to: URL(fileURLWithPath: dir + "/predict.py"), options: .atomic)
        } catch { res.refused = "Could not write the model: \(error.localizedDescription)"; return res }
        res.weightsPath = dir + "/weights.json"
        res.registered = reg.register(name: p.registryName, artifact: "train/models/\(p.registryName)-v\(next)/weights.json",
                                      dataset: p.datasets.first { $0.kind == .synthetic }.map { "\($0.name)@\($0.version ?? "")" }, job: p.id,
                                      exams: ["held_out_agreement": res.agreement.rate ?? 0, "held_out_agreement_lo": res.agreement.lo ?? 0,
                                              "material_recall": res.materialRecall.rate ?? 0, "ece": res.ece?.value ?? 0], now: now)
        // LAB-2797: the registry and the model folder get manifest entries (path, class, source, licence, hash, size), so a
        // copy's manifest check stays green after Train writes. Nothing is written for a project without a manifest.
        let rel = "train/models/\(p.registryName)-v\(next)"
        do {
            try ProjectManifest.refresh(project: project, paths: ["train/registry.json", rel + "/weights.json", rel + "/predict.py"],
                                        fallback: { ProjectManifest.Entry(path: $0, dataClass: "synthetic", source: "trained in One Roof's Train pipeline (\(p.id))",
                                                                          licence: "same as One Roof") })
        } catch { res.refused = "Registered, but the manifest was not written: \(error.localizedDescription)" }
        // Plug into the emulator: the slot contract (one JSON request in, one JSON answer out).
        let argv = python == "/usr/bin/env" ? ["python3", dir + "/predict.py", dir + "/weights.json"] : [python, dir + "/predict.py", dir + "/weights.json"]
        // LAB-2804: persistent, so one python process answers the whole run instead of one start per pair.
        let put = engine.handle(method: "PUT", path: "/emulator/slots/\(p.slot)",
                                body: .object(["kind": "command", "command": .array(argv.map { .string($0) }), "timeout": 20, "persistent": true]))
        res.plugged = (200..<300).contains(put.status)
        if !res.plugged { res.refused = "Registered, but the emulator refused the slot: \(put.json?["detail"]?.string ?? "\(put.status)")" }
        res.seconds = Date().timeIntervalSince(t0)
        return res
    }
}

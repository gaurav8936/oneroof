import Foundation

// LAB-2481 · Train: the studio side of the training system. Jobs (a command, where it may run, its budget), datasets
// with content hashes, the model registry with lineage and exam results, record export, and what to label next. One
// Roof does not contain trainers: a job runs the project's own command on the target its data allows.

/// Where a job may run. The data boundary decides which targets a dataset allows.
public enum ComputeTarget: String, Codable, CaseIterable, Sendable {
    case thisMac, hostedGPU, customer

    public var title: String {
        switch self { case .thisMac: return "This Mac (CPU / GPU)"; case .hostedGPU: return "Hosted GPU"; case .customer: return "Inside the customer" }
    }
}

/// The data class of a dataset (as the system's controls name them) and where it may be trained.
public enum DataBoundary {
    public static func allowed(_ dataClass: String) -> [ComputeTarget] {
        switch dataClass.lowercased() {
        case "public", "synthetic": return [.thisMac, .hostedGPU, .customer]
        case "confidential": return [.thisMac, .customer]
        default: return [.customer]   // restricted or unknown: only where the data lives
        }
    }
}

/// A kind of training job, with the command it starts from (the project's own script, edited per job).
public struct JobTemplate: Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    /// The blueprint capability it serves.
    public var capability: String
    public var command: String
    public var note: String

    public static let all: [JobTemplate] = [
        JobTemplate(id: "classic", title: "Classic model (classifier, cross-encoder, reranker)", capability: "Classic ML",
                    command: "python train.py --task cross-encoder --data {dataset} --out {out}", note: "CPU is enough for small models (24 min for the 3-way cross-encoder)"),
        JobTemplate(id: "finetune", title: "Fine-tune (SFT, full or LoRA)", capability: "Pre-training and fine-tuning",
                    command: "python finetune.py --base {base} --data {dataset} --lora --out {out}", note: "after the data fixes; GPU"),
        JobTemplate(id: "pretrain", title: "Continued domain pre-training", capability: "Pre-training and fine-tuning",
                    command: "python pretrain.py --base {base} --corpus {dataset} --out {out}", note: "largest cost; last resort"),
        JobTemplate(id: "preference", title: "Preference / RL from reviewer verdicts", capability: "Preference and RL",
                    command: "python preference.py --base {base} --pairs {dataset} --reward verifiable --out {out}", note: "rewards: citation verifies, field matches"),
        JobTemplate(id: "distil", title: "Distil and quantise", capability: "Distil and quantise",
                    command: "python distil.py --teacher {base} --data {dataset} --export int8 --out {out}", note: "int8 / 4-bit export for CPU serving"),
    ]
}

/// A version of a dataset: its files, their combined content hash, its data class and splits.
public struct DatasetVersion: Codable, Equatable, Identifiable, Sendable {
    public var id: String { "\(name)@\(hash.prefix(12))" }
    public var name: String
    public var hash: String
    public var files: [String]
    public var items: Int
    public var dataClass: String
    /// Kinds held out of training (they test generalisation honestly).
    public var heldOut: [String]
    public var createdAt: Date

    /// Hash every file's bytes in path order (sha256 of the files' own hashes); items = lines in .jsonl files.
    public static func make(name: String, files: [String], dataClass: String, heldOut: [String] = [], now: Date = Date()) -> DatasetVersion? {
        let sorted = files.sorted()
        var items = 0, parts: [String] = []
        for f in sorted {
            guard let d = FileManager.default.contents(atPath: f) else { return nil }
            if f.hasSuffix(".jsonl") { items += d.split(separator: UInt8(ascii: "\n")).filter { !$0.isEmpty }.count }
            parts.append(sha256Hex(d))
        }
        let hash = sha256Hex(Data(parts.joined().utf8))
        return DatasetVersion(name: name, hash: hash, files: sorted, items: items, dataClass: dataClass, heldOut: heldOut, createdAt: now)
    }
}

/// A training job and its run.
public struct TrainJob: Codable, Equatable, Identifiable, Sendable {
    public enum Status: String, Codable, Sendable { case draft, running, done, failed, stopped }

    public var id: String
    public var title: String
    public var template: String
    public var command: String
    public var dir: String
    public var dataset: String?
    public var dataClass: String
    public var target: ComputeTarget
    public var budgetMinutes: Int
    public var budgetDollars: Double
    public var status: Status
    public var startedAt: Date?
    public var finishedAt: Date?
    public var exitCode: Int32?
    public var logTail: String
    /// Numbers the job printed as `METRIC name=value` lines.
    public var metrics: [String: Double]

    public init(id: String = UUID().uuidString, title: String, template: String, command: String, dir: String, dataset: String? = nil,
                dataClass: String = "public", target: ComputeTarget = .thisMac, budgetMinutes: Int = 60, budgetDollars: Double = 0) {
        self.id = id; self.title = title; self.template = template; self.command = command; self.dir = dir; self.dataset = dataset
        self.dataClass = dataClass; self.target = target; self.budgetMinutes = budgetMinutes; self.budgetDollars = budgetDollars
        self.status = .draft; self.startedAt = nil; self.finishedAt = nil; self.exitCode = nil; self.logTail = ""; self.metrics = [:]
    }

    /// Why it cannot start, in plain words.
    public var problems: [String] {
        var out: [String] = []
        if command.trimmingCharacters(in: .whitespaces).isEmpty { out.append("no command") }
        if command.contains("{") { out.append("fill the {placeholders} in the command") }
        if !DataBoundary.allowed(dataClass).contains(target) {
            out.append("\(dataClass) data may train only on: " + DataBoundary.allowed(dataClass).map(\.title).joined(separator: ", "))
        }
        if budgetMinutes <= 0 { out.append("budget needs minutes") }
        if target == .hostedGPU && budgetDollars <= 0 { out.append("a hosted GPU job needs a dollar cap") }
        if target != .thisMac { out.append("\(target.title) runs from its own console for now: copy the command (One Roof starts jobs on this Mac)") }
        if !FileManager.default.fileExists(atPath: dir) { out.append("the folder \(dir) does not exist") }
        return out
    }

    /// `METRIC loss=0.31` lines in the output become metrics.
    public static func metrics(in output: String) -> [String: Double] {
        var out: [String: Double] = [:]
        for line in output.components(separatedBy: .newlines) where line.hasPrefix("METRIC ") {
            for pair in line.dropFirst(7).split(separator: " ") {
                let kv = pair.split(separator: "=", maxSplits: 1)
                if kv.count == 2, let v = Double(kv[1]) { out[String(kv[0])] = v }
            }
        }
        return out
    }

    public var minutes: Double? { startedAt.map { (finishedAt ?? Date()).timeIntervalSince($0) / 60 } }
}

/// Two runs side by side: settings, data, metrics (the union of names), time and cost.
public struct Comparison: Equatable, Sendable {
    public struct Row: Equatable, Sendable { public var name: String; public var a: String; public var b: String; public var differs: Bool }
    public var rows: [Row]

    public static func of(_ a: TrainJob, _ b: TrainJob) -> Comparison {
        func r(_ n: String, _ x: String, _ y: String) -> Row { Row(name: n, a: x, b: y, differs: x != y) }
        var rows = [r("template", a.template, b.template), r("command", a.command, b.command), r("dataset", a.dataset ?? "—", b.dataset ?? "—"),
                    r("target", a.target.title, b.target.title), r("status", a.status.rawValue, b.status.rawValue),
                    r("minutes", a.minutes.map { String(format: "%.1f", $0) } ?? "—", b.minutes.map { String(format: "%.1f", $0) } ?? "—")]
        for k in Set(a.metrics.keys).union(b.metrics.keys).sorted() {
            rows.append(r(k, a.metrics[k].map { String(format: "%.4g", $0) } ?? "—", b.metrics[k].map { String(format: "%.4g", $0) } ?? "—"))
        }
        return Comparison(rows: rows)
    }
}

/// A model version in the registry: what it was trained from, how, and how it scored. Ship takes only from here.
public struct ModelVersion: Codable, Equatable, Identifiable, Sendable {
    public var id: String { "\(name):v\(version)" }
    public var name: String
    public var version: Int
    public var artifact: String
    public var dataset: String?
    public var job: String?
    public var parent: String?
    public var exams: [String: Double]
    public var createdAt: Date
}

public struct ModelRegistry: Sendable {
    public let file: String
    public init(file: String = Workspace.appSupport + "/studio-registry.json") { self.file = file }

    public func all() -> [ModelVersion] {
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
        return ((try? Data(contentsOf: URL(fileURLWithPath: file))).flatMap { try? d.decode([ModelVersion].self, from: $0) } ?? [])
            .sorted { ($0.name, $0.version) < ($1.name, $1.version) }
    }

    /// Register the next version of `name`; its parent is the previous version.
    @discardableResult
    public func register(name: String, artifact: String, dataset: String?, job: String?, exams: [String: Double], now: Date = Date()) -> ModelVersion {
        var list = all()
        let prev = list.filter { $0.name == name }.max { $0.version < $1.version }
        let v = ModelVersion(name: name, version: (prev?.version ?? 0) + 1, artifact: artifact, dataset: dataset, job: job,
                             parent: prev?.id, exams: exams, createdAt: now)
        list.append(v)
        save(list)
        return v
    }

    /// The chain back from a version to its first.
    public func lineage(_ id: String) -> [ModelVersion] {
        let byId = Dictionary(uniqueKeysWithValues: all().map { ($0.id, $0) })
        var out: [ModelVersion] = [], cur = byId[id]
        while let c = cur, !out.contains(c) { out.append(c); cur = c.parent.flatMap { byId[$0] } }
        return out
    }

    func save(_ list: [ModelVersion]) {
        try? FileManager.default.createDirectory(atPath: (file as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]; e.dateEncodingStrategy = .iso8601
        if let d = try? e.encode(list) { try? d.write(to: URL(fileURLWithPath: file), options: .atomic) }
    }
}

/// Jobs and datasets kept in One Roof's data folder.
public struct TrainStore: Sendable {
    public let dir: String
    public init(dir: String = Workspace.appSupport + "/studio-train") { self.dir = dir }

    func write<T: Encodable>(_ v: T, _ name: String) {
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]; e.dateEncodingStrategy = .iso8601
        if let d = try? e.encode(v) { try? d.write(to: URL(fileURLWithPath: "\(dir)/\(name)"), options: .atomic) }
    }

    func read<T: Decodable>(_ t: T.Type, _ name: String) -> T? {
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
        return (try? Data(contentsOf: URL(fileURLWithPath: "\(dir)/\(name)"))).flatMap { try? d.decode(t, from: $0) }
    }

    public func jobs() -> [TrainJob] { (read([TrainJob].self, "jobs.json") ?? []).sorted { ($0.startedAt ?? .distantFuture) > ($1.startedAt ?? .distantFuture) } }
    public func save(_ job: TrainJob) { var l = read([TrainJob].self, "jobs.json") ?? []; l.removeAll { $0.id == job.id }; l.append(job); write(l, "jobs.json") }
    public func datasets() -> [DatasetVersion] { (read([DatasetVersion].self, "datasets.json") ?? []).sorted { $0.createdAt > $1.createdAt } }
    public func save(_ ds: DatasetVersion) { var l = read([DatasetVersion].self, "datasets.json") ?? []; l.removeAll { $0.id == ds.id }; l.append(ds); write(l, "datasets.json") }
}

/// Run a job on this Mac with its budget: stopped when the minutes run out.
public enum TrainRunner {
    public static func run(_ job: TrainJob) -> TrainJob {
        var j = job
        j.startedAt = Date(); j.status = .running
        let r = FactoryShell.finishLine(job.command, in: job.dir, timeout: Double(job.budgetMinutes) * 60)
        j.finishedAt = Date(); j.exitCode = r.exitCode; j.logTail = r.outputTail; j.metrics = TrainJob.metrics(in: r.outputTail)
        j.status = r.exitCode == 0 ? .done : r.exitCode == 124 ? .stopped : .failed
        return j
    }
}

/// The record, out of the runtime for training: one JSON line per work record, de-duplicated, with personal data
/// scrubbed from every text field.
public enum RecordExport {
    static let email = try! NSRegularExpression(pattern: #"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#)
    static let phone = try! NSRegularExpression(pattern: #"\+?\d[\d ().-]{7,}\d"#)
    static let iban = try! NSRegularExpression(pattern: #"\b[A-Z]{2}\d{2}[A-Z0-9]{10,30}\b"#)

    public static func scrub(_ s: String) -> String {
        var t = s
        for (re, tag) in [(email, "[email]"), (iban, "[account]"), (phone, "[phone]")] {
            t = re.stringByReplacingMatches(in: t, range: NSRange(t.startIndex..., in: t), withTemplate: tag)
        }
        return t
    }

    static func scrubbed(_ v: JSONValue) -> JSONValue {
        switch v {
        case .string(let s): return .string(scrub(s))
        case .array(let a): return .array(a.map(scrubbed))
        case .object(let o): return .object(o.mapValues(scrubbed))
        default: return v
        }
    }

    /// JSONL text and how many rows were dropped as duplicates (same id, or same content without an id).
    public static func jsonl(_ rows: [JSONValue]) -> (text: String, kept: Int, duplicates: Int) {
        var seen = Set<String>(), lines: [String] = []
        for r in rows {
            let s = scrubbed(r)
            let key = s["id"]?.string ?? s.text
            if seen.contains(key) { continue }
            seen.insert(key); lines.append(s.text)
        }
        return (lines.joined(separator: "\n") + (lines.isEmpty ? "" : "\n"), lines.count, rows.count - lines.count)
    }
}

/// What to label next: the cases where a person corrected or rejected the system first, then escalations, then the
/// rest of the review queue (strongest signal for the least labelling).
public enum ActiveLearning {
    public struct Item: Equatable, Sendable { public var caseId: String; public var why: String; public var priority: Int; public var text: String }

    public static func queue(cases: [JSONValue], work: [JSONValue]) -> [Item] {
        var verdict: [String: String] = [:]
        for w in work where (w["kind"]?.string ?? "").contains("decision") {
            if let c = w["case_id"]?.string, let r = w["result"]?.string { verdict[c] = r }
        }
        var out: [Item] = []
        for c in cases {
            guard let id = c["id"]?.string else { continue }
            let text = c["text"]?.string ?? ""
            if let v = verdict[id], v != "approve" { out.append(Item(caseId: id, why: "a person said \(v)", priority: 0, text: text)) }
            else if c["state"]?.string == "needs_review" { out.append(Item(caseId: id, why: "waiting for a reviewer", priority: 2, text: text)) }
            else if c["state"]?.string == "with_person" { out.append(Item(caseId: id, why: "routed to a person", priority: 1, text: text)) }
        }
        return out.sorted { ($0.priority, $0.caseId) < ($1.priority, $1.caseId) }
    }
}

/// Bundles downloaded from a system, kept by version so the previous one is one install away (Ship › Bundles).
public struct BundleStore: Sendable {
    public let dir: String
    public init(dir: String = Workspace.appSupport + "/studio-bundles") { self.dir = dir }

    public func save(_ data: Data, system: String, version: String) throws -> String {
        let folder = "\(dir)/\(system)"
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let path = "\(folder)/\(version).tar.gz"
        try data.write(to: URL(fileURLWithPath: path), options: .atomic)
        return path
    }

    /// Newest first: (version, path, bytes, date).
    public func list(system: String) -> [(version: String, path: String, bytes: Int, at: Date)] {
        let folder = "\(dir)/\(system)", fm = FileManager.default
        return ((try? fm.contentsOfDirectory(atPath: folder)) ?? []).filter { $0.hasSuffix(".tar.gz") }.compactMap { f in
            let p = "\(folder)/\(f)", a = (try? fm.attributesOfItem(atPath: p)) ?? [:]
            return (String(f.dropLast(7)), p, (a[.size] as? Int) ?? 0, (a[.modificationDate] as? Date) ?? .distantPast)
        }.sorted { $0.at > $1.at }
    }
}

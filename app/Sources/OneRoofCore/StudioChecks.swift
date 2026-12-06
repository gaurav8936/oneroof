import Foundation

// LAB-ONEROOF-STUDIO · the studio's own logic for Intake (the request shape), Evals (metrics with intervals, gates)
// and Ship (what a package must hold before it is promoted). Pure; the places call it on what a system returns.

// MARK: Intake · request schema (LAB-2477)

/// The request every channel is normalised into, checked before it leaves One Roof.
public struct IntakeRequest: Equatable, Sendable {
    public static let channels = ["rest", "upload", "mailbox", "webhook"]
    public static let maxText = 20_000
    public static let maxAttachmentBytes = 25 * 1024 * 1024

    public var channel: String
    public var text: String
    public var sender: String
    /// Local files to attach (upload, mailbox).
    public var attachments: [String]

    public init(channel: String = "rest", text: String, sender: String = "", attachments: [String] = []) {
        self.channel = channel; self.text = text; self.sender = sender; self.attachments = attachments
    }

    /// What is wrong with it, in plain words; empty = it can be sent.
    public func problems(fileSize: (String) -> Int? = { (try? FileManager.default.attributesOfItem(atPath: $0)[.size] as? Int) ?? nil }) -> [String] {
        var out: [String] = []
        if !Self.channels.contains(channel) { out.append("channel must be one of \(Self.channels.joined(separator: ", "))") }
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty && attachments.isEmpty { out.append("a request needs text or an attachment") }
        if text.count > Self.maxText { out.append("text is over \(Self.maxText) characters") }
        if channel == "mailbox" && !sender.contains("@") { out.append("a mailbox request needs the sender's address") }
        if channel == "upload" && attachments.isEmpty { out.append("an upload needs a file") }
        for a in attachments {
            guard let n = fileSize(a) else { out.append("cannot read \((a as NSString).lastPathComponent)"); continue }
            if n > Self.maxAttachmentBytes { out.append("\((a as NSString).lastPathComponent) is over 25 MB") }
        }
        return out
    }

    /// The JSON body: attachments go as base64 with their name and type.
    public func body(read: (String) -> Data? = { FileManager.default.contents(atPath: $0) }) -> JSONValue {
        var o: [String: JSONValue] = ["channel": .string(channel), "text": .string(text)]
        if !sender.isEmpty { o["sender"] = .string(sender) }
        let files: [JSONValue] = attachments.compactMap { p in
            guard let d = read(p) else { return nil }
            let name = (p as NSString).lastPathComponent
            let type = name.lowercased().hasSuffix(".pdf") ? "application/pdf" : "application/octet-stream"
            return .object(["filename": .string(name), "content_type": .string(type), "content_b64": .string(d.base64EncodedString())])
        }
        if !files.isEmpty { o["attachments"] = .array(files) }
        return .object(o)
    }
}

// MARK: Evals · metrics with intervals (LAB-2480)

/// A rate with its 95% Wilson interval and sample size: no rate is ever shown without both.
public struct Rate: Equatable, Sendable, Codable {
    public var k: Int
    public var n: Int
    public var rate: Double? { n == 0 ? nil : Double(k) / Double(n) }
    public var lo: Double?
    public var hi: Double?

    public init(_ k: Int, _ n: Int, z: Double = 1.96) {
        self.k = k; self.n = n
        guard n > 0 else { lo = nil; hi = nil; return }
        let p = Double(k) / Double(n), nn = Double(n), z2 = z * z
        let centre = (p + z2 / (2 * nn)) / (1 + z2 / nn)
        let half = z * ((p * (1 - p) / nn + z2 / (4 * nn * nn)).squareRoot()) / (1 + z2 / nn)
        lo = max(0, centre - half); hi = min(1, centre + half)
    }

    /// "92% (85–96%, n=152)" or "— (n=0)".
    public var line: String {
        guard let r = rate, let lo, let hi else { return "— (n=0)" }
        let f = { (x: Double) in String(Int((x * 100).rounded())) }
        return "\(f(r))% (\(f(lo))–\(f(hi))%, n=\(n))"
    }
}

public enum StudioMetrics {
    public struct Confusion: Equatable, Sendable {
        public var tp = 0, fp = 0, fn = 0, tn = 0
        public init(tp: Int = 0, fp: Int = 0, fn: Int = 0, tn: Int = 0) { self.tp = tp; self.fp = fp; self.fn = fn; self.tn = tn }
        public var precision: Rate { Rate(tp, tp + fp) }
        public var recall: Rate { Rate(tp, tp + fn) }
        public var f1: Double? {
            guard let p = precision.rate, let r = recall.rate, p + r > 0 else { return nil }
            return 2 * p * r / (p + r)
        }
    }

    /// Multi-label sets per item (intents): micro-averaged counts.
    public static func confusion(expected: [Set<String>], predicted: [Set<String>]) -> Confusion {
        var c = Confusion()
        for (e, p) in zip(expected, predicted) {
            c.tp += e.intersection(p).count; c.fp += p.subtracting(e).count; c.fn += e.subtracting(p).count
            if e.isEmpty && p.isEmpty { c.tn += 1 }
        }
        return c
    }

    /// Expected calibration error: stated confidence vs how often it was right, in `bins` equal-width bins.
    public static func ece(_ items: [(confidence: Double, correct: Bool)], bins: Int = 10) -> Double? {
        guard !items.isEmpty else { return nil }
        var sum = 0.0
        for b in 0..<bins {
            let lo = Double(b) / Double(bins), hi = Double(b + 1) / Double(bins)
            let inBin = items.filter { $0.confidence >= lo && ($0.confidence < hi || (b == bins - 1 && $0.confidence <= hi)) }
            guard !inBin.isEmpty else { continue }
            let conf = inBin.map(\.confidence).reduce(0, +) / Double(inBin.count)
            let acc = Double(inBin.filter(\.correct).count) / Double(inBin.count)
            sum += Double(inBin.count) / Double(items.count) * abs(conf - acc)
        }
        return sum
    }

    /// Silent errors: wrong answers given with high confidence and no escalation (the worst kind).
    public static func silentErrors(_ items: [(confidence: Double, correct: Bool, escalated: Bool)], above: Double = 0.85) -> Rate {
        Rate(items.filter { !$0.correct && !$0.escalated && $0.confidence >= above }.count, items.count)
    }

    /// Results kept apart by source: synthetic and real are never pooled into one number.
    public static func bySource<T>(_ items: [T], source: (T) -> String, ok: (T) -> Bool) -> [(source: String, rate: Rate)] {
        Dictionary(grouping: items, by: source).sorted { $0.key < $1.key }.map { ($0.key, Rate($0.value.filter(ok).count, $0.value.count)) }
    }
}

/// A system's exam run, read from `/evals`: each metric with its interval, the must-pass bars and the verdict.
public struct ExamRun: Equatable, Sendable {
    public struct Metric: Equatable, Sendable {
        public var name: String
        public var rate: Rate
        /// The bar it must meet, when the set has one.
        public var mustPass: Double?
        /// nil when there is no bar or no data.
        /// A bar named `…_max` (for the metric without the suffix) is a ceiling: the rate must stay under it.
        public var ceiling = false
        public var isCeiling: Bool { ceiling || name.hasSuffix("_max") }
        /// D93: a floor of exactly 1.0: every item must pass (the point rate already says so: k = n).
        /// LAB-2820: and a ceiling of exactly 0: no item may fail (the point rate already says so: k = 0).
        public var everyItem: Bool { isCeiling ? mustPass == 0 : mustPass == 1.0 }
        public var meets: Bool? {
            guard let bar = mustPass else { return nil }
            guard let r = rate.rate else { return false }
            return isCeiling ? r <= bar : r >= bar
        }
    }

    public var set: String
    public var id: String?
    public var at: Date?
    public var metrics: [Metric]
    /// The system's own verdict.
    public var passed: Bool?

    /// From one `/evals` set (`{id, must_pass, last_run: {metrics: {name: {k, n, …}}, passed}}`).
    public static func from(set s: JSONValue) -> ExamRun? {
        guard let name = s["id"]?.string else { return nil }
        let raw = s["must_pass"]?.object.compactMapValues(\.double) ?? [:]
        let run = s["last_run"]
        let measured = run?["metrics"]?.object ?? [:]
        // `x_max: 0.01` is a ceiling on metric `x` (when `x` is what is measured).
        var bars: [String: Double] = [:], ceilings: Set<String> = []
        for (k, v) in raw {
            let base = String(k.dropLast(4))
            if k.hasSuffix("_max"), measured[k] == nil { bars[base] = v; ceilings.insert(base) } else { bars[k] = v }
        }
        // A bar whose metric was never measured stays in the list with no data, so it fails the gate.
        let metrics = Set(measured.keys).union(bars.keys).sorted().map { k in
            Metric(name: k, rate: Rate(Int(measured[k]?["k"]?.double ?? 0), Int(measured[k]?["n"]?.double ?? 0)), mustPass: bars[k], ceiling: ceilings.contains(k))
        }
        return ExamRun(set: name, id: run?["id"]?.string, at: run?["created_at"]?.double.map { Date(timeIntervalSince1970: $0) },
                       metrics: metrics, passed: run?["passed"]?.bool)
    }

    /// The studio's gate, judged again from the numbers (never just the system's word): every bar met, and a bar
    /// whose metric has no data fails.
    public var gatePasses: Bool { !metrics.isEmpty && metrics.allSatisfy { $0.meets ?? true } && metrics.contains { $0.mustPass != nil } }

    public var gateLine: String {
        let bars = metrics.filter { $0.mustPass != nil }
        if id == nil { return "not run yet" }
        if bars.isEmpty { return "no must-pass bars" }
        let failing = bars.filter { $0.meets != true }
        // D93: a 1.0 bar is the every-item rule: shown as the count ("every item · 499/500"), never as a rate.
        return failing.isEmpty ? "passes \(bars.count) bar\(bars.count == 1 ? "" : "s")"
                               : "fails: " + failing.map { $0.everyItem ? "\($0.name) every item · \($0.isCeiling ? $0.rate.n - $0.rate.k : $0.rate.k)/\($0.rate.n)"
                                   : "\($0.name) \($0.rate.rate.map { String(format: "%.2f", $0) } ?? "no data") \($0.isCeiling ? ">" : "<") \(String(format: "%.2f", $0.mustPass!))" }.joined(separator: "; ")
    }
}

// MARK: Ship · package checks and promotion (LAB-2482)

public enum PackageChecks {
    public struct Finding: Equatable, Sendable {
        public var ok: Bool
        public var check: String
        public var detail: String
    }

    static let secretPattern = try! NSRegularExpression(pattern: #"(?i)(sk-[A-Za-z0-9]{16,}|AKIA[0-9A-Z]{16}|-----BEGIN [A-Z ]*PRIVATE KEY|xox[bp]-[A-Za-z0-9-]{10,}|ghp_[A-Za-z0-9]{20,})"#)

    /// The manifest's own checks: pinned images, no secret values, exams named, an install path.
    public static func run(_ manifest: JSONValue) -> [Finding] {
        var out: [Finding] = []
        let images = manifest["images"]?.object ?? [:]
        let floating = images.filter { _, v in
            let s = v.string ?? ""
            let tag = s.split(separator: "/").last.flatMap { $0.split(separator: ":").dropFirst().first }.map(String.init)
            return !s.contains("@sha256:") && (tag == nil || tag == "latest" || tag!.isEmpty)
        }.map(\.key).sorted()
        out.append(Finding(ok: !images.isEmpty && floating.isEmpty, check: "Pinned images",
                           detail: images.isEmpty ? "no images listed" : floating.isEmpty ? "\(images.count) images, each on a fixed tag or digest" : "floating: " + floating.joined(separator: ", ")))
        let text = manifest.text
        let hits = secretPattern.numberOfMatches(in: text, range: NSRange(text.startIndex..., in: text))
        out.append(Finding(ok: hits == 0, check: "No secrets in the package", detail: hits == 0 ? "no key or token values; settings come from env" : "\(hits) secret-looking value(s) in the manifest"))
        let env = manifest["env"]
        out.append(Finding(ok: env != nil && env != .null, check: "Configuration from env", detail: env == nil ? "no env section" : "\(env!.object.count + env!.array.count) settings named"))
        let evals = manifest["evals"]
        out.append(Finding(ok: !(evals?.array.isEmpty ?? true) || !(evals?.object.isEmpty ?? true), check: "Exams that must pass",
                           detail: evals == nil ? "no exams named" : "exams named in the manifest"))
        let install = manifest["install"]
        out.append(Finding(ok: install != nil && install != .null, check: "Install path", detail: install?.string ?? (install == nil ? "no install section" : "install steps listed")))
        return out
    }
}

/// A version may move to the next place only when every exam with a bar passes and the package checks are clean.
public enum PromotionGate {
    /// D18 (2.0.16): on the emulator, exams run with mocked models: they rehearse the gate but never open it.
    public static let emulatorReason = "these exams ran on the emulator with mocked models: they rehearse the gate but never open it; only real-mode results count"

    public static func decide(exams: [ExamRun], package: [PackageChecks.Finding], emulator: Bool = false) -> (ok: Bool, reasons: [String]) {
        var why: [String] = emulator ? [emulatorReason] : []
        let gated = exams.filter { $0.metrics.contains { $0.mustPass != nil } }
        if gated.isEmpty { why.append("no exam with a must-pass bar has run") }
        for e in gated where !e.gatePasses { why.append("\(e.set): \(e.gateLine)") }
        for f in package where !f.ok { why.append("\(f.check): \(f.detail)") }
        return (why.isEmpty, why)
    }
}

// MARK: Agents · definitions and the model catalogue (LAB-2479)

/// An agent written down: model, serving, harness, tools and context, instructions, permissions.
public struct AgentDefinition: Equatable, Sendable, Identifiable {
    public var id: String { source + ":" + name }
    public var name: String
    public var model: String
    public var serving: String
    public var harness: String
    public var tools: String
    public var instructions: String
    public var permissions: String
    /// "studio" (One Roof's own agents) or the system's name.
    public var source: String

    public init(name: String, model: String, serving: String, harness: String, tools: String, instructions: String, permissions: String, source: String) {
        self.name = name; self.model = model; self.serving = serving; self.harness = harness; self.tools = tools
        self.instructions = instructions; self.permissions = permissions; self.source = source
    }

    /// The system's agents, from its recipes' roles (one per distinct agent and model).
    public static func fromRecipes(_ recipes: JSONValue, system: String) -> [AgentDefinition] {
        var seen = Set<String>(), out: [AgentDefinition] = []
        for r in recipes["recipes"]?.array ?? [] {
            let rid = r["id"]?.string ?? ""
            for role in r["roles"]?.array ?? [] {
                let agent = role["agent"]?.string ?? "?", model = role["model"]?.string ?? "?"
                guard seen.insert(agent + "|" + model).inserted else { continue }
                out.append(AgentDefinition(name: agent, model: model, serving: ModelCatalogue.kind(of: model).serving,
                                           harness: model == "deterministic" || model == "rules" || model == "template" ? "code" : "the system's worker",
                                           tools: role["role"]?.string.map { "plays \($0) in \(rid)" } ?? rid,
                                           instructions: role["does"]?.string ?? "set in the recipe",
                                           permissions: role["role"]?.string == "committer" ? "writes through the outbox only" : "writes to its case only",
                                           source: system))
            }
        }
        return out
    }
}

public enum ModelCatalogue {
    public enum Kind: String, CaseIterable, Sendable {
        case closed = "Closed", openWeight = "Open-weight", classic = "Classic", rules = "Code and rules"
        public var serving: String {
            switch self {
            case .closed: return "hosted API (gateway)"
            case .openWeight: return "own GPU (vLLM, llama.cpp)"
            case .classic: return "CPU (ONNX)"
            case .rules: return "in process"
            }
        }
    }

    public static func kind(of model: String) -> Kind {
        let m = model.lowercased()
        if ["rules", "deterministic", "template", "human", "?"].contains(m) || m.isEmpty { return .rules }
        if m.contains("minilm") || m.contains("cross-encoder") || m.contains("onnx") || m.contains("bert") || m.contains("xgb") { return .classic }
        if m.contains("qwen") || m.contains("kimi") || m.contains("gpt-oss") || m.contains("llama") || m.contains("mistral") || m.contains("gemma") || m.contains("deepseek") { return .openWeight }
        return .closed
    }

    public struct Entry: Equatable, Sendable, Identifiable {
        public var id: String { model }
        public var model: String
        public var kind: Kind
        /// The data classes it may see (from the system's controls).
        public var dataClasses: [String]
    }

    /// From a system's controls (`allowed_models: {class: [model]}`).
    public static func from(control: JSONValue) -> [Entry] {
        var by: [String: Set<String>] = [:]
        for (cls, list) in control["allowed_models"]?.object ?? [:] { for m in list.array.compactMap(\.string) { by[m, default: []].insert(cls) } }
        let order = ["public", "confidential", "restricted"]
        return by.map { Entry(model: $0.key, kind: kind(of: $0.key), dataClasses: $0.value.sorted { (order.firstIndex(of: $0) ?? 9) < (order.firstIndex(of: $1) ?? 9) }) }
            .sorted { ($0.kind.rawValue, $0.model) < ($1.kind.rawValue, $1.model) }
    }
}

/// One exam run's items, scored by One Roof's metrics library (LAB-2480): precision, recall and F1 from what was
/// expected and what came back, ECE when the items carry a confidence, and the failures. A run is labelled by its
/// mode and source so synthetic and real results are never pooled.
public struct ExamDetail: Equatable, Sendable {
    public var id: String
    public var set: String
    /// "stub" / "real" (how the system ran) and the golden file.
    public var mode: String
    public var source: String
    public var items: Int
    public var ok: Rate
    public var confusion: StudioMetrics.Confusion?
    /// nil when the items carry no confidence.
    public var ece: Double?
    public var failures: [String]

    public var synthetic: Bool { mode == "stub" || source.contains("golden") || source.contains("synthetic") }

    public static func from(run r: JSONValue) -> ExamDetail {
        let items = r["results"]?.array ?? []
        func set(_ v: JSONValue?) -> Set<String> { Set(v?.array.compactMap(\.string) ?? (v?.string.map { [$0] } ?? [])) }
        let labelled = items.filter { $0["expected"] != nil && $0["got"] != nil }
        let conf = labelled.isEmpty ? nil : StudioMetrics.confusion(expected: labelled.map { set($0["expected"]) }, predicted: labelled.map { set($0["got"]) })
        let scored = items.compactMap { i -> (Double, Bool)? in
            guard let c = i["confidence"]?.double ?? i["score"]?.double, let ok = i["ok"]?.bool else { return nil }
            return (c, ok)
        }
        return ExamDetail(id: r["id"]?.string ?? "", set: r["eval_set"]?.string ?? "", mode: r["mode"]?.string ?? "?",
                          source: r["source"]?.string ?? "", items: items.count,
                          ok: Rate(items.filter { $0["ok"]?.bool == true }.count, items.count), confusion: conf,
                          ece: scored.count == items.count && !items.isEmpty ? StudioMetrics.ece(scored.map { (confidence: $0.0, correct: $0.1) }) : nil,
                          failures: items.filter { $0["ok"]?.bool == false }.map { i in
                              "\(i["id"]?.string ?? "?"): expected \(set(i["expected"]).sorted().joined(separator: ",")) got \(set(i["got"]).sorted().joined(separator: ","))"
                          })
    }
}

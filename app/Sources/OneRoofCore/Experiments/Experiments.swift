import Foundation

// LAB-3007 · The Experiments place's data (SANDBOX). An experiment is one step of a system run on every request × every
// model × repeats by the experiment runner (`roof experiment …`, app/Resources/evals/experiment.py, LAB-3006). The app
// never computes a model's answer and never fakes a result: it lists experiment files, asks the runner for a plan,
// starts the runner, and reads what the runner wrote in the run folder (runs.jsonl, scores.jsonl). Everything here is
// pure: files in, values out.
//
// Invalid is kept apart from fail (LAB-3008): a cell is INVALID when the call failed or its output failed a validity
// check (not a usable answer at all); it FAILS when the output was usable but a quality check said no.

/// One experiment file (`*.experiment.yaml` or `.json`), read for the list. The runner validates it fully.
public struct ExperimentFileInfo: Identifiable, Equatable, Sendable {
    public var path: String
    public var id: String
    public var title: String
    public var system: String
    public var step: String
    public var taskType: String
    public var models: [String]
    public var incumbent: String?
    public var repeats: Int
    public var maxUSD: Double?
    /// Where it was found: "project", "example" (shipped with One Roof) or "yours" (the evals data folder).
    public var source: String

    public var stepKey: String { step.isEmpty ? taskType : step }

    public static func read(_ path: String, source: String) -> ExperimentFileInfo? {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8), let v = try? ProjectYAML.parse(text),
              let id = v["id"]?.string, !id.isEmpty else { return nil }
        let models = v["models"]?.array ?? []
        let ids = models.compactMap { $0.string ?? $0["id"]?.string }
        let inc = models.first { $0["incumbent"]?.bool == true }?["id"]?.string
        return ExperimentFileInfo(path: path, id: id, title: v["title"]?.string ?? id, system: v["system"]?["name"]?.string ?? "",
                                  step: v["system"]?["step"]?.string ?? "", taskType: v["system"]?["task_type"]?.string ?? "",
                                  models: ids, incumbent: inc, repeats: Int(v["repeats"]?.double ?? 1),
                                  maxUSD: v["budget"]?["max_usd"]?.double, source: source)
    }
}

public enum ExperimentCatalog {
    public static func isExperimentFile(_ name: String) -> Bool {
        name.hasSuffix(".experiment.yaml") || name.hasSuffix(".experiment.yml") || name.hasSuffix(".experiment.json")
    }

    /// Experiment files: the open project's `experiments/`, the example shipped with One Roof, and the evals data
    /// folder's `experiments/` (each run folder is skipped: those hold experiment.json, not *.experiment.*).
    public static func files(projectRoot: String?, examples: [String], dataDir: String) -> [ExperimentFileInfo] {
        var out: [ExperimentFileInfo] = [], seen = Set<String>()
        func scan(_ dir: String, _ source: String) {
            let names = ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).filter(isExperimentFile).sorted()
            for n in names {
                let p = (dir as NSString).appendingPathComponent(n)
                guard !seen.contains(p), let f = ExperimentFileInfo.read(p, source: source) else { continue }
                seen.insert(p); out.append(f)
            }
        }
        if let r = projectRoot, !r.isEmpty { scan((r as NSString).appendingPathComponent("experiments"), "project") }
        for e in examples { scan(e, "example") }
        scan((dataDir as NSString).appendingPathComponent("experiments"), "yours")
        return out
    }

    /// The runner's default run folder for an experiment id (experiment.py `default_out`).
    public static func defaultRunFolder(dataDir: String, id: String) -> String {
        (dataDir as NSString).appendingPathComponent("experiments/\(id)")
    }

    /// Every run folder under the evals data folder (a folder with experiment.json), newest first.
    public static func runFolders(dataDir: String) -> [String] {
        let root = (dataDir as NSString).appendingPathComponent("experiments")
        let fm = FileManager.default
        let dirs = ((try? fm.contentsOfDirectory(atPath: root)) ?? []).map { (root as NSString).appendingPathComponent($0) }
            .filter { fm.fileExists(atPath: ($0 as NSString).appendingPathComponent("experiment.json")) }
        func mtime(_ d: String) -> Date {
            let r = (d as NSString).appendingPathComponent("runs.jsonl")
            return ((try? fm.attributesOfItem(atPath: fm.fileExists(atPath: r) ? r : d))?[.modificationDate] as? Date) ?? .distantPast
        }
        return dirs.sorted { mtime($0) > mtime($1) }
    }
}

/// One scored (or not yet scored) cell: one request × one model × one repeat.
public struct ExperimentCell: Equatable, Sendable {
    public var cell: String
    public var requestId: String
    public var kind: String
    public var model: String
    public var repeatIndex: Int
    public var costUSD: Double
    public var latency: Double
    public var error: String?
    /// nil until scored.
    public var pass: Bool?
    /// false when the call failed or a validity check failed.
    public var valid: Bool
    public var invalidReason: String?
    public var scored: Bool { pass != nil }
    public var isInvalid: Bool { !valid }
    public var isFail: Bool { valid && pass == false }

    public init(cell: String, requestId: String, kind: String, model: String, repeatIndex: Int = 1, costUSD: Double = 0,
                latency: Double = 0, error: String? = nil, pass: Bool?, valid: Bool, invalidReason: String? = nil) {
        self.cell = cell; self.requestId = requestId; self.kind = kind; self.model = model; self.repeatIndex = repeatIndex
        self.costUSD = costUSD; self.latency = latency; self.error = error; self.pass = pass; self.valid = valid
        self.invalidReason = invalidReason
    }
}

/// A run folder as the runner wrote it.
public struct ExperimentRun: Equatable, Sendable {
    public var folder: String
    public var id: String
    public var title: String
    public var system: String
    public var step: String
    public var taskType: String
    public var models: [String]
    public var incumbent: String?
    public var repeats: Int
    public var requests: [(id: String, kind: String)]
    public var cells: [ExperimentCell]
    public var file: String?
    /// True when every model in the run is a free offline stand-in (`mock/…`): its numbers say nothing about models.
    public var isMock: Bool { !models.isEmpty && models.allSatisfy { $0.hasPrefix("mock/") } }
    public var stepKey: String { step.isEmpty ? taskType : step }
    public var expectedCells: Int { requests.count * models.count * max(1, repeats) }
    public var scoredCount: Int { cells.filter(\.scored).count }

    public static func == (a: Self, b: Self) -> Bool {
        a.folder == b.folder && a.cells == b.cells && a.models == b.models && a.requests.map(\.id) == b.requests.map(\.id)
    }

    static func jsonl(_ path: String) -> [JSONValue] {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").compactMap { line in
            let s = line.trimmingCharacters(in: .whitespaces)
            return s.isEmpty ? nil : try? JSONValue(data: Data(s.utf8))
        }
    }

    /// Reads a run folder (nil when it has no experiment.json). Cells come from runs.jsonl (a finished cell wins over a
    /// later failed retry, as the runner does), verdicts from scores.jsonl.
    public static func load(_ folder: String) -> ExperimentRun? {
        let f = { (n: String) in (folder as NSString).appendingPathComponent(n) }
        guard let d = FileManager.default.contents(atPath: f("experiment.json")), let exp = try? JSONValue(data: d) else { return nil }
        let models = exp["models"]?.array.compactMap { $0.string ?? $0["id"]?.string } ?? []
        let inc = exp["models"]?.array.first { $0["incumbent"]?.bool == true }?["id"]?.string
        let reqs = jsonl(f("requests.jsonl")).compactMap { r -> (id: String, kind: String)? in
            guard let id = r["id"]?.string else { return nil }
            return (id, r["kind"]?.string ?? "")
        }
        let kindOf = Dictionary(reqs.map { ($0.id, $0.kind) }, uniquingKeysWith: { a, _ in a })
        var raw: [String: JSONValue] = [:], order: [String] = []
        for r in jsonl(f("runs.jsonl")) where r["kind"]?.string == "cell" {
            guard let c = r["cell"]?.string else { continue }
            if let old = raw[c] {
                if old["error"]?.string == nil, r["error"]?.string != nil { continue }
            } else { order.append(c) }
            raw[c] = r
        }
        var scores: [String: JSONValue] = [:]
        for s in jsonl(f("scores.jsonl")) { if let c = s["cell"]?.string { scores[c] = s } }
        let cells = order.compactMap { id -> ExperimentCell? in
            guard let r = raw[id], let rid = r["request_id"]?.string, let m = r["model"]?.string else { return nil }
            let err = r["error"]?.string
            let s = scores[id]
            let pass = s?["pass"]?.bool
            let valid = err == nil && (s?["valid"]?.bool ?? true)
            return ExperimentCell(cell: id, requestId: rid, kind: r["request_kind"]?.string ?? kindOf[rid] ?? "", model: m,
                                  repeatIndex: Int(r["repeat"]?.double ?? 1), costUSD: r["cost_usd"]?.double ?? 0,
                                  latency: r["latency_s"]?.double ?? 0, error: err, pass: err != nil ? false : pass, valid: valid,
                                  invalidReason: err.map { "call failed: \($0)" } ?? s?["invalid_reason"]?.string)
        }
        let sys = exp["system"]
        return ExperimentRun(folder: folder, id: exp["id"]?.string ?? (folder as NSString).lastPathComponent,
                             title: exp["title"]?.string ?? exp["id"]?.string ?? "", system: sys?["name"]?.string ?? "",
                             step: sys?["step"]?.string ?? "", taskType: sys?["task_type"]?.string ?? "", models: models,
                             incumbent: inc ?? models.first, repeats: Int(exp["repeats"]?.double ?? 1), requests: reqs,
                             cells: cells, file: exp["_file"]?.string)
    }
}

/// One square of the requests × models matrix.
public struct MatrixCell: Equatable, Sendable {
    public var n = 0, scored = 0, passed = 0, invalid = 0, failed = 0
    public var costSum = 0.0
    /// Passed over scored cells (an invalid cell counts as not passed). nil before anything is scored.
    public var passRate: Double? { scored > 0 ? Double(passed) / Double(scored) : nil }
    public var meanCost: Double { n > 0 ? costSum / Double(n) : 0 }
    public init() {}
}

/// One model's column, summed.
public struct ModelTotals: Equatable, Sendable {
    public var model: String
    public var cell = MatrixCell()
    public var latencies: [Double] = []
    public var onFrontier = false
    public var p50Latency: Double? {
        guard !latencies.isEmpty else { return nil }
        let s = latencies.sorted(); return s[s.count / 2]
    }
    public var invalidRate: Double { cell.n > 0 ? Double(cell.invalid) / Double(cell.n) : 0 }
}

/// What the Experiments place draws for a run: the matrix, each model's totals, and the quality-per-cost frontier.
public struct ExperimentResults: Equatable, Sendable {
    public var models: [String]
    public var requests: [(id: String, kind: String)]
    public var matrix: [String: [String: MatrixCell]]   // request id → model → cell
    public var totals: [ModelTotals]
    /// Models no other model beats on both mean cost and pass rate, cheapest first.
    public var frontier: [String]

    public static func == (a: Self, b: Self) -> Bool { a.models == b.models && a.matrix == b.matrix && a.totals == b.totals && a.frontier == b.frontier }

    public init(run: ExperimentRun) {
        let seen = Set(run.cells.map(\.model))
        models = run.models + seen.subtracting(run.models).sorted()
        requests = run.requests
        var m: [String: [String: MatrixCell]] = [:]
        var t: [String: ModelTotals] = Dictionary(uniqueKeysWithValues: models.map { ($0, ModelTotals(model: $0)) })
        for c in run.cells {
            func add(_ x: inout MatrixCell) {
                x.n += 1; x.costSum += c.costUSD
                if c.scored || c.error != nil { x.scored += 1 }
                if c.pass == true { x.passed += 1 }
                if c.isInvalid { x.invalid += 1 } else if c.pass == false { x.failed += 1 }
            }
            add(&m[c.requestId, default: [:]][c.model, default: MatrixCell()])
            add(&t[c.model, default: ModelTotals(model: c.model)].cell)
            if c.error == nil { t[c.model]?.latencies.append(c.latency) }
        }
        matrix = m
        var totals = models.compactMap { t[$0] }
        frontier = Self.frontier(totals.filter { $0.cell.passRate != nil }.map { ($0.model, $0.cell.meanCost, $0.cell.passRate!) })
        for i in totals.indices { totals[i].onFrontier = frontier.contains(totals[i].model) }
        self.totals = totals
    }

    /// Pareto front on (cost lower, quality higher), cheapest first.
    public static func frontier(_ pts: [(model: String, cost: Double, quality: Double)]) -> [String] {
        pts.filter { p in
            !pts.contains { q in q.model != p.model && q.cost <= p.cost && q.quality >= p.quality && (q.cost < p.cost || q.quality > p.quality) }
        }.sorted { $0.cost < $1.cost || ($0.cost == $1.cost && $0.model < $1.model) }.map(\.model)
    }

    public func cell(_ request: String, _ model: String) -> MatrixCell? { matrix[request]?[model] }
}

/// The runner's plan (`roof experiment plan --json`), as the place shows it before a run.
public struct ExperimentPlan: Equatable, Sendable {
    public struct Row: Equatable, Sendable { public var model: String; public var cells: Int; public var low: Double?; public var high: Double? }
    public var requests: Int, models: Int, repeats: Int, cells: Int
    public var low: Double, high: Double
    public var maxUSD: Double?
    public var budget: String?
    public var rows: [Row]
    public var pricesSource: String?
    public var unpriced: [String]

    public static func decode(_ data: Data) -> ExperimentPlan? {
        guard let v = try? JSONValue(data: data), v["cells"] != nil else { return nil }
        return ExperimentPlan(requests: Int(v["requests"]?.double ?? 0), models: Int(v["models"]?.double ?? 0),
                              repeats: Int(v["repeats"]?.double ?? 1), cells: Int(v["cells"]?.double ?? 0),
                              low: v["estimate_usd"]?["low"]?.double ?? 0, high: v["estimate_usd"]?["high"]?.double ?? 0,
                              maxUSD: v["max_usd"]?.double, budget: v["budget"]?.string,
                              rows: (v["per_model"]?.array ?? []).map { Row(model: $0["model"]?.string ?? "", cells: Int($0["cells"]?.double ?? 0),
                                                                            low: $0["low"]?.double, high: $0["high"]?.double) },
                              pricesSource: v["prices"]?["source"]?.string, unpriced: (v["unpriced"]?.array ?? []).compactMap(\.string))
    }
}

/// Live progress while the runner works: cells written so far against the grid.
public struct ExperimentProgress: Equatable, Sendable {
    public var done: Int, total: Int, errors: Int, spent: Double
    public var fraction: Double { total > 0 ? min(1, Double(done) / Double(total)) : 0 }

    public static func read(folder: String, total: Int) -> ExperimentProgress {
        var ids = Set<String>(), errs = Set<String>(), spent = 0.0
        for r in ExperimentRun.jsonl((folder as NSString).appendingPathComponent("runs.jsonl")) where r["kind"]?.string == "cell" {
            guard let c = r["cell"]?.string else { continue }
            ids.insert(c); spent += r["cost_usd"]?.double ?? 0
            if r["error"]?.string != nil { errs.insert(c) } else { errs.remove(c) }
        }
        return ExperimentProgress(done: ids.count, total: total, errors: errs.count, spent: spent)
    }
}

/// The runner's arguments, so the app and the tests build them the same way.
public enum ExperimentCommand {
    public static func plan(_ file: String) -> [String] { ["plan", file, "--json"] }
    public static func run(_ file: String, out: String, parallel: Int = 4) -> [String] {
        ["run", file, "--out", out, "--parallel", String(parallel), "--json"]
    }
    public static func score(_ folder: String) -> [String] { ["score", folder, "--json"] }
    public static func summary(_ folder: String) -> [String] { ["summary", folder, "--json"] }
    public static func export(_ folder: String) -> [String] { ["export", folder, "--for-train", "--json"] }
    /// The same command for a person to paste (`roof experiment …`).
    public static func shell(_ args: [String]) -> String {
        "roof experiment " + args.filter { $0 != "--json" }.map { $0.contains(" ") ? "'\($0)'" : $0 }.joined(separator: " ")
    }
}

/// Runs `experiment.py <args>` with the eval engine's python and environment (its keys stay in its key files; the app
/// never reads them). Blocking: call it off the main thread.
public enum ExperimentRunner {
    public static var script: String? { AppResources.path(bundled: "evals/experiment.py", checkout: "app/Resources/evals/experiment.py") }

    public static func call(_ args: [String], timeout: TimeInterval = 900) -> EvalEngine.Output {
        guard let py = EvalEngine.python(), let s = script else {
            return EvalEngine.Output(code: 127, stdout: Data(), stderr: "python3 or the experiment runner (evals/experiment.py) was not found")
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: py)
        p.arguments = [s] + args
        p.environment = EvalEngine.environment(ProcessInfo.processInfo.environment, extra: [:])
        let out = Pipe(), err = Pipe()
        p.standardOutput = out; p.standardError = err
        do { try p.run() } catch { return EvalEngine.Output(code: 126, stdout: Data(), stderr: "\(error)") }
        let o = PipeDrain(out.fileHandleForReading, name: "experiment-stdout"), e = PipeDrain(err.fileHandleForReading, name: "experiment-stderr")
        let deadline = Date().addingTimeInterval(timeout)
        if !(o.wait(until: deadline) && e.wait(until: deadline)) { p.terminate() }
        p.waitUntilExit()
        _ = o.wait(until: Date().addingTimeInterval(2)); _ = e.wait(until: Date().addingTimeInterval(2))
        return EvalEngine.Output(code: p.terminationStatus, stdout: o.data, stderr: String(decoding: e.data, as: UTF8.self))
    }
}

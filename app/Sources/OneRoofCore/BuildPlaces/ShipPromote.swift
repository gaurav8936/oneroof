import Foundation

// LAB-2788 · V2 F9 batch 2 follow-ups · One Promote, and the canary's error rate from a runtime feed.
//
// One Promote: F6's package composer and F11's Path both promoted, and both wrote `package/promotions.json`. Now the
// Path is the one place a promotion is decided and recorded: the composer's "Promote to staging" goes along the Path's
// wire into staging (`PromotionPath.promote(target:…)`), so the soak, approval and canary chips hold it the same way
// whichever button was pressed, and the row says `via: path`. The emulator stays the composer's own rehearse target
// (nothing promotes into local).
//
// The canary feed: `finishCanary(observedErrorRate:)` took a typed number. A connected runtime's analysis can feed it
// instead: `ship/canary/<environment>.json` holds either an Argo Rollouts `AnalysisRun` (what Kargo's verification
// runs; `kubectl get analysisrun -o json` writes it, a single run or a `List`) or a plain
// `{"error_rate": 0.012, "version": "…", "source": "…"}`. One Roof never calls the cluster itself: an emulator project
// has no Kargo stage, so with no feed file the canary stays typed by hand.

/// One reading of the canary's error rate.
public struct CanaryReading: Equatable, Sendable {
    public var errorRate: Double
    /// Where it came from: "AnalysisRun <name> · metric <m>" or the plain file's `source`.
    public var source: String
    /// The analysis phase when the feed is an AnalysisRun (Successful, Failed, Running, Inconclusive …).
    public var phase: String?
    /// The freight version the reading is for, when the feed names it.
    public var version: String?
    public init(errorRate: Double, source: String, phase: String? = nil, version: String? = nil) {
        self.errorRate = errorRate; self.source = source; self.phase = phase; self.version = version
    }
    /// A running analysis has no final number yet.
    public var isFinal: Bool { phase.map { !["Running", "Pending", ""].contains($0) } ?? true }
}

public enum CanaryFeed {
    public static let dir = "ship/canary"
    public static func file(_ env: String) -> String { "\(dir)/\(env).json" }

    public struct Refusal: Error, LocalizedError, Equatable { public var message: String; public var errorDescription: String? { message } }

    /// The newest reading for an environment's canary, nil when there is no feed file (the canary is typed by hand).
    public static func read(project: String, env: String) throws -> CanaryReading? {
        let rel = file(env)
        guard FileManager.default.fileExists(atPath: (project as NSString).appendingPathComponent(rel)) else { return nil }
        guard let v = SystemProjectChecks.read(project, rel) else { throw Refusal(message: "\(rel) does not read as JSON") }
        guard let r = parse(v) else { throw Refusal(message: "\(rel) holds no error rate: an AnalysisRun needs a metric named like “error”, a plain file an `error_rate`") }
        return r
    }

    /// An AnalysisRun, a List of them (the newest by creation time wins), or a plain reading.
    public static func parse(_ v: JSONValue) -> CanaryReading? {
        if v["kind"]?.string == "List" || (v["items"]?.array != nil && v["kind"]?.string != "AnalysisRun") {
            let runs = (v["items"]?.array ?? []).filter { $0["kind"]?.string == nil || $0["kind"]?.string == "AnalysisRun" }
            let newest = runs.sorted { ($0["metadata"]?["creationTimestamp"]?.string ?? "") < ($1["metadata"]?["creationTimestamp"]?.string ?? "") }.last
            return newest.flatMap(analysisRun)
        }
        if v["kind"]?.string == "AnalysisRun" || v["status"]?["metricResults"] != nil { return analysisRun(v) }
        guard let rate = number(v["error_rate"]) else { return nil }
        return CanaryReading(errorRate: rate, source: v["source"]?.string ?? "canary feed", phase: v["phase"]?.string, version: v["version"]?.string)
    }

    /// The first metric whose name reads like an error rate; its newest measurement's value (a number, a string, or a
    /// Prometheus vector such as "[0.012]").
    static func analysisRun(_ v: JSONValue) -> CanaryReading? {
        let metrics = v["status"]?["metricResults"]?.array ?? []
        guard let m = metrics.first(where: { ($0["name"]?.string ?? "").lowercased().contains("error") }) else { return nil }
        let ms = m["measurements"]?.array ?? []
        guard let last = ms.last(where: { number($0["value"]) != nil }), let rate = number(last["value"]) else { return nil }
        let labels = v["metadata"]?["labels"]
        let version = labels?["kargo.akuity.io/freight"]?.string ?? labels?["oneroof.version"]?.string ?? v["metadata"]?["annotations"]?["oneroof.version"]?.string
        return CanaryReading(errorRate: rate, source: "AnalysisRun \(v["metadata"]?["name"]?.string ?? "?") · metric \(m["name"]?.string ?? "?")",
                             phase: v["status"]?["phase"]?.string ?? m["phase"]?.string, version: version)
    }

    static func number(_ v: JSONValue?) -> Double? {
        guard let v else { return nil }
        if case .number(let n) = v { return n }
        guard let s = v.string else { return nil }
        let clean = s.trimmingCharacters(in: CharacterSet(charactersIn: "[] \n\t"))
        return Double(clean.split(separator: ",").first.map(String.init) ?? clean)
    }
}

public extension PromotionPath {
    /// The environment a composer target lands in (never local: nothing promotes into the emulator along the path).
    func environment(for t: PackageComposer.Target) -> ShipEnvironment? {
        environments.first { $0.kind != "local" && $0.recordName == t.rawValue }
    }

    /// The wire a promotion into `t` goes along: from an environment that already runs `version`, else from local,
    /// else the first wire in.
    func wire(into t: PackageComposer.Target, version: String) -> PromotionWire? {
        guard let dst = environment(for: t) else { return nil }
        let ins = wires.filter { $0.to == dst.id }
        return ins.first { current($0.from)?.version == version } ?? ins.first { environment($0.from)?.kind == "local" } ?? ins.first
    }

    /// LAB-2788 · the one Promote: the composer's target, along the Path's wire into it (every chip on that wire holds
    /// it). Returns the wire it went along.
    @discardableResult
    mutating func promote(target t: PackageComposer.Target, composer: PackageComposer, project: String, now: Date = Date()) throws -> PromotionWire {
        guard let dst = environment(for: t) else { throw Refusal(message: "Not promoted: the promotion path has no \(t.title) zone") }
        guard let w = wire(into: t, version: composer.version) else { throw Refusal(message: "Not promoted: no promotion wire leads into \(dst.name)") }
        try promote(from: w.from, to: w.to, composer: composer, project: project, now: now)
        return w
    }

    /// Ends a running canary from the runtime feed (`ship/canary/<env>.json`): refused when there is no feed, the
    /// analysis is still running, or the feed is for another version. Returns whether the canary passed.
    @discardableResult
    mutating func finishCanaryFromFeed(_ env: String, project: String, now: Date = Date()) throws -> (passed: Bool, reading: CanaryReading) {
        guard let run = canaryRunning(env) else { throw Refusal(message: "no canary is running in \(environment(env)?.name ?? env)") }
        guard let r = try CanaryFeed.read(project: project, env: env) else {
            throw Refusal(message: "no runtime feed for \(environment(env)?.name ?? env) (\(CanaryFeed.file(env))): type the error rate")
        }
        guard r.isFinal else { throw Refusal(message: "the analysis is still \(r.phase ?? "running"): no final error rate yet") }
        if let v = r.version, v != run.version { throw Refusal(message: "the feed is for \(v), the canary runs \(run.version)") }
        let ok = try finishCanary(env, observedErrorRate: r.errorRate, project: project, now: now)
        return (ok, r)
    }
}

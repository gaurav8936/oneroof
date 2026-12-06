import Foundation

// LAB-2574 · LAB-2575 · LAB-2577 · Scenarios H8b / H8c / H8e · Deploy smoke (design 20261204_02 § 22.10.4, D59, D60;
// 08_trials Appendix A row 8: the post-deploy list is `deploy_smoke`, so "Smoke" inside Trials keeps its meaning).
//
//   ConnectedTarget   the same HTTP endpoints the emulator answers, through `SystemClient` (a base URL and a token; tests
//                     give the client a `transport`). It takes no faults (D59) and has no virtual clock or stand-ins.
//   deploy smoke      after a deploy, the `deploy_smoke` stories run on the target: only those with the target's kind in
//                     `safe_on` (the others are skipped with the reason). Each also runs on the emulator, and the
//                     target's answers are checked against the emulator's (H8c): a renamed or missing field fails smoke
//                     with "<target> speaks a different contract than the emulator", using X9's schema validator. A red
//                     smoke marks the deploy unhealthy.
//   canary            the same list on the canary slice and on the old version; a changed normalised outcome shows as
//                     a baseline-style diff (`Baselines.diff`) and holds the cut-over (H8e).
//
// Nothing here calls a live cluster: which deploy just finished, and its base URL, come from the caller (Ship › Deploys,
// install.sh). The live Kargo / Argo read is the owner's (LAB-2803).

/// A connected runtime (staging, a customer VM) as a scenario target.
public final class ConnectedTarget: ScenarioTarget {
    public let client: SystemClient
    public let kind: TargetKind
    /// The trace endpoint (the emulator's path; a runtime without one gives an empty trace, so path probes break).
    public var tracePath: (String) -> String = { "/emulator/trace/\($0)" }

    public init(client: SystemClient, kind: TargetKind = .staging) { self.client = client; self.kind = kind }

    public var name: String { client.system.name }

    public func setControl(_ c: JSONValue) throws { _ = try client.put("/control", c) }
    public func intake(_ request: JSONValue, sample: String?) throws -> JSONValue { try client.post("/intake", request) }
    public func run(case id: String) throws -> JSONValue { try client.post("/cases/\(id)/run") }
    public func caseValue(_ id: String) throws -> JSONValue { try client.get("/cases/\(id)") }
    public func trace(case id: String) throws -> JSONValue {
        do { return try client.get(tracePath(id)) } catch let e as StudioError where e.status == 404 { return .object(["steps": .array([])]) }
    }
    public func decide(case id: String, _ a: ScriptedAnswer) throws -> JSONValue {
        var body: [String: JSONValue] = ["decision": .string(a.answer), "reviewer": .string(a.who), "note": .string(a.note ?? "")]
        if let c = a.corrections { body["corrections"] = c }
        return try client.post("/cases/\(id)/decision", .object(body))
    }
    public func setFaults(_ plan: FaultPlan?) throws {
        if let plan, !plan.faults.isEmpty { throw ScenarioTargetError(status: 0, message: "faults never go to a connected target (D59)") }
    }
    public func advanceClock(by seconds: Double) throws {
        if seconds > 0 { throw ScenarioTargetError(status: 0, message: "the virtual clock runs on the emulator only: a smoke story answers at once") }
    }
    public func timeoutLeft(case id: String) throws -> Double? { nil }
    public func standInWrites(case id: String) -> [StandInWrite]? { nil }
    public func control() -> JSONValue { (try? client.get("/control")) ?? .null }
}

/// Wraps a target and keeps every answer the contract check reads (`POST /intake`, `GET /cases/{id}`), in order.
public final class RecordingTarget: ScenarioTarget {
    public let inner: ScenarioTarget
    public private(set) var answers: [(call: String, value: JSONValue)] = []
    public init(_ inner: ScenarioTarget) { self.inner = inner }
    public var kind: TargetKind { inner.kind }
    public func setControl(_ c: JSONValue) throws { try inner.setControl(c) }
    public func intake(_ request: JSONValue, sample: String?) throws -> JSONValue {
        let v = try inner.intake(request, sample: sample); answers.append(("POST /intake", v)); return v
    }
    public func run(case id: String) throws -> JSONValue { try inner.run(case: id) }
    public func caseValue(_ id: String) throws -> JSONValue {
        let v = try inner.caseValue(id); answers.append(("GET /cases/{id}", v)); return v
    }
    public func trace(case id: String) throws -> JSONValue { try inner.trace(case: id) }
    public func decide(case id: String, _ a: ScriptedAnswer) throws -> JSONValue { try inner.decide(case: id, a) }
    public func setFaults(_ plan: FaultPlan?) throws { try inner.setFaults(plan) }
    public func advanceClock(by seconds: Double) throws { try inner.advanceClock(by: seconds) }
    public func timeoutLeft(case id: String) throws -> Double? { try inner.timeoutLeft(case: id) }
    public func standInWrites(case id: String) -> [StandInWrite]? { inner.standInWrites(case: id) }
    public func control() -> JSONValue { inner.control() }
}

/// H8c · The runtime's answers against the emulator's, with X9's validator: the emulator's answer is turned into a
/// schema (every key it gives is required, with its JSON type; maps and lists of maps one level at a time), and the
/// target's answer to the same call in the same story must validate. Extra keys on the target are allowed (a newer
/// runtime may say more); a key the emulator gives that the target lacks, or gives as another type, is a different
/// contract.
public enum RuntimeContract {
    public static func schema(of v: JSONValue) -> JSONValue { schema(all: [v], depth: 0) }

    static func kind(_ v: JSONValue) -> String {
        switch v {
        case .object: return "object"
        case .array: return "array"
        case .string: return "string"
        case .number: return "number"
        case .bool: return "boolean"
        case .null: return "null"
        }
    }

    /// One schema for several values the emulator gave in the same place (the items of a list): only what all of
    /// them share is required, so a list of differently shaped entries asks nothing of any one entry it does not ask
    /// of every one.
    static func schema(all values: [JSONValue], depth: Int) -> JSONValue {
        let kinds = Set(values.map(kind))
        guard kinds.count == 1, let k = kinds.first, k != "null" else { return .object([:]) }
        switch k {
        case "object":
            let maps = values.map(\.object)
            let keys = maps.dropFirst().reduce(Set(maps[0].filter { $0.value != .null }.keys)) { $0.intersection($1.filter { $0.value != .null }.keys) }
            var props: [String: JSONValue] = [:]
            for key in keys { props[key] = depth < 4 ? schema(all: maps.map { $0[key]! }, depth: depth + 1) : .object([:]) }
            return .object(["type": .string("object"), "properties": .object(props), "required": .array(keys.sorted().map { .string($0) })])
        case "array":
            let items = values.flatMap(\.array)
            var o: [String: JSONValue] = ["type": .string("array")]
            if !items.isEmpty, depth < 4 { o["items"] = schema(all: items, depth: depth + 1) }
            return .object(o)
        default:
            return .object(["type": .string(k)])
        }
    }

    /// The violations of `target` against what the emulator answered (empty: the same contract).
    public static func check(target: JSONValue, emulator: JSONValue) -> [SchemaViolation] {
        SchemaValidator(schema(of: emulator)).validate(target)
    }

    /// The finding's sentence (D60 wording).
    public static func sentence(_ target: String, _ call: String, _ v: [SchemaViolation]) -> String {
        "\(target) speaks a different contract than the emulator: \(call) " + v.prefix(4).map(\.description).joined(separator: "; ")
            + (v.count > 4 ? " (+\(v.count - 4) more)" : "")
    }
}

/// What one deploy smoke found.
public struct DeploySmokeReport: Equatable, Sendable {
    public enum Health: String, Sendable { case healthy, unhealthy, unproven }
    public struct Row: Equatable, Sendable {
        public var id: ScenarioID
        /// pass, fail or skipped.
        public var result: String
        public var reason: String?
        /// The broken findings (probes, invariants, the contract).
        public var findings: [String]
        public var outcome: NormalisedOutcome?
    }
    public var environment: String
    public var version: String
    public var target: String
    public var kind: TargetKind
    public var rows: [Row]
    /// The contract findings (H8c), also in their rows.
    public var contract: [String]
    public var health: Health {
        let ran = rows.filter { $0.result != "skipped" }
        if ran.contains(where: { $0.result == "fail" }) { return .unhealthy }
        return ran.isEmpty ? .unproven : .healthy
    }
    public var passed: Int { rows.filter { $0.result == "pass" }.count }
    public var skipped: Int { rows.filter { $0.result == "skipped" }.count }

    /// One line for Ship › Deploys: "staging 1.4.0: healthy · deploy smoke 3/3 · 1 skipped".
    public var summary: String {
        let ran = rows.count - skipped
        var s = "\(environment) \(version): \(health.rawValue) · deploy smoke \(passed)/\(ran)"
        if skipped > 0 { s += " · \(skipped) skipped" }
        if health == .unhealthy { s += " · One-step rollback offered" }
        return s
    }

    /// The report as stored next to the deploy (`deploy-smoke.json`).
    public var json: JSONValue {
        .object(["environment": .string(environment), "version": .string(version), "target": .string(target), "kind": .string(kind.rawValue),
                 "health": .string(health.rawValue), "summary": .string(summary), "contract": .array(contract.map { .string($0) }),
                 "deploy_smoke": .array(rows.map { r in
                     var o: [String: JSONValue] = ["id": .string(r.id), "result": .string(r.result), "findings": .array(r.findings.map { .string($0) })]
                     if let x = r.reason { o["reason"] = .string(x) }
                     return .object(o)
                 })])
    }
}

/// H8e · The canary slice against the old version, story by story.
public struct CanaryReport: Equatable, Sendable {
    public struct Row: Equatable, Sendable {
        public var id: ScenarioID
        /// `Baselines.diff(old, canary)`: empty when the outcome is the same.
        public var diff: [String]
        public var skipped: String?
    }
    public var canary: DeploySmokeReport
    public var old: DeploySmokeReport
    public var rows: [Row]
    /// The cut-over waits: the canary's smoke is not healthy, or an outcome changed against the old version.
    public var holdsCutOver: Bool { canary.health != .healthy || rows.contains { !$0.diff.isEmpty } }
    public var summary: String {
        let changed = rows.filter { !$0.diff.isEmpty }
        if canary.health != .healthy { return "canary \(canary.version): \(canary.health.rawValue): cut-over held" }
        if changed.isEmpty { return "canary \(canary.version): \(rows.count - rows.filter { $0.skipped != nil }.count) outcome(s) the same as \(old.version): cut-over may go on" }
        return "canary \(canary.version): \(changed.count) outcome(s) changed against \(old.version): cut-over held · "
            + changed.map { "\($0.id): " + $0.diff.joined(separator: ", ") }.joined(separator: "; ")
    }
}

public enum DeploySmoke {
    /// The stories smoke runs after a deploy: `deploy_smoke: [ids]` in `trials/suites.yaml`, else the scenario ids in
    /// `package/manifest.yaml` `install.smoke`, else the Smoke set's members (tagged `sample`). Which of them may run on
    /// a target is `safe_on`'s business, never this list's.
    public static func ids(_ p: SystemProject) -> [ScenarioID] {
        let all = ScenarioCodec.load(p).scenarios
        let known = Set(all.map(\.id))
        if let list = p.file(TrialSuites.file)?["deploy_smoke"]?.array.compactMap(\.string), !list.isEmpty { return list }
        let manifest = (p.file("package/manifest.yaml")?["install"]?["smoke"]?.array ?? []).compactMap(\.string).filter { known.contains($0) }
        if !manifest.isEmpty { return manifest }
        return all.filter { $0.tags?.contains("sample") == true }.map(\.id)
    }

    final class Box: @unchecked Sendable { var last: RecordingTarget? }

    /// Runs `ids` on the target `make` gives (one fresh target per story), each also on the emulator for the contract.
    public static func run(project p: SystemProject, ids: [ScenarioID]? = nil, kind: TargetKind = .staging, environment: String, version: String,
                           target name: String, make: @escaping @Sendable () -> ScenarioTarget) -> DeploySmokeReport {
        let want = ids ?? Self.ids(p)
        let all = ScenarioCodec.load(p).scenarios
        let box = Box(), ref = Box()
        var remote = ScenarioRunner(project: p, parallel: false)
        remote.targetKind = kind
        remote.makeTarget = { _ in let r = RecordingTarget(make()); box.last = r; return r }
        var local = ScenarioRunner(project: p, parallel: false)
        local.makeTarget = { proj in let r = RecordingTarget(EmulatorTarget(project: proj)); ref.last = r; return r }
        var rows: [DeploySmokeReport.Row] = []
        var contract: [String] = []
        for id in want {
            guard let s = all.first(where: { $0.id == id }) else {
                rows.append(.init(id: id, result: "fail", reason: "no such story", findings: ["deploy_smoke names \(id), which is not a story"], outcome: nil))
                continue
            }
            box.last = nil
            let r = remote.run(s)
            if case .skipped(let why) = r.result {
                rows.append(.init(id: id, result: "skipped", reason: why, findings: [], outcome: nil))
                continue
            }
            var findings = (r.expectations + r.rules).filter { !$0.ok }.map(\.message)
            // H8c: the same story on the emulator, call for call.
            ref.last = nil
            _ = local.run(s)
            var broke: [String] = []
            if let got = box.last?.answers, let exp = ref.last?.answers {
                for (i, e) in exp.enumerated() {
                    guard i < got.count, got[i].call == e.call else { continue }
                    let v = RuntimeContract.check(target: got[i].value, emulator: e.value)
                    if !v.isEmpty { broke.append(RuntimeContract.sentence(name, e.call, v)) }
                }
            }
            contract += broke
            findings += broke
            let ok: Bool = { if case .pass = r.result { return broke.isEmpty }; return false }()
            rows.append(.init(id: id, result: ok ? "pass" : "fail", reason: nil, findings: findings, outcome: r.outcome))
        }
        return DeploySmokeReport(environment: environment, version: version, target: name, kind: kind, rows: rows, contract: contract)
    }

    /// H8e · The canary slice and the old version, the same list on each; outcomes compared like a baseline change.
    public static func canary(project p: SystemProject, ids: [ScenarioID]? = nil, kind: TargetKind = .staging, environment: String,
                              old: (version: String, name: String, make: @Sendable () -> ScenarioTarget),
                              canary: (version: String, name: String, make: @Sendable () -> ScenarioTarget)) -> CanaryReport {
        let c = run(project: p, ids: ids, kind: kind, environment: environment + " (canary)", version: canary.version, target: canary.name, make: canary.make)
        let o = run(project: p, ids: ids, kind: kind, environment: environment, version: old.version, target: old.name, make: old.make)
        let rows: [CanaryReport.Row] = c.rows.map { row in
            if let why = row.reason, row.result == "skipped" { return .init(id: row.id, diff: [], skipped: why) }
            let was = o.rows.first { $0.id == row.id }?.outcome
            guard let was, let now = row.outcome else {
                return .init(id: row.id, diff: was == nil && row.outcome == nil ? [] : ["outcome: \(was == nil ? "none" : "one") → \(row.outcome == nil ? "none" : "one")"], skipped: nil)
            }
            return .init(id: row.id, diff: Baselines.diff(was, now), skipped: nil)
        }
        return CanaryReport(canary: c, old: o, rows: rows)
    }
}

import Foundation

// LAB-2635 · V2 F9 batch 2 (build plan item 56; gap analysis W2, § 2 #7 and #10; V1 screens 06-x Ship home, Promote,
// Deploys) · Ship › Path: the promotion path as a workbench. Each environment is a *zone* (local · staging · customer VM)
// holding its secret blocks (by reference, never a value) and config. Promotion wires run left to right and carry
// condition chips: the three that never come off (exam bar, package check, Ship-gate trials; T7's gate is kept on every
// promotion) and the ones a team adds (soaked for n hours, approved by a role card). A canary block may sit on a wire
// (a % dial and the error rate it must stay under). Every environment something promotes into has a rollback wire
// (dashed, back to the previous freight or to another environment) that cannot be deleted (C15).
//
// The file is `ship/environments.yaml`, F2's minimal model (`EnvironmentsModel`: `environments[]` with `id`, `kind`,
// `promotes_to`, `rollback`, `secrets`, `config`), with two additive keys: `format`, and `promotions[]` (one per wire:
// `from`, `to`, `conditions`, `canary`). F2's reader ignores the new keys, so C14 and C15 read the same file. A project
// with no file gets the default path (local → staging → customer VM), written on the first change.
//
// Promotions are recorded where F6's composer records them (`package/promotions.json`, `{version, to, at, …}`), so the
// composer's "after staging" ghost and the Path agree. Promotion is permission, not deployment (V1 § 4.3): the deploy
// itself stays Woodpecker → Kargo for hosted targets and `install.sh` on a customer VM.

/// A secret block: a name and where the value is kept (`keychain:…`, `cluster-secret:…`, `vault:…`). Never a value.
public struct SecretRef: Equatable, Sendable, Identifiable {
    public var name: String
    public var ref: String
    public var id: String { name }
    public init(name: String, ref: String) { self.name = name; self.ref = ref }
}

/// A condition chip on a promotion wire.
public enum PromotionCondition: Equatable, Hashable, Sendable {
    case examBar, packageCheck, trialsGate
    case soak(hours: Double)
    case approvedBy(card: String)

    /// The three every promotion carries (D18 / D41 exam bar in real mode, F6 package check, T7 Ship-gate trials).
    public static let required: [PromotionCondition] = [.examBar, .packageCheck, .trialsGate]
    public var isRequired: Bool { Self.required.contains(self) }

    public var chip: String {
        switch self {
        case .examBar: return "exam bar"
        case .packageCheck: return "package check"
        case .trialsGate: return "trials gate"
        case .soak(let h): return "soaked ≥ \(C13NestedBudgetsFit.fmt(h)) h"
        case .approvedBy(let c): return "approved by \(c)"
        }
    }

    public var json: JSONValue {
        switch self {
        case .examBar: return "exam_bar"
        case .packageCheck: return "package_check"
        case .trialsGate: return "trials_gate"
        case .soak(let h): return .object(["soak_hours": .number(h)])
        case .approvedBy(let c): return .object(["approved_by": .string(c)])
        }
    }

    public init?(json v: JSONValue) {
        switch v.string {
        case "exam_bar"?: self = .examBar
        case "package_check"?: self = .packageCheck
        case "trials_gate"?: self = .trialsGate
        default:
            if let h = v["soak_hours"]?.double { self = .soak(hours: h) }
            else if let c = v["approved_by"]?.string { self = .approvedBy(card: c) }
            else { return nil }
        }
    }

    var doc: DocNode {
        switch self {
        case .soak(let h): return .map([DocEntry("soak_hours", .scalar(.number(h)))])
        case .approvedBy(let c): return .map([DocEntry("approved_by", .string(c))])
        default: return .scalar(json)
        }
    }
}

/// A canary block on a promotion wire: the share of traffic the new freight takes first, and the error rate it must
/// stay under before it takes the rest.
public struct Canary: Equatable, Sendable {
    public var percent: Double
    public var errorMax: Double
    public init(percent: Double = 10, errorMax: Double = 0.02) { self.percent = percent; self.errorMax = errorMax }
    public var line: String { "\(C13NestedBudgetsFit.fmt(percent))% first · errors ≤ \(C13NestedBudgetsFit.fmt(errorMax * 100))%" }
}

public struct ShipEnvironment: Equatable, Sendable, Identifiable {
    public var id: String
    /// local · staging · customer-vm (or a kind of the team's own).
    public var kind: String
    public var title: String?
    public var promotesTo: [String]
    public var rollback: String?
    public var secrets: [SecretRef]
    /// Settings by name, in file order (region, tenant, compute …). Values only by reference when secret (C14).
    public var config: [(String, JSONValue)]
    public init(id: String, kind: String, title: String? = nil, promotesTo: [String] = [], rollback: String? = nil, secrets: [SecretRef] = [],
                config: [(String, JSONValue)] = []) {
        self.id = id; self.kind = kind; self.title = title; self.promotesTo = promotesTo; self.rollback = rollback; self.secrets = secrets; self.config = config
    }
    public var name: String { title ?? Self.defaultTitle(kind) ?? id }
    public static func defaultTitle(_ kind: String) -> String? {
        switch kind { case "local": return "Local · emulator"; case "staging": return "Staging"; case "customer-vm": return "Customer VM"; default: return nil }
    }
    /// The F6 composer target this environment is (nil = a kind of the team's own: only the path's own gates apply).
    public var target: PackageComposer.Target? {
        switch kind { case "local": return .emulator; case "staging": return .staging; case "customer-vm": return .customerVM; default: return nil }
    }
    /// The name `package/promotions.json` records (F6 writes `emulator`, `staging`, `customer-vm`).
    public var recordName: String { target?.rawValue ?? id }

    public static func == (a: ShipEnvironment, b: ShipEnvironment) -> Bool {
        a.id == b.id && a.kind == b.kind && a.title == b.title && a.promotesTo == b.promotesTo && a.rollback == b.rollback && a.secrets == b.secrets
            && a.config.map(\.0) == b.config.map(\.0) && zip(a.config, b.config).allSatisfy { DocTree.equivalent($0.1, $1.1) }
    }
}

public struct PromotionWire: Equatable, Sendable, Identifiable {
    public var from: String
    public var to: String
    public var conditions: [PromotionCondition]
    public var canary: Canary?
    public var id: String { "\(from)>\(to)" }
    public init(from: String, to: String, conditions: [PromotionCondition] = PromotionCondition.required, canary: Canary? = nil) {
        self.from = from; self.to = to; self.conditions = conditions; self.canary = canary
    }
    public var missingRequired: [PromotionCondition] { PromotionCondition.required.filter { !conditions.contains($0) } }
    public var chips: String { conditions.map(\.chip).joined(separator: " · ") }
}

/// One line of `package/promotions.json` that concerns an environment.
public struct Freight: Equatable, Sendable {
    public var version: String
    public var at: String
    /// "promoted", "canary", "canary passed", "rolled back".
    public var how: String
    public var from: String?
}

public struct PromotionPath: Equatable, Sendable {
    public static let file = EnvironmentsModel.file
    public static let promotionsFile = "package/promotions.json"
    public static let approvalsFile = "ship/approvals.json"
    public static let formatVersion = 1

    public var environments: [ShipEnvironment]
    public var wires: [PromotionWire]
    public var note: String?
    public var readOnly: Bool
    public var projectName: String
    /// True when the project has no `ship/environments.yaml` yet (the default path is shown; the first change writes it).
    public var isDefault: Bool
    /// `package/promotions.json`'s rows, oldest first.
    public var promotions: [JSONValue]
    /// `ship/approvals.json`'s rows (`{version, to, by, card, at}`).
    public var approvals: [JSONValue]
    /// The package's env names (`package/manifest.yaml` `env`): the names a secret block may stand for.
    public var packageEnv: [String]
    public var team: TeamRegistry?

    public struct Refusal: Error, LocalizedError, Equatable { public var message: String; public var errorDescription: String? { message } }

    public init(environments: [ShipEnvironment], wires: [PromotionWire], note: String? = nil, readOnly: Bool = false, projectName: String = "",
                isDefault: Bool = false, promotions: [JSONValue] = [], approvals: [JSONValue] = [], packageEnv: [String] = [], team: TeamRegistry? = nil) {
        self.environments = environments; self.wires = wires; self.note = note; self.readOnly = readOnly; self.projectName = projectName
        self.isDefault = isDefault; self.promotions = promotions; self.approvals = approvals; self.packageEnv = packageEnv; self.team = team
    }

    /// Local → staging → customer VM; both promoted-into environments roll back to their previous freight. The wire into
    /// the customer VM carries a 10% canary (errors ≤ 2%) and a 24-hour soak on staging.
    public static func defaultPath() -> (environments: [ShipEnvironment], wires: [PromotionWire]) {
        let envs = [ShipEnvironment(id: "local", kind: "local", promotesTo: ["staging"]),
                    ShipEnvironment(id: "staging", kind: "staging", promotesTo: ["customer-vm"], rollback: EnvironmentsModel.previousFreight),
                    ShipEnvironment(id: "customer-vm", kind: "customer-vm", rollback: EnvironmentsModel.previousFreight)]
        let wires = [PromotionWire(from: "local", to: "staging"),
                     PromotionWire(from: "staging", to: "customer-vm", conditions: PromotionCondition.required + [.soak(hours: 24)], canary: Canary())]
        return (envs, wires)
    }

    // MARK: Reading

    public static func parse(_ v: JSONValue) -> (environments: [ShipEnvironment], wires: [PromotionWire], note: String?) {
        var envs: [ShipEnvironment] = []
        for e in v["environments"]?.array ?? [] {
            guard let id = e["id"]?.string else { continue }
            var cfg: [(String, JSONValue)] = []
            if case .object(let o)? = e["config"] { cfg = o.keys.sorted().map { ($0, o[$0]!) } }
            envs.append(ShipEnvironment(id: id, kind: e["kind"]?.string ?? id, title: e["title"]?.string,
                                        promotesTo: e["promotes_to"]?.array.compactMap(\.string) ?? [], rollback: e["rollback"]?.string,
                                        secrets: (e["secrets"]?.array ?? []).compactMap { s in s["name"]?.string.map { SecretRef(name: $0, ref: s["ref"]?.string ?? "") } },
                                        config: cfg))
        }
        var wires: [PromotionWire] = []
        let declared = v["promotions"]?.array ?? []
        for e in envs {
            for t in e.promotesTo {
                let d = declared.first { $0["from"]?.string == e.id && $0["to"]?.string == t }
                // A wire the file names only in `promotes_to` (F2's shape) carries the required chips.
                let conds = d.map { ($0["conditions"]?.array ?? []).compactMap(PromotionCondition.init(json:)) } ?? PromotionCondition.required
                let canary = d?["canary"].flatMap { c -> Canary? in
                    guard c != .null else { return nil }
                    return Canary(percent: c["percent"]?.double ?? 10, errorMax: c["error_max"]?.double ?? 0.02)
                }
                wires.append(PromotionWire(from: e.id, to: t, conditions: conds, canary: canary))
            }
        }
        return (envs, wires, v["note"]?.string)
    }

    public static func load(project: String, readOnly: Bool? = nil) -> PromotionPath {
        let read = { (rel: String) in SystemProjectChecks.read(project, rel) }
        let sys = read("system.yaml")
        let raw = read(file)
        let parsed = raw.map(parse) ?? { let d = defaultPath(); return (d.environments, d.wires, nil) }()
        return PromotionPath(environments: parsed.environments, wires: parsed.wires, note: parsed.note,
                             readOnly: readOnly ?? (sys?["read_only"]?.bool ?? false), projectName: sys?["name"]?.string ?? (project as NSString).lastPathComponent,
                             isDefault: raw == nil, promotions: read(promotionsFile)?["promotions"]?.array ?? [],
                             approvals: read(approvalsFile)?["approvals"]?.array ?? [],
                             packageEnv: read("package/manifest.yaml")?["env"]?.array.compactMap(\.string) ?? [], team: TeamRegistry.load(project: project))
    }

    public func environment(_ id: String) -> ShipEnvironment? { environments.first { $0.id == id } }
    public func wire(_ from: String, _ to: String) -> PromotionWire? { wires.first { $0.from == from && $0.to == to } }
    public var promotedInto: Set<String> { Set(wires.map(\.to)) }
    /// The environments a wire leads into `id` from.
    public func upstream(of id: String) -> [String] { wires.filter { $0.to == id }.map(\.from) }

    /// Left to right: each environment after everything that promotes into it.
    public var ordered: [ShipEnvironment] {
        var depth: [String: Int] = [:]
        func d(_ id: String, _ seen: Set<String>) -> Int {
            if let v = depth[id] { return v }
            let ups = upstream(of: id).filter { !seen.contains($0) }
            let v = ups.isEmpty ? 0 : (ups.map { d($0, seen.union([id])) }.max() ?? 0) + 1
            depth[id] = v
            return v
        }
        return environments.enumerated().sorted { a, b in
            let (da, db) = (d(a.element.id, []), d(b.element.id, []))
            return da != db ? da < db : a.offset < b.offset
        }.map(\.element)
    }

    /// F2's model of this path (what C14 and C15 read).
    public var model: EnvironmentsModel {
        EnvironmentsModel(environments.map { e in
            .init(id: e.id, kind: e.kind, promotesTo: e.promotesTo, rollback: e.rollback,
                  config: e.config.isEmpty ? nil : .object(Dictionary(e.config, uniquingKeysWith: { a, _ in a })))
        })
    }

    /// C15 and C14 (config half) on this path, as the checks report them.
    public var checkProblems: [String] {
        let ctx = CheckContext(environments: model)
        return (C15ARollbackPathAlwaysExists().runProject(ctx) + C14SecretsNeverInPinnedParts().runProject(ctx)).map { "\($0.check): \($0.message)" }
    }

    /// What is wrong or missing: the checks, a wire without a required chip, a secret named in the package's env that no
    /// environment beyond local holds (a warning: Promote does not hold for it, the deploy would).
    public var problems: [String] {
        var out = checkProblems
        for w in wires where !w.missingRequired.isEmpty {
            out.append("the wire \(w.from) → \(w.to) has no \(w.missingRequired.map(\.chip).joined(separator: ", ")): every promotion carries the exam bar, the package check and the trials gate")
        }
        return out
    }

    public var warnings: [String] {
        let secretish = packageEnv.filter(Self.looksSecret)
        var out: [String] = []
        for e in environments where e.kind != "local" && promotedInto.contains(e.id) {
            let held = Set(e.secrets.map(\.name))
            let missing = secretish.filter { !held.contains($0) }
            if !missing.isEmpty { out.append("\(e.name) holds no secret block for \(missing.joined(separator: ", ")) (named in the package's env)") }
        }
        return out
    }

    /// A name that reads like a secret (KEY, TOKEN, SECRET, PASSWORD).
    public static func looksSecret(_ name: String) -> Bool {
        let u = name.uppercased()
        return ["KEY", "TOKEN", "SECRET", "PASSWORD"].contains { u.contains($0) }
    }

    // MARK: Freight (what each environment runs, from package/promotions.json)

    public func history(_ envId: String) -> [Freight] {
        guard let e = environment(envId) else { return [] }
        return promotions.filter { $0["to"]?.string == e.recordName || $0["to"]?.string == e.id }.compactMap { r in
            guard let v = r["version"]?.string else { return nil }
            let how = r["rolled_back_from"] != nil ? "rolled back" : r["canary_passed"]?.bool == true ? "canary passed" : r["canary"]?.double != nil ? "canary" : "promoted"
            return Freight(version: v, at: r["at"]?.string ?? "", how: how, from: r["from"]?.string)
        }
    }

    /// The freight an environment runs now (local runs whatever is being designed: nil).
    public func current(_ envId: String) -> Freight? { history(envId).last.flatMap { $0.version == Self.nothing ? nil : $0 } }

    /// What a rollback records when a first canary fails: the environment runs nothing again.
    public static let nothing = "none"

    /// The freight before the current one (a different version), which a `previous-freight` rollback returns to.
    public func previousFreight(_ envId: String) -> String? {
        let h = history(envId)
        guard let now = h.last?.version else { return nil }
        return h.dropLast().last { $0.version != now && $0.version != Self.nothing }?.version
    }

    /// Is a canary running in this environment (promoted with a canary, not yet passed or rolled back)?
    public func canaryRunning(_ envId: String) -> Freight? { current(envId).flatMap { $0.how == "canary" ? $0 : nil } }

    // MARK: Gates on a wire

    /// Why `version` may not go along `from → to` now (empty = it may). The composer gives the exam bar, the package
    /// check and the Ship-gate trials (T7) for the version it holds; the path adds soak, approvals, what the upstream
    /// environment runs, and the wire's own required chips.
    public func blocked(from: String, to: String, version: String, composer: PackageComposer, now: Date = Date()) -> [String] {
        guard let w = wire(from, to), let src = environment(from), let dst = environment(to) else { return ["there is no promotion wire from \(from) to \(to)"] }
        var why: [String] = []
        if !w.missingRequired.isEmpty {
            why.append("the wire has no \(w.missingRequired.map(\.chip).joined(separator: ", ")): Ship never promotes without the exam bar, the package check and the trials gate")
        }
        for c in w.conditions {
            switch c {
            case .examBar: why += composer.examGate.reasons.map { "exam bar: \($0)" }
            case .packageCheck: why += composer.packageGate.reasons.map { "package check: \($0)" }
            case .trialsGate:
                // T7: the same decision Promote makes everywhere (`PromotionGate.decide(…, trials:)`), its trials half.
                why += composer.trialsGate.reasons.map { "Trials: \($0)" }
            case .soak(let h):
                guard let cur = current(from), cur.version == version, let at = ISO8601DateFormatter().date(from: cur.at) else {
                    if src.kind != "local" { why.append("soak: \(version) has not run on \(src.name) yet") }
                    continue
                }
                let ran = now.timeIntervalSince(at) / 3600
                if ran + 1e-9 < h { why.append("soak: \(version) has run on \(src.name) for \(C13NestedBudgetsFit.fmt((ran * 10).rounded() / 10)) h of \(C13NestedBudgetsFit.fmt(h))") }
            case .approvedBy(let card):
                let people = Set(team?.role(card)?.people ?? [])
                let ok = approvals.contains { a in a["version"]?.string == version && a["to"]?.string == dst.id && people.contains(a["by"]?.string ?? "") }
                if !ok { why.append("approval: nobody on \(team?.role(card)?.name ?? card) has approved \(version) for \(dst.name)") }
            }
        }
        if src.kind != "local" {
            if current(from)?.version != version { why.append("\(version) has not reached \(src.name) yet") }
            else if canaryRunning(from) != nil { why.append("\(src.name) is still on its canary for \(version)") }
        }
        if composer.version != version { why.append("the package composer holds \(composer.version), not \(version)") }
        return why
    }

    // MARK: Editing (each refusal says why; `save` writes)

    func guardWritable() throws {
        if readOnly { throw Refusal(message: "\(projectName) is read-only: copy it to a project of your own to change its promotion path") }
    }

    static func slug(_ s: String) -> String {
        let parts = s.lowercased().split { !($0.isLetter || $0.isNumber) }
        return parts.isEmpty ? "environment" : parts.joined(separator: "-")
    }

    @discardableResult
    public mutating func addEnvironment(kind: String, title: String? = nil) throws -> String {
        try guardWritable()
        let base = Self.slug(title ?? kind)
        var id = base, n = 2
        while environment(id) != nil { id = "\(base)-\(n)"; n += 1 }
        environments.append(ShipEnvironment(id: id, kind: kind, title: title))
        return id
    }

    /// Removes a zone; refused for the local zone, while another environment rolls back to it (C15), or while it holds
    /// freight.
    public mutating func removeEnvironment(_ id: String) throws {
        try guardWritable()
        guard let e = environment(id) else { return }
        if e.kind == "local" { throw Refusal(message: "the local zone is where every package starts: it stays") }
        let back = environments.filter { $0.rollback == id }.map(\.name)
        if !back.isEmpty { throw Refusal(message: "C15 refuses: \(back.joined(separator: ", ")) roll\(back.count == 1 ? "s" : "") back to \(e.name); point the rollback elsewhere first") }
        if let f = current(id) { throw Refusal(message: "\(e.name) runs \(f.version): roll it back or retire it in the deploy first") }
        environments.removeAll { $0.id == id }
        for i in environments.indices { environments[i].promotesTo.removeAll { $0 == id } }
        wires.removeAll { $0.from == id || $0.to == id }
    }

    /// A promotion wire with the three required chips; the target gets a rollback to its previous freight if it had none.
    public mutating func connect(_ from: String, _ to: String) throws {
        try guardWritable()
        guard from != to, let fi = environments.firstIndex(where: { $0.id == from }), let ti = environments.firstIndex(where: { $0.id == to }) else {
            throw Refusal(message: "a promotion wire runs between two different environments")
        }
        if environments[ti].kind == "local" { throw Refusal(message: "nothing promotes into the local zone: it is where a package is rehearsed") }
        if wire(from, to) != nil { return }
        if Self.reaches(wires, from: to, to: from) { throw Refusal(message: "\(environments[ti].name) already promotes on to \(environments[fi].name): a path never loops") }
        environments[fi].promotesTo.append(to)
        wires.append(PromotionWire(from: from, to: to))
        if environments[ti].rollback == nil { environments[ti].rollback = EnvironmentsModel.previousFreight }
    }

    static func reaches(_ wires: [PromotionWire], from: String, to: String) -> Bool {
        var seen: Set<String> = [], todo = [from]
        while let n = todo.popLast() {
            if n == to { return true }
            guard seen.insert(n).inserted else { continue }
            todo += wires.filter { $0.from == n }.map(\.to)
        }
        return false
    }

    public mutating func disconnect(_ from: String, _ to: String) throws {
        try guardWritable()
        guard wire(from, to) != nil else { return }
        wires.removeAll { $0.from == from && $0.to == to }
        if let i = environments.firstIndex(where: { $0.id == from }) { environments[i].promotesTo.removeAll { $0 == to } }
    }

    /// The rollback wire cannot be deleted (C15): an environment something promotes into always has a way back.
    public mutating func removeRollback(_ env: String) throws {
        try guardWritable()
        guard let e = environment(env) else { return }
        if promotedInto.contains(env) || e.rollback != nil {
            throw Refusal(message: "C15 refuses: the rollback wire can't be deleted; \(e.name) is promoted into and must always have a way back. Point it at the previous freight or another environment instead.")
        }
    }

    /// Points the rollback at the previous freight or another environment (never itself, never nowhere).
    public mutating func setRollback(_ env: String, to target: String) throws {
        try guardWritable()
        guard let i = environments.firstIndex(where: { $0.id == env }) else { return }
        if target.isEmpty { try removeRollback(env); return }
        if target == env { throw Refusal(message: "C15 refuses: \(environments[i].name) can't roll back to itself") }
        if target != EnvironmentsModel.previousFreight && environment(target) == nil {
            throw Refusal(message: "C15 refuses: \(target) is not an environment or the previous freight")
        }
        environments[i].rollback = target
    }

    public mutating func addCondition(_ c: PromotionCondition, from: String, to: String) throws {
        try guardWritable()
        guard let i = wires.firstIndex(where: { $0.from == from && $0.to == to }) else { throw Refusal(message: "no wire \(from) → \(to)") }
        if case .soak(let h) = c, h <= 0 { throw Refusal(message: "a soak is more than 0 hours") }
        if case .approvedBy(let card) = c, let t = team, t.role(card) == nil { throw Refusal(message: "C8 refuses: \(card) is not a role card on the team") }
        // One soak and one approval per card: a new one replaces the old.
        wires[i].conditions.removeAll { old in
            switch (old, c) { case (.soak, .soak): return true; case (.approvedBy(let a), .approvedBy(let b)): return a == b; default: return old == c }
        }
        wires[i].conditions.append(c)
    }

    /// Takes a chip off a wire; the exam bar, the package check and the trials gate never come off.
    public mutating func removeCondition(_ c: PromotionCondition, from: String, to: String) throws {
        try guardWritable()
        guard let i = wires.firstIndex(where: { $0.from == from && $0.to == to }) else { return }
        if c.isRequired {
            let why: String
            switch c {
            case .trialsGate: why = "the trials gate stays on every promotion: Ship promotes only when the Ship-gate trials passed in real mode (T7)"
            case .examBar: why = "the exam bar stays on every promotion: only real-mode exam results open it (D18, D41)"
            default: why = "the package check stays on every promotion: no secrets, every image and model pinned, the contract complete"
            }
            throw Refusal(message: why)
        }
        wires[i].conditions.removeAll { $0 == c }
    }

    public mutating func setCanary(_ c: Canary?, from: String, to: String) throws {
        try guardWritable()
        guard let i = wires.firstIndex(where: { $0.from == from && $0.to == to }) else { throw Refusal(message: "no wire \(from) → \(to)") }
        if let c {
            if !(1...99).contains(c.percent) { throw Refusal(message: "a canary takes between 1% and 99% of the traffic first") }
            if !(0...1).contains(c.errorMax) { throw Refusal(message: "a canary's error bar is a rate between 0 and 1") }
            if environment(to)?.kind == "local" { throw Refusal(message: "the local zone takes no canary") }
        }
        wires[i].canary = c
    }

    /// A secret block dropped into an environment's zone. The value never comes here: a name and a reference only (C14).
    public mutating func addSecret(_ s: SecretRef, to env: String) throws {
        try guardWritable()
        try SecretPlacement.validate(s)
        guard let i = environments.firstIndex(where: { $0.id == env }) else { throw Refusal(message: "no environment \(env)") }
        if environments[i].secrets.contains(where: { $0.name == s.name }) { throw Refusal(message: "\(environments[i].name) already holds \(s.name)") }
        environments[i].secrets.append(s)
    }

    public mutating func removeSecret(_ name: String, from env: String) throws {
        try guardWritable()
        guard let i = environments.firstIndex(where: { $0.id == env }) else { return }
        environments[i].secrets.removeAll { $0.name == name }
    }

    /// A secret block dragged from one zone to another.
    public mutating func moveSecret(_ name: String, from: String, to: String) throws {
        try guardWritable()
        guard from != to, let s = environment(from)?.secrets.first(where: { $0.name == name }) else { return }
        try addSecret(s, to: to)
        try removeSecret(name, from: from)
    }

    /// A config setting; a key or token value is refused (C14: store it by reference in a secret block).
    public mutating func setConfig(_ key: String, _ value: JSONValue?, in env: String) throws {
        try guardWritable()
        guard let i = environments.firstIndex(where: { $0.id == env }) else { return }
        if let v = value, !C14SecretsNeverInPinnedParts.secrets(in: v, at: key).isEmpty {
            throw Refusal(message: "C14 refuses: that is a key or token value; keep it in a secret block (Keychain or a cluster secret) and name it here")
        }
        if let j = environments[i].config.firstIndex(where: { $0.0 == key }) {
            if let v = value { environments[i].config[j].1 = v } else { environments[i].config.remove(at: j) }
        } else if let v = value { environments[i].config.append((key, v)) }
    }

    public mutating func rename(_ env: String, _ title: String) throws {
        try guardWritable()
        guard let i = environments.firstIndex(where: { $0.id == env }) else { return }
        let t = title.trimmingCharacters(in: .whitespaces)
        environments[i].title = t.isEmpty || t == ShipEnvironment.defaultTitle(environments[i].kind) ? nil : t
    }

    // MARK: Promote, canary, roll back (each writes package/promotions.json)

    mutating func record(_ row: JSONValue, project: String) throws {
        var list = SystemProjectChecks.read(project, Self.promotionsFile)?["promotions"]?.array ?? []
        list.append(row)
        try BuildPlaceFiles.write(.object(["promotions": .array(list)]), project: project, rel: Self.promotionsFile)
        promotions = list
        try ProjectManifest.refresh(project: project, paths: [Self.promotionsFile],
                                    added: [Self.promotionsFile: .init(path: Self.promotionsFile, dataClass: "synthetic", source: "written in One Roof's Ship path", licence: "same as One Roof")])
    }

    static func stamp(_ d: Date) -> String { ISO8601DateFormatter().string(from: d) }

    /// Promotes the composer's package along `from → to`, refused with every reason when a chip holds it. A wire with a
    /// canary starts the canary; `finishCanary` takes it the rest of the way or rolls it back.
    public mutating func promote(from: String, to: String, composer: PackageComposer, project: String, now: Date = Date()) throws {
        try guardWritable()
        let v = composer.version
        let why = blocked(from: from, to: to, version: v, composer: composer, now: now)
        if !why.isEmpty { throw Refusal(message: "Not promoted: " + why.joined(separator: " · ")) }
        guard let w = wire(from, to), let dst = environment(to) else { return }
        var row: [String: JSONValue] = ["version": .string(v), "to": .string(dst.recordName), "from": .string(from), "at": .string(Self.stamp(now)), "via": "path",
                                        "conditions": .array(w.conditions.map { .string($0.chip) }),
                                        "exam": .array(composer.examGate.passes.map { .string($0) }), "trials": .array(composer.trialsGate.passes.map { .string($0) })]
        if let c = w.canary { row["canary"] = .number(c.percent); row["error_max"] = .number(c.errorMax) }
        try record(.object(row), project: project)
    }

    /// Ends a running canary: at or under its error bar the freight takes all the traffic; over it, the environment rolls
    /// back to its previous freight on its own.
    @discardableResult
    public mutating func finishCanary(_ env: String, observedErrorRate rate: Double, project: String, now: Date = Date()) throws -> Bool {
        try guardWritable()
        guard let e = environment(env), let run = canaryRunning(env) else { throw Refusal(message: "no canary is running in \(environment(env)?.name ?? env)") }
        let max = upstream(of: env).compactMap { wire($0, env)?.canary?.errorMax }.first ?? Canary().errorMax
        if rate <= max + 1e-12 {
            try record(.object(["version": .string(run.version), "to": .string(e.recordName), "at": .string(Self.stamp(now)), "via": "path",
                                "canary_passed": true, "error_rate": .number(rate)]), project: project)
            return true
        }
        try rollBack(env, project: project, now: now, why: "canary errors \(C13NestedBudgetsFit.fmt((rate * 1000).rounded() / 10))% > \(C13NestedBudgetsFit.fmt(max * 100))%")
        return false
    }

    /// Follows the rollback wire: back to the previous freight, or to what the named environment runs.
    public mutating func rollBack(_ env: String, project: String, now: Date = Date(), why: String = "rolled back by hand") throws {
        try guardWritable()
        guard let e = environment(env) else { return }
        guard let cur = current(env) else { throw Refusal(message: "\(e.name) runs nothing yet: there is nothing to roll back") }
        let back: String?
        switch e.rollback {
        case EnvironmentsModel.previousFreight?: back = previousFreight(env)
        case let other?: back = current(other)?.version
        case nil: back = nil
        }
        // A first canary that fails leaves the environment running nothing (it never took all the traffic).
        guard let to = back ?? (cur.how == "canary" ? Self.nothing : nil) else {
            throw Refusal(message: "\(e.name) has run only \(cur.version): there is no earlier freight to go back to")
        }
        try record(.object(["version": .string(to), "to": .string(e.recordName), "at": .string(Self.stamp(now)), "via": "path",
                            "rolled_back_from": .string(cur.version), "why": .string(why)]), project: project)
    }

    /// Records an approval by a person (for an `approved by <card>` chip); they must sit on a role card.
    public mutating func approve(version: String, for env: String, by person: String, project: String, now: Date = Date()) throws {
        try guardWritable()
        guard let p = team?.person(person) else { throw Refusal(message: "C8 refuses: \(person) is not on the team") }
        var list = SystemProjectChecks.read(project, Self.approvalsFile)?["approvals"]?.array ?? []
        list.append(.object(["version": .string(version), "to": .string(env), "by": .string(p.id), "at": .string(Self.stamp(now))]))
        try BuildPlaceFiles.write(.object(["approvals": .array(list)]), project: project, rel: Self.approvalsFile)
        approvals = list
        try ProjectManifest.refresh(project: project, paths: [Self.approvalsFile],
                                    added: [Self.approvalsFile: .init(path: Self.approvalsFile, dataClass: "synthetic", source: "written in One Roof's Ship path", licence: "same as One Roof")])
    }

    // MARK: The file

    /// `ship/environments.yaml`: `format`, `note`, `environments` (F2's keys in F2's order, then `title`), `promotions`.
    public var doc: DocFile {
        let envs: [DocNode] = environments.map { e in
            var es = [DocEntry("id", .string(e.id)), DocEntry("kind", .string(e.kind))]
            if let t = e.title { es.append(DocEntry("title", .string(t))) }
            es.append(DocEntry("promotes_to", .list(e.promotesTo.map { .string($0) })))
            if let r = e.rollback { es.append(DocEntry("rollback", .string(r))) }
            if !e.secrets.isEmpty {
                es.append(DocEntry("secrets", .list(e.secrets.map { .map([DocEntry("name", .string($0.name)), DocEntry("ref", .string($0.ref))]) })))
            }
            if !e.config.isEmpty { es.append(DocEntry("config", .map(e.config.map { DocEntry($0.0, DocNode.from($0.1)) }))) }
            return .map(es)
        }
        let promos: [DocNode] = wires.map { w in
            var es = [DocEntry("from", .string(w.from)), DocEntry("to", .string(w.to)), DocEntry("conditions", .list(w.conditions.map(\.doc)))]
            if let c = w.canary { es.append(DocEntry("canary", .map([DocEntry("percent", .scalar(.number(c.percent))), DocEntry("error_max", .scalar(.number(c.errorMax)))]))) }
            return .map(es)
        }
        var top = [DocEntry("format", .scalar(.number(Double(Self.formatVersion))))]
        if let n = note { top.append(DocEntry("note", .string(n))) }
        top += [DocEntry("environments", .list(envs)), DocEntry("promotions", .list(promos))]
        return DocFile(root: .map(top), syntax: .json(indent: 2))
    }

    public var text: String { doc.text }

    /// Writes `ship/environments.yaml` (refused while C15 or C14 would fail) and its manifest entry. Returns the files
    /// written.
    @discardableResult
    public mutating func save(project: String) throws -> [String] {
        try guardWritable()
        if let p = checkProblems.first { throw Refusal(message: "ship/environments.yaml would not hold together: \(p)") }
        let url = URL(fileURLWithPath: project).appendingPathComponent(Self.file)
        guard (try? String(contentsOf: url, encoding: .utf8)) != text else { return [] }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url, options: .atomic)
        isDefault = false
        try ProjectManifest.refresh(project: project, paths: [Self.file],
                                    added: [Self.file: .init(path: Self.file, dataClass: "synthetic", source: "written in One Roof's Ship path", licence: "same as One Roof")])
        return [Self.file]
    }

    // MARK: The canvas

    public static func zoneFrame(_ env: String) -> FrameID { "zone:env:\(env)" }
    public static func envBlock(_ env: String) -> BlockID { "env:\(env)" }
    public static func secretBlock(_ env: String, _ name: String) -> BlockID { "secret:\(env):\(name)" }
    public static func configBlock(_ env: String) -> BlockID { "config:\(env)" }
    public static func canaryBlock(_ w: PromotionWire) -> BlockID { "canary:\(w.from)>\(w.to)" }
    public static func freightBlock(_ env: String) -> BlockID { "freight:\(env)" }
    public static func promoteWire(_ w: PromotionWire) -> WireID { "promote:\(w.from)>\(w.to)" }
    public static func rollbackWire(_ env: String) -> WireID { "rollback:\(env)" }
    public static let packageBlock: BlockID = "package"
    public static let pinnedLane: FrameID = "lane:pinned"

    /// The environment and secret a secret block is.
    public static func secret(of block: BlockID) -> (env: String, name: String)? {
        guard block.hasPrefix("secret:") else { return nil }
        let rest = block.dropFirst(7)
        guard let c = rest.firstIndex(of: ":") else { return nil }
        return (String(rest[..<c]), String(rest[rest.index(after: c)...]))
    }

    /// The wire a promote or canary id names.
    public func wire(named id: String) -> PromotionWire? {
        let key = id.replacingOccurrences(of: "promote:", with: "").replacingOccurrences(of: "canary:", with: "").replacingOccurrences(of: "into:", with: "")
        return wires.first { $0.id == key }
    }

    /// The package's pinned parts in a lane on the left (a secret never goes there, C14); then one zone per environment,
    /// left to right, holding the environment, its secret blocks, its config and the previous-freight block its
    /// rollback wire returns to; promotion wires with their chips (through a canary block when there is one).
    public func graph(packageVersion: String? = nil) -> Graph {
        var blocks: [Block] = [], wires: [GraphWire] = [], frames: [GraphFrame] = []
        blocks.append(Block(id: Self.packageBlock, kind: .data, typeRef: TypeRef(.data, "package", outputs: ["package"], outputDecls: ["package": PortDecl(.any)]),
                            label: "package \(packageVersion ?? "")".trimmingCharacters(in: .whitespaces), sub: "pinned parts · never a secret (C14)"))
        frames.append(GraphFrame(id: Self.pinnedLane, kind: .lane, members: [Self.packageBlock], properties: ["title": "PACKAGE · PINNED PARTS", "short": "PACKAGE"]))
        for e in ordered {
            let cur = current(e.id)
            var members = [Self.envBlock(e.id)]
            let runs = e.kind == "local" ? "rehearses the design" : cur.map { "runs \($0.version)\($0.how == "canary" ? " (canary)" : "")" } ?? "runs nothing yet"
            blocks.append(Block(id: Self.envBlock(e.id), kind: .finish,
                                typeRef: TypeRef(.finish, e.id, inputs: ["in"], outputs: ["out"], inputDecls: ["in": PortDecl(.any)], outputDecls: ["out": PortDecl(.any)]),
                                label: e.name, sub: runs))
            for s in e.secrets {
                let id = Self.secretBlock(e.id, s.name)
                blocks.append(Block(id: id, kind: .write, typeRef: nil, label: s.name, sub: "secret · \(Self.store(s.ref))", properties: ["secret": true]))
                members.append(id)
            }
            if !e.config.isEmpty {
                let line = e.config.prefix(2).map { "\($0.0) \($0.1.string ?? $0.1.text)" }.joined(separator: " · ")
                blocks.append(Block(id: Self.configBlock(e.id), kind: .code, typeRef: nil, label: "config", sub: line + (e.config.count > 2 ? " · +\(e.config.count - 2)" : "")))
                members.append(Self.configBlock(e.id))
            }
            if e.rollback == EnvironmentsModel.previousFreight {
                blocks.append(Block(id: Self.freightBlock(e.id), kind: .data, typeRef: TypeRef(.data, "freight", inputs: ["back"], inputDecls: ["back": PortDecl(.any)]),
                                    label: "previous freight", sub: previousFreight(e.id).map { "back to \($0)" } ?? "none yet"))
                members.append(Self.freightBlock(e.id))
            }
            var title = "\(e.kind == "local" ? "LOCAL" : e.name.uppercased()) · ZONE"
            if let r = e.rollback { title += r == EnvironmentsModel.previousFreight ? " · ROLLS BACK TO PREVIOUS FREIGHT" : " · ROLLS BACK TO \(r.uppercased())" }
            // LAB-2788: the short title the canvas uses when the zone is narrow on screen (fit zoom); the rollback wire's chip
            // still says where it goes.
            let short = "\(e.kind == "local" ? "LOCAL" : e.name.uppercased())" + (e.rollback != nil ? " · ROLLS BACK" : "")
            frames.append(GraphFrame(id: Self.zoneFrame(e.id), kind: .zone, members: members, properties: ["title": .string(title), "short": .string(short)]))
        }
        if let local = environments.first(where: { $0.kind == "local" }) {
            wires.append(GraphWire(id: "package>local", from: PortRef(Self.packageBlock, "package"), to: PortRef(Self.envBlock(local.id), "in"),
                                   properties: ["chip": "rehearse"]))
        }
        for w in self.wires {
            let into = Self.envBlock(w.to)
            if let c = w.canary {
                let cb = Self.canaryBlock(w)
                blocks.append(Block(id: cb, kind: .gate, typeRef: TypeRef(.gate, "canary", inputs: ["in"], outputs: ["pass"], inputDecls: ["in": PortDecl(.any)]),
                                    label: "canary \(C13NestedBudgetsFit.fmt(c.percent))%", sub: "errors ≤ \(C13NestedBudgetsFit.fmt(c.errorMax * 100))% · then 100%"))
                wires.append(GraphWire(id: Self.promoteWire(w), from: PortRef(Self.envBlock(w.from), "out"), to: PortRef(cb, "in"), properties: ["chip": .string(w.chips)]))
                wires.append(GraphWire(id: "into:\(w.id)", from: PortRef(cb, "pass"), to: PortRef(into, "in"), properties: ["chip": .string("≤ \(C13NestedBudgetsFit.fmt(c.errorMax * 100))% errors")]))
            } else {
                wires.append(GraphWire(id: Self.promoteWire(w), from: PortRef(Self.envBlock(w.from), "out"), to: PortRef(into, "in"), properties: ["chip": .string(w.chips)]))
            }
        }
        for e in environments {
            guard let r = e.rollback else { continue }
            let target = r == EnvironmentsModel.previousFreight ? Self.freightBlock(e.id) : Self.envBlock(r)
            guard blocks.contains(where: { $0.id == target }) else { continue }
            let port = r == EnvironmentsModel.previousFreight ? "back" : "in"
            wires.append(GraphWire(id: Self.rollbackWire(e.id), from: PortRef(Self.envBlock(e.id), "out"), to: PortRef(target, port), isSendBack: true,
                                   properties: ["chip": .string(r == EnvironmentsModel.previousFreight ? "rollback · previous freight" : "rollback · \(environment(r)?.name ?? r)"),
                                                "rollback": true]))
        }
        return Graph(blocks: blocks, wires: wires, frames: frames, settings: ["path": .string(projectName)])
    }

    /// Where a reference keeps the value ("Keychain", "cluster secret", "vault").
    public static func store(_ ref: String) -> String {
        let l = ref.lowercased()
        if l.hasPrefix("keychain:") { return "Keychain" }
        if l.hasPrefix("cluster-secret:") { return "cluster secret" }
        if l.hasPrefix("vault:") { return "vault" }
        return "by reference"
    }

    /// The pinned lane on the left; each zone a column (environment on top, then secrets, config, previous freight);
    /// canaries between the zones they join.
    public func layout() -> GraphLayout {
        var pos: [BlockID: GraphPoint] = [Self.packageBlock: GraphPoint(x: 0, y: 0)]
        let cols = ordered
        for (i, e) in cols.enumerated() {
            let x = 340 + Double(i) * 560
            pos[Self.envBlock(e.id)] = GraphPoint(x: x, y: 0)
            var y = 110.0
            for s in e.secrets { pos[Self.secretBlock(e.id, s.name)] = GraphPoint(x: x, y: y); y += 80 }
            if !e.config.isEmpty { pos[Self.configBlock(e.id)] = GraphPoint(x: x, y: y); y += 80 }
            if e.rollback == EnvironmentsModel.previousFreight { pos[Self.freightBlock(e.id)] = GraphPoint(x: x, y: y + 20) }
        }
        let col = Dictionary(uniqueKeysWithValues: cols.enumerated().map { ($1.id, $0) })
        for w in wires where w.canary != nil {
            let a = col[w.from] ?? 0, b = col[w.to] ?? a + 1
            pos[Self.canaryBlock(w)] = GraphPoint(x: 340 + (Double(a + b) / 2) * 560, y: -150)
        }
        return GraphLayout(positions: pos)
    }
}

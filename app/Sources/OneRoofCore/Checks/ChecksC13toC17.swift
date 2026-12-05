import Foundation

// LAB-2641 · V2 F2 · Canvas checks C13–C17 (build plan F2 item 22; gap analysis § 3 rows 1, 6, 10, 13, 18). Where the
// data a check reads does not exist yet in a project (environments for C15, training zones for C17), it reads the
// minimal model in `CheckContextModels.swift` and finds nothing when the file is absent.

/// C13 · Nested budgets fit: a group's budget fits inside the recipe's, and the recipe's inside the customer's.
public struct C13NestedBudgetsFit: CanvasCheck {
    public let id = "C13"
    public let title = "Nested budgets fit"
    public init() {}
    /// The axes a budget limits, each with the key the file writes.
    static let axes = ["minutes", "dollars", "per_case_usd", "rounds", "parallel", "max_parallel"]

    public func run(_ g: Graph, _ ctx: CheckContext) -> [CanvasProblem] {
        let framed = g.frames.filter { $0.budget != nil }
        var out: [CanvasProblem] = []
        for child in framed {
            // The tightest frame that holds the child: the recipe's budget, or a larger group.
            let parents = framed.filter { p in p.id != child.id && Set(child.members).isSubset(of: p.members) && p.members.count >= child.members.count
                && !(p.members.count == child.members.count && child.id == "budget") }
            for parent in parents {
                for axis in Self.axes {
                    guard let c = child.budget?.values[axis]?.double, let p = parent.budget?.values[axis]?.double, c > p else { continue }
                    let cid = child.id
                    out.append(CanvasProblem(check: id, at: [.frame(child.id), .frame(parent.id)],
                                       message: "\(Self.name(child)) allows \(Self.fmt(c)) \(axis) but sits inside \(Self.name(parent)), which allows \(Self.fmt(p))",
                                       fixes: [Fix(id: "C13.clamp.\(child.id).\(axis)", title: "Clamp it to \(Self.fmt(p)) \(axis)", safe: true, action: .graph { g in
                                           if let i = g.frames.firstIndex(where: { $0.id == cid }) { g.frames[i].budget?.values[axis] = .number(p) }
                                       })], key: "frame:\(child.id)<\(parent.id).\(axis)"))
                }
            }
        }
        // The recipe's budget against the customer's: a case can spend no more than the customer allows a case, and no
        // more than a day.
        if let b = g.frame("budget")?.budget, let caps = ctx.controls?.value("budgets") {
            let pairs: [(String, String, String)] = [("per_case_usd", "per_case_usd", "a case"), ("dollars", "daily_usd", "a day"),
                                                     ("per_case_usd", "daily_usd", "a day")]
            for (axis, cap, what) in pairs {
                guard let v = b.values[axis]?.double, let c = caps[cap]?.double, v > c else { continue }
                out.append(CanvasProblem(check: id, at: [.frame("budget"), .file(ControlsModel.defaultsFile, key: "budgets.\(cap)")],
                                   message: "the recipe's budget allows \(Self.fmt(v)) \(axis); the customer allows \(Self.fmt(c)) for \(what)",
                                   fixes: [Fix(id: "C13.clamp.budget.\(axis).\(cap)", title: "Clamp it to \(Self.fmt(c))", safe: true, action: .graph { g in
                                       if let i = g.frames.firstIndex(where: { $0.id == "budget" }) { g.frames[i].budget?.values[axis] = .number(c) }
                                   })], key: "budget.\(axis)>\(cap)"))
            }
        }
        return out
    }

    static func name(_ f: GraphFrame) -> String { f.id == "budget" ? "the recipe's budget" : "frame \(f.id.replacingOccurrences(of: "group:", with: ""))" }
    static func fmt(_ d: Double) -> String { d == d.rounded() ? String(Int(d)) : String(d) }
}

/// C14 · Secrets never in pinned parts: no key or token value in a recipe, and none (not even a reference) in the
/// package's pinned parts; secrets sit in an environment, by reference.
public struct C14SecretsNeverInPinnedParts: CanvasCheck {
    public let id = "C14"
    public let title = "Secrets never in pinned parts"
    public init() {}

    static func secrets(in v: JSONValue, at path: String) -> [String] {
        switch v {
        case .string(let s):
            let r = NSRange(s.startIndex..., in: s)
            return PackageChecks.secretPattern.firstMatch(in: s, range: r) == nil ? [] : [path]
        case .array(let a): return a.enumerated().flatMap { secrets(in: $1, at: "\(path)[\($0)]") }
        case .object(let o): return o.keys.sorted().flatMap { secrets(in: o[$0]!, at: path.isEmpty ? $0 : "\(path).\($0)") }
        default: return []
        }
    }

    /// A secret *reference* (`keychain:…`, `cluster-secret:…`, `{"secret": …}`): fine in an environment, never pinned.
    static func references(in v: JSONValue, at path: String) -> [String] {
        switch v {
        case .string(let s):
            let l = s.lowercased()
            return ["keychain:", "cluster-secret:", "secret:", "vault:"].contains(where: l.hasPrefix) ? [path] : []
        case .array(let a): return a.enumerated().flatMap { references(in: $1, at: "\(path)[\($0)]") }
        case .object(let o):
            if o["secret"] != nil || o["secret_ref"] != nil { return [path] }
            return o.keys.sorted().flatMap { references(in: o[$0]!, at: path.isEmpty ? $0 : "\(path).\($0)") }
        default: return []
        }
    }

    public func run(_ g: Graph, _ ctx: CheckContext) -> [CanvasProblem] {
        var out: [CanvasProblem] = []
        let advice = [Fix(id: "C14.move", title: "Move it to a secret block in an environment (stored by reference)", safe: false, action: .advice)]
        for b in g.blocks + g.ghosts {
            for p in Self.secrets(in: .object(b.properties), at: "") {
                out.append(CanvasProblem(check: id, at: [.block(b.id)], message: "\(b.label) holds a key or token value (\(p)); a pinned part never carries a secret", fixes: advice, key: "block:\(b.id).\(p)"))
            }
        }
        for r in g.roles {
            for p in Self.secrets(in: .object(r.properties), at: "") {
                let blocks = g.blocks.filter { $0.typeRef?.part == .role && $0.typeRef?.name == r.id }.map { GraphRef.block($0.id) }
                out.append(CanvasProblem(check: id, at: blocks, message: "role \(r.id) holds a key or token value (\(p))", fixes: advice, key: "role:\(r.id).\(p)"))
            }
        }
        for p in Self.secrets(in: .object(g.settings), at: "") {
            out.append(CanvasProblem(check: id, at: [], message: "the recipe holds a key or token value (\(p))", fixes: advice, key: "settings.\(p)"))
        }
        return out
    }

    /// The package's pinned parts: its images, `pinned` parts and `config`; `env` lists names only and is fine.
    public func runProject(_ ctx: CheckContext) -> [CanvasProblem] {
        var out: [CanvasProblem] = []
        let file = "package/manifest.yaml"
        if let m = ctx.package {
            for key in ["images", "pinned", "config"] {
                guard let v = m[key] else { continue }
                for p in Self.secrets(in: v, at: key) {
                    out.append(CanvasProblem(check: id, at: [.file(file, key: p)], message: "a key or token value sits in the package's pinned parts (\(p))",
                                       fixes: [Fix(id: "C14.env.\(p)", title: "Name it in env and keep the value in an environment's secret block", safe: false, action: .advice)]))
                }
                for p in Self.references(in: v, at: key) {
                    out.append(CanvasProblem(check: id, at: [.file(file, key: p)], message: "a secret is referenced from a pinned part (\(p)); secrets belong to an environment",
                                       fixes: [Fix(id: "C14.move.\(p)", title: "Move the reference to an environment", safe: false, action: .advice)]))
                }
            }
        }
        for e in ctx.environments?.environments ?? [] {
            guard let c = e.config else { continue }
            for p in Self.secrets(in: c, at: "config") {
                out.append(CanvasProblem(check: id, at: [.file(EnvironmentsModel.file, key: "environments[id=\(e.id)].\(p)")],
                                   message: "environment \(e.id) holds a key or token value in its config (\(p)); store it by reference",
                                   fixes: [Fix(id: "C14.ref.\(e.id).\(p)", title: "Replace it with a Keychain or cluster-secret reference", safe: false, action: .advice)]))
            }
        }
        return out
    }
}

/// C15 · A rollback path always exists: every environment a package is promoted into can go back.
public struct C15ARollbackPathAlwaysExists: CanvasCheck {
    public let id = "C15"
    public let title = "A rollback path always exists"
    public init() {}
    public func runProject(_ ctx: CheckContext) -> [CanvasProblem] {
        guard let envs = ctx.environments?.environments else { return [] }
        let ids = Set(envs.map(\.id))
        let promoted = Set(envs.flatMap(\.promotesTo))
        var out: [CanvasProblem] = []
        for e in envs {
            for t in e.promotesTo where !ids.contains(t) {
                out.append(CanvasProblem(check: id, at: [.file(EnvironmentsModel.file, key: "environments[id=\(e.id)].promotes_to")],
                                   message: "\(e.id) promotes to \(t), which is not an environment", key: "\(e.id)>\(t)"))
            }
            guard promoted.contains(e.id) else { continue }
            let fix = Fix(id: "C15.rollback.\(e.id)", title: "Roll \(e.id) back to the previous freight", safe: true,
                          action: .file(FileEdit(file: EnvironmentsModel.file, path: ["environments", "[id=\(e.id)]", "rollback"], value: .string(EnvironmentsModel.previousFreight))))
            let at: [GraphRef] = [.file(EnvironmentsModel.file, key: "environments[id=\(e.id)].rollback")]
            guard let r = e.rollback, !r.isEmpty else {
                out.append(CanvasProblem(check: id, at: at, message: "\(e.id) is promoted into but has no rollback path", fixes: [fix])); continue
            }
            if r != EnvironmentsModel.previousFreight && !ids.contains(r) {
                out.append(CanvasProblem(check: id, at: at, message: "\(e.id) rolls back to \(r), which is not an environment or the previous freight", fixes: [fix]))
            } else if r == e.id {
                out.append(CanvasProblem(check: id, at: at, message: "\(e.id) rolls back to itself", fixes: [fix]))
            }
        }
        return out
    }
}

/// C16 · Customer floors only tighten: the customer's controls may only be stricter than the defaults, and no role
/// card may approve more than the customer allows.
public struct C16CustomerFloorsOnlyTighten: CanvasCheck {
    public let id = "C16"
    public let title = "Customer floors only tighten"
    public init() {}

    public func runProject(_ ctx: CheckContext) -> [CanvasProblem] {
        var out: [CanvasProblem] = []
        guard let c = ctx.controls else { return out }
        let d = c.defaults
        // The defaults themselves: restricted intents count from a lower score than the others.
        if let t = d["intent_threshold"]?.double, let r = d["restricted_threshold"]?.double, r > t {
            out.append(CanvasProblem(check: id, at: [.file(ControlsModel.defaultsFile, key: "restricted_threshold")],
                               message: "restricted intents must count from a lower score (\(r)) than the others (\(t))",
                               fixes: [fileFix(ControlsModel.defaultsFile, ["restricted_threshold"], .number(t), "Lower it to \(t)")]))
        }
        if let cust = c.customer { out += customer(cust, d) }
        // V2 F5 (LAB-2618): an intent's own confidence dial (`intents.json` `threshold`) stops at the floor: a routable
        // intent never routes below the applied intent threshold; a lock never counts from above the restricted one.
        if let intake = ctx.intake, let floor = c.value("intent_threshold")?.double {
            let ceiling = min(floor, c.value("restricted_threshold")?.double ?? floor)
            let locked = Set(intake.restrictions.flatMap(\.intents))
            let restrictedUC = Set(intake.useCases.filter(\.restricted).map(\.id))
            for i in intake.runtimeIntents {
                guard let t = i.threshold else { continue }
                let lock = i.decision != "route" || locked.contains(i.id) || (i.useCase.map(restrictedUC.contains) ?? false)
                let file = "intake/intents.json", path = ["intents", "[id=\(i.id)]", "threshold"]
                if lock && t > ceiling + 1e-9 {
                    out.append(CanvasProblem(check: id, at: [.file(file, key: "intents[id=\(i.id)].threshold")],
                                       message: "lock \(i.id) counts from \(C13NestedBudgetsFit.fmt(t)), above the restricted threshold \(C13NestedBudgetsFit.fmt(ceiling)); controls only tighten",
                                       fixes: [fileFix(file, path, .number(ceiling), "Lower it to \(C13NestedBudgetsFit.fmt(ceiling))")]))
                } else if !lock && t < floor - 1e-9 {
                    out.append(CanvasProblem(check: id, at: [.file(file, key: "intents[id=\(i.id)].threshold")],
                                       message: "\(i.id) routes from \(C13NestedBudgetsFit.fmt(t)), below the floor \(C13NestedBudgetsFit.fmt(floor)); controls only tighten",
                                       fixes: [fileFix(file, path, .number(floor), "Raise it to \(C13NestedBudgetsFit.fmt(floor))")]))
                }
            }
        }
        // Role cards approve no more than the customer allows.
        if let team = ctx.team, let limits = c.value("approval_limits") {
            for r in team.roles {
                for (k, v) in r.approvalLimits.sorted(by: { $0.key < $1.key }) {
                    guard let cap = limits[k]?.double, v > cap else { continue }
                    out.append(CanvasProblem(check: id, at: [.file(TeamRegistry.file, key: "roles[id=\(r.id)].approval_limits.\(k)")],
                                       message: "role card \(r.id) may approve \(C13NestedBudgetsFit.fmt(v)) \(k); the customer allows \(C13NestedBudgetsFit.fmt(cap))",
                                       fixes: [fileFix(TeamRegistry.file, ["roles", "[id=\(r.id)]", "approval_limits", k], .number(cap), "Lower it to \(C13NestedBudgetsFit.fmt(cap))")]))
                }
            }
        }
        return out
    }

    func fileFix(_ file: String, _ path: [String], _ v: JSONValue, _ title: String) -> Fix {
        Fix(id: "C16.\(file).\(path.joined(separator: "."))", title: title, safe: true, action: .file(FileEdit(file: file, path: path, value: v)))
    }

    func customer(_ cust: JSONValue, _ d: JSONValue) -> [CanvasProblem] {
        let file = ControlsModel.customerFile
        var out: [CanvasProblem] = []
        func bad(_ key: String, _ path: [String], _ msg: String, _ back: JSONValue) {
            out.append(CanvasProblem(check: id, at: [.file(file, key: key)], message: msg, fixes: [fileFix(file, path, back, "Put it back to the default")]))
        }
        // Higher is stricter.
        if let v = cust["intent_threshold"]?.double, let def = d["intent_threshold"]?.double, v < def {
            bad("intent_threshold", ["intent_threshold"], "the customer lowered intent_threshold to \(v) (default \(def)); controls only tighten", .number(def))
        }
        // Lower is stricter.
        if let v = cust["restricted_threshold"]?.double, let def = d["restricted_threshold"]?.double, v > def {
            bad("restricted_threshold", ["restricted_threshold"], "the customer raised restricted_threshold to \(v) (default \(def)); controls only tighten", .number(def))
        }
        if d["kill_switch"]?.bool == true, cust["kill_switch"]?.bool == false {
            bad("kill_switch", ["kill_switch"], "the customer turned the kill switch off; only the default's owner may", .bool(true))
        }
        if d["llm_refinement"]?.bool == false, cust["llm_refinement"]?.bool == true {
            bad("llm_refinement", ["llm_refinement"], "the customer turned on LLM refinement, which the defaults keep off", .bool(false))
        }
        for (uc, v) in (cust["use_cases"]?.object ?? [:]).sorted(by: { $0.key < $1.key }) where v.bool == true && d["use_cases"]?[uc]?.bool != true {
            bad("use_cases.\(uc)", ["use_cases", uc], "the customer turned on \(uc), which the defaults keep off", .bool(false))
        }
        for (k, v) in (cust["approval_limits"]?.object ?? [:]).sorted(by: { $0.key < $1.key }) {
            let def = d["approval_limits"]?[k]
            if v.bool == true, def?.bool == false {
                bad("approval_limits.\(k)", ["approval_limits", k], "the customer turned on \(k), which the defaults keep off", .bool(false))
            } else if let x = v.double, case .number = v, let y = def?.double, x > y {
                bad("approval_limits.\(k)", ["approval_limits", k], "the customer raised \(k) to \(C13NestedBudgetsFit.fmt(x)) (default \(C13NestedBudgetsFit.fmt(y))); limits only tighten", .number(y))
            }
        }
        for (k, v) in (cust["budgets"]?.object ?? [:]).sorted(by: { $0.key < $1.key }) {
            if let x = v.double, let y = d["budgets"]?[k]?.double, x > y {
                bad("budgets.\(k)", ["budgets", k], "the customer raised budget \(k) to \(C13NestedBudgetsFit.fmt(x)) (default \(C13NestedBudgetsFit.fmt(y)))", .number(y))
            }
        }
        for (cls, v) in (cust["allowed_models"]?.object ?? [:]).sorted(by: { $0.key < $1.key }) {
            let def = Set(d["allowed_models"]?[cls]?.array.compactMap(\.string) ?? [])
            let added = v.array.compactMap(\.string).filter { !def.contains($0) }
            if !added.isEmpty {
                bad("allowed_models.\(cls)", ["allowed_models", cls], "the customer allowed \(added.joined(separator: ", ")) for \(cls) data, beyond the defaults",
                    .array(v.array.filter { !added.contains($0.string ?? "") }))
            }
        }
        for (uc, v) in (cust["data_classes"]?.object ?? [:]).sorted(by: { $0.key < $1.key }) {
            guard let x = v.string, let y = d["data_classes"]?[uc]?.string, ControlsModel.rank(x) < ControlsModel.rank(y) else { continue }
            bad("data_classes.\(uc)", ["data_classes", uc], "the customer lowered \(uc)'s data class to \(x) (default \(y)); a class only goes up", .string(y))
        }
        return out
    }
}

/// C17 · Training compute stays inside the data boundary: a job runs only in a zone that may hold its data's class.
public struct C17TrainingComputeInsideTheDataBoundary: CanvasCheck {
    public let id = "C17"
    public let title = "Training compute inside the data boundary"
    public init() {}
    public func runProject(_ ctx: CheckContext) -> [CanvasProblem] {
        guard let t = ctx.training, let zones = t.zones else { return [] }
        var out: [CanvasProblem] = []
        for j in t.jobs {
            let at: [GraphRef] = [.file(j.file, key: "target")]
            let cls = t.dataClass(of: j)
            func allows(_ z: TrainingModel.Zone) -> Bool {
                guard let cls else { return true }
                return z.allows.contains(cls) || (cls == "synthetic" && z.allows.contains("public")) || (cls == "public" && z.allows.contains("synthetic"))
            }
            let moves = zones.filter(allows).prefix(2).map { z in
                Fix(id: "C17.zone.\(j.id).\(z.id)", title: "Run it in \(z.id) (\(z.location))", safe: false,
                    action: .file(FileEdit(file: j.file, path: ["target"], value: .string(z.id))))
            }
            guard let target = j.target, !target.isEmpty else {
                out.append(CanvasProblem(check: id, at: at, message: "training job \(j.id) names no compute zone", fixes: Array(moves))); continue
            }
            guard let z = zones.first(where: { $0.id == target }) else {
                out.append(CanvasProblem(check: id, at: at, message: "training job \(j.id) runs in \(target), which is not a compute zone", fixes: Array(moves))); continue
            }
            if !allows(z) {
                out.append(CanvasProblem(check: id, at: at, message: "training job \(j.id) takes \(cls ?? "?") data into \(z.id) (\(z.location)), which may hold \(z.allows.joined(separator: ", ")) only",
                                   fixes: Array(moves)))
            }
        }
        return out
    }
}

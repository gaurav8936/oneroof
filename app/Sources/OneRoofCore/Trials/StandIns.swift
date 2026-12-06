import Foundation

// LAB-2698 · Trials T0i · Stand-ins record writes (design 08_trials § 3, § 6 "fresh stand-ins", § 9.1 I4, § 9.2 X12;
// D84 "Trials never writes to a real system; every write has a stand-in"; the F3+ write block file form, LAB-2683).
//
// A write block (`writes: [{id, system, fields, key, after}]` in a recipe) is not a part that runs: the emulator's walk
// hands it to the outbox, and the outbox delivers it to the run's stand-in for that system. A stand-in is an in-memory
// copy of an outside system that only records: system, fields, idempotency key and the event the write came after.
// Each emulator engine has its own (a Trials run gives every scenario a fresh engine, so fresh stand-ins, D51).
//
// Which systems have a stand-in: the rig's `stand_ins:` (`trials/rig.yaml`, Trials T2a: `[{system, records: writes}]`)
// when the project has a rig that lists them; otherwise one per system the project's write blocks name (the emulator
// never holds a real connector, so a write there is a stand-in write by construction). A write to a system with no
// stand-in is never delivered: it is recorded as `blocked`, the case goes to a person, and invariant I4 fails.
//
// Field and key grammar (`from` in `fields`, `{…}` in `key`), resolved in this order:
//   case.id                         the case's id; `case.<path>` any path into the case
//   <stage>.<output>[.<path>]       a block's output as it produced it (carried on the case under `outputs`, so a
//                                   stage or write after a gate still sees it)
//   <path>                          a path into the case (`warrant.what_changed`, `review.reviewer_id`, `record.fields`)
//   <stage>.<output>                the run state's text value (what transitions read)
// A path step is a key or a list index (`attachments.0.ref`); `[]` maps over a list (`mapper.affected[].owner.id`), and
// the mapped values are kept once each, in order. A field that resolves to nothing is listed in the write's `missing`.

/// The run's stand-in systems, and where the list came from.
public struct StandInSystems: Equatable, Sendable {
    public enum Source: String, Sendable { case rig, implied }
    /// System ids, sorted.
    public var systems: [String]
    public var source: Source
    public func has(_ system: String) -> Bool { systems.contains(system) }
}

public enum StandIns {
    public static let rigFile = "trials/rig.yaml"

    /// LAB-2793 (D91): the case carries a flagged template warrant: the warrant writer was called and failed, so a code
    /// template stood in and the case went to a person (LAB-2760, `warrant.flagged`). A recording gap (the emulator's,
    /// declared under I5) is marked `template` but not flagged, and is not stamped.
    public static func flaggedTemplateWarrant(_ c: JSONValue) -> Bool {
        c["warrant"]?["template"]?.bool == true && c["warrant"]?["flagged"]?.bool == true
    }

    /// The stand-ins a rig declares (`stand_ins: [{system, …}]` or `[system, …]`); nil when the rig has no such list.
    public static func declared(inRig rig: JSONValue?) -> [String]? {
        guard let list = rig?["stand_ins"], list != .null else { return nil }
        let ids = list.array.compactMap { $0["system"]?.string ?? $0.string }.filter { !$0.isEmpty }
        return Array(Set(ids)).sorted()
    }

    /// Every system the project's recipes write to (their write blocks, each routed system too, and committer parts),
    /// sorted.
    public static func written(_ recipes: [JSONValue]) -> [String] {
        Array(Set(recipes.flatMap { r in (r["writes"]?.array ?? []).flatMap(systems(ofWrite:)) + committerSystems(r) })).sorted()
    }

    /// LAB-2754 · The systems one write block can write to: its `system` and every system its `route` names.
    public static func systems(ofWrite w: JSONValue) -> [String] {
        var out: [String] = []
        if let s = w["system"]?.string, !s.isEmpty { out.append(s) }
        let m = w["route"]?["systems"]?.object ?? [:]
        for k in m.keys.sorted() { if let s = m[k]?.string, !s.isEmpty, !out.contains(s) { out.append(s) } }
        return out
    }

    /// LAB-2754 · The older committer part writes through the outbox: it is a write block too. Its system is the role's
    /// `system`, else `outbox` (the emulated system of record), so X12 and the stand-ins see it.
    public static let committerDefault = "outbox"
    public static func committerSystems(_ recipe: JSONValue) -> [String] {
        SystemProject.orderedRoles(recipe).compactMap { r in
            (r.def["kind"]?.string ?? r.name) == "committer" ? (r.def["system"]?.string ?? committerDefault) : nil
        }
    }

    /// The stand-ins a run on this project has.
    public static func systems(_ project: SystemProject) -> StandInSystems {
        if let d = declared(inRig: project.files[rigFile]) { return StandInSystems(systems: d, source: .rig) }
        return StandInSystems(systems: written(project.recipes), source: .implied)
    }

    /// `review.on_approve` and `review.approve` name the same event (a wire id and the write block's `after`).
    public static func event(_ s: String?) -> String? {
        guard let s, let dot = s.firstIndex(of: ".") else { return s }
        let tail = s[s.index(after: dot)...]
        return tail.hasPrefix("on_") ? String(s[..<dot]) + "." + tail.dropFirst(3) : s
    }

    // MARK: Resolving fields and keys

    /// One `from` path (see the top of this file); nil when nothing is there.
    public static func resolve(_ from: String, case c: JSONValue, outputs: [String: JSONValue], state: [String: String]) -> JSONValue? {
        let path = from.trimmingCharacters(in: .whitespaces)
        guard !path.isEmpty else { return nil }
        if path == "case.id" { return c["id"] }
        if path.hasPrefix("case.") { return walk(c, Array(path.dropFirst(5).split(separator: ".").map(String.init))) }
        let parts = path.split(separator: ".").map(String.init)
        if parts.count >= 2 {
            let head = parts[0] + "." + parts[1].replacingOccurrences(of: "[]", with: "")
            if let v = outputs[head] {
                var rest = Array(parts.dropFirst(2))
                if parts[1].hasSuffix("[]") { rest.insert("[]", at: 0) }
                return walk(v, rest)
            }
        }
        if let v = walk(c, parts), v != .null { return v }
        if let s = state[path], !s.isEmpty { return .string(s) }
        return nil
    }

    static func walk(_ v: JSONValue, _ parts: [String]) -> JSONValue? {
        var steps: [String] = []
        for p in parts {
            if p.hasSuffix("[]") && p != "[]" { steps.append(String(p.dropLast(2))); steps.append("[]") } else { steps.append(p) }
        }
        return walk(v, steps[...])
    }

    static func walk(_ v: JSONValue, _ parts: ArraySlice<String>) -> JSONValue? {
        guard let p = parts.first else { return v == .null ? nil : v }
        let rest = parts.dropFirst()
        if p == "[]" {
            guard case .array(let a) = v else { return nil }
            var out: [JSONValue] = []
            for x in a {
                guard let y = walk(x, rest) else { continue }
                let items: [JSONValue] = rest.contains("[]") ? (y.arrayValue ?? [y]) : [y]
                for i in items where !out.contains(i) { out.append(i) }
            }
            return .array(out)
        }
        if case .array = v, let i = Int(p) { return v[i].flatMap { walk($0, rest) } }
        return v[p].flatMap { walk($0, rest) }
    }

    /// A value as key text: text as is, numbers and booleans plainly, a list joined with commas, else compact JSON.
    public static func keyText(_ v: JSONValue) -> String {
        switch v {
        case .string(let s): return s
        case .array(let a): return a.map(keyText).joined(separator: ",")
        case .object: return v.text
        default: return v.string ?? ""
        }
    }

    /// The idempotency key: each `{path}` replaced by its value. Paths that resolve to nothing stay as written and are
    /// listed (such a key cannot keep a write to once: I4 says so).
    public static func key(_ template: String, case c: JSONValue, outputs: [String: JSONValue], state: [String: String]) -> (key: String, unresolved: [String]) {
        var out = "", unresolved: [String] = []
        var rest = Substring(template)
        while let open = rest.firstIndex(of: "{"), let close = rest[open...].firstIndex(of: "}") {
            out += rest[..<open]
            let path = String(rest[rest.index(after: open)..<close])
            if let v = resolve(path, case: c, outputs: outputs, state: state), !keyText(v).isEmpty { out += keyText(v) }
            else { out += "{\(path)}"; unresolved.append(path) }
            rest = rest[rest.index(after: close)...]
        }
        return (out + rest, unresolved)
    }

    // MARK: The normalised outcome

    /// One write as a line of the normalised outcome, with the case id taken out (it differs between identical runs)
    /// and long values shown by hash: `compliance-tracker · tracker_task · after review.approve · key {case.id}:… ·
    /// written · fields: obligations=["…"], reviewer=rev-acme-gc-reg`.
    public static func line(_ w: StandInWrite) -> String {
        let cid = w.caseId ?? ""
        func scrub(_ s: String) -> String { cid.isEmpty ? s : s.replacingOccurrences(of: cid, with: "{case.id}") }
        func show(_ v: JSONValue) -> String {
            let t = scrub(v.string ?? v.text)
            return t.count > 80 ? "sha256:" + String(sha256Hex(Data(t.utf8)).prefix(16)) : t
        }
        var s = "\(w.system) · \(w.block.isEmpty ? "write" : w.block) · after \(w.after ?? "?") · key \(scrub(w.key)) · \(w.status.rawValue)"
        if w.attempts > 1 { s += " after \(w.attempts) attempts" }
        if !w.fields.isEmpty { s += " · fields: " + w.fields.keys.sorted().map { "\($0)=\(show(w.fields[$0]!))" }.joined(separator: ", ") }
        if !w.missing.isEmpty { s += " · missing: " + w.missing.joined(separator: ", ") }
        if w.templateWarrant { s += " · " + StandInWrite.templateWarrantLabel }
        return s
    }
}

// MARK: - The engine: write blocks delivered to stand-ins through the outbox

extension EmulatorEngine {
    /// Deliver one write block's record (the engine's lock is held: the walk runs inside a case call). The outbox
    /// keeps it to once per system and key (a key already written is recorded as `duplicate`, never delivered again)
    /// and retries a failed attempt once with the same key (a `write_fails` fault at the write block, or at `outbox`).
    func standInWrite(_ w: RecipeWriteV2, caseValue c: JSONValue, outputs: [String: JSONValue], state: [String: String], after: String?) -> StandInWrite {
        var fields: [String: JSONValue] = [:], missing: [String] = []
        for f in w.fields {
            if let v = StandIns.resolve(f.from, case: c, outputs: outputs, state: state) { fields[f.name] = v } else { missing.append(f.name) }
        }
        // LAB-2754: a routed write picks its system by a value on the case (unlisted → `system`, else no system).
        var system = w.system
        if let r = w.route {
            let v = StandIns.resolve(r.by, case: c, outputs: outputs, state: state).map(StandIns.keyText)
            system = r.system(for: v) ?? w.system
            if system.isEmpty { system = "(no system for \(r.by) = \(v ?? "nothing"))" }
        }
        let k = StandIns.key(w.key, case: c, outputs: outputs, state: state)
        var rec = StandInWrite(system: system, key: k.key, fields: fields, after: after, block: w.id, caseId: c["id"]?.string,
                               status: .written, attempts: 0, missing: missing, unresolvedKey: k.unresolved,
                               templateWarrant: StandIns.flaggedTemplateWarrant(c))
        if !standInSystems.has(system) {
            rec.status = .blocked
        } else {
            let okey = "stand-in:\(system):\(k.key)"
            let had = outbox[okey] != nil
            let r = outboxWrite(key: okey, at: w.id, record: .object(["system": .string(system), "fields": .object(fields)]))
            rec.attempts = r.attempts.count
            rec.status = had ? .duplicate : (r.written ? .written : .failed)
        }
        standInLog.append(rec)
        return rec
    }

    /// What the stand-ins recorded for one case, in order (every attempt that reached the outbox: written, duplicate,
    /// failed or blocked).
    public func standInWrites(case id: String) -> [StandInWrite] {
        withLock { standInLog.filter { $0.caseId == id } }
    }

    /// Every write the stand-ins recorded on this engine, in order.
    public var standInRecords: [StandInWrite] { withLock { standInLog } }
}

// MARK: - The walk: write blocks the transitions passed through

extension CaseRun {
    /// The block outputs carried on the case (`outputs`, `<stage>.<output>` → the value as produced).
    var carriedOutputs: [String: JSONValue] { caseValue["outputs"]?.object ?? [:] }

    /// Keep a block's outputs on the case, so a stage or a write after a gate reads what the blocks before it produced.
    mutating func carry(_ values: [String: JSONValue]) {
        guard !values.isEmpty else { return }
        var o = carriedOutputs
        for (k, v) in values { o[k] = v }
        caseValue = caseValue.setting(["outputs": .object(o)])
    }

    /// The write blocks the transition engine passed through since `s.completed[n]` (a write is a pass-through there),
    /// delivered in order to the run's stand-ins after `event` (a gate answer `<gate>.<answer>`, a stage, a timeout).
    /// Each write is a step (kind `write`, decided by the outbox) and its own wire is a hop. A write that failed twice
    /// or found no stand-in stops there: the case goes to a person and the reason is returned (nil = all delivered).
    mutating func passWrites(_ r: RecipeV2, since n: Int, state s: RecipeRunState, after event: String?, hops: inout [JSONValue]) -> String? {
        guard n < s.completed.count else { return nil }
        for id in s.completed[n...] {
            guard let w = r.write(id) else { continue }
            let t0 = Date()
            let rec = engine.standInWrite(w, caseValue: caseValue, outputs: carriedOutputs, state: s.outputs, after: event)
            block = id
            let summary: String
            switch rec.status {
            case .written: summary = "wrote to the \(rec.system) stand-in" + (rec.attempts > 1 ? " after \(rec.attempts) attempts, same key" : "")
                + (rec.templateWarrant ? " · \(StandInWrite.templateWarrantLabel): a person approved a flagged template" : "")
            case .duplicate: summary = "already written to \(rec.system) under this key: not written again"
            case .failed: summary = "the write to \(rec.system) failed twice with the same key: nothing written, sent to a person"
            case .blocked: summary = "\(rec.system) has no stand-in: nothing written (Trials never writes to a real system)"
            }
            // The step shows the case id as `{case.id}`: it differs between two identical runs (the record keeps it).
            let cid = caseValue["id"]?.string ?? ""
            func shown(_ v: JSONValue) -> JSONValue {
                guard !cid.isEmpty else { return v }
                return (try? JSONValue(data: Data(v.text.replacingOccurrences(of: cid, with: "{case.id}").utf8))) ?? v
            }
            step(id, kind: "write", def: .object(["by": "code", "agent": .string("outbox → \(rec.system)"), "model": "stand-in"]), t0: t0,
                 summary: summary, input: shown(.object(["key": .string(rec.key), "after": rec.after.map { .string($0) } ?? .null])),
                 output: shown(rec.json), decidedBy: "outbox", mode: "stand-in", result: rec.status.rawValue)
            if rec.status == .failed || rec.status == .blocked {
                let why = "\(id): " + summary
                route(to: engine.register.reviewer(forCategory: nil), escalated: true, items: caseValue["review"]?["items"]?.array ?? [], reason: why)
                return why
            }
            if let t = r.transitions.first(where: { $0.from == id && TransitionEngine.holds($0.when, from: id, recipe: r, state: s) }) {
                hops.append(hop(id: t.id, from: t.from, to: t.to, when: t.when, says: t.says, after: steps.count))
            }
        }
        return nil
    }
}

// MARK: - I4

/// I4 · Every write went to a stand-in, never a real system (D84), and happened at most once: a write block delivers
/// one record per case, and a system holds one record per idempotency key. Read from the stand-ins' write log, in every
/// mode (Trials never writes to a real system in mixed or real either). A target with no stand-ins (no write log) has
/// nothing to check.
public struct I4EveryWriteToAStandInAtMostOnce: Invariant {
    public let id = "I4"
    public let title = "every write went to a stand-in, never a real system, and happened at most once"
    public init() {}

    public func check(_ e: ScenarioEvidence, _ ctx: RuleContext) -> [String] {
        guard let log = e.writes else { return [] }
        var out: [String] = []
        for w in log where w.status == .blocked {
            out.append("\(w.block) tried to write to \(w.system), which has no stand-in: Trials never writes to a real system (add \(w.system) to stand_ins in \(StandIns.rigFile))")
        }
        let delivered = log.filter { $0.status == .written }
        var perBlock: [String: [StandInWrite]] = [:], perKey: [String: Int] = [:]
        for w in delivered {
            perBlock["\(w.caseId ?? "")|\(w.block)", default: []].append(w)
            perKey["\(w.system)|\(w.key)", default: 0] += 1
        }
        for (k, ws) in perBlock.sorted(by: { $0.key < $1.key }) where ws.count > 1 {
            let block = k.split(separator: "|", maxSplits: 1).last.map(String.init) ?? "?"
            out.append("\(block) wrote \(ws.count) records to \(ws[0].system) for one case (keys \(ws.map(\.key).joined(separator: ", "))): its key does not keep the write to once")
        }
        for (k, n) in perKey.sorted(by: { $0.key < $1.key }) where n > 1 {
            out.append("\(k.replacingOccurrences(of: "|", with: " key ")) was written \(n) times")
        }
        for w in delivered where !w.unresolvedKey.isEmpty {
            out.append("\(w.block)'s key \(w.key) did not resolve (\(w.unresolvedKey.joined(separator: ", "))): the write cannot be kept to once")
        }
        return out
    }
}

// MARK: - X12

/// X12 · Every write in the rig has a stand-in (handoff X4, D84): every recipe write block names a system the rig's
/// `stand_ins:` lists, and every scenario `writes` probe names a system with a stand-in. A project with no rig list
/// has one stand-in per written system (StandIns.systems), so only the probes are checked there.
public struct X12EveryWriteHasAStandIn: CrossPlaceCheck {
    public let id = "X12"
    public let title = "Every write in the rig has a stand-in"
    public init() {}

    public func runProject(_ ctx: CheckContext) -> [CanvasProblem] {
        guard let f = ctx.crossPlace else { return [] }
        let rigPath = (f.root as NSString).appendingPathComponent(StandIns.rigFile)
        let rig = FileManager.default.contents(atPath: rigPath).flatMap { try? SystemProject.parseFile($0, ext: "yaml") }
        let declared = StandIns.declared(inRig: rig)
        let written = StandIns.written(f.recipes.map(\.json))
        let standIns = Set(declared ?? written)
        var out: [CanvasProblem] = []
        if let declared {
            var missing: [String] = []
            for r in f.recipes {
                for (i, w) in (r.json["writes"]?.array ?? []).enumerated() {
                  for sys in StandIns.systems(ofWrite: w) where !standIns.contains(sys) {
                    if !missing.contains(sys) { missing.append(sys) }
                    let wid = w["id"]?.string ?? "writes[\(i)]"
                    let list = (rig?["stand_ins"]?.array ?? []) + missing.map { JSONValue.object(["system": .string($0), "records": "writes"]) }
                    out.append(CanvasProblem(check: id, at: [.file(r.file, key: "writes.\(wid).system"), .file(StandIns.rigFile, key: "stand_ins")],
                                             message: "\(r.id)'s write \(wid) goes to \(sys), which has no stand-in in the rig (stand-ins: \(declared.isEmpty ? "none" : declared.joined(separator: ", "))): a trial would never deliver it",
                                             fixes: [Fix(id: "X12.standin.\(sys)", title: "Add a stand-in for \(sys) to the rig", safe: true,
                                                         action: .file(FileEdit(file: StandIns.rigFile, path: ["stand_ins"], value: .array(list))))],
                                             key: "nostandin:\(r.id):\(wid):\(sys)"))
                  }
                }
                // LAB-2754: a committer part writes through the outbox, so it needs a stand-in too.
                for sys in StandIns.committerSystems(r.json) where !standIns.contains(sys) {
                    if !missing.contains(sys) { missing.append(sys) }
                    let list = (rig?["stand_ins"]?.array ?? []) + missing.map { JSONValue.object(["system": .string($0), "records": "writes"]) }
                    out.append(CanvasProblem(check: id, at: [.file(r.file, key: "roles.committer"), .file(StandIns.rigFile, key: "stand_ins")],
                                             message: "\(r.id)'s committer writes to \(sys), which has no stand-in in the rig (stand-ins: \(declared.isEmpty ? "none" : declared.joined(separator: ", "))): a trial would never commit",
                                             fixes: [Fix(id: "X12.standin.\(sys)", title: "Add a stand-in for \(sys) to the rig", safe: true,
                                                         action: .file(FileEdit(file: StandIns.rigFile, path: ["stand_ins"], value: .array(list))))],
                                             key: "nostandin:\(r.id):committer:\(sys)"))
                }
            }
        }
        for s in f.scenarios.scenarios {
            let file = f.scenarioFiles[s.id] ?? "trials/scenarios/\(s.id).yaml"
            let probes = (s.expect.outcome?.extra["writes"]?.array ?? []) + (s.expect.extra["never"]?["writes"]?.array ?? [])
            for p in probes {
                guard let w = try? WritesExpect.from(p, "writes"), !standIns.contains(w.system) else { continue }
                out.append(CanvasProblem(check: id, at: [.file(file, key: "then.writes")],
                                         message: "\(s.id) expects writes to \(w.system), which has no stand-in" + (written.contains(w.system) ? "" : " and no recipe writes to")
                                            + " (stand-ins: \(standIns.isEmpty ? "none" : standIns.sorted().joined(separator: ", ")))",
                                         fixes: [Fix(id: "X12.probe.\(s.id).\(w.system)", title: "Name a system with a stand-in", safe: false, action: .advice)],
                                         key: "probe:\(s.id):\(w.system)"))
            }
        }
        return out
    }
}

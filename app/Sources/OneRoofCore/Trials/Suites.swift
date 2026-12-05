import Foundation

// LAB-2711 · Trials T3a · `trials/suites.yaml`: the trial sets (design 08_trials § 5.5, § 16; D70 "a suite is a trial set
// in UI copy and stays `suite` in code"). One file per project, JSON inside `.yaml` like the rig (D69):
//
//   {
//     "suites": 1,
//     "defaults": {"budget": {"mock": {"seconds": 60}, "real": {"usd": 5, "seconds": 1800}},
//                  "real_runs": 3, "accept": {"signatures": 1}, "parallel": null},
//     "sets": [
//       {"id": "smoke", "title": "Smoke", "select": {"tags": ["sample"]}, "mode": "mock",
//        "trigger": "every_save", "holds": ["save_as_live", "badge"]},
//       {"id": "regression", …, "select": {"folders": ["scenarios"]}, "trigger": "touched_save", …},
//       {"id": "faults", …, "select": {"folders": ["faults"]}, "trigger": "nightly", "at": "02:00", "holds": ["badge"]},
//       {"id": "ship-gate", …, "select": {"sets": ["regression"]}, "mode": "real", "runs": 3,
//        "trigger": "before_ship", "holds": ["promote"], "also": ["cross_place_checks", "invariants"]}
//     ]
//   }
//
// A set's members come from its selector: ids, tags, codes (S-03), folders (`scenarios`, `faults`) and other sets,
// minus `exclude`. A scenario can sit in several sets. Holds: `save_as_live` (the hard Save-as-live hold in every Build
// place, D82), `promote` (the Ship gate, T7), `badge` (the header badge shows its failures). A set that holds Save as
// live or Promote is a **must-pass** set.
//
// The flat form of Trials T0d and before (`budget`, `real`, `on_save`, `ship`, `smoke` at the top) still reads: it is
// the `defaults:` of a file with no sets, plus a `smoke` set from the smoke list. `TrialSuites.upgraded` writes it in the
// new form (`roof trials migrate` does that when it moves `scenarios/suite.yaml`, and `roof trials suites --upgrade`).

public struct TrialSelector: Equatable, Sendable {
    public var ids: [ScenarioID] = []
    public var tags: [String] = []
    public var codes: [String] = []
    /// `scenarios` and/or `faults`: every story in that folder of `trials/`.
    public var folders: [String] = []
    /// Other sets' members (no loops: a set already being resolved adds nothing).
    public var sets: [String] = []
    public var exclude: [ScenarioID] = []
    public var extra: [String: JSONValue] = [:]
    public init(ids: [ScenarioID] = [], tags: [String] = [], codes: [String] = [], folders: [String] = [], sets: [String] = [], exclude: [ScenarioID] = []) {
        self.ids = ids; self.tags = tags; self.codes = codes; self.folders = folders; self.sets = sets; self.exclude = exclude
    }
    public var isEmpty: Bool { ids.isEmpty && tags.isEmpty && codes.isEmpty && folders.isEmpty && sets.isEmpty }

    /// One line for people: "tags sample · minus r09".
    public var text: String {
        var parts: [String] = []
        if !ids.isEmpty { parts.append(ids.count <= 3 ? ids.joined(separator: ", ") : "\(ids.count) scenarios") }
        if !tags.isEmpty { parts.append("tag " + tags.joined(separator: ", ")) }
        if !codes.isEmpty { parts.append("codes " + codes.joined(separator: ", ")) }
        if !folders.isEmpty { parts.append("every story in " + folders.map { "trials/\($0)/" }.joined(separator: ", ")) }
        if !sets.isEmpty { parts.append("the " + sets.joined(separator: " and ") + " set") }
        if !exclude.isEmpty { parts.append("minus " + exclude.joined(separator: ", ")) }
        return parts.isEmpty ? "nothing yet" : parts.joined(separator: " · ")
    }
}

public struct TrialSet: Equatable, Sendable, Identifiable {
    public enum Trigger: String, CaseIterable, Sendable {
        /// Every save of any project file.
        case everySave = "every_save"
        /// A save of a part one of its scenarios' paths crosses (only those scenarios run).
        case touchedSave = "touched_save"
        /// Once a night (`at`, default 02:00), as a One Roof loop (T6c).
        case nightly
        /// Before Promote in Ship (T7).
        case beforeShip = "before_ship"
        /// Only when someone runs it.
        case manual

        public var title: String {
            switch self {
            case .everySave: return "every save"
            case .touchedSave: return "a part it touches is saved"
            case .nightly: return "nightly"
            case .beforeShip: return "before Promote"
            case .manual: return "by hand"
            }
        }
        /// The trigger block's sub-line on the Suites graph.
        public var sub: String {
            switch self {
            case .everySave: return "any file"
            case .touchedSave: return "path walk"
            case .nightly: return "clock"
            case .beforeShip: return "Ship"
            case .manual: return "Run now"
            }
        }
    }

    public enum Hold: String, CaseIterable, Sendable {
        case saveAsLive = "save_as_live", promote, badge
        public var title: String {
            switch self {
            case .saveAsLive: return "Save as live"
            case .promote: return "Promote"
            case .badge: return "header badge"
            }
        }
    }

    public var id: String
    public var title: String?
    public var select: TrialSelector
    public var mode: RunMode
    public var trigger: Trigger
    /// `nightly` only: "HH:MM", local time.
    public var at: String?
    /// How many scenarios run at once (nil = the defaults', else the core count minus one).
    public var parallel: Int?
    public var holds: [Hold]
    /// Real mode: runs per scenario (nil = the defaults' `real_runs`).
    public var runs: Int?
    /// What always runs with the set: `cross_place_checks` (X1–X12), `invariants` (I1–I7).
    public var also: [String]
    public var extra: [String: JSONValue]

    public init(id: String, title: String? = nil, select: TrialSelector = TrialSelector(), mode: RunMode = .mock, trigger: Trigger = .manual,
                at: String? = nil, parallel: Int? = nil, holds: [Hold] = [], runs: Int? = nil, also: [String] = [], extra: [String: JSONValue] = [:]) {
        self.id = id; self.title = title; self.select = select; self.mode = mode; self.trigger = trigger; self.at = at
        self.parallel = parallel; self.holds = holds; self.runs = runs; self.also = also; self.extra = extra
    }

    public var name: String { title ?? id }
    /// A failure in it holds Save as live or Promote.
    public var mustPass: Bool { holds.contains(.saveAsLive) || holds.contains(.promote) }
    public var holdsSaveAsLive: Bool { holds.contains(.saveAsLive) }
    /// "all-mock" in UI copy (D70 § 3), the file keeps `mock`.
    public var modeText: String { mode == .mock ? "all-mock" : mode.rawValue }
    public var triggerText: String { trigger == .nightly ? "nightly \(at ?? TrialSuites.nightlyDefault)" : trigger.title }
}

public struct TrialSuites: Equatable, Sendable {
    public struct Budget: Equatable, Sendable {
        public var usd: Double?
        public var seconds: Double?
        public init(usd: Double? = nil, seconds: Double? = nil) { self.usd = usd; self.seconds = seconds }
    }
    public struct Defaults: Equatable, Sendable {
        public var budget: [RunMode: Budget] = [:]
        public var realRuns: Int = 3
        /// D85: one signature; two once a second person joins.
        public var signatures: Int = 1
        public var parallel: Int?
        public var extra: [String: JSONValue] = [:]
        public init() {}
    }

    public static let file = "trials/suites.yaml"
    public static let format = 1
    public static let nightlyDefault = "02:00"

    public var defaults = Defaults()
    public var sets: [TrialSet] = []
    /// Keys this version does not know, written back.
    public var extra: [String: JSONValue] = [:]
    /// The file was in the flat form (T0d and before).
    public var legacy = false

    public init(defaults: Defaults = Defaults(), sets: [TrialSet] = []) { self.defaults = defaults; self.sets = sets }

    public func set(_ id: String) -> TrialSet? { sets.first { $0.id == id || $0.title?.lowercased() == id.lowercased() } }
    public var mustPassSets: [TrialSet] { sets.filter(\.holdsSaveAsLive) }

    /// LAB-2763 · How many scenarios run at once: the set's `parallel`, else the defaults', else the core count minus one
    /// (at least 1). `ScenarioRunner.limit` takes it.
    public func concurrency(_ set: TrialSet? = nil) -> Int {
        max(1, set?.parallel ?? defaults.parallel ?? Self.coresMinusOne)
    }
    public static var coresMinusOne: Int { max(1, ProcessInfo.processInfo.activeProcessorCount - 1) }

    /// The cap for a project (nil when it has no readable `suites.yaml`: the runner keeps its default).
    public static func concurrency(_ p: SystemProject, set: String? = nil) -> Int? {
        guard let s = (try? load(p)) ?? nil else { return nil }
        return s.concurrency(set.flatMap { s.set($0) })
    }

    /// Trials T3c: the sets an on-save run draws from (every save, or a save of a part they touch; all-mock only).
    public var onSaveSets: [TrialSet] { sets.filter { ($0.trigger == .everySave || $0.trigger == .touchedSave) && $0.mode == .mock } }

    public struct Problem: Error, LocalizedError, Equatable {
        public var messages: [String]
        public init(_ m: [String]) { messages = m }
        public var errorDescription: String? { messages.joined(separator: "; ") }
    }

    // MARK: Reading

    /// The project's trial sets: `trials/suites.yaml` (or the old `scenarios/suite.yaml`), nil when it has none.
    public static func load(_ p: SystemProject) throws -> TrialSuites? {
        guard let (_, v) = TrialsLayout.suites(p) else { return nil }
        return try decode(v)
    }

    /// The file's file name in this project (nil = none yet).
    public static func fileName(_ p: SystemProject) -> String? { TrialsLayout.suites(p)?.file }

    public static func decode(_ v: JSONValue) throws -> TrialSuites {
        guard case .object(var o) = v else { throw Problem(["suites.yaml is a map: {suites, defaults, sets}"]) }
        var s = TrialSuites()
        var problems: [String] = []
        let flatKeys: Set<String> = ["budget", "real", "on_save", "ship", "smoke"]
        let isLegacy = o["sets"] == nil && o["defaults"] == nil && !flatKeys.isDisjoint(with: o.keys)
        s.legacy = isLegacy
        if isLegacy {
            // The flat form: everything is defaults; the smoke list is a set.
            var d: [String: JSONValue] = [:]
            for k in flatKeys where o[k] != nil && k != "smoke" { d[k] = o.removeValue(forKey: k) }
            if let r = d["real"]?["runs"] { d["real_runs"] = r }
            s.defaults = decodeDefaults(.object(d), &problems)
            if let smoke = o.removeValue(forKey: "smoke") {
                s.sets = [TrialSet(id: "smoke", title: "Smoke", select: TrialSelector(ids: smoke.array.compactMap(\.string)), mode: .mock,
                                   trigger: .everySave, holds: [.saveAsLive, .badge])]
            }
            s.extra = o
        } else {
            o["suites"] = nil
            if let d = o.removeValue(forKey: "defaults") { s.defaults = decodeDefaults(d, &problems) }
            for (i, item) in (o.removeValue(forKey: "sets")?.array ?? []).enumerated() {
                if let set = decodeSet(item, "sets[\(i)]", &problems) {
                    if s.sets.contains(where: { $0.id == set.id }) { problems.append("sets[\(i)]: the id \(set.id) is used twice") } else { s.sets.append(set) }
                }
            }
            s.extra = o
        }
        if !problems.isEmpty { throw Problem(problems) }
        return s
    }

    static func decodeDefaults(_ v: JSONValue, _ problems: inout [String]) -> Defaults {
        var d = Defaults()
        guard case .object(var o) = v else { problems.append("defaults is a map"); return d }
        if let b = o.removeValue(forKey: "budget") {
            for (k, x) in b.object {
                guard let m = RunMode(rawValue: k == "all-mock" ? "mock" : k) else { problems.append("defaults.budget.\(k): not a mode (mock, mixed, real)"); continue }
                d.budget[m] = Budget(usd: x["usd"]?.double, seconds: x["seconds"]?.double)
            }
        }
        if let r = o.removeValue(forKey: "real_runs") {
            if let n = r.double, n >= 1 { d.realRuns = Int(n) } else { problems.append("defaults.real_runs is a whole number of at least 1") }
        }
        if let a = o.removeValue(forKey: "accept") {
            if let n = a["signatures"]?.double {
                if n >= 1 { d.signatures = Int(n) } else { problems.append("defaults.accept.signatures is at least 1") }
            }
            var rest = a.object; rest["signatures"] = nil
            if !rest.isEmpty { d.extra["accept"] = .object(rest) }
        }
        if let p = o.removeValue(forKey: "parallel"), p != .null {
            if let n = p.double, n >= 1 { d.parallel = Int(n) } else { problems.append("defaults.parallel is a whole number of at least 1") }
        }
        for (k, x) in o { d.extra[k] = x }
        return d
    }

    static func decodeSet(_ v: JSONValue, _ key: String, _ problems: inout [String]) -> TrialSet? {
        guard case .object(var o) = v else { problems.append("\(key) is a map: {id, select, mode, trigger, holds}"); return nil }
        guard let id = o.removeValue(forKey: "id")?.string, !id.isEmpty else { problems.append("\(key) has no id"); return nil }
        var set = TrialSet(id: id)
        set.title = o.removeValue(forKey: "title")?.string
        func strs(_ x: JSONValue?) -> [String] { x.map { $0.string.map { [$0] } ?? $0.array.compactMap(\.string) } ?? [] }
        if let sel = o.removeValue(forKey: "select") {
            guard case .object(var so) = sel else { problems.append("\(key).select is a map: {ids, tags, codes, folders, sets, exclude}"); return nil }
            set.select.ids = strs(so.removeValue(forKey: "ids"))
            set.select.tags = strs(so.removeValue(forKey: "tags"))
            set.select.codes = strs(so.removeValue(forKey: "codes"))
            set.select.folders = strs(so.removeValue(forKey: "folders"))
            set.select.sets = strs(so.removeValue(forKey: "sets"))
            set.select.exclude = strs(so.removeValue(forKey: "exclude"))
            for f in set.select.folders where !["scenarios", "faults"].contains(f) { problems.append("\(key).select.folders: \(f) is not scenarios or faults") }
            set.select.extra = so
        }
        // `scenarios: [ids]` is a shorthand for `select: {ids}`.
        if let ids = o.removeValue(forKey: "scenarios") { set.select.ids += strs(ids) }
        if let m = o.removeValue(forKey: "mode")?.string {
            if let mode = RunMode(rawValue: m == "all-mock" ? "mock" : m) { set.mode = mode } else { problems.append("\(key).mode: \(m) is not mock, mixed or real") }
        }
        if let t = o.removeValue(forKey: "trigger")?.string {
            if let tr = TrialSet.Trigger(rawValue: t) { set.trigger = tr }
            else { problems.append("\(key).trigger: \(t) is not one of " + TrialSet.Trigger.allCases.map(\.rawValue).joined(separator: ", ")) }
        }
        set.at = o.removeValue(forKey: "at")?.string
        if let p = o.removeValue(forKey: "parallel"), p != .null {
            if let n = p.double, n >= 1 { set.parallel = Int(n) } else { problems.append("\(key).parallel is a whole number of at least 1") }
        }
        for h in strs(o.removeValue(forKey: "holds")) {
            if let x = TrialSet.Hold(rawValue: h) { set.holds.append(x) }
            else { problems.append("\(key).holds: \(h) is not one of " + TrialSet.Hold.allCases.map(\.rawValue).joined(separator: ", ")) }
        }
        if let r = o.removeValue(forKey: "runs"), r != .null {
            if let n = r.double, n >= 1 { set.runs = Int(n) } else { problems.append("\(key).runs is a whole number of at least 1") }
        }
        set.also = strs(o.removeValue(forKey: "also"))
        set.extra = o
        return set
    }

    // MARK: Writing

    /// The file's value in the new form, keys in a fixed order (sets keep their order: they are the page's columns).
    public var json: JSONValue {
        var top: [String: JSONValue] = ["suites": .number(Double(Self.format))]
        var d: [String: JSONValue] = defaults.extra
        var b: [String: JSONValue] = [:]
        for (m, x) in defaults.budget {
            var e: [String: JSONValue] = [:]
            if let u = x.usd { e["usd"] = .number(u) }
            if let s = x.seconds { e["seconds"] = .number(s) }
            b[m.rawValue] = .object(e)
        }
        if !b.isEmpty { d["budget"] = .object(b) }
        d["real_runs"] = .number(Double(defaults.realRuns))
        var accept = defaults.extra["accept"]?.object ?? [:]
        accept["signatures"] = .number(Double(defaults.signatures))
        d["accept"] = .object(accept)
        d["parallel"] = defaults.parallel.map { .number(Double($0)) } ?? .null
        d["real"] = nil   // folded into real_runs
        top["defaults"] = .object(d)
        top["sets"] = .array(sets.map(Self.encode))
        for (k, v) in extra { top[k] = v }
        return .object(top)
    }

    static func encode(_ s: TrialSet) -> JSONValue {
        var o = s.extra
        o["id"] = .string(s.id)
        if let t = s.title { o["title"] = .string(t) }
        var sel = s.select.extra
        func put(_ k: String, _ xs: [String]) { if !xs.isEmpty { sel[k] = .array(xs.map { .string($0) }) } }
        put("ids", s.select.ids); put("tags", s.select.tags); put("codes", s.select.codes)
        put("folders", s.select.folders); put("sets", s.select.sets); put("exclude", s.select.exclude)
        o["select"] = .object(sel)
        o["mode"] = .string(s.mode.rawValue)
        o["trigger"] = .string(s.trigger.rawValue)
        if let a = s.at { o["at"] = .string(a) }
        if let p = s.parallel { o["parallel"] = .number(Double(p)) }
        o["holds"] = .array(s.holds.map { .string($0.rawValue) })
        if let r = s.runs { o["runs"] = .number(Double(r)) }
        if !s.also.isEmpty { o["also"] = .array(s.also.map { .string($0) }) }
        return .object(o)
    }

    /// The order keys are written in, for a fresh file (an existing one keeps its own order through `ProjectEdits`).
    static let topOrder = ["suites", "defaults", "sets"]
    static let defaultsOrder = ["budget", "real_runs", "accept", "parallel"]
    static let setOrder = ["id", "title", "select", "mode", "trigger", "at", "parallel", "holds", "runs", "also"]
    static let selectOrder = ["ids", "tags", "codes", "folders", "sets", "exclude"]

    /// A fresh file's text: JSON, two-space indent, keys in the fixed order (the exporter's `write_json` style).
    public var text: String {
        func node(_ v: JSONValue, _ order: [String]) -> DocNode {
            guard case .object(let o) = v else { return DocNode.from(v) }
            let keys = order.filter { o[$0] != nil } + o.keys.filter { !order.contains($0) }.sorted()
            return .map(keys.map { k in
                let x = o[k]!
                switch k {
                case "defaults": return DocEntry(k, node(x, Self.defaultsOrder))
                case "sets": return DocEntry(k, .list(x.array.map { node($0, Self.setOrder) }))
                case "select": return DocEntry(k, node(x, Self.selectOrder))
                case "budget": return DocEntry(k, .map(["mock", "mixed", "real"].filter { x[$0] != nil }.map { m in DocEntry(m, node(x[m]!, ["usd", "seconds"])) }))
                default: return DocEntry(k, plain(x))
                }
            })
        }
        func plain(_ v: JSONValue) -> DocNode {
            switch v {
            case .array(let a): return .list(a.map(plain))
            case .object(let o): return .map(o.keys.sorted().map { DocEntry($0, plain(o[$0]!)) })
            default: return .scalar(v)
            }
        }
        return DocFile(root: node(json, Self.topOrder), syntax: .json(indent: 2)).text
    }

    /// Writes the trial sets into the project's file, keeping its order and formatting where nothing changed
    /// (`ProjectEdits`); a project with no file gets `trials/suites.yaml` fresh. Returns the files written.
    @discardableResult
    public func save(project root: String, file: String? = nil, readOnly: Bool = false) throws -> [String] {
        if readOnly { throw ProjectEdits.SaveError.readOnly(root) }
        let rel = file ?? Self.file
        let path = (root as NSString).appendingPathComponent(rel)
        if !FileManager.default.fileExists(atPath: path) || legacy {
            try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try text.write(toFile: path, atomically: true, encoding: .utf8)
            return [rel]
        }
        return try ProjectEdits.save([rel: json], project: root)
    }

    /// The flat (T0d) form wrapped into `defaults:`, with its smoke list as a set; a new-form value comes back unchanged.
    public static func upgraded(_ v: JSONValue) throws -> TrialSuites? {
        let s = try decode(v)
        return s.legacy ? s : nil
    }

    // MARK: Members

    /// Every scenario's folder in `trials/` (`scenarios` or `faults`; the old layout's stories are `scenarios`).
    public static func storyFolders(_ p: SystemProject) -> [ScenarioID: String] {
        var out: [ScenarioID: String] = [:]
        for (rel, v) in p.files {
            guard let layout = TrialsLayout.storyLayout(rel), let id = v["id"]?.string else { continue }
            out[id] = layout == .legacy ? "scenarios" : rel.split(separator: "/")[1].description
        }
        return out
    }

    /// The set's members, in scenario order (the scenarios as loaded). Unknown ids are left out (X10 names them).
    public func members(_ id: String, scenarios: [Scenario], folders: [ScenarioID: String], seen: Set<String> = []) -> [ScenarioID] {
        guard let set = set(id), !seen.contains(set.id) else { return [] }
        var want = Set<ScenarioID>()
        let sel = set.select
        let idsSet = Set(sel.ids), tags = Set(sel.tags), codes = Set(sel.codes), fs = Set(sel.folders)
        for s in scenarios {
            if idsSet.contains(s.id) || !tags.isDisjoint(with: s.tags ?? []) || (s.extra["code"]?.string).map(codes.contains) == true
                || folders[s.id].map(fs.contains) == true { want.insert(s.id) }
        }
        for other in sel.sets { want.formUnion(members(other, scenarios: scenarios, folders: folders, seen: seen.union([set.id]))) }
        want.subtract(sel.exclude)
        return scenarios.map(\.id).filter(want.contains)
    }

    /// Every set's members.
    public func allMembers(scenarios: [Scenario], folders: [ScenarioID: String]) -> [String: [ScenarioID]] {
        Dictionary(uniqueKeysWithValues: sets.map { ($0.id, members($0.id, scenarios: scenarios, folders: folders)) })
    }

    /// Names in a selector that match nothing: unknown ids, codes, folders, sets (X10).
    public func unknownNames(scenarios: [Scenario]) -> [(set: String, key: String, name: String)] {
        let ids = Set(scenarios.map(\.id)), codes = Set(scenarios.compactMap { $0.extra["code"]?.string }), setIds = Set(sets.map(\.id))
        var out: [(String, String, String)] = []
        for s in sets {
            for i in s.select.ids where !ids.contains(i) { out.append((s.id, "select.ids", i)) }
            for i in s.select.exclude where !ids.contains(i) { out.append((s.id, "select.exclude", i)) }
            for c in s.select.codes where !codes.contains(c) { out.append((s.id, "select.codes", c)) }
            for x in s.select.sets where !setIds.contains(x) || x == s.id { out.append((s.id, "select.sets", x)) }
        }
        return out
    }

    // MARK: Editing (the Suites page)

    /// Drag a card from one set to another (`from` nil = add a copy, keep it where it was). The target names it by id
    /// unless its selector already takes it; the source drops its id, or, when a tag, code, folder or set brought it in,
    /// excludes it. Returns false when nothing changed.
    @discardableResult
    public mutating func move(_ id: ScenarioID, from: String?, to: String, scenarios: [Scenario], folders: [ScenarioID: String]) -> Bool {
        guard let ti = sets.firstIndex(where: { $0.id == to }) else { return false }
        var changed = false
        if let from, from != to, let fi = sets.firstIndex(where: { $0.id == from }) {
            changed = remove(id, fromSetAt: fi, scenarios: scenarios, folders: folders) || changed
        }
        if !members(to, scenarios: scenarios, folders: folders).contains(id) {
            if let x = sets[ti].select.exclude.firstIndex(of: id) { sets[ti].select.exclude.remove(at: x) }
            if !members(to, scenarios: scenarios, folders: folders).contains(id) { sets[ti].select.ids.append(id) }
            changed = true
        }
        return changed
    }

    /// Takes a scenario out of one set.
    @discardableResult
    public mutating func remove(_ id: ScenarioID, from set: String, scenarios: [Scenario], folders: [ScenarioID: String]) -> Bool {
        guard let i = sets.firstIndex(where: { $0.id == set }) else { return false }
        return remove(id, fromSetAt: i, scenarios: scenarios, folders: folders)
    }

    mutating func remove(_ id: ScenarioID, fromSetAt i: Int, scenarios: [Scenario], folders: [ScenarioID: String]) -> Bool {
        guard members(sets[i].id, scenarios: scenarios, folders: folders).contains(id) else { return false }
        sets[i].select.ids.removeAll { $0 == id }
        if members(sets[i].id, scenarios: scenarios, folders: folders).contains(id) { sets[i].select.exclude.append(id) }
        return true
    }

    /// A new, empty set after the others ("+ Suite").
    public mutating func addSet(title: String) -> String {
        var base = title.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }.reduce(into: "") { $0.append($1) }
        if base.isEmpty { base = "set" }
        var id = base, n = 2
        while sets.contains(where: { $0.id == id }) { id = "\(base)-\(n)"; n += 1 }
        sets.append(TrialSet(id: id, title: title, mode: .mock, trigger: .manual, holds: [.badge]))
        return id
    }
}

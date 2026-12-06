import Foundation

// LAB-2566 · Trials T4a · The impact planner, step 1 (design 08_trials § 13): diff the project, saved and unsaved, into
// the parts that changed. A part is something people change in one place and the rig can walk from:
//
//   intake/*                 contract fields, one per key path (`intent_threshold`, `intents[reg_change_assess].threshold`),
//                            each mapped to the intake step that reads it (§ 13 step 1, "contract fields")
//   recipes/<f>              blocks and wires by stable id, through F9's `GraphDiff` (added, removed, changed; a wire
//                            change starts at its upstream block; a block whose inputs changed type walks upstream too)
//   agents/<a>               the agent's slot: the blocks it plays (the rig's `plays`); its ports changing walks upstream
//   data/recordings/<a>      that agent's slot, by its recordings
//   trials/cast.yaml         cast rules, one per person: the gates that person plays
//   team.yaml, reviewers     the people: every gate
//   package/manifest         pins: a model's pin → the slots on that model; the Ship gate's bars → nothing a run reads
//   models.yaml, data/register/*, system.yaml, trials/rig.yaml → every scenario (§ 13: "map to all")
//   trials/scenarios|faults/<f>, trials/.baseline/<id>  → that scenario; data/requests/<id> → scenarios sending it
//   evals/, train/, docs, *.md, layouts, notes, trials/suites.yaml → nothing a trial run reads
//
// "Saved and unsaved": the *before* side is the saved project (disk) or, with `.head`, the last commit; the *after*
// side is the disk with the place's pending edits laid over it (`ImpactSnapshot`). Files are compared parsed, so
// formatting alone is never a change.

/// One part of the project that changed, and where on the rig (the system map, in map ids) its effect starts.
public struct ImpactPart: Equatable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case contract, recipeBlock = "recipe block", recipeWire = "recipe wire", recipe, agentSlot = "agent slot", castRule = "cast rule"
        case packagePin = "package pin", people, everything, scenario, sample, quiet
    }
    public var kind: Kind
    /// The project-relative file it lives in.
    public var file: String
    /// The part's own name: the key path, `<recipe>/<block>`, the wire id, the agent, the person.
    public var name: String
    /// What it was and is now, as text (nil = not there on that side).
    public var before: String?
    public var after: String?
    /// Map ids the walk starts from, downstream.
    public var seeds: [String] = []
    /// Map ids whose inputs changed type: the walk also goes upstream from these (inside their recipe).
    public var upstream: [String] = []
    /// Use cases whose routing changed (scenarios that ran one of them are selected).
    public var useCases: [String] = []
    /// Scenarios named directly (their own file or baseline).
    public var scenarios: [ScenarioID] = []
    /// Samples whose request changed.
    public var samples: [String] = []

    public var id: String { "\(file)#\(name)" }
    /// "intent_threshold 0.85 → 0.8", "+ guard", "- matcher>guard".
    public var line: String {
        switch (before, after) {
        case (nil, let a?): return "\(name): + \(a)"
        case (let b?, nil): return "\(name): - \(b)"
        case (let b?, let a?): return "\(name) \(b) → \(a)"
        default: return name
        }
    }
    /// The place it was changed in, as people say it (Intake, Factory, Agents, Trials, Ship, …).
    public var place: String {
        if file.hasPrefix("intake/") { return "Intake" }
        if file.hasPrefix("recipes/") { return "Factory" }
        if file.hasPrefix("agents/") || file.hasPrefix("data/recordings/") { return "Agents" }
        if file.hasPrefix("package/") { return "Ship" }
        if file.hasPrefix("evals/") { return "Evals" }
        if file.hasPrefix("train/") { return "Train" }
        if file.hasPrefix("trials/") || file.hasPrefix("scenarios/") { return "Trials" }
        if file == "models.yaml" || file.hasPrefix("data/register/") { return "Resources" }
        if file.hasPrefix("team") { return "Team" }
        return "Project"
    }
    public init(kind: Kind, file: String, name: String, before: String? = nil, after: String? = nil, seeds: [String] = [], upstream: [String] = [],
                useCases: [String] = [], scenarios: [ScenarioID] = [], samples: [String] = []) {
        self.kind = kind; self.file = file; self.name = name; self.before = before; self.after = after; self.seeds = seeds; self.upstream = upstream
        self.useCases = useCases; self.scenarios = scenarios; self.samples = samples
    }
}

/// The project as one side of a comparison: the parsed files (what `SystemProject` reads) and the project built on them.
public struct ImpactSnapshot: Sendable {
    public var project: SystemProject
    /// Files this side changed against the saved project (pending edits, or HEAD's versions): the only ones that can
    /// differ, so the diff never compares the other few hundred.
    public var touched: Set<String>
    /// LAB-2817: this side's raw bytes for files it changed, when known (HEAD's copy from git; nil = the file is not
    /// there). A command block reads project files from disk, so `onDisk` writes these on a scratch copy.
    public var bytes: [String: Data?] = [:]

    public init(project: SystemProject, touched: Set<String> = []) { self.project = project; self.touched = touched }

    /// The saved project with pending edits laid over it (relative path → the file's parsed value; `.null` removes it).
    public static func overlay(_ saved: SystemProject, pending: [String: JSONValue]) -> ImpactSnapshot {
        var p = saved
        for (k, v) in pending {
            if v == .null { p.files[k] = nil } else { p.files[k] = v }
            if ["system.yaml", "system.yml", "system.json"].contains(k) { p.system = v }
        }
        return ImpactSnapshot(project: p, touched: Set(pending.keys))
    }

    /// The project as of the last commit: the saved project with every file git sees as changed (or new) put back.
    /// nil outside git. Files new since the commit are removed; files deleted since are restored.
    public static func head(_ saved: SystemProject, only: ((String) -> Bool)? = nil) -> ImpactSnapshot? {
        guard let all = gitChanged(saved.root) else { return nil }
        let changed = only.map { all.filter($0) } ?? all
        var p = saved
        var bytes: [String: Data?] = [:]
        for rel in changed {
            bytes[rel] = RunStore.git(["show", "HEAD:./\(rel)"], in: saved.root).map { Data($0.utf8) }
            let ext = (rel as NSString).pathExtension.lowercased()
            guard ["json", "jsonl", "yaml", "yml"].contains(ext) else { continue }
            if let text = RunStore.git(["show", "HEAD:./\(rel)"], in: saved.root), let v = try? SystemProject.parseFile(Data(text.utf8), ext: ext) {
                p.files[rel] = v
            } else {
                p.files[rel] = nil
            }
            if ["system.yaml", "system.yml", "system.json"].contains(rel) { p.system = p.files[rel] ?? .object([:]) }
        }
        var snap = ImpactSnapshot(project: p, touched: Set(changed))
        snap.bytes = bytes
        return snap
    }

    /// LAB-2817 · A side's project as a command block would see it. Both sides are in-memory copies over one root, but a
    /// command block (and a command finish line) reads project files from disk, so a change only a command reads (the
    /// renewals desk's `renewal_policy.json`) made no difference and impact said "no scenario changed". When the project
    /// has a command and this side's files differ from the disk, they are written over a scratch copy of the project
    /// and the side runs from there; `cleanup` removes it. Otherwise the side runs as it is (no copy is paid for).
    public static func onDisk(_ snap: ImpactSnapshot) -> (project: SystemProject, cleanup: () -> Void) {
        let none: () -> Void = {}
        guard runsCommands(snap.project) else { return (snap.project, none) }
        let root = snap.project.root, fm = FileManager.default
        var writes: [String: Data?] = [:]
        for rel in snap.touched.sorted() {
            let disk = fm.contents(atPath: (root as NSString).appendingPathComponent(rel))
            if let b = snap.bytes[rel] {
                if b != disk { writes[rel] = b }
                continue
            }
            let mine = snap.project.files[rel]
            let theirs = disk.flatMap { try? parse($0, path: rel) }
            guard mine != theirs else { continue }
            writes[rel] = mine.map { serialise($0, path: rel) } ?? nil
        }
        guard !writes.isEmpty else { return (snap.project, none) }
        let tmp = (NSTemporaryDirectory() as NSString).appendingPathComponent("oneroof-impact-\(UUID().uuidString)")
        let cleanup = { _ = try? FileManager.default.removeItem(atPath: tmp) }
        do {
            try TrialHold.copyProject(root, to: tmp)
            for (rel, data) in writes {
                let path = (tmp as NSString).appendingPathComponent(rel)
                if let data {
                    try fm.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
                    try data.write(to: URL(fileURLWithPath: path))
                } else { try? fm.removeItem(atPath: path) }
            }
        } catch { cleanup(); return (snap.project, none) }
        var p = snap.project
        p.root = tmp
        return (p, cleanup)
    }

    /// The project has a block (or finish line) that runs a command: some recipe holds a `command` key.
    static func runsCommands(_ p: SystemProject) -> Bool {
        func has(_ v: JSONValue) -> Bool {
            switch v {
            case .object(let o): return o["command"] != nil || o.values.contains(where: has)
            case .array(let a): return a.contains(where: has)
            default: return false
            }
        }
        return p.files.contains { $0.key.hasPrefix("recipes/") && has($0.value) }
    }

    /// A parsed value back as file bytes: JSON (also for YAML, which reads JSON), one value a line for `.jsonl`.
    static func serialise(_ v: JSONValue, path: String) -> Data {
        func json(_ x: JSONValue, pretty: Bool) -> Data {
            (try? JSONSerialization.data(withJSONObject: x.any, options: pretty ? [.prettyPrinted, .sortedKeys, .fragmentsAllowed] : [.sortedKeys, .fragmentsAllowed])) ?? Data()
        }
        if (path as NSString).pathExtension.lowercased() == "jsonl", case .array(let rows) = v {
            return Data(rows.map { String(decoding: json($0, pretty: false), as: UTF8.self) }.joined(separator: "\n").utf8) + Data("\n".utf8)
        }
        return json(v, pretty: true)
    }

    /// Project-relative paths git sees as changed against HEAD (staged, unstaged, untracked, deleted); nil outside git.
    public static func gitChanged(_ root: String) -> [String]? {
        guard let top = RunStore.git(["rev-parse", "--show-toplevel"], in: root)?.trimmingCharacters(in: .whitespacesAndNewlines), !top.isEmpty else { return nil }
        let status = RunStore.git(["status", "--porcelain", "--untracked-files=all", "--", "."], in: root) ?? ""
        let topPath = URL(fileURLWithPath: top).resolvingSymlinksInPath().path
        let rootPath = URL(fileURLWithPath: root).resolvingSymlinksInPath().path
        let rel = rootPath.hasPrefix(topPath + "/") ? String(rootPath.dropFirst(topPath.count + 1)) + "/" : ""
        return status.split(separator: "\n").map { line -> String in
            var path = String(line.dropFirst(3))
            if let arrow = path.range(of: " -> ") { path = String(path[arrow.upperBound...]) }
            path = path.trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            return path.hasPrefix(rel) ? String(path.dropFirst(rel.count)) : path
        }.filter { !$0.isEmpty }.sorted()
    }

    /// A file's bytes as `SystemProject` would read them (so a place's unsaved text joins the overlay).
    public static func parse(_ data: Data, path: String) throws -> JSONValue {
        try SystemProject.parseFile(data, ext: (path as NSString).pathExtension.lowercased())
    }
}

/// What changed between two sides of the project, as parts.
public struct ProjectDiff: Equatable, Sendable {
    /// Files whose parsed value differs (sorted).
    public var files: [String]
    public var parts: [ImpactPart]
    /// Every scenario is reached (models.yaml, the register, system.yaml, the rig, a file nobody maps).
    public var everything: Bool { parts.contains { $0.kind == .everything } }
    /// Only files a trial run never reads changed (or nothing did).
    public var isQuiet: Bool { parts.allSatisfy { $0.kind == .quiet } }
    public var isEmpty: Bool { files.isEmpty }
    /// The parts that reach something (quiet ones left out).
    public var reaching: [ImpactPart] { parts.filter { $0.kind != .quiet } }

    public init(files: [String], parts: [ImpactPart]) { self.files = files; self.parts = parts }

    /// Compares two sides. Only files either side touched are compared, unless `all` (then every file).
    public init(before: ImpactSnapshot, after: ImpactSnapshot, all: Bool = false) {
        let b = before.project, a = after.project
        let keys: Set<String> = all ? Set(b.files.keys).union(a.files.keys) : before.touched.union(after.touched)
        let changed = keys.filter { b.files[$0] != a.files[$0] }.sorted()
        self.init(files: changed, parts: changed.flatMap { ImpactParts.parts(file: $0, before: b, after: a) })
    }

    /// Whole files named as changed with no contents to compare (`roof trials impact --changed`, the hold's file list):
    /// every part of each file counts as changed.
    public static func wholeFiles(_ files: [String], project p: SystemProject) -> ProjectDiff {
        ProjectDiff(files: files.sorted(), parts: files.sorted().flatMap { ImpactParts.whole(file: $0, project: p) })
    }

    /// "intake/controls.defaults.yaml intent_threshold 0.85 → 0.8", the first part people read.
    public var headline: String {
        guard let first = reaching.first ?? parts.first else { return "no change" }
        let more = reaching.count > 1 ? " (+\(reaching.count - 1) more)" : ""
        return "\(first.place) · \(first.line)\(more)"
    }
}

// MARK: - Parts per file kind

public enum ImpactParts {
    /// LAB-2788: `ship/` (the Path, its approvals, connectors and canary feeds) and `triggers.yaml` decide when and where
    /// a package goes or a run starts, never what a trial story does: quiet. Before, they were "a file the planner does
    /// not map", so recording an approval made every real pass stale and held the very promotion it approved.
    static let quietPrefixes = ["evals/", "train/", "docs/", ".oneroof/", "conformance/", "emulator-state/", "ship/"]
    static let quietFiles: Set<String> = ["trials/suites.yaml", "trials/suites.yml", "trials/suites.json", "trials/rig.layout.json", "REFERENCE.md",
                                          "README.md", "data/MANIFEST.yaml", "triggers.yaml", "triggers.yml", "triggers.json"]
    /// Files every run reads in full: a change reaches every scenario.
    static let everythingStems: Set<String> = ["models", "system", "trials/rig"]

    /// Trials T0m: the eval item ids the project's stories send as follow-ups (`given:` items with `request: {eval: id}`).
    static func evalItemsSent(_ p: SystemProject) -> Set<String> {
        var out = Set<String>()
        for (rel, v) in p.files where TrialsLayout.storyLayout(rel) != nil {
            for item in v["given"]?.array ?? [] { if let id = item["request"]?["eval"]?.string { out.insert(id) } }
        }
        return out
    }

    /// Which kind of file this is, for the parts it holds.
    static func isQuiet(_ f: String) -> Bool {
        quietFiles.contains(f) || quietPrefixes.contains(where: f.hasPrefix) || f.hasSuffix(".md") || f.hasSuffix(".layout.json")
            || f.hasSuffix(".notes.json") || f.hasPrefix(".") || f.contains("/.oneroof/")
    }

    /// The parts one changed file holds, comparing its two versions.
    public static func parts(file f: String, before b: SystemProject, after a: SystemProject) -> [ImpactPart] {
        let bv = b.files[f], av = a.files[f]
        let stem = (f as NSString).deletingPathExtension
        // Trials T0m: an eval item a story's follow-up sends (`request: {eval: <id>}`) is read by a trial run; the rest of
        // evals/ stays quiet.
        if f.hasPrefix("evals/items/"), f.hasSuffix(".jsonl") {
            let used = evalItemsSent(a).union(evalItemsSent(b))
            func items(_ v: JSONValue?) -> [String: JSONValue] {
                Dictionary((v?.array ?? []).compactMap { x in x["id"]?.string.map { ($0, x) } }, uniquingKeysWith: { x, _ in x })
            }
            let was = items(bv), now = items(av)
            let changed = Set(was.keys).union(now.keys).filter { was[$0] != now[$0] && used.contains($0) }.sorted()
            if !changed.isEmpty {
                return [ImpactPart(kind: .sample, file: f, name: "eval item" + (changed.count == 1 ? " " : "s ") + changed.joined(separator: ", "),
                                   before: bv.map(short), after: av.map(short), samples: changed.map { "eval:" + $0 })]
            }
        }
        if isQuiet(f) { return [ImpactPart(kind: .quiet, file: f, name: f, before: nil, after: nil)] }
        if everythingStems.contains(stem) || f.hasPrefix("data/register/") && !f.hasSuffix("reviewers.json") {
            return [ImpactPart(kind: .everything, file: f, name: "the whole file", before: bv.map(short), after: av.map(short))].withFields(f, bv, av, kind: .everything)
        }
        if f.hasPrefix("intake/") { return contract(f, bv, av, after: a) }
        if f.hasPrefix("recipes/") { return recipe(f, bv, av, before: b, after: a) }
        if f.hasPrefix("agents/") { return agent(id: av?["id"]?.string ?? bv?["id"]?.string ?? SystemProject.stem(f), file: f, bv, av, project: a) }
        if f.hasPrefix("data/recordings/") {
            let parts = f.split(separator: "/").map(String.init)
            let agentId = parts.count > 3 ? parts[2] : SystemProject.stem(f)
            return [ImpactPart(kind: .agentSlot, file: f, name: "\(agentId) recordings", before: bv.map { "\($0.array.count) recordings" },
                               after: av.map { "\($0.array.count) recordings" }, seeds: plays(agentId, a))]
        }
        if f.hasPrefix("data/requests/") {
            let id = av?["id"]?.string ?? bv?["id"]?.string ?? SystemProject.stem(f)
            return [ImpactPart(kind: .sample, file: f, name: "sample \(id)", before: bv.map(short), after: av.map(short), samples: [id])]
        }
        if f.hasPrefix("package/") { return package(f, bv, av, project: a) }
        if TrialsLayout.of(a).castStem == stem || stem == "trials/cast" || stem == "scenarios/cast" { return cast(f, bv, av, project: a) }
        if ["team.yaml", "team/team.yaml", "data/register/reviewers.json"].contains(f) {
            return [ImpactPart(kind: .people, file: f, name: "the people", before: bv.map(short), after: av.map(short), seeds: gates(a, plays: nil))]
        }
        if TrialsLayout.storyLayout(f) != nil {
            let id = av?["id"]?.string ?? bv?["id"]?.string ?? SystemProject.stem(f)
            return [ImpactPart(kind: .scenario, file: f, name: "story \(id)", before: bv == nil ? nil : "written", after: av == nil ? nil : "rewritten", scenarios: [id])]
        }
        if f.hasPrefix(Baselines.folder + "/") || f.hasPrefix(Baselines.legacyFolder + "/") {
            let id = SystemProject.stem(f)
            return [ImpactPart(kind: .scenario, file: f, name: "\(id)'s baseline", before: bv == nil ? nil : "accepted", after: av == nil ? nil : "re-accepted", scenarios: [id])]
        }
        // Unknown is never "nothing" (lane B's rule, kept).
        return [ImpactPart(kind: .everything, file: f, name: "a file the planner does not map", before: bv.map(short), after: av.map(short))]
    }

    /// Every part of a file, when only its name is known.
    public static func whole(file f: String, project p: SystemProject) -> [ImpactPart] {
        var empty = p
        empty.files[f] = nil
        var parts = Self.parts(file: f, before: empty, after: p)
        if f.hasPrefix("recipes/"), let id = recipeId(f, p), !parts.isEmpty {
            // A whole recipe file: the walk starts at every block of it.
            parts = [ImpactPart(kind: .recipe, file: f, name: id, before: "?", after: "changed", seeds: recipeBlocks(id, p))]
        }
        return parts
    }

    // MARK: Contract (intake/*)

    static func contract(_ f: String, _ bv: JSONValue?, _ av: JSONValue?, after a: SystemProject) -> [ImpactPart] {
        let stem = SystemProject.stem(f)
        var out: [ImpactPart] = []
        for d in JSONFieldDiff.fields(bv ?? .object([:]), av ?? .object([:])) {
            let (seeds, useCases, everything, quiet) = contractTarget(stem, d.path, d, after: a)
            let kind: ImpactPart.Kind = quiet ? .quiet : everything ? .everything : .contract
            out.append(ImpactPart(kind: kind, file: f, name: d.path, before: d.before, after: d.after, seeds: seeds, useCases: useCases))
        }
        return out.isEmpty ? [ImpactPart(kind: .contract, file: f, name: stem, before: bv.map(short), after: av.map(short), seeds: intakeAll)] : out
    }

    static let intakeAll = ["intake.schema", "intake.input_gate", "intake.intent_scoring", "intake.refinement", "intake.allowed", "intake.decision"]

    /// The intake step that reads a contract key, and the use cases whose routing it changes.
    static func contractTarget(_ stem: String, _ path: String, _ d: JSONFieldDiff, after a: SystemProject) -> (seeds: [String], useCases: [String], everything: Bool, quiet: Bool) {
        let top = String(path.split(whereSeparator: { $0 == "." || $0 == "[" }).first ?? "")
        let ucInPath = JSONFieldDiff.key(in: path, after: top)
        switch (stem, top) {
        case (_, "note"), (_, "notes"), (_, "description"), (_, "comment"): return ([], [], false, true)
        case ("controls.defaults", "intent_threshold"), ("contract", "threshold"), ("intents", "threshold"): return (["intake.intent_scoring"], [], false, false)
        case ("controls.defaults", "restricted_threshold"), ("intents", "restricted_threshold"): return (["intake.intent_scoring", "intake.allowed"], [], false, false)
        case ("controls.defaults", "llm_refinement"): return (["intake.refinement"], [], false, false)
        case ("controls.defaults", "kill_switch"): return (["intake.allowed"], [], false, false)
        case ("controls.defaults", "use_cases"), ("controls.defaults", "data_classes"):
            return (["intake.allowed"], ucInPath.map { [$0] } ?? [], false, false)
        case ("intents", _), ("contract", "intents"), ("rules", _): return (["intake.intent_scoring"], [], false, false)
        case ("restrictions", _): return (["intake.allowed"], [], false, false)
        case ("input_gate", _): return (["intake.input_gate"], [], false, false)
        case ("use_cases", _), ("contract", "use_cases"):
            // A use case's routing: the decision for that use case, and the recipe it routes to.
            let ids = ucInPath.map { [$0] } ?? []
            let recipes = ids.compactMap { uc in a.useCases.first { $0["id"]?.string == uc }?["recipe"]?.string }
            return (["intake.decision"] + recipes.flatMap { recipeEntry($0, a) }, ids, ids.isEmpty, false)
        default:
            // budgets, approval limits, allowed models, anything new: every scenario (never "nothing").
            return ([], [], true, false)
        }
    }

    // MARK: Recipes (F9's GraphDiff)

    static func recipe(_ f: String, _ bv: JSONValue?, _ av: JSONValue?, before b: SystemProject, after a: SystemProject) -> [ImpactPart] {
        let id = recipeId(f, a) ?? recipeId(f, b) ?? SystemProject.stem(f)
        let codec = RecipeCodec()
        func graph(_ v: JSONValue?) -> Graph? {
            guard let v, let d = try? JSONSerialization.data(withJSONObject: v.any) else { return nil }
            return try? codec.graph(from: d)
        }
        let old = graph(bv), new = graph(av)
        let ns = { (blk: String) in SystemMap.id(recipe: id, block: blk) }
        guard let o = old ?? (av != nil ? Graph() : nil), let n = new ?? (bv != nil ? Graph() : nil) else {
            return [ImpactPart(kind: .recipe, file: f, name: id, before: bv.map(short), after: av.map(short), seeds: recipeBlocks(id, a))]
        }
        if old == nil || new == nil {
            // A recipe added or removed: everything it holds (and whoever ran it).
            let blocks = (new ?? old)!.blocks.map { ns($0.id) }
            return [ImpactPart(kind: .recipe, file: f, name: id, before: old == nil ? nil : "\(o.blocks.count) blocks", after: new == nil ? nil : "\(n.blocks.count) blocks",
                               seeds: blocks, useCases: [(new ?? old)!.settings["use_case"]?.string].compactMap { $0 })]
        }
        let d = GraphDiff(from: o, to: n)
        var out: [ImpactPart] = []
        for blk in d.changedBlocks {
            let typeChange = blk.fields.contains { $0.name.hasPrefix("inputs") || $0.name.hasPrefix("takes") }
            out.append(ImpactPart(kind: .recipeBlock, file: f, name: ns(blk.id), before: blk.fields.compactMap { f in f.before.map { "\(f.name): \($0)" } }.joined(separator: "; "),
                                  after: blk.fields.compactMap { f in f.after.map { "\(f.name): \($0)" } }.joined(separator: "; "),
                                  seeds: [ns(blk.id)], upstream: typeChange ? [ns(blk.id)] : []))
        }
        for blk in d.addedBlocks {
            // A new block: where the work comes from (its upstream blocks) now leads somewhere else.
            let ups = n.wires.filter { $0.to.block == blk.id }.map { ns($0.from.block) }
            out.append(ImpactPart(kind: .recipeBlock, file: f, name: ns(blk.id), before: nil, after: blk.label, seeds: [ns(blk.id)] + ups))
        }
        for blk in d.removedBlocks {
            // Gone: every scenario that passed it, and the blocks that fed it.
            let ups = o.wires.filter { $0.to.block == blk.id }.map { ns($0.from.block) }
            out.append(ImpactPart(kind: .recipeBlock, file: f, name: ns(blk.id), before: blk.label, after: nil, seeds: [ns(blk.id)] + ups))
        }
        for w in d.addedWires { out.append(ImpactPart(kind: .recipeWire, file: f, name: ns(w.id), before: nil, after: "\(w.from.block) → \(w.to.block)", seeds: [ns(w.from.block)])) }
        for w in d.removedWires { out.append(ImpactPart(kind: .recipeWire, file: f, name: ns(w.id), before: "\(w.from.block) → \(w.to.block)", after: nil, seeds: [ns(w.from.block)])) }
        for w in d.changedWires {
            let before = w.condition?.beforeText ?? "\(w.before.from.block) → \(w.before.to.block)"
            let after = w.condition?.afterText ?? "\(w.after.from.block) → \(w.after.to.block)"
            out.append(ImpactPart(kind: .recipeWire, file: f, name: ns(w.id), before: before, after: after,
                                  seeds: Array(Set([ns(w.before.from.block), ns(w.after.from.block)])).sorted()))
        }
        for fr in d.changedFrames + d.addedFrames.map({ GraphDiff.FrameChange(id: $0.id, addedMembers: $0.members, removedMembers: [], fields: []) }) {
            // Frames are how the canvas groups blocks: a zone (data class) matters to a run, a pattern frame does not.
            let zone = n.frame(fr.id)?.kind == .zone || o.frame(fr.id)?.kind == .zone
            out.append(ImpactPart(kind: zone ? .recipeBlock : .quiet, file: f, name: "\(id) frame \(fr.id)", before: nil, after: "changed",
                                  seeds: zone ? (n.frame(fr.id)?.members ?? []).map(ns) : []))
        }
        for s in d.settings {
            // Settings no block shows (format, version, budget, roles nobody plays): the whole recipe.
            let quiet = ["name", "lead", "notes", "description", "rehearse"].contains(s.name)
            out.append(ImpactPart(kind: quiet ? .quiet : .recipe, file: f, name: "\(id) \(s.name)", before: s.before, after: s.after,
                                  seeds: quiet ? [] : n.blocks.map { ns($0.id) }))
        }
        if out.isEmpty {
            // The file differs where the graph does not look (an unmodelled key): every block, to be safe.
            out.append(ImpactPart(kind: .recipe, file: f, name: id, before: "file", after: "edited", seeds: n.blocks.map { ns($0.id) }))
        }
        return out
    }

    static func recipeId(_ f: String, _ p: SystemProject) -> String? {
        guard let v = p.files[f] else { return nil }
        return v["recipe"]?.string ?? v["id"]?.string ?? SystemProject.stem(f)
    }

    static func recipeGraph(_ id: String, _ p: SystemProject) -> Graph? {
        for (path, v) in p.folder("recipes") where !path.hasSuffix(".layout.json") && !path.hasSuffix(".notes.json") {
            guard (v["recipe"]?.string ?? v["id"]?.string ?? SystemProject.stem(path)) == id,
                  let d = try? JSONSerialization.data(withJSONObject: v.any) else { continue }
            return try? RecipeCodec().graph(from: d)
        }
        return nil
    }

    static func recipeBlocks(_ id: String, _ p: SystemProject) -> [String] {
        (recipeGraph(id, p)?.blocks ?? []).map { SystemMap.id(recipe: id, block: $0.id) }
    }

    static func recipeEntry(_ id: String, _ p: SystemProject) -> [String] {
        guard let g = recipeGraph(id, p), let e = RuntimeCaseSource.entry(g) else { return [] }
        return [SystemMap.id(recipe: id, block: e)]
    }

    // MARK: Agents (slots)

    static func agent(id: String, file f: String, _ bv: JSONValue?, _ av: JSONValue?, project a: SystemProject) -> [ImpactPart] {
        let seeds = plays(id, a)
        var out: [ImpactPart] = []
        for d in JSONFieldDiff.fields(bv ?? .object([:]), av ?? .object([:])) {
            let quiet = ["notes", "note", "description", "status", "tools_context", "exam"].contains(where: { d.path == $0 || d.path.hasPrefix($0 + ".") || d.path.hasPrefix($0 + "[") })
            let ports = d.path.hasPrefix("ports")
            out.append(ImpactPart(kind: quiet ? .quiet : .agentSlot, file: f, name: "\(id).\(d.path)", before: d.before, after: d.after,
                                  seeds: quiet ? [] : seeds, upstream: ports ? seeds : []))
        }
        return out.isEmpty ? [ImpactPart(kind: .agentSlot, file: f, name: id, before: bv.map(short), after: av.map(short), seeds: seeds)] : out
    }

    /// The map ids an agent plays: the rig's `plays` (T2a), else every recipe block whose role names the agent.
    static func plays(_ agent: String, _ p: SystemProject) -> [String] {
        let fromRig = Rig.pull(p).places.modelSlots.filter { $0.agent == agent }.flatMap(\.plays)
        if !fromRig.isEmpty { return Array(Set(fromRig)).sorted() }
        var out: [String] = []
        for (path, v) in p.folder("recipes") where !path.hasSuffix(".layout.json") && !path.hasSuffix(".notes.json") {
            guard let d = try? JSONSerialization.data(withJSONObject: v.any), let g = try? RecipeCodec().graph(from: d) else { continue }
            let rid = g.settings["recipe"]?.string ?? SystemProject.stem(path)
            for b in g.blocks where b.typeRef?.agent == agent || b.typeRef?.name == agent { out.append(SystemMap.id(recipe: rid, block: b.id)) }
        }
        if agent == "intent-refiner" { out.append("intake.refinement") }
        return out.sorted()
    }

    // MARK: Package pins

    static func package(_ f: String, _ bv: JSONValue?, _ av: JSONValue?, project a: SystemProject) -> [ImpactPart] {
        var out: [ImpactPart] = []
        let slots = Rig.pull(a).places.modelSlots
        for d in JSONFieldDiff.fields(bv ?? .object([:]), av ?? .object([:])) {
            if d.path.hasPrefix("models.") || d.path.hasPrefix("models[") {
                // Model ids may hold dots (`qwen3-1.7b-class`): everything after `models.` is the id.
                let model = d.path.hasPrefix("models.") ? String(d.path.dropFirst(7)) : (JSONFieldDiff.key(in: d.path, after: "models") ?? "")
                let seeds = slots.filter { $0.model == model }.flatMap(\.plays)
                out.append(ImpactPart(kind: .packagePin, file: f, name: d.path, before: d.before, after: d.after, seeds: Array(Set(seeds)).sorted()))
            } else if d.path.hasPrefix("evals") || d.path.hasPrefix("install") || ["customer", "notes", "name", "version"].contains(d.path) {
                // The Ship gate's bars, the install steps, the label: nothing an all-mock run reads.
                out.append(ImpactPart(kind: .quiet, file: f, name: d.path, before: d.before, after: d.after))
            } else {
                out.append(ImpactPart(kind: .everything, file: f, name: d.path, before: d.before, after: d.after))
            }
        }
        return out
    }

    // MARK: Cast rules

    static func cast(_ f: String, _ bv: JSONValue?, _ av: JSONValue?, project a: SystemProject) -> [ImpactPart] {
        func people(_ v: JSONValue?) -> [String: JSONValue] {
            Dictionary((v?["people"]?.array ?? []).compactMap { p in p["who"]?.string.map { ($0, p) } }, uniquingKeysWith: { x, _ in x })
        }
        let b = people(bv), n = people(av)
        var out: [ImpactPart] = []
        for who in Set(b.keys).union(n.keys).sorted() where b[who] != n[who] {
            let playsList = (n[who] ?? b[who])?["plays"]?.strings
            let rules = { (p: JSONValue?) in p.map { "\($0["rules"]?.array.count ?? 0) rule(s)" } }
            out.append(ImpactPart(kind: .castRule, file: f, name: who, before: rules(b[who]), after: rules(n[who]), seeds: gates(a, plays: playsList)))
        }
        // The file's other keys (defaults, timing for everyone): every gate.
        var bo = bv?.object ?? [:], no = av?.object ?? [:]
        bo["people"] = nil; no["people"] = nil
        if bo != no { out.append(ImpactPart(kind: .castRule, file: f, name: "cast defaults", before: "set", after: "changed", seeds: gates(a, plays: nil))) }
        return out
    }

    /// Every gate block on the map (`<recipe>/<gate>`) a person who plays these gates answers (nil = every gate), plus
    /// the intake's person.
    static func gates(_ p: SystemProject, plays: [String]?) -> [String] {
        var out: [String] = [SystemMap.person]
        for (path, v) in p.folder("recipes") where !path.hasSuffix(".layout.json") && !path.hasSuffix(".notes.json") {
            let rid = v["recipe"]?.string ?? v["id"]?.string ?? SystemProject.stem(path)
            for g in v["gates"]?.array ?? [] {
                guard let gid = g["id"]?.string else { continue }
                if plays == nil || plays!.contains(gid) { out.append(SystemMap.id(recipe: rid, block: gid)) }
            }
        }
        return out
    }

    static func short(_ v: JSONValue) -> String {
        switch v {
        case .string(let s): return s.count > 60 ? String(s.prefix(57)) + "…" : s
        case .number(let n): return JSONFieldDiff.num(n)
        case .bool(let b): return b ? "true" : "false"
        case .null: return "null"
        case .array(let a): return "\(a.count) item(s)"
        case .object(let o): return "\(o.count) key(s)"
        }
    }
}

private extension Array where Element == ImpactPart {
    /// An "everything" file still lists what changed in it (for the change card), all as `.everything`.
    func withFields(_ f: String, _ bv: JSONValue?, _ av: JSONValue?, kind: ImpactPart.Kind) -> [ImpactPart] {
        let fields = JSONFieldDiff.fields(bv ?? .object([:]), av ?? .object([:]))
        if fields.isEmpty || fields.count > 12 { return self }
        return fields.map { ImpactPart(kind: kind, file: f, name: $0.path, before: $0.before, after: $0.after) }
    }
}

// MARK: - Field diff of two parsed files

/// Two JSON values compared leaf by leaf. Objects by key; arrays of objects that all carry an `id` (or `who`, `name`)
/// by that key, so a reordered list is not a change and an intent's threshold reads `intents[reg_change_assess].threshold`.
public struct JSONFieldDiff: Equatable, Sendable {
    public var path: String
    public var before: String?
    public var after: String?

    public static func fields(_ a: JSONValue, _ b: JSONValue, limit: Int = 200) -> [JSONFieldDiff] {
        var out: [JSONFieldDiff] = []
        walk(a, b, "", &out, limit)
        return out
    }

    static func walk(_ a: JSONValue?, _ b: JSONValue?, _ path: String, _ out: inout [JSONFieldDiff], _ limit: Int) {
        guard out.count < limit, a != b else { return }
        switch (a, b) {
        case (.object(let x)?, .object(let y)?):
            for k in Set(x.keys).union(y.keys).sorted() { walk(x[k], y[k], path.isEmpty ? k : "\(path).\(k)", &out, limit) }
        case (.array(let x)?, .array(let y)?):
            if let kx = keyed(x), let ky = keyed(y) {
                for k in Set(kx.keys).union(ky.keys).sorted() { walk(kx[k], ky[k], "\(path)[\(k)]", &out, limit) }
            } else if x.count == y.count, x.allSatisfy(isLeaf), y.allSatisfy(isLeaf) {
                out.append(JSONFieldDiff(path: path, before: show(.array(x)), after: show(.array(y))))
            } else if x.count == y.count {
                for i in x.indices { walk(x[i], y[i], "\(path)[\(i)]", &out, limit) }
            } else {
                out.append(JSONFieldDiff(path: path, before: show(.array(x)), after: show(.array(y))))
            }
        default:
            out.append(JSONFieldDiff(path: path.isEmpty ? "(file)" : path, before: a.map(show), after: b.map(show)))
        }
    }

    static func isLeaf(_ v: JSONValue) -> Bool { if case .object = v { return false }; if case .array = v { return false }; return true }

    static func keyed(_ a: [JSONValue]) -> [String: JSONValue]? {
        guard !a.isEmpty else { return [:] }
        for key in ["id", "who", "name"] {
            let ks = a.compactMap { $0[key]?.string }
            if ks.count == a.count, Set(ks).count == ks.count { return Dictionary(uniqueKeysWithValues: zip(ks, a)) }
        }
        return nil
    }

    static func show(_ v: JSONValue) -> String {
        switch v {
        case .string(let s): return s.count > 60 ? String(s.prefix(57)) + "…" : s
        case .number(let n): return num(n)
        case .bool(let b): return b ? "true" : "false"
        case .null: return "null"
        case .array(let a): return a.allSatisfy(isLeaf) && a.count <= 6 ? "[" + a.map(show).joined(separator: ", ") + "]" : "\(a.count) item(s)"
        case .object(let o): return "\(o.count) key(s)"
        }
    }

    /// 0.85, 0.8, 25000 (no trailing zeros, no exponent).
    public static func num(_ n: Double) -> String {
        if n == n.rounded(), abs(n) < 1e15 { return String(Int(n)) }
        var s = String(format: "%.6f", n)
        while s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        return s
    }

    /// The key right after `top` in a path: `use_cases.vendor_payments` → vendor_payments, `models[claude].x` → claude.
    public static func key(in path: String, after top: String) -> String? {
        guard path.hasPrefix(top), path.count > top.count else { return nil }
        var rest = path.dropFirst(top.count)
        if rest.first == "." { rest = rest.dropFirst(); return rest.split(separator: ".").first.map { String($0.split(separator: "[").first ?? $0) } }
        if rest.first == "[" { return rest.dropFirst().split(separator: "]").first.map(String.init) }
        return nil
    }
}

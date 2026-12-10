import Foundation

// LAB-2554 · SCN-H3a · What the cross-place checks read (design reference § 22.7.2). Places talk through files (§ 13.1),
// so X1–X10 read the files every place writes, once, and check what holds *between* them. `CrossPlaceFacts` is that
// read: every exchanged file parsed (or why it would not parse), plus the views the checks need (recipes, agents,
// intake, scenarios, cast, the register, recordings). It rides on F2's `CheckContext` (`crossPlace`), so an X-check is
// an ordinary `CanvasCheck` whose `runProject` reads it: one context, one problem shape, one CLI.
//
// It reads only the files places exchange (and `data/requests`, `data/register/reviewers.json`, and the recordings the
// scenarios reach), never the dockets or documents, so `roof trials check` stays well inside its 50 ms (§ 22.17 H3).

public struct CrossPlaceFacts: Sendable {
    /// One recipe file.
    public struct Recipe: Sendable {
        public var file: String
        public var id: String
        public var json: JSONValue
        public var useCase: String? { json["use_case"]?.string }
        /// LAB-2799: further use cases the recipe serves (`use_cases`), beside its `use_case`.
        public var useCases: [String] { json["use_cases"]?.strings ?? [] }
        /// Does the recipe serve `uc` (its `use_case` or one of its `use_cases`)?
        public func serves(_ uc: String) -> Bool { useCase == uc || useCases.contains(uc) }
        public var stages: [JSONValue] { json["stages"]?.array ?? [] }
        public var gates: [JSONValue] { json["gates"]?.array ?? [] }
        public var transitions: [JSONValue] { json["transitions"]?.array ?? [] }
        /// `roles.<r>` (format 3 roles map; a v1 roles list by `role`/`id`).
        public func role(_ r: String) -> JSONValue? {
            if case .object(let m)? = json["roles"] { return m[r] }
            return json["roles"]?.array.first { ($0["role"]?.string ?? $0["id"]?.string) == r }
        }
        /// Every role name.
        public var roleNames: [String] {
            if case .object(let m)? = json["roles"] { return m.keys.sorted() }
            return json["roles"]?.array.compactMap { $0["role"]?.string ?? $0["id"]?.string } ?? []
        }
        public func stageRole(_ s: JSONValue) -> String? { s["role"]?.string ?? s["id"]?.string }
        public func agent(of s: JSONValue) -> String? { stageRole(s).flatMap { role($0)?["agent"]?.string } }
        /// Block names a scenario may use for this recipe: stage ids, role names, gate ids, and (LAB-2683) request and
        /// write block ids.
        public var blockNames: Set<String> {
            Set(stages.compactMap { $0["id"]?.string } + roleNames + gates.compactMap { $0["id"]?.string }
                + ((json["requests"]?.array ?? []) + (json["writes"]?.array ?? [])).compactMap { $0["id"]?.string })
        }
        /// Wire ids: transition ids (`from>to` when the file names none) and gate answers (`<gate>.on_<answer>`).
        public var wireIds: Set<String> {
            var out = Set(transitions.compactMap { t in t["id"]?.string ?? t["from"]?.string.flatMap { f in t["to"]?.string.map { f + ">" + $0 } } })
            for g in gates { for a in g["answers"]?.array.compactMap(\.string) ?? [] { out.insert("\(g["id"]?.string ?? "").on_\(a)") } }
            // Trials T0h: a gate with a timeout fires `<gate>.timeout`, and a reminding one hands over by `<gate>.deputy`.
            for g in gates where g["timeout"]?["after"] != nil {
                let id = g["id"]?.string ?? ""
                out.insert("\(id).timeout")
                if (g["timeout"]?["then"]?.string ?? "remind") == "remind" { out.insert("\(id).deputy") }
            }
            return out
        }
    }

    /// One recordings file (`data/recordings/<role>.jsonl`), read only as far as the checks need.
    public struct RecordingFile: Sendable {
        /// `docket`: keyed by the content of the docket pair a role wrote about (LAB-2646, the warrant writer).
        /// `task`: a task-typed model block's (LAB-3004), keyed by the content of `task · block · the request's text`;
        /// `input_ref.request` names the sample each line was recorded for.
        public enum Keying: String, Sendable { case request, document, docket, task, other, empty }
        public var file: String
        public var exists: Bool
        public var lines: Int
        public var keying: Keying
        /// For request-keyed files: the request ids; for document-keyed: the document ids; for docket-keyed: the dockets.
        public var refs: Set<String>
    }

    public var root: String
    /// Every exchanged file: relative path → its value, or why it would not parse.
    public var parsed: [String: Result<JSONValue, ParseFailure>]
    public var recipes: [Recipe]
    /// Agent id → (file, value).
    public var agents: [String: (file: String, json: JSONValue)]
    public var intents: [JSONValue]
    public var useCases: [JSONValue]
    public var restrictions: [JSONValue]
    /// Every scenario, `extends` resolved, and the files that would not load.
    public var scenarios: ScenarioCodec.Loaded
    /// Scenario id → its file.
    public var scenarioFiles: [ScenarioID: String]
    /// `trials/cast.yaml` (old layout: `scenarios/cast.yaml`) as written (nil when the project has none).
    public var cast: JSONValue?
    public var castFile: String?
    /// `trials/suites.yaml` (old layout: `scenarios/suite.yaml`) as written.
    public var suite: JSONValue?
    public var suiteFile: String?
    /// Where the stories were read from, and whether an old `scenarios/` folder sits next to `trials/` (ignored).
    public var layout: TrialsLayout = .trials
    public var ignoredLegacyFolder = false
    /// The register's reviewers (`data/register/reviewers.json`).
    public var reviewers: [JSONValue]
    /// Sample requests by id (`data/requests/<id>.json`).
    public var requests: [String: JSONValue]
    /// `evals/sets/<id>`: id → (file, value).
    public var evalSets: [String: (file: String, json: JSONValue)]
    /// The schemas X9 checks against (nil = none found; X9 says so).
    public var schemas: SchemaStore?
    /// Every agent's recordings file (`emulator.mock`), read once.
    public var recordingFiles: [String: RecordingFile] = [:]

    public struct ParseFailure: Error, Sendable, Equatable { public var message: String }

    public var recipesById: [String: Recipe] { Dictionary(recipes.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }) }
    public var intentIds: Set<String> { Set(intents.compactMap { $0["id"]?.string }) }
    public var useCaseIds: Set<String> { Set(useCases.compactMap { $0["id"]?.string }) }

    /// Everyone a scenario or a cast may name: the team's people, else the register's reviewers.
    public func people(_ team: TeamRegistry?) -> Set<String> {
        if let t = team { return Set(t.people.map(\.id)) }
        return Set(reviewers.compactMap { $0["id"]?.string })
    }
    /// Every review queue slug (team people's queues and the register's).
    public func queues(_ team: TeamRegistry?) -> Set<String> {
        Set((team?.people.compactMap(\.queue) ?? []) + reviewers.compactMap { $0["queue_slug"]?.string })
    }

    // MARK: Reading

    /// Folders whose files places exchange (one level deep); plus the project's top-level files.
    public static let exchangedFolders = ["recipes", "agents", "intake", "trials", "trials/scenarios", "trials/faults", "scenarios", "evals/sets", "evals/items", "package", "team", "ship", "train", "train/jobs"]

    /// The exchanged files of a project, sorted (hidden files and folders left out: `.baseline`, `.oneroof`).
    /// Trials T3g (LAB-2716): read with `readdir`, whose entry type says "regular file" without a `stat` per file (the
    /// FileManager listing plus a `fileExists` per file was 20 ms of the cross-place checks' 50 ms on Acme's 45 stories).
    /// A link or an entry of unknown type is still followed with `fileExists`, as before.
    public static func exchangedFiles(_ root: String) -> [String] {
        let fm = FileManager.default
        func list(_ dir: String) -> [String] {
            let full = dir.isEmpty ? root : (root as NSString).appendingPathComponent(dir)
            guard let d = opendir(full) else { return [] }
            defer { closedir(d) }
            var out: [String] = []
            while let e = readdir(d) {
                let type = e.pointee.d_type
                let n = withUnsafeBytes(of: e.pointee.d_name) { raw in
                    String(decoding: raw.prefix(Int(e.pointee.d_namlen)), as: UTF8.self)
                }
                guard !n.hasPrefix("."), ["json", "jsonl", "yaml", "yml"].contains((n as NSString).pathExtension.lowercased()) else { continue }
                var isFile = type == DT_REG
                if type == DT_LNK || type == DT_UNKNOWN {
                    var isDir: ObjCBool = false
                    isFile = fm.fileExists(atPath: (full as NSString).appendingPathComponent(n), isDirectory: &isDir) && !isDir.boolValue
                }
                if isFile { out.append(dir.isEmpty ? n : dir + "/" + n) }
            }
            return out
        }
        return (list("") + exchangedFolders.flatMap(list)).sorted()
    }

    /// Each file parsed, concurrently; a file that vanished between listing and reading is left out.
    static func parseAll(_ root: String, _ rels: [String]) -> [String: Result<JSONValue, ParseFailure>] {
        final class Box: @unchecked Sendable { var out: [Result<JSONValue, ParseFailure>?]; let lock = NSLock(); init(_ n: Int) { out = Array(repeating: nil, count: n) } }
        let box = Box(rels.count)
        DispatchQueue.concurrentPerform(iterations: rels.count) { i in
            let r = parse(root, rels[i])
            box.lock.lock(); box.out[i] = r; box.lock.unlock()
        }
        var out: [String: Result<JSONValue, ParseFailure>] = [:]
        for (i, rel) in rels.enumerated() { if let r = box.out[i] { out[rel] = r } }
        return out
    }

    static func parse(_ root: String, _ rel: String) -> Result<JSONValue, ParseFailure>? {
        guard let d = FileManager.default.contents(atPath: (root as NSString).appendingPathComponent(rel)) else { return nil }
        let ext = (rel as NSString).pathExtension.lowercased()
        do {
            switch ext {
            case "json": return .success(try JSONValue(data: d))
            case "jsonl":
                var rows: [JSONValue] = []
                for (i, line) in String(decoding: d, as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: false).enumerated()
                where !line.trimmingCharacters(in: .whitespaces).isEmpty {
                    do { rows.append(try JSONValue(data: Data(line.utf8))) } catch { return .failure(ParseFailure(message: "line \(i + 1) is not JSON")) }
                }
                return .success(.array(rows))
            default: return .success(try ProjectYAML.parse(String(decoding: d, as: UTF8.self)))
            }
        } catch {
            let m = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            let why = (error as NSError).userInfo["NSDebugDescription"] as? String
            return .failure(ParseFailure(message: "not \(ext == "json" ? "JSON" : "YAML or JSON"): " + (why ?? m)))
        }
    }

    public static func load(project root: String, schemas: SchemaStore? = SchemaStore.shared) -> CrossPlaceFacts {
        // Files no schema describes and no check reads (intake/rules.json …) are not parsed. The rest are parsed in
        // parallel: the YAML subset parser is the cost (§ 22.17 H3: < 50 ms).
        let rels = exchangedFiles(root).filter { rel in schemas == nil || schemas?.schema(for: rel) != nil }
        let parsed = parseAll(root, rels)
        func value(_ rel: String) -> JSONValue? { if case .success(let v)? = parsed[rel] { return v }; return nil }
        func any(_ stem: String) -> (String, JSONValue)? {
            for e in ["yaml", "yml", "json"] { if let v = value("\(stem).\(e)") { return ("\(stem).\(e)", v) } }
            return nil
        }
        let stem = { (p: String) in ((p as NSString).lastPathComponent as NSString).deletingPathExtension }

        var recipes: [Recipe] = []
        for rel in ProjectCheck.recipeFiles(root) {
            guard let v = value(rel) else { continue }
            recipes.append(Recipe(file: rel, id: v["recipe"]?.string ?? v["id"]?.string ?? stem(rel), json: v))
        }
        var agents: [String: (String, JSONValue)] = [:]
        for rel in parsed.keys.sorted() where rel.hasPrefix("agents/") {
            guard let v = value(rel) else { continue }
            agents[v["id"]?.string ?? stem(rel)] = (rel, v)
        }
        var evalSets: [String: (String, JSONValue)] = [:]
        for rel in parsed.keys.sorted() where rel.hasPrefix("evals/sets/") {
            guard let v = value(rel) else { continue }
            evalSets[v["id"]?.string ?? stem(rel)] = (rel, v)
        }

        // Scenarios through H0's codec (extends, problems per file), on just the scenario files.
        var scenarioValues: [String: JSONValue] = [:], scenarioProblems: [String: String] = [:]
        for rel in parsed.keys where ScenarioCodec.isScenarioFile(rel) || rel.hasPrefix("trials/cast.") || rel.hasPrefix("scenarios/cast.") {
            switch parsed[rel]! { case .success(let v): scenarioValues[rel] = v; case .failure(let f): scenarioProblems[rel] = f.message }
        }
        let sp = SystemProject(root: root, system: .object([:]), files: scenarioValues, problems: scenarioProblems)
        let loaded = ScenarioCodec.load(sp)
        var scenarioFiles: [ScenarioID: String] = [:]
        for (rel, v) in scenarioValues where ScenarioCodec.isScenarioFile(rel) { if let id = v["id"]?.string { scenarioFiles[id] = rel } }

        var requests: [String: JSONValue] = [:]
        let reqDir = (root as NSString).appendingPathComponent("data/requests")
        for n in ((try? FileManager.default.contentsOfDirectory(atPath: reqDir)) ?? []) where n.hasSuffix(".json") {
            if let d = FileManager.default.contents(atPath: (reqDir as NSString).appendingPathComponent(n)), let v = try? JSONValue(data: d) {
                requests[v["id"]?.string ?? stem(n)] = v
            }
        }
        let reviewersFile = (root as NSString).appendingPathComponent("data/register/reviewers.json")
        let reviewersValue = FileManager.default.contents(atPath: reviewersFile).flatMap { try? JSONValue(data: $0) }
        let reviewers = reviewersValue?["reviewers"]?.array ?? reviewersValue?.array ?? []

        let layout = TrialsLayout.of(paths: Array(parsed.keys) + rels)
        let cast = any(layout.castStem), suite = any(layout.suitesStem)
        var facts = CrossPlaceFacts(root: root, parsed: parsed, recipes: recipes, agents: agents,
                               intents: value("intake/intents.json")?["intents"]?.array ?? [],
                               useCases: value("intake/use_cases.json")?["use_cases"]?.array ?? [],
                               restrictions: any("intake/restrictions")?.1["restrictions"]?.array ?? [],
                               scenarios: loaded, scenarioFiles: scenarioFiles, cast: cast?.1, castFile: cast?.0,
                               suite: suite?.1, suiteFile: suite?.0, layout: layout,
                               ignoredLegacyFolder: layout == .trials && rels.contains { $0.hasPrefix(TrialsLayout.legacyFolder + "/") },
                               reviewers: reviewers, requests: requests, evalSets: evalSets, schemas: schemas)
        for (_, a) in agents { if let m = a.1["emulator"]?["mock"]?.string, facts.recordingFiles[m] == nil { facts.recordingFiles[m] = facts.readRecordings(m) } }
        return facts
    }

    /// A recordings file (`emulator.mock`, relative to `data/`), read just far enough: lines, and the request or document
    /// ids it answers for when it is keyed that way.
    public func recordings(_ mock: String) -> RecordingFile { recordingFiles[mock] ?? readRecordings(mock) }

    func readRecordings(_ mock: String) -> RecordingFile {
        let rel = "data/" + mock
        guard let d = FileManager.default.contents(atPath: (root as NSString).appendingPathComponent(rel)) else {
            return RecordingFile(file: rel, exists: false, lines: 0, keying: .empty, refs: [])
        }
        let lines = String(decoding: d, as: UTF8.self).split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard let first = lines.first.flatMap({ try? JSONValue(data: Data($0.utf8)) }) else {
            return RecordingFile(file: rel, exists: true, lines: lines.count, keying: .empty, refs: [])
        }
        let ref = first["input_ref"]
        let keying: RecordingFile.Keying = ref?["task_type"] != nil ? .task : ref?["request"] != nil ? .request : ref?["document"] != nil ? .document
            : ref?["docket"] != nil ? .docket : .other
        guard keying != .other else { return RecordingFile(file: rel, exists: true, lines: lines.count, keying: .other, refs: []) }
        let field = keying == .task ? "request" : keying.rawValue
        let refs = Set(lines.compactMap { (try? JSONValue(data: Data($0.utf8)))?["input_ref"]?[field]?.string })
        return RecordingFile(file: rel, exists: true, lines: lines.count, keying: keying, refs: refs)
    }
}

public extension CheckContext {
    /// F2's context for a project plus the cross-place facts: what X1–X10 read.
    static func loadWithCrossPlace(project: String, place: Place = .factory, schemas: SchemaStore? = SchemaStore.shared) -> CheckContext {
        var ctx = load(project: project, place: place)
        ctx.crossPlace = CrossPlaceFacts.load(project: project, schemas: schemas)
        return ctx
    }

    /// The package's model pins (`package/manifest.yaml` `models:`), nil when the package has no `models:` section.
    var packageModelPins: [String: String]? {
        guard case .object(let o)? = package?["models"] else { return nil }
        return o.compactMapValues(\.string)
    }
}

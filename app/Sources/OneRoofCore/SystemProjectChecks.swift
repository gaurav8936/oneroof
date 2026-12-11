import Foundation
import CryptoKit

// LAB-2494 / LAB-2498 · checks for a system project (design reference § 5.2, § 5.7): the reference's manifest (every
// file listed, its hash, public or synthetic data only, the size budget), a validator per place over the project's
// own files, and copying a reference to a folder you can edit. Plain paths and JSON only: every `.yaml` file in a
// project written by One Roof is JSON syntax (valid YAML 1.2), so `JSONSerialization` reads the whole project.

/// One finding, in plain words: which file, and what is wrong (or fine).
public struct ProjectFinding: Equatable, Sendable {
    public var ok: Bool
    public var file: String
    public var message: String
    public init(ok: Bool, file: String, message: String) { self.ok = ok; self.file = file; self.message = message }
}

public enum SystemProjectChecks {
    /// The reference shipped with this version of One Roof.
    public static let referenceId = "acme-2015"
    /// A reference may not grow past this (design reference § 6.2).
    public static let sizeBudget = 10 * 1024 * 1024
    /// The only data classes a reference may hold (§ 5.7).
    public static let referenceClasses: Set<String> = ["public", "synthetic"]
    /// The files every system project has (§ 5.2).
    public static let requiredFiles = ["system.yaml", "intake/use_cases.json", "intake/intents.json", "intake/contract.json",
                                       "intake/restrictions.yaml", "intake/controls.defaults.yaml", "package/manifest.yaml"]

    /// Read a project file as JSON (a `.yaml` written in JSON syntax, `.json`); nil when missing or not JSON.
    public static func read(_ project: String, _ rel: String) -> JSONValue? {
        guard let d = FileManager.default.contents(atPath: (project as NSString).appendingPathComponent(rel)) else { return nil }
        return try? JSONValue(data: d)
    }

    /// The `.jsonl` lines of a project file, each parsed; lines that are not JSON are skipped.
    public static func readLines(_ project: String, _ rel: String) -> [JSONValue] {
        guard let d = FileManager.default.contents(atPath: (project as NSString).appendingPathComponent(rel)) else { return [] }
        return String(decoding: d, as: UTF8.self).split(separator: "\n").compactMap { try? JSONValue(data: Data($0.utf8)) }
    }

    static func sha256(_ d: Data) -> String { SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined() }

    // MARK: The reference manifest (§ 5.7)

    public struct ManifestReport: Equatable, Sendable {
        public var files: Int
        public var bytes: Int
        public var findings: [ProjectFinding]
        public var ok: Bool { findings.allSatisfy(\.ok) }
        public var problems: [ProjectFinding] { findings.filter { !$0.ok } }
    }

    /// Every file is in `data/MANIFEST.yaml` with its sha256 and a class of public or synthetic; nothing on disk is
    /// unlisted; the total stays under the budget.
    public static func checkManifest(_ project: String, classes: Set<String> = referenceClasses, budget: Int = sizeBudget) -> ManifestReport {
        let fm = FileManager.default
        guard let m = read(project, "data/MANIFEST.yaml") else {
            return ManifestReport(files: 0, bytes: 0, findings: [ProjectFinding(ok: false, file: "data/MANIFEST.yaml", message: "no manifest")])
        }
        var findings: [ProjectFinding] = []
        var listed = Set<String>(["data/MANIFEST.yaml"])
        var total = 0
        for f in m["files"]?.array ?? [] {
            guard let rel = f["path"]?.string else { findings.append(ProjectFinding(ok: false, file: "data/MANIFEST.yaml", message: "an entry has no path")); continue }
            listed.insert(rel)
            let cls = f["class"]?.string ?? ""
            if !classes.contains(cls) {
                findings.append(ProjectFinding(ok: false, file: rel, message: cls.isEmpty ? "no data class" : "data class \(cls) is not allowed in a reference"))
            }
            guard let d = fm.contents(atPath: (project as NSString).appendingPathComponent(rel)) else {
                findings.append(ProjectFinding(ok: false, file: rel, message: "listed but missing")); continue
            }
            total += d.count
            if let want = f["sha256"]?.string, want != sha256(d) {
                findings.append(ProjectFinding(ok: false, file: rel, message: "changed since the manifest was written (hash differs)"))
            }
            if (f["source"]?.string ?? "").isEmpty { findings.append(ProjectFinding(ok: false, file: rel, message: "no source")) }
        }
        let onDisk = allFiles(project)
        for rel in onDisk where !listed.contains(rel) {
            findings.append(ProjectFinding(ok: false, file: rel, message: "not in the manifest"))
        }
        if total > budget {
            findings.append(ProjectFinding(ok: false, file: "data/MANIFEST.yaml", message: "\(total) bytes is over the \(budget)-byte budget"))
        }
        if findings.isEmpty {
            findings.append(ProjectFinding(ok: true, file: "data/MANIFEST.yaml",
                                           message: "\(listed.count - 1) files, \(total) bytes, public or synthetic only"))
        }
        return ManifestReport(files: listed.count - 1, bytes: total, findings: findings)
    }

    /// Every regular file under the project, relative, hidden files and `emulator-state/` left out.
    public static func allFiles(_ project: String) -> [String] {
        let root = URL(fileURLWithPath: project).standardizedFileURL.resolvingSymlinksInPath()
        guard let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey],
                                                     options: [.skipsHiddenFiles]) else { return [] }
        var out: [String] = []
        for case let u as URL in e {
            guard (try? u.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
            let rel = String(u.standardizedFileURL.resolvingSymlinksInPath().path.dropFirst(root.path.count + 1))
            if rel.hasPrefix("emulator-state/") { continue }
            out.append(rel)
        }
        return out.sorted()
    }

    // MARK: Validators per place

    /// The project's shape: the required files exist and parse.
    public static func checkLayout(_ project: String) -> [ProjectFinding] {
        requiredFiles.map { rel in
            let path = (project as NSString).appendingPathComponent(rel)
            if !FileManager.default.fileExists(atPath: path) { return ProjectFinding(ok: false, file: rel, message: "missing") }
            return read(project, rel) == nil ? ProjectFinding(ok: false, file: rel, message: "not readable (JSON syntax expected)")
                                             : ProjectFinding(ok: true, file: rel, message: "present")
        }
    }

    /// Intake: the contract's own checks (IntakeContract.problems), and restrictions naming intents that exist.
    public static func checkIntake(_ project: String) -> [ProjectFinding] {
        var out: [ProjectFinding] = []
        let path = (project as NSString).appendingPathComponent("intake/contract.json")
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else {
            return [ProjectFinding(ok: false, file: "intake/contract.json", message: "missing")]
        }
        switch IntakeContract.parse(text) {
        case .failure(let e): out.append(ProjectFinding(ok: false, file: "intake/contract.json", message: e.message))
        case .success(let c):
            let p = c.problems
            out += p.map { ProjectFinding(ok: false, file: "intake/contract.json", message: $0) }
            let missed = c.tryExamples().filter { !$0.ok }
            if p.isEmpty {
                out.append(ProjectFinding(ok: true, file: "intake/contract.json",
                                          message: "\(c.useCases.count) use cases, \(c.intents.count) intents; \(missed.count) example(s) missed"))
            }
            let ids = Set(c.intents.map(\.id))
            for r in read(project, "intake/restrictions.yaml")?["restrictions"]?.array ?? [] {
                for i in r["intents"]?.array.compactMap(\.string) ?? [] where !ids.contains(i) {
                    out.append(ProjectFinding(ok: false, file: "intake/restrictions.yaml",
                                              message: "restriction \(r["id"]?.string ?? "?") names an intent that does not exist (\(i))"))
                }
                if !["person", "refuse"].contains(r["decision"]?.string ?? "") {
                    out.append(ProjectFinding(ok: false, file: "intake/restrictions.yaml",
                                              message: "restriction \(r["id"]?.string ?? "?"): decision must be person or refuse"))
                }
            }
        }
        // LAB-2799: a per-field class is one the controls know.
        for file in ["intake/intents.json", "intake/contract.json"] {
            for i in read(project, file)?["intents"]?.array ?? [] {
                for m in DataFields.problems(i["fields"], owner: "intent \(i["id"]?.string ?? "?")") { out.append(ProjectFinding(ok: false, file: file, message: m)) }
            }
        }
        if let ctl = read(project, "intake/controls.defaults.yaml") {
            let thr = ctl["intent_threshold"]?.double ?? 0, rthr = ctl["restricted_threshold"]?.double ?? 0
            if !(0.5...0.99).contains(thr) { out.append(ProjectFinding(ok: false, file: "intake/controls.defaults.yaml", message: "intent_threshold must be between 0.5 and 0.99")) }
            if rthr > thr { out.append(ProjectFinding(ok: false, file: "intake/controls.defaults.yaml", message: "restricted intents must count from a lower score than the others (controls only tighten)")) }
        }
        return out
    }

    /// Factory: each recipe's stages use declared roles; transitions and gates name stages that exist; a budget stops it.
    /// Runs in the project's own port-type scope (LAB-2798).
    public static func checkRecipes(_ project: String) -> [ProjectFinding] {
        ProjectTypes.scope(project: project).run { checkRecipesInScope(project) }
    }

    static func checkRecipesInScope(_ project: String) -> [ProjectFinding] {
        let dir = (project as NSString).appendingPathComponent("recipes")
        let files = ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).filter { $0.hasSuffix(".yaml") || $0.hasSuffix(".json") }.sorted()
        if files.isEmpty { return [ProjectFinding(ok: false, file: "recipes/", message: "no recipes")] }
        var out: [ProjectFinding] = []
        for f in files {
            let rel = "recipes/\(f)"
            guard let r = read(project, rel) else { out.append(ProjectFinding(ok: false, file: rel, message: "not readable")); continue }
            var bad: [String] = []
            if (r["recipe"]?.string ?? "").isEmpty { bad.append("no recipe id") }
            if !["builder", "system"].contains(r["kind"]?.string ?? "") { bad.append("kind must be builder or system") }
            if let f = r["format"]?.double, !RecipeV2.readableFormats.contains(Int(f)) {
                bad.append("recipe format \(Int(f)) cannot be read (this One Roof reads \(RecipeV2.readableFormats.lowerBound)–\(RecipeV2.readableFormats.upperBound))")
            }
            let roles = Set(r["roles"]?.object.keys.map { $0 } ?? [])
            let stages = r["stages"]?.array ?? []
            if stages.isEmpty { bad.append("no stages") }
            let stageIds = Set(stages.compactMap { $0["id"]?.string })
            for s in stages where !roles.contains(s["role"]?.string ?? "") {
                bad.append("stage \(s["id"]?.string ?? "?") uses a role that is not declared (\(s["role"]?.string ?? "none"))")
            }
            let gates = Set((r["gates"]?.array ?? []).compactMap { $0["id"]?.string })
            let ends: Set<String> = ["finish", "end"]
            // LAB-2683 / Trials T0j: request blocks start a recipe and write blocks are wired like stages.
            let requestIds = Set((r["requests"]?.array ?? []).compactMap { $0["id"]?.string })
            let writeIds = Set((r["writes"]?.array ?? []).compactMap { $0["id"]?.string })
            for t in r["transitions"]?.array ?? [] {
                let from = t["from"]?.string ?? "", to = t["to"]?.string ?? ""
                if !stageIds.contains(from) && !gates.contains(from) && !requestIds.contains(from) && !writeIds.contains(from) {
                    bad.append("a transition starts at \(from), which is not a stage")
                }
                if !stageIds.contains(to) && !gates.contains(to) && !ends.contains(to) && !writeIds.contains(to) {
                    bad.append("a transition goes to \(to), which is not a stage, gate, write, finish or end")
                }
                if t["when"] == nil || t["when"] == .null { bad.append("transition \(from) → \(to) has no condition (code decides transitions)") }
            }
            if let lead = r["lead"]?.string, !roles.contains(lead) { bad.append("the lead \(lead) is not a role") }
            if r["budget"]?.object.isEmpty ?? true { bad.append("no budget") }
            if r["finish_line"] == nil { bad.append("no finish line") }
            out += bad.map { ProjectFinding(ok: false, file: rel, message: $0) }
            if bad.isEmpty { out.append(ProjectFinding(ok: true, file: rel, message: "\(stages.count) stages, \(roles.count) roles")) }
        }
        return out
    }

    /// Agents: the six parts; a mocked role names its recordings and what happens on a miss.
    /// Runs in the project's own port-type scope (LAB-2798).
    public static func checkAgents(_ project: String) -> [ProjectFinding] {
        ProjectTypes.scope(project: project).run { checkAgentsInScope(project) }
    }

    static func checkAgentsInScope(_ project: String) -> [ProjectFinding] {
        let dir = (project as NSString).appendingPathComponent("agents")
        let files = ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).filter { $0.hasSuffix(".yaml") }.sorted()
        let models = Set((read(project, "models.yaml")?["models"]?.array ?? []).compactMap { $0["id"]?.string })
        // LAB-2671: the golden sets an agent's `exam` may name (by id, else the file's name), with the agents each lists.
        let setsDir = (project as NSString).appendingPathComponent("evals/sets")
        var exams: [String: [String]?] = [:]
        for s in ((try? FileManager.default.contentsOfDirectory(atPath: setsDir)) ?? []).filter({ $0.hasSuffix(".yaml") }).sorted() {
            let v = read(project, "evals/sets/\(s)")
            exams.updateValue(v?["agents"]?.array.compactMap(\.string), forKey: v?["id"]?.string ?? (s as NSString).deletingPathExtension)
        }
        var out: [ProjectFinding] = []
        for f in files {
            let rel = "agents/\(f)"
            guard let a = read(project, rel) else { out.append(ProjectFinding(ok: false, file: rel, message: "not readable")); continue }
            var bad: [String] = []
            for part in ["id", "model", "serving", "harness", "instructions"] where (a[part]?.string ?? "").isEmpty {
                bad.append("no \(part)")
            }
            if a["tools_context"] == nil { bad.append("no tools_context") }
            if a["permissions"]?.object.isEmpty ?? true { bad.append("no permissions") }
            if let m = a["model"]?.string, !models.isEmpty, !models.contains(m) { bad.append("model \(m) is not in models.yaml") }
            // Format v3: typed ports name known port types; the agent type is a known one.
            if let t = a["type"]?.string, AgentType.named(t) == nil { bad.append("type \(t) is not an agent type") }
            bad += DataFields.problems(a["fields"], owner: "fields")   // LAB-2799
            for side in ["inputs", "outputs"] {
                for p in a["ports"]?[side]?.array ?? [] where !PortType(p["type"]?.string ?? "").isRegistered {
                    bad.append("port \(p["name"]?.string ?? "?") is declared as \(p["type"]?.string ?? "nothing"), which is not a port type")
                }
            }
            if let mock = a["emulator"]?["mock"]?.string {
                if !FileManager.default.fileExists(atPath: (project as NSString).appendingPathComponent("data/" + mock)) {
                    bad.append("its recordings (data/\(mock)) are missing")
                }
                if !["fallback-template", "escalate", "fail", "keep-rules-score"].contains(a["emulator"]?["on_missing"]?.string ?? "") {
                    bad.append("on_missing must say what a miss does: fallback-template, escalate, fail or keep-rules-score")
                }
            }
            // LAB-2671: `exam` (the golden set C12 asks for before Ship) names a set this project has.
            if let e = a["exam"] {
                let id = a["id"]?.string ?? (f as NSString).deletingPathExtension
                if case .string(let n) = e, !n.trimmingCharacters(in: .whitespaces).isEmpty {
                    if let listed = exams[n] {
                        if let agents = listed, !agents.isEmpty, !agents.contains(id) { bad.append("its exam \(n) lists \(agents.joined(separator: ", ")), not \(id)") }
                    } else {
                        bad.append("its exam \(n) is not a golden set in evals/sets" + (exams.isEmpty ? " (the project has none)" : " (\(exams.keys.sorted().joined(separator: ", ")))"))
                    }
                } else {
                    bad.append("exam must name a golden set in evals/sets")
                }
            }
            out += bad.map { ProjectFinding(ok: false, file: rel, message: $0) }
            if bad.isEmpty { out.append(ProjectFinding(ok: true, file: rel, message: a["exam"]?.string.map { "six parts · exam \($0)" } ?? "six parts")) }
        }
        return out
    }

    /// Evals: each set names its items file, which exists and is non-empty, and carries must-pass bars.
    public static func checkEvals(_ project: String) -> [ProjectFinding] {
        let dir = (project as NSString).appendingPathComponent("evals/sets")
        let files = ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).filter { $0.hasSuffix(".yaml") }.sorted()
        var out: [ProjectFinding] = []
        for f in files {
            let rel = "evals/sets/\(f)"
            guard let s = read(project, rel) else { out.append(ProjectFinding(ok: false, file: rel, message: "not readable")); continue }
            let items = readLines(project, s["items"]?.string ?? "")
            if items.isEmpty { out.append(ProjectFinding(ok: false, file: rel, message: "its items file is missing or empty")) }
            else if s["must_pass"]?.object.isEmpty ?? true { out.append(ProjectFinding(ok: false, file: rel, message: "no must-pass bars")) }
            else { out.append(ProjectFinding(ok: true, file: rel, message: "\(items.count) items, \(s["must_pass"]!.object.count) bar(s)")) }
        }
        if files.isEmpty { out.append(ProjectFinding(ok: false, file: "evals/sets/", message: "no golden sets")) }
        return out
    }

    /// Ship: the package manifest's checks (PackageChecks, as on a connected system).
    public static func checkPackage(_ project: String) -> [ProjectFinding] {
        guard let m = read(project, "package/manifest.yaml") else { return [ProjectFinding(ok: false, file: "package/manifest.yaml", message: "missing")] }
        return PackageChecks.run(m).map { ProjectFinding(ok: $0.ok, file: "package/manifest.yaml", message: "\($0.check): \($0.detail)") }
    }

    /// Every check, grouped by place.
    public static func checkAll(_ project: String) -> [(place: String, findings: [ProjectFinding])] {
        [("Project", checkLayout(project)), ("Intake", checkIntake(project)),
         ("Tools", ToolChecks.run(project: project)),   // 2.2.0 (LAB-2981 / LAB-2986): T1–T3
         ("Factory", checkRecipes(project)),
         ("Agents", checkAgents(project)), ("Evals", checkEvals(project)), ("Ship", checkPackage(project)),
         // LAB-2604 · V2 F2: the canvas checks (R0, C1–C17), the same list the canvas run bar and `oneroof-check` run.
         ("Checks", checkCanvas(project)),
         // LAB-2554 · Scenarios H3: the cross-place checks X1–X10, the same list `oneroof-check` and `roof trials check` run.
         ("Cross-place", checkCrossPlace(project))]
    }

    // MARK: Copy a reference to a new project (§ 5.2)

    /// Copy a project (normally the read-only reference) to `to`, which must not exist yet, and stamp it as yours:
    /// `read_only: false`, `reference: <the reference's id>`. Emulator state is not copied.
    @discardableResult
    public static func copyProject(from: String, to: String, name: String? = nil) throws -> String {
        let fm = FileManager.default
        if fm.fileExists(atPath: to) { throw StudioError(status: 0, message: "\(to) already exists: pick a new folder") }
        try fm.createDirectory(atPath: (to as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try fm.copyItem(atPath: from, toPath: to)
        let state = (to as NSString).appendingPathComponent("emulator-state")
        if fm.fileExists(atPath: state) { try fm.removeItem(atPath: state) }
        // Copies are writable even when the bundle's files were read-only.
        if let e = fm.enumerator(atPath: to) {
            for case let rel as String in e {
                let p = (to as NSString).appendingPathComponent(rel)
                var dir: ObjCBool = false
                fm.fileExists(atPath: p, isDirectory: &dir)
                try? fm.setAttributes([.posixPermissions: dir.boolValue ? 0o755 : 0o644], ofItemAtPath: p)
            }
        }
        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: to)
        let sys = (to as NSString).appendingPathComponent("system.yaml")
        var obj = (try? JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: sys)))) as? [String: Any] ?? [:]
        let origin = (obj["reference"] as? String) ?? (obj["id"] as? String) ?? referenceId
        obj["reference"] = origin
        obj["read_only"] = false
        if let name { obj["name"] = name; obj["id"] = slug(name) }
        let d = try JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys])
        try d.write(to: URL(fileURLWithPath: sys))
        return to
    }

    /// A folder name from a system's name.
    public static func slugName(_ s: String) -> String { slug(s) }

    static func slug(_ s: String) -> String {
        let parts = s.lowercased().split { !($0.isLetter || $0.isNumber) }
        return parts.isEmpty ? "system" : parts.joined(separator: "-")
    }

    /// Where the reference ships inside the app (Contents/Resources/references/acme-2015), else the repo copy (tests).
    public static func bundledReference(bundle: Bundle = .main) -> String? {
        if let r = bundle.resourcePath {
            let p = (r as NSString).appendingPathComponent("references/\(referenceId)")
            if FileManager.default.fileExists(atPath: p) { return p }
        }
        return nil
    }
}

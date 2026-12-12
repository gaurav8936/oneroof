import Foundation

// LAB-2627 · V2 F6 · Ship Build: the package composer (design reference V2 § 11.7, D41, D18, screen 06-1). Pinned parts in
// a lane (contract, recipes, models, agents, images) → one package block → two gates → targets (emulator, staging,
// customer VM). Gate one is the **exam bar**, which counts real-mode results only: a run on the emulator with mocked
// models rehearses the gate and never opens it (D18, D41), and a bar passes only when its whole interval clears it
// (D39). Gate two is the **package check**: no secrets (F2 `PackageChecks` and C14), every image and model pinned (the
// manifest's `models:` pins, H3), the contract complete. "What changed since the last package" lists every part's
// version and, for each recipe, F9's `GraphDiff` against the recipe as the last package held it. A target after
// staging stays a ghost until staging has passed.

public struct PinnedPart: Equatable, Sendable, Identifiable {
    public enum Kind: String, Sendable, CaseIterable {
        case contract, recipe, model, agent, image
        public var lane: String {
            switch self { case .contract: return "contract"; case .recipe: return "recipes"; case .model: return "models"; case .agent: return "agents"; case .image: return "images" }
        }
    }
    public var id: String { "\(kind.rawValue):\(name)" }
    public var kind: Kind
    public var name: String
    public var version: String
    public var pinned: Bool
    public var file: String?

    public init(kind: Kind, name: String, version: String, pinned: Bool, file: String? = nil) {
        self.kind = kind; self.name = name; self.version = version; self.pinned = pinned; self.file = file
    }
}

/// An exam result and the mode it ran in ("real" from a connected runtime; "emulator (mock)" from the emulator).
public struct ExamEvidence: Equatable, Sendable {
    public var run: ExamRun
    public var mode: String
    /// Where it came from: "emulator · evr-…", "staging runtime", "stand-in (recorded real-mode result)".
    public var source: String
    public init(run: ExamRun, mode: String, source: String) { self.run = run; self.mode = mode; self.source = source }
    /// D18: only a real-mode run can open the gate.
    public var isReal: Bool { mode.lowercased() == "real" }

    /// From an `/evals/runs/<id>` document (`metrics`, `must_pass`, `mode`).
    public static func from(run doc: JSONValue, bars: [String: Double], source: String) -> ExamEvidence? {
        guard let set = doc["eval_set"]?.string else { return nil }
        var s: [String: JSONValue] = ["id": .string(set), "must_pass": .object(bars.mapValues { .number($0) })]
        s["last_run"] = .object(["id": doc["id"] ?? .string("run"), "metrics": doc["metrics"] ?? .object([:]), "passed": doc["passed"] ?? .null])
        guard let r = ExamRun.from(set: .object(s)) else { return nil }
        return ExamEvidence(run: r, mode: doc["mode"]?.string ?? "unknown", source: source)
    }
}

public struct GateResult: Equatable, Sendable {
    public var ok: Bool
    public var reasons: [String]
    /// The lines the inspector lists when it passes ("no secrets · every image and model pinned · 6 of 6 contract files").
    public var passes: [String]
}

public struct PackageComposer: Equatable, Sendable {
    public static let contractFiles = ["intake/contract.json", "intake/intents.json", "intake/use_cases.json", "intake/restrictions.yaml",
                                       "intake/input_gate.yaml", "intake/controls.defaults.yaml"]

    public var name: String
    public var version: String
    public var parts: [PinnedPart]
    /// The manifest's exams (`evals: {set: {metric: bar}}`).
    public var bars: [String: [String: Double]]
    public var evidence: [ExamEvidence]
    public var manifest: JSONValue
    public var presentContract: [String]
    public var secretProblems: [String]
    /// Every model a recipe role or agent file names.
    public var modelsNamed: Set<String>
    /// The last composed package (its parts' versions and recipe files), when there is one.
    public var previous: PackageSnapshot?
    /// The recipe files as they are now, by recipe id.
    public var recipeFiles: [String: Data]
    public var promotions: [String]
    /// Trials T2d (LAB-2708): X11's findings on the rig (a draft or unpinned recipe), which the package gate refuses.
    public var rigRefusals: [String] = []
    /// Trials T7f (LAB-2573): the Ship-gate trials in real mode, the third gate. nil = not evaluated (a composer built
    /// by hand); `load` evaluates it from the project.
    public var trials: TrialsGate?

    // MARK: Reading a project

    public static func load(project: String, evidence: [ExamEvidence] = [], store: RunStore? = nil) -> PackageComposer {
        let read = { (rel: String) in SystemProjectChecks.read(project, rel) }
        let fm = FileManager.default
        let manifest = read("package/manifest.yaml") ?? .object([:])
        var parts: [PinnedPart] = []
        let present = contractFiles.filter { fm.fileExists(atPath: (project as NSString).appendingPathComponent($0)) }
        let contractHash = sha256Hex(present.compactMap { fm.contents(atPath: (project as NSString).appendingPathComponent($0)) }.reduce(Data(), +))
        let cv = read("intake/contract.json")?["version"]?.string.map { "v\($0)" } ?? String(contractHash.prefix(7))
        parts.append(PinnedPart(kind: .contract, name: "intake/contract.yaml", version: cv, pinned: present.count == contractFiles.count, file: "intake/"))
        var recipeFiles: [String: Data] = [:]
        var named = Set<String>()
        let recipeDir = (project as NSString).appendingPathComponent("recipes")
        for f in ((try? fm.contentsOfDirectory(atPath: recipeDir)) ?? []).filter({ $0.hasSuffix(".yaml") }).sorted() {
            guard let d = fm.contents(atPath: recipeDir + "/" + f), let r = try? JSONValue(data: d) else { continue }
            let id = r["recipe"]?.string ?? r["id"]?.string ?? (f as NSString).deletingPathExtension
            recipeFiles[id] = d
            let v = r["version"]?.string
            parts.append(PinnedPart(kind: .recipe, name: "recipes/\(id)", version: v.map { "v\($0)" } ?? "unversioned", pinned: v != nil, file: "recipes/\(f)"))
            for (_, role) in r["roles"]?.object ?? [:] { if let m = role["model"]?.string { named.insert(m.split(separator: "@").first.map(String.init) ?? m) } }
        }
        let pins = manifest["models"]?.object ?? [:]
        let reg = PipelineRunner.registry(project: project).all()
        for (m, v) in pins.sorted(by: { $0.key < $1.key }) {
            parts.append(PinnedPart(kind: .model, name: m, version: v.string ?? "?", pinned: v.string?.isEmpty == false, file: "package/manifest.yaml"))
        }
        // Registry versions (Train's output) are models too: the newest of each name is what the package would pin.
        for name in Set(reg.map(\.name)).sorted() {
            guard let newest = reg.filter({ $0.name == name }).max(by: { $0.version < $1.version }) else { continue }
            parts.append(PinnedPart(kind: .model, name: name, version: "v\(newest.version)", pinned: true, file: "train/registry.json"))
        }
        let agentDir = (project as NSString).appendingPathComponent("agents")
        for f in ((try? fm.contentsOfDirectory(atPath: agentDir)) ?? []).filter({ $0.hasSuffix(".yaml") }).sorted() {
            guard let a = read("agents/\(f)") else { continue }
            let id = a["id"]?.string ?? (f as NSString).deletingPathExtension
            let model = a["model"]?.string ?? ""
            if !model.isEmpty && !["deterministic", "rules", "template", "human"].contains(model) { named.insert(model.split(separator: "@").first.map(String.init) ?? model) }
            guard ModelCatalogue.kind(of: model) != .rules else { continue }
            let pin = pins[model]?.string
            parts.append(PinnedPart(kind: .agent, name: id, version: a["version"]?.string.map { "v\($0)" } ?? pin ?? "unpinned", pinned: pin != nil || a["version"] != nil, file: "agents/\(f)"))
        }
        let floating = Set(PackageChecks.run(manifest).first { $0.check == "Pinned images" && !$0.ok }?.detail.replacingOccurrences(of: "floating: ", with: "").components(separatedBy: ", ") ?? [])
        for (k, v) in (manifest["images"]?.object ?? [:]).sorted(by: { $0.key < $1.key }) {
            let ref = v.string ?? ""
            let tag = ref.split(separator: "/").last.flatMap { $0.split(separator: ":").dropFirst().first }.map(String.init) ?? "latest"
            parts.append(PinnedPart(kind: .image, name: k, version: tag, pinned: !floating.contains(k), file: "package/manifest.yaml"))
        }
        var bars: [String: [String: Double]] = [:]
        for (set, v) in manifest["evals"]?.object ?? [:] { bars[set] = v.object.compactMapValues(\.double) }
        let ctx = CheckContext(package: manifest)
        let secrets = C14SecretsNeverInPinnedParts().runProject(ctx).map(\.message)
        let previous = PackageSnapshot.newest(project: project)
        let promos = (read("package/promotions.json")?["promotions"]?.array ?? []).filter { $0["version"]?.string == manifest["version"]?.string }.compactMap { $0["to"]?.string }
        var composer = PackageComposer(name: manifest["name"]?.string ?? (project as NSString).lastPathComponent, version: manifest["version"]?.string ?? "0.1.0",
                               parts: parts, bars: bars, evidence: evidence, manifest: manifest, presentContract: present, secretProblems: secrets,
                               modelsNamed: named, previous: previous, recipeFiles: recipeFiles, promotions: promos)
        composer.rigRefusals = X11RecipesInTheRigArePinned.shipRefusals(project: project)
        if let p = try? SystemProject.load(project) { composer.trials = TrialsGate.evaluate(project: p, store: store ?? RunStore(project: p)) }
        return composer
    }

    // MARK: Gate one: the exam bar (real mode only)

    /// Every set the manifest names must have a real-mode run whose every bar's whole interval clears it (D39, D41).
    public var examGate: GateResult {
        var why: [String] = [], ok: [String] = []
        if bars.isEmpty { why.append("the manifest names no exam that must pass") }
        for (set, setBars) in bars.sorted(by: { $0.key < $1.key }) {
            let runs = evidence.filter { $0.run.set == set }
            guard !runs.isEmpty else { why.append("\(set): no exam has run"); continue }
            guard let real = runs.last(where: \.isReal) else {
                why.append("\(set): \(PromotionGate.emulatorReason)")
                continue
            }
            var failing: [String] = []
            for (metric, bar) in setBars.sorted(by: { $0.key < $1.key }) {
                let spec = MetricsPalette.spec(metric)
                let base = metric.hasSuffix("_max") ? String(metric.dropLast(4)) : metric
                let m = real.run.metrics.first { $0.name == metric || $0.name == base }.flatMap { Measure($0.rate) }
                let v = BarVerdict.judge(m, bar: bar, spec.direction)
                if v != .passes {
                    // D93: a 1.0 bar reads "every item · 499/500", never an interval.
                    failing.append(BarVerdict.isEveryItem(bar: bar, spec.direction)
                        ? "\(metric) \(m?.everyItemLine(spec.direction) ?? "every item · no data"): \(v.rawValue)"
                        : "\(metric) \(m?.line ?? "no data") \(spec.direction.glyph) \(Measure.fmt(bar)): \(v.rawValue)")
                }
            }
            if failing.isEmpty { ok.append("\(set) passed in real mode · \(real.source)") } else { why.append("\(set): " + failing.joined(separator: "; ")) }
        }
        return GateResult(ok: why.isEmpty, reasons: why, passes: ok)
    }

    // MARK: Gate two: the package check

    public var unpinnedModels: [String] {
        let pins = Set((manifest["models"]?.object ?? [:]).keys)
        return modelsNamed.filter { !pins.contains($0) }.sorted()
    }

    public var packageGate: GateResult {
        var why: [String] = []
        for f in PackageChecks.run(manifest) where !f.ok { why.append("\(f.check): \(f.detail)") }
        why += secretProblems.map { "C14: \($0)" }
        if !unpinnedModels.isEmpty { why.append("not pinned in the package: " + unpinnedModels.joined(separator: ", ")) }
        let missing = Self.contractFiles.filter { !presentContract.contains($0) }
        if !missing.isEmpty { why.append("contract incomplete: missing " + missing.joined(separator: ", ")) }
        why += rigRefusals.map { "X11: \($0)" }
        let passes = ["no secrets", "every image and model pinned", "\(presentContract.count) of \(Self.contractFiles.count) contract files present"]
        return GateResult(ok: why.isEmpty, reasons: why, passes: why.isEmpty ? passes : [])
    }

    public var bothGatesPass: Bool { examGate.ok && packageGate.ok }

    // MARK: Gate three: the Ship-gate trials (real mode, 3×, T7)

    /// Every Ship-gate scenario passed in real mode since the last change on its path; skipped and mock-only
    /// ("rehearsed") never count. Passes when the project has no trials, or the gate was not evaluated.
    public var trialsGate: GateResult {
        guard let t = trials else { return GateResult(ok: true, reasons: [], passes: ["trials not evaluated"]) }
        return GateResult(ok: t.ok, reasons: t.reasons, passes: t.passes)
    }

    /// All three gates: the exam bar, the package check and the Ship-gate trials.
    public var allGatesPass: Bool { bothGatesPass && trialsGate.ok }

    // MARK: Targets

    public enum Target: String, CaseIterable, Sendable {
        case emulator, staging, customerVM = "customer-vm"
        public var title: String { self == .customerVM ? "customer VM" : rawValue }
        public var sub: String { switch self { case .emulator: return "rehearse"; case .staging: return "hosted"; case .customerVM: return "install.sh" } }
    }

    /// Why a target cannot take this package now (nil = it may). The emulator always may (it is where things are
    /// rehearsed); staging needs both gates; a customer VM needs staging to have passed first.
    public func blocked(_ t: Target) -> String? {
        switch t {
        case .emulator: return nil
        case .staging:
            let r = examGate.reasons + packageGate.reasons + trialsGate.reasons.map { "QA: \($0)" }
            return r.isEmpty ? nil : r.joined(separator: " · ")
        case .customerVM:
            if !promotions.contains(Target.staging.rawValue) { return "after staging: promote to staging and let it pass first" }
            let r = examGate.reasons + packageGate.reasons + trialsGate.reasons.map { "QA: \($0)" }
            return r.isEmpty ? nil : r.joined(separator: " · ")
        }
    }

    public enum PromoteError: Error, LocalizedError, Equatable {
        case blocked(String)
        case readOnly
        public var errorDescription: String? {
            switch self {
            case .blocked(let s): return "Not promoted: \(s)"
            case .readOnly: return "The reference is read-only: copy it to a new project to promote."
            }
        }
    }

    /// Records a promotion (`package/promotions.json`); the deploy itself is F11's Path (Woodpecker → Kargo for hosted).
    public mutating func promote(to t: Target, project: String, readOnly: Bool = false, at date: Date = Date()) throws {
        guard !readOnly else { throw PromoteError.readOnly }
        if let b = blocked(t) { throw PromoteError.blocked(b) }
        // LAB-2788 · one Promote: staging and a customer VM go along the Path's wire (its chips hold it the same way the
        // Path's own button does, and the row says `via: path`). The emulator stays this composer's rehearse target.
        if t != .emulator {
            var path = PromotionPath.load(project: project, readOnly: false)
            do { try path.promote(target: t, composer: self, project: project, now: date) }
            catch let e as PromotionPath.Refusal { throw PromoteError.blocked(e.message.hasPrefix("Not promoted: ") ? String(e.message.dropFirst(14)) : e.message) }
            promotions.append(t.rawValue)
            return
        }
        let rel = "package/promotions.json"
        var list = SystemProjectChecks.read(project, rel)?["promotions"]?.array ?? []
        list.append(.object(["version": .string(version), "to": .string(t.rawValue), "at": .string(ISO8601DateFormatter().string(from: date)),
                             "exam": .array(examGate.passes.map { .string($0) }), "trials": .array(trialsGate.passes.map { .string($0) })]))
        try BuildPlaceFiles.write(.object(["promotions": .array(list)]), project: project, rel: rel)
        promotions.append(t.rawValue)
    }

    // MARK: What changed

    public struct Change: Equatable, Sendable, Identifiable {
        public var id: String { name }
        public var name: String
        public var before: String?
        public var after: String
        /// F9's summary for a recipe ("2 wires changed · 1 block added"), nil for other parts.
        public var graph: String?
        public var line: String {
            guard let b = before else { return "\(after) · new" }
            return b == after ? (graph == nil ? "\(after) · same" : "\(b) → \(after)") : "\(b) → \(after)"
        }
        public var changed: Bool { before != after || graph != nil }
    }

    public var changes: [Change] {
        parts.map { p in
            let before = previous?.parts[p.id]
            var graph: String?
            if p.kind == .recipe, let old = previous?.recipes[p.name.replacingOccurrences(of: "recipes/", with: "")], let new = recipeFiles[p.name.replacingOccurrences(of: "recipes/", with: "")],
               let go = try? RecipeCodec().graph(from: old), let gn = try? RecipeCodec().graph(from: new) {
                let d = GraphDiff(from: go, to: gn)
                if !d.isEmpty { graph = d.summary }
            }
            let clash = p.kind == .agent && parts.contains { $0.kind == .model && $0.name == p.name }
            return Change(name: p.kind == .image ? "\(p.name) image" : clash ? "\(p.name) agent" : p.name, before: previous == nil ? nil : (before ?? "—"), after: p.version, graph: graph)
        }
    }

    /// Writes this package's snapshot (`package/packages/<version>.json`): the next composer diffs against it.
    @discardableResult
    public func compose(project: String, readOnly: Bool = false, at date: Date = Date()) throws -> String {
        guard !readOnly else { throw PromoteError.readOnly }
        let snap = PackageSnapshot(version: version, parts: Dictionary(uniqueKeysWithValues: parts.map { ($0.id, $0.version) }), recipes: recipeFiles,
                                   composedAt: ISO8601DateFormatter().string(from: date))
        let rel = "package/packages/\(version).json"
        try BuildPlaceFiles.write(snap.json, project: project, rel: rel)
        return rel
    }

    // MARK: The canvas

    public func graph() -> Graph {
        var blocks: [Block] = [], wires: [GraphWire] = []
        func out(_ id: String, _ kind: BlockKind, _ label: String, _ sub: String, part: TypeRef.Part = .data) -> Block {
            Block(id: id, kind: kind, typeRef: TypeRef(part, id, outputs: ["part"], outputDecls: ["part": PortDecl(.any)]), label: label, sub: sub)
        }
        let byKind = Dictionary(grouping: parts, by: \.kind)
        let changedModels = changes.filter { c in parts.contains { $0.kind == .model && $0.name == c.name } && c.before != nil && c.before != c.after }
        for k in PinnedPart.Kind.allCases {
            let ps = byKind[k] ?? []
            let sub: String
            switch k {
            case .contract: sub = "intake/ · \(ps.first?.version ?? "—")"
            case .recipe: sub = "\(ps.count) · \(ps.allSatisfy(\.pinned) ? "pinned" : "\(ps.filter { !$0.pinned }.count) unpinned")"
            case .model: sub = ps.filter { $0.file == "train/registry.json" }.map { "\($0.name) \($0.version)" }.first ?? "\(ps.count) pinned"
            case .agent: sub = "\(ps.count) · \(ps.filter(\.pinned).count) pinned"
            case .image: sub = ps.map { "\($0.name) \($0.version)" }.first ?? "none"
            }
            let kind: BlockKind = k == .model ? .small : k == .agent ? .agent : k == .image ? .code : .data
            blocks.append(out("part.\(k.rawValue)", kind, k.lane, sub, part: kind == .data ? .data : .role))
            var w = GraphWire(id: "w.\(k.rawValue).package", from: PortRef("part.\(k.rawValue)", "part"), to: PortRef("package", "parts"))
            if k == .model, let c = changedModels.first, let b = c.before { w.properties["chip"] = .string("\(b) → \(c.after)") }
            wires.append(w)
        }
        blocks.append(Block(id: "package", kind: .data, typeRef: TypeRef(.data, "package", inputs: ["parts"], outputs: ["package"],
                                                                        inputDecls: ["parts": PortDecl(.any)], outputDecls: ["package": PortDecl(.any)]),
                            label: "package \(version)", sub: "one file"))
        let realSets = evidence.filter(\.isReal).map(\.run.set)
        blocks.append(Block(id: "gate.exam", kind: .gate, typeRef: TypeRef(.gate, "exam_bar", outputs: ["pass"]), label: "exam bar",
                            sub: "\(bars.keys.sorted().joined(separator: ", ")) · real mode\(realSets.isEmpty ? "" : " ✓")"))
        blocks.append(Block(id: "gate.package", kind: .gate, typeRef: TypeRef(.gate, "package_check", outputs: ["pass"]), label: "package check", sub: "secrets, pins"))
        wires.append(GraphWire(id: "w.package.exam", from: PortRef("package", "package"), to: PortRef("gate.exam", "in")))
        wires.append(GraphWire(id: "w.package.check", from: PortRef("package", "package"), to: PortRef("gate.package", "in")))
        if let t = trials, t.applicable {
            // Trials T7f: the third gate, the Ship-gate set in real mode.
            blocks.append(Block(id: "gate.trials", kind: .gate, typeRef: TypeRef(.gate, "ship_gate_trials", outputs: ["pass"]), label: "ship-gate trials",
                                sub: "\(t.headline) · real 3×"))
            wires.append(GraphWire(id: "w.package.trials", from: PortRef("package", "package"), to: PortRef("gate.trials", "in")))
            wires.append(GraphWire(id: "w.trials.staging", from: PortRef("gate.trials", "pass"), to: PortRef("target.staging", "in")))
        }
        for t in Target.allCases {
            blocks.append(Block(id: "target.\(t.rawValue)", kind: .finish, typeRef: TypeRef(.finish, t.rawValue), label: t.title, sub: t.sub))
        }
        wires.append(GraphWire(id: "w.exam.emulator", from: PortRef("gate.exam", "pass"), to: PortRef("target.emulator", "in")))
        wires.append(GraphWire(id: "w.exam.staging", from: PortRef("gate.exam", "pass"), to: PortRef("target.staging", "in")))
        wires.append(GraphWire(id: "w.check.staging", from: PortRef("gate.package", "pass"), to: PortRef("target.staging", "in")))
        var vm = GraphWire(id: "w.check.customer", from: PortRef("gate.package", "pass"), to: PortRef("target.customer-vm", "in"))
        if blocked(.customerVM) != nil { vm.properties["chip"] = "after staging"; vm.properties["ghost"] = true }
        wires.append(vm)
        // LAB-3130: section bounding boxes (Pinned parts, Gates, Targets) + outer plot frame so the whole package drags as one box.
        var gateIds = ["gate.exam", "gate.package"]
        if let t = trials, t.applicable { gateIds.append("gate.trials") }
        let frames = [
            GraphFrame(id: "lane:pinned", kind: .lane, members: PinnedPart.Kind.allCases.map { "part.\($0.rawValue)" }, properties: ["title": "PINNED PARTS"]),
            GraphFrame(id: "lane:gates", kind: .lane, members: gateIds, properties: ["title": "GATES · REAL MODE", "short": "GATES"]),
            GraphFrame(id: "lane:targets", kind: .lane, members: Target.allCases.map { "target.\($0.rawValue)" }, properties: ["title": "TARGETS"]),
            GraphFrame(id: "budget", kind: .budget, members: blocks.map(\.id), properties: ["title": .string("PACKAGE · \(name.uppercased()) \(version)")]),
        ]
        return Graph(blocks: blocks, wires: wires, frames: frames, settings: ["package": .string(name), "version": .string(version)])
    }

    public func states() -> [BlockID: BlockState] {
        var s: [BlockID: BlockState] = [:]
        s["gate.exam"] = examGate.ok ? .lit : (evidence.contains(where: \.isReal) ? .error : .wait)
        s["gate.package"] = packageGate.ok ? .lit : .error
        if let t = trials, t.applicable { s["gate.trials"] = t.ok ? .lit : (t.rows.contains { [.failed, .unsteady].contains($0.status) } ? .error : .wait) }
        if blocked(.customerVM) != nil { s["target.customer-vm"] = .dim }
        if blocked(.staging) != nil { s["target.staging"] = .dim }
        return s
    }

    public var runHeadline: String { allGatesPass ? "Ready to promote" : "Not ready" }
    public var runLine: String {
        if allGatesPass {
            return (examGate.passes.first ?? "exam passed in real mode") + " · 0 secrets · all pinned" + (trials?.applicable == true ? " · \(trials!.headline)" : "")
        }
        return (examGate.reasons + packageGate.reasons + trialsGate.reasons.map { "QA: \($0)" }).first ?? ""
    }
}

/// A composed package as `package/packages/<version>.json` holds it.
public struct PackageSnapshot: Equatable, Sendable {
    public var version: String
    public var parts: [String: String]
    public var recipes: [String: Data]
    public var composedAt: String

    public var json: JSONValue {
        .object(["version": .string(version), "composed_at": .string(composedAt), "parts": .object(parts.mapValues { .string($0) }),
                 "recipes": .object(recipes.mapValues { .string(String(decoding: $0, as: UTF8.self)) })])
    }

    public init(version: String, parts: [String: String], recipes: [String: Data], composedAt: String) {
        self.version = version; self.parts = parts; self.recipes = recipes; self.composedAt = composedAt
    }

    public init?(json v: JSONValue) {
        guard let ver = v["version"]?.string else { return nil }
        version = ver
        parts = v["parts"]?.object.compactMapValues(\.string) ?? [:]
        recipes = v["recipes"]?.object.compactMapValues { $0.string.map { Data($0.utf8) } } ?? [:]
        composedAt = v["composed_at"]?.string ?? ""
    }

    /// The newest snapshot by composed time (then version).
    public static func newest(project: String) -> PackageSnapshot? {
        let dir = (project as NSString).appendingPathComponent("package/packages")
        let files = ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).filter { $0.hasSuffix(".json") }
        return files.compactMap { SystemProjectChecks.read(project, "package/packages/\($0)").flatMap(PackageSnapshot.init(json:)) }
            .max { ($0.composedAt, $0.version) < ($1.composedAt, $1.version) }
    }
}

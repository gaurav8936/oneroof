import Foundation

// LAB-2639 · V2 F9 batch 3 (build plan item 62, gap analysis W11 and § 6, F14) · Harness hooks: every workbench can be
// opened, edited, checked and rehearsed with no UI, and every step answers in JSON and on one event stream.
//
// Most of § 6's ten hooks were already met by Trials (the Harness, renamed in D88) and F1–F4; this file fills the rest:
//   • `WorkbenchCommands`: the run bar's actions as a protocol (open, edit, check, save, rehearse, request, exam,
//     package, freeze, promote to the emulator), implemented headless by `HeadlessWorkbench` over a project folder and
//     an in-process emulator (`SystemClient`'s in-process side, so the same calls run on a connected target later);
//   • `WorkbenchEvents`: one observable stream (`AsyncStream<WorkbenchEvent>`), any number of subscribers; the UI is
//     just one of them;
//   • `HarnessLayout`: the reserved `harness/` folder is **mapped onto `trials/`** (the Harness is the Trials place:
//     scenarios in `trials/scenarios/`, faults in `trials/faults/`, suites, cast and rig beside them). A project that
//     grows a `harness/` folder is told to move it; nothing reads two places.
// The `oneroof-harness` executable is the CLI over the same calls.

/// What the harness can open: a recipe's canvas, or one of the build places' workbenches (by name).
public enum HarnessWorkbench: Equatable, Sendable, CustomStringConvertible {
    case recipe(String)
    case place(String)

    /// The place workbenches whose model is headless (each a `*Design` in OneRoofCore).
    public static let places = ["triggers", "watch", "team", "path", "models", "exam-runs", "pipeline", "composer", "system-map"]

    /// `recipe:docket-change-to-action`, `docket-change-to-action`, `triggers` …
    public init(_ s: String) {
        if s.hasPrefix("recipe:") { self = .recipe(String(s.dropFirst(7))) } else if Self.places.contains(s) { self = .place(s) } else { self = .recipe(s) }
    }
    public var description: String { switch self { case .recipe(let r): return "recipe:\(r)"; case .place(let p): return p } }
}

/// One step's answer: always JSON, always with `ok`.
public struct HarnessResult: Equatable, Sendable {
    public var step: String
    public var ok: Bool
    public var json: JSONValue
    public init(step: String, ok: Bool, json: JSONValue) {
        self.step = step; self.ok = ok
        self.json = json.setting(["step": .string(step), "ok": .bool(ok)])
    }
    public var text: String { json.pretty }
}

/// An edit the harness can make on a recipe canvas (stable ids only: never positions or labels).
public enum WorkbenchEdit: Equatable, Sendable {
    case connect(from: PortRef, to: PortRef, says: String?)
    case removeWire(WireID)
    case removeBlock(BlockID)
    case setSetting(String, JSONValue)
    case setBlockProperty(BlockID, String, JSONValue)
    case setWireSays(WireID, String)

    public var name: String {
        switch self {
        case .connect: return "connect"; case .removeWire: return "remove-wire"; case .removeBlock: return "remove-block"
        case .setSetting: return "set-setting"; case .setBlockProperty: return "set-block-property"; case .setWireSays: return "set-wire-says"
        }
    }

    /// From JSON: `{"op": "connect", "from": "a.out", "to": "b.in", "says": "…"}` and so on.
    public init?(json v: JSONValue) {
        func ref(_ s: String?) -> PortRef? {
            guard let s, let dot = s.lastIndex(of: ".") else { return nil }
            return PortRef(String(s[..<dot]), String(s[s.index(after: dot)...]))
        }
        switch v["op"]?.string ?? "" {
        case "connect": guard let f = ref(v["from"]?.string), let t = ref(v["to"]?.string) else { return nil }; self = .connect(from: f, to: t, says: v["says"]?.string)
        case "remove-wire": guard let w = v["wire"]?.string else { return nil }; self = .removeWire(w)
        case "remove-block": guard let b = v["block"]?.string else { return nil }; self = .removeBlock(b)
        case "set-setting": guard let k = v["key"]?.string, let val = v["value"] else { return nil }; self = .setSetting(k, val)
        case "set-block-property": guard let b = v["block"]?.string, let k = v["key"]?.string, let val = v["value"] else { return nil }; self = .setBlockProperty(b, k, val)
        case "set-wire-says": guard let w = v["wire"]?.string, let s = v["says"]?.string else { return nil }; self = .setWireSays(w, s)
        default: return nil
        }
    }
}

/// Everything the harness can watch happen, in order.
public enum WorkbenchEvent: Equatable, Sendable {
    case opened(workbench: String, blocks: Int, wires: Int)
    case edited(workbench: String, op: String, ok: Bool, message: String?)
    case checked(workbench: String, errors: Int, warnings: Int)
    case saved(workbench: String, files: [String])
    case requested(sample: String, caseId: String?, decision: String?, recipe: String?)
    case rehearseStep(recipe: String, sample: String, index: Int, block: String?)
    case rehearsed(recipe: String, sample: String, result: String)
    case examRan(set: String, passed: Bool, mode: String)
    case packaged(version: String, gates: [String: Bool])
    case promoted(target: String, version: String)
    case refused(step: String, reason: String)

    public var json: JSONValue {
        switch self {
        case .opened(let w, let b, let wi): return .object(["event": "opened", "workbench": .string(w), "blocks": .number(Double(b)), "wires": .number(Double(wi))])
        case .edited(let w, let op, let ok, let m): return .object(["event": "edited", "workbench": .string(w), "op": .string(op), "ok": .bool(ok), "message": m.map { .string($0) } ?? .null])
        case .checked(let w, let e, let wa): return .object(["event": "checked", "workbench": .string(w), "errors": .number(Double(e)), "warnings": .number(Double(wa))])
        case .saved(let w, let f): return .object(["event": "saved", "workbench": .string(w), "files": .array(f.map { .string($0) })])
        case .requested(let s, let c, let d, let r): return .object(["event": "requested", "sample": .string(s), "case_id": c.map { .string($0) } ?? .null, "decision": d.map { .string($0) } ?? .null, "recipe": r.map { .string($0) } ?? .null])
        case .rehearseStep(let r, let s, let i, let b): return .object(["event": "rehearse_step", "recipe": .string(r), "sample": .string(s), "index": .number(Double(i)), "block": b.map { .string($0) } ?? .null])
        case .rehearsed(let r, let s, let res): return .object(["event": "rehearsed", "recipe": .string(r), "sample": .string(s), "result": .string(res)])
        case .examRan(let s, let p, let m): return .object(["event": "exam_ran", "set": .string(s), "passed": .bool(p), "mode": .string(m)])
        case .packaged(let v, let g): return .object(["event": "packaged", "version": .string(v), "gates": .object(g.mapValues { .bool($0) })])
        case .promoted(let t, let v): return .object(["event": "promoted", "target": .string(t), "version": .string(v)])
        case .refused(let s, let r): return .object(["event": "refused", "step": .string(s), "reason": .string(r)])
        }
    }
}

/// One observable stream of workbench events. Each `stream()` is a new subscriber that sees every event published
/// after it subscribed; `history` keeps them all for a subscriber that came late (and for tests).
public final class WorkbenchEvents: @unchecked Sendable {
    private let lock = NSLock()
    private var continuations: [UUID: AsyncStream<WorkbenchEvent>.Continuation] = [:]
    public private(set) var history: [WorkbenchEvent] = []

    public init() {}

    public func stream() -> AsyncStream<WorkbenchEvent> {
        let id = UUID()
        return AsyncStream { c in
            lock.lock(); continuations[id] = c; lock.unlock()
            c.onTermination = { [weak self] _ in self?.lock.lock(); self?.continuations[id] = nil; self?.lock.unlock() }
        }
    }

    public func publish(_ e: WorkbenchEvent) {
        lock.lock()
        history.append(e)
        let cs = Array(continuations.values)
        lock.unlock()
        for c in cs { c.yield(e) }
    }

    /// Ends every subscriber's stream.
    public func finish() {
        lock.lock(); let cs = Array(continuations.values); continuations = [:]; lock.unlock()
        for c in cs { c.finish() }
    }
}

/// The run bar's actions, callable with no UI (§ 6 hook 2). Every call answers in JSON and publishes its events.
public protocol WorkbenchCommands: AnyObject {
    var events: WorkbenchEvents { get }
    func open(_ w: HarnessWorkbench) -> HarnessResult
    func edit(_ w: HarnessWorkbench, _ e: WorkbenchEdit) -> HarnessResult
    func check(_ w: HarnessWorkbench) -> HarnessResult
    func save(_ w: HarnessWorkbench) -> HarnessResult
    func rehearse(_ w: HarnessWorkbench, sample: String) -> HarnessResult
    func request(sample: String) -> HarnessResult
    func exam(set: String) -> HarnessResult
    func package() -> HarnessResult
    func freeze(set: String) -> HarnessResult
    func promoteToEmulator() -> HarnessResult
}

/// Where the Harness keeps its files in a project: the reserved `harness/` name is mapped onto `trials/`.
public enum HarnessLayout {
    public static let reserved = "harness"
    public static let folder = "trials"
    public static let scenarios = "trials/scenarios"
    public static let faults = "trials/faults"
    public static let suites = "trials/suites.yaml"

    /// "harness/ is reserved: the Harness reads trials/ (move harness/x to trials/x)" when a project has one.
    public static func problems(project: String) -> [String] {
        let p = (project as NSString).appendingPathComponent(reserved)
        var dir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: p, isDirectory: &dir), dir.boolValue else { return [] }
        return ["\(reserved)/ is reserved and mapped onto \(folder)/: the Harness reads scenarios from \(scenarios)/; move what is in \(reserved)/ there"]
    }
}

/// `WorkbenchCommands` over a project folder and an in-process emulator. Edits are made on the graph in memory and
/// written by `save` (through the recipe codec, keeping every key and comment the edit did not touch).
public final class HeadlessWorkbench: WorkbenchCommands {
    public let project: String
    public let readOnly: Bool
    public let events = WorkbenchEvents()
    public private(set) var engine: EmulatorEngine?
    /// Where Trials' stored runs are read from (the package's third gate). Tests point it at a temporary folder.
    public var store: RunStore?
    /// Real-mode exam evidence for the package's exam gate (a connected target's results). The emulator's exams are
    /// mock, so without it the exam gate stays closed (D18), as in the app.
    public var evidence: [ExamEvidence] = []
    private var graphs: [String: (graph: Graph, layout: GraphLayout, url: URL, original: Data?)] = [:]
    private var lastCase: String?

    /// LAB-2797 · § 6 hook 10, target-agnostic runs: when set, `request` and `exam` go to this connected runtime over
    /// its REST API (the same routes the emulator answers: `/intake`, `/cases/<id>/run`, `/evals/<set>/run`) instead of
    /// the in-process emulator. The samples still come from the project. Rehearse stays a design-time run of the saved
    /// files on a fresh emulator (D33), so it does not move.
    public var target: SystemClient?
    /// Where request and exam ran, for every answer: "emulator (in process)" or "connected · <name> · <url>".
    public var targetLine: String { target.map { "connected · \($0.system.name) · \($0.system.baseURL)" } ?? "emulator (in process)" }

    /// One call on the target: the connected runtime when set (an error answer carries `error`), else the emulator.
    func call(_ method: String, _ path: String, _ body: JSONValue? = nil) -> JSONValue? {
        if let t = target {
            do {
                switch method {
                case "GET": return try t.get(path)
                case "PUT": return try t.put(path, body ?? .object([:]))
                default: return try t.post(path, body ?? .object([:]))
                }
            } catch { return .object(["error": .string((error as? LocalizedError)?.errorDescription ?? "\(error)")]) }
        }
        return engine?.call(method, path, body)
    }

    public init(project: String, readOnly: Bool? = nil, store: RunStore? = nil) throws {
        let sp = try SystemProject.load(project, readOnly: readOnly ?? false)
        self.project = project
        self.readOnly = readOnly ?? (SystemProjectChecks.read(project, "system.yaml")?["read_only"]?.bool ?? false)
        self.store = store
        engine = EmulatorEngine(project: sp, stateDir: nil)
    }

    func refuse(_ step: String, _ why: String, _ extra: [String: JSONValue] = [:]) -> HarnessResult {
        events.publish(.refused(step: step, reason: why))
        return HarnessResult(step: step, ok: false, json: .object(extra.merging(["reason": .string(why)]) { a, _ in a }))
    }

    func recipeFile(_ id: String) -> String? {
        ProjectCheck.recipeFiles(project).first { rel in
            let v = SystemProjectChecks.read(project, rel)
            return v?["recipe"]?.string == id || v?["id"]?.string == id || ((rel as NSString).lastPathComponent as NSString).deletingPathExtension == id || rel == id
        }
    }

    /// The graph of any workbench (recipes from their files; place workbenches from their designs).
    func graph(_ w: HarnessWorkbench) throws -> Graph {
        switch w {
        case .recipe(let id):
            if let g = graphs[id] { return g.graph }
            guard let rel = recipeFile(id) else { throw RehearseError("no recipe \(id) in \((project as NSString).lastPathComponent)") }
            let url = URL(fileURLWithPath: project).appendingPathComponent(rel)
            let (g, l) = try RecipeCodec().load(url)
            graphs[id] = (g, l, url, try? Data(contentsOf: url))
            return g
        case .place(let p):
            switch p {
            case "triggers": return TriggerDesign.load(project: project).graph()
            case "watch": return WatchDesign.load(project: project).graph()
            case "team": return TeamDesign.load(project: project).graph()
            case "path": return PromotionPath.load(project: project).graph()
            case "models": return ModelCatalogueDesign.load(project: project).graph()
            case "exam-runs": return ExamRunPlan.load(project: project).graph()
            case "pipeline": return TrainingPipeline.load(project: project).graph()
            case "composer": return PackageComposer.load(project: project, evidence: evidence, store: store).graph()
            case "system-map": return try SystemMap.load(project: SystemProject.load(project)).graph()
            default: throw RehearseError("no workbench \(p) (workbenches: recipe:<id>, \(HarnessWorkbench.places.joined(separator: ", ")))")
            }
        }
    }

    /// Problems of a place workbench's design, in the same words its inspector shows.
    func designProblems(_ p: String) -> [String] {
        switch p {
        case "triggers": return TriggerDesign.load(project: project).problems
        case "team": return TeamDesign.load(project: project).problems
        case "watch": return WatchDesign.load(project: project).problems
        case "path": return PromotionPath.load(project: project).problems
        case "models": return ModelCatalogueDesign.load(project: project).problems
        default: return []
        }
    }

    static func graphJSON(_ g: Graph) -> JSONValue {
        .object(["blocks": .array(g.blocks.map { b in .object(["id": .string(b.id), "kind": .string(b.kind.rawValue), "label": .string(b.label),
                                                              "inputs": .array(b.ports.inputs.map { .string($0.name) }), "outputs": .array(b.ports.outputs.map { .string($0.name) })]) }),
                 "wires": .array(g.wires.map { w in .object(["id": .string(w.id), "from": .string("\(w.from.block).\(w.from.port)"), "to": .string("\(w.to.block).\(w.to.port)"),
                                                            "send_back": .bool(w.isSendBack), "says": w.says.map { .string($0) } ?? .null]) }),
                 "frames": .array(g.frames.map { .string($0.id) }), "ghosts": .array(g.ghosts.map { .string($0.id) })])
    }

    // MARK: Commands

    public func open(_ w: HarnessWorkbench) -> HarnessResult {
        do {
            let g = try graph(w)
            events.publish(.opened(workbench: w.description, blocks: g.blocks.count, wires: g.wires.count))
            return HarnessResult(step: "open", ok: true, json: .object(["workbench": .string(w.description), "graph": Self.graphJSON(g)]))
        } catch { return refuse("open", (error as? LocalizedError)?.errorDescription ?? "\(error)", ["workbench": .string(w.description)]) }
    }

    public func edit(_ w: HarnessWorkbench, _ e: WorkbenchEdit) -> HarnessResult {
        guard case .recipe(let id) = w else {
            return refuse("edit", "\(w) is edited through its own design (TriggerDesign, WatchDesign, TeamDesign …); the harness edits recipe canvases", ["workbench": .string(w.description)])
        }
        if readOnly { return refuse("edit", "\((project as NSString).lastPathComponent) is read-only: copy it to a project of your own", ["workbench": .string(w.description)]) }
        do {
            _ = try graph(w)
            guard var entry = graphs[id] else { throw RehearseError("no recipe \(id)") }
            let ed = GraphEditor(graph: entry.graph, layout: entry.layout)
            switch e {
            case .connect(let f, let t, let says): _ = try ed.connect(f, t, says: says)
            case .removeWire(let wid): try ed.removeWire(wid)
            case .removeBlock(let b):
                guard ed.graph.block(b) != nil || ed.graph.ghosts.contains(where: { $0.id == b }) else { throw RehearseError("no block \(b)") }
                ed.remove([b])
            case .setSetting(let k, let v): try ed.apply("Set \(k)") { g, _ in g.settings[k] = v }
            case .setBlockProperty(let b, let k, let v):
                try ed.apply("Set \(k)") { g, _ in
                    guard let i = g.blocks.firstIndex(where: { $0.id == b }) else { throw RehearseError("no block \(b)") }
                    g.blocks[i].properties[k] = v
                }
            case .setWireSays(let wid, let s):
                try ed.apply("Says") { g, _ in
                    guard let i = g.wires.firstIndex(where: { $0.id == wid }) else { throw RehearseError("no wire \(wid)") }
                    g.wires[i].says = s
                }
            }
            entry.graph = ed.graph; entry.layout = ed.layout
            graphs[id] = entry
            events.publish(.edited(workbench: w.description, op: e.name, ok: true, message: nil))
            return HarnessResult(step: "edit", ok: true, json: .object(["workbench": .string(w.description), "op": .string(e.name), "graph": Self.graphJSON(ed.graph)]))
        } catch {
            let m = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            events.publish(.edited(workbench: w.description, op: e.name, ok: false, message: m))
            return HarnessResult(step: "edit", ok: false, json: .object(["workbench": .string(w.description), "op": .string(e.name), "reason": .string(m)]))
        }
    }

    public func check(_ w: HarnessWorkbench) -> HarnessResult {
        do {
            let g = try graph(w)
            var problems: [JSONValue] = []
            var errors = 0, warnings = 0
            if case .recipe = w {
                let ctx = CheckContext.load(project: project, place: .factory)
                for p in CanvasChecks.run(g, ctx) {
                    if p.severity == .error { errors += 1 } else { warnings += 1 }
                    problems.append(.object(["id": .string(p.id), "check": .string(p.check), "severity": .string(p.severity.rawValue), "message": .string(p.message),
                                             "blocks": .array(p.blocks.map { .string($0) }), "wires": .array(p.wires.map { .string($0) })]))
                }
            } else if case .place(let p) = w {
                for m in designProblems(p) { errors += 1; problems.append(.object(["check": .string(p), "severity": "error", "message": .string(m)])) }
                for p in ShadowRule.problems(g) { errors += 1; problems.append(.object(["check": .string(p.check), "severity": "error", "message": .string(p.message)])) }
            }
            for m in HarnessLayout.problems(project: project) { warnings += 1; problems.append(.object(["check": "harness", "severity": "warning", "message": .string(m)])) }
            events.publish(.checked(workbench: w.description, errors: errors, warnings: warnings))
            return HarnessResult(step: "check", ok: errors == 0, json: .object(["workbench": .string(w.description), "errors": .number(Double(errors)),
                                                                                "warnings": .number(Double(warnings)), "problems": .array(problems)]))
        } catch { return refuse("check", (error as? LocalizedError)?.errorDescription ?? "\(error)", ["workbench": .string(w.description)]) }
    }

    public func save(_ w: HarnessWorkbench) -> HarnessResult {
        guard case .recipe(let id) = w, let entry = graphs[id] else { return refuse("save", "nothing edited on \(w)") }
        if readOnly { return refuse("save", "read-only") }
        do {
            let data = try RecipeCodec().file(from: entry.graph, preserving: entry.original)
            var files: [String] = []
            let rel = String(entry.url.path.dropFirst(project.count + (project.hasSuffix("/") ? 0 : 1)))
            if data != entry.original {
                try data.write(to: entry.url, options: .atomic)
                try LayoutSidecar.write(entry.layout.pruned(to: entry.graph), to: LayoutSidecar.url(for: entry.url))
                files = [rel]
                graphs[id] = (entry.graph, entry.layout, entry.url, data)
                _ = try? ProjectManifest.refresh(project: project, paths: [rel, String(LayoutSidecar.url(for: entry.url).path.dropFirst(project.count + 1))])
            }
            events.publish(.saved(workbench: w.description, files: files))
            return HarnessResult(step: "save", ok: true, json: .object(["workbench": .string(w.description), "files": .array(files.map { .string($0) })]))
        } catch { return refuse("save", (error as? LocalizedError)?.errorDescription ?? "\(error)") }
    }

    public func rehearse(_ w: HarnessWorkbench, sample: String) -> HarnessResult {
        guard case .recipe(let id) = w else { return refuse("rehearse", "Rehearse runs a recipe: \(w) is not one") }
        do {
            let g = try graph(w)
            let s = try RehearseSession.open(projectRoot: project, recipe: id, graph: g, ghosts: g.ghosts)
            let r = try s.rehearse(sample)
            for (i, step) in r.steps.enumerated() { events.publish(.rehearseStep(recipe: id, sample: sample, index: i, block: step.block)) }
            events.publish(.rehearsed(recipe: id, sample: sample, result: r.result))
            let e = JSONEncoder(); e.outputFormatting = [.sortedKeys]
            let json = (try? JSONValue(data: e.encode(r))) ?? .null
            // Hook 4: the verdict in the shape § 6 names, beside the full rehearsal.
            let verdict: JSONValue = .object(["sample": .string(sample), "path": .array(r.steps.map { JSONValue.string($0.block) }),
                                              "outcome": .string(r.actualOutcome), "expected": .string(r.outcomeLabel), "pass": .bool(r.result == "pass")])
            return HarnessResult(step: "rehearse", ok: r.refused.isEmpty, json: .object(["verdict": verdict, "rehearsal": json]))
        } catch { return refuse("rehearse", (error as? LocalizedError)?.errorDescription ?? "\(error)", ["sample": .string(sample)]) }
    }

    public func request(sample: String) -> HarnessResult {
        guard let e = engine else { return refuse("request", "no emulator") }
        guard var body = e.project.requests.first(where: { $0["id"]?.string == sample }) else { return refuse("request", "no sample \(sample) in data/requests/") }
        if case .object(var o) = body { o["expected"] = nil; o["teaches"] = nil; o["id"] = nil; body = .object(o) }
        guard let r = call("POST", "/intake", body) else { return refuse("request", "no emulator") }
        if target != nil, let err = r["error"]?.string { return refuse("request", err, ["sample": .string(sample), "target": .string(targetLine)]) }
        let cid = r["case_id"]?.string
        var c: JSONValue = .null
        if let cid { c = call("POST", "/cases/\(cid)/run") ?? .null; lastCase = cid }
        let decision = r["decision"]?.string ?? r["intake"]?["decision"]?.string
        events.publish(.requested(sample: sample, caseId: cid, decision: decision, recipe: c["recipe"]?.string))
        return HarnessResult(step: "request", ok: cid != nil || decision != nil, json: .object(["sample": .string(sample), "intake": r, "case_id": cid.map { .string($0) } ?? .null,
                                                                                           "target": .string(targetLine),
                                                                                           "state": c["state"] ?? .null, "recipe": c["recipe"] ?? .null,
                                                                                           "path": c["path"]?["hops"] ?? .array([])]))
    }

    public func exam(set: String) -> HarnessResult {
        guard let r = call("POST", "/evals/\(set)/run") else { return refuse("exam", "no emulator") }
        guard r["error"] == nil, r["id"] != nil else { return refuse("exam", r["error"]?.string ?? r["detail"]?.string ?? "the exam did not run", ["set": .string(set), "target": .string(targetLine)]) }
        // A connected runtime says its own mode; one that says nothing is not assumed real (D18).
        let mode = r["mode"]?.string ?? (target == nil ? "emulator (mock)" : "connected (mode not stated)")
        events.publish(.examRan(set: set, passed: r["passed"]?.bool ?? false, mode: mode))
        // LAB-2803: a connected target's real-mode exam is evidence for the package's exam gate, through the same path
        // the app uses (`ExamEvidence.from`, the manifest's bars for the set). Mock, unstated or in-process runs never are.
        var evidenceLine: JSONValue = .null
        if target != nil, mode.lowercased() == "real" {
            let bars = PackageComposer.load(project: project, store: store).bars[set] ?? [:]
            if let ev = ExamEvidence.from(run: r.setting(["eval_set": r["eval_set"] ?? .string(set)]), bars: bars, source: targetLine) {
                evidence.removeAll { $0.run.set == set && $0.source == ev.source }
                evidence.append(ev)
                evidenceLine = .string("\(set) · real · \(ev.source)")
            }
        }
        return HarnessResult(step: "exam", ok: true, json: .object(["set": .string(set), "run": r, "mode": .string(mode), "target": .string(targetLine),
                                                                    "promotes": .bool(!mode.contains("mock") && !mode.contains("not stated")),
                                                                    "evidence": evidenceLine]))
    }

    public func package() -> HarnessResult {
        let c = PackageComposer.load(project: project, evidence: evidence, store: store)
        let gates: [String: GateResult] = ["exam": c.examGate, "package": c.packageGate, "trials": c.trialsGate]
        events.publish(.packaged(version: c.version, gates: gates.mapValues(\.ok)))
        func g(_ r: GateResult) -> JSONValue { .object(["ok": .bool(r.ok), "reasons": .array(r.reasons.map { .string($0) }), "passes": .array(r.passes.map { .string($0) })]) }
        return HarnessResult(step: "package", ok: true, json: .object([
            "name": .string(c.name), "version": .string(c.version), "headline": .string(c.runHeadline),
            "gates": .object(gates.mapValues(g)),
            "targets": .object(Dictionary(uniqueKeysWithValues: PackageComposer.Target.allCases.map { t -> (String, JSONValue) in (t.rawValue, c.blocked(t).map { JSONValue.string($0) } ?? JSONValue.string("open")) })),
            "parts": .array(c.parts.map { .object(["kind": .string($0.kind.rawValue), "name": .string($0.name), "version": .string($0.version), "pinned": .bool($0.pinned)]) }),
            "changes": .array(c.changes.map { .object(["name": .string($0.name), "line": .string($0.line)]) }),
        ]))
    }

    public func freeze(set: String) -> HarnessResult {
        if readOnly { return refuse("freeze", "read-only: copy the project to freeze a golden set") }
        guard let e = engine else { return refuse("freeze", "no emulator") }
        do {
            guard var d = GoldenSetDesign.load(project: project, set: set) else { throw RehearseError("no golden set \(set) in evals/sets/") }
            d.measure(engine: e, project: project)
            let rel = try d.freeze(project: project)
            return HarnessResult(step: "freeze", ok: true, json: .object(["set": .string(set), "file": .string(rel), "measured": d.measuredFrom.map { .string($0) } ?? .null]))
        } catch { return refuse("freeze", (error as? LocalizedError)?.errorDescription ?? "\(error)", ["set": .string(set)]) }
    }

    public func promoteToEmulator() -> HarnessResult {
        var c = PackageComposer.load(project: project, evidence: evidence, store: store)
        do {
            try c.promote(to: .emulator, project: project, readOnly: readOnly)
            events.publish(.promoted(target: "emulator", version: c.version))
            return HarnessResult(step: "promote", ok: true, json: .object(["target": "emulator", "version": .string(c.version)]))
        } catch { return refuse("promote", (error as? LocalizedError)?.errorDescription ?? "\(error)") }
    }

    /// The Harness's end-to-end run on one sample: request → rehearse (the recipe it routed to) → exam (the set that
    /// examines that recipe) → package. One JSON per step, in order.
    public func endToEnd(sample: String, exam set: String? = nil) -> [HarnessResult] {
        var out: [HarnessResult] = []
        let req = request(sample: sample)
        out.append(req)
        let recipe = req.json["recipe"]?.string ?? e2eRecipe(sample)
        if let recipe { out.append(rehearse(.recipe(recipe), sample: sample)) } else { out.append(refuse("rehearse", "\(sample) reached no recipe (intake: \(req.json["intake"]?["decision"]?.string ?? "?"))")) }
        let examSet = set ?? recipe.flatMap(examFor) ?? "intents"
        out.append(exam(set: examSet))
        out.append(package())
        return out
    }

    func e2eRecipe(_ sample: String) -> String? {
        engine?.project.requests.first { $0["id"]?.string == sample }?["expected"]?["recipe"]?.string
    }

    /// The exam set for a recipe: the set whose kind matches (docket recipes → dockets, documents → documents).
    func examFor(_ recipe: String) -> String? {
        let sets = ((try? FileManager.default.contentsOfDirectory(atPath: (project as NSString).appendingPathComponent("evals/sets"))) ?? [])
            .filter { $0.hasSuffix(".yaml") }.map { ($0 as NSString).deletingPathExtension }.sorted()
        if recipe.contains("docket"), sets.contains("dockets") { return "dockets" }
        if recipe.contains("document"), sets.contains("documents") { return "documents" }
        return sets.first
    }
}

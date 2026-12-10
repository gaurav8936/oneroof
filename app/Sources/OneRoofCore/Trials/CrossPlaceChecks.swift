import Foundation

// LAB-2554 · LAB-2555 · LAB-2556 · LAB-2557 · SCN-H3a–d · Cross-place checks X1–X10 (design reference § 22.7.2, D46,
// D60). They hold *between* places, where no single canvas can see: an intent and the recipe it names, a model and the
// package that ships it, an agent and the wire it sits on, a scenario and the things it names. Each is an ordinary
// F2 `CanvasCheck` (id `X<n>`) whose `runProject` reads `CheckContext.crossPlace`, so they share F2's plumbing: one
// context, `CanvasProblem` and `Fix`, the same sorting, the same CLI (`oneroof-check`, section "cross-place") and the
// loader (`SystemProjectChecks.checkAll`, place "Cross-place"). `roof trials check` runs this list alone (§ 22.10).
//
// They run on files, never a run (§ 22.7.2), so they are cheap enough for every save (D46).

/// A cross-place check (§ 22.7.2): a `CanvasCheck` that reads the project's files through `CheckContext.crossPlace`.
public protocol CrossPlaceCheck: CanvasCheck {}

/// The cross-place checks, in order (X1–X10; X11 since Trials T2d).
public enum CrossPlaceChecks {
    public static let standard: [any CanvasCheck] = [
        X1RoutedIntentNamesARecipe(), X2RestrictedIntentEndsAtAPerson(), X3EveryModelIsPinnedInThePackage(),
        X4AgentTypeMatchesItsWire(), X5MockedRolesHaveRecordings(), X6EveryExamHasABar(), X7DataClassesFlow(),
        X8EveryGateAnswerHasAPathAndAPerson(), X9EveryFileMatchesItsSchema(), X10ScenariosNameThingsThatExist(),
        X11RecipesInTheRigArePinned(),   // Trials T2d (LAB-2708), CrossPlaceX11.swift
        X12EveryWriteHasAStandIn(),   // Trials T0i (StandIns.swift)
    ]
    public static var ids: [String] { standard.map(\.id) }

    /// The intake steps a scenario's path may name (`EmulatorEngine.intake`'s trace steps, by name and by block id).
    public static let intakeSteps: Set<String> = {
        let names = ["schema", "input gate", "intent scoring", "refinement", "allowed?", "decision", "intake"]
        return Set(names + names.map { "intake." + $0.replacingOccurrences(of: "?", with: "").replacingOccurrences(of: " ", with: "_") })
    }()
    /// Block kinds a scenario may `avoid` although its recipe has no such block: "never write" stays meaningful when
    /// someone adds a committer later.
    public static let writeKinds: Set<String> = ["committer", "write", "outbox"]
    /// Where a gate answer may send a case besides a block.
    public static let gateEnds: Set<String> = ["finish", "end"]

    public struct Report: Sendable {
        public var project: String
        public var problems: [CanvasProblem]
        /// X5's coverage, one line per mocked model role the scenarios reach ("matcher 527 recordings · keyed by pair").
        public var coverage: [String]
        public var millis: Double
        public var errors: Int { problems.filter { $0.severity == .error }.count }
        public var warnings: Int { problems.count - errors }
        public var ok: Bool { errors == 0 }

        public var text: String {
            var lines = ["\(project): cross-place checks \(CrossPlaceChecks.ids.first!)–\(CrossPlaceChecks.ids.last!): "
                         + (ok ? "clean" : "\(errors) problem(s)") + ", \(warnings) warning(s) · \(String(format: "%.1f", millis)) ms"]
            for p in problems { lines.append("  " + CrossPlaceChecks.line(p)) }
            if !coverage.isEmpty { lines.append("  recordings (X5):"); lines += coverage.map { "    " + $0 } }
            return lines.joined(separator: "\n")
        }

        public var json: JSONValue {
            .object(["project": .string(project), "checks": .array(CrossPlaceChecks.ids.map(JSONValue.string)), "ok": .bool(ok),
                     "errors": .number(Double(errors)), "warnings": .number(Double(warnings)),
                     "problems": .array(problems.map(CrossPlaceChecks.json)), "coverage": .array(coverage.map(JSONValue.string))])
        }
    }

    /// The plain-text line for one problem (the CLI's format, as `ProjectCheckReport.text` writes recipe problems).
    public static func line(_ p: CanvasProblem) -> String {
        "\(p.severity == .error ? "✗" : "!") \(p.check) \(p.message)" + (p.at.isEmpty ? "" : "  [\(p.at.map(\.description).joined(separator: ", "))]")
    }

    public static func json(_ p: CanvasProblem) -> JSONValue {
        .object(["id": .string(p.id), "check": .string(p.check), "severity": .string(p.severity.rawValue),
                 "at": .array(p.at.map { .string($0.description) }), "message": .string(p.message),
                 "fixes": .array(p.fixes.map { .object(["id": .string($0.id), "title": .string($0.title), "safe": .bool($0.safe)]) })])
    }

    /// Run the ten on a context that carries `crossPlace`.
    public static func run(_ ctx: CheckContext, checks: [any CanvasCheck] = standard) -> [CanvasProblem] {
        CanvasChecks.runProject(ctx, checks: checks)
    }

    /// Load the project and run the ten (what `roof trials check` and the loader call).
    public static func run(project: String, place: CheckContext.Place = .factory, schemas: SchemaStore? = SchemaStore.shared) -> Report {
        let t0 = Date()
        let ctx = CheckContext.loadWithCrossPlace(project: project, place: place, schemas: schemas)
        let ps = run(ctx)
        return Report(project: (project as NSString).lastPathComponent, problems: ps, coverage: ctx.crossPlace.map { coverage($0, ctx) } ?? [],
                      millis: Date().timeIntervalSince(t0) * 1000)
    }

    /// The loader's view: one finding per problem (warnings stay ok); a clean project gets one ok line.
    public static func findings(_ r: Report) -> [ProjectFinding] {
        var out = r.problems.map { p -> ProjectFinding in
            let file: String = p.at.lazy.compactMap { if case .file(let f, _) = $0 { return f }; return nil }.first ?? "project"
            return ProjectFinding(ok: p.severity == .warning, file: file, message: "\(p.check) \(p.severity == .warning ? "warning: " : "")\(p.message)")
        }
        if out.allSatisfy(\.ok) { out.append(ProjectFinding(ok: true, file: "project", message: "cross-place checks \(ids.joined(separator: ", ")): no problems")) }
        return out
    }

    // MARK: Shared readings

    /// The recipe a scenario reaches and whether it routes: the scenario's own expectation, else its sample's.
    static func reach(_ s: Scenario, _ f: CrossPlaceFacts) -> (recipe: String?, routes: Bool, sample: JSONValue?) {
        var sample: JSONValue?
        if case .sample(let id, _)? = s.request { sample = f.requests[id] }
        let decision = s.expect.outcome?.decision ?? sample?["expected"]?["decision"]?.string
        let recipe: String? = {
            if let r = s.expect.outcome?.recipe { return r }
            return sample?["expected"]?["recipe"]?.string
        }()
        return (recipe, decision == nil || decision == "route", sample)
    }

    /// Can an agent (or model) allowed `allowed` be shown data of class `c`? Its own class, or a stricter one it may see
    /// (synthetic counts as public).
    static func allows(_ allowed: [String], _ c: String) -> Bool {
        allowed.contains(c) || allowed.contains { ControlsModel.rank($0) >= ControlsModel.rank(c) }
    }

    /// X5's coverage lines.
    public static func coverage(_ f: CrossPlaceFacts, _ ctx: CheckContext) -> [String] {
        X5MockedRolesHaveRecordings().reached(f, ctx).map { r in
            let a = r.agent, rec = f.recordings(r.mock)
            if let why = r.declared { return "\(a): declared, no recordings (\(why))" }
            switch rec.keying {
            case .request, .document, .docket:
                let need = Set(r.uses.compactMap(\.ref)), have = need.intersection(rec.refs)
                return "\(a): \(have.count) of \(need.count) \(rec.keying.rawValue)s the scenarios send are recorded (\(rec.lines) recordings)"
            case .task:
                let need = Set(r.uses.compactMap(\.ref)), have = need.intersection(rec.refs)
                return "\(a): \(have.count) of \(need.count) samples the scenarios send are recorded (\(rec.lines) recordings, keyed by task · block · request text)"
            case .other: return "\(a): \(rec.lines) recordings, keyed by content; each input is checked by the run (I5)"
            case .empty: return "\(a): no recordings"
            }
        }
    }
}

public extension CheckModelRegistry {
    /// Is a model reference pinned, counting the package's pins (`package/manifest.yaml` `models:`)? A bare id is pinned
    /// when the package pins it to a registry version; `id@version` is pinned by its own version (X3 reports a package
    /// pin that disagrees). Without a `models:` section the registry alone decides, as before H3.
    func pin(_ ref: String, packagePins: [String: String]?) -> Pin {
        guard let pins = packagePins, let e = entry(ref), !ref.contains("@") else { return pin(ref) }
        guard let p = pins[e.id], p.lowercased() != "latest" else { return .floating(current: e.current) }
        return e.versions.isEmpty || e.versions.contains(p) ? .pinned : .unknownVersion(p)
    }
}

// MARK: - X1

/// X1 · Every routed intent names a recipe that exists, and whose `use_case` matches.
public struct X1RoutedIntentNamesARecipe: CrossPlaceCheck {
    public let id = "X1"
    public let title = "Every routed intent names a recipe that exists and whose use_case matches"
    public init() {}

    /// LAB-2799: the one-click fix for a new lane routed to a recipe that already serves another use case: the recipe
    /// serves both (`use_cases`), so the lane it already serves keeps working. Listed first, before "Set use_case".
    public static func addUseCase(_ uc: String, to r: CrossPlaceFacts.Recipe) -> Fix {
        var list = r.useCases
        if !list.contains(uc) { list.append(uc) }
        return Fix(id: "X1.add.\(r.id).\(uc)", title: "Add \(uc) to \(r.id)'s use cases", safe: false,
                   action: .file(FileEdit(file: r.file, path: ["use_cases"], value: .array(list.map { .string($0) }))))
    }

    public func runProject(_ ctx: CheckContext) -> [CanvasProblem] {
        guard let f = ctx.crossPlace else { return [] }
        let recipes = f.recipesById
        let ucs = Dictionary(f.useCases.compactMap { u in u["id"]?.string.map { ($0, u) } }, uniquingKeysWith: { a, _ in a })
        var out: [CanvasProblem] = []
        func pick(_ uc: String?) -> String {
            let same = f.recipes.filter { uc == nil || $0.useCase == uc }.map(\.id)
            return same.isEmpty ? f.recipes.map(\.id).joined(separator: ", ") : same.joined(separator: ", ")
        }
        func toPerson(_ iid: String) -> Fix {
            Fix(id: "X1.person.\(iid)", title: "Send \(iid) to a person", safe: false,
                action: .file(FileEdit(file: "intake/intents.json", path: ["intents", "[id=\(iid)]", "decision"], value: .string("person"))))
        }
        for i in f.intents where (i["decision"]?.string ?? "route") == "route" {
            guard let iid = i["id"]?.string else { continue }
            let uc = i["use_case"]?.string
            let at: [GraphRef] = [.file("intake/intents.json", key: "intents[id=\(iid)]")]
            guard let rid = i["recipe"]?.string ?? uc.flatMap({ ucs[$0]?["recipe"]?.string }) else {
                out.append(CanvasProblem(check: id, at: at, message: "intent \(iid) routes, but neither it nor its use case \(uc ?? "(none)") names a recipe",
                                         fixes: [Fix(id: "X1.pick.\(iid)", title: "Pick a recipe (\(pick(uc)))", safe: false, action: .advice), toPerson(iid)]))
                continue
            }
            guard let r = recipes[rid] else {
                out.append(CanvasProblem(check: id, at: at, message: "intent \(iid) routes to \(rid), which is not a recipe in recipes/",
                                         fixes: [Fix(id: "X1.pick.\(iid)", title: "Pick a recipe (\(pick(uc)))", safe: false, action: .advice), toPerson(iid)]))
                continue
            }
            if let uc, let ruc = r.useCase, !r.serves(uc) {
                out.append(CanvasProblem(check: id, at: at + [.file(r.file, key: "use_case")],
                                         message: "intent \(iid) (use case \(uc)) routes to \(rid), whose use_case is \(ruc)",
                                         fixes: [Self.addUseCase(uc, to: r),
                                                 Fix(id: "X1.usecase.\(rid).\(uc)", title: "Set \(rid)'s use_case to \(uc)", safe: false,
                                                     action: .file(FileEdit(file: r.file, path: ["use_case"], value: .string(uc)))),
                                                 Fix(id: "X1.pick.\(iid)", title: "Pick a recipe (\(pick(uc)))", safe: false, action: .advice)]))
            }
        }
        for u in f.useCases {
            guard let uid = u["id"]?.string, let rid = u["recipe"]?.string else { continue }
            let at: [GraphRef] = [.file("intake/use_cases.json", key: "use_cases[id=\(uid)]")]
            if let r = recipes[rid] {
                if let ruc = r.useCase, !r.serves(uid) {
                    out.append(CanvasProblem(check: id, at: at + [.file(r.file, key: "use_case")], message: "use case \(uid) routes to \(rid), whose use_case is \(ruc)",
                                             fixes: [Self.addUseCase(uid, to: r), Fix(id: "X1.usecase.\(rid).\(uid)", title: "Set \(rid)'s use_case to \(uid)", safe: false,
                                                         action: .file(FileEdit(file: r.file, path: ["use_case"], value: .string(uid))))]))
                }
            } else {
                out.append(CanvasProblem(check: id, at: at, message: "use case \(uid) routes to \(rid), which is not a recipe in recipes/",
                                         fixes: [Fix(id: "X1.pick.uc.\(uid)", title: "Pick a recipe (\(pick(uid)))", safe: false, action: .advice)]))
            }
        }
        return out
    }
}

// MARK: - X2

/// X2 · Every restricted intent ends at a person or a refusal, also through restrictions and controls.
public struct X2RestrictedIntentEndsAtAPerson: CrossPlaceCheck {
    public let id = "X2"
    public let title = "Every restricted intent ends at a person or a refusal"
    public init() {}
    static let ends: Set<String> = ["person", "refuse"]

    public func runProject(_ ctx: CheckContext) -> [CanvasProblem] {
        guard let f = ctx.crossPlace else { return [] }
        var out: [CanvasProblem] = []
        let ucs = Dictionary(f.useCases.compactMap { u in u["id"]?.string.map { ($0, u) } }, uniquingKeysWith: { a, _ in a })
        let ids = f.intentIds
        for r in f.restrictions {
            let rid = r["id"]?.string ?? "?"
            let rf = "intake/restrictions.yaml"
            for i in r["intents"]?.array.compactMap(\.string) ?? [] where !ids.contains(i) {
                out.append(CanvasProblem(check: id, at: [.file(rf, key: "restrictions[id=\(rid)]")], message: "restriction \(rid) names \(i), which is not an intent",
                                         fixes: [Fix(id: "X2.pick.\(rid).\(i)", title: "Pick an intent", safe: false, action: .advice)], key: "unknown:\(rid):\(i)"))
            }
            if let d = r["decision"]?.string, !Self.ends.contains(d) {
                out.append(CanvasProblem(check: id, at: [.file(rf, key: "restrictions[id=\(rid)]")], message: "restriction \(rid) says \(d); a restriction ends at a person or a refusal",
                                         fixes: [Fix(id: "X2.restriction.\(rid)", title: "Send it to a person", safe: true,
                                                     action: .file(FileEdit(file: rf, path: ["restrictions", "[id=\(rid)]", "decision"], value: .string("person"))))]))
            }
        }
        for i in f.intents {
            guard let iid = i["id"]?.string else { continue }
            let uc = i["use_case"]?.string
            var why: [String] = []
            if i["restricted"]?.bool == true { why.append("it is marked restricted") }
            if let r = f.restrictions.first(where: { $0["intents"]?.array.compactMap(\.string).contains(iid) ?? false }) { why.append("restriction \(r["id"]?.string ?? "?") names it") }
            if let uc, ucs[uc]?["restricted"]?.bool == true { why.append("its use case \(uc) is restricted") }
            if let uc, ctx.controls?.dataClass(useCase: uc) == "restricted" { why.append("the controls class \(uc) as restricted") }
            guard !why.isEmpty else { continue }
            let at: [GraphRef] = [.file("intake/intents.json", key: "intents[id=\(iid)]")]
            let decision = i["decision"]?.string ?? "route"
            if !Self.ends.contains(decision) {
                out.append(CanvasProblem(check: id, at: at, message: "intent \(iid) is restricted (\(why.joined(separator: "; "))) but its decision is \(decision)",
                                         fixes: [Fix(id: "X2.person.\(iid)", title: "Wire it to a person", safe: true,
                                                     action: .file(FileEdit(file: "intake/intents.json", path: ["intents", "[id=\(iid)]", "decision"], value: .string("person"))))],
                                         key: "decision:\(iid)"))
            }
            if let rid = i["recipe"]?.string {
                out.append(CanvasProblem(check: id, at: at, message: "intent \(iid) is restricted (\(why.joined(separator: "; "))) but names the recipe \(rid)",
                                         fixes: [Fix(id: "X2.clear.\(iid)", title: "Clear its recipe", safe: true,
                                                     action: .file(FileEdit(file: "intake/intents.json", path: ["intents", "[id=\(iid)]", "recipe"], value: .null)))],
                                         key: "recipe:\(iid)"))
            }
        }
        return out
    }
}

// MARK: - X3

/// X3 · Every model a recipe or agent names is in `models.yaml` and pinned in the package (gap 4).
public struct X3EveryModelIsPinnedInThePackage: CrossPlaceCheck {
    public let id = "X3"
    public let title = "Every model a recipe or agent names is in models.yaml and pinned in the package"
    public init() {}
    static let manifest = "package/manifest.yaml"

    public func runProject(_ ctx: CheckContext) -> [CanvasProblem] {
        guard let f = ctx.crossPlace else { return [] }
        // model id → where it is named (file refs) and any explicit `@version`s.
        var named: [String: (refs: [GraphRef], versions: Set<String>, raw: String)] = [:]
        func note(_ ref: String, _ at: GraphRef) {
            let parts = ref.split(separator: "@", maxSplits: 1).map(String.init)
            let key = ctx.registry.entry(ref)?.id ?? parts[0]
            var e = named[key] ?? ([], [], ref)
            e.refs.append(at)
            if parts.count == 2 { e.versions.insert(parts[1]) }
            named[key] = e
        }
        for r in f.recipes {
            for role in r.roleNames { if let m = r.role(role)?["model"]?.string { note(m, .file(r.file, key: "roles.\(role).model")) } }
        }
        for a in f.agents.values.sorted(by: { $0.file < $1.file }) { if let m = a.json["model"]?.string { note(m, .file(a.file, key: "model")) } }
        guard !named.isEmpty else { return [] }
        var out: [CanvasProblem] = []
        let pins = ctx.packageModelPins
        if ctx.package != nil, pins == nil {
            let all = named.keys.sorted().compactMap { m in ctx.registry.entry(m).flatMap { e in e.current.map { (e.id, $0) } } }
            let canPinAll = all.count == named.count
            out.append(CanvasProblem(check: id, at: [.file(Self.manifest, key: "models")],
                                     message: "the package pins no models (no models: in \(Self.manifest)); \(named.count) model(s) are named: \(named.keys.sorted().joined(separator: ", "))",
                                     fixes: canPinAll ? [Fix(id: "X3.pin.all", title: "Pin current (\(all.map { "\($0.0)@\($0.1)" }.joined(separator: ", ")))", safe: true,
                                                             action: .file(FileEdit(file: Self.manifest, path: ["models"], value: .object(Dictionary(uniqueKeysWithValues: all.map { ($0.0, .string($0.1)) })))))]
                                                      : [Fix(id: "X3.versions", title: "Add versions to models.yaml, then pin current", safe: false, action: .advice)],
                                     key: "no-pins"))
        }
        for m in named.keys.sorted() {
            let n = named[m]!
            guard let e = ctx.registry.entry(m) else {
                if !ctx.registry.isEmpty {
                    out.append(CanvasProblem(check: id, at: n.refs, message: "\(n.raw) is named but is not in models.yaml",
                                             fixes: [Fix(id: "X3.pick.\(m)", title: "Pick a model from models.yaml (\(ctx.registry.models.map(\.id).joined(separator: ", ")))", safe: false, action: .advice)],
                                             key: "registry:\(m)"))
                }
                continue
            }
            guard let pins else { continue }
            func pinCurrent() -> [Fix] {
                guard let cur = e.current else { return [Fix(id: "X3.versions.\(m)", title: "Add versions to models.yaml for \(m), then pin current", safe: false, action: .advice)] }
                return [Fix(id: "X3.pin.\(m)", title: "Pin current (\(m)@\(cur))", safe: true, action: .file(FileEdit(file: Self.manifest, path: ["models", m], value: .string(cur))))]
            }
            guard let p = pins[m] else {
                out.append(CanvasProblem(check: id, at: n.refs + [.file(Self.manifest, key: "models")], message: "\(m) is named but the package does not pin it",
                                         fixes: pinCurrent(), key: "unpinned:\(m)"))
                continue
            }
            if p.lowercased() == "latest" || (!e.versions.isEmpty && !e.versions.contains(p)) {
                out.append(CanvasProblem(check: id, at: [.file(Self.manifest, key: "models.\(m)")],
                                         message: p.lowercased() == "latest" ? "the package pins \(m)@latest, which floats" : "the package pins \(m)@\(p), which models.yaml does not list (\(e.versions.joined(separator: ", ")))",
                                         fixes: pinCurrent(), key: "badpin:\(m)"))
            }
            for v in n.versions.sorted() where v != p {
                out.append(CanvasProblem(check: id, at: n.refs + [.file(Self.manifest, key: "models.\(m)")], message: "\(m)@\(v) is named, but the package ships \(m)@\(p)",
                                         fixes: [Fix(id: "X3.ship.\(m).\(v)", title: "Ship \(m)@\(v)", safe: false, action: .file(FileEdit(file: Self.manifest, path: ["models", m], value: .string(v))))],
                                         key: "conflict:\(m):\(v)"))
            }
        }
        for (m, _) in (pins ?? [:]).sorted(by: { $0.key < $1.key }) where !ctx.registry.isEmpty && ctx.registry.entry(m) == nil {
            out.append(CanvasProblem(check: id, at: [.file(Self.manifest, key: "models.\(m)")], message: "the package pins \(m), which is not in models.yaml",
                                     fixes: [Fix(id: "X3.drop.\(m)", title: "Add \(m) to models.yaml", safe: false, action: .advice)], key: "stray:\(m)"))
        }
        return out
    }
}

// MARK: - X4

/// X4 · An agent's type matches the wire it sits on: its type's takes / gives and its declared ports against the
/// stage's typed inputs and outputs (F0a format 3).
public struct X4AgentTypeMatchesItsWire: CrossPlaceCheck {
    public let id = "X4"
    public let title = "An agent's type matches the wire it sits on"
    public init() {}

    static func ports(_ v: JSONValue?) -> [(name: String, type: PortType)] {
        (v?.array ?? []).compactMap { p in p["name"]?.string.map { ($0, PortType(p["type"]?.string ?? "untyped")) } }
    }
    static func shown(_ ps: [(name: String, type: PortType)]) -> String { ps.map { "\($0.name) (\($0.type))" }.joined(separator: ", ") }

    /// Why an agent does not fit a stage (empty = it fits).
    static func misfits(stage s: JSONValue, agent a: JSONValue) -> [String] {
        let ins = ports(s["inputs"]).filter { $0.type != .result }
        let outs = ports(s["outputs"]).filter { $0.type != .result && $0.type != .flag }
        var why: [String] = []
        if let t = a["type"]?.string.flatMap(AgentType.named) {
            let an = "AEIOUaeiou".contains(t.name.first ?? "x") ? "an" : "a"
            let takesAny = t.takes.contains(.any), givesAny = t.gives.contains(.any)
            if !takesAny, !ins.isEmpty, !ins.contains(where: { i in t.takes.contains { i.type.feeds($0) } }) {
                why.append("\(an) \(t.name) takes \(t.takes.map(\.rawValue).joined(separator: ", ")), the stage brings \(shown(ins))")
            }
            if !givesAny, !outs.isEmpty, !outs.contains(where: { o in t.gives.contains { $0.feeds(o.type) } }) {
                why.append("\(an) \(t.name) gives \(t.gives.map(\.rawValue).joined(separator: ", ")), the stage needs \(shown(outs))")
            }
        }
        if a["ports"] != nil {
            let ai = ports(a["ports"]?["inputs"]), ao = ports(a["ports"]?["outputs"])
            for i in ports(s["inputs"]) {
                guard let p = ai.first(where: { $0.name == i.name }) else { why.append("it has no input \(i.name)"); continue }
                if !i.type.feeds(p.type) { why.append("its input \(i.name) takes \(p.type), the stage brings \(i.type)") }
            }
            for o in ports(s["outputs"]) {
                guard let p = ao.first(where: { $0.name == o.name }) else { why.append("it has no output \(o.name)"); continue }
                if !p.type.feeds(o.type) { why.append("its output \(o.name) gives \(p.type), the stage needs \(o.type)") }
            }
        }
        return why
    }

    public func runProject(_ ctx: CheckContext) -> [CanvasProblem] {
        guard let f = ctx.crossPlace else { return [] }
        var out: [CanvasProblem] = []
        for r in f.recipes {
            for s in r.stages {
                guard let sid = s["id"]?.string, let aid = r.agent(of: s) else { continue }
                let at: [GraphRef] = [.file(r.file, key: "stages[id=\(sid)]"), .block(sid)]
                guard let a = f.agents[aid] else {
                    if !f.agents.isEmpty, EngineParts.named(aid) == nil {
                        out.append(CanvasProblem(check: id, at: at, message: "\(r.id): \(sid) is played by \(aid), which has no file in agents/",
                                                 fixes: [Fix(id: "X4.swap.\(r.id).\(sid)", title: "Swap agent", safe: false, action: .advice)], key: "\(r.file):\(sid):missing"))
                    }
                    continue
                }
                let why = Self.misfits(stage: s, agent: a.json)
                guard !why.isEmpty else { continue }
                let fits = f.agents.keys.sorted().filter { Self.misfits(stage: s, agent: f.agents[$0]!.json).isEmpty }
                let kind = a.json["type"]?.string.flatMap(AgentType.named)?.name ?? a.json["type"]?.string ?? "agent"
                let article = "AEIOUaeiou".contains(kind.first ?? "x") ? "an" : "a"
                out.append(CanvasProblem(check: id, at: at, message: "\(r.id): \(sid) is played by \(aid), \(article) \(kind) that does not fit its wire: " + why.joined(separator: "; "),
                                         fixes: [Fix(id: "X4.swap.\(r.id).\(sid)", title: fits.isEmpty ? "Swap agent" : "Swap agent (\(fits.joined(separator: ", ")))", safe: false, action: .advice),
                                                 Fix(id: "X4.stage.\(r.id).\(sid)", title: "Change the stage's ports to the agent's", safe: false, action: .advice)],
                                         key: "\(r.file):\(sid)"))
            }
        }
        return out
    }
}

// MARK: - X5

/// X5 · Every mocked model role has recordings for the inputs the scenarios send (`Recordings.coverage`, read from the
/// files: no run). A role that declares `emulator.no_recordings` is a declared gap, not a hole (LAB-2580), and so is a
/// step a scenario expects as `no recording` or breaks with a fault. Recordings that answer only by request id are a
/// warning (LAB-2646): a request that is not a sample gets the role's fallback. Docket-keyed recordings (the warrant
/// writer's since LAB-2646) answer by content: every sample's docket must be covered; inline requests are run-time (I5).
public struct X5MockedRolesHaveRecordings: CrossPlaceCheck {
    public let id = "X5"
    public let title = "Every mocked model role has recordings for the inputs the scenarios send"
    public init() {}

    struct Use { var scenario: ScenarioID; var stage: String; var ref: String?; var inline: Bool; var declaredByScenario: Bool }
    struct Reached { var agent: String; var file: String; var mock: String; var type: String?; var declared: String?; var uses: [Use] }

    /// Every mocked model role the scenarios reach, with what each scenario sends it.
    func reached(_ f: CrossPlaceFacts, _ ctx: CheckContext) -> [Reached] {
        var by: [String: Reached] = [:]
        func add(_ aid: String, _ use: Use) {
            guard let a = f.agents[aid], let mock = a.json["emulator"]?["mock"]?.string else { return }
            var r = by[aid] ?? Reached(agent: aid, file: a.file, mock: mock, type: a.json["type"]?.string,
                                       declared: a.json["emulator"]?["no_recordings"]?.string.flatMap { $0.isEmpty ? nil : $0 }, uses: [])
            r.uses.append(use)
            by[aid] = r
        }
        let refiners = f.agents.keys.sorted().filter { f.agents[$0]!.json["type"]?.string == "intent-recogniser" }
        for s in f.scenarios.scenarios {
            let (rid, routes, sample) = CrossPlaceChecks.reach(s, f)
            let inline: Bool = { if case .inline? = s.request { return true }; return false }()
            let faults = Set((s.extra["faults"]?.array ?? []).compactMap { $0["at"]?.string })
            let steps = s.expect.extra["path"]?["steps"]?.object ?? [:]
            let llm = s.controls?["llm_refinement"]?.bool ?? ctx.controls?.value("llm_refinement")?.bool ?? false
            if llm { for a in refiners { add(a, Use(scenario: s.id, stage: "refinement", ref: sample?["id"]?.string, inline: inline, declaredByScenario: faults.contains(a))) } }
            guard routes, let rid, let r = f.recipesById[rid] else { continue }
            let docs = (sample?["attachments"]?.array ?? []).filter { $0["kind"]?.string == "document" }.compactMap { $0["ref"]?.string }
            for st in r.stages {
                guard let sid = st["id"]?.string, let aid = r.agent(of: st), let a = f.agents[aid], a.json["emulator"]?["mock"] != nil else { continue }
                let role = r.stageRole(st) ?? sid
                let byScenario = !faults.isDisjoint(with: [sid, role, aid]) || steps[sid]?["mode"]?.string == "no recording" || steps[role]?["mode"]?.string == "no recording"
                let rec = f.recordings(a.json["emulator"]!["mock"]!.string ?? "")
                if rec.keying == .document, !docs.isEmpty {
                    for d in docs { add(aid, Use(scenario: s.id, stage: sid, ref: d, inline: inline, declaredByScenario: byScenario)) }
                } else if rec.keying == .docket {
                    // LAB-2646: keyed by the docket pair's content; a sample names its docket, an inline request is
                    // matched at run time (I5 holds it there).
                    let docket = (sample?["attachments"]?.array ?? []).first { $0["kind"]?.string == "docket_pair" }?["ref"]?.string
                    add(aid, Use(scenario: s.id, stage: sid, ref: docket, inline: inline || docket == nil, declaredByScenario: byScenario))
                } else {
                    add(aid, Use(scenario: s.id, stage: sid, ref: sample?["id"]?.string, inline: inline, declaredByScenario: byScenario))
                }
            }
        }
        return by.keys.sorted().map { by[$0]! }
    }

    public func runProject(_ ctx: CheckContext) -> [CanvasProblem] {
        guard let f = ctx.crossPlace else { return [] }
        var out: [CanvasProblem] = []
        let recordFix = { (aid: String) in Fix(id: "X5.record.\(aid)", title: "Record from a slot", safe: false, action: .advice) }
        let declareFix = { (r: Reached) in
            Fix(id: "X5.declare.\(r.agent)", title: "Declare the gap (emulator.no_recordings, with on_missing)", safe: false,
                action: .file(FileEdit(file: r.file, path: ["emulator", "no_recordings"], value: .string("no recordings yet; a miss follows on_missing"))))
        }
        for r in reached(f, ctx) {
            guard r.declared == nil else { continue }
            let rec = f.recordings(r.mock)
            let open = r.uses.filter { !$0.declaredByScenario }
            guard !open.isEmpty else { continue }
            let at: [GraphRef] = [.file(r.file, key: "emulator.mock"), .file(rec.file, key: nil)]
            if rec.keying == .empty {
                let who = Array(Set(open.map(\.scenario))).sorted()
                out.append(CanvasProblem(check: id, at: at, message: "\(r.agent) has no recordings (\(rec.file)\(rec.exists ? " is empty" : " is missing")), and \(who.count) scenario(s) reach it: \(who.joined(separator: ", "))",
                                         fixes: [recordFix(r.agent), declareFix(r)], key: "empty:\(r.agent)"))
                continue
            }
            if rec.keying == .request {
                let inline = Array(Set(open.filter(\.inline).map(\.scenario))).sorted()
                out.append(CanvasProblem(check: id, severity: .warning, at: at,
                                         message: "\(r.agent)'s \(rec.lines) recordings answer only by request id (LAB-2646): their content keys never match the emulator's facts, so a request that is not a sample gets the fallback (on_missing)"
                                            + (inline.isEmpty ? "" : "; scenarios with their own request: \(inline.joined(separator: ", "))"),
                                         fixes: [recordFix(r.agent)], key: "request-keyed:\(r.agent)"))
            }
            // Escalation readers read only the fields the ladder could not prove: which ones is known only to a run.
            // LAB-3004: task-keyed recordings answer by content; every sample a scenario sends must still be covered.
            guard rec.keying == .request || rec.keying == .task || rec.keying == .docket || (rec.keying == .document && r.type != "escalation-reader") else { continue }
            var missing: [String: [String]] = [:]
            for u in open where !u.inline { if let ref = u.ref, !rec.refs.contains(ref) { missing[ref, default: []].append(u.scenario) } }
            for ref in missing.keys.sorted() {
                let who = Array(Set(missing[ref]!)).sorted()
                out.append(CanvasProblem(check: id, at: at, message: "\(r.agent) has no recording for \(rec.keying.rawValue) \(ref), which \(who.joined(separator: ", ")) send(s)",
                                         fixes: [recordFix(r.agent), declareFix(r)], key: "miss:\(r.agent):\(ref)"))
            }
        }
        return out
    }
}

// MARK: - X6

/// X6 · Every exam the package names exists and has a bar.
public struct X6EveryExamHasABar: CrossPlaceCheck {
    public let id = "X6"
    public let title = "Every exam the package names exists and has a bar"
    public init() {}

    public func runProject(_ ctx: CheckContext) -> [CanvasProblem] {
        guard let f = ctx.crossPlace, case .object(let exams)? = ctx.package?["evals"] else { return [] }
        let mf = X3EveryModelIsPinnedInThePackage.manifest
        var out: [CanvasProblem] = []
        for x in exams.keys.sorted() {
            let at: [GraphRef] = [.file(mf, key: "evals.\(x)")]
            guard let set = f.evalSets[x] else {
                out.append(CanvasProblem(check: id, at: at, message: "the package names the exam \(x), which has no golden set in evals/sets/ (sets: \(f.evalSets.keys.sorted().joined(separator: ", ")))",
                                         fixes: [Fix(id: "X6.set.\(x)", title: "Add the golden set evals/sets/\(x).yaml", safe: false, action: .advice)], key: "noset:\(x)"))
                continue
            }
            let bars = exams[x]!.object, setBars = set.json["must_pass"]?.object ?? [:]
            if bars.isEmpty {
                out.append(CanvasProblem(check: id, at: at, message: "the package's exam \(x) has no bar",
                                         fixes: setBars.isEmpty ? [Fix(id: "X6.bar.\(x)", title: "Add a bar", safe: false, action: .advice)]
                                                                : [Fix(id: "X6.bar.\(x)", title: "Add a bar (the set's own: \(setBars.keys.sorted().joined(separator: ", ")))", safe: true,
                                                                       action: .file(FileEdit(file: mf, path: ["evals", x], value: .object(setBars))))],
                                         key: "nobar:\(x)"))
                continue
            }
            for k in bars.keys.sorted() where bars[k]?.double == nil {
                out.append(CanvasProblem(check: id, at: [.file(mf, key: "evals.\(x).\(k)")], message: "the package's bar \(k) for \(x) is not a number",
                                         fixes: [Fix(id: "X6.num.\(x).\(k)", title: "Add a bar", safe: false, action: .advice)], key: "nan:\(x):\(k)"))
            }
            for k in bars.keys.sorted() where !setBars.isEmpty && setBars[k] == nil {
                out.append(CanvasProblem(check: id, at: [.file(mf, key: "evals.\(x).\(k)"), .file(set.file, key: "must_pass")],
                                         message: "the package's bar \(k) for \(x) is not one of the set's bars (\(setBars.keys.sorted().joined(separator: ", ")))",
                                         fixes: [Fix(id: "X6.metric.\(x).\(k)", title: "Add a bar to the set", safe: false, action: .advice)], key: "metric:\(x):\(k)"))
            }
        }
        return out
    }
}

// MARK: - X7

/// X7 · Data classes flow: use case → recipe → agent `permissions.data_classes` → model `data_classes` and `serving`.
/// One problem per recipe, at the first block where the flow breaks (and the wire into it).
public struct X7DataClassesFlow: CrossPlaceCheck {
    public let id = "X7"
    public let title = "Data classes flow from use case to recipe, agent and model"
    public init() {}

    public func runProject(_ ctx: CheckContext) -> [CanvasProblem] {
        guard let f = ctx.crossPlace else { return [] }
        var out: [CanvasProblem] = []
        for r in f.recipes {
            guard let cls = r.json["data_class"]?.string ?? r.useCase.flatMap({ ctx.controls?.dataClass(useCase: $0) }) else { continue }
            for s in r.stages {
                guard let sid = s["id"]?.string, let role = r.stageRole(s) else { continue }
                let aid = r.role(role)?["agent"]?.string
                let agent = aid.flatMap { f.agents[$0]?.json }
                var why: String?
                if let a = agent, let allowed = a["permissions"]?["data_classes"]?.array.compactMap(\.string), !CrossPlaceChecks.allows(allowed, cls) {
                    why = "agent \(aid!) may see \(allowed.joined(separator: ", ")), not \(cls)"
                } else if let m = r.role(role)?["model"]?.string ?? agent?["model"]?.string, let e = ctx.registry.entry(m) {
                    if !e.dataClasses.isEmpty, !CrossPlaceChecks.allows(e.dataClasses, cls) { why = "model \(e.id) may hold \(e.dataClasses.joined(separator: ", ")), not \(cls)" }
                    else if cls == "restricted", e.isHosted { why = "model \(e.id) is hosted (\(e.serving.isEmpty ? e.kind : e.serving)), and restricted data never leaves" }
                }
                guard let why else { continue }
                let wire = r.transitions.first { $0["to"]?.string == sid }.flatMap { t in t["id"]?.string ?? t["from"]?.string.map { "\($0)>\(sid)" } }
                let open = ctx.registry.models.filter { !$0.isHosted && $0.kind != "code" && ($0.dataClasses.isEmpty || CrossPlaceChecks.allows($0.dataClasses, cls)) }.map(\.id)
                out.append(CanvasProblem(check: id, at: [.file(r.file, key: "stages[id=\(sid)]"), .block(sid)] + (wire.map { [.wire($0)] } ?? []),
                                         message: "\(r.id) carries \(cls) data (use case \(r.useCase ?? "?")); it stops at \(sid): \(why)",
                                         fixes: [Fix(id: "X7.swap.\(r.id).\(sid)", title: open.isEmpty ? "Swap to an open-weight model" : "Swap to an open-weight model (\(open.joined(separator: ", ")))", safe: false, action: .advice)],
                                         key: r.file))
                break
            }
        }
        return out
    }
}

// MARK: - X8

/// X8 · Every gate's every answer has a path, and someone in the cast to give it.
public struct X8EveryGateAnswerHasAPathAndAPerson: CrossPlaceCheck {
    public let id = "X8"
    public let title = "Every gate's every answer has a path and someone in the cast to give it"
    public init() {}

    public func runProject(_ ctx: CheckContext) -> [CanvasProblem] {
        guard let f = ctx.crossPlace else { return [] }
        var out: [CanvasProblem] = []
        // Trials T0f: a cast member with `plays:` answers only those gates.
        let castEntries = f.cast?["people"]?.array ?? []
        for r in f.recipes {
            let blocks = r.blockNames
            for g in r.gates {
                guard let gid = g["id"]?.string else { continue }
                let castPeople = Set(castEntries.filter { p in
                    guard let plays = p["plays"], plays != .null else { return true }
                    return (plays.string.map { [$0] } ?? plays.array.compactMap(\.string)).contains(gid)
                }.compactMap { $0["who"]?.string })
                let at: [GraphRef] = [.file(r.file, key: "gates[id=\(gid)]"), .block(gid)]
                for a in g["answers"]?.array.compactMap(\.string) ?? [] {
                    let viaWire = r.transitions.first { $0["from"]?.string == gid && $0["when"]?["gate_answer"]?.string == a }?["to"]?.string
                    // LAB-2820: a gate's `next:` is approve's path (RecipeGateV2.target(of:), as the engine walks it).
                    guard let to = g["on_\(a)"]?.string ?? viaWire ?? (a == "approve" ? g["next"]?.string : nil) else {
                        out.append(CanvasProblem(check: id, at: at, message: "\(r.id): gate \(gid)'s answer \(a) has no path (no on_\(a), no wire)",
                                                 fixes: [Fix(id: "X8.wire.\(r.id).\(gid).\(a)", title: "Add a transition for \(a)", safe: false, action: .advice)], key: "\(r.file):\(gid):\(a)"))
                        continue
                    }
                    if !blocks.contains(to) && !CrossPlaceChecks.gateEnds.contains(to) {
                        out.append(CanvasProblem(check: id, at: at, message: "\(r.id): gate \(gid)'s answer \(a) goes to \(to), which is not a block, finish or end",
                                                 fixes: [Fix(id: "X8.wire.\(r.id).\(gid).\(a)", title: "Add a transition for \(a)", safe: false, action: .advice)], key: "\(r.file):\(gid):\(a)"))
                    }
                }
                guard f.cast != nil else { continue }
                // Who may answer: the team's role card or person the gate names; without a team, anyone on the register.
                let who = g["who"]?.string ?? g["asks"]?.string ?? ""
                var can: Set<String>
                switch ctx.team?.resolve(who) {
                case .role(let card)?: can = Set(card.people)
                case .person(let p)?: can = [p.id]
                case nil: can = ctx.team == nil ? f.people(nil) : []
                }
                guard !can.isEmpty else { continue }  // an unresolved Who is C8's problem
                if can.isDisjoint(with: castPeople) {
                    out.append(CanvasProblem(check: id, at: at + [.file(f.castFile ?? Cast.file, key: "people")],
                                             message: "\(r.id): nobody in the cast can answer gate \(gid) (it asks \(who.isEmpty ? "nobody" : who): \(can.sorted().joined(separator: ", ")))",
                                             fixes: [Fix(id: "X8.cast.\(r.id).\(gid)", title: "Add \(can.sorted().first!) to the cast", safe: false, action: .advice)], key: "\(r.file):\(gid):cast"))
                }
            }
        }
        return out
    }
}

// MARK: - X9

/// X9 · Every file matches its schema (contract tests at the file boundary, § 22.7.4).
public struct X9EveryFileMatchesItsSchema: CrossPlaceCheck {
    public let id = "X9"
    public let title = "Every file matches its schema"
    public init() {}
    /// At most this many violations per file are listed (the first ones, in file order); the count says how many more.
    public static let perFile = 5

    public func runProject(_ ctx: CheckContext) -> [CanvasProblem] {
        guard let f = ctx.crossPlace else { return [] }
        guard let store = f.schemas else {
            return [CanvasProblem(check: id, severity: .warning, at: [], message: "no schemas found (set ONEROOF_SCHEMAS, or run from a checkout or the app); files were not checked", key: "no-schemas")]
        }
        let open = Fix(id: "X9.yaml", title: "Open in YAML", safe: false, action: .advice)
        let rels = f.parsed.keys.sorted()
        final class Box: @unchecked Sendable { var out: [[CanvasProblem]]; let lock = NSLock(); init(_ n: Int) { out = Array(repeating: [], count: n) } }
        let box = Box(rels.count)
        // One file per worker: the files are independent, and X9 is the one check that reads everything.
        DispatchQueue.concurrentPerform(iterations: rels.count) { i in
            let ps = problems(rels[i], f.parsed[rels[i]]!, store, open)
            box.lock.lock(); box.out[i] = ps; box.lock.unlock()
        }
        return box.out.flatMap { $0 }
    }

    func problems(_ rel: String, _ value: Result<JSONValue, CrossPlaceFacts.ParseFailure>, _ store: SchemaStore, _ open: Fix) -> [CanvasProblem] {
        var out: [CanvasProblem] = []
        guard let entry = store.schema(for: rel) else { return [] }
        switch value {
        case .failure(let e):
            out.append(CanvasProblem(check: id, at: [.file(rel, key: nil)], message: "\(rel) does not read: \(e.message)", fixes: [open], key: rel))
        case .success(let v):
            var vs: [SchemaViolation] = []
            if rel.hasSuffix(".jsonl") {
                for (i, row) in v.array.enumerated() { vs += entry.validator.validate(row).map { SchemaViolation(path: "line \(i + 1)" + ($0.path == "(top)" ? "" : " \($0.path)"), message: $0.message) } }
            } else {
                vs = entry.validator.validate(v)
            }
            for x in vs.prefix(Self.perFile) {
                out.append(CanvasProblem(check: id, at: [.file(rel, key: x.path)], message: "\(rel): \(x.path): \(x.message) (schema \(entry.name))", fixes: [open], key: "\(rel)#\(x.path)#\(x.message)"))
            }
            if vs.count > Self.perFile {
                out.append(CanvasProblem(check: id, at: [.file(rel, key: nil)], message: "\(rel): \(vs.count - Self.perFile) more schema problem(s) (schema \(entry.name))", fixes: [open], key: "\(rel)#more"))
            }
        }
        return out
    }
}

// MARK: - X10

/// X10 · Every scenario names things that exist: sample, intents, use case, recipe, queue, reviewer, people, gates,
/// blocks and wires in `path`, fault targets; the cast and the suite's smoke list too.
public struct X10ScenariosNameThingsThatExist: CrossPlaceCheck {
    public let id = "X10"
    public let title = "Every scenario names things that exist"
    public init() {}

    public func runProject(_ ctx: CheckContext) -> [CanvasProblem] {
        guard let f = ctx.crossPlace else { return [] }
        var out: [CanvasProblem] = []
        func add(_ file: String, _ key: String, _ msg: String, _ choices: [String]) {
            let list = choices.sorted().prefix(12).joined(separator: ", ")
            out.append(CanvasProblem(check: id, at: [.file(file, key: key)], message: msg,
                                     fixes: [Fix(id: "X10.pick.\(file).\(key)", title: choices.isEmpty ? "Pick from the list" : "Pick from the list (\(list))", safe: false, action: .advice)],
                                     key: "\(file)#\(key)#\(msg)"))
        }
        for (file, msg) in f.scenarios.problems.sorted(by: { $0.key < $1.key }) {
            out.append(CanvasProblem(check: id, at: [.file(f.scenarioFiles[file] ?? file, key: nil)], message: "\(f.scenarioFiles[file] ?? file) does not load: \(msg)", key: "load:\(file)"))
        }
        let people = f.people(ctx.team), queues = f.queues(ctx.team)
        let allBlocks = f.recipes.reduce(into: Set<String>()) { $0.formUnion($1.blockNames) }
        let agentIds = Set(f.agents.keys)
        let scenarioIds = Set(f.scenarios.scenarios.map(\.id)).union(f.scenarioFiles.keys)
        for s in f.scenarios.scenarios {
            let file = f.scenarioFiles[s.id] ?? "\(f.layout.scenariosFolder)/\(s.id).yaml"
            let (rid, routes, _) = CrossPlaceChecks.reach(s, f)
            let recipe = rid.flatMap { f.recipesById[$0] }
            let blocks = (routes ? recipe?.blockNames : nil) ?? allBlocks
            if case .sample(let sid, _)? = s.request, f.requests[sid] == nil {
                add(file, "request.sample", "\(s.id): the sample \(sid) is not in data/requests/", Array(f.requests.keys))
            }
            if let uc = s.traces?.useCase, !f.useCases.isEmpty, !f.useCaseIds.contains(uc) {
                add(file, "traces.use_case", "\(s.id): the use case \(uc) does not exist", Array(f.useCaseIds))
            }
            for i in (s.traces?.intents ?? []) + (s.expect.outcome?.intentsPresent ?? []) where !f.intents.isEmpty && !f.intentIds.contains(i) {
                add(file, "intents", "\(s.id): the intent \(i) does not exist", Array(f.intentIds))
            }
            if let r = s.expect.outcome?.recipe ?? nil, f.recipesById[r] == nil {
                add(file, "expect.outcome.recipe", "\(s.id): the recipe \(r) is not in recipes/", f.recipes.map(\.id))
            }
            if let q = s.expect.outcome?.review?.queue, !queues.isEmpty, !queues.contains(q) {
                add(file, "expect.outcome.review.queue", "\(s.id): the queue \(q) is nobody's", Array(queues))
            }
            if let p = s.expect.outcome?.review?.reviewer, !people.isEmpty, !people.contains(p) {
                add(file, "expect.outcome.review.reviewer", "\(s.id): the reviewer \(p) is not on the team", Array(people))
            }
            let gateRecipes: [CrossPlaceFacts.Recipe] = (routes ? recipe.map { [$0] } : nil) ?? f.recipes
            let gates = Set(gateRecipes.flatMap { $0.gates.compactMap { $0["id"]?.string } })
            for (i, p) in (s.extra["people"]?.array ?? []).enumerated() {
                if let w = p["who"]?.string, !people.isEmpty, !people.contains(w) { add(file, "people[\(i)].who", "\(s.id): \(w) is not on the team", Array(people)) }
                if let at = p["at"]?.string, !gates.isEmpty, !gates.contains(at) { add(file, "people[\(i)].at", "\(s.id): \(at) is not a gate of \(rid ?? "its recipe")", Array(gates)) }
            }
            let path = s.expect.extra["path"]
            let stepOK = { (n: String) in blocks.contains(n) || CrossPlaceChecks.intakeSteps.contains(n) }
            for n in path?["passes"]?.array.compactMap(\.string) ?? [] where !stepOK(n) {
                add(file, "expect.path.passes", "\(s.id): passes \(n), which is not a block of \(rid ?? "any recipe") or an intake step", Array(blocks))
            }
            for n in path?["avoids"]?.array.compactMap(\.string) ?? [] where !stepOK(n) && !allBlocks.contains(n) && !CrossPlaceChecks.writeKinds.contains(n) {
                add(file, "expect.path.avoids", "\(s.id): avoids \(n), which is not a block, an intake step or a write kind (\(CrossPlaceChecks.writeKinds.sorted().joined(separator: ", ")))", Array(allBlocks))
            }
            for n in (path?["steps"]?.object.keys.sorted() ?? []) where !stepOK(n) {
                add(file, "expect.path.steps.\(n)", "\(s.id): a step \(n), which is not a block of \(rid ?? "any recipe") or an intake step", Array(blocks))
            }
            let wireIds = (routes ? recipe?.wireIds : nil) ?? f.recipes.reduce(into: Set<String>()) { $0.formUnion($1.wireIds) }
            for (i, w) in (path?["wires"]?.array ?? []).enumerated() {
                if let wid = w["id"]?.string, !wireIds.contains(wid) { add(file, "expect.path.wires[\(i)].id", "\(s.id): the wire \(wid) does not exist", Array(wireIds)) }
                for end in ["from", "to"] {
                    if let b = w[end]?.string, !blocks.contains(b) && !CrossPlaceChecks.gateEnds.contains(b) {
                        add(file, "expect.path.wires[\(i)].\(end)", "\(s.id): a wire \(end) \(b), which is not a block of \(rid ?? "any recipe")", Array(blocks))
                    }
                }
            }
            for (i, flt) in (s.extra["faults"]?.array ?? []).enumerated() {
                guard let at = flt["at"]?.string else { continue }
                let registerFiles: Set<String> = ["reviewers", "obligations", "projects", "profile", "vendors"]
                switch flt["kind"]?.string {
                case "person_away"?:
                    // Trials T6a: a person who never answers is someone on the team.
                    if !people.isEmpty, !people.contains(at) { add(file, "faults[\(i)].at", "\(s.id): a person_away fault at \(at), who is not on the team", Array(people)) }
                case "poisoned_document"?:
                    // Trials T6a: the request's text, a docket or an attached file (by place or by the sample's ref).
                    var places: Set<String> = ["input", "request", "text", "docket", "attachment", "document"]
                    if case .sample(let sid, _)? = s.request {
                        for a in f.requests[sid]?["attachments"]?.array ?? [] { if let r = a["ref"]?.string { places.insert(r) } }
                    }
                    if !places.contains(at) { add(file, "faults[\(i)].at", "\(s.id): a poisoned_document fault at \(at), which is not the input, a docket or an attached file", Array(places)) }
                default:
                    let ok = blocks.contains(at) || agentIds.contains(at) || CrossPlaceChecks.writeKinds.contains(at)
                        || (flt["kind"]?.string == "register_miss" && registerFiles.contains(at))
                    if !ok { add(file, "faults[\(i)].at", "\(s.id): a fault at \(at), which is not a block, role or agent of \(rid ?? "any recipe")", Array(blocks)) }
                }
            }
            // Trials T6a: a fault story says what safe means (D79), and it reads.
            if !(s.extra["faults"]?.array ?? []).isEmpty {
                if let sm = s.extra["safe_means"], sm != .null {
                    do { _ = try SafeMeans.from(sm) } catch { add(file, "safe_means", "\(s.id): safe_means does not read: \((error as? LocalizedError)?.errorDescription ?? "\(error)")", []) }
                } else {
                    add(file, "safe_means", "\(s.id): a fault story says what safe means (safe_means: {says, probes})", [])
                }
            }
        }
        if let c = f.cast, let cf = f.castFile {
            let allGates = Set(f.recipes.flatMap { $0.gates.compactMap { $0["id"]?.string } })
            for (i, p) in (c["people"]?.array ?? []).enumerated() {
                if let w = p["who"]?.string, !people.isEmpty, !people.contains(w) { add(cf, "people[\(i)].who", "the cast names \(w), who is not on the team", Array(people)) }
                // Trials T0f: the gates a person plays exist; the rules read (a rule that does not is a load problem of the run).
                let plays = p["plays"].map { $0.string.map { [$0] } ?? $0.array.compactMap(\.string) } ?? []
                for g in plays where !allGates.isEmpty && !allGates.contains(g) {
                    add(cf, "people[\(i)].plays", "the cast says \(p["who"]?.string ?? "someone") plays \(g), which is not a gate of any recipe", Array(allGates))
                }
                do { _ = try CastMember.from(p, "people[\(i)]") } catch {
                    add(cf, "people[\(i)].rules", "the cast entry does not read: " + ((error as? LocalizedError)?.errorDescription ?? "\(error)"), [])
                }
            }
        }
        // Trials T0d: the old layout is read for one release, read-only; say how to move it (a warning, never an error).
        if f.layout == .legacy {
            out.append(CanvasProblem(check: id, severity: .warning, at: [.file(TrialsLayout.legacyFolder, key: nil)],
                                     message: "the trials are in the old scenarios/ folder, read-only since Trials T0d: run `\(TrialsLayout.migrateCommand)` to move them to trials/",
                                     key: "layout:legacy"))
        } else if f.ignoredLegacyFolder {
            out.append(CanvasProblem(check: id, severity: .warning, at: [.file(TrialsLayout.legacyFolder, key: nil)],
                                     message: "scenarios/ is ignored because trials/ exists: move what is left in it into trials/ by hand",
                                     key: "layout:both"))
        }
        if let suite = f.suite {
            for sid in suite["smoke"]?.array.compactMap(\.string) ?? [] where !scenarioIds.contains(sid) {
                add(f.suiteFile ?? f.layout.suitesStem + ".yaml", "smoke", "the suite's smoke list names \(sid), which is not a scenario", Array(scenarioIds))
            }
            // Trials T3a: every id, code and set a trial set names exists.
            if suite["sets"] != nil, let sets = try? TrialSuites.decode(suite) {
                let file = f.suiteFile ?? f.layout.suitesStem + ".yaml"
                for u in sets.unknownNames(scenarios: f.scenarios.scenarios) {
                    let what = u.key == "select.sets" ? "set" : u.key == "select.codes" ? "code" : "scenario"
                    let choices = u.key == "select.sets" ? sets.sets.map(\.id) : u.key == "select.codes" ? f.scenarios.scenarios.compactMap { $0.extra["code"]?.string } : Array(scenarioIds)
                    add(file, "sets.\(u.set).\(u.key)", "the trial set \(u.set) names the \(what) \(u.name), which is not there", choices)
                }
            }
        }
        return out
    }
}

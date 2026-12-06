import Foundation

// LAB-2636 · V2 F9 batch 2 (build plan item 58; gap analysis W4, § 2 #16, screen table row AgentsSystem; V1 screen 03-4
// "Agents · System" models) · The model catalogue as a workbench (Agents › Build › Models). Each model in `models.yaml`
// is a block in its kind's lane (closed · open-weight · classic · code and rules) showing its serving, versions and cost
// tier; the data classes are *zones* on the right, and a wire joins a model to every zone it may enter (its
// `data_classes`). A hosted model (closed, or served through a gateway or API) cannot enter the restricted zone (C2):
// the drop, the toggle and a serving change that would make a restricted model hosted are all refused with C2's reason.
//
// The gateway sits on the left: a **fallback ladder** per hosted model ("if Sonnet is down, then Haiku, then Kimi") and
// a **circuit-breaker block** ("opens after 3 rate limits in 60 s, tries again after 120 s"). A rung may only be a model
// that may see every class the model above it sees, so a fallback never widens where data goes. `GatewayBreaker`
// replays a list of call outcomes through the ladder and the breaker; it calls no model (One Roof never calls a paid
// model in a test or on the emulator).
//
// The file stays `models.yaml` (H3's registry, `CheckModelRegistry` reads `id`, `kind`, `serving`, `data_classes`,
// `versions`); `cost_tier` was already there, and `gateway` is one additive top-level key.

public struct CatalogueModel: Equatable, Sendable, Identifiable {
    public var id: String
    /// closed · open-weight · classic · code.
    public var kind: String
    public var costTier: String?
    public var serving: String
    public var dataClasses: [String]
    public var versions: [String]
    /// Keys the catalogue does not edit, kept as they are (sorted after the known ones).
    public var extra: [String: JSONValue]

    public init(id: String, kind: String, costTier: String? = nil, serving: String = "", dataClasses: [String] = [], versions: [String] = [], extra: [String: JSONValue] = [:]) {
        self.id = id; self.kind = kind; self.costTier = costTier; self.serving = serving; self.dataClasses = dataClasses; self.versions = versions; self.extra = extra
    }

    public var entry: ModelEntry { ModelEntry(id: id, kind: kind, serving: serving, dataClasses: dataClasses, versions: versions) }
    /// Someone else runs it: data sent to it leaves the boundary (C2).
    public var isHosted: Bool { entry.isHosted }
    /// The strictest class it may see.
    public var strictest: String? { dataClasses.max { ControlsModel.rank($0) < ControlsModel.rank($1) } }
    /// May it see `cls`? (synthetic counts as public.)
    public func sees(_ cls: String) -> Bool {
        dataClasses.contains(cls) || (cls == "synthetic" && dataClasses.contains("public")) || (cls == "public" && dataClasses.contains("synthetic"))
    }
}

/// A fallback ladder: the model a gateway call goes to first, then each rung in turn.
public struct FallbackLadder: Equatable, Sendable, Identifiable {
    public var primary: String
    public var rungs: [String]
    public var id: String { primary }
    public init(primary: String, rungs: [String]) { self.primary = primary; self.rungs = rungs }
    public var all: [String] { [primary] + rungs }
}

/// The gateway's circuit breaker: after `opensAfter` failures of the kinds in `on` within `withinSeconds`, calls skip a
/// model for `retryAfterSeconds`, then one call tries it again.
public struct CircuitBreaker: Equatable, Sendable {
    public var opensAfter: Int
    public var withinSeconds: Double
    public var retryAfterSeconds: Double
    public var on: [String]
    public static let failureKinds = ["rate_limit", "timeout", "server_error"]
    public init(opensAfter: Int = 3, withinSeconds: Double = 60, retryAfterSeconds: Double = 120, on: [String] = ["rate_limit", "timeout", "server_error"]) {
        self.opensAfter = opensAfter; self.withinSeconds = withinSeconds; self.retryAfterSeconds = retryAfterSeconds; self.on = on
    }
    public var line: String {
        "opens after \(opensAfter) \(on == ["rate_limit"] ? "rate limits" : "failures") in \(C13NestedBudgetsFit.fmt(withinSeconds)) s · retries after \(C13NestedBudgetsFit.fmt(retryAfterSeconds)) s"
    }
}

/// Replays call outcomes through a ladder and its breaker (no model is called): which model served each call.
public struct GatewayBreaker {
    public struct Call: Equatable, Sendable {
        public var at: Double
        /// The outcome each model would give at that time ("ok" when absent).
        public var outcome: [String: String]
        public init(at: Double, outcome: [String: String] = [:]) { self.at = at; self.outcome = outcome }
    }
    public struct Served: Equatable, Sendable {
        public var at: Double
        public var model: String?
        /// Models skipped because their breaker was open.
        public var skipped: [String]
        /// Models tried that failed.
        public var failed: [String]
    }

    public var ladder: FallbackLadder
    public var breaker: CircuitBreaker
    var failures: [String: [Double]] = [:]
    var openUntil: [String: Double] = [:]

    public init(ladder: FallbackLadder, breaker: CircuitBreaker) { self.ladder = ladder; self.breaker = breaker }

    public func isOpen(_ model: String, at t: Double) -> Bool { (openUntil[model] ?? -.infinity) > t }

    public mutating func call(_ c: Call) -> Served {
        var skipped: [String] = [], failed: [String] = []
        for m in ladder.all {
            if isOpen(m, at: c.at) { skipped.append(m); continue }
            let o = c.outcome[m] ?? "ok"
            if o == "ok" { failures[m] = []; return Served(at: c.at, model: m, skipped: skipped, failed: failed) }
            failed.append(m)
            guard breaker.on.contains(o) else { continue }
            var f = (failures[m] ?? []).filter { c.at - $0 < breaker.withinSeconds }
            f.append(c.at)
            failures[m] = f
            if f.count >= breaker.opensAfter { openUntil[m] = c.at + breaker.retryAfterSeconds; failures[m] = [] }
        }
        return Served(at: c.at, model: nil, skipped: skipped, failed: failed)
    }

    public mutating func run(_ calls: [Call]) -> [Served] { calls.map { call($0) } }
}

public struct ModelCatalogueDesign: Equatable, Sendable {
    public static let file = "models.yaml"
    public static let kinds = ["closed", "open-weight", "classic", "code"]
    public static let zones = ["public", "confidential", "restricted"]
    public static let costTiers = ["free", "lowest", "low", "medium", "high"]
    public static let servings = ["gateway", "inference-server", "onnx-cpu", "in-process"]

    public var models: [CatalogueModel]
    public var ladders: [FallbackLadder]
    public var breaker: CircuitBreaker?
    public var readOnly: Bool
    public var projectName: String
    /// Every model a recipe role or agent file names (the catalogue refuses to remove one in use).
    public var inUse: [String: [String]]

    public struct Refusal: Error, LocalizedError, Equatable { public var message: String; public var errorDescription: String? { message } }

    public init(models: [CatalogueModel], ladders: [FallbackLadder] = [], breaker: CircuitBreaker? = nil, readOnly: Bool = false, projectName: String = "",
                inUse: [String: [String]] = [:]) {
        self.models = models; self.ladders = ladders; self.breaker = breaker; self.readOnly = readOnly; self.projectName = projectName; self.inUse = inUse
    }

    public static func kindTitle(_ k: String) -> String {
        switch k { case "closed": return "Closed"; case "open-weight": return "Open-weight"; case "classic": return "Classic"; default: return "Code and rules" }
    }
    public static func servingLine(_ k: String) -> String {
        switch k { case "closed": return "hosted API (gateway)"; case "open-weight": return "own GPU (vLLM, llama.cpp)"; case "classic": return "CPU (ONNX)"; default: return "in process" }
    }
    public static func defaultServing(_ kind: String) -> String {
        switch kind { case "closed": return "gateway"; case "open-weight": return "inference-server"; case "classic": return "onnx-cpu"; default: return "in-process" }
    }

    // MARK: Reading

    public static func parse(_ v: JSONValue) -> (models: [CatalogueModel], ladders: [FallbackLadder], breaker: CircuitBreaker?) {
        let known: Set<String> = ["id", "kind", "cost_tier", "serving", "data_classes", "versions"]
        let ms: [CatalogueModel] = (v["models"]?.array ?? []).compactMap { m in
            guard let id = m["id"]?.string else { return nil }
            var extra: [String: JSONValue] = [:]
            for (k, x) in m.object where !known.contains(k) { extra[k] = x }
            return CatalogueModel(id: id, kind: m["kind"]?.string ?? "closed", costTier: m["cost_tier"]?.string, serving: m["serving"]?.string ?? "",
                                  dataClasses: m["data_classes"]?.array.compactMap(\.string) ?? [], versions: m["versions"]?.array.compactMap(\.string) ?? [], extra: extra)
        }
        let g = v["gateway"]
        let ls: [FallbackLadder] = (g?["ladders"]?.array ?? []).compactMap { l in
            guard let p = l["for"]?.string else { return nil }
            return FallbackLadder(primary: p, rungs: l["then"]?.array.compactMap(\.string) ?? [])
        }
        let b = g?["breaker"].flatMap { b -> CircuitBreaker? in
            guard b != .null else { return nil }
            return CircuitBreaker(opensAfter: Int(b["opens_after"]?.double ?? 3), withinSeconds: b["within_s"]?.double ?? 60,
                                  retryAfterSeconds: b["retry_after_s"]?.double ?? 120, on: b["on"]?.array.compactMap(\.string) ?? CircuitBreaker.failureKinds)
        }
        return (ms, ls, b)
    }

    public static func load(project: String, readOnly: Bool? = nil) -> ModelCatalogueDesign {
        let sys = SystemProjectChecks.read(project, "system.yaml")
        let p: (models: [CatalogueModel], ladders: [FallbackLadder], breaker: CircuitBreaker?) = SystemProjectChecks.read(project, file).map(parse) ?? ([], [], nil)
        var use: [String: [String]] = [:]
        let fm = FileManager.default
        for dir in ["recipes", "agents"] {
            let d = (project as NSString).appendingPathComponent(dir)
            for f in ((try? fm.contentsOfDirectory(atPath: d)) ?? []).filter({ $0.hasSuffix(".yaml") }).sorted() {
                guard let v = SystemProjectChecks.read(project, "\(dir)/\(f)") else { continue }
                let name = (f as NSString).deletingPathExtension
                var ms: [String] = []
                if let m = v["model"]?.string { ms.append(m) }
                for (_, r) in v["roles"]?.object ?? [:] { if let m = r["model"]?.string { ms.append(m) } }
                for m in ms { use[m.split(separator: "@").first.map(String.init) ?? m, default: []].append("\(dir)/\(name)") }
            }
        }
        return ModelCatalogueDesign(models: p.models, ladders: p.ladders, breaker: p.breaker, readOnly: readOnly ?? (sys?["read_only"]?.bool ?? false),
                                    projectName: sys?["name"]?.string ?? (project as NSString).lastPathComponent, inUse: use.mapValues { Array(Set($0)).sorted() })
    }

    public func model(_ id: String) -> CatalogueModel? { models.first { $0.id == id } }
    public func ladder(for id: String) -> FallbackLadder? { ladders.first { $0.primary == id } }
    public func models(in kind: String) -> [CatalogueModel] { models.filter { Self.lane($0.kind) == kind } }
    static func lane(_ kind: String) -> String { kinds.contains(kind) ? kind : "code" }

    /// What is wrong: a hosted model allowed into the restricted zone (C2), a ladder rung that widens where data goes, a
    /// ladder naming a model that is not in the catalogue.
    public var problems: [String] {
        var out: [String] = []
        for m in models where m.isHosted && m.dataClasses.contains("restricted") { out.append(Self.c2(m)) }
        for l in ladders {
            for (i, r) in l.rungs.enumerated() {
                let above = i == 0 ? l.primary : l.rungs[i - 1]
                if let why = rungRefusal(r, under: above) { out.append(why) }
            }
            if model(l.primary) == nil { out.append("a fallback ladder starts at \(l.primary), which is not in the catalogue") }
        }
        return out
    }

    static func c2(_ m: CatalogueModel) -> String {
        "C2 refuses: \(m.id) is hosted (\(m.kind), served by \(m.serving.isEmpty ? "someone else" : m.serving)); restricted data never leaves the boundary, so it can't enter the restricted zone"
    }

    /// Why `rung` cannot sit under `above` in a ladder (nil = it can): it must exist and may see every class `above` sees.
    public func rungRefusal(_ rung: String, under above: String) -> String? {
        guard let r = model(rung) else { return "\(rung) is not in the catalogue" }
        guard let a = model(above) else { return "\(above) is not in the catalogue" }
        let missing = a.dataClasses.filter { !r.sees($0) }
        if !missing.isEmpty {
            return "\(r.id) can't catch \(a.id)'s calls: \(a.id) sees \(missing.joined(separator: ", ")) data, which \(r.id) may not see; a fallback never widens where data goes (C2)"
        }
        return nil
    }

    // MARK: Editing

    func guardWritable() throws {
        if readOnly { throw Refusal(message: "\(projectName) is read-only: copy it to a project of your own to change its models") }
    }

    func index(_ id: String) throws -> Int {
        guard let i = models.firstIndex(where: { $0.id == id }) else { throw Refusal(message: "\(id) is not in the catalogue") }
        return i
    }

    /// A new model block in a kind's lane (public data only to start, its kind's serving, version 1).
    @discardableResult
    public mutating func addModel(id: String, kind: String) throws -> String {
        try guardWritable()
        let base = id.trimmingCharacters(in: .whitespaces)
        guard !base.isEmpty, Self.kinds.contains(kind) else { throw Refusal(message: "a model needs a name and a kind (\(Self.kinds.joined(separator: ", ")))") }
        var name = base, n = 2
        while model(name) != nil { name = "\(base)-\(n)"; n += 1 }
        models.append(CatalogueModel(id: name, kind: kind, costTier: kind == "code" ? "free" : "low", serving: Self.defaultServing(kind), dataClasses: ["public"], versions: ["1"]))
        return name
    }

    /// Removes a model; refused while a recipe or agent names it or a ladder uses it.
    public mutating func removeModel(_ id: String) throws {
        try guardWritable()
        if let users = inUse[id], !users.isEmpty { throw Refusal(message: "\(id) plays a part in \(users.joined(separator: ", ")): swap it there first") }
        if let l = ladders.first(where: { $0.all.contains(id) }) { throw Refusal(message: "\(id) is on \(l.primary)'s fallback ladder: take it off first") }
        models.removeAll { $0.id == id }
    }

    /// Lets a model enter a data-class zone. A hosted model never enters the restricted zone (C2).
    public mutating func allow(_ id: String, _ cls: String) throws {
        try guardWritable()
        let i = try index(id)
        if cls == "restricted" && models[i].isHosted { throw Refusal(message: Self.c2(models[i])) }
        guard !models[i].dataClasses.contains(cls) else { return }
        models[i].dataClasses.append(cls)
        models[i].dataClasses.sort()
    }

    /// Takes a model out of a zone; refused when a ladder that it catches for needs that class.
    public mutating func disallow(_ id: String, _ cls: String) throws {
        try guardWritable()
        let i = try index(id)
        var next = self
        next.models[i].dataClasses.removeAll { $0 == cls }
        for l in ladders where l.rungs.contains(id) {
            let k = l.rungs.firstIndex(of: id)!
            let above = k == 0 ? l.primary : l.rungs[k - 1]
            if let why = next.rungRefusal(id, under: above) { throw Refusal(message: why) }
        }
        models = next.models
    }

    /// Changes how a model is served; refused when it would make a model in the restricted zone hosted (C2).
    public mutating func setServing(_ id: String, _ serving: String) throws {
        try guardWritable()
        let i = try index(id)
        var m = models[i]
        m.serving = serving
        if m.isHosted && m.dataClasses.contains("restricted") { throw Refusal(message: Self.c2(m)) }
        models[i] = m
    }

    public mutating func setCostTier(_ id: String, _ tier: String) throws {
        try guardWritable()
        guard Self.costTiers.contains(tier) else { throw Refusal(message: "a cost tier is one of \(Self.costTiers.joined(separator: ", "))") }
        let i = try index(id)
        models[i].costTier = tier
    }

    /// Adds a rung to a model's fallback ladder (a ladder is started when it has none).
    public mutating func addRung(_ rung: String, to primary: String) throws {
        try guardWritable()
        guard let p = model(primary) else { throw Refusal(message: "\(primary) is not in the catalogue") }
        if rung == primary { throw Refusal(message: "a model can't fall back to itself") }
        var l = ladder(for: primary) ?? FallbackLadder(primary: p.id, rungs: [])
        if l.all.contains(rung) { throw Refusal(message: "\(rung) is already on \(primary)'s ladder") }
        if let why = rungRefusal(rung, under: l.all.last!) { throw Refusal(message: why) }
        l.rungs.append(rung)
        if let i = ladders.firstIndex(where: { $0.primary == primary }) { ladders[i] = l } else { ladders.append(l) }
        if breaker == nil { breaker = CircuitBreaker() }
    }

    public mutating func removeRung(_ rung: String, from primary: String) throws {
        try guardWritable()
        guard let i = ladders.firstIndex(where: { $0.primary == primary }), let k = ladders[i].rungs.firstIndex(of: rung) else { return }
        var l = ladders[i]
        l.rungs.remove(at: k)
        // The rung now under the removed one must still catch for the one above it.
        if k < l.rungs.count, let why = rungRefusal(l.rungs[k], under: k == 0 ? l.primary : l.rungs[k - 1]) { throw Refusal(message: why) }
        if l.rungs.isEmpty { ladders.remove(at: i) } else { ladders[i] = l }
    }

    public mutating func setBreaker(_ b: CircuitBreaker?) throws {
        try guardWritable()
        if let b {
            if b.opensAfter < 1 { throw Refusal(message: "a breaker opens after 1 failure or more") }
            if b.withinSeconds <= 0 || b.retryAfterSeconds <= 0 { throw Refusal(message: "a breaker's window and retry are more than 0 seconds") }
            if b.on.isEmpty || !b.on.allSatisfy(CircuitBreaker.failureKinds.contains) { throw Refusal(message: "a breaker opens on \(CircuitBreaker.failureKinds.joined(separator: ", "))") }
        }
        breaker = b
    }

    // MARK: The file

    /// `models.yaml` in H3's key order (`id`, `kind`, `cost_tier`, `serving`, `data_classes`, `versions`, then any other
    /// key sorted), with `gateway` after `models` when there is one.
    public var doc: DocFile {
        let ms: [DocNode] = models.map { m in
            var es = [DocEntry("id", .string(m.id)), DocEntry("kind", .string(m.kind))]
            if let c = m.costTier { es.append(DocEntry("cost_tier", .string(c))) }
            es.append(DocEntry("serving", .string(m.serving)))
            es.append(DocEntry("data_classes", .list(m.dataClasses.map { .string($0) })))
            if !m.versions.isEmpty { es.append(DocEntry("versions", .list(m.versions.map { .string($0) }))) }
            for k in m.extra.keys.sorted() { es.append(DocEntry(k, DocNode.from(m.extra[k]!))) }
            return .map(es)
        }
        var top = [DocEntry("models", .list(ms))]
        if !ladders.isEmpty || breaker != nil {
            var g: [DocEntry] = [DocEntry("ladders", .list(ladders.map { .map([DocEntry("for", .string($0.primary)), DocEntry("then", .list($0.rungs.map { .string($0) }))]) }))]
            if let b = breaker {
                g.append(DocEntry("breaker", .map([DocEntry("opens_after", .scalar(.number(Double(b.opensAfter)))), DocEntry("within_s", .scalar(.number(b.withinSeconds))),
                                                   DocEntry("retry_after_s", .scalar(.number(b.retryAfterSeconds))), DocEntry("on", .list(b.on.map { .string($0) }))])))
            }
            top.append(DocEntry("gateway", .map(g)))
        }
        return DocFile(root: .map(top), syntax: .json(indent: 2))
    }

    public var text: String { doc.text }

    @discardableResult
    public func save(project: String) throws -> [String] {
        try guardWritable()
        if let p = problems.first { throw Refusal(message: "models.yaml would not hold together: \(p)") }
        let url = URL(fileURLWithPath: project).appendingPathComponent(Self.file)
        guard (try? String(contentsOf: url, encoding: .utf8)) != text else { return [] }
        try Data(text.utf8).write(to: url, options: .atomic)
        try ProjectManifest.refresh(project: project, paths: [Self.file])
        return [Self.file]
    }

    // MARK: The canvas

    public static func modelBlock(_ id: String) -> BlockID { "model:\(id)" }
    public static func zoneBlock(_ cls: String) -> BlockID { "zone:\(cls)" }
    public static func zoneFrame(_ cls: String) -> FrameID { "zone:\(cls)" }
    public static func laneFrame(_ kind: String) -> FrameID { "lane:\(kind)" }
    public static let gatewayBlock: BlockID = "gateway"
    public static let breakerBlock: BlockID = "breaker"

    /// The zone a frame is (`zone:restricted` → restricted).
    public static func zone(of frame: FrameID) -> String? {
        frame.hasPrefix("zone:") ? String(frame.dropFirst(5)) : nil
    }

    public func graph() -> Graph {
        var blocks: [Block] = [], wires: [GraphWire] = [], frames: [GraphFrame] = []
        // The gateway and its breaker.
        let hosted = models.filter(\.isHosted)
        blocks.append(Block(id: Self.gatewayBlock, kind: .code, typeRef: TypeRef(.role, "gateway", outputs: ["call"], outputDecls: ["call": PortDecl(.any)]),
                            label: "gateway", sub: "\(hosted.count) hosted · \(ladders.count) ladder\(ladders.count == 1 ? "" : "s")"))
        var gwMembers = [Self.gatewayBlock]
        if let b = breaker {
            blocks.append(Block(id: Self.breakerBlock, kind: .small, typeRef: TypeRef(.role, "breaker", inputs: ["call"], outputs: ["call"],
                                                                                      inputDecls: ["call": PortDecl(.any)], outputDecls: ["call": PortDecl(.any)]),
                                label: "circuit breaker", sub: b.line))
            gwMembers.append(Self.breakerBlock)
            wires.append(GraphWire(id: "gateway>breaker", from: PortRef(Self.gatewayBlock, "call"), to: PortRef(Self.breakerBlock, "call"), properties: ["chip": "every hosted call"]))
        }
        frames.append(GraphFrame(id: "lane:gateway", kind: .lane, members: gwMembers, properties: ["title": "GATEWAY · FALLBACK LADDERS", "short": "GATEWAY"]))
        for k in Self.kinds {
            let ms = models(in: k)
            for m in ms {
                let tier = m.costTier.map { "cost \($0)" } ?? "no cost tier"
                let v = m.versions.last.map { "@\($0)" } ?? "unpinned"
                blocks.append(Block(id: Self.modelBlock(m.id), kind: k == "closed" ? .lm : k == "open-weight" ? .lm : k == "classic" ? .small : .code,
                                    typeRef: TypeRef(.role, m.id, inputs: ["call"], outputs: ["sees", "falls"], inputDecls: ["call": PortDecl(.any)],
                                                     outputDecls: ["sees": PortDecl(.any), "falls": PortDecl(.any)]),
                                    label: m.id, sub: "\(m.serving.isEmpty ? Self.servingLine(k) : m.serving) · \(v) · \(tier)"))
            }
            if !ms.isEmpty {
                frames.append(GraphFrame(id: Self.laneFrame(k), kind: .lane, members: ms.map { Self.modelBlock($0.id) },
                                         properties: ["title": .string("\(Self.kindTitle(k).uppercased()) · \(Self.servingLine(k).uppercased())"),
                                                      "short": .string(Self.kindTitle(k).uppercased())]))   // LAB-2788: the short title at fit zoom
            }
        }
        for z in Self.zones {
            let n = models.filter { $0.sees(z) }.count
            blocks.append(Block(id: Self.zoneBlock(z), kind: .data, typeRef: TypeRef(.data, z, inputs: ["sees"], inputDecls: ["sees": PortDecl(.any)]),
                                label: z, sub: z == "restricted" ? "runs inside only · \(n) model\(n == 1 ? "" : "s")" : "\(n) model\(n == 1 ? "" : "s") may see it"))
            frames.append(GraphFrame(id: Self.zoneFrame(z), kind: .zone, members: [Self.zoneBlock(z)],
                                     properties: ["class": .string(z), "title": .string("ZONE · \(z.uppercased())\(z == "restricted" ? " · NO HOSTED MODEL (C2)" : "")"),
                                                  "short": .string("\(z.uppercased())\(z == "restricted" ? " · C2" : "")")]))
        }
        for m in models {
            for z in Self.zones where m.dataClasses.contains(z) || (z == "public" && m.dataClasses.contains("synthetic")) {
                wires.append(GraphWire(id: "sees:\(m.id)>\(z)", from: PortRef(Self.modelBlock(m.id), "sees"), to: PortRef(Self.zoneBlock(z), "sees"), properties: ["chip": "may see"]))
            }
        }
        let gwOut = breaker == nil ? Self.gatewayBlock : Self.breakerBlock
        for l in ladders {
            guard model(l.primary) != nil else { continue }
            wires.append(GraphWire(id: "ladder:\(l.primary)", from: PortRef(gwOut, "call"), to: PortRef(Self.modelBlock(l.primary), "call"), properties: ["chip": "1st"]))
            var prev = l.primary
            for (i, r) in l.rungs.enumerated() where model(r) != nil {
                wires.append(GraphWire(id: "falls:\(l.primary):\(i)", from: PortRef(Self.modelBlock(prev), "falls"), to: PortRef(Self.modelBlock(r), "call"),
                                       properties: ["chip": .string("falls back · \(Self.ordinal(i + 2))")]))
                prev = r
            }
        }
        return Graph(blocks: blocks, wires: wires, frames: frames, settings: ["models": .string(projectName)])
    }

    static func ordinal(_ n: Int) -> String { n == 2 ? "2nd" : n == 3 ? "3rd" : "\(n)th" }

    /// The gateway lane on the left; one column per kind lane; the zones stacked on the right.
    public func layout() -> GraphLayout {
        var pos: [BlockID: GraphPoint] = [Self.gatewayBlock: GraphPoint(x: 0, y: 0), Self.breakerBlock: GraphPoint(x: 0, y: 110)]
        var col = 0
        for k in Self.kinds {
            let ms = models(in: k)
            guard !ms.isEmpty else { continue }
            for (j, m) in ms.enumerated() { pos[Self.modelBlock(m.id)] = GraphPoint(x: 360 + Double(col) * 380, y: Double(j) * 96) }
            col += 1
        }
        let zx = 360 + Double(max(col, 1)) * 380 + 120
        for (i, z) in Self.zones.enumerated() { pos[Self.zoneBlock(z)] = GraphPoint(x: zx, y: Double(i) * 150) }
        return GraphLayout(positions: pos)
    }
}

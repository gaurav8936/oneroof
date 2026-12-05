import Foundation

// LAB-2638 · V2 F9 batch 3 (build plan item 61, gap analysis E12, F13) · The capability overlay: which of the
// blueprint's 85 capabilities (`Blueprint.all`) each block on a canvas exercises, and, for a whole project, which of the
// 85 its system exercises. A toggle on any canvas lights the blocks with their capabilities; the stage's capability map
// becomes the canvas's legend (each tile lit when a block or a project file exercises it, with what does).
//
// The mapping is a table of plain rules over what a block already says about itself (its kind, the agent and model its
// role names, the ports it declares, the frames round it, the wires it sends back on) and over what a project's files
// hold (intake contract, agents, models, sets, datasets, jobs, the package, the watches). Nothing is guessed from a
// label. A capability no block and no file exercises stays dark: the overlay says what the system does, not what the
// blueprint wishes. It is pure and cheap (no I/O per block; the project pass reads each file once), and it is not a
// cross-place check, so it adds nothing to the X checks' budget.

public struct CapabilityCoverage: Equatable, Sendable {
    /// Capability id → what exercises it (block ids on the canvas, or `file:<rel>` for a project file), sorted.
    public var exercised: [String: [String]]
    public init(exercised: [String: [String]] = [:]) { self.exercised = exercised }

    public var count: Int { exercised.count }
    public var total: Int { Blueprint.all.count }
    public func lit(_ c: Capability) -> Bool { exercised[c.id] != nil }
    /// Per stage: (exercised, total).
    public func byStage(_ s: Place) -> (lit: Int, total: Int) {
        let caps = Blueprint.capabilities(s)
        return (caps.filter(lit).count, caps.count)
    }
    /// "58 of 85 capabilities exercised · Intake 13/15 · Factory 14/15 · …".
    public var line: String {
        "\(count) of \(total) capabilities exercised · " + Blueprint.stages.map { s in
            let b = byStage(s)
            return "\(s.title) \(b.lit)/\(b.total)"
        }.joined(separator: " · ")
    }
    public var dark: [Capability] { Blueprint.all.filter { !lit($0) } }
    mutating func add(_ cap: String, _ source: String) {
        var list = exercised[cap] ?? []
        if !list.contains(source) { list.append(source); list.sort() }
        exercised[cap] = list
    }
}

public enum CapabilityOverlay {
    /// Every capability id, so a typo in a rule fails a test instead of lighting nothing.
    public static let ids: Set<String> = Set(Blueprint.all.map(\.id))

    static func id(_ stage: String, _ name: String) -> String { "\(stage):\(name)" }

    static let closedHints = ["claude", "opus", "sonnet", "haiku", "gpt-5", "gpt-4", "gemini", "codex"]
    static let openHints = ["qwen", "llama", "gpt-oss", "mistral", "gemma", "deepseek"]

    /// Capabilities an agent (or engine part) id exercises, by what it is.
    static func byAgent(_ a: String) -> [String] {
        let s = a.lowercased()
        var out: [String] = []
        if s.contains("guard") || s.contains("floor") || s.contains("field-check") || s.contains("validator") { out.append(id("factory", "Validators and guards")) }
        if s.contains("citation") || s.contains("verifier") || s.contains("prover") { out.append(id("factory", "Citation verifier")) }
        if s.contains("bm25") || s.contains("shortlist") || s.contains("retriev") || s.contains("register-lookup") || s.contains("lookup") { out.append(id("factory", "Retrieval")) }
        if s.contains("router") { out.append(id("factory", "Review queues")) }
        if s.contains("cutter") || s.contains("chunk") { out.append(id("factory", "Workers and queues")) }
        if s.contains("judge") { out.append(id("evals", "Model as judge")) }
        if s.contains("reader") { out.append(id("intake", "OCR and layout")) }
        if s.contains("intent") || s.contains("refiner") { out.append(id("intake", "Small intent model")) }
        if s.contains("mapper") || s.contains("register") { out.append(id("agents", "Tools and context")) }
        return out
    }

    static func byModel(_ m: String?) -> [String] {
        guard let m = m?.lowercased(), !m.isEmpty else { return [] }
        if closedHints.contains(where: m.contains) { return [id("agents", "Closed models"), id("agents", "Model gateway"), id("agents", "Cost and limits")] }
        if openHints.contains(where: m.contains) { return [id("agents", "Open-weight models"), id("agents", "Inference serving")] }
        return []
    }

    /// The capabilities one block exercises on its canvas.
    public static func capabilities(of b: Block, in g: Graph) -> [String] {
        var out: [String] = []
        let role = b.typeRef.flatMap { g.role($0.name) }
        let agent = role?.agent ?? b.typeRef?.agent ?? ""
        let model = role?.model ?? b.properties["model"]?.string
        // By who plays it (§ 5.1).
        switch b.kind {
        case .lm, .agent:
            out += [id("factory", "Models per role"), id("agents", "Harnesses")]
            out += byModel(model)
            if role?.agent != nil { out.append(id("agents", "Agent definitions")) }
        case .small:
            out += [id("factory", "Models per role"), id("agents", "Classic models"), id("agents", "Inference serving"), id("train", "Classic ML")]
            if role?.agent != nil { out.append(id("agents", "Agent definitions")) }
        case .code:
            if role != nil { out.append(id("factory", "Orchestration engine")) }
        case .gate, .person:
            if b.typeRef?.part == .gate || b.kind == .person { out += [id("factory", "Review queues"), id("agents", "Reviewer verdicts")] }
        case .write:
            out += [id("factory", "Connectors"), id("factory", "Outbox and idempotency"), id("factory", "Rollback")]
        case .finish:
            if b.typeRef?.part == .finish && b.id != "end" { out += [id("factory", "Case store"), id("agents", "Work records")] }
        case .data:
            if b.properties["from"]?.string == "intake" || b.ports.outputs.contains(where: { $0.type == .request }) { out.append(id("intake", "Request schemas")) }
        }
        out += byAgent(agent)
        if let can = role?.properties["can_only"]?.string, can == "escalate" { out.append(id("factory", "Validators and guards")) }
        // The system map's intake steps (their ids are the trace's block ids).
        switch b.id {
        case "intake.schema": out += [id("intake", "REST API"), id("intake", "Request schemas")]
        case "intake.input_gate": out += [id("intake", "Input safety gate"), id("intake", "PII detector"), id("intake", "File store")]
        case "intake.intent_scoring": out += [id("intake", "Intent classifier")]
        case "intake.refinement": out += [id("intake", "Small intent model")]
        case "intake.allowed": out += [id("intake", "Restrictions as code"), id("intake", "Customer controls")]
        case "intake.decision": out += [id("intake", "Routing"), id("intake", "Use-case registry"), id("intake", "Audit log")]
        case "intake.person": out += [id("factory", "Review queues")]
        default: break
        }
        // Blocks other workbenches draw (gateway and breaker, watches, shadows, registry, pipelines, the package).
        let low = b.id.lowercased()
        if low.contains("breaker") { out.append(id("factory", "Circuit breakers")) }
        if low.contains("gateway") { out.append(id("agents", "Model gateway")) }
        if b.properties["watch"]?.string == "drift" { out.append(id("evals", "Drift monitoring")) }
        if b.properties["shadow"]?.bool == true { out += [id("evals", "Shadow and A/B"), id("ship", "Canary and shadow")] }
        if low.contains("canary") { out.append(id("ship", "Canary and shadow")) }
        if low.contains("rollback") || low.contains("previous-freight") || low.contains("previous_freight") { out.append(id("ship", "One-step rollback")) }
        if low == "registry" || low.hasPrefix("registry") { out.append(id("train", "Model registry")) }
        if low.hasPrefix("secret") { out.append(id("ship", "Configuration and secrets")) }
        if low.hasPrefix("connector") { out.append(id("factory", "Connectors")) }
        // Frames and wires round it.
        for f in g.frames where f.members.contains(b.id) {
            switch f.kind {
            case .budget: out.append(id("factory", "Budgets per run"))
            case .pattern: out.append(id("factory", "Pattern library"))
            case .zone: if f.properties["class"] != nil || f.dataClass != nil { out.append(id("train", "Data boundary")) }
            case .lane: break
            }
        }
        if g.wires.contains(where: { $0.isSendBack && ($0.from.block == b.id || $0.to.block == b.id) }) { out.append(id("factory", "Pattern library")) }
        var seen = Set<String>()
        return out.filter { ids.contains($0) && seen.insert($0).inserted }
    }

    /// Every block's capabilities on a canvas (ghosts left out: a suggestion exercises nothing yet).
    public static func blocks(_ g: Graph) -> [BlockID: [String]] {
        var out: [BlockID: [String]] = [:]
        for b in g.blocks {
            let c = capabilities(of: b, in: g)
            if !c.isEmpty { out[b.id] = c }
        }
        return out
    }

    /// The canvas's coverage (the legend's lit tiles).
    public static func coverage(_ g: Graph) -> CapabilityCoverage {
        var c = CapabilityCoverage()
        for (b, caps) in blocks(g) { for cap in caps { c.add(cap, b) } }
        return c
    }

    // MARK: A project

    /// What a project's files exercise, each with the file that shows it.
    public static func files(project: String) -> CapabilityCoverage {
        var c = CapabilityCoverage()
        func read(_ rel: String) -> JSONValue? { SystemProjectChecks.read(project, rel) }
        func list(_ dir: String) -> [String] {
            ((try? FileManager.default.contentsOfDirectory(atPath: (project as NSString).appendingPathComponent(dir))) ?? [])
                .filter { $0.hasSuffix(".yaml") || $0.hasSuffix(".json") || $0.hasSuffix(".jsonl") }.sorted().map { "\(dir)/\($0)" }
        }
        func add(_ stage: String, _ name: String, _ rel: String) { c.add(id(stage, name), "file:\(rel)") }

        // Intake: the contract.
        if read("intake/contract.json") != nil { add("intake", "REST API", "intake/contract.json"); add("intake", "Request schemas", "intake/contract.json") }
        if read("intake/use_cases.json") != nil { add("intake", "Use-case registry", "intake/use_cases.json") }
        if read("intake/intents.json") != nil { add("intake", "Intent classifier", "intake/intents.json") }
        if read("intake/restrictions.yaml") != nil { add("intake", "Restrictions as code", "intake/restrictions.yaml") }
        if read("intake/controls.defaults.yaml") != nil { add("intake", "Customer controls", "intake/controls.defaults.yaml") }
        if let g = read("intake/input_gate.yaml") {
            add("intake", "Input safety gate", "intake/input_gate.yaml")
            let t = g.text.lowercased()
            if t.contains("pii") { add("intake", "PII detector", "intake/input_gate.yaml") }
            if t.contains("duplicate") { add("intake", "File store", "intake/input_gate.yaml") }
            if t.contains("ocr") || t.contains("scan") { add("intake", "OCR and layout", "intake/input_gate.yaml") }
        }
        let manifest = read("package/manifest.yaml")
        let channels = (manifest?["channels"]?.strings ?? []) + (read("intake/contract.json")?["channels"]?.strings ?? [])
        if channels.contains(where: { ["upload", "mailbox", "webhook", "email"].contains($0.lowercased()) }) { add("intake", "Upload · mailbox · webhook", "package/manifest.yaml") }
        if let tr = read("triggers.yaml"), tr.text.contains("\"webhook\"") || tr.text.contains("\"folder\"") { add("intake", "Upload · mailbox · webhook", "triggers.yaml") }
        if let sys = read("system.yaml"), sys["customer"] != nil { add("intake", "Tenancy and auth", "system.yaml") }

        // Factory: recipes.
        for rel in list("recipes") where !rel.hasSuffix(".layout.json") {
            guard let r = read(rel) else { continue }
            add("factory", "Recipe definitions", rel)
            if !(r["transitions"]?.array ?? []).isEmpty || !(r["stages"]?.array ?? []).isEmpty { add("factory", "Orchestration engine", rel) }
            if r["pattern"] != nil { add("factory", "Pattern library", rel) }
            if r["budget"] != nil { add("factory", "Budgets per run", rel) }
            if r["record"] != nil || r["finish_line"] != nil { add("factory", "Case store", rel) }
            if r.text.contains("idempotency") || r.text.contains("idem_key") { add("factory", "Outbox and idempotency", rel) }
            if r.text.contains("\"writes\"") || r.text.contains("\"write\"") { add("factory", "Connectors", rel) }
            if r.text.contains("rollback") { add("factory", "Rollback", rel) }
        }
        if let cn = read("ship/connectors.yaml"), !(cn["connectors"]?.array ?? []).isEmpty { add("factory", "Connectors", "ship/connectors.yaml") }

        // Agents.
        for rel in list("agents") {
            guard let a = read(rel) else { continue }
            add("agents", "Agent definitions", rel)
            if a["permissions"] != nil { add("agents", "Identity and permissions", rel) }
            if a["tools_context"] != nil { add("agents", "Tools and context", rel) }
            if a["harness"] != nil { add("agents", "Harnesses", rel) }
            if let s = a["serving"]?.string, ["onnx-cpu", "inference-server", "vllm", "llama.cpp"].contains(s) { add("agents", "Inference serving", rel) }
            if a["budget"] != nil || a["limits"] != nil || a["cost"] != nil { add("agents", "Cost and limits", rel) }
            if let r = a["routing"] ?? a["route_by"], !r.isNull { add("agents", "Routing by evidence", rel) }
        }
        if let m = read("models.yaml") {
            add("agents", "Model catalogue", "models.yaml")
            for e in m["models"]?.array ?? [] {
                switch (e["kind"]?.string ?? "").lowercased() {
                case "closed": add("agents", "Closed models", "models.yaml")
                case "open-weight", "open_weight", "open": add("agents", "Open-weight models", "models.yaml")
                case "classic": add("agents", "Classic models", "models.yaml")
                default: break
                }
                if let s = e["serving"]?.string, s == "gateway" { add("agents", "Model gateway", "models.yaml") }
                if e["cost_tier"] != nil || e["cost"] != nil { add("agents", "Cost and limits", "models.yaml") }
            }
            if m["gateway"]?["breaker"] != nil { add("factory", "Circuit breakers", "models.yaml") }
            if m["gateway"] != nil { add("agents", "Model gateway", "models.yaml") }
        }
        if read("team.yaml") != nil { add("factory", "Review queues", "team.yaml") }

        // Evals.
        let sets = list("evals/sets")
        for rel in sets {
            guard let s = read(rel) else { continue }
            add("evals", "Golden sets", rel); add("evals", "Exam runner", rel); add("evals", "Results with intervals", rel)
            let t = s.text.lowercased()
            if s["metrics"] != nil || s["bars"] != nil || t.contains("recall") || t.contains("f1") { add("evals", "Metrics library", rel) }
            if t.contains("ece") || t.contains("calibration") { add("evals", "Calibration", rel) }
            if t.contains("adversarial") { add("evals", "Adversarial items", rel) }
            if t.contains("synthetic") { add("evals", "Synthetic ≠ real", rel) }
            if t.contains("construct") || t.contains("generator") || t.contains("operator") || t.contains("seed") { add("evals", "Built by construction", rel) }
            if t.contains("judge") { add("evals", "Model as judge", rel) }
            if t.contains("benchmark") { add("evals", "Public benchmarks", rel) }
        }
        if let ev = manifest?["evals"], !ev.object.isEmpty { add("evals", "Regression gates", "package/manifest.yaml") }
        if let w = read(WatchDesign.file) {
            if !(w["watches"]?.array ?? []).isEmpty { add("evals", "Drift monitoring", WatchDesign.file) }
            if !(w["shadows"]?.array ?? []).isEmpty { add("evals", "Shadow and A/B", WatchDesign.file); add("ship", "Canary and shadow", WatchDesign.file) }
        }

        // Train.
        if let ds = read("train/datasets.yaml") {
            add("train", "Dataset versions", "train/datasets.yaml")
            let t = ds.text.lowercased()
            if t.contains("held_out") || t.contains("hard_negative") || t.contains("negatives") { add("train", "Hard negatives, held-out types", "train/datasets.yaml") }
            if t.contains("record") && t.contains("export") { add("train", "Record export", "train/datasets.yaml") }
            if t.contains("distil") { add("train", "Distil and quantise", "train/datasets.yaml") }
        }
        for rel in list("train/jobs") {
            guard let j = read(rel) else { continue }
            add("train", "Training jobs", rel)
            if j["budget"] != nil { add("train", "Compute budgets", rel) }
            if j["data_class"] != nil { add("train", "Data boundary", rel) }
            if j["target"] != nil { add("train", "GPU and CPU compute", rel) }
            let tmpl = (j["template"]?.string ?? "").lowercased()
            if tmpl.contains("finetune") || tmpl.contains("fine-tune") || tmpl.contains("lora") || tmpl.contains("pretrain") { add("train", "Pre-training and fine-tuning", rel) }
            if tmpl.contains("distil") || tmpl.contains("quant") { add("train", "Distil and quantise", rel) }
            if tmpl.contains("dpo") || tmpl.contains("preference") || tmpl.contains("rl") { add("train", "Preference and RL", rel) }
            if tmpl.contains("classic") || tmpl.contains("cross-encoder") { add("train", "Classic ML", rel) }
        }
        if read("train/registry.json") != nil { add("train", "Model registry", "train/registry.json") }
        if !list(LabellingQueue.dir).isEmpty { add("train", "Active learning", LabellingQueue.dir) }
        if !list("train/experiments").isEmpty { add("train", "Experiment comparison", "train/experiments") }

        // Ship.
        if let m = manifest {
            add("ship", "Package manifest", "package/manifest.yaml")
            if !(m["models"]?.object ?? [:]).isEmpty { add("ship", "Pinned models", "package/manifest.yaml") }
            if m["env"] != nil || m["config"] != nil || m["secrets"] != nil { add("ship", "Configuration and secrets", "package/manifest.yaml") }
            if m["images"] != nil { add("ship", "Images and charts", "package/manifest.yaml") }
            let t = m.text.lowercased()
            if t.contains("install.sh") || t.contains("install script") { add("ship", "Install script", "package/manifest.yaml") }
            if t.contains("migration") { add("ship", "Migrations", "package/manifest.yaml") }
            if t.contains("console") || t.contains("control-plane") || t.contains("control plane") { add("ship", "Control-plane console", "package/manifest.yaml") }
            if t.contains("cosign") || t.contains("sbom") { add("ship", "Signing and SBOM", "package/manifest.yaml") }
        }
        if let env = read("ship/environments.yaml") {
            add("ship", "Promotion rules", "ship/environments.yaml")
            if env.text.contains("rollback") { add("ship", "One-step rollback", "ship/environments.yaml") }
            if env.text.contains("canary") { add("ship", "Canary and shadow", "ship/environments.yaml") }
        }
        return c
    }

    /// A project's whole coverage: its system map's blocks (intake and every recipe, the graph the Emulator draws) and
    /// its files. This is the "map" a project shows its coverage of the 85 on.
    public static func coverage(project: String) -> CapabilityCoverage {
        var c = files(project: project)
        if let sp = try? SystemProject.load(project), let map = try? SystemMap.load(project: sp) {
            for (b, caps) in blocks(map.graph()) { for cap in caps { c.add(cap, b) } }
        }
        return c
    }
}

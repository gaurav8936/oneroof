import Foundation

// LAB-2968 · LAB-2973 · Running a studio system through the DAG runner on the emulator. The emulator walks the case
// once (code parts run for real, every model answers from its recording); the DAG runner then executes the system's
// plan step by step from those answers: steps side by side, the writer fanned out per section, contracts checked,
// context packs built and cached, every intermediate staged, every call on its tier, and the adjudicator's decision
// logged. No model is called and nothing leaves this Mac.
//
// Timings: the emulator has no recorded model latencies, so a model step's seconds come from a nominal latency model
// (`LatencyModel`, labelled as such); code steps use the emulator's measured milliseconds.

public struct LatencyModel: Sendable {
    /// Seconds before the first token, and output tokens per second, per tier.
    public var base: [ToolTier: Double] = [.l1: 0.05, .l2: 1.0, .l3: 2.0]
    public var tokensPerSecond: [ToolTier: Double] = [.l1: 100_000, .l2: 150, .l3: 60]
    public init() {}
    public func seconds(tier: ToolTier, outputTokens: Int) -> Double {
        let s = (base[tier] ?? 1) + Double(outputTokens) / (tokensPerSecond[tier] ?? 100)
        return (s * 10).rounded() / 10
    }
    public static let label = "nominal latency model (the emulator has no recorded model timings)"
}

public struct DesignRunOptions: Sendable {
    public var requestId: String
    public var maxParallel: Int
    /// Break the first model worker's L2 answer (a fixture fault, labelled) to show the ladder and the adjudicator.
    public var seedFault: Bool
    public var base: String
    public var runId: String?
    /// Also record each call as an observability span (off in tests).
    public var spans: Bool
    public init(requestId: String, maxParallel: Int = 3, seedFault: Bool = false, base: String = RunStaging.defaultBase, runId: String? = nil,
                spans: Bool = false) {
        self.requestId = requestId; self.maxParallel = maxParallel; self.seedFault = seedFault; self.base = base; self.runId = runId; self.spans = spans
    }
}

public struct DesignRunReport: Sendable {
    public var runId: String
    public var project: String
    public var recipeId: String
    public var requestId: String
    public var architecture: AgentArchitecture
    public var plan: DagPlan
    public var result: DagRunResult
    public var packs: [String: ContextPack]
    public var calls: [ToolCallRecord]
    public var savings: TierSavings
    public var staging: StagingSavings
    public var packTokens: (withPacks: Int, without: Int, cacheablePrefix: Int)
    public var cacheHits: Int
    public var decisions: [AdjudicatorDecision]
    public var folder: String
    public var labels: [String]
    public var problems: [String]
}

public enum DesignRunError: Error, LocalizedError {
    case noRecipe, noRequest(String), emulator(String)
    public var errorDescription: String? {
        switch self {
        case .noRecipe: return "this project has no system recipe with stages"
        case .noRequest(let id): return "no request \(id) in data/requests"
        case .emulator(let m): return "the emulator could not run the case: \(m)"
        }
    }
}

/// Plays each step from the emulator's walk of the case, with packs, the cache and the ladder.
final class EmulatorReplayExecutor: DagStepExecutor {
    let arch: AgentArchitecture
    let steps: [String: JSONValue]          // block id → the emulator's last step for it
    let carried: [String: JSONValue]        // "<stage>.<port>" → value
    let agents: [String: JSONValue]
    let tiers: [String: String]             // model id → cost tier
    let staging: RunStaging
    var cache: PackCache
    let latency = LatencyModel()
    let seedFault: Bool
    let faultStep: String?
    let root: String
    var packs: [String: ContextPack] = [:]
    var cacheHits = 0
    var inputHashes: [String: String] = [:]

    init(arch: AgentArchitecture, steps: [String: JSONValue], carried: [String: JSONValue], project: SystemProject, staging: RunStaging,
         cache: PackCache, seedFault: Bool) {
        self.arch = arch; self.steps = steps; self.carried = carried; self.staging = staging; self.cache = cache; self.seedFault = seedFault
        self.root = project.root
        agents = Dictionary(project.agents.compactMap { a in a["id"]?.string.map { ($0, a) } }, uniquingKeysWith: { a, _ in a })
        tiers = Dictionary(project.models.compactMap { m in m["id"]?.string.map { ($0, m["cost_tier"]?.string ?? "") } }, uniquingKeysWith: { a, _ in a })
        faultStep = arch.workers.first { $0.by == "model" && $0.fanOutOver == nil }?.id
    }

    func outputs(of c: RoleContract) -> [String: JSONValue] {
        var o: [String: JSONValue] = [:]
        for p in c.outputs where p.type != "result" { if let v = carried["\(c.id).\(p.name)"] { o[p.name] = v } }
        return o
    }

    func execute(_ node: DagNode, part: DagPart?, attempt: Int, tier asked: ToolTier?, inputs: [String: JSONValue]) -> StepOutcome {
        guard let c = arch.contract(node.id) else { return StepOutcome(result: "failed", seconds: 0, note: "no contract") }
        let agent = agents[c.agent] ?? .null
        // The step reads its declared inputs from staging, by reference (a joined fan-out is staged whole here).
        for i in c.inputs where i.name != "request" {
            if let v = inputs[i.name], !v.isNull, let part, i.name == c.fanOutOver {
                _ = try? staging.stage(port: i.name + "#" + part.id, v, dataClass: "confidential", producedBy: "plan")
            } else if let v = inputs[i.name], !v.isNull {
                _ = try? staging.stage(port: i.name, v, dataClass: staging.refs[i.name]?.dataClass ?? "confidential", producedBy: staging.refs[i.name]?.producedBy ?? "run")
            }
        }
        let pack = ContextPacks.build(contract: c, agent: agent, files: { rel in FileManager.default.contents(atPath: self.root + "/" + rel) },
                                      staged: { self.staging.refs[$0] })
        packs[node.id] = pack
        let declared = c.inputs.map(\.name).sorted()
        let inputText = declared.map { k in k + "=" + (inputs[k].map { String(decoding: RunStaging.encode($0), as: UTF8.self) } ?? "") }.joined(separator: "\n")
        let inputHash = "in:" + String(sha256Hex(Data(inputText.utf8)).prefix(12))
        let key = node.id + (part.map { "#" + $0.id } ?? "")
        inputHashes[key] = inputHash
        let costTier = c.model.flatMap { tiers[$0] }
        let tool = c.by == "code" ? (c.tools.first.map { ($0 as NSString).lastPathComponent } ?? c.agent) : c.agent
        let inTokens = pack.tokens - pack.byReference.map(\.tokens).reduce(0, +) + TierPrices.estimateTokens(inputText)

        // L1: the cache, when this step's pack and inputs are the same as a run before.
        if c.by == "model", attempt == 1, !(seedFault && node.id == faultStep), case .hit(let answer) = cache.lookup(step: key, packVersion: pack.version, inputHash: inputHash, now: 0) {
            cacheHits += 1
            let outTokens = TierPrices.estimateTokens(String(decoding: RunStaging.encode(answer), as: UTF8.self))
            return StepOutcome(result: answer["result"]?.string ?? "ok", outputs: answer["outputs"]?.object ?? [:], seconds: latency.seconds(tier: .l1, outputTokens: 0),
                               costUnits: 0, l3CostUnits: Double(inTokens + outTokens) / 1000 * TierPrices.units(forCostTier: TierPrices.l3Tier),
                               tokens: 0, tier: .l1, mode: "cache", note: "pack \(pack.version) and inputs unchanged: served from the cache", tool: tool)
        }

        guard let step = steps[node.id] else {
            // LAB-3071: a conditional step the case's path did not take (the renewals desk's second read runs only
            // when a term failed the floors) answers `skipped` when its contract allows it, so the plan carries on.
            if c.outputs.first(where: { $0.type == "result" })?.values?.contains("skipped") == true {
                return StepOutcome(result: "skipped", seconds: 0, mode: "not taken",
                                   note: "the case's path did not take \(node.id) (its wire's condition was not met): skipped, as its contract allows", tool: tool)
            }
            return StepOutcome(result: "escalate", seconds: 0, mode: "not reached", note: "the emulator's walk of this case did not reach \(node.id)", tool: tool)
        }
        var outs = outputs(of: c)
        var result = step["result"]?.string ?? "ok"
        if result == "skipped" { result = "ok" }
        // A fan-out part: the recorded answer's piece for this item (the recording covers every part in one answer).
        if let part, let over = c.outputs.first(where: { $0.type != "result" }), case .array(let all)? = outs[over.name] {
            let mine = all.filter { $0["id"]?.string == part.id }
            outs = [over.name: .array(mine.isEmpty ? (all.indices.contains(part.index) ? [all[part.index]] : []) : mine)]
        }
        let mode = step["mode"]?.string == "mock" ? "recorded" : (c.by == "code" ? "code" : (step["mode"]?.string ?? "code"))
        var tier = asked ?? TierLadder.start(by: c.by, costTier: costTier, cached: false)
        var note = mode == "recorded" ? "recorded stand-in answer (not model output)" : ""

        // A fixture fault: the first model worker's L2 answer loses an output; the retry climbs to L3.
        if seedFault, node.id == faultStep, part == nil {
            if attempt == 1, let drop = c.outputs.first(where: { $0.type != "result" })?.name {
                outs[drop] = nil
                return outcome(result: result, outs: outs, tier: tier, inTokens: inTokens, mode: "seeded fault (fixture)",
                               note: "fixture: the L2 answer is missing \(drop)", tool: tool, step: step, c: c)
            }
            tier = asked ?? .l3
            note = "the recorded stand-in, played for \(tier.label) (the emulator has no \(tier.label) recording)"
        }
        let o = outcome(result: result, outs: outs, tier: tier, inTokens: inTokens, mode: mode, note: note, tool: tool, step: step, c: c)
        if c.by == "model", o.result == "ok" {
            cache.store(step: key, pack: pack, inputHash: inputHash, answer: o.answer, now: 0)
        }
        return o
    }

    func outcome(result: String, outs: [String: JSONValue], tier: ToolTier, inTokens: Int, mode: String, note: String, tool: String,
                 step: JSONValue, c: RoleContract) -> StepOutcome {
        let outTokens = TierPrices.estimateTokens(String(decoding: RunStaging.encode(.object(outs)), as: UTF8.self))
        let tokens = inTokens + outTokens
        let l3 = Double(tokens) / 1000 * TierPrices.units(forCostTier: TierPrices.l3Tier)
        if c.by == "code" {
            let s = max(0.05, ((step["ms"]?.double ?? 50) / 1000 * 10).rounded() / 10)
            return StepOutcome(result: result, outputs: outs, seconds: s, costUnits: 0, l3CostUnits: l3, tokens: 0, tier: .l1, mode: mode, note: note, tool: tool)
        }
        let tierPrice = tier == .l3 ? TierPrices.units(forCostTier: TierPrices.l3Tier) : TierPrices.units(forCostTier: "low")
        let price = c.model.flatMap { tiers[$0] }.map { TierPrices.units(forCostTier: $0) } ?? tierPrice
        let units = Double(tokens) / 1000 * max(price, tierPrice)
        return StepOutcome(result: result, outputs: outs, seconds: latency.seconds(tier: tier, outputTokens: outTokens), costUnits: units,
                           l3CostUnits: l3, tokens: tokens, tier: tier, mode: mode, note: note, tool: tool)
    }
}

public enum DesignRun {
    /// The project's first system recipe with stages (the one the architecture is drawn for).
    public static func recipe(_ p: SystemProject) -> JSONValue? {
        p.recipes.first { !($0["stages"]?.array ?? []).isEmpty && $0["kind"]?.string != "builder" }
    }

    public static func architecture(_ p: SystemProject) -> AgentArchitecture? {
        recipe(p).map { AgentArchitecture.derive(recipe: $0, agents: p.agents, models: p.models) }
    }

    public static func run(project p: SystemProject, options o: DesignRunOptions) throws -> DesignRunReport {
        guard let recipe = recipe(p) else { throw DesignRunError.noRecipe }
        guard let request = p.requests.first(where: { $0["id"]?.string == o.requestId }) else { throw DesignRunError.noRequest(o.requestId) }
        let arch = AgentArchitecture.derive(recipe: recipe, agents: p.agents, models: p.models)
        let plan = DagPlan.from(recipe: recipe, architecture: arch, maxParallel: o.maxParallel)

        let runStart = Date()
        // 1. The emulator walks the case (code for real, models from recordings) in a scratch state folder.
        let scratch = NSTemporaryDirectory() + "oneroof-design-\(UUID().uuidString)"
        defer { try? FileManager.default.removeItem(atPath: scratch) }
        let engine = EmulatorEngine(project: p, stateDir: scratch)
        let intake = engine.call("POST", "/intake", .object(["channel": "rest", "sender": request["sender"] ?? "studio",
                                                             "text": request["text"] ?? "", "attachments": request["attachments"] ?? .array([])]))
        guard let cid = intake["case_id"]?.string else { throw DesignRunError.emulator(intake["detail"]?.string ?? intake.text) }
        _ = engine.call("POST", "/cases/\(cid)/run")
        let full = engine.call("GET", "/cases/\(cid)")
        var steps: [String: JSONValue] = [:]
        for s in full["steps"]?.array ?? [] { if let b = s["block_id"]?.string { steps[b] = s } }
        let carried = full["outputs"]?.object ?? [:]

        // 2. Staging, the cache, the executor.
        let stamp: String = {
            let f = DateFormatter(); f.dateFormat = "yyyyMMdd-HHmmss"; f.locale = Locale(identifier: "en_US_POSIX"); return f.string(from: Date())
        }()
        let runId = o.runId ?? "\(stamp)-\(o.requestId)\(o.seedFault ? "-fault" : "")"
        let folder = RunStaging.folder(base: o.base, project: p.id, runId: runId)
        let staging = RunStaging(root: folder)
        let dataClass = (p.system["data_classes"]?.strings ?? []).contains("confidential") ? "confidential" : "synthetic"
        try staging.stageRequest(request, dataClass: dataClass)
        let cachePath = "\(o.base)/\(p.id)/pack-cache.json"
        let exec = EmulatorReplayExecutor(arch: arch, steps: steps, carried: carried, project: p, staging: staging,
                                          cache: PackCache.load(cachePath), seedFault: o.seedFault)
        let contracts = Dictionary(uniqueKeysWithValues: arch.roles.map { ($0.id, $0) })
        // Stage each step's outputs as it finishes: a wrapper so the next step's pack sees the refs.
        let staged = StagingExecutor(inner: exec, staging: staging, dataClass: dataClass)
        // LAB-3071: what the case brings besides the request, for the steps that read it (the renewals desk's splitter
        // reads the document, its floors read the controls).
        let wanted = Set(arch.roles.flatMap { $0.inputs.map(\.name) })
        var caseInputs: [String: JSONValue] = [:]
        if wanted.contains("document"), let doc = (request["attachments"]?.array ?? []).first(where: { $0["kind"]?.string == "document" }) ?? request["attachments"]?.array.first {
            caseInputs["document"] = doc
        }
        if wanted.contains("controls") { caseInputs["controls"] = p.controlDefaults }
        let result = DagRunner(plan: plan, executor: staged, contracts: contracts).run(request: request, caseInputs: caseInputs)
        exec.cache.save(cachePath)

        // 3. Tool calls with their tiers; which results a later step read.
        var readers: Set<String> = []
        for c in arch.roles { for i in c.inputs { readers.insert(i.name) } }
        let finals: Set<String> = ["html", "cover_note", "queue"]
        let sink = MemoryToolCallSink()
        // LAB-3031: the same calls as observability spans (Trace › Traces), when telemetry is on.
        let out = FanOutToolCallSink([sink] + (o.spans ? [SpanToolCallSink(runStart: runStart, runId: runId)] : []))
        var lastTier: [String: ToolTier] = [:]
        for (i, a) in result.attempts.enumerated() {
            let key = a.node + (a.part.map { "#" + $0 } ?? "")
            let c = contracts[a.node]
            let used = (c?.outputs ?? []).contains { $0.type != "result" && (readers.contains($0.name) || finals.contains($0.name)) }
            let call = ToolCallRecord(id: "\(runId)-\(i + 1)", runId: runId, step: key, tool: a.outcome.tool.isEmpty ? a.node : a.outcome.tool,
                                      tier: a.outcome.tier, escalatedFrom: lastTier[key].flatMap { $0 < a.outcome.tier ? $0 : nil },
                                      at: a.start, seconds: a.outcome.seconds, tokens: a.outcome.tokens, costUnits: a.outcome.costUnits,
                                      l3CostUnits: a.outcome.l3CostUnits, ok: a.issues.isEmpty && a.outcome.result != "failed",
                                      cached: a.outcome.mode == "cache", resultBytes: RunStaging.encode(.object(a.outcome.outputs)).count,
                                      resultUsed: used, error: a.issues.isEmpty ? nil : a.issues.joined(separator: "; "),
                                      inputHash: exec.inputHashes[key] ?? "", mode: a.outcome.mode)
            lastTier[key] = a.outcome.tier
            out.record(call)
            staging.append("calls.jsonl", (try? JSONValue(data: JSONEncoder().encode(call))) ?? .null)
        }

        // 4. The adjudicator: code checks, the rubric, the contract, high stakes.
        let adj = Adjudicator()
        var decisions: [AdjudicatorDecision] = []
        let at = ISO8601DateFormatter().string(from: Date())
        let climbed = Set(result.events.filter { $0.kind == "climb" }.map(\.node))
        for n in climbed.sorted() {
            let issues = result.events.filter { $0.node == n && $0.kind == "contract" }.map(\.detail)
            let c1 = AdjudicationCase(id: "\(runId):\(n):contract", question: "\(n) broke its contract on its first tier: keep the retry's answer?",
                                      step: n, checks: [CodeCheck(name: "contract (first tier)", passed: false, detail: issues.first ?? "")],
                                      revisedAlready: true)
            // The retry's own contract held: the adjudicator weighs the retry's answer, not the broken one.
            let held = result.nodes[n]?.status == .done
            let c2 = AdjudicationCase(id: c1.id, question: c1.question, step: n,
                                      checks: [CodeCheck(name: "contract (after climbing)", passed: held, detail: held ? "every declared output present" : (issues.last ?? ""))],
                                      revisedAlready: true)
            var dec = adj.decide(held ? c2 : c1, at: at)
            dec.evidence = issues.map { "first tier: " + $0 } + dec.evidence
            decisions.append(dec)
        }
        if let stop = result.stoppedAt {
            decisions.append(adj.decide(AdjudicationCase(id: "\(runId):\(stop):stop", question: "\(stop) stopped the run: what now?", step: stop,
                                                         checks: [CodeCheck(name: "\(stop) answered", passed: false, detail: result.stopReason ?? "")],
                                                         revisedAlready: true), at: at))
        } else {
            var checks: [CodeCheck] = []
            if let f = result.outputs["failures"] {
                let fails = f.array
                checks.append(CodeCheck(name: "html checks", passed: fails.isEmpty, detail: fails.isEmpty ? "no failure" : fails.map(\.text).prefix(3).joined(separator: "; ")))
            }
            var rubric: [String: Double] = [:]
            for (k, v) in result.outputs["scores"]?.object ?? [:] { if let d = v.double { rubric[k] = d } }
            var claims: [Claim] = []
            if let kind = result.outputs["kind"]?.string { claims.append(Claim(source: "classifier", value: kind)) }
            if let pk = result.outputs["playbook"]?["kind"]?.string ?? result.outputs["playbook"]?["for_kind"]?.string, let kind = claims.first?.value, pk != kind {
                claims.append(Claim(source: "matcher", value: pk))
            }
            let highStakes = !(recipe["writes"]?.array ?? []).isEmpty
            // LAB-3071: the question names what the desk makes (a proposal, or the renewals desk's recommendation).
            let made = result.outputs["html"] != nil ? "proposal" : (result.outputs["decision"] != nil ? "recommendation" : "result")
            let judged = contracts["write"] != nil ? "write" : (plan.nodes.last { result.nodes[$0.id]?.status == .done }?.id ?? "write")
            decisions.append(adj.decide(AdjudicationCase(id: "\(runId):quality", question: "Is the \(made) good enough to go to sign-off?", step: judged,
                                                         claims: claims, checks: checks, rubric: rubric, highStakes: highStakes), at: at))
        }
        for d in decisions { staging.append("decisions.jsonl", d.json) }

        // 5. Final outputs, the run's events, the manifest; what staging and packs saved.
        for name in ["html", "cover_note"] { if let v = result.outputs[name] { try? staging.stageOutput(name, v) } }
        staging.write("dag.json", .object(["shape": .string(plan.shape.rawValue), "wall_seconds": .number(result.wallSeconds),
                                           "serial_seconds": .number(result.serialSeconds), "status": .string(result.status),
                                           "events": .array(result.events.map { e in .object(["at": .number(e.at), "node": .string(e.node), "part": e.part.map { .string($0) } ?? .null,
                                                                                              "kind": .string(e.kind), "detail": .string(e.detail)]) })]))
        var inline = 0, byRef = 0, withPacks = 0, without = 0, prefix = 0
        var producedSoFar = 0
        let allFiles = Set(p.agents.flatMap { $0["tools_context"]?.strings ?? [] }.filter { $0.contains("/") })
        let filesTokens = allFiles.compactMap { FileManager.default.contents(atPath: p.root + "/" + $0)?.count }.reduce(0, +) / 4
        for n in plan.nodes {
            guard let c = contracts[n.id], result.nodes[n.id]?.status == .done else { continue }
            let reads = c.inputs.compactMap { staging.refs[$0.name]?.tokens }.reduce(0, +)
            inline += producedSoFar
            byRef += reads + c.inputs.count * 6
            if let pk = exec.packs[n.id] {
                withPacks += pk.tokens; prefix += pk.cacheablePrefixTokens
                without += (pk.items.filter { $0.kind == "instructions" }.map(\.tokens).reduce(0, +)) + filesTokens + producedSoFar
            }
            producedSoFar += c.outputs.compactMap { staging.refs[$0.name]?.tokens }.reduce(0, +)
        }
        let manifest: JSONValue = .object([
            "run": .string(runId), "project": .string(p.id), "recipe": .string(arch.recipeId), "request": .string(o.requestId),
            "shape": .string(plan.shape.rawValue), "status": .string(result.status), "started": .string(at),
            "packs": .object(exec.packs.mapValues { .string($0.version) }),
            "measures": .object(["wall_seconds": .number(result.wallSeconds), "serial_seconds": .number(result.serialSeconds),
                                 "tokens_by_reference": .number(Double(byRef)), "tokens_carrying_run_state": .number(Double(inline)),
                                 "pack_tokens": .number(Double(withPacks)), "pack_tokens_without_packs": .number(Double(without)),
                                 "pack_cacheable_prefix_tokens": .number(Double(prefix)), "cache_hits": .number(Double(exec.cacheHits))]),
            "labels": .array([.string("model answers: the example's recorded stand-ins (hand-written, not model output)"),
                              .string("timings: " + LatencyModel.label), .string("cost: price-index units by catalogue cost tier, not dollars"),
                              .string("tokens: estimated (characters / 4)")] + (o.seedFault ? [.string("a seeded fixture fault breaks the first model worker's L2 answer")] : [])),
        ])
        staging.write("manifest.json", manifest)
        return DesignRunReport(runId: runId, project: p.id, recipeId: arch.recipeId, requestId: o.requestId, architecture: arch, plan: plan, result: result,
                               packs: exec.packs, calls: sink.calls, savings: TierSavings.of(sink.calls),
                               staging: StagingSavings(inlineTokens: inline, byReferenceTokens: byRef),
                               packTokens: (withPacks, without, prefix), cacheHits: exec.cacheHits, decisions: decisions, folder: folder,
                               labels: manifest["labels"]?.strings ?? [], problems: arch.problems + plan.problems)
    }

    /// Earlier runs of a project, newest first.
    public static func runs(project: String, base: String = RunStaging.defaultBase) -> [String] {
        let dir = "\(base)/\(project)"
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []
        return names.filter { FileManager.default.fileExists(atPath: "\(dir)/\($0)/manifest.json") }.sorted(by: >)
    }

    /// Calls across every run of a project (what Insights reads).
    public static func calls(project: String, base: String = RunStaging.defaultBase) -> [ToolCallRecord] {
        runs(project: project, base: base).flatMap { r -> [ToolCallRecord] in
            guard let text = try? String(contentsOfFile: "\(base)/\(project)/\(r)/calls.jsonl", encoding: .utf8) else { return [] }
            return text.split(separator: "\n").compactMap { try? JSONDecoder().decode(ToolCallRecord.self, from: Data($0.utf8)) }
        }
    }
}

/// Stages each finished step's outputs (and its pack) before the next step builds its pack.
final class StagingExecutor: DagStepExecutor {
    let inner: EmulatorReplayExecutor
    let staging: RunStaging
    let dataClass: String
    init(inner: EmulatorReplayExecutor, staging: RunStaging, dataClass: String) { self.inner = inner; self.staging = staging; self.dataClass = dataClass }
    func execute(_ node: DagNode, part: DagPart?, attempt: Int, tier: ToolTier?, inputs: [String: JSONValue]) -> StepOutcome {
        let o = inner.execute(node, part: part, attempt: attempt, tier: tier, inputs: inputs)
        let dir = part.map { "\($0.id)" }
        try? staging.stageStep(node.id, part: attempt > 1 ? (dir.map { $0 + "-attempt\(attempt)" } ?? "attempt\(attempt)") : dir,
                               result: o.result, outputs: o.outputs, dataClass: dataClass, pack: inner.packs[node.id])
        return o
    }
}

import Foundation

// LAB-2968 · Agent design 3 · The execution model. A plan is
//   a pipeline  when every step has at most one step before it and one after it (Factory recipes v1),
//   a DAG       when a step waits for several (a join) or several start from one (a fan-out), with no way back,
//   a loop      when a transition leads back to an earlier step (loop-until-check recipes, a free agent loop).
// A DAG runs here: each step starts when every step it depends on is done; at most `maxParallel` run at once; a worker
// that takes a planner's scope list fans out (one subagent per part) and joins (the parts' outputs, in order); a step
// that fails or breaks its contract is retried within its budget, then escalated; a run stops starting steps when its
// budget is spent; a checkpoint resumes a run after the steps that finished.
//
// The runner keeps a virtual clock (each step's seconds come from its executor), so a run is deterministic and the
// wall time is comparable with the same steps run one after another (`serialSeconds`).

public enum PlanShape: String, Codable, Sendable {
    case pipeline, dag, loop
    public var title: String {
        switch self {
        case .pipeline: return "Pipeline"
        case .dag: return "DAG"
        case .loop: return "Loop"
        }
    }
    public var when: String {
        switch self {
        case .pipeline: return "each step feeds the next; nothing to run side by side"
        case .dag: return "independent steps run side by side, parts fan out and join; no way back"
        case .loop: return "a step can send the work back (revise until a check passes): run by the transition engine, bounded by rounds"
        }
    }
}

public struct DagNode: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var after: [String]
    public var kind: DesignRoleKind
    /// The input whose list this step fans out over (one part per item).
    public var fanOutOver: String?
    public var budget: RoleBudget
    /// Results besides `ok` the plan carries on from (a critic's `escalate` is evidence for the adjudicator, not a stop).
    public var continueOn: [String]
    public init(id: String, after: [String] = [], kind: DesignRoleKind = .worker, fanOutOver: String? = nil,
                budget: RoleBudget = RoleBudget(seconds: 60, costUnits: 10, retries: 1), continueOn: [String] = []) {
        self.id = id; self.after = after; self.kind = kind; self.fanOutOver = fanOutOver; self.budget = budget; self.continueOn = continueOn
    }
}

public struct DagPlan: Codable, Equatable, Sendable {
    public var nodes: [DagNode]
    public var maxParallel: Int
    public var runBudget: RoleBudget
    /// Transitions that lead back to an earlier step (they make the plan a loop).
    public var backEdges: [String]

    public init(nodes: [DagNode], maxParallel: Int = 3, runBudget: RoleBudget = RoleBudget(seconds: 600, costUnits: 1000, retries: 0),
                backEdges: [String] = []) {
        self.nodes = nodes; self.maxParallel = max(1, maxParallel); self.runBudget = runBudget; self.backEdges = backEdges
    }

    public func node(_ id: String) -> DagNode? { nodes.first { $0.id == id } }

    public var shape: PlanShape {
        if !backEdges.isEmpty { return .loop }
        var children: [String: Int] = [:]
        for n in nodes { for a in n.after { children[a, default: 0] += 1 } }
        let joins = nodes.contains { $0.after.count > 1 }
        let fans = children.values.contains { $0 > 1 } || nodes.contains { $0.fanOutOver != nil }
        return joins || fans ? .dag : .pipeline
    }

    /// Problems: an unknown dependency, or a cycle.
    public var problems: [String] {
        var out: [String] = []
        let ids = Set(nodes.map(\.id))
        for n in nodes { for a in n.after where !ids.contains(a) { out.append("\(n.id) waits for \(a), which is not a step") } }
        if levels == nil { out.append("the steps form a cycle") }
        return out
    }

    /// Steps by depth (0 = no dependency); nil when there is a cycle.
    public var levels: [[String]]? {
        var depth: [String: Int] = [:]
        var remaining = nodes
        var guardN = 0
        while !remaining.isEmpty {
            guardN += 1
            if guardN > nodes.count + 1 { return nil }
            var next: [DagNode] = []
            for n in remaining {
                if n.after.allSatisfy({ depth[$0] != nil || node($0) == nil }) {
                    depth[n.id] = (n.after.compactMap { depth[$0] }.max() ?? -1) + 1
                } else { next.append(n) }
            }
            if next.count == remaining.count { return nil }
            remaining = next
        }
        let maxD = depth.values.max() ?? -1
        guard maxD >= 0 else { return [] }
        return (0...maxD).map { d in nodes.filter { depth[$0.id] == d }.map(\.id) }
    }

    /// The plan for a system recipe: its stages, with an edge for every transition taken on success (`ok`) between two
    /// stages and every `waits_for`. Escalate edges go to gates and the adjudicator, not into the DAG.
    public static func from(recipe: JSONValue, architecture: AgentArchitecture, maxParallel: Int = 3) -> DagPlan {
        let stages = (recipe["stages"]?.array ?? []).compactMap { $0["id"]?.string }
        let order = Dictionary(uniqueKeysWithValues: stages.enumerated().map { ($1, $0) })
        var after: [String: [String]] = [:]
        var back: [String] = []
        var carryOn: [String: [String]] = [:]
        for st in recipe["stages"]?.array ?? [] {
            guard let id = st["id"]?.string else { continue }
            for w in st["waits_for"]?.strings ?? [] where order[w] != nil { after[id, default: []].append(w) }
        }
        for t in recipe["transitions"]?.array ?? [] {
            guard let f = t["from"]?.string, let to = t["to"]?.string, let fi = order[f], let ti = order[to], f != to else { continue }
            let w = t["when"] ?? .null
            let vals = (w["equals"]?.strings ?? []) + (w["in"]?.strings ?? [])
            guard vals.isEmpty || vals.contains("ok") else { continue }
            for v in vals where v != "ok" && !(carryOn[f] ?? []).contains(v) { carryOn[f, default: []].append(v) }
            if ti <= fi { back.append("\(f)>\(to)"); continue }
            if !(after[to] ?? []).contains(f) { after[to, default: []].append(f) }
        }
        let nodes = stages.map { id -> DagNode in
            let c = architecture.contract(id)
            return DagNode(id: id, after: (after[id] ?? []).sorted { (order[$0] ?? 0) < (order[$1] ?? 0) }, kind: c?.kind ?? .worker,
                           fanOutOver: c?.fanOutOver, budget: c?.budget ?? RoleBudget(seconds: 60, costUnits: 10, retries: 1),
                           continueOn: carryOn[id] ?? [])
        }
        let run = architecture.orchestrator?.budget ?? RoleBudget(seconds: 600, costUnits: 1000, retries: 0)
        return DagPlan(nodes: nodes, maxParallel: maxParallel, runBudget: run, backEdges: back)
    }
}

/// What a step returned.
public struct StepOutcome: Equatable, Sendable {
    /// ok · escalate · ask · failed
    public var result: String
    public var outputs: [String: JSONValue]
    public var seconds: Double
    public var costUnits: Double
    /// What the same step would cost all on L3.
    public var l3CostUnits: Double
    public var tokens: Int
    public var tier: ToolTier
    /// code · recorded · cache · real · person · seeded fault
    public var mode: String
    public var note: String
    public var tool: String
    public init(result: String, outputs: [String: JSONValue] = [:], seconds: Double, costUnits: Double = 0, l3CostUnits: Double = 0, tokens: Int = 0,
                tier: ToolTier = .l1, mode: String = "code", note: String = "", tool: String = "") {
        self.result = result; self.outputs = outputs; self.seconds = seconds; self.costUnits = costUnits; self.l3CostUnits = l3CostUnits
        self.tokens = tokens; self.tier = tier; self.mode = mode; self.note = note; self.tool = tool
    }
    public var answer: JSONValue { .object(["result": .string(result), "outputs": .object(outputs)]) }
}

/// One part of a fan-out: its index, the item, and a stable id from the item (`id` field) or the index.
public struct DagPart: Equatable, Sendable {
    public var index: Int
    public var of: Int
    public var item: JSONValue
    public var id: String { item["id"]?.string ?? "\(index + 1)" }
}

public protocol DagStepExecutor: AnyObject {
    /// Run one step (or one part of a fan-out) with the inputs the plan gives it. `attempt` starts at 1; `tier` is the
    /// tier the ladder asks for (a retry after a contract failure climbs).
    func execute(_ node: DagNode, part: DagPart?, attempt: Int, tier: ToolTier?, inputs: [String: JSONValue]) -> StepOutcome
}

public enum DagNodeStatus: String, Codable, Sendable { case pending, done, escalated, failed, skipped, resumed }

public struct DagEvent: Codable, Equatable, Sendable {
    public var at: Double
    public var node: String
    public var part: String?
    /// start · finish · retry · climb · fanout · join · escalate · skip · budget · resume · contract
    public var kind: String
    public var detail: String
    public init(at: Double, node: String, part: String? = nil, kind: String, detail: String = "") {
        self.at = at; self.node = node; self.part = part; self.kind = kind; self.detail = detail
    }
}

/// One step's run (a fan-out step: its parts together).
public struct DagNodeRun: Codable, Equatable, Sendable {
    public var id: String
    public var status: DagNodeStatus
    public var start: Double?
    public var end: Double?
    public var attempts: Int
    public var parts: Int
    public var costUnits: Double
    public var tier: ToolTier?
    public var mode: String
    public var result: String
    public var issues: [String]
    public var overBudget: Bool
    public var note: String
    public init(id: String) {
        self.id = id; status = .pending; attempts = 0; parts = 0; costUnits = 0; mode = ""; result = ""; issues = []; overBudget = false; note = ""
    }
}

/// The outputs of the steps that finished: what a resumed run starts from.
public struct DagCheckpoint: Codable, Equatable, Sendable {
    public var done: [String: [String: JSONValue]]
    public init(done: [String: [String: JSONValue]] = [:]) { self.done = done }
}

public struct DagRunResult: Equatable, Sendable {
    /// done · escalated · failed · budget
    public var status: String
    public var nodes: [String: DagNodeRun]
    public var events: [DagEvent]
    public var wallSeconds: Double
    /// The same attempts one after another.
    public var serialSeconds: Double
    public var costUnits: Double
    public var l3CostUnits: Double
    /// Every output so far, by port name.
    public var outputs: [String: JSONValue]
    /// The step that escalated or failed, and why.
    public var stoppedAt: String?
    public var stopReason: String?
    public var checkpoint: DagCheckpoint
    /// Every attempt, in finish order: what the tool-call record is built from.
    public var attempts: [(node: String, part: String?, attempt: Int, start: Double, outcome: StepOutcome, issues: [String])]

    public static func == (a: DagRunResult, b: DagRunResult) -> Bool {
        a.status == b.status && a.nodes == b.nodes && a.events == b.events && a.wallSeconds == b.wallSeconds && a.outputs == b.outputs
    }
    public var speedup: Double { wallSeconds == 0 ? 1 : serialSeconds / wallSeconds }
}

public struct DagRunner {
    public var plan: DagPlan
    public let executor: DagStepExecutor
    /// Contracts checked on every step's inputs and answer (nil = no checks).
    public var contracts: [String: RoleContract]

    public init(plan: DagPlan, executor: DagStepExecutor, contracts: [String: RoleContract] = [:]) {
        self.plan = plan; self.executor = executor; self.contracts = contracts
    }

    private struct Task { var node: String; var part: DagPart?; var attempt: Int; var tier: ToolTier? }
    private struct Running { var task: Task; var start: Double; var end: Double; var outcome: StepOutcome; var issues: [String] }

    /// `caseInputs`: what the case brings besides the request (its document, the controls; AgentArchitecture.caseInputs).
    public func run(request: JSONValue, caseInputs: [String: JSONValue] = [:], resume: DagCheckpoint? = nil) -> DagRunResult {
        var clock = 0.0
        var nodes = Dictionary(uniqueKeysWithValues: plan.nodes.map { ($0.id, DagNodeRun(id: $0.id)) })
        var events: [DagEvent] = []
        var outputs: [String: JSONValue] = caseInputs.merging(["request": request]) { _, r in r }
        var nodeOutputs: [String: [String: JSONValue]] = [:]
        var partOutputs: [String: [Int: [String: JSONValue]]] = [:]
        var partsLeft: [String: Int] = [:]
        var queue: [Task] = []
        var running: [Running] = []
        var started: Set<String> = []
        var serial = 0.0, cost = 0.0, l3 = 0.0
        var stopped: (String, String, String)? = nil   // node, reason, status
        var attempts: [(node: String, part: String?, attempt: Int, start: Double, outcome: StepOutcome, issues: [String])] = []
        let order = Dictionary(uniqueKeysWithValues: plan.nodes.enumerated().map { ($1.id, $0) })

        // Resume: the checkpoint's steps are done with their outputs; nothing of theirs runs again.
        for (id, outs) in resume?.done ?? [:] where nodes[id] != nil {
            nodes[id]!.status = .resumed
            nodeOutputs[id] = outs
            for (k, v) in outs { outputs[k] = v }
            started.insert(id)
            events.append(DagEvent(at: 0, node: id, kind: "resume", detail: "from the checkpoint"))
        }

        func isDone(_ id: String) -> Bool { nodes[id]?.status == .done || nodes[id]?.status == .resumed }

        func enqueueReady() {
            guard stopped == nil else { return }
            for n in plan.nodes where !started.contains(n.id) && n.after.allSatisfy(isDone) {
                started.insert(n.id)
                if let over = n.fanOutOver {
                    let items = outputs[over]?.array ?? []
                    if items.isEmpty {
                        queue.append(Task(node: n.id, part: nil, attempt: 1, tier: nil))
                    } else {
                        partsLeft[n.id] = items.count
                        nodes[n.id]!.parts = items.count
                        events.append(DagEvent(at: clock, node: n.id, kind: "fanout", detail: "\(items.count) parts over \(over)"))
                        for (i, it) in items.enumerated() { queue.append(Task(node: n.id, part: DagPart(index: i, of: items.count, item: it), attempt: 1, tier: nil)) }
                    }
                } else {
                    queue.append(Task(node: n.id, part: nil, attempt: 1, tier: nil))
                }
            }
            queue.sort { (order[$0.node] ?? 0, $0.part?.index ?? 0) < (order[$1.node] ?? 0, $1.part?.index ?? 0) }
        }

        func inputs(for n: DagNode, part: DagPart?) -> [String: JSONValue] {
            var ins = outputs
            if let p = part, let over = n.fanOutOver { ins[over] = p.item }
            return ins
        }

        func launch() {
            while running.count < plan.maxParallel, stopped == nil, !queue.isEmpty {
                if cost >= plan.runBudget.costUnits && plan.runBudget.costUnits > 0 {
                    stopped = (queue[0].node, "the run budget (\(dagFmt(plan.runBudget.costUnits)) units) is spent", "budget")
                    events.append(DagEvent(at: clock, node: queue[0].node, kind: "budget", detail: "run budget spent: nothing more starts"))
                    break
                }
                let t = queue.removeFirst()
                let n = plan.node(t.node)!
                let ins = inputs(for: n, part: t.part)
                var issues: [String] = []
                if let c = contracts[n.id] { issues += c.checkInputs(ins).map { "input \($0)" } }
                let o = executor.execute(n, part: t.part, attempt: t.attempt, tier: t.tier, inputs: ins)
                if let c = contracts[n.id] {
                    // A part answers for one item: its declared outputs hold that item's piece.
                    issues += c.checkOutput(o.answer).map { "output \($0)" }
                }
                if nodes[n.id]!.start == nil { nodes[n.id]!.start = clock }
                events.append(DagEvent(at: clock, node: n.id, part: t.part?.id, kind: "start",
                                       detail: "attempt \(t.attempt) · \(o.tier.label) · \(o.mode)"))
                running.append(Running(task: t, start: clock, end: clock + max(0, o.seconds), outcome: o, issues: issues))
            }
        }

        func finish(_ r: Running) {
            let n = plan.node(r.task.node)!
            let o = r.outcome
            serial += max(0, o.seconds); cost += o.costUnits; l3 += o.l3CostUnits
            attempts.append((n.id, r.task.part?.id, r.task.attempt, r.start, o, r.issues))
            nodes[n.id]!.attempts += 1
            nodes[n.id]!.costUnits += o.costUnits
            nodes[n.id]!.tier = max(nodes[n.id]!.tier ?? o.tier, o.tier)
            nodes[n.id]!.mode = o.mode
            if !o.note.isEmpty { nodes[n.id]!.note = o.note }
            if o.seconds > n.budget.seconds || (n.budget.costUnits > 0 && o.costUnits > n.budget.costUnits) {
                nodes[n.id]!.overBudget = true
                events.append(DagEvent(at: clock, node: n.id, part: r.task.part?.id, kind: "budget",
                                       detail: "over its budget (\(dagFmt(o.seconds)) s of \(dagFmt(n.budget.seconds)) s, \(dagFmt(o.costUnits)) of \(dagFmt(n.budget.costUnits)) units)"))
            }
            let broke = !r.issues.isEmpty
            if broke { events.append(DagEvent(at: clock, node: n.id, part: r.task.part?.id, kind: "contract", detail: r.issues.joined(separator: "; "))) }
            if o.result == "failed" || broke {
                if r.task.attempt <= n.budget.retries {
                    // Retry, one tier up when the tier's answer broke the contract (the ladder).
                    let up = broke ? TierLadder.climb(from: o.tier) : o.tier
                    if let up {
                        events.append(DagEvent(at: clock, node: n.id, part: r.task.part?.id, kind: up != o.tier ? "climb" : "retry",
                                               detail: up != o.tier ? "\(o.tier.label) → \(up.label): \(broke ? "contract broken" : o.note)" : "attempt \(r.task.attempt + 1)"))
                        queue.insert(Task(node: n.id, part: r.task.part, attempt: r.task.attempt + 1, tier: up), at: 0)
                        return
                    }
                }
                nodes[n.id]!.status = broke ? .escalated : .failed
                nodes[n.id]!.issues = r.issues
                nodes[n.id]!.result = o.result
                nodes[n.id]!.end = clock
                let why = broke ? "contract still broken after \(r.task.attempt) attempt(s): \(r.issues.joined(separator: "; "))" : (o.note.isEmpty ? "failed" : o.note)
                stopped = (n.id, why, broke ? "escalated" : "failed")
                events.append(DagEvent(at: clock, node: n.id, part: r.task.part?.id, kind: "escalate", detail: why))
                return
            }
            if o.result != "ok" && !n.continueOn.contains(o.result) {
                nodes[n.id]!.status = .escalated
                nodes[n.id]!.result = o.result
                nodes[n.id]!.end = clock
                let why = o.note.isEmpty ? "the step answered \(o.result)" : o.note
                stopped = (n.id, why, "escalated")
                events.append(DagEvent(at: clock, node: n.id, part: r.task.part?.id, kind: "escalate", detail: why))
                return
            }
            events.append(DagEvent(at: clock, node: n.id, part: r.task.part?.id, kind: "finish", detail: "\(o.result) · \(dagFmt(o.seconds)) s"))
            if let p = r.task.part {
                partOutputs[n.id, default: [:]][p.index] = o.outputs
                partsLeft[n.id]! -= 1
                guard partsLeft[n.id]! == 0 else { return }
                // Join: each declared output becomes the parts' values in order.
                var joined: [String: JSONValue] = [:]
                let byIndex = partOutputs[n.id] ?? [:]
                let keys = Set(byIndex.values.flatMap { $0.keys })
                for k in keys {
                    if k == "result" { joined[k] = "ok"; continue }
                    joined[k] = .array(byIndex.keys.sorted().compactMap { byIndex[$0]?[k] }.flatMap { v -> [JSONValue] in
                        if case .array(let a) = v { return a }; return [v]
                    })
                }
                events.append(DagEvent(at: clock, node: n.id, kind: "join", detail: "\(byIndex.count) parts joined"))
                complete(n.id, joined)
            } else {
                complete(n.id, o.outputs, result: o.result)
            }
        }

        func complete(_ id: String, _ outs: [String: JSONValue], result: String = "ok") {
            nodes[id]!.status = .done
            nodes[id]!.result = result
            nodes[id]!.end = clock
            nodeOutputs[id] = outs
            for (k, v) in outs where k != "result" { outputs[k] = v }
        }

        enqueueReady()
        launch()
        var guardN = 0
        while !running.isEmpty && guardN < 10_000 {
            guardN += 1
            let nextEnd = running.map(\.end).min()!
            clock = nextEnd
            let done = running.enumerated().filter { $0.element.end == nextEnd }
                .sorted { (order[$0.element.task.node] ?? 0, $0.element.task.part?.index ?? 0) < (order[$1.element.task.node] ?? 0, $1.element.task.part?.index ?? 0) }
            let doneIdx = Set(done.map(\.offset))
            let finished = done.map(\.element)
            running = running.enumerated().filter { !doneIdx.contains($0.offset) }.map(\.element)
            for r in finished { finish(r) }
            enqueueReady()
            launch()
        }
        for n in plan.nodes where nodes[n.id]!.status == .pending {
            nodes[n.id]!.status = .skipped
            events.append(DagEvent(at: clock, node: n.id, kind: "skip", detail: stopped.map { "not reached: \($0.0) stopped the run" } ?? "not reached"))
        }
        var cp = DagCheckpoint()
        for (id, outs) in nodeOutputs where isDone(id) { cp.done[id] = outs }
        return DagRunResult(status: stopped?.2 ?? "done", nodes: nodes, events: events, wallSeconds: clock, serialSeconds: serial,
                            costUnits: cost, l3CostUnits: l3, outputs: outputs, stoppedAt: stopped?.0, stopReason: stopped?.1,
                            checkpoint: cp, attempts: attempts)
    }
}

func dagFmt(_ d: Double) -> String {
    d == d.rounded() ? String(Int(d)) : String(format: "%.1f", d)
}

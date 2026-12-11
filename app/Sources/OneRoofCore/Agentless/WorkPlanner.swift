import Foundation

// LAB-2976 · Agentless 3: the work planner and allocator. An objective becomes steps; each step gets an agent, an
// account and a model, with the reason in words. Deterministic: the same objective, rules, accounts and usage give the
// same plan, so it shows at once and is tested here. (Named WorkPlanner / Allocator: it allocates agents to work. The
// agent-design lane's planner role orchestrates a system's own steps; the two are unrelated.)
//
// The optional model-assisted part follows the existing pattern (LocalModel.classify with routing.json's kinds): the
// app may refine a step's kind on the on-device model after the plan is shown, and re-allocates that step.

/// One step of a work plan.
public struct WorkStep: Identifiable, Equatable, Codable, Sendable {
    public var id: String
    public var title: String
    /// A routing kind (routing.json: research, design, code, review, test, docs, chore).
    public var kind: String
    public var prompt: String
    public var doneWhen: String
    public var depends: [String]

    public init(id: String, title: String, kind: String, prompt: String, doneWhen: String, depends: [String] = []) {
        self.id = id; self.title = title; self.kind = kind; self.prompt = prompt; self.doneWhen = doneWhen; self.depends = depends
    }
}

/// An agent, account and model a step can go to.
public struct WorkSeat: Equatable, Hashable, Codable, Sendable {
    public var agent: AgentKind
    /// The account id ("Claude2", "Codex1").
    public var account: String
    public var model: String?

    public init(agent: AgentKind, account: String, model: String? = nil) { self.agent = agent; self.account = account; self.model = model }

    /// "Claude2 · opus", "Kimi1".
    public var label: String { account + (model.map { " · \($0)" } ?? "") }
}

/// Who got a step, and why.
public struct Allocation: Identifiable, Equatable, Codable, Sendable {
    public var stepId: String
    public var seat: WorkSeat?
    public var reason: String
    /// The owner picked it (override): the allocator keeps it on every re-plan.
    public var pinned: Bool
    /// Every seat the rules allow for this step, best first (the override menu).
    public var alternatives: [WorkSeat]
    public var id: String { stepId }
}

/// A plan: steps and who does each.
public struct WorkPlan: Equatable, Codable, Sendable {
    public var objective: String
    public var doneWhen: String
    public var repo: String
    public var budget: String
    public var steps: [WorkStep]
    public var allocations: [Allocation]
    /// "rules" or "rules + on-device kinds".
    public var source: String

    public func allocation(_ stepId: String) -> Allocation? { allocations.first { $0.stepId == stepId } }

    /// The Objectives runner's plan (PlanRunner starts the steps, collects .done markers and rotates near-full seats).
    public func objectivePlan() -> Plan {
        Plan(objective: objective, done_when: doneWhen.isEmpty ? nil : doneWhen, steps: steps.map { s in
            let seat = allocation(s.id)?.seat
            return PlanStep(id: s.id, title: s.title, kind: s.kind, agent: seat?.agent.rawValue ?? "unassigned",
                            account: seat?.account, model: seat?.model, depends: s.depends.isEmpty ? nil : s.depends,
                            done_when: s.doneWhen, cost: nil, skill: nil, repo: nil, prompt: s.prompt)
        }, risks: nil, questions: nil)
    }
}

public enum WorkPlanner {
    /// The kinds that change code: the plan adds a review step after them, by another vendor.
    static let changesCode: Set<String> = ["code", "chore", "test"]

    /// An objective → its parts: numbered or bulleted lines, else sentences joined by "then" / ";".
    public static func clauses(_ objective: String) -> [String] {
        let lines = objective.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let bullet = try! NSRegularExpression(pattern: #"^(?:[-*•]|\d+[.)])\s+"#)
        func strip(_ s: String) -> String {
            bullet.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "")
        }
        if lines.count > 1 { return lines.map(strip).filter { !$0.isEmpty } }
        var text = " " + (lines.first.map(strip) ?? "") + " "
        for sep in [", and then ", ", then ", " and then ", "; then ", " then ", ";"] {
            text = text.replacingOccurrences(of: sep, with: "\u{1F}", options: .caseInsensitive)
        }
        return text.split(separator: "\u{1F}").map { $0.trimmingCharacters(in: .whitespaces.union(.init(charactersIn: ".,"))) }
            .filter { !$0.isEmpty }
    }

    static func capitalised(_ s: String) -> String { s.prefix(1).uppercased() + s.dropFirst() }

    /// The steps: one per part (in order, each after the one before), plus a review by another agent when any part
    /// changes code. The routing kind comes from the deterministic task guess (AgentRecords' TaskKind.guess).
    public static func steps(objective: String, doneWhen: String) -> [WorkStep] {
        let parts = clauses(objective)
        guard !parts.isEmpty else { return [] }
        var out: [WorkStep] = []
        for (i, p) in parts.enumerated() {
            let id = "s\(i + 1)"
            let kind = AgentRegistry.routingKind(TaskKind.guess(ask: p))
            let done = parts.count == 1 && !doneWhen.isEmpty ? doneWhen : "\(capitalised(p)) is finished and checked"
            out.append(WorkStep(id: id, title: capitalised(p), kind: kind, prompt: prompt(objective: objective, step: p,
                                n: i + 1, of: parts.count, doneWhen: done), doneWhen: done, depends: i == 0 ? [] : ["s\(i)"]))
        }
        if out.contains(where: { changesCode.contains($0.kind) }) && !out.contains(where: { $0.kind == "review" }) {
            let id = "s\(out.count + 1)"
            let done = doneWhen.isEmpty ? "Every finding is listed with file and line, or the change is approved" : doneWhen
            out.append(WorkStep(id: id, title: "Review the change", kind: "review",
                                prompt: "Review the changes made for this objective: \(objective)\nCorrectness first; every finding with file and line. Fix nothing yourself; list what to fix.",
                                doneWhen: done, depends: out.filter { changesCode.contains($0.kind) }.map(\.id)))
        }
        return out
    }

    static func prompt(objective: String, step: String, n: Int, of total: Int, doneWhen: String) -> String {
        total == 1
            ? "\(capitalised(step)).\nDone when: \(doneWhen)"
            : "Objective: \(objective)\nYour step (\(n) of \(total)): \(capitalised(step)).\nDone when: \(doneWhen)"
    }

    /// The whole plan: steps, then allocations.
    public static func plan(objective: String, doneWhen: String, repo: String, budget: String, registry: [RegistryEntry],
                            policy: RoutingPolicy, forecasts: [QuotaForecast], now: Date = Date()) -> WorkPlan {
        let s = steps(objective: objective, doneWhen: doneWhen)
        return WorkPlan(objective: objective, doneWhen: doneWhen, repo: repo, budget: budget, steps: s,
                        allocations: Allocator.allocate(s, registry: registry, policy: policy, forecasts: forecasts,
                                                        budget: budget, now: now),
                        source: "rules")
    }
}

public enum Allocator {
    /// A kind's choices in rule order, reordered by budget as the Router does: Light moves Opus last, Whatever it takes
    /// puts it first for design, code and review.
    public static func choices(kind: String, budget: String, policy: RoutingPolicy) -> [RoutingPolicy.Choice] {
        var c = policy.kinds[kind] ?? policy.kinds["code"] ?? RoutingPolicy.builtIn.kinds["code"]!
        let opus = { (x: RoutingPolicy.Choice) in x.agent == .claude && x.model == "opus" }
        if budget == "light" { c = c.filter { !opus($0) } + c.filter(opus) }
        else if budget == "max", ["design", "code", "review"].contains(kind) {
            if !c.contains(where: opus) { c.insert(.init(agent: .claude, model: "opus"), at: 0) }
            c = c.filter(opus) + c.filter { !opus($0) }
        }
        return c
    }

    /// The tighter window's use (nil: no reading).
    /// Windows that reset since the reading count as empty.
    static func worst(_ e: RegistryEntry, now: Date = Date()) -> Double? {
        guard let u = e.usage else { return nil }
        let five = u.fiveHourResets.map { $0 > now } ?? true ? u.fiveHour : 0
        let week = u.sevenDayResets.map { $0 > now } ?? true ? u.sevenDay : 0
        return [five, week].compactMap { $0 }.max()
    }

    /// Near its limit, counting only windows that have not reset since the reading.
    static func full(_ e: RegistryEntry, _ policy: RoutingPolicy, now: Date = Date()) -> Bool {
        guard let u = e.usage, !u.stale else { return false }
        let five = u.fiveHourResets.map { $0 > now } ?? true ? (u.fiveHour ?? 0) : 0
        let week = u.sevenDayResets.map { $0 > now } ?? true ? (u.sevenDay ?? 0) : 0
        return five >= policy.skipFiveHour || week >= policy.skipSevenDay
    }

    /// The share of its week an account would leave unused at its reset (the "use it or lose it" pull).
    static func waste(_ e: RegistryEntry, _ forecasts: [QuotaForecast]) -> Double? {
        guard let n = e.usageName else { return nil }
        return forecasts.first { $0.seat == n && $0.window == .sevenDay }?.unusedAtReset
    }

    static func usagePhrase(_ e: RegistryEntry, _ forecasts: [QuotaForecast], now: Date) -> String {
        guard let u = e.usage else { return "no usage reading" }
        var parts: [String] = []
        if let f = u.fiveHour, u.fiveHourResets.map({ $0 > now }) ?? true { parts.append("\(Int(f.rounded()))% of 5 h") }
        if let s = u.sevenDay, u.sevenDayResets.map({ $0 > now }) ?? true { parts.append("\(Int(s.rounded()))% of its week") }
        if parts.isEmpty, u.fiveHour != nil || u.sevenDay != nil { parts.append("its windows reset since the last reading") }
        if let w = waste(e, forecasts), w >= 1, let r = u.sevenDayResets {
            parts.append("~\(Int(w.rounded()))% would go unused at its reset in \(QuotaTracker.span(r.timeIntervalSince(now)))")
        }
        return parts.isEmpty ? "no usage reading" : parts.joined(separator: ", ")
    }

    /// Allocates every step. Per step: the rule list for its kind (budget-ordered); a review avoids the vendor of the
    /// steps it checks; seats near their limit are skipped; among an agent's accounts the planner prefers the one with
    /// fewer steps in this plan (lanes spread), then the one that would waste most of its week, then the emptier one.
    /// `pins` keep the owner's overrides.
    public static func allocate(_ steps: [WorkStep], registry: [RegistryEntry], policy: RoutingPolicy, forecasts: [QuotaForecast],
                                budget: String, pins: [String: WorkSeat] = [:], now: Date = Date()) -> [Allocation] {
        var load: [String: Int] = [:]
        var given: [String: WorkSeat] = [:]
        var out: [Allocation] = []
        for step in steps {
            let alts = alternatives(step, registry: registry, policy: policy, budget: budget)
            if let pin = pins[step.id] {
                out.append(Allocation(stepId: step.id, seat: pin, reason: "pinned by you", pinned: true, alternatives: alts))
                load[pin.account, default: 0] += 1; given[step.id] = pin
                continue
            }
            let avoid: Set<String> = step.kind == "review"
                ? Set(step.depends.compactMap { given[$0]?.agent.vendorFamily }) : []
            let list = choices(kind: step.kind, budget: budget, policy: policy)
            var skipped: [String] = []
            var picked: (WorkSeat, RegistryEntry, Int)?
            for (i, c) in list.enumerated() {
                if avoid.contains(c.agent.vendorFamily) {
                    skipped.append("\(c.agent.displayName) (same vendor as the work it reviews)"); continue
                }
                let accounts = registry.filter { $0.agent == c.agent }
                let usable = accounts.filter(\.allocatable)
                if usable.isEmpty {
                    if let a = accounts.first, let why = a.unavailableReason { skipped.append("\(c.agent.displayName) (\(why))") }
                    continue
                }
                let open = usable.filter { !full($0, policy, now: now) }
                for e in usable where full(e, policy, now: now) { skipped.append("\(e.id) (near its limit: \(usagePhrase(e, forecasts, now: now)))") }
                guard let best = open.min(by: { a, b in
                    let la = load[a.id, default: 0], lb = load[b.id, default: 0]
                    if la != lb { return la < lb }
                    let wa = waste(a, forecasts) ?? -1, wb = waste(b, forecasts) ?? -1
                    if wa != wb { return wa > wb }
                    return (worst(a, now: now) ?? 0) < (worst(b, now: now) ?? 0)
                }) else { continue }
                picked = (WorkSeat(agent: c.agent, account: best.id, model: c.model), best, i)
                break
            }
            guard let pick = picked else {
                out.append(Allocation(stepId: step.id, seat: nil,
                                      reason: "no agent available for \(step.kind)" + (skipped.isEmpty ? "" : " · skipped: " + skipped.joined(separator: ", ")),
                                      pinned: false, alternatives: alts))
                continue
            }
            let (seat, entry, rank) = pick
            var why = "\(step.kind) → \(seat.agent.displayName)\(seat.model.map { " \($0)" } ?? "") on \(entry.label): "
                + (rank == 0 ? "first choice for \(step.kind)" : "choice \(rank + 1) of \(list.count) for \(step.kind)")
            if budget != "normal" { why += " (\(budget == "light" ? "Light" : "Whatever it takes") budget)" }
            why += "; " + usagePhrase(entry, forecasts, now: now)
            if let s = entry.strength(step.kind), s.records > 0 { why += "; \(seat.agent.displayName) \(s.phrase) here" }
            let siblings = registry.filter { $0.agent == seat.agent && $0.allocatable }
            if siblings.count > 1, load[entry.id, default: 0] == 0, siblings.contains(where: { load[$0.id, default: 0] > 0 }) {
                why += "; spreads the plan across \(seat.agent.displayName) accounts"
            }
            if !skipped.isEmpty { why += " · skipped: " + skipped.joined(separator: ", ") }
            out.append(Allocation(stepId: step.id, seat: seat, reason: why, pinned: false, alternatives: alts))
            load[entry.id, default: 0] += 1; given[step.id] = seat
        }
        return out
    }

    /// Every seat the step's rules allow on this Mac (each usable account of each listed agent), rule order first.
    static func alternatives(_ step: WorkStep, registry: [RegistryEntry], policy: RoutingPolicy, budget: String) -> [WorkSeat] {
        var out: [WorkSeat] = []
        for c in choices(kind: step.kind, budget: budget, policy: policy) {
            for e in registry where e.agent == c.agent && e.allocatable {
                let s = WorkSeat(agent: c.agent, account: e.id, model: c.model)
                if !out.contains(s) { out.append(s) }
            }
        }
        // Then every other usable account, so an override can go anywhere.
        for e in registry where e.allocatable {
            let s = WorkSeat(agent: e.agent, account: e.id, model: nil)
            if !out.contains(where: { $0.account == s.account }) { out.append(s) }
        }
        return out
    }
}

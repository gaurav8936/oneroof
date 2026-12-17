import AppKit
import OneRoofCore

// LAB-2962 · agentless sessions: + New › Work… states the work; the work planner (OneRoofCore WorkPlanner/Allocator)
// splits it into steps and gives each an agent, account and model with a reason; the owner overrides any of them and
// starts the plan (a dry run by default). Started plans run as agentless objectives through the Objectives runner,
// and WorkCenter watches them (WorkLifecycle): close early when the done-when is reached or a session stalls, hand off
// when a window is nearly spent, and never touch a session that is waiting on the owner.

/// A step a dry run would have started.
struct WorkDryRun: Identifiable, Equatable {
    var id: String { stepId }
    var stepId: String
    var title: String
    var seat: WorkSeat?
    var mode: String
    var after: [String]
}

/// One row of the lifecycle panel.
struct WorkLifeRow: Identifiable, Equatable {
    var id: String { objectiveId + "·" + stepId }
    var objectiveId: String
    var objective: String
    var stepId: String
    var title: String
    var seat: String
    var sessionId: String?
    var verdict: WorkLifecycle.Verdict
}

final class WorkCenter: ObservableObject {
    static let shared = WorkCenter()

    @Published var history: [QuotaSample] = []
    @Published var forecasts: [QuotaForecast] = []
    @Published var registry: [RegistryEntry] = []
    @Published var plan: WorkPlan?
    @Published var pins: [String: WorkSeat] = [:]
    @Published var refining = false
    @Published var dryRun: [WorkDryRun] = []
    @Published var dryRunAt: Date?
    @Published var rows: [WorkLifeRow] = []
    @Published var log: [WorkLifecycle.LogEntry] = []
    /// Self-test only: lifecycle rows built from fixed inputs through the real WorkLifecycle.verdict.
    @Published var fixture = false

    /// Close early without asking (off by default: every close asks).
    @Published var closeWithoutAsking: Bool = WorkCenter.bool("work.closeEarlyWithoutConfirm", false) {
        didSet { UserDefaults.standard.set(closeWithoutAsking, forKey: "work.closeEarlyWithoutConfirm") }
    }
    /// Start as a dry run (on by default: nothing starts, nothing spends quota).
    @Published var dryRunDefault: Bool = WorkCenter.bool("work.dryRun", true) {
        didSet { UserDefaults.standard.set(dryRunDefault, forKey: "work.dryRun") }
    }

    static func bool(_ key: String, _ fallback: Bool) -> Bool {
        UserDefaults.standard.object(forKey: key) == nil ? fallback : UserDefaults.standard.bool(forKey: key)
    }

    private var loaded = false
    private var lastSeats: [SeatUsage] = []
    private var statusSince: [String: (SessionStatus, Date)] = [:]
    private var lastVerdict: [String: String] = [:]
    private var asking: Set<String> = []
    private var registryAt = Date.distantPast
    private var cachedRecords: [WorkRecord]?

    // MARK: Quota (LAB-2975)

    /// Called from the objectives tick (every 3 s): records new usage readings, rebuilds the registry now and then,
    /// and watches agentless objectives.
    func tick(_ model: AppModel) {
        if !loaded { loaded = true; history = SelfTest.isActive ? [] : QuotaTracker.load() }
        if model.seats != lastSeats || forecasts.isEmpty {
            lastSeats = model.seats
            history = QuotaTracker.merge(history, QuotaTracker.samples(model.seats))
            if !SelfTest.isActive { QuotaTracker.save(history) }
            forecasts = QuotaTracker.forecasts(model.seats, history: history)
            rebuildRegistry(model)
        } else if Date().timeIntervalSince(registryAt) > 600 {
            rebuildRegistry(model)
        }
        if !fixture { watch(model) }
    }

    func rebuildRegistry(_ model: AppModel) {
        registryAt = Date()
        if cachedRecords == nil { cachedRecords = Array(AgentCollector().loadCache().records.values) }
        let records = AgentRecordCenter.shared.records.isEmpty ? cachedRecords ?? [] : AgentRecordCenter.shared.records
        let installed = model.dockFacts?.installed
        registry = AgentRegistry.build(accounts: AgentAccounts.list(), policy: model.routingPolicy(), usage: model.seats,
                                       records: records, installed: { k in installed.map { $0.contains(k) } })
    }

    // MARK: Plan (LAB-2976)

    func makePlan(_ model: AppModel, objective: String, doneWhen: String, repo: String, budget: String) {
        rebuildRegistry(model)
        pins = [:]
        var p = WorkPlanner.plan(objective: objective, doneWhen: doneWhen, repo: repo, budget: budget, registry: registry,
                                 policy: model.routingPolicy(), forecasts: forecasts)
        p.allocations = Allocator.allocate(p.steps, registry: registry, policy: model.routingPolicy(), forecasts: forecasts,
                                           budget: budget, pins: pins)
        plan = p
        refineKinds(model)
    }

    /// ONR-98 · a plan for the iPad, built by the same rules, without touching the plan on the Mac's own Work window.
    func planFor(_ model: AppModel, objective: String, doneWhen: String, repo: String, budget: String) -> WorkPlan {
        rebuildRegistry(model)
        var p = WorkPlanner.plan(objective: objective, doneWhen: doneWhen, repo: repo, budget: budget, registry: registry,
                                 policy: model.routingPolicy(), forecasts: forecasts)
        p.allocations = Allocator.allocate(p.steps, registry: registry, policy: model.routingPolicy(), forecasts: forecasts,
                                           budget: budget, pins: [:])
        return p
    }

    /// The optional model step: the on-device classifier (LocalModel, the same as New session's suggestion) re-reads
    /// each step's kind; a step whose kind changes is re-allocated. The rules' plan is already on screen; with no model
    /// running nothing changes.
    private func refineKinds(_ model: AppModel) {
        guard let p = plan, !SelfTest.isActive else { return }
        let kinds = RoutingPolicy.kindDescriptions(agenticEngineering: model.settings.agenticEngineering.path)
        refining = true
        DispatchQueue.global(qos: .utility).async { [weak self] in
            var changed: [String: String] = [:]
            for s in p.steps where s.kind != "review" {
                if let k = LocalModel.shared.classify(s.title, kinds: kinds), k != s.kind { changed[s.id] = k }
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.refining = false
                guard var q = self.plan, q.objective == p.objective, !changed.isEmpty else { return }
                for i in q.steps.indices { if let k = changed[q.steps[i].id] { q.steps[i].kind = k } }
                q.source = "rules + on-device kinds (\(changed.count) changed)"
                self.plan = q
                self.reallocate(model)
            }
        }
    }

    func reallocate(_ model: AppModel) {
        guard var p = plan else { return }
        p.allocations = Allocator.allocate(p.steps, registry: registry, policy: model.routingPolicy(), forecasts: forecasts,
                                           budget: p.budget, pins: pins)
        plan = p
    }

    /// Override: pin a step to a seat (nil = back to the planner's pick).
    func override(_ model: AppModel, step: String, seat: WorkSeat?) {
        if let seat { pins[step] = seat } else { pins[step] = nil }
        reallocate(model)
    }

    // MARK: Start (LAB-2977)

    /// Dry run: lists what would start, in which permission mode, and starts nothing. Real: an agentless objective,
    /// approved at once, so the Objectives runner starts the steps (at most AppModel.stepCap at a time).
    func start(_ model: AppModel, dryRun: Bool) {
        guard let p = plan, !p.steps.isEmpty else { return }
        if dryRun {
            self.dryRun = p.steps.map { s in
                let seat = p.allocation(s.id)?.seat
                let mode = seat.map { model.settings.launchPermissionMode(for: $0.agent).label(for: $0.agent) } ?? "–"   // ONR-112 R1 #2
                return WorkDryRun(stepId: s.id, title: s.title, seat: seat, mode: mode, after: s.depends)
            }
            dryRunAt = Date()
            log.insert(.init(objective: p.objective, step: "all", what: "dry run",
                             reason: "\(p.steps.count) steps listed; nothing started, no quota spent"), at: 0)
            return
        }
        guard startNow(model, plan: p) else { return }
        plan = nil
        self.dryRun = []
    }

    /// Starts a plan for real (the Start button, and ONR-98's iPad Start): an agentless objective, approved at once.
    /// False when a step has no seat (nothing starts).
    @discardableResult
    func startNow(_ model: AppModel, plan p: WorkPlan) -> Bool {
        guard !p.steps.isEmpty, p.allocations.allSatisfy({ $0.seat != nil }) else { return false }
        var o = Objective(title: p.objective, doneWhen: p.doneWhen, repoPath: p.repo, workstream: Workspace.workstream(in: p.objective),
                          budget: p.budget, notes: "Planned by the work planner (+ New › Work…)")
        o.agentless = true
        o.plan = p.objectivePlan()
        o.status = .review
        model.saveObjective(o)
        model.approve(o)
        log.insert(.init(objective: p.objective, step: "all", what: "started",
                         reason: "\(p.steps.count) steps; each starts in your permission mode for its agent"), at: 0)
        return true
    }

    // MARK: Watch (LAB-2977)

    private func watch(_ model: AppModel) {
        let policy = model.routingPolicy()
        var out: [WorkLifeRow] = []
        let now = Date()
        for o in model.objectives where o.agentless {
            guard let plan = o.plan else { continue }
            for s in plan.steps {
                let sid = o.stepSessions[s.id]
                let item = sid.flatMap { model.item($0) }
                var quiet = 0.0
                if let sid, let st = item?.status {
                    if let prev = statusSince[sid], prev.0 == st { quiet = now.timeIntervalSince(prev.1) / 60 }
                    else { statusSince[sid] = (st, now) }
                }
                let seatName = s.account.flatMap { acc in
                    s.resolvedAgentKind.flatMap { k in AgentRegistry.usageName(AgentAccount(agent: k, number: AgentAccounts.number(acc, agent: k))) }
                }
                let input = WorkLifecycle.Input(status: item?.status, live: item?.liveAgent != nil, marker: o.stepResults[s.id],
                                                quietMinutes: quiet, usage: seatName.flatMap { n in model.seats.first { $0.seat == n } },
                                                rotating: o.rotating[s.id] != nil)
                let v: WorkLifecycle.Verdict = sid == nil && o.stepResults[s.id] == nil ? .starting : WorkLifecycle.verdict(input, policy: policy)
                let row = WorkLifeRow(objectiveId: o.id, objective: o.title, stepId: s.id, title: s.title,
                                      seat: (s.account ?? s.agent) + (s.model.map { " · \($0)" } ?? ""), sessionId: sid, verdict: v)
                if lastVerdict[row.id] != v.title {
                    lastVerdict[row.id] = v.title
                    if v != .starting { log.insert(.init(objective: o.title, step: s.id, what: v.title, reason: v.detail), at: 0) }
                }
                if WorkLifecycle.closesWithoutAsking(v, allowed: closeWithoutAsking) { closeEarly(model, row: row, confirmed: true) }
                out.append(row)
            }
        }
        if log.count > 200 { log.removeLast(log.count - 200) }
        if rows != out { rows = out }
    }

    /// Close a step's session early. Without `confirmed`, asks first (unless the setting allows it). A session waiting
    /// on the owner is never closed here.
    func closeEarly(_ model: AppModel, row: WorkLifeRow, confirmed: Bool = false) {
        guard row.verdict.closesEarly, let sid = row.sessionId, let item = model.item(sid), item.status != .needsYou else { return }
        if !confirmed && !closeWithoutAsking {
            guard !asking.contains(row.id) else { return }
            asking.insert(row.id)
            let c = WorkLifecycle.confirm(row.verdict, step: row.stepId, session: item.session.name)
            let a = NSAlert()
            a.messageText = c.title
            a.informativeText = c.message
            a.addButton(withTitle: "Close Session")
            a.addButton(withTitle: "Cancel")
            let ok = a.runModal() == .alertFirstButtonReturn
            asking.remove(row.id)
            guard ok else { return }
        }
        model.closeAgent(item, remember: false)
        if case .closeStalled = row.verdict, var o = model.objectives.first(where: { $0.id == row.objectiveId }) {
            // The step stays in the plan; the work pauses so nothing restarts it until you approve again.
            o.stepSessions[row.stepId] = nil
            o.status = .review
            model.saveObjective(o)
        }
        log.insert(.init(objective: row.objective, step: row.stepId, what: "closed early", reason: row.verdict.detail), at: 0)
    }

    // MARK: Self-test

    /// Lifecycle rows from fixed inputs (no sessions are started): one per verdict the panel can show.
    func loadFixture(_ model: AppModel) {
        fixture = true
        let policy = model.routingPolicy()
        let u = SeatUsage.reading(seat: "Codex", fiveHour: 93, fiveHourResets: Date().addingTimeInterval(3600), sevenDay: 40,
                                  sevenDayResets: Date().addingTimeInterval(86_400), updated: Date())
        let cases: [(String, String, String, WorkLifecycle.Input)] = [
            ("s1", "Fix the login crash", "Claude1 · opus", .init(status: .idle, live: true, marker: StepResult(ok: true, text: "crash fixed, 42 tests pass"), quietMinutes: 1, usage: nil)),
            ("s2", "Add a regression test", "Codex1", .init(status: .running, live: true, marker: nil, quietMinutes: 2, usage: u)),
            ("s3", "Update the docs", "Kimi1", .init(status: .idle, live: true, marker: nil, quietMinutes: 26, usage: nil)),
            ("s4", "Review the change", "Claude2 · sonnet", .init(status: .needsYou, live: true, marker: nil, quietMinutes: 4, usage: nil)),
            ("s5", "Ship notes", "Claude2 · haiku", .init(status: .running, live: true, marker: nil, quietMinutes: 0, usage: nil)),
        ]
        rows = cases.map { c in
            WorkLifeRow(objectiveId: "fixture", objective: "Fix the login crash, then add a test, then update the docs", stepId: c.0,
                        title: c.1, seat: c.2, sessionId: nil, verdict: WorkLifecycle.verdict(c.3, policy: policy))
        }
        log = rows.reversed().map { .init(objective: $0.objective, step: $0.stepId, what: $0.verdict.title, reason: $0.verdict.detail) }
    }
}

extension AppModel {
    /// + New › Work… (LAB-2978).
    func newWork() { WorkPlanWindow.show(model: self) }
}

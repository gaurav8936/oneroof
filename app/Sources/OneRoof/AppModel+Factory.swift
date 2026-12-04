import AppKit
import OneRoofCore

/// LAB-2362 · Factory v0 in the app: Run on a task makes a worktree, compiles the recipe into an objective's plan and
/// opens it for the owner to approve (FD2: every run is approved). The objectives engine runs the steps; every tick
/// `tickFactory` reads verdicts, starts the next round, runs the finish line and delivers the result (FD1).
final class FactoryCenter: ObservableObject {
    static let shared = FactoryCenter()
    let store = FactoryRunStore()
    @Published private(set) var runs: [FactoryRun] = []
    /// Runs whose finish line is running now (it runs off the main thread).
    var checking: Set<String> = []

    init() { runs = store.all() }

    func save(_ r: FactoryRun) {
        store.save(r)
        if let i = runs.firstIndex(where: { $0.id == r.id }) { runs[i] = r } else { runs.insert(r, at: 0) }
    }

    func runs(of recipeId: String) -> [FactoryRun] { runs.filter { $0.recipeId == recipeId } }

    /// LAB-2499 · runs waiting on a person at a v2 gate ("Waiting on you"), oldest first: the Inbox and the run page.
    var waitingGates: [GateWait] { GateWait.of(runs, recipes: RecipesV2.all()) }

    /// The work-in-flight board (§ 9.5) over every run.
    var workInFlight: WorkInFlight { WorkInFlight.of(runs) }
}

extension AppModel {
    /// Make the worktree, compile the plan and open it for approval. Returns the problems when it cannot run.
    func startFactoryRun(_ recipe: AgentRecipe, task: FactoryTask, done: @escaping ([String]) -> Void) {
        let pre = RecipeCompiler.compile(recipe, task: task, worktree: task.repoPath, runDir: NSTemporaryDirectory(),
                                         unavailable: RecipeCompiler.unavailable())
        guard pre.problems.isEmpty else { return done(pre.problems) }
        guard Workspace.isInsideProjects(task.repoPath), Workspace.repoRoot(for: task.repoPath) != nil else {
            return done(["pick a repo inside \(Workspace.projectsLabel)"])
        }
        let runId = UUID().uuidString
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let made = Result { try FactoryShell.makeWorktree(repo: task.repoPath, runId: runId) }
            DispatchQueue.main.async {
                guard let self else { return }
                guard case .success(let w) = made else {
                    if case .failure(let e) = made { done([e.localizedDescription]) }
                    return
                }
                var o = Objective(title: "Factory · \(recipe.name) · \(task.label)", doneWhen: task.doneWhen, repoPath: w.path,
                                  notes: "Factory run \(runId.prefix(8)) · recipe \(recipe.id)")
                let runDir = o.runDir(common: self.settings.sharedFolder)
                try? FileManager.default.createDirectory(atPath: runDir, withIntermediateDirectories: true)
                let c = RecipeCompiler.compile(recipe, task: task, worktree: w.path, runDir: runDir, unavailable: RecipeCompiler.unavailable())
                guard let plan = c.plan else { return done(c.problems) }
                o.plan = plan
                o.plan?.risks = c.notes
                o.status = .review
                self.saveObjective(o)
                FactoryCenter.shared.save(FactoryRun(id: runId, recipe: recipe, task: task, objectiveId: o.id, worktree: w.path, branch: w.branch))
                self.objectiveId = o.id   // the plan screen: edit any step, then Approve
                done([])
            }
        }
    }

    /// LAB-2499 · Run a v2 recipe on a task: the worktree, the first stages as the plan to approve, then stage by stage.
    func startFactoryRun(_ recipe: RecipeV2, task: FactoryTask, done: @escaping ([String]) -> Void) {
        let pre = RecipeV2Compiler.problems(recipe, task: task, unavailable: RecipeCompiler.unavailable())
        guard pre.isEmpty else { return done(pre) }
        guard Workspace.isInsideProjects(task.repoPath), Workspace.repoRoot(for: task.repoPath) != nil else {
            return done(["pick a repo inside \(Workspace.projectsLabel)"])
        }
        let runId = UUID().uuidString
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let made = Result { try FactoryShell.makeWorktree(repo: task.repoPath, runId: runId) }
            DispatchQueue.main.async {
                guard let self else { return }
                guard case .success(let w) = made else {
                    if case .failure(let e) = made { done([e.localizedDescription]) }
                    return
                }
                var o = Objective(title: "Factory · \(recipe.name) · \(task.label)", doneWhen: task.doneWhen, repoPath: w.path,
                                  notes: "Factory run \(runId.prefix(8)) · recipe \(recipe.id) v\(recipe.version)")
                let runDir = o.runDir(common: self.settings.sharedFolder)
                try? FileManager.default.createDirectory(atPath: runDir, withIntermediateDirectories: true)
                let (c, info) = FactoryRunnerV2.compile(recipe, task: task, worktree: w.path, runDir: runDir, unavailable: RecipeCompiler.unavailable())
                guard let plan = c.plan, let info else { return done(c.problems) }
                o.plan = plan
                o.plan?.risks = c.notes
                o.status = .review
                self.saveObjective(o)
                var run = FactoryRun(id: runId, recipe: recipe, task: task, objectiveId: o.id, worktree: w.path, branch: w.branch)
                run.v2 = info
                FactoryCenter.shared.save(run)
                self.objectiveId = o.id
                done([])
            }
        }
    }

    /// LAB-2499 · a person answered a gate: the run goes where the gate says.
    func answerGate(runId: String, gate: String, answer: String) {
        let center = FactoryCenter.shared
        guard var run = center.runs.first(where: { $0.id == runId }), run.v2?.gate == gate,
              let recipe = RecipesV2.all().first(where: { $0.id == run.recipeId }),
              let o = objectives.first(where: { $0.id == run.objectiveId }) else { return }
        let runDir = o.runDir(common: settings.sharedFolder)
        applyV2(FactoryRunnerV2.answerGate(&run, recipe: recipe, answer: answer, runDir: runDir), run: &run, recipe: recipe, runDir: runDir)
        lastError = "Factory: \(gate) on \(run.task.label): \(answer)."
    }

    /// Act on a v2 decision: add the steps, run the finish line, split, wait at a gate, or end.
    private func applyV2(_ next: FactoryRunner.Next, run: inout FactoryRun, recipe: RecipeV2, runDir: String) {
        let center = FactoryCenter.shared
        switch next {
        case .wait:
            center.save(run)
        case .addRound(let steps, _):
            if var o = objectives.first(where: { $0.id == run.objectiveId }) {
                o.plan?.steps += steps
                o.status = .running
                saveObjective(o)
            }
            center.save(run)
        case .gate(let g):
            center.save(run)
            lastError = "Factory: \(run.recipeName) on \(run.task.label) waits for you at \(g)."
        case .end(let status, let why):
            end(&run, status, why)
        case .split(let parts):
            center.checking.insert(run.id)
            center.save(run)
            let r0 = run
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                var made: [String: (path: String, branch: String)] = [:], failure: String?
                for p in parts {
                    do { made[p.id] = try FactoryShell.makeWorktree(repo: r0.task.repoPath, runId: r0.id, part: p.id, from: r0.branch) }
                    catch { failure = error.localizedDescription; break }
                }
                DispatchQueue.main.async {
                    guard let self else { return }
                    center.checking.remove(r0.id)
                    guard var r = center.runs.first(where: { $0.id == r0.id }), var o2 = self.objectives.first(where: { $0.id == r0.objectiveId }) else { return }
                    if let failure { self.end(&r, .failed, "Could not make the parts' worktrees: \(failure)"); return }
                    o2.plan?.steps += FactoryRunnerV2.fanOutSteps(&r, recipe: recipe, parts: parts, worktrees: made, runDir: runDir)
                    o2.status = .running
                    self.saveObjective(o2)
                    r.outcome = "Split into \(parts.count) part\(parts.count == 1 ? "" : "s"): " + parts.map(\.id).joined(separator: ", ")
                    center.save(r)
                }
            }
        case .runFinishLine:
            center.checking.insert(run.id)
            center.save(run)
            let check = recipe.finishCheck, dir = run.worktree, id = run.id
            let timeout = RecipeV2.seconds(recipe.finishTimeout) ?? 900
            DispatchQueue.global(qos: .utility).async { [weak self] in
                let result = FactoryShell.finishLine(check, in: dir, timeout: timeout)
                DispatchQueue.main.async {
                    guard let self else { return }
                    center.checking.remove(id)
                    guard var r = center.runs.first(where: { $0.id == id }) else { return }
                    let next = FactoryRunnerV2.afterFinishLine(&r, recipe: recipe, result: result, runDir: runDir)
                    if case .runFinishLine = next { center.save(r); return }
                    self.applyV2(next, run: &r, recipe: recipe, runDir: runDir)
                }
            }
        }
    }

    /// Rollback (blueprint Factory › Rollback): a finished run's worktree and branch are removed; the record stays.
    func discardFactoryRun(_ run: FactoryRun) {
        var r = run
        guard r.status.finished else { lastError = "Stop the run before discarding it."; return }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result {
                // Fan-out parts first (…-<part>), then the run's own worktree and branch.
                for p in FactoryShell.partWorktrees(repo: r.task.repoPath, runId: r.id) {
                    try FactoryShell.discard(repo: r.task.repoPath, worktree: p.path, branch: p.branch)
                }
                try FactoryShell.discard(repo: r.task.repoPath, worktree: r.worktree, branch: r.branch)
            }
            DispatchQueue.main.async {
                switch result {
                case .success:
                    r.delivered = "discarded: worktree and branch \(r.branch) removed, nothing landed"
                    FactoryCenter.shared.save(r)
                    self?.lastError = "Factory: \(r.task.label) rolled back (\(r.branch) removed)."
                case .failure(let e): self?.lastError = e.localizedDescription
                }
            }
        }
    }

    func stopFactoryRun(_ run: FactoryRun) {
        var r = run
        if let o = objectives.first(where: { $0.id == r.objectiveId }) { pause(o) }
        end(&r, .stopped, "Stopped by you.")
    }

    /// Called with the objectives tick.
    func tickFactory() {
        let center = FactoryCenter.shared
        let v2Recipes = center.runs.contains { $0.v2 != nil && !$0.status.finished } ? RecipesV2.all() : []
        for var run in center.runs where !run.status.finished && !center.checking.contains(run.id) {
            if run.v2 != nil {
                guard let recipe = v2Recipes.first(where: { $0.id == run.recipeId }) else { end(&run, .failed, "The recipe \(run.recipeId) is gone."); continue }
                guard let o = objectives.first(where: { $0.id == run.objectiveId }) else { end(&run, .stopped, "Its objective was deleted."); continue }
                if run.status == .review && o.status == .running { run.status = .running; run.startedAt = Date(); center.save(run) }
                let runDir = o.runDir(common: settings.sharedFolder)
                let before = run
                let next = FactoryRunnerV2.decide(&run, recipe: recipe, objective: o, runDir: runDir)
                if case .wait = next { if run != before { center.save(run) }; continue }
                applyV2(next, run: &run, recipe: recipe, runDir: runDir)
                continue
            }
            guard let recipe = AgentRecipes.load().recipes.first(where: { $0.id == run.recipeId }) else {
                end(&run, .failed, "The recipe \(run.recipeId) is gone."); continue
            }
            guard var o = objectives.first(where: { $0.id == run.objectiveId }) else {
                end(&run, .stopped, "Its objective was deleted."); continue
            }
            if run.status == .review && o.status == .running { run.status = .running; run.startedAt = Date(); center.save(run) }
            let runDir = o.runDir(common: settings.sharedFolder)
            let before = run
            switch FactoryRunner.decide(&run, recipe: recipe, objective: o, runDir: runDir) {
            case .wait:
                if run != before { center.save(run) }
            case .addRound(let steps, _):
                o.plan?.steps += steps
                o.status = .running
                saveObjective(o)
                center.save(run)
                lastError = "Factory: \(run.recipeName) went back for round \(run.round) on \(run.task.label)."
            case .end(let status, let why):
                end(&run, status, why)
            case .gate:
                center.save(run)   // v1 recipes have no gates
            case .split(let parts):
                // LAB-2427: a worktree per part from the run's branch, then the workers and the merger.
                center.checking.insert(run.id)
                let r0 = run, rd = runDir
                DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                    var made: [String: (path: String, branch: String)] = [:], failure: String?
                    for p in parts {
                        do { made[p.id] = try FactoryShell.makeWorktree(repo: r0.task.repoPath, runId: r0.id, part: p.id, from: r0.branch) }
                        catch { failure = error.localizedDescription; break }
                    }
                    DispatchQueue.main.async {
                        guard let self else { return }
                        center.checking.remove(r0.id)
                        guard var r = center.runs.first(where: { $0.id == r0.id }), var o2 = self.objectives.first(where: { $0.id == r0.objectiveId }) else { return }
                        if let failure { self.end(&r, .failed, "Could not make the parts' worktrees: \(failure)"); return }
                        o2.plan?.steps += FanOut.steps(recipe, task: r.task, runWorktree: r.worktree, runDir: rd, parts: parts, worktrees: made)
                        o2.status = .running
                        self.saveObjective(o2)
                        r.outcome = "Split into \(parts.count) part\(parts.count == 1 ? "" : "s"): " + parts.map(\.id).joined(separator: ", ")
                        center.save(r)
                    }
                }
            case .runFinishLine:
                center.checking.insert(run.id)
                center.save(run)
                let check = recipe.finishLine.check, dir = run.worktree
                DispatchQueue.global(qos: .utility).async { [weak self] in
                    let result = FactoryShell.finishLine(check, in: dir)
                    DispatchQueue.main.async {
                        guard let self else { return }
                        center.checking.remove(run.id)
                        guard var r = center.runs.first(where: { $0.id == run.id }) else { return }
                        switch FactoryRunner.afterFinishLine(&r, recipe: recipe, result: result, runDir: runDir) {
                        case .addRound(let steps, _):
                            if var o2 = self.objectives.first(where: { $0.id == r.objectiveId }) {
                                o2.plan?.steps += steps; o2.status = .running; self.saveObjective(o2)
                            }
                            center.save(r)
                        case .end(let status, let why): self.end(&r, status, why)
                        default: center.save(r)
                        }
                    }
                }
            }
        }
    }

    /// Record the end and deliver the result: always a report in the run folder; on QA, the ticket moves with the
    /// evidence. A branch is never pushed or merged here: the owner lands it (wt-land.sh) or opens the PR.
    private func end(_ run: inout FactoryRun, _ status: FactoryRun.Status, _ why: String) {
        run.status = status; run.outcome = why; run.finishedAt = Date()
        let recipe = AgentRecipes.load().recipes.first { $0.id == run.recipeId }
        let result = recipe?.finishLine.result ?? RecipesV2.all().first { $0.id == run.recipeId }?.finishResult
        let o = objectives.first { $0.id == run.objectiveId }
        let report = (o?.runDir(common: settings.sharedFolder) ?? Workspace.appSupport + "/runs") + "/factory-report.md"
        try? FactoryRunner.evidence(run).write(toFile: report, atomically: true, encoding: .utf8)
        var delivered = "report \(report)"
        if status == .passed, result == "qa", let ticket = run.task.ticket,
           let team = ticket.split(separator: "-").first.map(String.init) {
            moveTicket(id: ticket, team: team, to: "QA", comment: FactoryRunner.evidence(run))
            delivered = "\(ticket) moved to QA with the evidence"
        } else if status == .passed, result == "pr" {
            delivered = "branch \(run.branch) ready: land it with wt-land.sh or open a PR"
        }
        run.delivered = delivered
        FactoryCenter.shared.save(run)
        lastError = "Factory: \(run.recipeName) on \(run.task.label) \(status.rawValue). \(delivered)."
    }

    func moveTicket(id: String, team key: String, to state: String, comment: String) {
        var s = Session(name: "", repoPath: Workspace.projectsRoot)
        s.ticketId = id; s.ticketTeam = key
        moveTicket(of: s, to: state, comment: comment)
    }
}

import Foundation

// LAB-2362 · Factory v0: run a recipe on a task. A recipe (AgentRecipe) plus a task compiles to a Plan, the owner
// approves it on the objectives plan screen, the objectives engine runs the steps as sessions in a worktree, and this
// file reads what the roles leave behind (handoffs, verdicts), decides the next round, runs the finish line and keeps
// the run record. Pure: no UI, no Linear; the app wires the results (AppModel+Factory.swift).
// Strategy: labs/oneroof/docs/architecture/studio/02_factory.md · decisions FD1–FD5 (LAB-2411–2415).

/// What a run works on: a Linear ticket (the default) or a typed ask with no ticket.
public struct FactoryTask: Codable, Equatable, Sendable {
    public var ticket: String?
    public var title: String
    public var details: String
    public var doneWhen: String
    /// The repo the work happens in; the run gets its own worktree inside it.
    public var repoPath: String

    public init(ticket: String? = nil, title: String, details: String = "", doneWhen: String = "", repoPath: String) {
        self.ticket = ticket; self.title = title; self.details = details; self.doneWhen = doneWhen; self.repoPath = repoPath
    }

    public var label: String { ticket.map { "\($0) · \(title)" } ?? title }
}

/// A checker's, tester's or judge's answer, read from `<runDir>/<step>.verdict`.
public struct Verdict: Codable, Equatable, Sendable {
    public var pass: Bool
    public var reasons: [String]
    /// The judge's pick: "first", "second" or "combined".
    public var pick: String?

    public init(pass: Bool, reasons: [String] = [], pick: String? = nil) { self.pass = pass; self.reasons = reasons; self.pick = pick }

    /// `VERDICT: PASS` or `VERDICT: FAIL` on its own line, then `- reason` lines; a judge adds `PICK: first|second|combined`.
    /// Anything else is not a verdict (nil), so a role that forgot the format is never read as a pass.
    public static func parse(_ text: String) -> Verdict? {
        var pass: Bool?, reasons: [String] = [], pick: String?
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            let upper = line.uppercased()
            if upper.hasPrefix("VERDICT:") {
                let v = upper.dropFirst("VERDICT:".count).trimmingCharacters(in: .whitespaces)
                if v.hasPrefix("PASS") { pass = true } else if v.hasPrefix("FAIL") { pass = false }
            } else if upper.hasPrefix("PICK:") {
                let p = line.dropFirst("PICK:".count).trimmingCharacters(in: .whitespaces).lowercased()
                if ["first", "second", "combined"].contains(p) { pick = p }
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                reasons.append(String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces))
            }
        }
        guard let pass else { return nil }
        return Verdict(pass: pass, reasons: reasons, pick: pick)
    }
}

/// The finish line's check, as it ran.
public struct FinishResult: Codable, Equatable, Sendable {
    public var command: String
    public var exitCode: Int32
    /// The last lines of its output (evidence for the QA comment).
    public var outputTail: String
    public var seconds: Double
    public var passed: Bool { exitCode == 0 }
    public init(command: String, exitCode: Int32, outputTail: String, seconds: Double) {
        self.command = command; self.exitCode = exitCode; self.outputTail = outputTail; self.seconds = seconds
    }
}

/// One run of a recipe on a task: the Factory's record, kept on the recipe page and read by Agents.
public struct FactoryRun: Codable, Identifiable, Equatable, Sendable {
    public enum Status: String, Codable, Sendable {
        /// Compiled; waiting for the owner to approve the plan.
        case review
        case running
        case passed
        case failed
        /// Stopped by the owner or by the budget.
        case stopped
        /// LAB-2499 · a v2 recipe's gate: waiting for a person's answer ("Waiting on you").
        case waitingGate

        public var finished: Bool { [.passed, .failed, .stopped].contains(self) }
    }

    public struct Member: Codable, Equatable, Sendable {
        public var role: String
        public var agent: String
        public var model: String?
        public init(role: String, agent: String, model: String?) { self.role = role; self.agent = agent; self.model = model }
    }

    public var id: String
    public var recipeId: String
    public var recipeName: String
    public var pattern: RecipePattern
    public var task: FactoryTask
    /// The objective that runs the steps.
    public var objectiveId: String
    public var worktree: String
    public var branch: String
    public var startedAt: Date
    public var finishedAt: Date?
    public var status: Status
    public var team: [Member]
    /// Rounds started (maker → checker and loop until the check passes repeat).
    public var round: Int
    /// Step id → verdict read from its file.
    public var verdicts: [String: Verdict]
    public var finish: FinishResult?
    /// Why it ended, in one line (the verdict's reasons, the failed step, the budget).
    public var outcome: String?
    /// Where the result went ("QA comment on LAB-…", "report …", "branch … ready to land").
    public var delivered: String?
    /// Measured by Agents when known; nil = not measured yet.
    public var dollars: Double?
    /// LAB-2429: step id → handoff headings it left out (nil = none checked yet).
    public var handoffGaps: [String: [String]]?
    /// LAB-2499: a run of a v2 recipe keeps where it is here (nil = a v1 run).
    public var v2: V2Info?

    /// A v2 run's place in its recipe: the engine's state, which step is which stage, the gate it waits at, and the
    /// time each stage and gate took (the work-in-flight board reads these).
    public struct V2Info: Codable, Equatable, Sendable {
        /// The recipe's version when the run started: a run keeps it.
        public var recipeVersion: Int
        public var state: RecipeRunState
        /// Step id → stage.
        public var stepStage: [String: String]
        /// Steps whose finish the engine has seen.
        public var processed: [String]
        public var gate: String?
        public var gateSince: Date?
        public var spans: [StageSpan]
        public var gateSpans: [StageSpan]

        public init(recipeVersion: Int) {
            self.recipeVersion = recipeVersion; self.state = RecipeRunState(); self.stepStage = [:]; self.processed = []
            self.gate = nil; self.gateSince = nil; self.spans = []; self.gateSpans = []
        }
    }

    public init(id: String = UUID().uuidString, recipe: AgentRecipe, task: FactoryTask, objectiveId: String,
                worktree: String, branch: String, startedAt: Date = Date()) {
        self.id = id; self.recipeId = recipe.id; self.recipeName = recipe.name; self.pattern = recipe.pattern; self.task = task
        self.objectiveId = objectiveId; self.worktree = worktree; self.branch = branch; self.startedAt = startedAt
        self.finishedAt = nil; self.status = .review; self.round = 1; self.verdicts = [:]; self.finish = nil
        self.outcome = nil; self.delivered = nil; self.dollars = nil
        self.team = recipe.roles.map { Member(role: $0.name, agent: $0.agent.rawValue, model: $0.model) }
    }

    /// A run of a v2 recipe (the pattern is the recipe's preset, else pipeline for the record).
    public init(id: String = UUID().uuidString, recipe: RecipeV2, task: FactoryTask, objectiveId: String,
                worktree: String, branch: String, startedAt: Date = Date()) {
        self.id = id; self.recipeId = recipe.id; self.recipeName = recipe.name; self.pattern = recipe.pattern ?? .pipeline; self.task = task
        self.objectiveId = objectiveId; self.worktree = worktree; self.branch = branch; self.startedAt = startedAt
        self.finishedAt = nil; self.status = .review; self.round = 1; self.verdicts = [:]; self.finish = nil
        self.outcome = nil; self.delivered = nil; self.dollars = nil
        self.team = recipe.roles.map { Member(role: $0.id, agent: $0.agentKind?.rawValue ?? $0.agent ?? $0.by.rawValue, model: $0.model) }
        self.v2 = V2Info(recipeVersion: recipe.version)
    }

    public var minutes: Double { (finishedAt ?? Date()).timeIntervalSince(startedAt) / 60 }
}

public enum RecipeCompiler {
    /// Patterns a run can use today. Fan-out → merge comes with LAB-2427.
    public static let runnable: Set<RecipePattern> = Set(RecipePattern.allCases)   // LAB-2427: fan-out → merge runs too
    /// Roles whose answer is a verdict One Roof reads.
    public static let verdictRoles: Set<String> = ["checker", "tester", "judge"]

    public struct Compiled: Equatable, Sendable {
        public var plan: Plan?
        /// Why it cannot run, in plain words; empty = it can.
        public var problems: [String]
        /// Things the owner should see on the plan screen before approving.
        public var notes: [String]
    }

    /// The Router's kind for a role, so rotation and the Agents record file it under the right kind.
    public static func kind(of role: String) -> String {
        switch role {
        case "maker", "builder", "worker", "merger": return "code"
        case "checker", "tester", "judge": return "review"
        case "writer": return "docs"
        default: return "research"
        }
    }

    /// The steps of one round, in the pattern's order, with ids `<role>` (round 1) or `<role>-<n>` (later rounds).
    static func roleOrder(_ p: RecipePattern) -> [(role: String, after: [String])] {
        switch p {
        case .pipeline: return [("planner", []), ("builder", ["planner"]), ("tester", ["builder"]), ("writer", ["tester"])]
        case .makerChecker: return [("maker", []), ("checker", ["maker"])]
        case .loopUntilCheck: return [("builder", []), ("checker", ["builder"])]
        case .twoAnswersJudge: return [("first", []), ("second", []), ("judge", ["first", "second"])]
        case .fanOutMerge: return [("splitter", []), ("worker", ["splitter"]), ("merger", ["worker"])]
        }
    }

    public static func stepId(_ role: String, round: Int) -> String { round <= 1 ? role : "\(role)-\(round)" }

    /// Recipe + task → the plan the owner approves. `unavailable` = agents not signed in on this Mac.
    public static func compile(_ r: AgentRecipe, task: FactoryTask, worktree: String, runDir: String,
                               unavailable: Set<AgentKind> = []) -> Compiled {
        var problems = r.problems, notes: [String] = []
        if !runnable.contains(r.pattern) {
            problems.append("\(r.pattern.title) does not run yet; pick another recipe")
        }
        if r.pattern == .fanOutMerge {
            notes.append("The splitter writes the parts; each part gets its own worktree and worker, at most \(min(r.budget.maxParallel, AgentRecipe.maxParallelLanes)) at once; the merger lands them in the run's worktree.")
        }
        if task.title.trimmingCharacters(in: .whitespaces).isEmpty { problems.append("the task has no title") }
        for role in r.roles where unavailable.contains(role.agent) {
            problems.append("role \(role.name) uses \(role.agent.displayName), which is not signed in on this Mac; sign it in or edit the recipe")
        }
        if task.doneWhen.trimmingCharacters(in: .whitespaces).isEmpty {
            notes.append("The task has no done-when; the roles work to the finish line check (\(r.finishLine.check)) alone.")
        }
        if [.makerChecker, .loopUntilCheck].contains(r.pattern) {
            notes.append("Up to \(r.budget.rounds) rounds: a failed check sends the work back with the reasons.")
        }
        notes.append("Budget: \(r.budget.minutes) minutes, $\(Int(r.budget.dollars)). The run stops when the minutes run out.")
        guard problems.isEmpty else { return Compiled(plan: nil, problems: problems, notes: notes) }
        // Fan-out: only the splitter is known before it runs; the workers and the merger come from its parts.
        let steps = r.pattern == .fanOutMerge
            ? Array(round(r, task: task, worktree: worktree, runDir: runDir, n: 1, sendBack: nil, after: []).prefix(1))
            : round(r, task: task, worktree: worktree, runDir: runDir, n: 1, sendBack: nil, after: [])
        let plan = Plan(objective: "Factory · \(r.name) · \(task.label)",
                        done_when: task.doneWhen.isEmpty ? "finish line passes: \(r.finishLine.check)" : task.doneWhen,
                        steps: steps, risks: nil, questions: nil)
        return Compiled(plan: plan, problems: [], notes: notes)
    }

    /// The steps for round `n`. `sendBack` = the reasons the last round failed; `after` = the step the round waits for.
    public static func round(_ r: AgentRecipe, task: FactoryTask, worktree: String, runDir: String, n: Int,
                             sendBack: [String]?, after: [String]) -> [PlanStep] {
        roleOrder(r.pattern).compactMap { item in
            guard let role = r.role(item.role) else { return nil }
            let id = stepId(item.role, round: n)
            let deps = item.after.isEmpty ? after : item.after.map { stepId($0, round: n) }
            let reads = deps.map { "\(runDir)/\($0).handoff.md" }
            return PlanStep(id: id, title: "\(item.role.capitalized)\(n > 1 ? " (round \(n))" : "")", kind: kind(of: item.role),
                            agent: role.agent.rawValue, account: nil, model: role.model, depends: deps.isEmpty ? nil : deps,
                            done_when: role.does, cost: nil, skill: nil, repo: worktree,
                            prompt: prompt(r, role: role, stepId: id, task: task, worktree: worktree, runDir: runDir,
                                           reads: reads, round: n, sendBack: sendBack))
        }
    }

    static func prompt(_ r: AgentRecipe, role: RecipeRole, stepId: String, task: FactoryTask, worktree: String, runDir: String,
                       reads: [String], round: Int, sendBack: [String]?) -> String {
        var out = ["You are the \(role.name) on a One Roof Factory team: recipe \"\(r.name)\" (\(r.pattern.title): \(r.pattern.steps))."]
        out.append("Your job: \(role.does)")
        out.append("Task: \(task.label)")
        if !task.details.isEmpty { out.append("Details:\n\(task.details)") }
        out.append("Done when: \(task.doneWhen.isEmpty ? "the finish line check passes" : task.doneWhen)")
        out.append("Finish line (One Roof runs it after the team): `\(r.finishLine.check)` in the worktree.")
        out.append("Work only in the worktree \(worktree)."
                   + (role.writes.isEmpty ? " You are read only: do not change any file except your handoff and verdict." : " Commit your changes there with a clear message."))
        if !reads.isEmpty { out.append("Read first, the handoff(s) from the role(s) before you:\n" + reads.map { "- \($0)" }.joined(separator: "\n")) }
        if let sendBack, !sendBack.isEmpty {
            out.append("This is round \(round). The last round's check did not pass. Fix these, and nothing else:\n"
                       + sendBack.map { "- \($0)" }.joined(separator: "\n"))
        }
        if role.name == "splitter" {
            out.append("Split the task into parts that touch different files, so they can be done in parallel and merged without conflicts. Write them to \(runDir)/parts.json as a JSON list: [{\"id\": \"p1\", \"title\": \"…\", \"ask\": \"what to do\", \"files\": [\"path\", …]}, …]. At most \(FanOut.maxParts) parts; ids are short letters and digits.")
        }
        out.append("When you finish, write the handoff for the next role to \(runDir)/\(stepId).handoff.md with exactly these four headings: " + Handoff.sections.map { "`## \($0)`" }.joined(separator: ", ") + ". Under each, short lines; write `none` where there is nothing.")
        if verdictRoles.contains(role.name) {
            var v = "Then write your verdict to \(runDir)/\(stepId).verdict in exactly this form: a line `VERDICT: PASS` or `VERDICT: FAIL`, then one `- reason` line per point, each citing evidence (file and line, test output, command run)."
            if role.name == "judge" { v += " Add a line `PICK: first`, `PICK: second` or `PICK: combined`, and write the final answer to answer.md in the worktree." }
            else { v += " FAIL only for a real defect against the task; say exactly what to change." }
            out.append(v)
        }
        return out.joined(separator: "\n\n")
    }
}

/// What to do next with a run, decided from its objective and the files the roles wrote. No side effects: the app
/// acts on the decision (start a round, run the finish line, deliver, record).
public enum FactoryRunner {
    public enum Next: Equatable, Sendable {
        /// Still working (or waiting for approval).
        case wait
        /// Add these steps (the next round) to the objective and keep running.
        case addRound([PlanStep], reasons: [String])
        /// Fan-out: the splitter wrote these parts; make a worktree for each and add the workers and the merger.
        case split([FanOutPart])
        /// The team is done; run the finish line.
        case runFinishLine
        /// The run ended without the finish line (a failed step, a FAIL with no rounds left, the budget).
        case end(FactoryRun.Status, String)
        /// LAB-2499 · a v2 gate: the run waits for a person's answer.
        case gate(String)
    }

    /// LAB-2429: check each finished step's handoff for the four headings; gaps go on the run's page.
    public static func readHandoffs(_ run: inout FactoryRun, objective: Objective, runDir: String) {
        guard let plan = objective.plan else { return }
        var gaps = run.handoffGaps ?? [:]
        for s in plan.steps where objective.stepResults[s.id]?.ok == true && gaps[s.id] == nil {
            let text = (try? String(contentsOfFile: "\(runDir)/\(s.id).handoff.md", encoding: .utf8)) ?? ""
            gaps[s.id] = text.isEmpty ? ["the handoff file"] : Handoff.parse(text).missing
        }
        run.handoffGaps = gaps
    }

    public static func readVerdicts(_ run: inout FactoryRun, plan: Plan, runDir: String) {
        for s in plan.steps where run.verdicts[s.id] == nil {
            let role = s.id.split(separator: "-").first.map(String.init) ?? s.id
            guard RecipeCompiler.verdictRoles.contains(role),
                  let text = try? String(contentsOfFile: "\(runDir)/\(s.id).verdict", encoding: .utf8),
                  let v = Verdict.parse(text) else { continue }
            run.verdicts[s.id] = v
        }
    }

    public static func decide(_ run: inout FactoryRun, recipe: AgentRecipe, objective: Objective, runDir: String,
                              now: Date = Date()) -> Next {
        guard !run.status.finished, objective.status != .draft, objective.status != .planning, let plan = objective.plan else { return .wait }
        if objective.status == .review { return .wait }
        if now.timeIntervalSince(run.startedAt) > Double(recipe.budget.minutes) * 60 {
            return .end(.stopped, "Out of budget: \(recipe.budget.minutes) minutes spent; the run stopped. Work so far is in \(run.branch).")
        }
        readVerdicts(&run, plan: plan, runDir: runDir)
        readHandoffs(&run, objective: objective, runDir: runDir)
        if objective.status == .failed {
            let failed = plan.steps.first { objective.stepResults[$0.id]?.ok == false }
            return .end(.failed, "Step \(failed?.id ?? "?") could not be done: \(failed.flatMap { objective.stepResults[$0.id]?.text } ?? "no reason given")")
        }
        guard objective.status == .done else { return .wait }

        // Every step finished. A verdict role that wrote no verdict is a failure, never a silent pass.
        for s in plan.steps {
            let role = s.id.split(separator: "-").first.map(String.init) ?? s.id
            if RecipeCompiler.verdictRoles.contains(role) && run.verdicts[s.id] == nil {
                return .end(.failed, "The \(role) finished without a verdict file (\(s.id).verdict).")
            }
        }
        let lastChecker = RecipeCompiler.stepId("checker", round: run.round)
        switch recipe.pattern {
        case .makerChecker, .loopUntilCheck:
            if let v = run.verdicts[lastChecker], !v.pass {
                guard run.round < recipe.budget.rounds else {
                    return .end(.failed, "Checker said FAIL after \(run.round) round\(run.round == 1 ? "" : "s") (the most the budget allows): " + v.reasons.joined(separator: "; "))
                }
                return .addRound(nextRound(&run, recipe: recipe, runDir: runDir, reasons: v.reasons), reasons: v.reasons)
            }
            return .runFinishLine
        case .pipeline, .twoAnswersJudge:
            if let (id, v) = run.verdicts.first(where: { !$0.value.pass }) {
                return .end(.failed, "\(id) said FAIL: " + v.reasons.joined(separator: "; "))
            }
            return .runFinishLine
        case .fanOutMerge:
            if !plan.steps.contains(where: { $0.id.hasPrefix("worker-") }) {
                let parts = FanOut.parts(runDir: runDir)
                guard !parts.isEmpty else { return .end(.failed, "The splitter wrote no usable parts (\(runDir)/parts.json).") }
                return .split(parts)
            }
            return .runFinishLine
        }
    }

    /// After the finish line: pass, or (loop until the check passes) another round while rounds are left.
    public static func afterFinishLine(_ run: inout FactoryRun, recipe: AgentRecipe, result: FinishResult, runDir: String) -> Next {
        run.finish = result
        if result.passed { return .end(.passed, "Finish line passed: `\(result.command)` exited 0.") }
        let reasons = ["The finish line `\(result.command)` failed (exit \(result.exitCode)). Last output:\n\(result.outputTail)"]
        if recipe.pattern == .loopUntilCheck || recipe.pattern == .makerChecker, run.round < recipe.budget.rounds {
            return .addRound(nextRound(&run, recipe: recipe, runDir: runDir, reasons: reasons), reasons: reasons)
        }
        return .end(.failed, "Finish line failed: `\(result.command)` exited \(result.exitCode).")
    }

    static func nextRound(_ run: inout FactoryRun, recipe: AgentRecipe, runDir: String, reasons: [String]) -> [PlanStep] {
        let waitFor = RecipeCompiler.stepId("checker", round: run.round)
        run.round += 1
        return RecipeCompiler.round(recipe, task: run.task, worktree: run.worktree, runDir: runDir, n: run.round,
                                    sendBack: reasons, after: [waitFor])
    }

    /// The evidence comment for QA, a PR body or the report.
    public static func evidence(_ run: FactoryRun) -> String {
        var out = ["**One Roof Factory run** · recipe \"\(run.recipeName)\" (\(run.pattern.title)) · \(run.status.rawValue.uppercased())"]
        out.append("Team: " + run.team.map { "\($0.role) = \($0.agent)\($0.model.map { " \($0)" } ?? "")" }.joined(separator: ", "))
        out.append("Rounds: \(run.round) · time: \(Int(run.minutes.rounded())) min" + (run.dollars.map { String(format: " · cost: $%.2f", $0) } ?? ""))
        for (id, v) in run.verdicts.sorted(by: { $0.key < $1.key }) {
            out.append("- \(id): \(v.pass ? "PASS" : "FAIL")\(v.pick.map { " (picked \($0))" } ?? "")" + (v.reasons.isEmpty ? "" : " — " + v.reasons.joined(separator: "; ")))
        }
        if let f = run.finish {
            out.append("Finish line `\(f.command)`: exit \(f.exitCode) in \(Int(f.seconds)) s")
            if !f.outputTail.isEmpty { out.append("```\n\(f.outputTail)\n```") }
        }
        let gaps = (run.handoffGaps ?? [:]).filter { !$0.value.isEmpty }.sorted { $0.key < $1.key }
        if !gaps.isEmpty { out.append("Handoffs missing: " + gaps.map { "\($0.key) (\($0.value.joined(separator: ", ")))" }.joined(separator: "; ")) }
        if let o = run.outcome { out.append(o) }
        out.append("Branch: `\(run.branch)` · worktree: `\(run.worktree)`")
        return out.joined(separator: "\n")
    }
}

/// Stats a recipe page shows next to its past runs.
public struct RecipeStats: Equatable, Sendable {
    public var runs: Int
    public var passed: Int
    public var finished: Int
    public var dollarsPerPass: Double?
    public var passRate: Double? { finished == 0 ? nil : Double(passed) / Double(finished) }

    public static func of(_ runs: [FactoryRun]) -> RecipeStats {
        let done = runs.filter { $0.status.finished }
        let passed = done.filter { $0.status == .passed }.count
        let costs = done.compactMap(\.dollars)
        let perPass = passed > 0 && costs.count == done.count ? costs.reduce(0, +) / Double(passed) : nil
        return RecipeStats(runs: runs.count, passed: passed, finished: done.count, dollarsPerPass: perPass)
    }
}

/// Run records: one JSON file per run in One Roof's data folder.
public struct FactoryRunStore: Sendable {
    public let dir: String
    public init(dir: String = Workspace.appSupport + "/factory-runs") { self.dir = dir }

    public func save(_ run: FactoryRun) {
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]; e.dateEncodingStrategy = .iso8601
        if let data = try? e.encode(run) { try? data.write(to: URL(fileURLWithPath: "\(dir)/\(run.id).json"), options: .atomic) }
    }

    /// Newest first.
    public func all() -> [FactoryRun] {
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
        let files = (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []
        return files.filter { $0.hasSuffix(".json") }
            .compactMap { try? d.decode(FactoryRun.self, from: Data(contentsOf: URL(fileURLWithPath: "\(dir)/\($0)"))) }
            .sorted { $0.startedAt > $1.startedAt }
    }

    public func runs(of recipeId: String) -> [FactoryRun] { all().filter { $0.recipeId == recipeId } }
}

/// The side-effecting helpers a run needs: its worktree and the finish line. Kept small so tests can run them on a
/// temporary git repo.
public enum FactoryShell {
    /// A worktree for the run at `<repo>/.worktrees/factory-<id8>` on branch `wt/factory/<id8>`, from the repo's HEAD;
    /// a fan-out part gets `…-<part>` from the run's branch.
    public static func makeWorktree(repo: String, runId: String, part: String? = nil, from: String = "HEAD") throws -> (path: String, branch: String) {
        let short = String(runId.prefix(8)).lowercased() + (part.map { "-" + $0.lowercased() } ?? "")
        let path = "\(repo)/.worktrees/factory-\(short)", branch = "wt/factory/\(short)"
        let r = run("/usr/bin/git", ["-C", repo, "worktree", "add", "-b", branch, path, from], in: repo, timeout: 60)
        guard r.exitCode == 0 else {
            throw NSError(domain: "Factory", code: Int(r.exitCode), userInfo: [NSLocalizedDescriptionKey: "Could not make the worktree: \(r.outputTail)"])
        }
        return (path, branch)
    }

    /// Roll a run back: remove its worktree and delete its branch. Nothing of it was landed (One Roof never pushes or
    /// merges a run), so the repo is as it was before the run. Refuses a branch that is not a Factory run's.
    public static func discard(repo: String, worktree: String, branch: String) throws {
        guard branch.hasPrefix("wt/factory/"), worktree.contains("/.worktrees/factory-") else {
            throw NSError(domain: "Factory", code: 2, userInfo: [NSLocalizedDescriptionKey: "\(branch) is not a Factory run's branch"])
        }
        if FileManager.default.fileExists(atPath: worktree) {
            let r = run("/usr/bin/git", ["-C", repo, "worktree", "remove", "--force", worktree], in: repo, timeout: 60)
            guard r.exitCode == 0 else { throw NSError(domain: "Factory", code: Int(r.exitCode), userInfo: [NSLocalizedDescriptionKey: "Could not remove the worktree: \(r.outputTail)"]) }
        }
        _ = run("/usr/bin/git", ["-C", repo, "worktree", "prune"], in: repo, timeout: 30)
        let b = run("/usr/bin/git", ["-C", repo, "branch", "-D", branch], in: repo, timeout: 30)
        guard b.exitCode == 0 || b.outputTail.contains("not found") else {
            throw NSError(domain: "Factory", code: Int(b.exitCode), userInfo: [NSLocalizedDescriptionKey: "Could not delete \(branch): \(b.outputTail)"])
        }
    }

    /// A fan-out run's part worktrees (`…/factory-<id8>-<part>`), with their branches.
    public static func partWorktrees(repo: String, runId: String) -> [(path: String, branch: String)] {
        let prefix = "/.worktrees/factory-\(runId.prefix(8).lowercased())-"
        let list = run("/usr/bin/git", ["-C", repo, "worktree", "list", "--porcelain"], in: repo, timeout: 30, tailLines: .max).outputTail
        return list.components(separatedBy: .newlines).filter { $0.hasPrefix("worktree ") && $0.contains(prefix) }.map {
            let path = String($0.dropFirst("worktree ".count))
            return (path, "wt/factory/" + String((path as NSString).lastPathComponent.dropFirst("factory-".count)))
        }
    }

    /// Run the finish line check in the worktree with a login shell, so it sees the owner's PATH.
    public static func finishLine(_ command: String, in dir: String, timeout: TimeInterval = 900) -> FinishResult {
        run("/bin/zsh", ["-lc", command], in: dir, timeout: timeout, label: command)
    }

    static func run(_ exe: String, _ args: [String], in dir: String, timeout: TimeInterval, label: String? = nil, tailLines: Int = 40) -> FinishResult {
        let p = Process(), pipe = Pipe(), start = Date()
        p.executableURL = URL(fileURLWithPath: exe); p.arguments = args
        p.currentDirectoryURL = URL(fileURLWithPath: dir)
        p.standardOutput = pipe; p.standardError = pipe
        var data = Data()
        let lock = NSLock()
        pipe.fileHandleForReading.readabilityHandler = { h in let d = h.availableData; lock.lock(); data.append(d); lock.unlock() }
        do { try p.run() } catch {
            return FinishResult(command: label ?? args.joined(separator: " "), exitCode: 127, outputTail: "\(error.localizedDescription)", seconds: 0)
        }
        let deadline = Date().addingTimeInterval(timeout)
        while p.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.1) }
        var timedOut = false
        if p.isRunning { p.terminate(); timedOut = true; p.waitUntilExit() }
        pipe.fileHandleForReading.readabilityHandler = nil
        lock.lock(); data.append(pipe.fileHandleForReading.readDataToEndOfFile()); let out = String(decoding: data, as: UTF8.self); lock.unlock()
        let tail = out.components(separatedBy: .newlines).suffix(tailLines).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return FinishResult(command: label ?? args.joined(separator: " "), exitCode: timedOut ? 124 : p.terminationStatus,
                            outputTail: timedOut ? tail + "\n(stopped after \(Int(timeout)) s)" : tail,
                            seconds: Date().timeIntervalSince(start))
    }
}

extension RecipeCompiler {
    /// Agents that cannot play a role on this Mac: every account of theirs is known to be signed out. An account whose
    /// sign-in cannot be checked from a file (nil) counts as available; the session itself asks.
    public static func unavailable(_ accounts: [AgentAccount] = AgentAccounts.list(),
                                   signedIn: (AgentAccount) -> Bool? = { AgentAccounts.signedIn($0) }) -> Set<AgentKind> {
        Set(Dictionary(grouping: accounts, by: \.agent).compactMap { agent, list in
            list.allSatisfy({ signedIn($0) == false }) ? agent : nil
        })
    }
}


// LAB-2427 · FA1.3 · Fan-out → merge: the splitter's parts, a worker per part in its own worktree, one merger.

public struct FanOutPart: Codable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var ask: String
    public var files: [String]
    public init(id: String, title: String, ask: String, files: [String] = []) { self.id = id; self.title = title; self.ask = ask; self.files = files }
}

public enum FanOut {
    public static let maxParts = 12

    /// The parts in `<runDir>/parts.json`: ids cleaned to letters and digits, duplicates and empty asks dropped, capped.
    public static func parts(runDir: String) -> [FanOutPart] {
        guard let d = FileManager.default.contents(atPath: runDir + "/parts.json"),
              let raw = try? JSONDecoder().decode([PartIn].self, from: d) else { return [] }
        var seen = Set<String>(), out: [FanOutPart] = []
        for (i, p) in raw.enumerated() {
            let id = String((p.id ?? "p\(i + 1)").lowercased().filter { $0.isLetter || $0.isNumber }.prefix(12))
            let ask = (p.ask ?? p.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !id.isEmpty, !ask.isEmpty, seen.insert(id).inserted else { continue }
            out.append(FanOutPart(id: id, title: p.title ?? ask, ask: ask, files: p.files ?? []))
            if out.count == maxParts { break }
        }
        return out
    }

    struct PartIn: Decodable { var id: String?; var title: String?; var ask: String?; var files: [String]? }

    /// A worker per part (each in its own worktree, after the splitter) and the merger (in the run's worktree, after
    /// every worker), with the branches it must merge.
    public static func steps(_ r: AgentRecipe, task: FactoryTask, runWorktree: String, runDir: String, parts: [FanOutPart],
                             worktrees: [String: (path: String, branch: String)]) -> [PlanStep] {
        guard let worker = r.role("worker"), let merger = r.role("merger") else { return [] }
        var out: [PlanStep] = []
        for p in parts {
            guard let w = worktrees[p.id] else { continue }
            var t = task; t.details = "Your part (\(p.id)): \(p.ask)" + (p.files.isEmpty ? "" : "\nFiles: " + p.files.joined(separator: ", ")) + (task.details.isEmpty ? "" : "\n\nThe whole task: \(task.details)")
            let id = "worker-\(p.id)"
            out.append(PlanStep(id: id, title: "Worker \(p.id): \(p.title)", kind: "code", agent: worker.agent.rawValue, account: nil, model: worker.model,
                                depends: ["splitter"], done_when: p.ask, cost: nil, skill: nil, repo: w.path,
                                prompt: RecipeCompiler.prompt(r, role: worker, stepId: id, task: t, worktree: w.path, runDir: runDir,
                                                              reads: ["\(runDir)/splitter.handoff.md"], round: 1, sendBack: nil)))
        }
        var mt = task
        let branches = parts.compactMap { worktrees[$0.id]?.branch }
        mt.details = "Merge these branches into this worktree, resolve conflicts, and run the whole check: " + branches.joined(separator: ", ") + (task.details.isEmpty ? "" : "\n\nThe whole task: \(task.details)")
        out.append(PlanStep(id: "merger", title: "Merger", kind: "code", agent: merger.agent.rawValue, account: nil, model: merger.model,
                            depends: out.map(\.id), done_when: merger.does, cost: nil, skill: nil, repo: runWorktree,
                            prompt: RecipeCompiler.prompt(r, role: merger, stepId: "merger", task: mt, worktree: runWorktree, runDir: runDir,
                                                          reads: out.map { "\(runDir)/\($0.id).handoff.md" }, round: 1, sendBack: nil)))
        return out
    }
}


/// LAB-2429 · the handoff between roles, with four required headings so the next role (and the run's page) can read it.
public enum Handoff {
    public static let sections = ["Did", "Files", "How to check", "Left"]

    /// The text under each required heading, and the headings that are missing or empty.
    public static func parse(_ text: String) -> (sections: [String: String], missing: [String]) {
        var cur: String?, out: [String: [String]] = [:]
        for line in text.components(separatedBy: .newlines) {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("#") {
                let h = t.drop(while: { $0 == "#" }).trimmingCharacters(in: .whitespaces).lowercased()
                cur = sections.first { $0.lowercased() == h }
                continue
            }
            if let cur, !t.isEmpty { out[cur, default: []].append(t) }
        }
        let joined = out.mapValues { $0.joined(separator: "\n") }
        return (joined, sections.filter { (joined[$0] ?? "").isEmpty })
    }
}

// LAB-2499 · E5 · Running a v2 recipe on the objectives engine: stage by stage. The transition engine decides where
// the work goes (code, never prose); gates pause the run until a person answers; the lead plays the first stage; every
// stage's `<runDir>/<step>.outputs.json` feeds the transitions. Verdict files, handoffs, budgets, fan-out and Discard
// work as in v1.
public enum FactoryRunnerV2 {
    /// Recipe + task → the first stages as the plan the owner approves, and the run's starting state.
    public static func compile(_ r: RecipeV2, task: FactoryTask, worktree: String, runDir: String,
                               unavailable: Set<AgentKind> = [], now: Date = Date()) -> (RecipeCompiler.Compiled, FactoryRun.V2Info?) {
        let problems = RecipeV2Compiler.problems(r, task: task, unavailable: unavailable)
        var notes: [String] = []
        if let lead = r.lead { notes.append("The lead (\(lead)) plays the first stage and reports where the work came from.") }
        for g in r.gates { notes.append("Gate \(g.id): waits for \(g.asks) (\(g.answers.joined(separator: " · ")))\(g.timeoutAfter.map { ", after \($0): \(g.timeoutThen ?? "remind")" } ?? "").") }
        if r.transitions.contains(where: { $0.when.roundsLeft == true }) { notes.append("Up to \(r.budget.rounds) rounds: a FAIL sends the work back with the reasons.") }
        if task.doneWhen.trimmingCharacters(in: .whitespaces).isEmpty { notes.append("The task has no done-when; the crew works to the finish line check alone.") }
        notes.append("Budget: \(r.budget.minutes) minutes, $\(Int(r.budget.dollars)). The run stops when either runs out.")
        guard problems.isEmpty else { return (RecipeCompiler.Compiled(plan: nil, problems: problems, notes: notes), nil) }
        var info = FactoryRun.V2Info(recipeVersion: r.version)
        guard case .start(let first) = TransitionEngine.start(r, state: &info.state) else {
            return (RecipeCompiler.Compiled(plan: nil, problems: ["no stage can start"], notes: notes), nil)
        }
        var steps: [PlanStep] = []
        for stage in first {
            guard let s = RecipeV2Compiler.step(r, stage: stage, n: 1, task: task, worktree: worktree, runDir: runDir, after: [], state: info.state) else { continue }
            steps.append(s); info.stepStage[s.id] = stage
            info.spans.append(StageSpan(stage: stage, step: s.id, start: now))
        }
        let plan = Plan(objective: "Factory · \(r.name) · \(task.label)",
                        done_when: task.doneWhen.isEmpty ? "finish line passes: \(r.finishCheck)" : task.doneWhen,
                        steps: steps, risks: nil, questions: nil)
        return (RecipeCompiler.Compiled(plan: plan, problems: [], notes: notes), info)
    }

    /// What to do next with a running v2 run.
    public static func decide(_ run: inout FactoryRun, recipe r: RecipeV2, objective: Objective, runDir: String,
                              now: Date = Date()) -> FactoryRunner.Next {
        guard var info = run.v2, !run.status.finished, objective.status != .draft, objective.status != .planning,
              objective.status != .review, let plan = objective.plan else { return .wait }
        defer { run.v2 = info; run.round = info.state.round }
        info.state.minutes = now.timeIntervalSince(run.startedAt) / 60
        info.state.dollars = run.dollars ?? 0
        if run.status == .waitingGate, let g = info.gate {
            if let since = info.gateSince, let next = TransitionEngine.timedOut(r, state: &info.state, gate: g, since: since, now: now) {
                if case .gate = next { return .wait }   // remind: the gate stays
                closeGate(&info, answer: "timed out", now: now)
                run.status = .running
                var added: [PlanStep] = []
                return act(next, recipe: r, run: &run, info: &info, task: run.task, runDir: runDir, after: [], added: &added, now: now) ?? (added.isEmpty ? .wait : .addRound(added, reasons: []))
            }
            return .wait
        }
        if let why = TransitionEngine.overBudget(r, info.state) { return .end(.stopped, why + " Work so far is in \(run.branch).") }
        FactoryRunner.readHandoffs(&run, objective: objective, runDir: runDir)
        if objective.status == .failed {
            let failed = plan.steps.first { objective.stepResults[$0.id]?.ok == false }
            return .end(.failed, "Step \(failed?.id ?? "?") could not be done: \(failed.flatMap { objective.stepResults[$0.id]?.text } ?? "no reason given")")
        }
        var added: [PlanStep] = []
        for s in plan.steps where objective.stepResults[s.id]?.ok == true && !info.processed.contains(s.id) {
            guard let stage = info.stepStage[s.id], let st = r.stage(stage) else { info.processed.append(s.id); continue }
            var done = [s.id]
            if st.fanOut {
                // A fan-out stage is done when every part's step is.
                let parts = info.stepStage.filter { $0.value == stage && !info.processed.contains($0.key) }.map(\.key)
                guard parts.allSatisfy({ objective.stepResults[$0]?.ok == true }) else { continue }
                done = parts
            }
            info.processed += done
            for id in done { if let i = info.spans.lastIndex(where: { $0.step == id && $0.end == nil }) { info.spans[i].end = now } }
            for (k, v) in RecipeV2Compiler.readOutputs(runDir: runDir, step: s.id) { info.state.outputs["\(stage).\(k)"] = v }
            if st.outputs.contains("parts") {
                let parts = FanOut.parts(runDir: runDir)
                info.state.outputs["\(stage).parts"] = parts.map(\.id).joined(separator: ", ")
            }
            if st.givesVerdict {
                guard let text = try? String(contentsOfFile: "\(runDir)/\(s.id).verdict", encoding: .utf8), let v = Verdict.parse(text) else {
                    return .end(.failed, "The \(stage) stage finished without a verdict file (\(s.id).verdict).")
                }
                run.verdicts[s.id] = v
                info.state.verdicts[stage] = v.pass ? "PASS" : "FAIL"
                info.state.reasons[stage] = v.reasons
                if let i = info.spans.lastIndex(where: { $0.step == s.id }) { info.spans[i].result = v.pass ? "PASS" : "FAIL" }
            }
            let next = TransitionEngine.after(r, state: &info.state, finished: stage)
            if let decision = act(next, recipe: r, run: &run, info: &info, task: run.task, runDir: runDir, after: done, added: &added, now: now) {
                if !added.isEmpty, case .gate = decision { return .addRound(added, reasons: []) }
                return decision
            }
        }
        if !added.isEmpty { return .addRound(added, reasons: info.state.reasons.values.first { !$0.isEmpty } ?? []) }
        if objective.status == .done && info.state.active.isEmpty && info.state.pending.isEmpty && info.gate == nil {
            return .end(.failed, "Every step finished but no stage led to the finish.")
        }
        return .wait
    }

    /// A person answered the gate the run waits at.
    public static func answerGate(_ run: inout FactoryRun, recipe r: RecipeV2, answer: String, runDir: String,
                                  now: Date = Date()) -> FactoryRunner.Next {
        guard var info = run.v2, run.status == .waitingGate, let g = info.gate else { return .wait }
        defer { run.v2 = info; run.round = info.state.round }
        closeGate(&info, answer: answer, now: now)
        run.status = .running
        let next = TransitionEngine.answer(r, state: &info.state, gate: g, answer: answer)
        var added: [PlanStep] = []
        let d = act(next, recipe: r, run: &run, info: &info, task: run.task, runDir: runDir, after: [], added: &added, now: now)
        if !added.isEmpty { return .addRound(added, reasons: []) }
        return d ?? .wait
    }

    /// The finish line ran: pass ends the run; a failure goes back while rounds are left.
    public static func afterFinishLine(_ run: inout FactoryRun, recipe r: RecipeV2, result: FinishResult, runDir: String,
                                       now: Date = Date()) -> FactoryRunner.Next {
        run.finish = result
        if result.passed { return .end(.passed, "Finish line passed: `\(result.command)` exited 0.") }
        guard var info = run.v2 else { return .end(.failed, "Finish line failed: `\(result.command)` exited \(result.exitCode).") }
        defer { run.v2 = info; run.round = info.state.round }
        let reason = "The finish line `\(result.command)` failed (exit \(result.exitCode)). Last output:\n\(result.outputTail)"
        let next = TransitionEngine.finishFailed(r, state: &info.state, reason: reason)
        var added: [PlanStep] = []
        if case .end = next { return .end(.failed, "Finish line failed: `\(result.command)` exited \(result.exitCode).") }
        let d = act(next, recipe: r, run: &run, info: &info, task: run.task, runDir: runDir, after: [], added: &added, now: now)
        if !added.isEmpty { return .addRound(added, reasons: [reason]) }
        return d ?? .wait
    }

    /// The fan-out stage's steps: one per part, each in its own worktree. Call after `.split`.
    public static func fanOutSteps(_ run: inout FactoryRun, recipe r: RecipeV2, parts: [FanOutPart],
                                   worktrees: [String: (path: String, branch: String)], runDir: String, now: Date = Date()) -> [PlanStep] {
        guard var info = run.v2, let stage = info.state.active.first(where: { r.stage($0)?.fanOut == true }),
              let st = r.stage(stage), let role = r.player(of: st) else { return [] }
        defer { run.v2 = info }
        let after = info.processed.last.map { [$0] } ?? []
        var out: [PlanStep] = []
        for p in parts {
            guard let w = worktrees[p.id] else { continue }
            let id = "\(stage)-\(p.id)"
            var task = run.task
            task.title = "\(run.task.title) · part \(p.id): \(p.title)"
            task.details = p.ask + (p.files.isEmpty ? "" : "\nFiles: " + p.files.joined(separator: ", "))
            guard var s = RecipeV2Compiler.step(r, stage: stage, n: 1, task: task, worktree: w.path, runDir: runDir, after: after, state: info.state) else { continue }
            s.id = id; s.title = "\(stage.capitalized) · \(p.id)"; s.agent = role.agentKind?.rawValue ?? s.agent
            s.prompt = s.prompt.replacingOccurrences(of: "\(runDir)/\(stage).", with: "\(runDir)/\(id).")
            out.append(s); info.stepStage[id] = stage
            info.spans.append(StageSpan(stage: stage, step: id, start: now))
        }
        return out
    }

    /// Turn the engine's answer into steps or a decision. Returns nil to keep going (steps were added or nothing to do).
    static func act(_ next: TransitionEngine.Next, recipe r: RecipeV2, run: inout FactoryRun, info: inout FactoryRun.V2Info,
                    task: FactoryTask, runDir: String, after: [String], added: inout [PlanStep], now: Date) -> FactoryRunner.Next? {
        switch next {
        case .wait: return nil
        case .finish: return .runFinishLine
        case .end(let why):
            // `end` is always short of the finish line: the run did not pass.
            return .end(.failed, why)
        case .gate(let g):
            info.gate = g; info.gateSince = now
            info.gateSpans.append(StageSpan(stage: g, step: g, start: now))
            run.status = .waitingGate
            return .gate(g)
        case .start(let stages):
            for stage in stages {
                guard let st = r.stage(stage) else { continue }
                if st.fanOut {
                    let parts = FanOut.parts(runDir: runDir)
                    guard !parts.isEmpty else { return .end(.failed, "The splitter wrote no usable parts (\(runDir)/parts.json).") }
                    return .split(parts)
                }
                let n = info.state.times(stage) + 1
                guard let s = RecipeV2Compiler.step(r, stage: stage, n: n, task: task, worktree: run.worktree, runDir: runDir,
                                                    after: after, state: info.state) else { continue }
                added.append(s); info.stepStage[s.id] = stage
                info.spans.append(StageSpan(stage: stage, step: s.id, start: now))
            }
            return nil
        }
    }

    static func closeGate(_ info: inout FactoryRun.V2Info, answer: String, now: Date) {
        if let i = info.gateSpans.lastIndex(where: { $0.end == nil }) { info.gateSpans[i].end = now; info.gateSpans[i].result = answer }
        info.gate = nil; info.gateSince = nil
    }
}

/// A run waiting on a person at a gate: what the Inbox and the run page show.
public struct GateWait: Equatable, Sendable, Identifiable {
    public var id: String { runId + ":" + gate }
    public var runId: String
    public var runLabel: String
    public var recipeName: String
    public var gate: String
    public var asks: String
    /// The outputs the gate shows, with their values.
    public var shows: [(String, String)]
    public var answers: [String]
    public var since: Date?

    public static func == (a: GateWait, b: GateWait) -> Bool {
        a.runId == b.runId && a.gate == b.gate && a.answers == b.answers && a.since == b.since
            && a.shows.map(\.0) == b.shows.map(\.0) && a.shows.map(\.1) == b.shows.map(\.1)
    }

    /// Every run waiting at a gate, oldest first.
    public static func of(_ runs: [FactoryRun], recipes: [RecipeV2]) -> [GateWait] {
        runs.compactMap { run -> GateWait? in
            guard run.status == .waitingGate, let info = run.v2, let g = info.gate,
                  let r = recipes.first(where: { $0.id == run.recipeId }), let gate = r.gate(g) else { return nil }
            let shows = gate.shows.map { ($0, info.state.outputs[$0] ?? "—") }
            return GateWait(runId: run.id, runLabel: run.task.label, recipeName: run.recipeName, gate: g, asks: gate.asks,
                            shows: shows, answers: gate.answers, since: info.gateSince)
        }.sorted { ($0.since ?? .distantPast) < ($1.since ?? .distantPast) }
    }
}

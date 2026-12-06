import Foundation

// Trials T7 · The headless side of mixed and real mode (design 08_trials § 15). Kept in its own file so TrialsCLI.swift
// only gains dispatch lines.
//
//   run --mode mixed|real [--slots FILE] [--runs N] [--only …] [--ship-gate] [--budget-usd X] [--budget-seconds S]
//                         [--json OUT] [--junit OUT] [--verdict FILE] [--no-store] [--trigger TEXT]
//   estimate  --mode real|mixed [--slots FILE] [--runs N] [--only …] [--ship-gate]   dollars and time, nothing runs
//   replay    N [--project DIR]                 re-run stored run N from its cassettes; exit 1 if any outcome differs
//   ship-gate [--project DIR] [--json OUT]      the Ship gate's rows (passed, carried, stale, failed, unsteady, skipped,
//                                               rehearsed, not run); exit 0 open · 1 held
//   draft     --from-real N:SCENARIO [--confirm]  a failed real case → a redacted ghost scenario (one click: --confirm)
//
// Exit codes as ever: 0 pass · 1 failed, changed or unsteady (or a held gate) · 2 usage · 3 over budget (the estimate
// over the budget, nothing started; or the meter stopped the run; the rest skipped).

extension TrialsCLI {
    public static let realUsage = """
      run      --mode mixed|real [--slots FILE] [--runs N] [--ship-gate] …   chosen slots real (mixed) or every slot real,
                                                each scenario 3× and all must agree (real); real answers go to a cassette
      estimate --mode real|mixed [--slots FILE] [--runs N] [--only …] [--ship-gate]   dollars and time before spending
      replay   N [--project DIR]               re-run stored run N from its cassettes (byte-identical outcomes, exit 1 if not)
      ship-gate [--project DIR] [--json OUT]   the Ship gate: every Ship-gate scenario passed in real since the last change on its path
      draft    --from-real N:SCENARIO [--confirm]   a failed real case → a redacted ghost scenario (written only with --confirm)
    """

    func loadPlan(_ o: Options, project: SystemProject) throws -> RealSlotPlan {
        let file = o.one("--slots").map(absolute)
        do {
            guard let plan = try RealSlotPlan.load(project: project, file: file) else {
                throw UsageError("no slot plan: write \(RealSlotPlan.file) (roles → slots) or give --slots FILE")
            }
            return plan
        } catch let e as RealSlotPlan.Problem { throw UsageError(e.message) }
    }

    /// The scenarios a real or mixed run takes: `--ship-gate` = the Ship-gate set's scenarios that cross a change since
    /// their last real pass (T4 planner), else `--only`, else all.
    func realSelection(_ o: Options, project: SystemProject, loaded: ScenarioCodec.Loaded) throws -> (scenarios: [Scenario], notes: [String], set: String, runs: Int?) {
        var selected = loaded.scenarios
        var notes: [String] = []
        var setName = "all", runs: Int?
        if o.flags.contains("--ship-gate") {
            guard let gate = ShipGateSet.load(project, scenarios: loaded.scenarios) else { throw UsageError("--ship-gate: this project has no trials") }
            let members = loaded.scenarios.filter { gate.members.contains($0.id) }
            let sel = RealPassFile.load(project.root).select(members, project: project)
            selected = members.filter { sel.selected[$0.id] != nil }
            setName = gate.id; runs = gate.runs
            notes.append("Ship-gate set (\(gate.source)): \(members.count) scenario(s), \(selected.count) cross a change since their last real pass, \(sel.carried.count) carried")
            for s in selected { notes.append("  run \(s.id): \(sel.selected[s.id]!)") }
            for id in members.map(\.id) where sel.carried[id] != nil { notes.append("  carry \(id): \(sel.carried[id]!)") }
        }
        if let only = o.values["--only"] {
            let want = Set(only.flatMap { $0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } }.filter { !$0.isEmpty })
            let known = Set(loaded.scenarios.map(\.id) + loaded.scenarios.flatMap { $0.tags ?? [] })
            let unknown = want.subtracting(known).sorted()
            if !unknown.isEmpty { throw UsageError("--only: no scenario has the id or tag \(unknown.joined(separator: ", "))") }
            selected = selected.filter { want.contains($0.id) || !want.isDisjoint(with: $0.tags ?? []) }
            setName = "only " + only.joined(separator: ",")
        }
        return (selected, notes, setName, runs)
    }

    func budgets(_ o: Options, project: SystemProject, mode: RunMode) throws -> (usd: Double?, seconds: Double?) {
        var usd: Double?, secs: Double?
        if let b = o.one("--budget-usd") { guard let v = Double(b), v >= 0 else { throw UsageError("--budget-usd \(b) is not a number ≥ 0") }; usd = v }
        if let b = o.one("--budget-seconds") { guard let v = Double(b), v >= 0 else { throw UsageError("--budget-seconds \(b) is not a number ≥ 0") }; secs = v }
        let suiteFile = TrialsLayout.suites(project)?.value
        let budgets = suiteFile?["budget"] ?? suiteFile?["defaults"]?["budget"]
        if usd == nil { usd = budgets?[mode.rawValue]?["usd"]?.double }
        if secs == nil { secs = budgets?[mode.rawValue]?["seconds"]?.double }
        return (usd, secs)
    }

    func runsOption(_ o: Options, default d: Int?) throws -> Int? {
        guard let n = o.one("--runs") else { return d }
        guard let k = Int(n), k >= 1 else { throw UsageError("--runs \(n) is not a whole number of at least 1") }
        return k
    }

    // MARK: run --mode mixed|real

    func realRunCommand(_ args: [String], mode: RunMode) -> Int32 {
        let cmd = "run --mode \(mode.rawValue)"
        let o: Options
        do {
            o = try Self.parse(args, allowed: ["--project", "--mode", "--only", "--runs", "--budget-usd", "--budget-seconds", "--json", "--junit",
                                                "--verdict", "--slots", "--verbose", "--quiet", "--trigger", "--no-store", "--ship-gate", "--target", "--store-set"])
        } catch let e as UsageError { return usageError(cmd, e.message) } catch { return usageError(cmd, "\(error)") }
        if let extra = o.positional.first { return usageError(cmd, "unexpected argument \(extra) (scenario ids go in --only)") }
        if let t = o.one("--target"), t != "emulator" { return notYet("run --target \(t)", "connected targets arrive with deploy smoke, after Trials M3") }
        let project: SystemProject, plan: RealSlotPlan
        let sel: (scenarios: [Scenario], notes: [String], set: String, runs: Int?)
        let budget: (usd: Double?, seconds: Double?)
        let runs: Int?
        let loaded: ScenarioCodec.Loaded
        do {
            project = try loadProject(o)
            plan = try loadPlan(o, project: project)
            loaded = ScenarioCodec.load(project)
            sel = try realSelection(o, project: project, loaded: loaded)
            budget = try budgets(o, project: project, mode: mode)
            let suiteRuns = TrialsLayout.suites(project)?.value["defaults"]?["real_runs"]?.double.map { Int($0) }
            runs = try runsOption(o, default: sel.runs ?? suiteRuns)
        } catch let e as UsageError { return usageError(cmd, e.message) } catch { return usageError(cmd, "\(error)") }

        var runner = RealModeRunner(project: project, mode: mode, plan: plan, runs: runs)
        runner.budgetUSD = budget.usd; runner.budgetSeconds = budget.seconds
        runner.allInvariants = o.flags.contains("--ship-gate")
        runner.now = now
        let quiet = o.flags.contains("--quiet")
        if !quiet { out("\(program) · \(project.name) · \(mode.rawValue) on the emulator · \(sel.scenarios.count) of \(loaded.scenarios.count) scenario(s) · \(runner.runs) run(s) each" + (plan.standIn ? " · stand-in slots" : "")) }
        for n in sel.notes where !quiet { out("  " + n) }
        let res = runner.run(sel.scenarios)
        if !quiet {
            for a in res.acceptance { out("  slot \(a.role): \(a.accepted ? "accepted" : "refused") · \(a.line)") }
            if let e = res.estimate { for l in e.text.split(separator: "\n") { out("  " + l) } }
        }
        if let r = res.refused {
            let code: Exit = res.over ? .overBudget : .usage
            err("\(program) \(cmd): \(r)")
            return code.rawValue
        }
        var suite = res.suite
        suite.problems = loaded.problems

        // Store the run, its cassettes beside it, and (real mode) the last real passes.
        var storedLine = "not stored (--no-store)"
        var runNumber: Int?
        if !o.flags.contains("--no-store") {
            do {
                let store = runStore(project)
                let stored = try store.store(suite, project: project, scenarios: loaded.scenarios, trigger: o.one("--trigger") ?? "roof trials \(cmd)",
                                             set: o.one("--store-set") ?? sel.set, at: now())
                runNumber = stored.number
                let p = try res.book.save(store, run: stored.number)
                storedLine = "stored as run #\(stored.number) (`\(program) show \(stored.number)`); cassettes \(p) (`\(program) replay \(stored.number)`)"
            } catch { storedLine = "not stored: \((error as? LocalizedError)?.errorDescription ?? "\(error)")" }
        }
        var realpassLine: String?
        if mode == .real {
            if project.readOnly || project.system["read_only"]?.bool == true {
                realpassLine = "\(RealPassFile.file) not written: \(project.name) is read-only (a reference); run on a copy to record real passes"
            } else {
                var f = RealPassFile.load(project.root)
                f.record(suite, project: project, run: runNumber, standIn: plan.standIn || plan.roles.values.contains { $0.kind == .standIn })
                do { try f.save(project.root); realpassLine = "\(RealPassFile.file): \(suite.passed) last real pass(es) recorded" }
                catch { realpassLine = "\(RealPassFile.file) not written: \(error.localizedDescription)" }
            }
        }

        let budgetReport = ScenarioReport.Budget(usd: budget.usd, seconds: budget.seconds, spentUSD: res.spentUSD,
                                                 spentSeconds: (suite.seconds * 1000).rounded() / 1000, over: res.over)
        let failedOrUnsteady = suite.runs.contains { $0.result == .fail || $0.result.isUnsteady } || !suite.problems.isEmpty
        let code: Exit = res.over ? .overBudget : (failedOrUnsteady ? .failed : .pass)
        let report = ScenarioReport(suite: suite, project: project, scenarios: loaded.scenarios, exitCode: code.rawValue,
                                    budget: (budget.usd != nil || budget.seconds != nil) ? budgetReport : nil, notes: sel.notes)
        for (opt, data) in [("--json", report.json), ("--junit", Data(report.junit.utf8)), ("--verdict", Data(report.verdict.utf8))] {
            guard let p = o.one(opt) else { continue }
            let path = absolute(p)
            do {
                try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
                try data.write(to: URL(fileURLWithPath: path), options: .atomic)
            } catch { err("\(program) \(cmd): cannot write \(opt) \(p): \(error.localizedDescription)"); return Exit.usage.rawValue }
        }
        if !quiet {
            for r in suite.runs where r.result != .pass || o.flags.contains("--verbose") {
                out("  \(r.line)")
                if !r.realRuns.isEmpty {
                    out("      runs: " + r.realRuns.map { "#\($0.run) \($0.result) \($0.signature) · \($0.calls) call(s) · \(String(format: "$%.5f", $0.usd))" }.joined(separator: " | "))
                }
            }
            for f in suite.problems.keys.sorted() { out("  \(f): \(suite.problems[f]!)") }
            out("  " + storedLine)
            if let l = realpassLine { out("  " + l) }
            let standIn = res.book.standInCalls
            out("  spent \(String(format: "$%.5f", res.spentUSD))" + (plan.standIn || standIn > 0 ? " (stand-in costs, not prices)" : "")
                + " · \(res.book.calls) real answer(s) in the cassettes" + (standIn > 0 ? ", \(standIn) from stand-in slots" : "")
                + (budget.usd.map { " · budget \(String(format: "$%.4f", $0))" } ?? ""))
            if res.over { out("  " + TrialsCLI.overBudget + ": the rest were skipped") }
            let unsteady = suite.runs.filter(\.result.isUnsteady).count
            out("\(report.summary) · \(report.failed) failed (\(unsteady) unsteady) · \(report.skipped) skipped · \(String(format: "%.2f", suite.seconds)) s → exit \(code.rawValue)")
        }
        return code.rawValue
    }

    // MARK: estimate

    func estimateCommand(_ args: [String]) -> Int32 {
        let o: Options
        do { o = try Self.parse(args, allowed: ["--project", "--mode", "--only", "--slots", "--runs", "--ship-gate", "--budget-usd"]) }
        catch let e as UsageError { return usageError("estimate", e.message) } catch { return usageError("estimate", "\(error)") }
        let modeText = o.one("--mode") ?? "real"
        guard let mode = RunMode(rawValue: modeText), mode != .mock else { return usageError("estimate", "--mode \(modeText): estimate takes real or mixed (all-mock costs nothing)") }
        do {
            let project = try loadProject(o)
            let plan = try loadPlan(o, project: project)
            let loaded = ScenarioCodec.load(project)
            let sel = try realSelection(o, project: project, loaded: loaded)
            let suiteRuns = TrialsLayout.suites(project)?.value["defaults"]?["real_runs"]?.double.map { Int($0) }
            let runs = mode == .real ? (try runsOption(o, default: sel.runs ?? suiteRuns) ?? 3) : 1
            let e = RealEstimate.make(project: project, scenarios: sel.scenarios, plan: plan, mode: mode, runs: runs)
            for n in sel.notes { out("  " + n) }
            out(e.text + (plan.standIn ? "\n  (stand-in slots: stand-in costs, not prices)" : ""))
            let b = try budgets(o, project: project, mode: mode)
            if let u = b.usd {
                out("  budget \(String(format: "$%.4f", u)): " + (e.usd > u ? "OVER: a run would not start (exit 3)" : "within"))
                if e.usd > u { return Exit.overBudget.rawValue }
            }
            return e.problems.isEmpty ? Exit.pass.rawValue : Exit.usage.rawValue
        } catch let e as UsageError { return usageError("estimate", e.message) } catch { return usageError("estimate", "\(error)") }
    }

    // MARK: replay

    func replayCommand(_ args: [String]) -> Int32 {
        let o: Options
        do { o = try Self.parse(args, allowed: ["--project", "--slots", "--quiet"]) }
        catch let e as UsageError { return usageError("replay", e.message) } catch { return usageError("replay", "\(error)") }
        guard let ns = o.positional.first, let n = Int(ns) else { return usageError("replay", "which stored run? give its number") }
        do {
            let project = try loadProject(o)
            let store = runStore(project)
            guard let run = try? store.load(n) else { err("\(program) replay: no stored run #\(n)"); return Exit.failed.rawValue }
            guard let mode = RunMode(rawValue: run.mode), mode != .mock else { return usageError("replay", "run #\(n) is all-mock: re-run it with `run`, it is deterministic") }
            guard let book = CassetteBook.load(store, run: n) else { err("\(program) replay: run #\(n) has no cassettes"); return Exit.failed.rawValue }
            let r = try Self.replay(run: run, book: book, project: project, plan: try loadPlan(o, project: project))
            if !o.flags.contains("--quiet") {
                for l in r.lines { out("  " + l) }
                out("replay of run #\(n) · \(r.identical) of \(r.total) outcome(s) identical, \(book.calls) answer(s) from the cassettes, nothing called → exit \(r.identical == r.total ? 0 : 1)")
            }
            return r.identical == r.total ? Exit.pass.rawValue : Exit.failed.rawValue
        } catch let e as UsageError { return usageError("replay", e.message) } catch { return usageError("replay", "\(error)") }
    }

    /// Re-runs a stored real or mixed run from its cassettes and compares each normalised outcome byte for byte.
    public static func replay(run: StoredRun, book: CassetteBook, project: SystemProject, plan: RealSlotPlan) throws -> (identical: Int, total: Int, lines: [String], suite: SuiteRun) {
        let mode = RunMode(rawValue: run.mode) ?? .mixed
        let byId = Dictionary(ScenarioCodec.load(project).scenarios.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let ran = run.scenarios.filter { $0.result != "skipped" }.compactMap { byId[$0.id] }
        var runner = RealModeRunner(project: project, mode: mode, plan: plan, runs: max(1, run.scenarios.compactMap { $0.realRuns?.count }.max() ?? 1))
        runner.replay = book
        let res = runner.run(ran)
        let enc = JSONEncoder(); enc.outputFormatting = [.sortedKeys]
        var same = 0, lines: [String] = []
        for r in res.suite.runs {
            let a = run.scenario(r.scenario)?.outcome.flatMap { try? enc.encode($0) }
            let b = r.outcome.flatMap { try? enc.encode($0) }
            if a != nil && a == b { same += 1; lines.append("\(r.scenario): identical") }
            else { lines.append("\(r.scenario): DIFFERS from run #\(run.number)") }
        }
        return (same, res.suite.runs.count, lines, res.suite)
    }

    // MARK: ship-gate

    func shipGateCommand(_ args: [String]) -> Int32 {
        let o: Options
        do { o = try Self.parse(args, allowed: ["--project", "--json", "--quiet"]) }
        catch let e as UsageError { return usageError("ship-gate", e.message) } catch { return usageError("ship-gate", "\(error)") }
        do {
            let project = try loadProject(o)
            let g = TrialsGate.evaluate(project: project, store: runStore(project))
            if !o.flags.contains("--quiet") {
                out("\(program) ship-gate · \(project.name) · \(g.set?.source ?? "no trials") · \(g.headline)")
                for r in g.rows { out("  \(r.status.rawValue.padding(toLength: 9, withPad: " ", startingAt: 0)) \(r.code.map { "\($0) " } ?? "")\(r.id): \(r.line)") }
                for e in g.crossPlaceErrors { out("  cross-place: \(e)") }
                out(g.ok ? "open: Promote may go ahead" + (g.standIn ? " (on stand-in real slots)" : "") + " → exit 0"
                         : "held: \(g.reasons.count) reason(s); run `\(program) run --mode real --ship-gate` → exit 1")
            }
            if let j = o.one("--json") {
                let rows: [JSONValue] = g.rows.map { .object(["id": .string($0.id), "code": $0.code.map { .string($0) } ?? .null, "status": .string($0.status.rawValue),
                                                              "line": .string($0.line), "stand_in": .bool($0.standIn)]) }
                let v: JSONValue = .object(["ok": .bool(g.ok), "applicable": .bool(g.applicable), "headline": .string(g.headline), "rows": .array(rows),
                                            "reasons": .array(g.reasons.map { .string($0) }), "cross_place_errors": .array(g.crossPlaceErrors.map { .string($0) })])
                let d = try JSONSerialization.data(withJSONObject: v.any, options: [.prettyPrinted, .sortedKeys])
                try d.write(to: URL(fileURLWithPath: absolute(j)))
            }
            return g.ok ? Exit.pass.rawValue : Exit.failed.rawValue
        } catch let e as UsageError { return usageError("ship-gate", e.message) } catch { return usageError("ship-gate", "\(error)") }
    }

    // MARK: draft --from-real

    func draftCommand(_ args: [String]) -> Int32 {
        guard args.contains(where: { $0.hasPrefix("--from-real") }) else {
            return notYet("draft", "drafting from an example or a coverage gap is on the Coverage page (Trials T5); here only --from-real N:SCENARIO (Trials T7)")
        }
        let o: Options
        do { o = try Self.parse(args.map { $0 == "--from-real" ? "--only" : $0.hasPrefix("--from-real=") ? "--only=" + $0.dropFirst(12) : $0 },
                                allowed: ["--project", "--only", "--confirm"]) }
        catch let e as UsageError { return usageError("draft", e.message) } catch { return usageError("draft", "\(error)") }
        guard let ref = o.one("--only"), let colon = ref.firstIndex(of: ":"), let n = Int(ref[..<colon]) else {
            return usageError("draft", "--from-real takes RUN:SCENARIO (e.g. 12:r01-go166-rule-change)")
        }
        let id = String(ref[ref.index(after: colon)...])
        do {
            let project = try loadProject(o)
            guard let run = try? runStore(project).load(n) else { err("\(program) draft: no stored run #\(n)"); return Exit.failed.rawValue }
            let d = try RealCaseDraft.draft(run: run, scenario: id, project: project)
            out(d.draft.yaml)
            out("# redacted: \(d.redacted.isEmpty ? "nothing found" : d.redacted.joined(separator: ", ")) · data class \(d.dataClass)")
            if o.flags.contains("--confirm") {
                let p = try d.write(project: project, confirmed: true)
                out("written: \(p)")
            } else {
                out("not written: add --confirm (the one click) to write \(d.draft.file)")
            }
            return Exit.pass.rawValue
        } catch let e as UsageError { return usageError("draft", e.message)
        } catch let e as RealCaseDraftError { err("\(program) draft: \(e.message)"); return Exit.failed.rawValue
        } catch { err("\(program) draft: \(error.localizedDescription)"); return Exit.failed.rawValue }
    }
}

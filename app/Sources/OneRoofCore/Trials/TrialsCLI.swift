import Foundation

// LAB-2550 · SCN-H2a · The headless runner (design 08_trials § 15, D56, D88): `oneroof-trials <command>`, wrapped by
// `bin/roof` as `roof trials` (and, for good, `roof scenarios`). It lives in OneRoofCore (no Ghostty, no AppKit) so
// Woodpecker, a Factory checker step and the unit tests all call the same code the app will. `Sources/oneroof-trials/`
// and the old name's thin forwarder `Sources/oneroof-scenarios/` only call `run` (Trials T0c, LAB-2692).
//
// Exit codes: 0 every scenario passed · 1 a scenario failed or changed, or a scenario file would not load · 2 usage or
// environment (bad option, no project, a command or mode a later phase brings) · 3 over budget (stopped; the rest
// skipped). 3 wins over 1: a stopped suite is not a finished one.

public struct TrialsCLI {
    /// LAB-2754: "X1–X12", from the checks themselves (the usage said X1–X10 after X11 and X12 were added).
    public static var checkRange: String { "X1–" + (CrossPlaceChecks.standard.last?.id ?? "X12") }

    public static let usage = """
    usage: oneroof-trials <command> [options]      (also: roof trials <command>; the old names
                                                    oneroof-scenarios and roof scenarios still work)

      run      [--project DIR] [--set NAME | --only id,tag,…] [--mode mock|mixed|real] [--changed PATH…]
               [--target emulator|URL] [--token-env NAME] [--runs N] [--budget-usd X] [--budget-seconds S]
               [--json OUT] [--junit OUT] [--verdict FILE] [--slots FILE] [--verbose] [--trigger TEXT] [--no-store]
      accept   ID… | --all  --note "why" --by TEAM_ID [--project DIR]   accept the differences: write trials/.baseline/<id>.json
      accept   --behaviour ID… --note "why" --by TEAM_ID [--project DIR]  accept new behaviour: edit the broken probes, append accepted:
    \(suitesUsage)
      rehearse RECIPE (--sample ID | --all | --list) [--project DIR] [--json] [--out FILE] [--draft [--full] [--write]]
                                                the Rehearse overlay's step list, headless (exit 4 = refused)
      check    [--project DIR] [--json OUT]     cross-place checks \(TrialsCLI.checkRange) on the files (no run)
      migrate  [--project DIR] [--dry-run] [--no-git]   move the old scenarios/ folder into trials/ (git mv)
    \(runsUsage)
      rig      [--project DIR] [--pull [--dry-run] | --check]   the rig (trials/rig.yaml): show, pull in from the project, or check drift
      impact   [--project DIR] [--set KEY=VALUE…] [--changed PATH…] [--base saved|head] [--fresh] [--json OUT]
               what a change does before you save: better / worse / changed / same per scenario
      impact   --sweep KEY=a..b [--steps N] [--no-store]   the regression set at neighbouring values (one run each)
    \(realUsage)

    --project defaults to the current folder. Exit: 0 pass · 1 failed, changed or unsteady · 2 usage or environment · 3 over budget.
    """

    public static let overBudget = "over budget: the suite stopped"

    public enum Exit: Int32 { case pass = 0, failed = 1, usage = 2, overBudget = 3 }

    /// The name this command was started as, in its messages: `oneroof-trials`, or `oneroof-scenarios` through the old
    /// name's forwarder.
    public var program: String = "oneroof-trials"
    /// Where the current folder is (relative paths resolve against it).
    public var cwd: String
    public var out: (String) -> Void
    public var err: (String) -> Void
    /// The clock the budget reads (tests make it jump).
    public var now: () -> Date

    public init(cwd: String = FileManager.default.currentDirectoryPath, out: @escaping (String) -> Void = { print($0) },
                err: @escaping (String) -> Void = { FileHandle.standardError.write(Data(($0 + "\n").utf8)) }, now: @escaping () -> Date = Date.init) {
        self.cwd = cwd; self.out = out; self.err = err; self.now = now
    }

    /// Run one command line (without the program name). Returns the exit code.
    public func run(_ args: [String]) -> Int32 {
        guard let cmd = args.first else { err(Self.usage); return Exit.usage.rawValue }
        let rest = Array(args.dropFirst())
        switch cmd {
        case "run": return runCommand(rest)
        case "accept": return acceptCommand(rest)
        case "rehearse": return rehearseCommand(rest)   // V2 F4 (RehearseCLI.swift)
        case "check": return checkCommand(rest)
        case "migrate": return migrateCommand(rest)
        case "runs": return runsCommand(rest)   // Trials T0l (TrialsRunsCLI.swift)
        case "show": return showCommand(rest)   // Trials T0l
        case "rig": return rigCommand(rest)             // Trials T2a (RigCLI.swift)
        case "suites": return suitesCommand(rest)       // Trials T3a (SuitesCLI.swift)
        case "hold": return holdCommand(rest)           // Trials T3e (SuitesCLI.swift)
        case "accepted": return acceptedCommand(rest)   // Trials T3f (SuitesCLI.swift)
        case "impact": return impactCommand(rest)       // Trials T4 (ImpactCLI.swift)
        case "draft": return draftCommand(rest)         // Trials T7: --from-real (RealModeCLI.swift)
        case "estimate": return estimateCommand(rest)   // Trials T7 (RealModeCLI.swift)
        case "replay": return replayCommand(rest)       // Trials T7
        case "ship-gate": return shipGateCommand(rest)  // Trials T7
        case "help", "-h", "--help": out(Self.usage); return Exit.pass.rawValue
        default: err("\(program): unknown command \(cmd)\n\n" + Self.usage); return Exit.usage.rawValue
        }
    }

    func notYet(_ cmd: String, _ why: String) -> Int32 {
        err("\(program) \(cmd): not yet. \(why).")
        return Exit.usage.rawValue
    }

    // MARK: Options

    struct Options {
        var values: [String: [String]] = [:]
        var flags: Set<String> = []
        var positional: [String] = []
        func one(_ k: String) -> String? { values[k]?.last }
    }

    static let valueOptions: Set<String> = ["--project", "--mode", "--only", "--target", "--token-env", "--runs", "--budget-usd",
                                            "--budget-seconds", "--json", "--junit", "--verdict", "--slots", "--note", "--by", "--set", "--store-set", "--place"]
    static let multiOptions: Set<String> = ["--changed"]
    static let flagOptions: Set<String> = ["--verbose", "--all", "--quiet", "--dry-run", "--no-git", "--no-store", "--behaviour", "--behavior", "--upgrade", "--ship-gate", "--confirm"]

    /// `--key value`, `--key=value`, `--changed a b c` (until the next option), flags and positional words.
    static func parse(_ args: [String], allowed: Set<String>) throws -> Options {
        var o = Options(), i = 0
        while i < args.count {
            var a = args[i]
            var inline: String?
            if a.hasPrefix("--"), let eq = a.firstIndex(of: "=") { inline = String(a[a.index(after: eq)...]); a = String(a[..<eq]) }
            if a.hasPrefix("-") && a != "-" {
                guard allowed.contains(a) else { throw UsageError("unknown option \(a)") }
                if flagOptions.contains(a) {
                    o.flags.insert(a)
                } else if multiOptions.contains(a) {
                    var vals: [String] = inline.map { [$0] } ?? []
                    while i + 1 < args.count, !args[i + 1].hasPrefix("--") { i += 1; vals.append(args[i]) }
                    guard !vals.isEmpty else { throw UsageError("\(a) needs at least one path") }
                    o.values[a, default: []] += vals
                } else {
                    if let v = inline { o.values[a, default: []].append(v) } else {
                        guard i + 1 < args.count else { throw UsageError("\(a) needs a value") }
                        i += 1; o.values[a, default: []].append(args[i])
                    }
                }
            } else {
                o.positional.append(a)
            }
            i += 1
        }
        return o
    }

    struct UsageError: Error { var message: String; init(_ m: String) { message = m } }

    func absolute(_ p: String) -> String {
        let e = (p as NSString).expandingTildeInPath
        return e.hasPrefix("/") ? (e as NSString).standardizingPath : ((cwd as NSString).appendingPathComponent(e) as NSString).standardizingPath
    }

    func loadProject(_ o: Options) throws -> SystemProject {
        let root = absolute(o.one("--project") ?? ".")
        do { return try SystemProject.load(root) } catch {
            throw UsageError("no system project at \(o.one("--project") ?? root): " + ((error as? LocalizedError)?.errorDescription ?? "\(error)"))
        }
    }

    // MARK: run

    func runCommand(_ args: [String]) -> Int32 {
        let o: Options
        do {
            o = try Self.parse(args, allowed: ["--project", "--mode", "--only", "--changed", "--target", "--token-env", "--runs", "--budget-usd",
                                                "--budget-seconds", "--json", "--junit", "--verdict", "--slots", "--verbose", "--quiet", "--trigger", "--no-store",
                                                "--set", "--store-set", "--ship-gate"])
        } catch let e as UsageError { return usageError("run", e.message) } catch { return usageError("run", "\(error)") }
        if let name = o.one("--set") { return runSet(name, args, o) }   // Trials T3a (SuitesCLI.swift)
        if let extra = o.positional.first { return usageError("run", "unexpected argument \(extra) (scenario ids go in --only)") }

        // Modes and targets a later phase brings: say so, never run something else in their place.
        let mode = o.one("--mode") ?? "mock"
        guard let runMode = RunMode(rawValue: mode) else { return usageError("run", "--mode \(mode) is not one of mock, mixed, real") }
        if runMode != .mock { return realRunCommand(args, mode: runMode) }   // Trials T7 (RealModeCLI.swift)
        if o.flags.contains("--ship-gate") { return usageError("run", "--ship-gate runs the Ship-gate set in real mode: add --mode real") }
        if let t = o.one("--target"), t != "emulator" {
            if t.hasPrefix("http://") || t.hasPrefix("https://") { return notYet("run --target \(t)", "connected targets (staging, a customer VM) arrive with deploy smoke, after Trials M3") }
            return usageError("run", "--target \(t) is not emulator or a URL")
        }
        if o.one("--slots") != nil { return usageError("run", "--slots plugs real slots in: add --mode mixed or --mode real") }
        if let n = o.one("--runs") {
            guard let k = Int(n), k >= 1 else { return usageError("run", "--runs \(n) is not a whole number of at least 1") }
            if k != 1 { return usageError("run", "--runs \(k): N runs apply to real mode (--mode real); a mock run is deterministic, so it runs once") }
        }
        var budgetUSD: Double?, budgetSeconds: Double?
        if let b = o.one("--budget-usd") { guard let v = Double(b), v >= 0 else { return usageError("run", "--budget-usd \(b) is not a number ≥ 0") }; budgetUSD = v }
        if let b = o.one("--budget-seconds") { guard let v = Double(b), v >= 0 else { return usageError("run", "--budget-seconds \(b) is not a number ≥ 0") }; budgetSeconds = v }

        let project: SystemProject
        do { project = try loadProject(o) } catch let e as UsageError { return usageError("run", e.message) } catch { return usageError("run", "\(error)") }
        let loaded = ScenarioCodec.load(project)
        var notes: [String] = []

        // The trial-set file's budget for this mode (`trials/suites.yaml`, its `defaults:` too; the old
        // `scenarios/suite.yaml`), unless the command line says otherwise.
        let suiteFile = TrialsLayout.suites(project)?.value
        let budgets = suiteFile?["budget"] ?? suiteFile?["defaults"]?["budget"]
        if budgetUSD == nil { budgetUSD = budgets?[mode]?["usd"]?.double }
        if budgetSeconds == nil { budgetSeconds = budgets?[mode]?["seconds"]?.double }
        if loaded.layout == .legacy { notes.append("this project keeps its trials in the old scenarios/ folder (read-only since Trials T0d): run `\(TrialsLayout.migrateCommand)`") }

        var selected = loaded.scenarios
        if let only = o.values["--only"] {
            let want = Set(only.flatMap { $0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } }.filter { !$0.isEmpty })
            selected = selected.filter { want.contains($0.id) || !want.isDisjoint(with: $0.tags ?? []) }
            let known = Set(loaded.scenarios.map(\.id) + loaded.scenarios.flatMap { $0.tags ?? [] })
            let unknown = want.subtracting(known).sorted()
            if !unknown.isEmpty { return usageError("run", "--only: no scenario has the id or tag \(unknown.joined(separator: ", "))") }
        }
        if let changed = o.values["--changed"] {
            // Trials T3c (LAB-2567): only the stories the change crosses (T4's planner over the named files, against each
            // story's last passing stored path; a story that never passed always runs).
            let files = changed.flatMap { $0.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) } }.filter { !$0.isEmpty }
            if files.isEmpty { return usageError("run", "--changed needs one or more project-relative paths") }
            let paths = Crossing.paths(runStore(project))
            let crossing = Crossing.select(TrialChange(files: files), project: project, scenarios: selected, paths: paths)
            let before = selected.count
            selected = selected.filter { crossing[$0.id] != nil }
            notes.append("--changed \(files.joined(separator: " ")): \(selected.count) of \(before) scenario(s) cross the change (paths from \(paths.source))")
            if o.flags.contains("--verbose") {
                for s in selected { notes.append("  \(s.id): \(crossing[s.id] ?? "")") }
            }
        }

        var runner = ScenarioRunner(project: project, mode: runMode)
        runner.limit = TrialSuites.concurrency(project, set: o.one("--store-set"))   // LAB-2763: suites.yaml `parallel`
        var suite: SuiteRun
        var budget: ScenarioReport.Budget?
        if budgetUSD != nil || budgetSeconds != nil {
            // With a budget the scenarios run one after another, so the meter can stop the suite between two of them.
            let t0 = now()
            var runs: [ScenarioRun] = [], spent = 0.0, over = false
            for s in selected {
                if over {
                    runs.append(ScenarioRun(scenario: s.id, mode: runMode, target: .emulator, evidence: nil, outcome: nil, expectations: [], rules: [],
                                            notCheckable: [], seconds: 0, result: .skipped(Self.overBudget)))
                    continue
                }
                let r = runner.run(s)
                spent += r.outcome?.usd ?? 0
                runs.append(r)
                let secs = now().timeIntervalSince(t0)
                if let b = budgetUSD, spent > b { over = true }
                if let b = budgetSeconds, secs > b { over = true }
            }
            let secs = now().timeIntervalSince(t0)
            suite = SuiteRun(mode: runMode, target: .emulator, runs: runs, problems: [:], seconds: secs)
            budget = .init(usd: budgetUSD, seconds: budgetSeconds, spentUSD: (spent * 1_000_000).rounded() / 1_000_000,
                           spentSeconds: (secs * 1000).rounded() / 1000, over: over)
        } else {
            suite = runner.run(selected)
        }
        suite.problems = loaded.problems
        Baselines.compare(&suite, project: project)

        let code: Exit = budget?.over == true ? .overBudget : (suite.passed + suite.runs.filter { if case .skipped = $0.result { return true } else { return false } }.count == suite.total ? .pass : .failed)
        let stored = storeRun(suite, project: project, scenarios: loaded.scenarios, options: o)   // Trials T0l
        let report = ScenarioReport(suite: suite, project: project, scenarios: loaded.scenarios, exitCode: code.rawValue, budget: budget, notes: notes)

        // Files first, so a reader of the exit code finds them written.
        for (opt, data) in [("--json", report.json), ("--junit", Data(report.junit.utf8)), ("--verdict", Data(report.verdict.utf8))] {
            guard let p = o.one(opt) else { continue }
            let path = absolute(p)
            do {
                try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
                try data.write(to: URL(fileURLWithPath: path), options: .atomic)
            } catch {
                err("\(program) run: cannot write \(opt) \(p): \(error.localizedDescription)")
                return Exit.usage.rawValue
            }
        }

        if !o.flags.contains("--quiet") {
            out("\(program) · \(project.name) · \(runMode.rawValue) on the emulator · \(selected.count) of \(loaded.scenarios.count) scenario(s)")
            for r in suite.runs where r.result != .pass || o.flags.contains("--verbose") {
                out("  \(r.line)")
                // Trials T6d: an unsafe fault already filed as a Bug says so (the probe is never edited, TR-39).
                if r.result == .fail, let f = loaded.scenarios.first(where: { $0.id == r.scenario })?.extra["finding"]?["issue"]?.string { out("      filed finding: \(f)") }
                if r.result == .changed { for d in r.baselineDiff.dropFirst() { out("      \(d)") } }
                // Trials T0e/T0h: how the probes did, and the people's time line when the clock moved.
                if !r.probes.isEmpty {
                    let n = { (st: ProbeResult.Status) in r.probes.filter { $0.status == st }.count }
                    var parts = ["\(n(.held)) of \(r.probes.count - n(.recorded)) probe(s) held"]
                    if n(.broke) > 0 { parts.append("\(n(.broke)) broke") }
                    if n(.notCheckable) > 0 { parts.append("\(n(.notCheckable)) not checkable yet") }
                    if n(.recorded) > 0 { parts.append("\(n(.recorded)) tap(s)") }
                    out("      probes: " + parts.joined(separator: " · "))
                }
                if let c = r.outcome?.clock { out("      clock: " + c.joined(separator: " · ")) }
            }
            for f in suite.problems.keys.sorted() { out("  \(f): \(suite.problems[f]!)") }
            for n in notes { out("  note: \(n)") }
            out("  \(stored)")
            let noBaseline = suite.runs.filter { $0.baseline == .none }.map(\.scenario)
            if !noBaseline.isEmpty { out("  no baseline yet (judged on expectations only): \(noBaseline.joined(separator: ", "))") }
            if let b = budget, b.over { out("  " + report.reasons.last!) }
            out("\(report.summary) · \(report.failed) failed · \(report.changed) changed · \(report.skipped) skipped · \(String(format: "%.2f", suite.seconds)) s → exit \(code.rawValue)")
        }
        return code.rawValue
    }

    // MARK: accept

    func acceptCommand(_ args: [String]) -> Int32 {
        let o: Options
        do { o = try Self.parse(args, allowed: ["--project", "--note", "--by", "--all", "--quiet", "--behaviour", "--behavior"]) }
        catch let e as UsageError { return usageError("accept", e.message) } catch { return usageError("accept", "\(error)") }
        guard let note = o.one("--note")?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty else {
            return usageError("accept", "--note \"why\" is required: a baseline says why its outcome is right")
        }
        let all = o.flags.contains("--all")
        if all == !o.positional.isEmpty { return usageError("accept", all ? "give scenario ids or --all, not both" : "which scenarios? give their ids, or --all") }
        let project: SystemProject
        do { project = try loadProject(o) } catch let e as UsageError { return usageError("accept", e.message) } catch { return usageError("accept", "\(error)") }
        if project.readOnly { return usageError("accept", Baselines.Problem.readOnly(project.root).localizedDescription) }
        if TrialsLayout.of(project) == .legacy { return usageError("accept", TrialsLayout.readOnlyMessage(project.name)) }
        let loaded = ScenarioCodec.load(project)
        let byId = Dictionary(loaded.scenarios.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let ids = all ? loaded.scenarios.map(\.id) : o.positional
        let unknown = ids.filter { byId[$0] == nil }
        if !unknown.isEmpty { return usageError("accept", "no scenario \(unknown.joined(separator: ", ")) in \(project.name)") }
        // Trials T3f (D89): signed by a team.yaml id, never a free-text name; `--behaviour` accepts new behaviour.
        let signers: [String]
        do { signers = try Signers.check(o.values["--by"] ?? [], project: project, signatures: (try? TrialSuites.load(project))??.defaults.signatures ?? 1) }
        catch { return usageError("accept", (error as? LocalizedError)?.errorDescription ?? "\(error)") }
        if o.flags.contains("--behaviour") || o.flags.contains("--behavior") {
            if all { return usageError("accept", "--behaviour takes scenario ids, not --all: each new behaviour is accepted on purpose") }
            return acceptBehaviour(ids.compactMap { byId[$0] }, project: project, signers: signers, note: note, o)
        }
        let by = signers.joined(separator: ",")

        let suite = ScenarioRunner(project: project, mode: .mock).run(ids.compactMap { byId[$0] })
        var refused = 0, written = 0, kept = 0
        for r in suite.runs {
            switch r.result {
            case .pass:
                guard let outcome = r.outcome else { continue }
                do {
                    if try Baselines.write(project, r.scenario, outcome: outcome, note: note, by: by, at: now()) {
                        written += 1; say(o, "  accepted \(r.scenario) → \(Baselines.folderOf(project))/\(r.scenario).json")
                    } else {
                        kept += 1; say(o, "  \(r.scenario): unchanged, baseline kept")
                    }
                } catch {
                    err("\(program) accept: \(r.scenario): \((error as? LocalizedError)?.errorDescription ?? "\(error)")")
                    return Exit.usage.rawValue
                }
            case .skipped(let why):
                // With --all a scenario that cannot run here (faults before H1, not safe on the emulator) is left alone.
                if all { say(o, "  \(r.scenario): skipped (\(why)), no baseline written") } else {
                    refused += 1; err("  \(r.scenario): cannot accept, it did not run (\(why))")
                }
            case .fail, .changed, .unsteady:
                refused += 1
                err("  cannot accept \(r.line): fix the system, or change the expectation in its scenario file on purpose")
            }
        }
        say(o, "\(project.name): \(written) baseline(s) written, \(kept) unchanged, \(refused) refused")
        return refused == 0 ? Exit.pass.rawValue : Exit.failed.rawValue
    }

    func say(_ o: Options, _ s: String) { if !o.flags.contains("--quiet") { out(s) } }

    // MARK: check (Scenarios H3, LAB-2554)

    /// `check [--project DIR] [--json OUT]`: the cross-place checks X1–X12 (`CrossPlaceChecks.standard`) on the project's
    /// files. Exit 0 = no errors (warnings allowed), 1 = errors, 2 = usage.
    func checkCommand(_ args: [String]) -> Int32 {
        let o: Options
        do { o = try Self.parse(args, allowed: ["--project", "--json"]) } catch let e as UsageError { return usageError("check", e.message) } catch { return usageError("check", "\(error)") }
        if let extra = o.positional.first { return usageError("check", "unexpected argument \(extra)") }
        let root = absolute(o.one("--project") ?? ".")
        let fm = FileManager.default
        guard ["system.yaml", "system.yml", "system.json"].contains(where: { fm.fileExists(atPath: (root as NSString).appendingPathComponent($0)) }) else {
            return usageError("check", "no system project at \(o.one("--project") ?? root): it has no system.yaml")
        }
        let report = CrossPlaceChecks.run(project: root)
        out(report.text)
        if let j = o.one("--json") {
            let path = absolute(j)
            guard let d = try? JSONSerialization.data(withJSONObject: report.json.any, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
                  (try? d.write(to: URL(fileURLWithPath: path))) != nil else { err("\(program) check: cannot write \(j)"); return Exit.usage.rawValue }
        }
        return report.ok ? Exit.pass.rawValue : Exit.failed.rawValue
    }

    // MARK: migrate (Trials T0d, LAB-2693)

    /// `migrate [--project DIR] [--dry-run] [--no-git]`: moves the old `scenarios/` folder into `trials/`
    /// (`TrialsMigration`). Exit 0 = moved, or nothing to move; 1 = refused (both folders, a destination exists, a move
    /// failed); 2 = usage.
    func migrateCommand(_ args: [String]) -> Int32 {
        let o: Options
        do { o = try Self.parse(args, allowed: ["--project", "--dry-run", "--no-git", "--quiet"]) }
        catch let e as UsageError { return usageError("migrate", e.message) } catch { return usageError("migrate", "\(error)") }
        if let extra = o.positional.first { return usageError("migrate", "unexpected argument \(extra)") }
        let root = absolute(o.one("--project") ?? ".")
        guard ["system.yaml", "system.yml", "system.json"].contains(where: { FileManager.default.fileExists(atPath: (root as NSString).appendingPathComponent($0)) }) else {
            return usageError("migrate", "no system project at \(o.one("--project") ?? root): it has no system.yaml")
        }
        let plan = TrialsMigration.plan(root: root)
        if plan.nothingToDo {
            say(o, "\(program) migrate: nothing to move (no scenarios/ folder; the trials live in trials/)")
            return Exit.pass.rawValue
        }
        if !plan.problems.isEmpty {
            for p in plan.problems { err("\(program) migrate: \(p)") }
            return Exit.failed.rawValue
        }
        if o.flags.contains("--dry-run") {
            say(o, "\(program) migrate (dry run): \(plan.moves.count) file(s) would move; ids stay the same")
            for m in plan.moves { say(o, "  \(m.from) → \(m.to)" + (m.code.map { " (code \($0))" } ?? "")) }
            return Exit.pass.rawValue
        }
        do {
            let lines = try plan.apply(git: !o.flags.contains("--no-git"))
            say(o, "\(program) migrate: moved \(lines.count) file(s) into trials/; ids stay the same, so the baselines still match")
            for l in lines { say(o, "  \(l)") }
            say(o, "next: `roof trials run --project \(o.one("--project") ?? ".")` should show 0 changed; then commit the moves")
            return Exit.pass.rawValue
        } catch {
            err("\(program) migrate: \((error as? LocalizedError)?.errorDescription ?? "\(error)")")
            return Exit.failed.rawValue
        }
    }

    func usageError(_ cmd: String, _ m: String) -> Int32 {
        err("\(program) \(cmd): \(m)\n(run `\(program) help` for the options)")
        return Exit.usage.rawValue
    }
}

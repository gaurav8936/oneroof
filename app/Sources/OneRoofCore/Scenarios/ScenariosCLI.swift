import Foundation

// LAB-2550 · SCN-H2a · The headless runner (§ 22.10, D56): `oneroof-scenarios <command>`, wrapped by `bin/roof` as
// `roof scenarios`. It lives in OneRoofCore (no Ghostty, no AppKit) so Woodpecker, a Factory checker step and the unit
// tests all call the same code the app will. `Sources/oneroof-scenarios/main.swift` only forwards to `run`.
//
// Exit codes: 0 every scenario passed · 1 a scenario failed or changed, or a scenario file would not load · 2 usage or
// environment (bad option, no project, a command or mode a later phase brings) · 3 over budget (stopped; the rest
// skipped). 3 wins over 1: a stopped suite is not a finished one.

public struct ScenariosCLI {
    public static let usage = """
    usage: oneroof-scenarios <command> [options]      (also: roof scenarios <command>)

      run      [--project DIR] [--mode mock|mixed|real] [--only id,tag,…] [--changed PATH…]
               [--target emulator|URL] [--token-env NAME] [--runs N] [--budget-usd X] [--budget-seconds S]
               [--json OUT] [--junit OUT] [--verdict FILE] [--slots FILE] [--verbose]
      accept   ID… | --all  --note "why" [--project DIR] [--by NAME]     write scenarios/.baseline/<id>.json
      rehearse RECIPE (--sample ID | --all | --list) [--project DIR] [--json] [--out FILE] [--draft [--write]]
                                                the Rehearse overlay's step list, headless (exit 4 = refused)
      check    [--project DIR] [--json OUT]     cross-place checks X1–X10 on the files (no run)
      impact   --changed PATH…                  which scenarios a change touches     (not yet: H6)
      draft    --from-case CASE_ID | --hole BLOCK_OR_WIRE                            (not yet: H5)
      estimate --mode real                      dollars and time before spending     (not yet: H7)

    --project defaults to the current folder. Exit: 0 pass · 1 failed or changed · 2 usage or environment · 3 over budget.
    """

    public static let overBudget = "over budget: the suite stopped"

    public enum Exit: Int32 { case pass = 0, failed = 1, usage = 2, overBudget = 3 }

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
        case "impact": return notYet("impact", "working out which scenarios a change touches arrives with Scenarios H6 (SCN-H6a); `run --changed` runs them all meanwhile")
        case "draft": return notYet("draft", "drafting a scenario from a case or a coverage hole arrives with Scenarios H5 and H7")
        case "estimate": return notYet("estimate", "estimating a real run arrives with Scenarios H7, with real mode itself")
        case "help", "-h", "--help": out(Self.usage); return Exit.pass.rawValue
        default: err("oneroof-scenarios: unknown command \(cmd)\n\n" + Self.usage); return Exit.usage.rawValue
        }
    }

    func notYet(_ cmd: String, _ why: String) -> Int32 {
        err("oneroof-scenarios \(cmd): not yet. \(why).")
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
                                            "--budget-seconds", "--json", "--junit", "--verdict", "--slots", "--note", "--by"]
    static let multiOptions: Set<String> = ["--changed"]
    static let flagOptions: Set<String> = ["--verbose", "--all", "--quiet"]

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
                                                "--budget-seconds", "--json", "--junit", "--verdict", "--slots", "--verbose", "--quiet"])
        } catch let e as UsageError { return usageError("run", e.message) } catch { return usageError("run", "\(error)") }
        if let extra = o.positional.first { return usageError("run", "unexpected argument \(extra) (scenario ids go in --only)") }

        // Modes and targets a later phase brings: say so, never run something else in their place.
        let mode = o.one("--mode") ?? "mock"
        guard let runMode = RunMode(rawValue: mode) else { return usageError("run", "--mode \(mode) is not one of mock, mixed, real") }
        if runMode != .mock { return notYet("run --mode \(mode)", "mixed and real runs (plug-in slots, cassettes, N runs) arrive with Scenarios H7; only --mode mock runs today") }
        if let t = o.one("--target"), t != "emulator" {
            if t.hasPrefix("http://") || t.hasPrefix("https://") { return notYet("run --target \(t)", "connected targets (staging, a customer VM) arrive with smoke in Scenarios H8") }
            return usageError("run", "--target \(t) is not emulator or a URL")
        }
        if o.one("--slots") != nil { return notYet("run --slots", "plug-in slots arrive with mixed mode in Scenarios H7") }
        if let n = o.one("--runs") {
            guard let k = Int(n), k >= 1 else { return usageError("run", "--runs \(n) is not a whole number of at least 1") }
            if k != 1 { return notYet("run --runs \(k)", "N runs apply to real mode (Scenarios H7); a mock run is deterministic, so it runs once") }
        }
        var budgetUSD: Double?, budgetSeconds: Double?
        if let b = o.one("--budget-usd") { guard let v = Double(b), v >= 0 else { return usageError("run", "--budget-usd \(b) is not a number ≥ 0") }; budgetUSD = v }
        if let b = o.one("--budget-seconds") { guard let v = Double(b), v >= 0 else { return usageError("run", "--budget-seconds \(b) is not a number ≥ 0") }; budgetSeconds = v }

        let project: SystemProject
        do { project = try loadProject(o) } catch let e as UsageError { return usageError("run", e.message) } catch { return usageError("run", "\(error)") }
        let loaded = ScenarioCodec.load(project)
        var notes: [String] = []

        // The suite file's budget for this mode, unless the command line says otherwise.
        let suiteFile = project.any("scenarios/suite")
        if budgetUSD == nil { budgetUSD = suiteFile?["budget"]?[mode]?["usd"]?.double }
        if budgetSeconds == nil { budgetSeconds = suiteFile?["budget"]?[mode]?["seconds"]?.double }

        var selected = loaded.scenarios
        if let only = o.values["--only"] {
            let want = Set(only.flatMap { $0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } }.filter { !$0.isEmpty })
            selected = selected.filter { want.contains($0.id) || !want.isDisjoint(with: $0.tags ?? []) }
            let known = Set(loaded.scenarios.map(\.id) + loaded.scenarios.flatMap { $0.tags ?? [] })
            let unknown = want.subtracting(known).sorted()
            if !unknown.isEmpty { return usageError("run", "--only: no scenario has the id or tag \(unknown.joined(separator: ", "))") }
        }
        if let changed = o.values["--changed"] {
            notes.append("--changed \(changed.joined(separator: " ")): impact is not worked out yet (Scenarios H6), so every selected scenario ran")
        }

        let runner = ScenarioRunner(project: project, mode: runMode)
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
        let report = ScenarioReport(suite: suite, project: project, scenarios: loaded.scenarios, exitCode: code.rawValue, budget: budget, notes: notes)

        // Files first, so a reader of the exit code finds them written.
        for (opt, data) in [("--json", report.json), ("--junit", Data(report.junit.utf8)), ("--verdict", Data(report.verdict.utf8))] {
            guard let p = o.one(opt) else { continue }
            let path = absolute(p)
            do {
                try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
                try data.write(to: URL(fileURLWithPath: path), options: .atomic)
            } catch {
                err("oneroof-scenarios run: cannot write \(opt) \(p): \(error.localizedDescription)")
                return Exit.usage.rawValue
            }
        }

        if !o.flags.contains("--quiet") {
            out("oneroof-scenarios · \(project.name) · \(runMode.rawValue) on the emulator · \(selected.count) of \(loaded.scenarios.count) scenario(s)")
            for r in suite.runs where r.result != .pass || o.flags.contains("--verbose") {
                out("  \(r.line)")
                if r.result == .changed { for d in r.baselineDiff.dropFirst() { out("      \(d)") } }
            }
            for f in suite.problems.keys.sorted() { out("  \(f): \(suite.problems[f]!)") }
            for n in notes { out("  note: \(n)") }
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
        do { o = try Self.parse(args, allowed: ["--project", "--note", "--by", "--all", "--quiet"]) }
        catch let e as UsageError { return usageError("accept", e.message) } catch { return usageError("accept", "\(error)") }
        guard let note = o.one("--note")?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty else {
            return usageError("accept", "--note \"why\" is required: a baseline says why its outcome is right")
        }
        let all = o.flags.contains("--all")
        if all == !o.positional.isEmpty { return usageError("accept", all ? "give scenario ids or --all, not both" : "which scenarios? give their ids, or --all") }
        let project: SystemProject
        do { project = try loadProject(o) } catch let e as UsageError { return usageError("accept", e.message) } catch { return usageError("accept", "\(error)") }
        if project.readOnly { return usageError("accept", Baselines.Problem.readOnly(project.root).localizedDescription) }
        let loaded = ScenarioCodec.load(project)
        let byId = Dictionary(loaded.scenarios.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let ids = all ? loaded.scenarios.map(\.id) : o.positional
        let unknown = ids.filter { byId[$0] == nil }
        if !unknown.isEmpty { return usageError("accept", "no scenario \(unknown.joined(separator: ", ")) in \(project.name)") }
        let by = o.one("--by") ?? "roof scenarios accept"

        let suite = ScenarioRunner(project: project, mode: .mock).run(ids.compactMap { byId[$0] })
        var refused = 0, written = 0, kept = 0
        for r in suite.runs {
            switch r.result {
            case .pass:
                guard let outcome = r.outcome else { continue }
                do {
                    if try Baselines.write(project, r.scenario, outcome: outcome, note: note, by: by, at: now()) {
                        written += 1; say(o, "  accepted \(r.scenario) → \(Baselines.folder)/\(r.scenario).json")
                    } else {
                        kept += 1; say(o, "  \(r.scenario): unchanged, baseline kept")
                    }
                } catch {
                    err("oneroof-scenarios accept: \(r.scenario): \((error as? LocalizedError)?.errorDescription ?? "\(error)")")
                    return Exit.usage.rawValue
                }
            case .skipped(let why):
                // With --all a scenario that cannot run here (faults before H1, not safe on the emulator) is left alone.
                if all { say(o, "  \(r.scenario): skipped (\(why)), no baseline written") } else {
                    refused += 1; err("  \(r.scenario): cannot accept, it did not run (\(why))")
                }
            case .fail, .changed:
                refused += 1
                err("  cannot accept \(r.line): fix the system, or change the expectation in scenarios/\(r.scenario).yaml on purpose")
            }
        }
        say(o, "\(project.name): \(written) baseline(s) written, \(kept) unchanged, \(refused) refused")
        return refused == 0 ? Exit.pass.rawValue : Exit.failed.rawValue
    }

    func say(_ o: Options, _ s: String) { if !o.flags.contains("--quiet") { out(s) } }

    // MARK: check (Scenarios H3, LAB-2554)

    /// `check [--project DIR] [--json OUT]`: the cross-place checks X1–X10 (`CrossPlaceChecks.standard`) on the project's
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
                  (try? d.write(to: URL(fileURLWithPath: path))) != nil else { err("oneroof-scenarios check: cannot write \(j)"); return Exit.usage.rawValue }
        }
        return report.ok ? Exit.pass.rawValue : Exit.failed.rawValue
    }

    func usageError(_ cmd: String, _ m: String) -> Int32 {
        err("oneroof-scenarios \(cmd): \(m)\n(run `oneroof-scenarios help` for the options)")
        return Exit.usage.rawValue
    }
}

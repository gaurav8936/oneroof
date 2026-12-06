import Foundation

// LAB-2701 · Trials T0l · `roof trials runs` and `roof trials show <n>`, and the hook `run` calls to store each run
// (RunStore.swift). Kept in its own file so TrialsCLI.swift (lane A's T0e–T0h) only gains the dispatch lines.
//
//   runs [--project DIR] [--limit N] [--json]       newest first: #n · set · trigger · score · failed · changed · age · commit
//   show N|latest [--project DIR] [--json]          the run's facts and every scenario's line (--json prints the stored file)
//
// Exit: 0 shown · 1 no such run · 2 usage or environment.

extension TrialsCLI {
    public static let runsUsage = """
      runs     [--project DIR] [--limit N] [--json]   stored trial runs, newest first (never in the project or git)
      show     N | latest [--project DIR] [--json]    one stored run: its stamps and every scenario's result
    """

    /// Where `run`, `runs` and `show` keep runs (tests point it elsewhere with ONEROOF_TRIAL_RUNS_DIR).
    func runStore(_ p: SystemProject) -> RunStore { RunStore(project: p) }

    /// `run` stores every finished suite unless `--no-store`; a store that fails is a note, never a failed run.
    func storeRun(_ suite: SuiteRun, project: SystemProject, scenarios: [Scenario], options o: Options) -> String {
        guard !o.flags.contains("--no-store") else { return "not stored (--no-store)" }
        let set = o.one("--store-set") ?? o.values["--only"].map { "only " + $0.joined(separator: ",") }
            ?? o.values["--changed"].map { "changed " + $0.joined(separator: ",") } ?? "all"
        do {
            let r = try runStore(project).store(suite, project: project, scenarios: scenarios, trigger: o.one("--trigger") ?? "roof trials run", set: set, at: now())
            return "stored as run #\(r.number) (`\(program) show \(r.number)`)"
        } catch {
            return "not stored: \((error as? LocalizedError)?.errorDescription ?? "\(error)")"
        }
    }

    /// Takes `--json` out as a flag (`run` reads `--json OUT`, so the shared parser treats it as a value option).
    static func jsonFlag(_ args: [String]) -> (Bool, [String]) {
        (args.contains("--json"), args.filter { $0 != "--json" })
    }

    // MARK: runs

    func runsCommand(_ args: [String]) -> Int32 {
        let (asJSON, rest) = Self.jsonFlag(args)
        let o: Options
        do { o = try Self.parse(rest, allowed: ["--project", "--limit"]) } catch let e as UsageError { return usageError("runs", e.message) } catch { return usageError("runs", "\(error)") }
        if let extra = o.positional.first { return usageError("runs", "unexpected argument \(extra)") }
        var limit: Int?
        if let l = o.one("--limit") { guard let n = Int(l), n >= 1 else { return usageError("runs", "--limit \(l) is not a whole number of at least 1") }; limit = n }
        let project: SystemProject
        do { project = try loadProject(o) } catch let e as UsageError { return usageError("runs", e.message) } catch { return usageError("runs", "\(error)") }
        let store = runStore(project)
        let rows = store.list(limit: limit)
        if asJSON {
            let arr: [Any] = rows.map { r in
                ["number": r.number, "at": r.at, "trigger": r.trigger, "set": r.set, "passed": r.passed, "failed": r.failed, "changed": r.changed,
                 "skipped": r.skipped, "total": r.total, "commit": r.commit ?? NSNull(), "unsaved": r.unsaved, "seconds": r.seconds] as [String: Any]
            }
            let d = (try? JSONSerialization.data(withJSONObject: ["project": project.name, "folder": store.folder, "runs": arr], options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])) ?? Data()
            out(String(decoding: d, as: UTF8.self))
            return Exit.pass.rawValue
        }
        if rows.isEmpty {
            out("\(program) runs · \(project.name): no stored runs yet (\(store.folder)). `\(program) run` stores one.")
            return Exit.pass.rawValue
        }
        out("\(program) runs · \(project.name) · \(rows.count) shown · \(store.folder)")
        let clock = now()
        for r in rows {
            let commit = r.commit.map { $0 + (r.unsaved > 0 ? " + \(r.unsaved) unsaved" : "") } ?? "no git"
            out(String(format: "  #%-4d %@  %@ · %@ · %d failed · %d changed · %@ · %@", r.number, r.score.padding(toLength: 6, withPad: " ", startingAt: 0),
                       r.set, r.trigger, r.failed, r.changed, RunStore.age(r.date, now: clock), commit))
        }
        return Exit.pass.rawValue
    }

    // MARK: show

    func showCommand(_ args: [String]) -> Int32 {
        let (asJSON, rest) = Self.jsonFlag(args)
        let o: Options
        do { o = try Self.parse(rest, allowed: ["--project"]) } catch let e as UsageError { return usageError("show", e.message) } catch { return usageError("show", "\(error)") }
        guard o.positional.count == 1, let which = o.positional.first else { return usageError("show", "which run? give its number (`\(program) runs` lists them) or latest") }
        let project: SystemProject
        do { project = try loadProject(o) } catch let e as UsageError { return usageError("show", e.message) } catch { return usageError("show", "\(error)") }
        let store = runStore(project)
        let n: Int
        if which == "latest" {
            guard let last = store.numbers().last else { err("\(program) show: \(project.name) has no stored runs yet"); return Exit.failed.rawValue }
            n = last
        } else {
            guard let k = Int(which.hasPrefix("#") ? String(which.dropFirst()) : which), k >= 1 else { return usageError("show", "\(which) is not a run number") }
            n = k
        }
        let run: StoredRun
        do { run = try store.load(n) } catch { err("\(program) show: \((error as? LocalizedError)?.errorDescription ?? "\(error)")"); return Exit.failed.rawValue }
        if asJSON { out(String(decoding: run.json, as: UTF8.self)); return Exit.pass.rawValue }
        for l in Self.showLines(run, previous: store.previous(n), now: now()) { out(l) }
        return Exit.pass.rawValue
    }

    /// The text `show` prints: the facts (Runs page § 5.6), then one line per scenario, failures with what broke.
    static func showLines(_ r: StoredRun, previous: StoredRun?, now: Date) -> [String] {
        var l: [String] = []
        l.append("run #\(r.number) · \(r.project.name) · \(r.score) · \(r.failed) failed · \(r.changed) changed · \(r.skipped) skipped")
        l.append("  started by    \(r.trigger) · \(RunStore.age(r.date, now: now)) (\(r.at))")
        l.append("  trial set     \(r.set) · \(r.mode) on the \(r.target) · \(String(format: "%.2f", r.seconds)) s")
        if let p = previous {
            let files = RunStore.changedFiles(from: p.stamps, to: r.stamps)
            l.append("  the change    " + (files.isEmpty ? "no file changed since run #\(p.number)" : "since run #\(p.number): " + files.prefix(6).joined(separator: ", ") + (files.count > 6 ? " +\(files.count - 6) more" : "")))
        }
        let commit = r.stamps.commit.map { c in c + (r.stamps.unsaved.isEmpty ? "" : " + \(r.stamps.unsaved.count) unsaved (\(r.stamps.unsavedDiffHash ?? "?"))") } ?? "not a git checkout"
        l.append("  project at    \(commit)")
        l.append("  project hash  \(r.stamps.projectHash)")
        l.append("  recordings    \(r.stamps.recordingsHash) · \(r.recordingsMissing) missing")
        l.append("  seed          \(r.stamps.seed)")
        for s in r.scenarios {
            let mark = s.passed ? "✓" : (s.result == "skipped" ? "–" : "✕")
            l.append("  \(mark) \(s.line)")
            if s.failed { for f in s.broken.dropFirst().prefix(4) { l.append("      \(f.id): \(f.message)") } }
            if s.result == "changed" { for d in s.baselineDiff.dropFirst().prefix(4) { l.append("      \(d)") } }
        }
        for f in r.problems.keys.sorted() { l.append("  ✕ \(f): \(r.problems[f]!)") }
        return l
    }
}

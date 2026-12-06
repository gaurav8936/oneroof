import Foundation

// LAB-2711 · LAB-2714 · LAB-2715 · Trials T3a/T3e/T3f on the command line, kept out of TrialsCLI.swift (other lanes edit
// it) except for the dispatch lines:
//
//   run --set NAME                     run one trial set (its members, its mode); stored with the set's id
//   suites [--project DIR] [--json] [--upgrade]   the trial sets, their members and what they hold
//   hold --changed PATH… [--place NAME] [--dry-run] [--project DIR]
//                                      would Save as live be held? the crossing must-pass scenarios, run on the change
//                                      as it is on disk now (exit 0 clear or changed · 1 held · 2 usage)
//   accept --behaviour ID… --by TEAM_ID --note "why"   accept new behaviour (SignedAccept.swift)
//   accepted [--project DIR] [--json]  the acceptance history and the "accepted without a fix" counter

extension TrialsCLI {
    public static let suitesUsage = """
      suites   [--project DIR] [--json] [--upgrade]   the trial sets (trials/suites.yaml): members, mode, trigger, holds
      hold     --changed PATH… [--place NAME] [--dry-run] [--project DIR]   would Save as live be held? (exit 1 = held)
      accepted [--project DIR] [--json]               every signed acceptance, and the "accepted without a fix" count
    """

    // MARK: run --set

    func runSet(_ name: String, _ args: [String], _ o: Options) -> Int32 {
        if o.values["--only"] != nil { return usageError("run", "give --set or --only, not both") }
        let project: SystemProject
        do { project = try loadProject(o) } catch let e as UsageError { return usageError("run", e.message) } catch { return usageError("run", "\(error)") }
        let suites: TrialSuites
        do {
            guard let s = try TrialSuites.load(project) else { return usageError("run", "--set \(name): \(project.name) has no \(TrialSuites.file) yet") }
            suites = s
        } catch { return usageError("run", "--set \(name): \(TrialSuites.fileName(project) ?? TrialSuites.file) does not read: \((error as? LocalizedError)?.errorDescription ?? "\(error)")") }
        guard let set = suites.set(name) else {
            return usageError("run", "--set \(name): no such trial set (" + suites.sets.map(\.id).joined(separator: ", ") + ")")
        }
        let members = suites.members(set.id, scenarios: ScenarioCodec.load(project).scenarios, folders: TrialSuites.storyFolders(project))
        guard !members.isEmpty else { return usageError("run", "--set \(set.id): the set has no scenarios") }
        // The same run, narrowed to the set's members, in its mode, stored under its id.
        var rest: [String] = []
        var i = 0
        while i < args.count {
            let a = args[i]
            if a == "--set" { i += 2; continue }
            if a.hasPrefix("--set=") { i += 1; continue }
            rest.append(a); i += 1
        }
        if o.one("--mode") == nil { rest += ["--mode", set.mode.rawValue] }
        if o.one("--trigger") == nil { rest += ["--trigger", "roof trials run --set \(set.id)"] }
        rest += ["--only", members.joined(separator: ","), "--store-set", set.id]
        return runCommand(rest)
    }

    // MARK: suites

    func suitesCommand(_ args: [String]) -> Int32 {
        let (asJSON, rest) = Self.jsonFlag(args)
        let o: Options
        do { o = try Self.parse(rest, allowed: ["--project", "--upgrade"]) } catch let e as UsageError { return usageError("suites", e.message) } catch { return usageError("suites", "\(error)") }
        if let extra = o.positional.first { return usageError("suites", "unexpected argument \(extra)") }
        let project: SystemProject
        do { project = try loadProject(o) } catch let e as UsageError { return usageError("suites", e.message) } catch { return usageError("suites", "\(error)") }
        let suites: TrialSuites
        do {
            guard let s = try TrialSuites.load(project) else {
                out("\(program) suites · \(project.name): no \(TrialSuites.file) yet (every run is `all`; nothing holds Save as live)")
                return Exit.pass.rawValue
            }
            suites = s
        } catch { err("\(program) suites: \(TrialSuites.fileName(project) ?? TrialSuites.file) does not read: \((error as? LocalizedError)?.errorDescription ?? "\(error)")"); return Exit.failed.rawValue }
        if o.flags.contains("--upgrade") {
            guard suites.legacy else { out("\(program) suites: \(TrialSuites.fileName(project) ?? TrialSuites.file) is already in the trial-set form"); return Exit.pass.rawValue }
            if project.readOnly { return usageError("suites", ProjectEdits.SaveError.readOnly(project.root).localizedDescription) }
            do {
                let file = TrialsLayout.of(project) == .legacy ? TrialSuites.fileName(project) : TrialSuites.file
                try suites.save(project: project.root, file: file)
                out("\(program) suites: wrapped the flat file into defaults:, \(suites.sets.count) set(s) → \(file ?? TrialSuites.file)")
                return Exit.pass.rawValue
            } catch { err("\(program) suites: \((error as? LocalizedError)?.errorDescription ?? "\(error)")"); return Exit.failed.rawValue }
        }
        let loaded = ScenarioCodec.load(project)
        let folders = TrialSuites.storyFolders(project)
        let members = suites.allMembers(scenarios: loaded.scenarios, folders: folders)
        if asJSON {
            let sets: [Any] = suites.sets.map { s in
                ["id": s.id, "title": s.name, "mode": s.mode.rawValue, "trigger": s.trigger.rawValue, "at": s.at ?? NSNull(),
                 "holds": s.holds.map(\.rawValue), "must_pass": s.mustPass, "select": s.select.text, "members": members[s.id] ?? []] as [String: Any]
            }
            let d = (try? JSONSerialization.data(withJSONObject: ["project": project.name, "file": TrialSuites.fileName(project) ?? "", "signatures": suites.defaults.signatures,
                                                                   "real_runs": suites.defaults.realRuns, "sets": sets],
                                                 options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])) ?? Data()
            out(String(decoding: d, as: UTF8.self))
            return Exit.pass.rawValue
        }
        out("\(program) suites · \(project.name) · \(TrialSuites.fileName(project) ?? "") · \(suites.sets.count) set(s) · \(loaded.scenarios.count) scenario(s) · signatures \(suites.defaults.signatures)"
            + (suites.legacy ? " · flat form (run `suites --upgrade`)" : ""))
        for s in suites.sets {
            let m = members[s.id] ?? []
            out("  \(s.id.padding(toLength: 12, withPad: " ", startingAt: 0)) \(String(m.count).padding(toLength: 4, withPad: " ", startingAt: 0)) \(s.modeText) · \(s.triggerText) · holds "
                + (s.holds.isEmpty ? "nothing" : s.holds.map(\.title).joined(separator: ", ")) + (s.mustPass ? " · must pass" : "") + " · \(s.select.text)")
        }
        for u in suites.unknownNames(scenarios: loaded.scenarios) { out("  problem: set \(u.set) \(u.key) names \(u.name), which is not there (X10)") }
        return Exit.pass.rawValue
    }

    // MARK: hold

    func holdCommand(_ args: [String]) -> Int32 {
        let o: Options
        do { o = try Self.parse(args, allowed: ["--project", "--changed", "--place", "--dry-run", "--quiet"]) } catch let e as UsageError { return usageError("hold", e.message) } catch { return usageError("hold", "\(error)") }
        guard let changed = o.values["--changed"], !changed.isEmpty else { return usageError("hold", "--changed PATH… is required: which files would be saved as live?") }
        let root = absolute(o.one("--project") ?? ".")
        let hold = TrialHold(root: root, now: now)
        let rels = changed.map { c -> String in
            let a = absolute(c)
            return a.hasPrefix(root + "/") ? String(a.dropFirst(root.count + 1)) : c
        }
        if o.flags.contains("--dry-run") {
            let sel = hold.select(TrialChange(files: rels))
            out("\(program) hold (dry run) · \(rels.joined(separator: ", "))")
            for w in sel.reach { out("  \(w)") }
            if let n = sel.note { out("  \(n)"); return Exit.pass.rawValue }
            for id in sel.crossing.keys.sorted() { out("  \(id) · \(sel.crossing[id]!.sets.joined(separator: ", ")) · \(sel.crossing[id]!.why)") }
            out("\(sel.crossing.count) must-pass scenario(s) cross the change")
            return Exit.pass.rawValue
        }
        // The files as they are on disk now are "the change". LAB-2809: they are already saved, so there is no "before"
        // to diff block by block; the stories are selected by whole file, exactly the ones `--dry-run` lists.
        var changes: [String: Data?] = [:]
        for r in rels { changes[r] = FileManager.default.contents(atPath: (root as NSString).appendingPathComponent(r)) }
        let v = hold.evaluate(changes, place: o.one("--place") ?? "roof trials hold", wholeFiles: true)
        if !o.flags.contains("--quiet") {
            out("\(program) hold · \(rels.joined(separator: ", ")) · \(v.state.rawValue)")
            for id in v.crossing.keys.sorted() { out("  crosses \(id): \(v.crossing[id]!)") }
            for f in v.failing { out("  ✕ \(f.line)") }
            for c in v.changed { out("  ~ \(c.line)") }
            out(v.message)
        }
        return v.holds ? Exit.failed.rawValue : Exit.pass.rawValue
    }

    // MARK: accept --behaviour

    func acceptBehaviour(_ scenarios: [Scenario], project: SystemProject, signers: [String], note: String, _ o: Options) -> Int32 {
        let suite = ScenarioRunner(project: project, mode: .mock).run(scenarios)
        // Stored, so the `accepted:` entry names the run the new behaviour was seen in.
        let stored = o.flags.contains("--no-store") ? nil
            : try? runStore(project).store(suite, project: project, scenarios: scenarios, trigger: "roof trials accept --behaviour", set: "only " + scenarios.map(\.id).joined(separator: ","), at: now())
        var refused = 0, accepted = 0
        for r in suite.runs {
            let ss = stored?.scenario(r.scenario) ?? StoredScenario(r, scenario: scenarios.first { $0.id == r.scenario })
            do {
                let res = try SignedAccept.acceptNewBehaviour(project: project, scenario: ss, run: stored?.number, by: signers, note: note, at: now()) { reloaded in
                    ScenarioCodec.load(reloaded).scenarios.first { $0.id == r.scenario }.map { ScenarioRunner(project: reloaded, mode: .mock).run($0) }
                }
                accepted += 1
                say(o, "  accepted new behaviour of \(r.scenario), signed \(signers.joined(separator: ", ")) → \(res.edit.file)")
                for (w, n) in zip(res.edit.was, res.edit.now) { say(o, "      \(w)  →  \(n)") }
            } catch {
                refused += 1
                err("  \(r.scenario): \((error as? LocalizedError)?.errorDescription ?? "\(error)")")
            }
        }
        say(o, "\(project.name): \(accepted) new behaviour(s) accepted, \(refused) refused")
        return refused == 0 ? Exit.pass.rawValue : Exit.failed.rawValue
    }

    // MARK: accepted

    func acceptedCommand(_ args: [String]) -> Int32 {
        let (asJSON, rest) = Self.jsonFlag(args)
        let o: Options
        do { o = try Self.parse(rest, allowed: ["--project"]) } catch let e as UsageError { return usageError("accepted", e.message) } catch { return usageError("accepted", "\(error)") }
        let project: SystemProject
        do { project = try loadProject(o) } catch let e as UsageError { return usageError("accepted", e.message) } catch { return usageError("accepted", "\(error)") }
        let rows = SignedAccept.history(project)
        if asJSON {
            let arr: [Any] = rows.map { ["kind": $0.kind.rawValue, "scenario": $0.scenario, "by": $0.by, "at": $0.at, "note": $0.note,
                                         "run": $0.run ?? NSNull(), "was": $0.was, "now": $0.now] as [String: Any] }
            let d = (try? JSONSerialization.data(withJSONObject: ["project": project.name, "accepted_without_a_fix": rows.count, "history": arr],
                                                 options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])) ?? Data()
            out(String(decoding: d, as: UTF8.self))
            return Exit.pass.rawValue
        }
        out("\(program) accepted · \(project.name) · accepted without a fix: \(rows.count)")
        for r in rows { out("  \(r.line)") }
        return Exit.pass.rawValue
    }
}

import Foundation

// LAB-2566 · LAB-2720 · Trials T4a/T4d · `oneroof-trials impact` (= `roof trials impact`), headless (design 08_trials § 15):
//
//   impact [--project DIR]                    the current unsaved diff: the working tree against the last commit
//   impact --set KEY=VALUE …                  as if a value were changed (not written): a control key
//                                             (`intake.threshold=0.80`, `intent_threshold=0.8`) or `FILE:key.path=VALUE`
//   impact --changed PATH …                   these files changed (against the last commit when git has them, else whole)
//          [--base saved|head]                what "before" is: the saved files, or the last commit (default when in git)
//          [--fresh]                          paths from a fresh run of the saved project, not the stored runs
//          [--json OUT] [--quiet]
//   impact --sweep KEY=a..b [--steps N]       the Regression set at neighbouring values via a per-run `controls:` override
//          (also KEY=a..b/step, KEY=a,b,c)    one stored run per value (`--no-store` skips storing); prints the table
//
// Exit: 0 no scenario got worse · 1 a scenario got worse (or a sweep column broke one the current value passes) ·
// 2 usage or environment. Nothing is ever written to the project.

public extension TrialsCLI {
    func impactCommand(_ args: [String]) -> Int32 {
        var project = ".", sets: [String] = [], changed: [String] = [], sweep: String?, steps = 6, json: String?
        var base: ImpactBase?, quiet = false, fresh = false, store = true
        var i = 0
        func value(_ name: String) -> String? {
            guard i + 1 < args.count, !args[i + 1].hasPrefix("--") else { return nil }
            i += 1; return args[i]
        }
        while i < args.count {
            var a = args[i], inline: String?
            if a.hasPrefix("--"), let eq = a.firstIndex(of: "=") {
                inline = String(a[a.index(after: eq)...]); a = String(a[..<eq])
            }
            switch a {
            case "--project": guard let v = inline ?? value(a) else { return usageError("impact", "--project needs a value") }; project = v
            case "--set": guard let v = inline ?? value(a) else { return usageError("impact", "--set needs KEY=VALUE") }; sets.append(v)
            case "--changed":
                if let v = inline { changed.append(v) }
                while i + 1 < args.count, !args[i + 1].hasPrefix("--") { i += 1; changed.append(args[i]) }
                if changed.isEmpty { return usageError("impact", "--changed needs at least one path") }
            case "--sweep": guard let v = inline ?? value(a) else { return usageError("impact", "--sweep needs KEY=a..b") }; sweep = v
            case "--steps":
                guard let v = inline ?? value(a), let n = Int(v), n >= 2, n <= 50 else { return usageError("impact", "--steps needs a whole number from 2 to 50") }
                steps = n
            case "--base":
                guard let v = inline ?? value(a), let b = ImpactBase(rawValue: v) else { return usageError("impact", "--base is saved or head") }
                base = b
            case "--json": guard let v = inline ?? value(a) else { return usageError("impact", "--json needs a file") }; json = v
            case "--quiet": quiet = true
            case "--fresh": fresh = true
            case "--no-store": store = false
            default: return usageError("impact", a.hasPrefix("-") ? "unknown option \(a)" : "unexpected argument \(a)")
            }
            i += 1
        }
        let root = absolute(project)
        let p: SystemProject
        do { p = try SystemProject.load(root) } catch {
            return usageError("impact", "no system project at \(project): " + ((error as? LocalizedError)?.errorDescription ?? "\(error)"))
        }
        if let sweep {
            if !sets.isEmpty || !changed.isEmpty { return usageError("impact", "--sweep runs the saved project at each value: leave out --set and --changed") }
            return sweepCommand(p, sweep, steps: steps, store: store, json: json, quiet: quiet)
        }
        if !store { return usageError("impact", "--no-store goes with --sweep (a preview never stores a run)") }

        // The pending side: --set edits laid over the saved files.
        var pending: [String: JSONValue] = [:]
        for s in sets {
            do { let (file, v) = try Self.setEdit(s, project: p, pending: pending); pending[file] = v }
            catch { return usageError("impact", (error as? LocalizedError)?.errorDescription ?? "\(error)") }
        }
        let inGit = ImpactSnapshot.gitChanged(root) != nil
        let b = base ?? (inGit ? .head : .saved)
        if b == .head && !inGit { return usageError("impact", "--base head needs the project in git") }
        let planner = ImpactPlanner(store: fresh ? nil : runStore(p))

        let preview: ImpactPreview?
        if !changed.isEmpty {
            let rel = changed.map { c -> String in
                let abs = absolute(c)
                return abs.hasPrefix(root + "/") ? String(abs.dropFirst(root.count + 1)) : c
            }
            let head = inGit ? ImpactSnapshot.head(p) : nil
            let after = ImpactSnapshot.overlay(p, pending: pending)
            var diff = ProjectDiff.wholeFiles(rel.filter { f in head.map { $0.project.files[f] == p.files[f] } ?? true }, project: p)
            if let h = head {
                let real = ProjectDiff(before: ImpactSnapshot(project: h.project, touched: Set(rel)), after: ImpactSnapshot(project: p, touched: Set(rel)))
                diff = ProjectDiff(files: Array(Set(diff.files + real.files)).sorted(), parts: real.parts + diff.parts)
            }
            if !pending.isEmpty {
                let extra = ProjectDiff(before: ImpactSnapshot(project: p), after: after)
                diff = ProjectDiff(files: Array(Set(diff.files + extra.files)).sorted(), parts: diff.parts + extra.parts)
            }
            preview = planner.preview(before: head ?? ImpactSnapshot(project: p), after: after, diff: diff)
        } else {
            preview = planner.preview(saved: p, pending: pending, since: b)
        }
        guard let r = preview else { err("\(program) impact: cancelled"); return Exit.usage.rawValue }

        if let j = json {
            let path = absolute(j)
            do {
                try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
                let d = try JSONSerialization.data(withJSONObject: Self.impactJSON(r).any, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
                try d.write(to: URL(fileURLWithPath: path), options: .atomic)
            } catch { err("\(program) impact: cannot write --json \(j): \(error.localizedDescription)"); return Exit.usage.rawValue }
        }
        if !quiet {
            let against = !changed.isEmpty ? "the files named" : b == .head ? "the last commit (saved and unsaved)" : "the saved files"
            out("\(program) impact · \(p.name) · against \(against)")
            if r.diff.isEmpty { out("  no change: the project matches \(against)") }
            for part in r.diff.parts.prefix(12) { out("  change: \(part.file) · \(part.line)" + (part.kind == .quiet ? " (nothing a run reads)" : "")) }
            if r.diff.parts.count > 12 { out("  … and \(r.diff.parts.count - 12) more part(s)") }
            if !r.diff.isEmpty {
                out("  reach: \(r.reach.line) · \(r.selected.count) of \(r.total) scenario(s) cross it")
                if !r.rows.isEmpty { out("  re-ran \(r.rows.count) all-mock on both sides in \(String(format: "%.2f", r.seconds)) s (paths from \(r.pathsSource))") }
                for row in r.rows {
                    let tail = row.verdict == .same ? row.after.summary : (row.verdict == .worse ? (row.after.broken ?? row.diff.first ?? "") : (row.diff.first ?? row.after.summary))
                    out("  " + row.verdict.rawValue.padding(toLength: 8, withPad: " ", startingAt: 0) + row.name.padding(toLength: 40, withPad: " ", startingAt: 0) + tail)
                }
                let n = r.net
                out("  net: right outcome \(n.rightBefore) → \(n.rightAfter) of \(n.scenarios) · people touched \(ImpactNet.pct(n.peopleBefore, n.scenarios)) → \(ImpactNet.pct(n.peopleAfter, n.scenarios))"
                    + " · cost a case $\(String(format: "%.3f", n.usdBefore)) → $\(String(format: "%.3f", n.usdAfter))")
                out("  reading: \(n.reading)")
            }
            for note in r.notes { out("  note: \(note)") }
            out("\(r.line) · \(r.count(.same)) same → exit \(r.count(.worse) > 0 ? 1 : 0)")
        }
        return r.count(.worse) > 0 ? Exit.failed.rawValue : Exit.pass.rawValue
    }

    func sweepCommand(_ p: SystemProject, _ spec: String, steps: Int, store: Bool, json: String?, quiet: Bool) -> Int32 {
        guard let eq = spec.firstIndex(of: "=") else { return usageError("impact", "--sweep needs KEY=a..b (or KEY=a,b,c)") }
        let key = String(spec[..<eq]), range = String(spec[spec.index(after: eq)...])
        let values: [Double]
        do { values = try ImpactSweep.values(range, steps: steps) } catch { return usageError("impact", (error as? LocalizedError)?.errorDescription ?? "\(error)") }
        let s: ImpactSweep
        do { s = try ImpactSweep.run(project: p, key: key, values: values, store: store ? runStore(p) : nil) }
        catch { return usageError("impact", (error as? LocalizedError)?.errorDescription ?? "\(error)") }
        if let j = json {
            let cols: [JSONValue] = s.columns.map { c in
                .object(["value": .number(c.value), "passed": .number(Double(c.passed)), "total": .number(Double(c.total)), "people": .number(Double(c.people)),
                         "usd": .number(c.usd), "better": .array(c.better.map { .string($0) }), "worse": .array(c.worse.map { .string($0) }),
                         "changed": .array(c.changed.map { .string($0) }), "run": c.run.map { .number(Double($0)) } ?? .null, "current": .bool(c.isCurrent),
                         "seconds": .number((c.seconds * 1000).rounded() / 1000)])
            }
            let v = JSONValue.object(["key": .string(s.key), "current": s.current.map { .number($0) } ?? .null, "set": .string(s.set), "columns": .array(cols),
                                      "seconds": .number((s.seconds * 1000).rounded() / 1000), "caveat": .string(ImpactSweep.caveat)])
            let path = absolute(j)
            guard let d = try? JSONSerialization.data(withJSONObject: v.any, options: [.prettyPrinted, .sortedKeys]),
                  (try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)) != nil,
                  (try? d.write(to: URL(fileURLWithPath: path))) != nil else { err("\(program) impact: cannot write --json \(j)"); return Exit.usage.rawValue }
        }
        if !quiet {
            out("\(program) impact --sweep · \(p.name) · \(s.key) (now \(s.current.map(JSONFieldDiff.num) ?? "?")) · \(s.set) · \(s.columns.count) value(s)")
            out(s.table)
            out("  " + s.line)
            out(store ? "  stored as runs " + s.columns.compactMap { $0.run.map { "#\($0)" } }.joined(separator: " ") : "  not stored (--no-store)")
        }
        return s.columns.contains { !$0.worse.isEmpty } ? Exit.failed.rawValue : Exit.pass.rawValue
    }

    // MARK: --set

    /// `intake.threshold=0.80` / `intent_threshold=0.8` (a control) or `FILE:key.path=VALUE` (any file) → the file's new value.
    static func setEdit(_ s: String, project p: SystemProject, pending: [String: JSONValue]) throws -> (String, JSONValue) {
        guard let eq = s.firstIndex(of: "=") else { throw ImpactSweep.SweepError("--set \(s): write KEY=VALUE") }
        let lhs = String(s[..<eq]), raw = String(s[s.index(after: eq)...])
        let value: JSONValue = Double(raw).map { .number($0) } ?? (raw == "true" ? .bool(true) : raw == "false" ? .bool(false)
                                                                  : (try? JSONValue(data: Data(raw.utf8))) ?? .string(raw))
        if let colon = lhs.firstIndex(of: ":") {
            let file = String(lhs[..<colon]), path = String(lhs[lhs.index(after: colon)...]).split(separator: ".").map(String.init)
            guard let cur = pending[file] ?? p.files[file] else { throw ImpactSweep.SweepError("--set \(s): the project has no file \(file)") }
            return (file, ImpactPlanner.set(cur, path: path, value))
        }
        let (key, _) = try ImpactSweep.controlKey(lhs, project: p)
        let file = ImpactPlanner.controlsFile(p)
        let cur = pending[file] ?? p.files[file] ?? .object([:])
        return (file, ImpactPlanner.set(cur, path: key.split(separator: ".").map(String.init), value))
    }

    // MARK: JSON

    static func impactJSON(_ r: ImpactPreview) -> JSONValue {
        func side(_ s: ImpactRow.Side) -> JSONValue {
            .object(["result": .string(s.result), "summary": .string(s.summary), "usd": .number(s.usd), "model_calls": .number(Double(s.modelCalls)),
                     "destination": .string(s.destination), "broken": s.broken.map { .string($0) } ?? .null])
        }
        let n = r.net
        return .object([
            "change": .string(r.diff.headline),
            "files": .array(r.diff.files.map { .string($0) }),
            "parts": .array(r.diff.parts.map { .object(["kind": .string($0.kind.rawValue), "file": .string($0.file), "name": .string($0.name),
                                                         "before": $0.before.map { .string($0) } ?? .null, "after": $0.after.map { .string($0) } ?? .null,
                                                         "seeds": .array($0.seeds.map { .string($0) })]) }),
            "reach": .object(["line": .string(r.reach.line), "blocks": .number(Double(r.reach.blocks)), "recipes": .array(r.reach.recipes.map { .string($0) })]),
            "selected": .object(r.selected.mapValues { .string($0) }),
            "rows": .array(r.rows.map { .object(["id": .string($0.id), "code": $0.code.map { .string($0) } ?? .null, "verdict": .string($0.verdict.rawValue),
                                                  "why": .string($0.why), "before": side($0.before), "after": side($0.after), "diff": .array($0.diff.map { .string($0) })]) }),
            "total": .number(Double(r.total)),
            "net": .object(["scenarios": .number(Double(n.scenarios)), "right_before": .number(Double(n.rightBefore)), "right_after": .number(Double(n.rightAfter)),
                            "people_before": .number(Double(n.peopleBefore)), "people_after": .number(Double(n.peopleAfter)),
                            "usd_before": .number(n.usdBefore), "usd_after": .number(n.usdAfter), "better": .number(Double(n.better)),
                            "worse": .number(Double(n.worse)), "changed": .number(Double(n.changed)), "same": .number(Double(n.same)),
                            "can_tell": .bool(n.canTell), "reading": .string(n.reading)]),
            "line": .string(r.line),
            "paths_from": .string(r.pathsSource),
            "seconds": .number((r.seconds * 1000).rounded() / 1000),
            "timings": .object(r.timings.mapValues { .number($0) }),
            "notes": .array(r.notes.map { .string($0) }),
        ])
    }
}

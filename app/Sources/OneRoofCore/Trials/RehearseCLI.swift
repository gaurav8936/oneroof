import Foundation

// LAB-2617 · V2 F4 · `oneroof-trials rehearse` (= `roof trials rehearse`, the plan's `oneroof rehearse`): the
// Rehearse overlay's step list, headless. It calls the same `RehearseSession.rehearse` the overlay calls, so `--json`
// is exactly the overlay's step model (`RehearseOverlayTests` compares them for every Acme scenario).
//
//   rehearse RECIPE --sample ID [--json]     one rehearsal (ID = a scenario id, or a sample id such as r01)
//   rehearse RECIPE --all [--json]           every scenario that touches the recipe (the overlay's chips), as a list
//   rehearse RECIPE --list                   the chips: id, expected outcome
//   rehearse RECIPE --sample ID --draft      "Make this a scenario": print the ghost scenario's YAML (--write saves it)
//                                           outcome only by default; --full also pins the path and budget (LAB-2687)
//
// Exit: 0 the rehearsal matched its scenario · 1 it diverged (or a draft could not be written) · 2 usage · 4 refused
// (ghost blocks or error problems: nothing ran).

public extension TrialsCLI {
    static let refusedExit: Int32 = 4

    func rehearseCommand(_ args: [String]) -> Int32 {
        var project = ".", sample: String?, out: String?
        var json = false, all = false, list = false, draft = false, write = false, quiet = false, full = false
        var positional: [String] = []
        var i = 0
        func value(_ name: String) -> String? {
            if args[i].contains("=") { return String(args[i].split(separator: "=", maxSplits: 1)[1]) }
            guard i + 1 < args.count else { return nil }
            i += 1
            return args[i]
        }
        while i < args.count {
            let a = args[i], key = a.split(separator: "=", maxSplits: 1).first.map(String.init) ?? a
            switch key {
            case "--project": guard let v = value(key) else { return usageError("rehearse", "--project needs a value") }; project = v
            case "--sample": guard let v = value(key) else { return usageError("rehearse", "--sample needs a scenario or sample id") }; sample = v
            case "--out": guard let v = value(key) else { return usageError("rehearse", "--out needs a file") }; out = v
            case "--json": json = true
            case "--all": all = true
            case "--list": list = true
            case "--draft": draft = true
            case "--full": full = true
            case "--write": write = true
            case "--quiet": quiet = true
            default:
                if a.hasPrefix("-") { return usageError("rehearse", "unknown option \(a)") }
                positional.append(a)
            }
            i += 1
        }
        guard positional.count == 1, let recipe = positional.first else {
            return usageError("rehearse", positional.isEmpty ? "which recipe? `rehearse <recipe> --sample <id>`" : "one recipe at a time (got \(positional.joined(separator: " ")))")
        }
        let modes = [sample != nil, all, list].filter { $0 }.count
        guard modes == 1 else { return usageError("rehearse", modes == 0 ? "give --sample ID, --all or --list" : "--sample, --all and --list go one at a time") }
        if draft && sample == nil { return usageError("rehearse", "--draft drafts from one rehearsal: give --sample ID") }
        if write && !draft { return usageError("rehearse", "--write saves a draft: add --draft") }
        if full && !draft { return usageError("rehearse", "--full pins a draft's path and budget: add --draft") }

        let session: RehearseSession
        do { session = try RehearseSession.open(projectRoot: absolute(project), recipe: recipe) }
        catch { return usageError("rehearse", (error as? LocalizedError)?.errorDescription ?? "\(error)") }

        func emit(_ data: Data, text: () -> [String]) -> Int32? {
            if let out {
                let path = absolute(out)
                do {
                    try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
                    try data.write(to: URL(fileURLWithPath: path), options: .atomic)
                } catch { err("\(program) rehearse: cannot write --out \(out): \(error.localizedDescription)"); return Exit.usage.rawValue }
            }
            if json { self.out(String(decoding: data, as: UTF8.self)) } else if !quiet { text().forEach(self.out) }
            return nil
        }

        if list {
            let rows = session.scenarios.map { s -> JSONValue in
                .object(["id": .string(s.id), "chip": .string(Rehearse.chip(s)), "outcome": .string(Rehearse.outcomeLabel(s.expect.outcome)),
                         "ghost": .bool(s.extra["ghost"]?.bool == true)])
            }
            let data = (try? JSONSerialization.data(withJSONObject: JSONValue.array(rows).any, options: [.prettyPrinted, .sortedKeys])) ?? Data()
            if let code = emit(data, text: {
                ["\(session.recipe) · \(session.project.name) · \(session.scenarios.count) scenario(s) touch it"]
                    + session.scenarios.map { "  \(Rehearse.chip($0)) → \(Rehearse.outcomeLabel($0.expect.outcome))" + ($0.id == Rehearse.chip($0) ? "" : "   (\($0.id))") }
                    + (session.blockers.isEmpty ? [] : ["  refused: " + session.blockers.joined(separator: "; ")])
            }) { return code }
            return session.blockers.isEmpty ? Exit.pass.rawValue : Self.refusedExit
        }

        if all {
            let rs = session.scenarios.map { Rehearse.rehearse($0, session: session) }
            let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            let data = (try? e.encode(rs)) ?? Data("[]".utf8)
            if let code = emit(data, text: { rs.flatMap { Self.lines($0, brief: true) } }) { return code }
            if !session.blockers.isEmpty { return Self.refusedExit }
            return rs.allSatisfy(\.matches) ? Exit.pass.rawValue : Exit.failed.rawValue
        }

        let r: Rehearsal
        do { r = try session.rehearse(sample!) } catch { return usageError("rehearse", (error as? LocalizedError)?.errorDescription ?? "\(error)") }
        if !r.refused.isEmpty {
            _ = emit(r.json) { Self.lines(r, brief: false) }
            return Self.refusedExit
        }
        if draft {
            do {
                let d = try session.draft(sample!, rehearsal: r, level: full ? .full : .outcome)
                if write {
                    let path = try session.write(d)
                    if !quiet { self.out("wrote \(d.file) (a ghost scenario: delete `ghost: true` to make it count) → \(path)") }
                } else {
                    self.out(d.yaml)
                }
                return Exit.pass.rawValue
            } catch {
                err("\(program) rehearse --draft: " + ((error as? LocalizedError)?.errorDescription ?? "\(error)"))
                return Exit.failed.rawValue
            }
        }
        if let code = emit(r.json, text: { Self.lines(r, brief: false) }) { return code }
        return r.matches ? Exit.pass.rawValue : Exit.failed.rawValue
    }

    /// The human-readable rehearsal: one line per step, then expected vs actual.
    static func lines(_ r: Rehearsal, brief: Bool) -> [String] {
        var out = ["rehearse \(r.recipe) · \(r.scenario) (\(r.chip) → \(r.outcomeLabel))" + (r.ghost ? " · ghost" : "") + " · \(r.project)"]
        if let p = r.picked { out.append("  chose: \(p)") }   // LAB-2818
        if !r.refused.isEmpty {
            out.append("  refused, nothing ran:")
            out += r.refused.map { "    \($0)" }
            return out
        }
        if !brief {
            for s in r.steps {
                var l = "  \(String(s.n).leftPad(2)) \(s.name.padding(toLength: 22, withPad: " ", startingAt: 0)) \(s.tag.padding(toLength: 8, withPad: " ", startingAt: 0))"
                if let res = s.result { l += " \(res)" }
                if let f = s.fault { l += " [fault: \(f)]" }
                if !s.output.isEmpty { l += " · \(s.output)" }
                for h in s.hops { l += "  → \(h.id) [\(h.chip)\(h.value.map { v in h.chip == v || h.chip.hasSuffix("= \(v)") ? "" : ": \(v)" } ?? "")]" }
                if s.diverges { l += "  ✕ diverges here" }
                out.append(l)
            }
            if let n = r.notable { out.append("  notable: \(n)") }
            out.append("  \(r.summary.steps) steps · \(r.summary.mocks) mock(s) · \(r.summary.faults) fault(s) · $" + String(format: "%.4f", r.summary.usd))
        }
        out.append("  expected: \(r.expected.outcome)")
        out.append("  actual:   \(r.actualOutcome)  " + (r.matches ? "✓ matches" : "✕ " + (r.divergence.map { "diverges at \($0.block): \($0.message)" } ?? r.findings.first ?? r.result)))
        return out
    }
}

private extension String {
    func leftPad(_ n: Int) -> String { count >= n ? self : String(repeating: " ", count: n - count) + self }
}

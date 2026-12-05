import Foundation

// LAB-2705 · Trials T2a · `oneroof-trials rig` (= `roof trials rig`): the rig file, headless.
//
//   rig [--project DIR]                 what `trials/rig.yaml` says, in a few lines (or that there is none)
//   rig --pull [--project DIR]          Pull in from the project: write `trials/rig.yaml` from the project's files
//   rig --pull --dry-run                print the pulled file instead of writing it
//   rig --check [--project DIR]         is the file the same as a fresh pull? (1 = it drifted: names the keys)
//
// Exit: 0 done (or no drift) · 1 the file does not read, or drifted from the project · 2 usage.

public extension TrialsCLI {
    func rigCommand(_ args: [String]) -> Int32 {
        var project = ".", pull = false, check = false, dry = false, quiet = false
        var i = 0
        while i < args.count {
            let a = args[i]
            switch a {
            case "--project":
                guard i + 1 < args.count else { return usageError("rig", "--project needs a value") }
                i += 1; project = args[i]
            case _ where a.hasPrefix("--project="): project = String(a.dropFirst("--project=".count))
            case "--pull": pull = true
            case "--check": check = true
            case "--dry-run": dry = true
            case "--quiet": quiet = true
            default: return usageError("rig", a.hasPrefix("-") ? "unknown option \(a)" : "unexpected argument \(a)")
            }
            i += 1
        }
        if pull && check { return usageError("rig", "--pull writes the file and --check compares it: pick one") }
        if dry && !pull { return usageError("rig", "--dry-run goes with --pull") }
        let root = absolute(project)
        let p: SystemProject
        do { p = try SystemProject.load(root) } catch {
            return usageError("rig", "no system project at \(project): " + ((error as? LocalizedError)?.errorDescription ?? "\(error)"))
        }
        let path = (root as NSString).appendingPathComponent(Rig.file)
        let pulled = Rig.pulledText(p)
        if pull {
            if dry { out(pulled); return Exit.pass.rawValue }
            if p.readOnly { return usageError("rig", "\(p.name) is read-only: pull into a copy (Duplicate) or use --dry-run") }
            if TrialsLayout.of(p) == .legacy { return usageError("rig", TrialsLayout.readOnlyMessage(p.name)) }
            do {
                try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
                let before = try? String(contentsOfFile: path, encoding: .utf8)
                try pulled.write(toFile: path, atomically: true, encoding: .utf8)
                if !quiet { out("\(program) rig: " + (before == pulled ? "\(Rig.file) is already what the project says" : "pulled \(Rig.file) in from the project")) }
                if !quiet { out(Self.rigSummary(try RigCodec.decode(text: pulled))) }
                return Exit.pass.rawValue
            } catch {
                err("\(program) rig: cannot write \(Rig.file): \((error as? LocalizedError)?.errorDescription ?? "\(error)")")
                return Exit.failed.rawValue
            }
        }
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else {
            out("\(program) rig: \(p.name) has no \(Rig.file); `\(program) rig --pull` pulls one in from the project")
            return check ? Exit.failed.rawValue : Exit.pass.rawValue
        }
        let rig: Rig
        do { rig = try RigCodec.decode(text: text) } catch {
            err("\(program) rig: \(Rig.file) does not read: \((error as? LocalizedError)?.errorDescription ?? "\(error)")")
            return Exit.failed.rawValue
        }
        if check {
            let drift = Self.rigDrift(rig, try! RigCodec.decode(text: pulled))
            if drift.isEmpty && text == pulled { out("\(program) rig: \(Rig.file) matches the project"); return Exit.pass.rawValue }
            out("\(program) rig: \(Rig.file) drifted from the project" + (drift.isEmpty ? " (formatting only)" : ": " + drift.joined(separator: ", ")) +
                "; `\(program) rig --pull` brings it back in step")
            return Exit.failed.rawValue
        }
        out(Self.rigSummary(rig))
        return Exit.pass.rawValue
    }

    /// A few lines: places, sources, cast, stand-ins, clock, invariants off.
    static func rigSummary(_ r: Rig) -> String {
        var lines = ["\(Rig.file) · \(r.system ?? "system") · \(r.places.recipes.count) recipe(s) · \(r.places.modelSlots.count) model slot(s) · "
                     + "\(r.cast?.people.count ?? 0) cast · \(r.standIns.count) stand-in(s)"]
        lines.append("  recipes: " + r.places.recipes.map { "\($0.id)" + ($0.version.map { "@\($0)" } ?? "") }.joined(separator: ", "))
        lines.append("  model slots: " + r.places.modelSlots.map { "\($0.agent)" + ($0.noRecordings != nil ? " (declared: no recordings)" : $0.mock != nil ? " (mock)" : "") }.joined(separator: ", "))
        if let pk = r.places.package { lines.append("  package: \(pk.name ?? pk.file)" + (pk.version.map { " \($0)" } ?? "")) }
        for s in r.sources { lines.append("  source \(s.id): \(s.requests.count) request(s) from \(s.from ?? s.kind)") }
        if !r.standIns.isEmpty { lines.append("  stand-ins: " + r.standIns.map { "\($0.system) (records \($0.records))" }.joined(separator: ", ")) }
        lines.append("  clock: \(r.clock.mode) from \(r.clock.start ?? "now"), today \(r.clock.today ?? "the real date")")
        let off = Rig.invariantIds.filter { !r.isOn($0) }
        lines.append("  invariants: " + (off.isEmpty ? "I1–I7 on" : "off: " + off.joined(separator: ", ")))
        return lines.joined(separator: "\n")
    }

    /// The top-level parts that differ between the file and a fresh pull.
    static func rigDrift(_ a: Rig, _ b: Rig) -> [String] {
        var d: [String] = []
        if a.system != b.system { d.append("system") }
        if a.places.contract != b.places.contract { d.append("places.contract") }
        if a.places.recipes != b.places.recipes { d.append("places.recipes") }
        if a.places.modelSlots != b.places.modelSlots { d.append("places.model_slots") }
        if a.places.package != b.places.package { d.append("places.package") }
        if a.sources != b.sources { d.append("sources") }
        if a.cast != b.cast { d.append("cast") }
        if a.standIns != b.standIns { d.append("stand_ins") }
        if a.clock != b.clock { d.append("clock") }
        if a.invariants != b.invariants { d.append("invariants") }
        return d
    }
}

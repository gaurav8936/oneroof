import Foundation

// LAB-2693 · Trials T0d · `roof trials migrate`: moves a project's old `scenarios/` folder into `trials/` (D87) with no
// data loss.
//
// - `git mv` for every tracked file, so history follows; a plain move for the rest (and outside git).
// - A story with a non-empty `faults:` goes to `trials/faults/`, every other story to `trials/scenarios/`.
// - `cast.*` moves as it is; `suite.*` becomes `suites.*`, its flat keys wrapped into `defaults:` (Trials T3a);
//   `.baseline/` moves as it is.
// - **Ids never change**, so the baselines, the H2 diffs and Linear still match. Each story gains a short `code:` line
//   right after its `id:` line (S-01… for scenarios, F-01… for faults, in file order), unless it has one already or is
//   written in JSON syntax. `tools/reference_scenarios.py` writes the same line, so a migrated reference and a fresh
//   export agree byte for byte.
// - Refuses when `trials/` already holds files and `scenarios/` does too, or when a destination exists.

public struct TrialsMigration: Sendable {
    public struct Move: Equatable, Sendable {
        public var from: String
        public var to: String
        /// The `code:` line this story gains, nil for other files (or a story that keeps its own).
        public var code: String?
    }

    public var root: String
    public var moves: [Move]
    /// Why the migration cannot run; empty = it can.
    public var problems: [String]

    /// Nothing to move: the project has no `scenarios/` folder.
    public var nothingToDo: Bool { moves.isEmpty && problems.isEmpty }

    /// Works out the moves for the project at `root`, touching nothing.
    public static func plan(root: String) -> TrialsMigration {
        let fm = FileManager.default
        let old = (root as NSString).appendingPathComponent(TrialsLayout.legacyFolder)
        var m = TrialsMigration(root: root, moves: [], problems: [])
        guard TrialsLayout.isDirectory(old) else { return m }
        let files = filesUnder(old)
        if files.isEmpty { return m }
        let trials = (root as NSString).appendingPathComponent(TrialsLayout.folder)
        if TrialsLayout.isDirectory(trials), !filesUnder(trials).isEmpty {
            m.problems.append("both trials/ and scenarios/ hold files: move what is left in scenarios/ by hand (trials/ wins when both exist)")
            return m
        }

        var scenarios: [(String, String)] = [], faults: [(String, String)] = []
        for rel in files {
            let from = TrialsLayout.legacyFolder + "/" + rel
            let name = (rel as NSString).lastPathComponent
            let stem = SystemProject.stem(name), ext = (name as NSString).pathExtension.lowercased()
            if rel.contains("/") || name.hasPrefix(".") {
                // `.baseline/<id>.json` and anything else below scenarios/ keep their place under trials/.
                m.moves.append(Move(from: from, to: TrialsLayout.folder + "/" + rel, code: nil))
            } else if stem == "cast" {
                m.moves.append(Move(from: from, to: "trials/\(name)", code: nil))
            } else if stem == "suite" {
                m.moves.append(Move(from: from, to: "trials/suites.\(ext)", code: nil))
            } else if name.lowercased().hasSuffix(".layout.json") {
                m.moves.append(Move(from: from, to: "\(TrialsLayout.scenariosFolder)/\(name)", code: nil))
            } else if ["yaml", "yml", "json"].contains(ext) {
                if isFaultStory((old as NSString).appendingPathComponent(rel), ext: ext) { faults.append((from, name)) } else { scenarios.append((from, name)) }
            } else {
                m.moves.append(Move(from: from, to: "trials/\(name)", code: nil))
            }
        }
        for (group, folder, prefix) in [(scenarios, TrialsLayout.scenariosFolder, "S"), (faults, TrialsLayout.faultsFolder, "F")] {
            for (n, (from, name)) in group.sorted(by: { $0.1 < $1.1 }).enumerated() {
                let text = (try? String(contentsOfFile: (root as NSString).appendingPathComponent(from), encoding: .utf8)) ?? ""
                let code = canTakeCode(text) ? String(format: "%@-%02d", prefix, n + 1) : nil
                m.moves.append(Move(from: from, to: "\(folder)/\(name)", code: code))
            }
        }
        m.moves.sort { $0.to < $1.to }
        for mv in m.moves where fm.fileExists(atPath: (root as NSString).appendingPathComponent(mv.to)) {
            m.problems.append("\(mv.to) already exists")
        }
        return m
    }

    /// Every file below `dir`, relative to it, sorted (`.DS_Store` left out).
    static func filesUnder(_ dir: String) -> [String] {
        guard let e = FileManager.default.enumerator(atPath: dir) else { return [] }
        var out: [String] = []
        while let rel = e.nextObject() as? String {
            var d: ObjCBool = false
            let full = (dir as NSString).appendingPathComponent(rel)
            guard FileManager.default.fileExists(atPath: full, isDirectory: &d), !d.boolValue else { continue }
            if (rel as NSString).lastPathComponent == ".DS_Store" { continue }
            out.append(rel)
        }
        return out.sorted()
    }

    /// A story with a non-empty `faults:` list (at the top, or under `when:` in a story, Trials T2h).
    static func isFaultStory(_ path: String, ext: String) -> Bool {
        guard let d = FileManager.default.contents(atPath: path) else { return false }
        guard let v = try? SystemProject.parseFile(d, ext: ext) else { return false }
        if case .array(let a)? = v["faults"] { return !a.isEmpty }
        if case .array(let a)? = v["when"]?["faults"] { return !a.isEmpty }
        return false
    }

    /// A story written in YAML syntax with a top-level `id:` line and no `code:` line yet.
    static func canTakeCode(_ text: String) -> Bool {
        let lines = text.components(separatedBy: "\n")
        return lines.contains { $0.hasPrefix("id:") } && !lines.contains { $0.hasPrefix("code:") }
    }

    /// The story with `code: <code>` right after its top-level `id:` line (the same text the exporter writes).
    public static func withCode(_ text: String, _ code: String) -> String {
        var lines = text.components(separatedBy: "\n")
        guard let i = lines.firstIndex(where: { $0.hasPrefix("id:") }) else { return text }
        lines.insert("code: \(code)", at: i + 1)
        return lines.joined(separator: "\n")
    }

    public struct Failure: Error, LocalizedError {
        public var message: String
        public var errorDescription: String? { message }
    }

    /// Carries the moves out: `git mv` for tracked files when `git` is true and the project is in a git work tree, a
    /// plain move otherwise; then the `code:` lines; then the emptied `scenarios/` folders go. Returns one line per move.
    @discardableResult
    public func apply(git: Bool = true) throws -> [String] {
        guard problems.isEmpty else { throw Failure(message: problems.joined(separator: "; ")) }
        let fm = FileManager.default
        let tracked: Set<String> = git ? Self.trackedFiles(root, under: TrialsLayout.legacyFolder) : []
        var lines: [String] = []
        for mv in moves {
            let src = (root as NSString).appendingPathComponent(mv.from), dst = (root as NSString).appendingPathComponent(mv.to)
            try fm.createDirectory(atPath: (dst as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            if tracked.contains(mv.from) {
                let r = Self.git(root, ["mv", "--", mv.from, mv.to])
                guard r.status == 0 else { throw Failure(message: "git mv \(mv.from) \(mv.to): \(r.output)") }
            } else {
                try fm.moveItem(atPath: src, toPath: dst)
            }
            // Trials T3a: the flat suite file is wrapped into `defaults:` (its smoke list becomes a set) as it moves.
            if mv.to.hasPrefix("trials/suites."), let text = try? String(contentsOfFile: dst, encoding: .utf8),
               let v = try? ProjectYAML.parse(text), let up = try? TrialSuites.upgraded(v) {
                try up.text.write(toFile: dst, atomically: true, encoding: .utf8)
            }
            if let code = mv.code {
                let text = try String(contentsOfFile: dst, encoding: .utf8)
                try Data(Self.withCode(text, code).utf8).write(to: URL(fileURLWithPath: dst), options: .atomic)
            }
            lines.append("\(mv.from) → \(mv.to)" + (mv.code.map { " (code \($0))" } ?? "") + (tracked.contains(mv.from) ? "" : " (not tracked: moved)"))
        }
        Self.removeEmptyFolders((root as NSString).appendingPathComponent(TrialsLayout.legacyFolder))
        return lines
    }

    /// The tracked files below `folder`, relative to `root` (empty outside a git work tree or without git).
    static func trackedFiles(_ root: String, under folder: String) -> Set<String> {
        let r = git(root, ["ls-files", "-z", "--", folder])
        guard r.status == 0 else { return [] }
        // ls-files prints paths relative to the current folder, which is `root`.
        return Set(r.output.split(separator: "\0").map(String.init))
    }

    static func git(_ root: String, _ args: [String]) -> (status: Int32, output: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        p.arguments = ["git"] + args
        p.currentDirectoryURL = URL(fileURLWithPath: root)
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        do { try p.run() } catch { return (127, "\(error)") }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    /// Removes `dir` and the folders below it when they hold no files any more (a `.DS_Store` does not count).
    static func removeEmptyFolders(_ dir: String) {
        let fm = FileManager.default
        guard TrialsLayout.isDirectory(dir) else { return }
        for name in (try? fm.contentsOfDirectory(atPath: dir)) ?? [] {
            let full = (dir as NSString).appendingPathComponent(name)
            if TrialsLayout.isDirectory(full) { removeEmptyFolders(full) }
        }
        let left = ((try? fm.contentsOfDirectory(atPath: dir)) ?? []).filter { $0 != ".DS_Store" }
        if left.isEmpty { try? fm.removeItem(atPath: dir) }
    }
}

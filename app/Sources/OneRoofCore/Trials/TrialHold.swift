import Foundation

// LAB-2714 · Trials T3e · The hard Save-as-live hold (D82; design 08_trials § 4, § 10). In every Build place, "Save as
// live" first asks the hold:
//
//   1. which scenarios the change crosses (`Crossing`, over T4's planner: the changed files as a whole-file diff,
//      walked down the system map, against each scenario's last passing stored path);
//   2. which of those sit in a **must-pass** trial set (`suites.yaml`, a set that holds `save_as_live`);
//   3. runs exactly those, all-mock, on a scratch copy of the project with the change laid over it, so nothing is
//      written to the live files first; the run is stored like any other (trigger "Save as live · <place>");
//   4. answers:
//        • **held** when any of them fails: Save as live is refused, with the failing scenarios listed. It is released
//          by a passing re-run (fix the change, press again) or by a signed acceptance ("accept new behaviour", which
//          edits the probe and appends `accepted:`), after which the re-run passes;
//        • **changed** when none fails but some outcomes moved: not held (Q6); the place offers "Save and accept n
//          differences", signed, which writes their baselines from this run and saves;
//        • **clear** otherwise, or when no must-pass set crosses the change.
//
// "Save draft" never asks the hold. A project with no `suites.yaml`, or one whose file does not read, holds nothing (X9
// and X10 report the file); the place says so, so a missing hold is never silent.

public struct HoldVerdict: Equatable, Sendable {
    public enum State: String, Sendable {
        /// Nothing must-pass crosses the change, or every crossing scenario passed.
        case clear
        /// A must-pass scenario crossing the change failed: Save as live is refused.
        case held
        /// No failure, but outcomes moved: Save as live offers "Save and accept n differences".
        case changed
    }
    public struct Item: Equatable, Sendable, Identifiable {
        public var id: ScenarioID
        public var code: String?
        public var title: String?
        /// The run's one line (`r01-…: path does not pass mapper in order …`).
        public var line: String
        /// What broke, or the outcome diff.
        public var details: [String]
        /// The must-pass sets it sits in.
        public var sets: [String]
        /// Why it was selected (`runs recipe docket-change-to-action`).
        public var why: String
    }

    public var state: State
    public var place: String
    public var files: [String]
    /// What the change touches, one line per file.
    public var reach: [String]
    /// The must-pass sets that crossed the change.
    public var sets: [String]
    /// Every must-pass scenario the change crosses (id → why).
    public var crossing: [ScenarioID: String]
    public var failing: [Item]
    public var changed: [Item]
    /// The stored run the check made (nil when nothing ran).
    public var run: Int?
    /// One sentence for the place: why it is held, or why not.
    public var message: String
    /// LAB-2809: the stories were selected by whole file (the CLI's on-disk change), not block by block.
    public var wholeFiles = false

    public var holds: Bool { state == .held }

    /// "Save and accept 3 differences".
    public var acceptLabel: String { "Save and accept \(changed.count) difference\(changed.count == 1 ? "" : "s")" }
}

public struct TrialHold {
    public let root: String
    public var base: String
    public var now: () -> Date

    public init(root: String, base: String = RunStore.defaultBase, now: @escaping () -> Date = Date.init) {
        self.root = root; self.base = base; self.now = now
    }

    /// The must-pass scenarios a change crosses, without running anything (also `roof trials hold --dry-run`). With only
    /// file names (the CLI) every part of each file counts as changed; with the bytes a place would write (`changes`),
    /// LAB-2763: the change is diffed block by block (`ProjectDiff(before:after:)`), so an edit to one gate of a recipe
    /// selects only the stories that pass that gate or what follows it.
    public func select(_ change: TrialChange, changes: [String: Data?]? = nil) -> (project: SystemProject?, suites: TrialSuites?, crossing: [ScenarioID: (why: String, sets: [String])], reach: [String], note: String?) {
        guard let p = try? SystemProject.load(root) else {
            return (nil, nil, [:], [], "not a system project: nothing to hold")
        }
        let block = changes.map { Self.blockDiff($0, project: p) }
        let diff = block?.diff ?? Crossing.diff(change, project: p)
        let reach = Crossing.why(diff)
        let suites: TrialSuites?
        do { suites = try TrialSuites.load(p) } catch {
            return (p, nil, [:], reach, "\(TrialSuites.fileName(p) ?? TrialSuites.file) does not read (\((error as? LocalizedError)?.errorDescription ?? "\(error)")): nothing holds Save as live until it is fixed")
        }
        guard let suites, !suites.mustPassSets.isEmpty else {
            return (p, suites, [:], reach, suites == nil ? "no trial sets yet (\(TrialSuites.file)): nothing holds Save as live" : "no trial set holds Save as live")
        }
        let loaded = ScenarioCodec.load(p)
        let folders = TrialSuites.storyFolders(p)
        var setsOf: [ScenarioID: [String]] = [:]
        for set in suites.mustPassSets {
            for id in suites.members(set.id, scenarios: loaded.scenarios, folders: folders) { setsOf[id, default: []].append(set.name) }
        }
        let store = RunStore(project: p, base: base)
        let crossing = Crossing.select(diff, project: p, after: block?.after, scenarios: loaded.scenarios.filter { setsOf[$0.id] != nil }, paths: Crossing.paths(store))
        var out: [ScenarioID: (String, [String])] = [:]
        for (id, why) in crossing { out[id] = (why, setsOf[id] ?? []) }
        return (p, suites, out, reach, nil)
    }

    /// LAB-2763 · The change as parts: the saved project against the saved project with the place's bytes laid over it
    /// (the same parsed values the hold's scratch copy loads, without copying first, so a change that crosses nothing
    /// never pays for the copy). A file whose bytes do not parse, or that the loader does not read as data, counts whole.
    public static func blockDiff(_ changes: [String: Data?], project p: SystemProject) -> (diff: ProjectDiff, after: SystemProject) {
        var pending: [String: JSONValue] = [:], whole: [String] = []
        for (rel, data) in changes {
            let ext = (rel as NSString).pathExtension.lowercased()
            guard ["json", "jsonl", "yaml", "yml"].contains(ext) else { whole.append(rel); continue }
            guard let data else { pending[rel] = .null; continue }
            if let v = try? ImpactSnapshot.parse(data, path: rel) { pending[rel] = v } else { whole.append(rel) }
        }
        let after = ImpactSnapshot.overlay(p, pending: pending)
        let d = ProjectDiff(before: ImpactSnapshot(project: p, touched: Set(pending.keys)), after: after)
        guard !whole.isEmpty else { return (d, after.project) }
        let w = ProjectDiff.wholeFiles(whole, project: p)
        return (ProjectDiff(files: Array(Set(d.files + w.files)).sorted(), parts: d.parts + w.parts), after.project)
    }

    /// Checks a change before it is saved as live: `changes` maps project-relative paths to their new bytes (nil = the
    /// file is removed). LAB-2809: `wholeFiles` selects the crossing stories by whole file, as `--dry-run` does. The CLI
    /// passes it: its "change" is the files as already saved on disk, so a block diff of those bytes against the saved
    /// project compares a file with itself, crossed nothing and answered "clear" (the dry run listed 31).
    public func evaluate(_ changes: [String: Data?], place: String, wholeFiles: Bool = false) -> HoldVerdict {
        let files = changes.keys.sorted()
        let change = TrialChange(files: files)
        let sel = select(change, changes: wholeFiles ? nil : changes)
        var v = HoldVerdict(state: .clear, place: place, files: files, reach: sel.reach, sets: [], crossing: [:], failing: [], changed: [], run: nil, message: "",
                            wholeFiles: wholeFiles)
        guard let p = sel.project else { v.message = sel.note ?? ""; return v }
        if let note = sel.note { v.message = note; return v }
        v.crossing = sel.crossing.mapValues(\.why)
        v.sets = Array(Set(sel.crossing.values.flatMap(\.sets))).sorted()
        guard !sel.crossing.isEmpty else {
            v.message = "No must-pass trial set crosses " + (files.count == 1 ? files[0] : "\(files.count) files") + ": Save as live goes through"
            return v
        }

        // The change laid over a scratch copy, so the live files are never touched by a check.
        let fm = FileManager.default
        let tmp = (NSTemporaryDirectory() as NSString).appendingPathComponent("oneroof-hold-\(UUID().uuidString)")
        defer { try? fm.removeItem(atPath: tmp) }
        do {
            try Self.copyProject(p.root, to: tmp)
            for (rel, data) in changes {
                let path = (tmp as NSString).appendingPathComponent(rel)
                if let data {
                    try fm.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
                    try data.write(to: URL(fileURLWithPath: path))
                } else { try? fm.removeItem(atPath: path) }
            }
        } catch {
            v.state = .held
            v.message = "The hold could not lay the change over a copy of the project (\(error.localizedDescription)): Save as live is held; Save draft keeps the work"
            return v
        }
        guard let changed = try? SystemProject.load(tmp) else {
            v.state = .held
            v.message = "The project does not load with this change: Save as live is held; Save draft keeps the work"
            return v
        }
        let loaded = ScenarioCodec.load(changed)
        let chosen = loaded.scenarios.filter { sel.crossing[$0.id] != nil }
        var runner = ScenarioRunner(project: changed, mode: .mock)
        runner.limit = sel.suites?.concurrency()   // LAB-2763: suites.yaml `parallel`
        var suite = runner.run(chosen)
        Baselines.compare(&suite, project: changed)

        // Stored against the real project, with the stamps of the state it ran on (the change counted as unsaved).
        var stamps = RunStore.stamps(p)
        for (rel, data) in changes {
            if let data { stamps.files[rel] = sha256Hex(data) } else { stamps.files[rel] = nil }
        }
        stamps.projectHash = "sha256:" + RunStore.combined(stamps.files)
        stamps.unsaved = Array(Set(stamps.unsaved).union(files)).sorted()
        stamps.unsavedDiffHash = "sha256:" + RunStore.combined(stamps.files.filter { files.contains($0.key) })
        let store = RunStore(project: p, base: base)
        let setName = "hold · " + v.sets.joined(separator: ", ")
        let stored = try? store.store(suite, project: p, scenarios: loaded.scenarios, trigger: "Save as live · \(place) · " + files.joined(separator: ", "),
                                      set: setName, at: now(), stamps: stamps)
        v.run = stored?.number

        for r in suite.runs {
            let id = r.scenario
            let sc = chosen.first { $0.id == id }
            let item = HoldVerdict.Item(id: id, code: sc?.extra["code"]?.string, title: sc?.title, line: r.line,
                                        details: r.result == .changed ? r.baselineDiff : (r.expectations + r.rules).filter { !$0.ok }.map(\.message),
                                        sets: sel.crossing[id]?.sets ?? [], why: sel.crossing[id]?.why ?? "")
            if r.result == .fail { v.failing.append(item) } else if r.result == .changed { v.changed.append(item) }
        }
        for (file, msg) in loaded.problems.sorted(by: { $0.key < $1.key }) where changes.keys.contains(file) {
            v.failing.append(.init(id: file, code: nil, title: nil, line: "\(file) does not load: \(msg)", details: [msg], sets: [], why: "its own file changed"))
        }
        let runText = v.run.map { " (run #\($0))" } ?? ""
        if !v.failing.isEmpty {
            v.state = .held
            v.message = "Save as live is held: \(v.failing.count) must-pass scenario\(v.failing.count == 1 ? "" : "s") crossing this change fail\(v.failing.count == 1 ? "s" : "")\(runText). Fix the change and save again, or accept the new behaviour with a signature. Save draft keeps the work."
        } else if !v.changed.isEmpty {
            v.state = .changed
            v.message = "\(chosen.count) crossing scenario\(chosen.count == 1 ? "" : "s") ran\(runText): none failed, \(v.changed.count) changed. \(v.acceptLabel), signed, or save as live and accept later."
        } else {
            v.message = "\(chosen.count) crossing scenario\(chosen.count == 1 ? "" : "s") in \(v.sets.joined(separator: ", ")) passed\(runText): Save as live goes through"
        }
        return v
    }

    /// A project copy for a check: every file but git, build folders, worktrees and the emulator's own state.
    static func copyProject(_ from: String, to: String) throws {
        let fm = FileManager.default
        try fm.createDirectory(atPath: to, withIntermediateDirectories: true)
        let skip: Set<String> = [".git", ".build", ".worktrees", "emulator-state", ".DS_Store"]
        for name in try fm.contentsOfDirectory(atPath: from) where !skip.contains(name) {
            try fm.copyItem(atPath: (from as NSString).appendingPathComponent(name), toPath: (to as NSString).appendingPathComponent(name))
        }
    }

    // MARK: Releasing a hold with a signature

    /// "Accept new behaviour" for every failing scenario of a held verdict, signed, each verified on the same change
    /// (the re-run must pass, else that file is put back and the refusal names what is left). Then the hold is asked
    /// again; the new verdict is returned (clear or changed releases Save as live).
    public func acceptAndRecheck(_ verdict: HoldVerdict, changes: [String: Data?], by: [String], note: String) throws -> (lines: [String], verdict: HoldVerdict) {
        guard verdict.holds, let n = verdict.run else { return ([], verdict) }
        let p = try SystemProject.load(root)
        let signers = try Signers.check(by, project: p, signatures: (try? TrialSuites.load(p))??.defaults.signatures ?? 1)
        let store = RunStore(project: p, base: base)
        let run = try store.load(n)
        var lines: [String] = []
        for item in verdict.failing {
            guard let s = run.scenario(item.id) else { continue }
            let r = try SignedAccept.acceptNewBehaviour(project: p, scenario: s, run: n, by: signers, note: note, at: now()) { reloaded in
                // Verify on the change: a copy with the change and the edited scenario file.
                let tmp = (NSTemporaryDirectory() as NSString).appendingPathComponent("oneroof-hold-verify-\(UUID().uuidString)")
                defer { try? FileManager.default.removeItem(atPath: tmp) }
                guard (try? Self.copyProject(reloaded.root, to: tmp)) != nil else { return nil }
                for (rel, data) in changes {
                    let path = (tmp as NSString).appendingPathComponent(rel)
                    if let data { try? data.write(to: URL(fileURLWithPath: path)) } else { try? FileManager.default.removeItem(atPath: path) }
                }
                guard let cp = try? SystemProject.load(tmp), let sc = ScenarioCodec.load(cp).scenarios.first(where: { $0.id == item.id }) else { return nil }
                return ScenarioRunner(project: cp, mode: .mock).run(sc)
            }
            lines.append("accepted new behaviour of \(item.id), signed \(signers.joined(separator: ", ")): " + r.edit.now.joined(separator: "; ") + " (\(r.edit.file))")
        }
        let again = evaluate(changes, place: verdict.place, wholeFiles: verdict.wholeFiles)
        return (lines, again)
    }

    /// "Save and accept n differences": the changed scenarios' baselines from the verdict's run, signed.
    public func acceptDifferences(_ verdict: HoldVerdict, by: [String], note: String) throws -> [String] {
        guard verdict.state == .changed, let n = verdict.run else { return [] }
        let p = try SystemProject.load(root)
        let signers = try Signers.check(by, project: p, signatures: (try? TrialSuites.load(p))??.defaults.signatures ?? 1)
        let run = try RunStore(project: p, base: base).load(n)
        return try SignedAccept.acceptDifferences(project: p, ids: verdict.changed.map(\.id), run: run, by: signers, note: note, at: now())
    }
}

// MARK: - Save draft

/// "Save draft" (never held): the place's pending bytes go to `.oneroof/drafts/<path>` in the project, a dot folder the
/// loader, the checks, the run stamps and the manifest all skip, so a draft never changes what runs. Saving as live
/// removes the draft. A place that opens a file with a draft offers it back.
public enum SaveDrafts {
    public static let folder = ".oneroof/drafts"

    public static func path(_ root: String, _ rel: String) -> String {
        ((root as NSString).appendingPathComponent(folder) as NSString).appendingPathComponent(rel)
    }

    /// Writes every pending file's draft; returns the draft paths, project-relative.
    @discardableResult
    public static func write(_ changes: [String: Data?], project root: String) throws -> [String] {
        var out: [String] = []
        for (rel, data) in changes.sorted(by: { $0.key < $1.key }) {
            let p = path(root, rel)
            try FileManager.default.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try (data ?? Data()).write(to: URL(fileURLWithPath: p), options: .atomic)
            out.append("\(folder)/\(rel)")
        }
        return out
    }

    public static func read(_ rel: String, project root: String) -> Data? { FileManager.default.contents(atPath: path(root, rel)) }

    public static func remove(_ rels: [String], project root: String) {
        for rel in rels { try? FileManager.default.removeItem(atPath: path(root, rel)) }
    }
}

import Foundation

// LAB-2552 · SCN-H2c · Baselines (§ 22.6). A baseline is the last *accepted* normalised outcome of one scenario, kept in
// `scenarios/.baseline/<id>.json` in the system project (in git, so a change shows in the pull request like any
// snapshot). A run whose expectations and rules all held but whose outcome differs from its baseline is *changed*: it
// blocks like a failure until someone accepts the new outcome (with a note) or fixes the system. Accepting never edits
// an expectation, and a failed run cannot be accepted: a broken expectation is fixed in the system or, on purpose, in
// the scenario's YAML.
//
// The folder starts with a dot, so `SystemProject.load` and the package checks (which skip hidden files) never read
// baselines as project files and the reference manifest needs no entry for them.

public struct Baseline: Codable, Equatable, Sendable {
    public var outcome: NormalisedOutcome
    /// ISO 8601, UTC, to the second.
    public var acceptedAt: String
    public var acceptedBy: String
    /// Why this outcome is right. Required: an accept without a reason is refused.
    public var note: String
    /// `sha256:` of every project file when it was accepted (`Baselines.projectHash`). Information only; never compared.
    public var projectHash: String
    /// Trials T3g (LAB-2716): `true` when this was the story's first baseline (no earlier one to differ from). A first
    /// baseline records an outcome; it accepts no difference, so it is not counted as "accepted without a fix". Absent
    /// (nil) on every baseline written before, and on every later one.
    public var first: Bool?

    enum CodingKeys: String, CodingKey {
        case outcome, acceptedAt = "accepted_at", acceptedBy = "accepted_by", note, projectHash = "project_hash", first
    }

    public init(outcome: NormalisedOutcome, acceptedAt: String, acceptedBy: String, note: String, projectHash: String, first: Bool? = nil) {
        self.outcome = outcome; self.acceptedAt = acceptedAt; self.acceptedBy = acceptedBy; self.note = note; self.projectHash = projectHash
        self.first = first
    }

    /// The file's bytes: sorted keys, pretty, a final newline, so equal baselines are equal files and diffs read well.
    public var json: Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
        var d = (try? enc.encode(self)) ?? Data()
        d.append(0x0A)
        return d
    }
}

/// How a run compares with its baseline.
public enum BaselineStatus: String, Codable, Sendable {
    /// No baseline file yet: the run is judged on its expectations alone and the report says so.
    case none
    case same
    case changed
    /// Not compared: the run failed, was skipped, or has no outcome.
    case notCompared = "not compared"
}

public enum Baselines {
    /// Where accepted baselines live (Trials T0d); the old layout kept them in `scenarios/.baseline`.
    public static let folder = "trials/.baseline"
    public static let legacyFolder = "scenarios/.baseline"

    /// The baseline folder this project uses: `trials/.baseline`, or the old layout's (read, never written).
    public static func folderOf(_ project: SystemProject) -> String { TrialsLayout.of(project).baselineFolder }

    public static func dir(_ project: SystemProject) -> String { (project.root as NSString).appendingPathComponent(folderOf(project)) }
    public static func path(_ project: SystemProject, _ id: ScenarioID) -> String { (dir(project) as NSString).appendingPathComponent("\(id).json") }

    public enum Problem: Error, LocalizedError, Equatable {
        case unreadable(String, String)
        case readOnly(String)
        /// The project still uses the old `scenarios/` layout, read-only since Trials T0d.
        case legacyLayout(String)
        public var errorDescription: String? {
            switch self {
            case .unreadable(let f, let why): return "\(f): not a baseline (\(why))"
            case .readOnly(let root): return "\(root) is a read-only project (opened from the app bundle): baselines cannot be written there"
            case .legacyLayout(let name): return TrialsLayout.readOnlyMessage(name)
            }
        }
    }

    /// One scenario's baseline, nil when it has none. A file that is there but unreadable is an error, never "none".
    public static func load(_ project: SystemProject, _ id: ScenarioID) throws -> Baseline? {
        let p = path(project, id)
        guard FileManager.default.fileExists(atPath: p) else { return nil }
        do {
            return try JSONDecoder().decode(Baseline.self, from: Data(contentsOf: URL(fileURLWithPath: p)))
        } catch {
            throw Problem.unreadable("\(folderOf(project))/\(id).json", (error as? LocalizedError)?.errorDescription ?? "\(error)")
        }
    }

    /// Write (or replace) a baseline. Returns false when the file already held exactly this outcome (nothing written:
    /// re-accepting an unchanged outcome never churns the file's date or note).
    @discardableResult
    public static func write(_ project: SystemProject, _ id: ScenarioID, outcome: NormalisedOutcome, note: String, by: String,
                             at date: Date = Date()) throws -> Bool {
        if project.readOnly { throw Problem.readOnly(project.root) }
        if TrialsLayout.of(project) == .legacy { throw Problem.legacyLayout(project.name) }
        let old = try? load(project, id)
        if let old, old.outcome == outcome { return false }
        let b = Baseline(outcome: outcome, acceptedAt: iso(date), acceptedBy: by, note: note, projectHash: projectHash(project.root),
                         first: old == nil && !FileManager.default.fileExists(atPath: path(project, id)) ? true : nil)
        try FileManager.default.createDirectory(atPath: dir(project), withIntermediateDirectories: true)
        try b.json.write(to: URL(fileURLWithPath: path(project, id)), options: .atomic)
        return true
    }

    static func iso(_ d: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        f.timeZone = TimeZone(identifier: "UTC")
        return f.string(from: d)
    }

    /// `sha256:` over every project file (path and bytes, sorted by path). Hidden files (baselines, cassettes) and the
    /// emulator's own state are left out, as `SystemProject.load` leaves them out.
    public static func projectHash(_ root: String) -> String {
        let base = URL(fileURLWithPath: root).standardizedFileURL.resolvingSymlinksInPath()
        var rows: [String] = []
        if let e = FileManager.default.enumerator(at: base, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) {
            for case let u as URL in e {
                guard (try? u.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
                let rel = String(u.standardizedFileURL.resolvingSymlinksInPath().path.dropFirst(base.path.count + 1))
                if rel.hasPrefix("emulator-state/") { continue }
                guard let d = try? Data(contentsOf: u) else { continue }
                rows.append(rel + "\u{0}" + sha256Hex(d))
            }
        }
        return "sha256:" + sha256Hex(Data(rows.sorted().joined(separator: "\n").utf8))
    }

    // MARK: Comparing

    /// Compare every run that passed with its baseline: a difference turns the run *changed*, with the outcome diff.
    /// Failed and skipped runs are left as they are (a failure says more than a change). A baseline file that cannot
    /// be read is a problem of the suite, never a silent pass.
    public static func compare(_ suite: inout SuiteRun, project: SystemProject) {
        for i in suite.runs.indices {
            let id = suite.runs[i].scenario
            guard suite.runs[i].result == .pass, let now = suite.runs[i].outcome else { suite.runs[i].baseline = .notCompared; continue }
            let b: Baseline?
            do { b = try load(project, id) } catch {
                suite.problems["\(folderOf(project))/\(id).json"] = (error as? LocalizedError)?.errorDescription ?? "\(error)"
                suite.runs[i].baseline = .notCompared
                continue
            }
            guard let b else { suite.runs[i].baseline = .none; continue }
            let d = diff(b.outcome, now)
            if d.isEmpty {
                suite.runs[i].baseline = .same
            } else {
                suite.runs[i].baseline = .changed
                suite.runs[i].baselineDiff = d
                suite.runs[i].result = .changed
            }
        }
    }

    /// The outcome diff (§ 22.6), one line per difference, in the order the case met them: what intake decided, then
    /// the steps in order, then where it ended. The first line is the first divergence.
    /// `step 3 fast-reader: mode no recording → mock; decided_by no recording → model`, `review.queue: gc-reg → vp-ops`.
    public static func diff(_ was: NormalisedOutcome, _ now: NormalisedOutcome) -> [String] {
        var out: [String] = []
        func s(_ v: String?) -> String { v ?? "none" }
        func line(_ name: String, _ a: String?, _ b: String?) { if a != b { out.append("\(name): \(s(a)) → \(s(b))") } }
        line("decision", was.decision, now.decision)
        if was.intents != now.intents { out.append("intents: [\(was.intents.joined(separator: ", "))] → [\(now.intents.joined(separator: ", "))]") }
        line("use_case", was.useCase, now.useCase)
        line("recipe", was.recipe, now.recipe)
        line("reason", was.reason, now.reason)
        for i in 0..<max(was.steps.count, now.steps.count) {
            let a = i < was.steps.count ? was.steps[i] : nil, b = i < now.steps.count ? now.steps[i] : nil
            switch (a, b) {
            case let (a?, b?):
                var parts: [String] = []
                if a.block != b.block { parts.append("block \(a.block) → \(b.block)") }
                if a.result != b.result { parts.append("result \(s(a.result)) → \(s(b.result))") }
                if a.mode != b.mode { parts.append("mode \(a.mode.isEmpty ? "none" : a.mode) → \(b.mode.isEmpty ? "none" : b.mode)") }
                if a.decidedBy != b.decidedBy { parts.append("decided_by \(a.decidedBy.isEmpty ? "none" : a.decidedBy) → \(b.decidedBy.isEmpty ? "none" : b.decidedBy)") }
                if !parts.isEmpty { out.append("step \(i + 1) \(b.block): " + parts.joined(separator: "; ")) }
            case let (a?, nil): out.append("step \(i + 1) \(a.block): no longer runs")
            case let (nil, b?): out.append("step \(i + 1) \(b.block): new step (\(s(b.result)), \(b.mode.isEmpty ? "none" : b.mode))")
            default: break
            }
        }
        line("state", was.state, now.state)
        line("end", was.end, now.end)
        line("review.queue", was.review?.queue, now.review?.queue)
        line("review.reviewer", was.review?.reviewer, now.review?.reviewer)
        line("review.escalated", was.review.map { String($0.escalated) }, now.review.map { String($0.escalated) })
        if was.citations != now.citations { out.append("citations: \(was.citations) → \(now.citations)") }
        if was.warrantHash != now.warrantHash { out.append("warrant text changed (\(short(was.warrantHash)) → \(short(now.warrantHash)))") }
        if was.usd != now.usd { out.append("usd: \(was.usd) → \(now.usd)") }
        if was.wires != now.wires {
            let a: String = was.wires?.joined(separator: ", ") ?? "none"
            let b: String = now.wires?.joined(separator: ", ") ?? "none"
            out.append("wires: \(a) → \(b)")
        }
        if was.rounds != now.rounds {
            let a: String = was.rounds.map { String($0) } ?? "none", b: String = now.rounds.map { String($0) } ?? "none"
            out.append("rounds: \(a) → \(b)")
        }
        if was.afterPeople != now.afterPeople {
            func show(_ a: NormalisedOutcome.AfterPeople?) -> String {
                guard let a else { return "nobody answered" }
                let q: String = a.review?.queue.map { " (\($0))" } ?? ""
                let st: String = a.state ?? "none"
                return "\(a.answers.joined(separator: "; ")) ⇒ \(st)\(q)"
            }
            out.append("after people: \(show(was.afterPeople)) → \(show(now.afterPeople))")
        }
        if was.writes != now.writes {
            out.append("writes: \(was.writes?.joined(separator: "; ") ?? "none") → \(now.writes?.joined(separator: "; ") ?? "none")")
        }
        if was.clock != now.clock {
            out.append("clock: \(was.clock?.joined(separator: "; ") ?? "never moved") → \(now.clock?.joined(separator: "; ") ?? "never moved")")
        }
        // Trials T0m: the follow-ups' answers.
        if was.followUps != now.followUps {
            out.append("follow-ups: \(was.followUps?.joined(separator: "; ") ?? "none") → \(now.followUps?.joined(separator: "; ") ?? "none")")
        }
        return out
    }

    static func short(_ h: String?) -> String {
        guard let h else { return "none" }
        let hex = h.hasPrefix("sha256:") ? String(h.dropFirst(7)) : h
        return String(hex.prefix(8))
    }
}

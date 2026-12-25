import Foundation

// ONR-89 (owner 2026-12-16) · QA › Run. A QA plan (scenarios tied to a project, an initiative and issues) is defined in
// QA; Run starts it as a NEW One Roof session (a fresh agent, no context from the session that built the work), which
// shows in Sessions like any other; the tester writes one result per scenario to the run's results file; Run shows the
// results, filtered by project, initiative, plan and area, each tied back to its issue and its session.
//
// On disk (One Roof's own data, never a repo):
//   <base>/plans/<plan id>.json          a plan (seeded from the app's Resources/qa/plans the first time)
//   <base>/runs/<run id>/run.json        a run: which plan, which session, when
//   <base>/runs/<run id>/results.jsonl   one line per scenario, written by the tester session

public struct QAScenario: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var title: String
    /// What it exercises ("open-weight", "resume", "keys", "review-loop", …): a Run filter.
    public var area: String
    /// The issue it checks (e.g. "ONR-80").
    public var issue: String?
    /// How to test it, step by step, as a tester would do it in One Roof.
    public var steps: [String]
    /// What passing looks like.
    public var expected: String
    /// What the tester must capture as evidence (output, a screenshot path, a file).
    public var evidence: String?
    /// The tester may change things (start sessions, edit settings) only when this says so; else read and observe.
    public var mayChange: Bool?
    /// The tester clicks through the running app (Accessibility): the window in front moves while it runs.
    public var drivesUI: Bool?

    public init(id: String, title: String, area: String, issue: String? = nil, steps: [String], expected: String,
                evidence: String? = nil, mayChange: Bool? = nil, drivesUI: Bool? = nil) {
        self.id = id; self.title = title; self.area = area; self.issue = issue; self.steps = steps; self.expected = expected
        self.evidence = evidence; self.mayChange = mayChange; self.drivesUI = drivesUI
    }
}

public struct QAPlan: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var summary: String
    /// Linear project code (e.g. "ONR-BUGS-AND-ASKS") and initiative: Run filters.
    public var project: String
    public var initiative: String?
    public var issues: [String]
    /// The tester: agent (Claude by default) and the skill it starts with.
    public var agent: String?
    public var skill: String?
    /// Context the tester needs (what changed, where things are, what not to touch).
    public var context: [String]
    public var scenarios: [QAScenario]

    public init(id: String, title: String, summary: String, project: String, initiative: String? = nil, issues: [String] = [],
                agent: String? = nil, skill: String? = nil, context: [String] = [], scenarios: [QAScenario]) {
        self.id = id; self.title = title; self.summary = summary; self.project = project; self.initiative = initiative
        self.issues = issues; self.agent = agent; self.skill = skill; self.context = context; self.scenarios = scenarios
    }

    public var areas: [String] { Array(Set(scenarios.map(\.area))).sorted() }

    /// The scenarios that click through the app (owner 2026-12-16: say so before a run starts).
    public var drivesUI: [QAScenario] { scenarios.filter { $0.drivesUI == true } }

    /// Review R4 (Codex #4): why this plan cannot run (blank or repeated scenario ids, no scenarios), nil when it can.
    public var problem: String? {
        if scenarios.isEmpty { return "The plan has no scenarios." }
        // Review R5 #5: an id is one line with something on it (no newline-only or multi-line ids).
        let ids = scenarios.map { $0.id.trimmingCharacters(in: .whitespacesAndNewlines) }
        if ids.contains("") { return "A scenario has no id." }
        if let bad = scenarios.first(where: { $0.id.contains(where: { $0.isNewline }) }) { return "Scenario id \"\(bad.id.replacingOccurrences(of: "\n", with: "\\n"))\" spans lines." }
        let dup = Dictionary(grouping: ids, by: { $0 }).filter { $0.value.count > 1 }.keys.sorted()
        return dup.isEmpty ? nil : "Scenario ids must be unique; repeated: \(dup.joined(separator: ", "))."
    }
}

public enum QAVerdict: String, Codable, CaseIterable, Sendable {
    case pass, fail, blocked, skipped
    public var label: String { rawValue.capitalized }
}

/// One scenario's result, as the tester writes it (one JSON object per line).
public struct QAResult: Codable, Equatable, Sendable {
    public var scenario: String
    public var verdict: QAVerdict
    public var summary: String
    public var evidence: String?
    public var at: Date?
    public init(scenario: String, verdict: QAVerdict, summary: String, evidence: String? = nil, at: Date? = nil) {
        self.scenario = scenario; self.verdict = verdict; self.summary = summary; self.evidence = evidence; self.at = at
    }
}

public struct QARunRecord: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var planId: String
    public var planTitle: String
    public var project: String
    public var initiative: String?
    /// The One Roof session the run started (shows in Sessions).
    public var sessionId: String?
    public var sessionName: String?
    public var startedAt: Date
    public var scenarioCount: Int
    /// Review R1 #5/#6: the plan's scenarios as they were when the run started, so history never changes when the plan
    /// is edited, and completion counts only the scenarios the run was asked to test (nil on runs saved before).
    public var scenarios: [QAScenario]?

    public init(id: String, planId: String, planTitle: String, project: String, initiative: String?, sessionId: String?,
                sessionName: String?, startedAt: Date, scenarioCount: Int, scenarios: [QAScenario]? = nil) {
        self.id = id; self.planId = planId; self.planTitle = planTitle; self.project = project; self.initiative = initiative
        self.sessionId = sessionId; self.sessionName = sessionName; self.startedAt = startedAt; self.scenarioCount = scenarioCount
        self.scenarios = scenarios
    }

    /// A scenario of this run (its own snapshot).
    public func scenario(_ id: String) -> QAScenario? { scenarios?.first { $0.id == id } }
}

/// A run with what its tester has written so far.
public struct QARunView: Equatable, Identifiable, Sendable {
    public var record: QARunRecord
    public var results: [QAResult]
    public var id: String { record.id }
    /// The run's scenario ids (its snapshot; nil on old runs: any result counts).
    private var expected: Set<String>? { record.scenarios.map { Set($0.map(\.id)) } }
    /// Results for scenarios this run was asked to test.
    public var known: [QAResult] { expected.map { e in results.filter { e.contains($0.scenario) } } ?? results }
    /// Results naming a scenario the run does not have (a typo by the tester): shown, never counted.
    public var unknown: [QAResult] { expected.map { e in results.filter { !e.contains($0.scenario) } } ?? [] }
    public func count(_ v: QAVerdict) -> Int { known.filter { $0.verdict == v }.count }
    /// Scenarios with no result yet.
    public var pending: Int { max(0, record.scenarioCount - Set(known.map(\.scenario)).count) }
    public var finished: Bool { pending == 0 }
}

public struct QARunFilter: Equatable, Sendable {
    public var project: String?
    public var initiative: String?
    public var plan: String?
    public var area: String?
    public var verdict: QAVerdict?
    public init(project: String? = nil, initiative: String? = nil, plan: String? = nil, area: String? = nil, verdict: QAVerdict? = nil) {
        self.project = project; self.initiative = initiative; self.plan = plan; self.area = area; self.verdict = verdict
    }
    public var isEmpty: Bool { project == nil && initiative == nil && plan == nil && area == nil && verdict == nil }

    /// Runs matching project / initiative / plan, newest first.
    public func runs(_ all: [QARunView]) -> [QARunView] {
        all.filter { r in
            (project == nil || r.record.project == project) && (initiative == nil || r.record.initiative == initiative)
                && (plan == nil || r.record.planId == plan)
        }.sorted { $0.record.startedAt > $1.record.startedAt }
    }

    /// A run's results matching area (the run's own scenario snapshot, else the plan's) and verdict.
    public func results(_ run: QARunView, plan: QAPlan?) -> [QAResult] {
        let areaOf = Dictionary((run.record.scenarios ?? plan?.scenarios ?? []).map { ($0.id, $0.area) }, uniquingKeysWith: { a, _ in a })
        return run.results.filter { r in
            (area == nil || areaOf[r.scenario] == area) && (verdict == nil || r.verdict == verdict)
        }
    }
}

public final class QAStore: @unchecked Sendable {
    public let base: String
    private let fm = FileManager.default

    public static var defaultBase: String {
        ProcessInfo.processInfo.environment["ONEROOF_QA_DIR"] ?? NSHomeDirectory() + "/Library/Application Support/One Roof/qa"
    }

    public init(base: String = QAStore.defaultBase) { self.base = base }

    public var plansDir: String { base + "/plans" }
    public var runsDir: String { base + "/runs" }
    public func runDir(_ id: String) -> String { runsDir + "/" + id }
    public func resultsPath(_ id: String) -> String { runDir(id) + "/results.jsonl" }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]; e.dateEncodingStrategy = .iso8601; return e
    }()
    private static let decoder: JSONDecoder = { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }()

    /// Copies each bundled plan that is not here yet; review R2 #4: a copy nobody edited (still byte-for-byte the copy
    /// seeded, remembered in `.seeded/<file>`) follows a newer bundled version. A plan edited in QA is never overwritten.
    public func seed(from dir: String?) {
        guard let dir, let files = try? fm.contentsOfDirectory(atPath: dir) else { return }
        let marks = plansDir + "/.seeded"
        try? fm.createDirectory(atPath: marks, withIntermediateDirectories: true)
        for f in files where f.hasSuffix(".json") {
            guard let bundled = fm.contents(atPath: dir + "/" + f) else { continue }
            let here = plansDir + "/" + f, mark = marks + "/" + f
            if let current = fm.contents(atPath: here) {
                guard current != bundled, let seeded = fm.contents(atPath: mark), seeded == current else { continue }
            }
            fm.createFile(atPath: here, contents: bundled)
            fm.createFile(atPath: mark, contents: bundled)
        }
    }

    public func plans() -> [QAPlan] {
        let files = (try? fm.contentsOfDirectory(atPath: plansDir)) ?? []
        return files.filter { $0.hasSuffix(".json") }.sorted().compactMap { f in
            fm.contents(atPath: plansDir + "/" + f).flatMap { try? Self.decoder.decode(QAPlan.self, from: $0) }
        }
    }

    public func save(_ plan: QAPlan) throws {
        try fm.createDirectory(atPath: plansDir, withIntermediateDirectories: true)
        try Self.encoder.encode(plan).write(to: URL(fileURLWithPath: plansDir + "/\(plan.id).json"), options: .atomic)
    }

    /// A new run of `plan`: its folder, its record, an empty results file the tester appends to.
    public struct PlanError: Error, CustomStringConvertible { public let description: String }

    public func newRun(_ plan: QAPlan, now: Date = Date()) throws -> QARunRecord {
        if let why = plan.problem { throw PlanError(description: why) }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyyMMdd-HHmmss"
        // Review R1 #1: a short random suffix, and the folder must be new (two starts in one second never share one).
        let id = "\(f.string(from: now))-\(plan.id)-\(UUID().uuidString.prefix(6).lowercased())"
        let rec = QARunRecord(id: id, planId: plan.id, planTitle: plan.title, project: plan.project, initiative: plan.initiative,
                              sessionId: nil, sessionName: nil, startedAt: now, scenarioCount: plan.scenarios.count, scenarios: plan.scenarios)
        try fm.createDirectory(atPath: runsDir, withIntermediateDirectories: true)
        try fm.createDirectory(atPath: runDir(id), withIntermediateDirectories: false)
        fm.createFile(atPath: resultsPath(id), contents: Data())
        try save(rec)
        return rec
    }

    public func save(_ run: QARunRecord) throws {
        try fm.createDirectory(atPath: runDir(run.id), withIntermediateDirectories: true)
        try Self.encoder.encode(run).write(to: URL(fileURLWithPath: runDir(run.id) + "/run.json"), options: .atomic)
    }

    /// Review R1 #2: a run whose session never started leaves nothing behind.
    public func discard(_ runId: String) { try? fm.removeItem(atPath: runDir(runId)) }

    /// One run with its results (the cheap refresh while a run goes on).
    public func run(_ id: String) -> QARunView? {
        guard let d = fm.contents(atPath: runDir(id) + "/run.json"), let rec = try? Self.decoder.decode(QARunRecord.self, from: d) else { return nil }
        return QARunView(record: rec, results: results(id))
    }

    public func runs() -> [QARunView] {
        let ids = (try? fm.contentsOfDirectory(atPath: runsDir)) ?? []
        return ids.compactMap { id in
            guard let d = fm.contents(atPath: runDir(id) + "/run.json"), let rec = try? Self.decoder.decode(QARunRecord.self, from: d) else { return nil }
            return QARunView(record: rec, results: results(id))
        }
    }

    /// The tester's lines; the last line for a scenario wins (a re-test replaces the first); bad lines are skipped.
    public func results(_ runId: String) -> [QAResult] {
        guard let text = try? String(contentsOfFile: resultsPath(runId), encoding: .utf8) else { return [] }
        var byScenario: [String: QAResult] = [:], order: [String] = []
        for line in text.split(separator: "\n") {
            guard let r = try? Self.decoder.decode(QAResult.self, from: Data(line.utf8)) else { continue }
            if byScenario[r.scenario] == nil { order.append(r.scenario) }
            byScenario[r.scenario] = r
        }
        return order.compactMap { byScenario[$0] }
    }
}

public enum QARunBrief {
    /// The new session's opening message: who it is, the plan, where to write results and the rules.
    public static func opening(plan: QAPlan, run: QARunRecord, resultsPath: String) -> String {
        var lines: [String] = []
        if let skill = plan.skill, !skill.isEmpty {
            lines.append("Work as the \"\(skill)\" (use the skill or agent of that name if you have it): check every claim yourself, with proof the builder could not have written.")
        }
        lines += [
            "",
            "You are the QA tester for One Roof. This is QA run \(run.id), started from One Roof › QA › Run.",
            "You have no context from the session that built these changes: test them as a user would, and trust nothing you have not seen.",
            "",
            "Plan: \(plan.title) (project \(plan.project)\(plan.initiative.map { ", initiative \($0)" } ?? "")\(plan.issues.isEmpty ? "" : ", issues " + plan.issues.joined(separator: ", ")))",
            plan.summary,
        ]
        if !plan.context.isEmpty { lines += ["", "Context:"] + plan.context.map { "- " + $0 } }
        lines += ["", "Scenarios (\(plan.scenarios.count)):"]
        for (i, s) in plan.scenarios.enumerated() {
            lines.append("")
            lines.append("\(i + 1). [\(s.id)] \(s.title)  (area: \(s.area)\(s.issue.map { ", issue \($0)" } ?? ""))")
            lines += s.steps.enumerated().map { "   \($0.offset + 1)) \($0.element)" }
            lines.append("   Expected: \(s.expected)")
            if let e = s.evidence { lines.append("   Evidence: \(e)") }
            lines.append(s.mayChange == true ? "   You may change things this scenario needs (and undo them after)." : "   Read and observe only: change nothing.")
            if s.drivesUI == true { lines.append("   This one clicks through the app: work in One Roof's \"QA\" window (bring it to the front first), never in the owner's other windows.") }
        }
        lines += [
            "",
            "Results: after EACH scenario, append ONE line of JSON to \(resultsPath) (append, never rewrite the file):",
            #"{"scenario":"<id>","verdict":"pass|fail|blocked|skipped","summary":"<one or two sentences: what you saw>","evidence":"<command output, file path or screenshot path>","at":"<ISO-8601 time>"}"#,
            "One Roof › QA › Run shows these lines as they arrive. Use blocked (with the reason) when the scenario cannot run here, e.g. a permission or a key is missing; never guess a pass.",
            "",
            "Rules: never push, merge, deploy or delete anything; do not spend money (no paid API calls) unless a scenario says so; keep any files you make under \(((resultsPath as NSString).deletingLastPathComponent as NSString).appendingPathComponent("files"))/.",
            "When every scenario has a line, write a short summary (passed / failed / blocked, and the failures that matter most) and stop.",
        ]
        return lines.joined(separator: "\n")
    }
}

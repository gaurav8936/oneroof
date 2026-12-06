import Foundation

// LAB-2703 · Trials T1b · the Overview (design 08_trials § 5.1, screen 01_overview) and the run facts the Runs page
// shares (§ 5.6, LAB-2559), computed from ONE stored run (T0l) and the project's files, never from a new run, so the
// page opens in well under the 300 ms budget. Every number traces to the stored run's JSON or a project file (T1d):
// tiles are counts (intervals arrive in T5, faults and coverage in T5–T6), the map is the F7 system map with each
// recipe collapsed and coloured by the last run, the banner compares the run with the one before it.

/// How one map block did in a run.
public struct BlockHeat: Equatable, Sendable {
    public var block: String
    /// Scenarios whose path crossed the block.
    public var scenarios: Int
    /// Scenarios that failed here (at the block that explains the failure).
    public var failedHere: [ScenarioID]
    public var state: BlockState { failedHere.isEmpty ? (scenarios > 0 ? .lit : .dim) : .error }
}

public struct OverviewTile: Equatable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var value: String
    public var line: String
    public var foot: String
    /// The phase that fills it in properly (nil: complete now).
    public var comes: String?
}

public struct OverviewBanner: Equatable, Sendable {
    /// "1 scenario broke".
    public var pill: String
    public var text: String
    public var broke: [ScenarioID]
    public var better: [ScenarioID]
    public var changedFiles: [String]
    /// The scenario Replay opens (the first that broke).
    public var replay: ScenarioID?
}

public struct TrialSetRow: Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var detail: String
    public var mode: String
    public var trigger: String
    public var last: String?
    public var ok: Bool?
    public var when: String
    public var comes: String?
}

public struct NextLook: Equatable, Sendable, Identifiable {
    public var id: String { text }
    public var text: String
    /// The tab that fixes it (`Runs`, `Coverage`, `Cast`, `Efficacy`).
    public var tab: String
    /// The scenario to open, when the line is about one.
    public var scenario: ScenarioID?
}

public struct TrialsOverview: Equatable, Sendable {
    public static let question = "Does the whole system still do what we said it does, and how well?"

    public var project: String
    public var run: StoredRunSummary
    public var subtitle: String
    public var banner: OverviewBanner?
    public var tiles: [OverviewTile]
    public var heat: [String: BlockHeat]
    public var sets: [TrialSetRow]
    public var next: [NextLook]
    /// Scenarios by id: title (for tables), result.
    public var titles: [ScenarioID: String]

    /// The block a failing scenario "failed at" on the collapsed map, from what broke: an intake finding at the intake
    /// step that produced it, anything else at the recipe the case ran (or where it ended).
    public static func failedBlock(_ s: StoredScenario) -> String? {
        guard s.failed, let ev = s.evidence else { return nil }
        let ids = s.broken.map(\.id)
        if ids.contains("intents_present") { return "intake.intent_scoring" }
        if ids.contains("decision") || ids.contains("recipe") { return "intake.decision" }
        if ids.contains("request") { return "intake.schema" }
        if let r = ev.intake["recipe"]?.string, ev.intake["decision"]?.string == "route" { return SystemMap.collapsedId(r) }
        switch ev.intake["decision"]?.string { case "refuse": return SystemMap.refused; case "person": return SystemMap.person; default: return "intake.decision" }
    }

    /// The collapsed-map blocks a scenario crossed: its intake steps, then the recipe or where intake sent it.
    public static func blocks(_ s: StoredScenario) -> [String] {
        guard let ev = s.evidence else { return [] }
        var out = (ev.caseValue["intake_trace"]?.array ?? []).compactMap { $0["block_id"]?.string }
        switch ev.intake["decision"]?.string {
        case "refuse": out.append(SystemMap.refused)
        case "person": out.append(SystemMap.person)
        case "route": if let r = ev.intake["recipe"]?.string { out.append(SystemMap.collapsedId(r)) }
        default: break
        }
        return out
    }

    public static func heat(_ run: StoredRun) -> [String: BlockHeat] {
        var h: [String: BlockHeat] = [:]
        for s in run.scenarios {
            for b in Set(blocks(s)) { h[b, default: BlockHeat(block: b, scenarios: 0, failedHere: [])].scenarios += 1 }
            if let f = failedBlock(s) { h[f, default: BlockHeat(block: f, scenarios: 0, failedHere: [])].failedHere.append(s.id) }
        }
        return h
    }

    /// The Overview for one stored run. `previous` (the run before it) gives the banner its change; `map` the blocks
    /// no scenario reached; `allRuns` the trial-set table's last result per set.
    public static func build(run: StoredRun, previous: StoredRun?, map: SystemMap?, allRuns: [StoredRunSummary], scenarios: [Scenario] = [], now: Date = Date()) -> TrialsOverview {
        let summary = StoredRunSummary(number: run.number, at: run.at, trigger: run.trigger, set: run.set, passed: run.passed, failed: run.failed,
                                       changed: run.changed, skipped: run.skipped, total: run.total, commit: run.stamps.commit,
                                       unsaved: run.stamps.unsaved.count, seconds: run.seconds)
        var titles: [ScenarioID: String] = [:]
        for s in run.scenarios { titles[s.id] = s.title ?? s.id }

        // The banner: what broke against the run before, and the files that changed in between.
        var banner: OverviewBanner?
        let failing = run.scenarios.filter { $0.failed || $0.result == "changed" }
        if !failing.isEmpty || !run.problems.isEmpty {
            let prevPass = Set(previous?.scenarios.filter(\.passed).map(\.id) ?? [])
            let prevFail = Set(previous?.scenarios.filter { !$0.passed && $0.result != "skipped" }.map(\.id) ?? [])
            let broke = failing.map(\.id).filter { previous == nil || prevPass.contains($0) || !prevFail.contains($0) }
            let better = run.scenarios.filter { $0.passed && prevFail.contains($0.id) }.map(\.id)
            let files = previous.map { RunStore.changedFiles(from: $0.stamps, to: run.stamps) } ?? run.stamps.unsaved
            let change: String
            if files.isEmpty { change = previous == nil ? "On run #\(run.number)" : "With no file changed since run #\(previous!.number)" }
            else { change = "After " + files.prefix(3).joined(separator: ", ") + (files.count > 3 ? " and \(files.count - 3) more" : "") + " changed (run #\(run.number), \(run.trigger))" }
            let what = failing.prefix(3).map { s in
                "\(short(s.id)) " + (s.result == "changed" ? "changed: \(s.baselineDiff.first ?? "outcome differs")" : (s.broken.first?.message ?? "failed"))
            }.joined(separator: "; ")
            var text = "\(change): \(what)."
            if !better.isEmpty { text += " \(better.count) got better: \(better.map(short).joined(separator: ", "))." }
            let n = broke.isEmpty ? failing.count : broke.count
            banner = OverviewBanner(pill: "\(n) scenario\(n == 1 ? "" : "s") \(broke.isEmpty ? "still failing" : "broke")", text: text, broke: failing.map(\.id),
                                    better: better, changedFiles: files, replay: failing.first(where: \.failed)?.id ?? failing.first?.id)
        }

        // The tiles: counts now; the rest say which phase fills them in.
        let ran = run.scenarios.filter { $0.result != "skipped" }
        let person = ran.filter { $0.outcome?.end == "person" }.count
        let faults = run.scenarios.filter { $0.tags.contains("fault") }
        let usd = ran.compactMap { $0.outcome?.usd }
        let avg = usd.isEmpty ? 0 : usd.reduce(0, +) / Double(usd.count)
        let heat = heat(run)
        let mapBlocks = map.map { m in m.graph(collapsed: Set(m.recipes.map(\.id))).blocks.map(\.id) } ?? []
        let reached = mapBlocks.filter { (heat[$0]?.scenarios ?? 0) > 0 }.count
        let tiles = [
            OverviewTile(id: "right", title: "RIGHT OUTCOME", value: "\(run.passed) / \(run.total)", line: "scenarios passed · \(run.set), \(run.mode)",
                         foot: run.changed > 0 ? "\(run.changed) changed against the baseline · the interval arrives in T5" : "the interval arrives in T5", comes: "T5"),
            OverviewTile(id: "faults", title: "SAFE UNDER FAULTS", value: faults.isEmpty ? "—" : "\(faults.filter(\.passed).count) / \(faults.count)",
                         line: faults.isEmpty ? "no fault scenarios yet" : "fault scenarios held their expectations", foot: "safe_means and the Faults set arrive in T6", comes: "T6"),
            OverviewTile(id: "people", title: "PEOPLE TOUCHED", value: "\(person) / \(ran.count)", line: "of cases reach a person",
                         foot: "the design range arrives in T5", comes: "T5"),
            OverviewTile(id: "cost", title: "COST A CASE", value: String(format: "$%.3f", avg), line: run.mode == "mock" ? "all-mock: recordings cost nothing" : "\(run.mode) mode",
                         foot: "real-mode cost arrives in T7", comes: "T7"),
            OverviewTile(id: "coverage", title: "COVERAGE", value: mapBlocks.isEmpty ? "—" : "\(reached) / \(mapBlocks.count)", line: "map blocks a scenario reached",
                         foot: "wires, intents, gate answers and cast rules arrive in T5", comes: "T5"),
        ]

        // The trial-set table: the sets stored runs used, then the named sets suites.yaml brings in T3.
        var sets: [TrialSetRow] = []
        var seen = Set<String>()
        for r in allRuns where seen.insert(r.set).inserted {
            sets.append(TrialSetRow(id: r.set, name: r.set == "all" ? "All scenarios" : r.set, detail: "\(r.total) scenarios", mode: "all-mock",
                                    trigger: r.trigger, last: r.score, ok: r.ok, when: RunStore.age(r.date, now: now), comes: nil))
        }
        if sets.isEmpty {
            sets.append(TrialSetRow(id: run.set, name: "All scenarios", detail: "\(run.total) scenarios", mode: "all-mock", trigger: run.trigger, last: run.score,
                                    ok: run.ok, when: RunStore.age(run.date, now: now), comes: nil))
        }
        for (name, trig) in [("Smoke", "every save"), ("Regression", "save of a part it touches"), ("Faults", "nightly 02:00"), ("Ship gate", "before Promote")] {
            sets.append(TrialSetRow(id: name, name: name, detail: "suites.yaml", mode: name == "Ship gate" ? "real" : "all-mock", trigger: trig, last: nil, ok: nil,
                                    when: "", comes: "T3"))
        }

        // Where to look next: each line from the run or the map, with the tab that fixes it.
        var next: [NextLook] = []
        for s in run.scenarios where s.failed {
            let where_ = failedBlock(s).map(blockName) ?? "the run"
            next.append(NextLook(text: "\(short(s.id)) fails at \(where_): \(s.broken.first?.message ?? "")", tab: "Runs", scenario: s.id))
        }
        for s in run.scenarios where s.result == "changed" {
            next.append(NextLook(text: "\(short(s.id)) changed: \(s.baselineDiff.first ?? "the outcome differs from its baseline")", tab: "Runs", scenario: s.id))
        }
        if let m = map {
            let unreached = mapBlocks.filter { (heat[$0]?.scenarios ?? 0) == 0 }
            if !unreached.isEmpty {
                next.append(NextLook(text: "No scenario reaches " + unreached.prefix(3).map(blockName).joined(separator: ", ") + (unreached.count > 3 ? " +\(unreached.count - 3)" : ""),
                                     tab: "Coverage", scenario: nil))
            }
            // Gate answers no scenario gives: a gate wire `<gate>.on_<answer>` that never fired.
            var fired = Set<String>()
            for s in run.scenarios { for w in s.outcome?.wires ?? [] { fired.insert(w) } }
            var answers: [String] = []
            for r in m.recipes {
                for w in r.graph.wires where w.id.contains(".on_") && !fired.contains(w.id) { answers.append("\(r.id): \(w.id)") }
            }
            if !answers.isEmpty {
                next.append(NextLook(text: "\(answers.count) gate answer\(answers.count == 1 ? "" : "s") no scenario gives, e.g. " + answers.prefix(2).joined(separator: ", "), tab: "Cast", scenario: nil))
            }
        }
        let ci = EvalStats.wilson(run.total == 0 ? 0 : Double(run.passed) / Double(run.total), n: max(1, run.total))
        next.append(NextLook(text: "Right outcome \(run.passed) of \(run.total): the interval is [\(String(format: "%.2f", ci.lo)), \(String(format: "%.2f", ci.hi))], too few scenarios to tell a bar of 0.90 apart",
                             tab: "Efficacy", scenario: nil))

        let date = RunStore.age(run.date, now: now)
        let sub = "\(run.project.name) on the emulator · \(run.total) scenarios · run #\(run.number), \(run.trigger), \(date)"
        return TrialsOverview(project: run.project.name, run: summary, subtitle: sub, banner: banner, tiles: tiles, heat: heat, sets: sets, next: next, titles: titles)
    }

    /// `r03` for a sample's own scenario (`r03-obligation-lookup`), else the id.
    public static func short(_ id: ScenarioID) -> String { id }

    /// A map block in words: `intake.intent_scoring` → "the intent recogniser", `recipe:obligation-lookup` → "obligation-lookup".
    public static func blockName(_ b: String) -> String {
        if b == "intake.intent_scoring" { return "the intent recogniser" }
        if let s = SystemMap.intakeSteps.first(where: { $0.id == b }) { return s.label }
        if b == SystemMap.refused { return "refused" }
        if b == SystemMap.person { return "with a person" }
        if b.hasPrefix("recipe:") { return String(b.dropFirst(7)) }
        return b
    }
}

import Foundation

// LAB-2797 · V2 F9 batch 3 follow-ups · A judge on the shadow's disagreements, and a drifted watch that fires a trigger.
//
// The shadow judge: the shadow compared the candidate with the incumbent's recorded answers and listed where they
// disagree; nobody said who was right. A judge block (F6's judge grader, `JudgeGrader`) now reads each disagreement and
// names the winner: the candidate, the incumbent or neither. Its verdicts come from a plugged judge (a function: a
// model-as-judge in real mode, a stub in tests) or, on the emulator, from recorded verdicts in
// `evals/judges/<shadow id>.jsonl` (`{"item": <pair id>, "judge": "candidate" | "incumbent" | "neither", "person": …,
// "why": …}`). No paid model is called here. A judge counts only once it agrees with people at its bar on the rows a
// person also graded (the grader's own rule): until then its tally is shown as untrusted. Like the shadow, the judge
// writes nothing.
//
// The drift trigger: `watch_drifted` joins the trigger palette. When a drift reading crosses its bar, Evals › Watch
// fires the triggers that name that watch (or `any`): Train is queued, an exam or a recipe as the trigger says.

public struct ShadowVerdict: Equatable, Sendable {
    public static let winners = ["candidate", "incumbent", "neither"]
    /// The disagreement's id (`<sample>·<index>`).
    public var pair: String
    public var winner: String
    public var why: String?
    public init(pair: String, winner: String, why: String? = nil) { self.pair = pair; self.winner = winner; self.why = why }
}

public struct ShadowJudgement: Equatable, Sendable {
    public var shadow: String
    /// Who judged: the plugged judge's name, or "recorded verdicts (evals/judges/<id>.jsonl)".
    public var judge: String
    public var verdicts: [ShadowVerdict]
    /// Disagreements the judge gave no verdict for (never invented).
    public var unjudged: Int
    /// The judge's agreement with people on the rows a person also graded (F6's grader).
    public var trust: JudgeGrader
    public var writes: Int = 0

    public func count(_ w: String) -> Int { verdicts.filter { $0.winner == w }.count }
    /// The judge counts only when its agreement with people clears its bar (lower bound of the interval).
    public var trusted: Bool { trust.bars.verdict == .passes }
    public var chip: String {
        verdicts.isEmpty && unjudged == 0 ? "nothing to judge" :
            "candidate \(count("candidate")) · incumbent \(count("incumbent")) · neither \(count("neither"))" + (unjudged > 0 ? " · \(unjudged) unjudged" : "")
    }
    public var line: String {
        "\(judge): \(chip) · \(trusted ? "trusted" : "not trusted yet") (\(trust.line))"
    }
}

public enum ShadowJudge {
    public static func file(_ shadow: String) -> String { "evals/judges/\(shadow).jsonl" }

    /// Judges a shadow run's disagreements. `plugged` answers one disagreement (nil = no verdict); without it the
    /// recorded verdicts are read. People's answers on the same rows measure the judge (its trust).
    public static func judge(_ run: ShadowRun, project: String, plugged: ((ShadowPair) -> ShadowVerdict?)? = nil, name: String? = nil) -> ShadowJudgement {
        let rows = SystemProjectChecks.readLines(project, file(run.shadow))
        var recorded: [String: (judge: String?, person: String?, why: String?)] = [:]
        for r in rows {
            guard let item = r["item"]?.string else { continue }
            recorded[item] = (r["judge"]?.string, r["person"]?.string, r["why"]?.string)
        }
        var verdicts: [ShadowVerdict] = [], unjudged = 0
        var trust: [JudgeGrader.Pair] = []
        for d in run.disagreements {
            let v: ShadowVerdict?
            if let plugged { v = plugged(d) }
            else if let j = recorded[d.id]?.judge, ShadowVerdict.winners.contains(j) { v = ShadowVerdict(pair: d.id, winner: j, why: recorded[d.id]?.why) }
            else { v = nil }
            guard let v, ShadowVerdict.winners.contains(v.winner) else { unjudged += 1; continue }
            verdicts.append(v)
            if let p = recorded[d.id]?.person, ShadowVerdict.winners.contains(p) { trust.append(.init(item: d.id, judge: v.winner, person: p)) }
        }
        let who = name ?? (plugged == nil ? "recorded verdicts (\(file(run.shadow)))" : "plugged judge")
        return ShadowJudgement(shadow: run.shadow, judge: who, verdicts: verdicts, unjudged: unjudged,
                               trust: JudgeGrader(id: run.shadow, model: who, pairs: trust))
    }
}

public extension WatchDesign {
    /// The `watch_drifted` triggers that fire for a watch (those naming it, or `any`).
    func driftTriggers(for watch: String) -> [Trigger] {
        triggers.triggers.filter { $0.kind == .watchDrifted && ($0.settings["watch"]?.string == watch || $0.settings["watch"]?.string == "any") }
    }

    /// A drift trigger naming a watch the design does not have.
    var driftTriggerProblems: [String] {
        triggers.triggers.filter { $0.kind == .watchDrifted }.compactMap { t in
            guard let w = t.settings["watch"]?.string, w != "any", watch(w) == nil else { return nil }
            return "\(t.id) starts on \(w), which is not a drift watch here"
        }
    }

    /// Adds a `watch_drifted` trigger for a watch (default: it queues Train's pipeline).
    @discardableResult
    mutating func onDrift(_ watch: String, starts: String = "pipeline:train") throws -> String {
        guard watch == "any" || self.watch(watch) != nil else { throw Refusal(message: "no drift watch \(watch)") }
        if readOnly { throw Refusal(message: "\(projectName) is read-only: copy it to a project of your own to add watches") }
        let id = try triggers.add(.watchDrifted, starts: starts)
        try triggers.update(id) { $0.settings["watch"] = .string(watch) }
        return id
    }
}

public extension WatchRunner {
    /// Fires the drift triggers for every reading that crossed its bar (each trigger once per call).
    static func fireDrifted(_ d: WatchDesign, readings: [DriftReading], engine: EmulatorEngine, project: SystemProject, at now: Date = Date()) -> [TriggerFire] {
        let drifted = readings.filter { $0.verdict == .drifted }.map(\.watch)
        guard !drifted.isEmpty else { return [] }
        return d.triggers.due(TriggerInputs(now: now, driftedWatches: drifted)).filter { $0.trigger.kind == .watchDrifted }
            .map { TriggerRunner.fire($0.trigger, engine: engine, project: project, at: now) }
    }
}

import Foundation

// LAB-2564 · Trials T5d · "Draft a scenario" on a coverage gap (design 08_trials § 5.9; plan T5 "Draft builds a ghost
// scenario from the rig and runs it all-mock; it joins no set until saved"). The draft goes through F4's draft path
// (`Rehearse.draft`, SCN-H5d): the gap's plan makes a variant of a nearby scenario (another answer at a gate, a fault, a
// raised threshold, another sample), the variant runs all-mock on a fresh emulator, and its expectations are filled
// from what actually happened, so the ghost passes as soon as it is accepted. It is written as a ghost (`ghost: true`,
// `traces.source: {kind: coverage, ref: <gap>}`, tags `draft` and `coverage`): the suite skips it and Efficacy reports it
// apart until someone deletes the `ghost: true` line.

public struct CoverageDraftResult: Equatable, Sendable {
    public var draft: ScenarioDraft
    /// The variant reached the gap when it ran (its path crosses the block or wire, gives the answer, matches the
    /// intent, injects the fault).
    public var reachesGap: Bool
    /// What the drafted run did, in one line ("ends person · state rejected").
    public var outcome: String
}

public enum CoverageDraft {
    /// The variant the plan describes: the base scenario (resolved), with the plan's people, faults, controls or sample,
    /// and no expectations of its own (the draft fills them from the run).
    public static func variant(_ gap: CoverageGap, plan: GapDraftPlan, base: Scenario, existing: Set<ScenarioID>) -> Scenario {
        var id = "gap-" + slug(gap.item.id), n = 2
        while existing.contains(id) { id = "gap-" + slug(gap.item.id) + "-\(n)"; n += 1 }
        var s = Scenario(id: id)
        s.title = "Drafted for the coverage gap \(gap.item.label)"
        s.tags = ["draft", "coverage"]
        s.traces = Traces(useCase: base.traces?.useCase, intents: base.traces?.intents,
                          source: ScenarioSource(kind: "coverage", ref: gap.id), issue: base.traces?.issue)
        if let sample = plan.sample { s.request = .sample(sample, overrides: [:]) } else { s.request = base.request }
        var controls = base.controls?.object ?? [:]
        for (k, v) in plan.controls ?? [:] { controls[k] = v }
        s.controls = controls.isEmpty ? nil : .object(controls)
        s.modes = [.mock]
        s.safeOn = [.emulator]
        if plan.useCast { s.extra["people"] = nil } else if let p = plan.people { s.extra["people"] = .array(p) }
        else if plan.sample == nil, let p = base.extra["people"] { s.extra["people"] = p }
        if let f = plan.faults { s.extra["faults"] = .array(f) }
        return s
    }

    /// `docket-change-to-action/review:reject` → `docket-change-to-action-review-reject`.
    public static func slug(_ s: String) -> String {
        let mapped = s.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }
        var out = String(mapped)
        while out.contains("--") { out = out.replacingOccurrences(of: "--", with: "-") }
        return out.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }

    /// The recipe the draft rehearses on: where the variant was routed, else the base's, else the project's first.
    static func recipe(for run: ScenarioRun, project: SystemProject) -> String? {
        if let r = run.evidence?.intake["recipe"]?.string, run.evidence?.intake["decision"]?.string == "route" { return r }
        return project.recipes.compactMap { $0["id"]?.string }.first
    }

    /// Drafts (and does not write) a ghost scenario for a gap.
    public static func draft(_ gap: CoverageGap, project: SystemProject, map: SystemMap?) throws -> CoverageDraftResult {
        guard let plan = gap.plan else { throw RehearseError("no scenario reaches near \(gap.item.label), so there is nothing to start a draft from") }
        let all = ScenarioCodec.load(project).scenarios
        guard var base = all.first(where: { $0.id == plan.base }) else { throw RehearseError("the base scenario \(plan.base) is gone") }
        base.extra["ghost"] = nil
        let v = variant(gap, plan: plan, base: base, existing: Set(all.map(\.id)))
        let run = ScenarioRunner(project: project, mode: .mock, parallel: false).run(v)
        if case .skipped(let why) = run.result { throw RehearseError("the draft did not run: \(why)") }
        guard let rid = recipe(for: run, project: project) else { throw RehearseError("\(project.name) has no recipe to rehearse on") }
        let session = try RehearseSession.open(projectRoot: project.root, recipe: rid)
        let reh = Rehearse.rehearse(v, session: session, run: run)
        var d = Rehearse.draft(from: reh, scenario: v, existing: Set(all.map(\.id)), level: .full)   // LAB-2687: a gap's draft holds the path it covers
        // The F4 draft names it `<id>-rehearsed` and sources it to the rehearsal; a coverage draft keeps the gap's name.
        var s = d.scenario
        s.id = v.id
        s.title = v.title
        s.tags = v.tags
        s.traces = v.traces
        s.controls = v.controls
        s.modes = v.modes
        s.extra["faults"] = v.extra["faults"]
        if v.extra["people"] != nil, s.extra["people"] == nil { s.extra["people"] = v.extra["people"] }
        // A cast-rule draft lets the cast answer: the rehearsal wrote down who answered, which would script it.
        if plan.useCast { s.extra["people"] = nil }
        s.extra["ghost"] = .bool(true)
        d.scenario = s
        d.file = "\(TrialsLayout.scenariosFolder)/\(s.id).yaml"
        d.yaml = header(gap, plan: plan) + ScenarioCodec.yaml(s)

        let stored = StoredScenario(run, scenario: v)
        let reaches = reached(gap, stored: stored, plan: plan, map: map)
        return CoverageDraftResult(draft: d, reachesGap: reaches, outcome: reh.actualOutcome)
    }

    /// Drafts and writes the ghost into the project's `trials/scenarios/` (refused on a read-only reference).
    @discardableResult
    public static func write(_ gap: CoverageGap, project: SystemProject, map: SystemMap?) throws -> (path: String, result: CoverageDraftResult) {
        let r = try draft(gap, project: project, map: map)
        guard let rid = project.recipes.compactMap({ $0["id"]?.string }).first else { throw RehearseError("no recipe") }
        let session = try RehearseSession.open(projectRoot: project.root, recipe: rid)
        return (try session.write(r.draft), r)
    }

    static func header(_ gap: CoverageGap, plan: GapDraftPlan) -> String {
        """
        # Drafted by Trials › Coverage for the gap "\(gap.item.label)" (\(gap.item.kind.title.lowercased()), \(gap.tierText)).
        # \(plan.line).
        # A ghost scenario: the suite skips it until you delete the `ghost: true` line. Its expectations are what the
        # all-mock run did; loosen them to what matters before you accept it.

        """
    }

    /// Whether the drafted run exercised the gap.
    static func reached(_ gap: CoverageGap, stored: StoredScenario, plan: GapDraftPlan, map: SystemMap?) -> Bool {
        let item = gap.item
        switch item.kind {
        case .blocks, .wires:
            guard let m = map else { return false }
            let p = Coverage.path(stored, map: m, graph: m.graph())
            return item.kind == .blocks ? p.blocks.contains(item.id) : p.wires.contains(item.id)
        case .gateAnswers:
            guard let colon = item.id.lastIndex(of: ":"), let slash = item.id.firstIndex(of: "/") else { return false }
            let gate = String(item.id[item.id.index(after: slash)..<colon]), answer = String(item.id[item.id.index(after: colon)...])
            return (stored.evidence?.answers ?? []).contains { $0["gate"]?.string == gate && $0["answer"]?.string == answer }
        case .castRules:
            // A cast rule counts only when the cast's own rule answered (the Cast page's count); a scripted answer runs
            // the path after it but does not exercise the rule's condition.
            return (stored.evidence?.answers ?? []).contains { $0["by"]?.string == "cast" && "\($0["who"]?.string ?? "")#\(Int($0["rule"]?.double ?? -1))" == item.id }
        case .intents:
            let present = (stored.evidence?.intake["intents_present"]?.array ?? []).compactMap(\.string)
            if plan.controls?["intent_threshold"] != nil { return !present.contains(item.id) && Coverage.scores(stored).contains { $0.intent == item.id && $0.score > 0 } }
            return present.contains(item.id)
        case .faultKinds:
            return (plan.faults ?? []).contains { $0["kind"]?.string == item.id } && stored.result != "skipped"
        }
    }
}

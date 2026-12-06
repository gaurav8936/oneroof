import Foundation

// LAB-2565 · SCN-H5d · "Make this a scenario" from a rehearsal (Scenarios § 22.12: "Make this a scenario" on any
// rehearsal; § 22.3 sources). The draft is the run written down: the same request, the faults it ran with, the people
// who answered, and the three expectation levels filled from what actually happened, so the draft passes as soon as it
// is accepted. It is a **ghost scenario**:
//
//   - `ghost: true` at the top of the file (kept verbatim by the H0 codec as an unknown key, so it round-trips);
//   - `traces.source: {kind: rehearsal, ref: "<recipe>#<scenario>"}` says where it came from;
//   - a comment header says how to make it count.
//
// The suite skips a ghost (`ScenarioRunner`: "skipped (ghost …)"); Rehearse still rehearses it. Deleting the
// `ghost: true` line accepts the draft as a scenario like any other.

public struct ScenarioDraft: Equatable, Sendable {
    public var scenario: Scenario
    /// `scenarios/<id>.yaml`.
    public var file: String
    /// The file's text: the comment header, then `ScenarioCodec.yaml`.
    public var yaml: String
}

/// LAB-2687 · How much of a rehearsal a draft holds the run to. A draft is loose by default: the outcome only (where the
/// case ended, who reviewed it, the recipe it reached), so a reroute that ends the same way still passes; the path (the
/// blocks, the wires that fired, each model step's mode) and the budget are written only when asked for.
public enum DraftLevel: String, CaseIterable, Sendable {
    case outcome
    /// The outcome, the path and the budget: the run exactly as it went (the drafts before LAB-2687).
    case full

    public var title: String { self == .outcome ? "outcome only" : "outcome, path and budget" }
}

public extension Rehearse {
    /// The draft's comment header (also how a reader tells a draft from a hand-written scenario at a glance).
    static func draftHeader(_ r: Rehearsal, level: DraftLevel = .outcome) -> String {
        switch level {
        case .outcome:
            return """
            # Drafted by Rehearse from \(r.scenario) on \(r.recipe) ("Make this a scenario", SCN-H5d).
            # A ghost scenario: the suite skips it until you delete the `ghost: true` line. It holds the outcome only (where the
            # case ended and who reviewed it); the path and budget are optional: draft with --full to pin them too.

            """
        case .full:
            return """
            # Drafted by Rehearse from \(r.scenario) on \(r.recipe) ("Make this a scenario", SCN-H5d).
            # A ghost scenario: the suite skips it until you delete the `ghost: true` line. Its expectations are what the
            # rehearsal did; loosen them to what matters before you accept it.

            """
        }
    }

    /// A ghost scenario drafted from a rehearsal. `existing` are the ids already taken (the draft's id avoids them).
    /// LAB-2687: `level` says how strict it is; outcome only by default.
    static func draft(from r: Rehearsal, scenario s: Scenario, existing: Set<ScenarioID>, level: DraftLevel = .outcome) -> ScenarioDraft {
        var id = "\(s.id)-rehearsed", n = 2
        while existing.contains(id) { id = "\(s.id)-rehearsed-\(n)"; n += 1 }
        var d = Scenario(id: id)
        d.title = "Drafted from a rehearsal of \(s.id) on \(r.recipe)"
        d.tags = ["draft", "rehearsal"]
        d.traces = Traces(useCase: s.traces?.useCase, intents: s.traces?.intents,
                          source: ScenarioSource(kind: "rehearsal", ref: "\(r.recipe)#\(s.id)"), issue: s.traces?.issue)
        d.request = s.request
        d.controls = s.controls
        d.modes = s.modes
        d.safeOn = [.emulator]
        if let f = s.extra["faults"] { d.extra["faults"] = f }

        // People: exactly who answered, in order (nobody → `people: []`, so the cast does not answer instead).
        let answers: [JSONValue] = r.steps.filter { $0.tag == "person" }.map { st in
            .object(["who": .string(st.who ?? ""), "at": .string(st.block), "answer": .string(st.result ?? "approve")])
        }
        if s.extra["people"] != nil || !answers.isEmpty || r.steps.contains(where: { $0.tag == "waits" }) { d.extra["people"] = .array(answers) }

        // Outcome: where it ended, from the actual run.
        var o = OutcomeExpect()
        let intake = r.steps.first { $0.phase == .intake }
        o.decision = intake?.result
        let ends = r.actualOutcome.components(separatedBy: " · ")
        if let e = ends.first(where: { $0.hasPrefix("ends ") }) { o.ends = ScenarioEnd(rawValue: String(e.dropFirst(5))) }
        if let wait = r.steps.last(where: { $0.tag == "waits" }) {
            o.state = "needs_review"
            o.review = ReviewExpect(queue: nil, reviewer: wait.who, escalated: wait.output.contains("escalated") ? true : nil)
            if let q = wait.output.components(separatedBy: " · ").first(where: { $0.hasPrefix("queue ") }) { o.review?.queue = String(q.dropFirst(6)) }
        }
        if r.reachesRecipe { o.recipe = .some(r.recipe) }
        if let last = r.steps.last(where: { $0.tag == "person" }), let st = last.output.components(separatedBy: " · ").last(where: { $0.hasPrefix("state ") }) {
            o.extra["after_people"] = .object(["state": .string(String(st.dropFirst(6)))])
        }
        d.expect.outcome = o

        // Path: the recipe blocks in order, every wire that fired by id, each model step's mode and result (full only).
        if r.reachesRecipe && level == .full {
            // The steps before the people: `passes` and `steps` read the run's trace up to the gate; a stage or write
            // after a gate answer (Trials T0i) shows in the wires that fired instead.
            let firstGate = r.steps.firstIndex { $0.phase == .gate } ?? r.steps.count
            let recipeSteps = r.steps[..<firstGate].filter { $0.phase == .recipe }
            var path: [String: JSONValue] = [
                "passes": .array(recipeSteps.map { .string($0.block) }),
                "wires": .array(r.steps.flatMap(\.hops).filter(\.onGraph).map { .object(["id": .string($0.id)]) }),
            ]
            var steps: [String: JSONValue] = [:]
            for st in recipeSteps where st.tag != "real" {
                var e: [String: JSONValue] = ["mode": .string(st.mode)]
                if let res = st.result { e["result"] = .string(res) }
                steps[st.block] = .object(e)
            }
            if !steps.isEmpty { path["steps"] = .object(steps) }
            d.expect.extra["path"] = .object(path)
            d.expect.extra["budget"] = .object(["usd_max": .number(max(r.summary.usd, 0)), "model_steps_max": .number(Double(r.summary.modelSteps)),
                                               "hosted_calls": .number(Double(r.summary.hostedCalls))])
        }
        d.extra["ghost"] = .bool(true)
        return ScenarioDraft(scenario: d, file: "\(TrialsLayout.scenariosFolder)/\(id).yaml", yaml: draftHeader(r, level: level) + ScenarioCodec.yaml(d))
    }
}

public extension RehearseSession {
    /// Drafts a ghost scenario from a rehearsal of `key` (the rehearsal is run again unless given).
    func draft(_ key: String, rehearsal: Rehearsal? = nil, level: DraftLevel = .outcome) throws -> ScenarioDraft {
        guard let s = scenario(key) else { throw RehearseError("no scenario or sample \(key) in \(project.name)") }
        let r = try rehearsal ?? rehearse(key)
        guard r.refused.isEmpty else { throw RehearseError("Rehearse refused \(recipe): " + r.refused.joined(separator: "; ")) }
        return Rehearse.draft(from: r, scenario: s, existing: Set(all.map(\.id)), level: level)
    }

    /// Writes the draft into the project's `trials/scenarios/` folder. A read-only project (a reference) refuses, and so
    /// does one still on the old `scenarios/` layout (read-only since Trials T0d: migrate it first).
    @discardableResult
    func write(_ d: ScenarioDraft) throws -> String {
        if project.readOnly || project.system["read_only"]?.bool == true {
            throw RehearseError("\(project.name) is read-only (a reference): copy the draft into your own project instead")
        }
        if TrialsLayout.of(project) == .legacy { throw RehearseError(TrialsLayout.readOnlyMessage(project.name)) }
        let path = (project.root as NSString).appendingPathComponent(d.file)
        if FileManager.default.fileExists(atPath: path) { throw RehearseError("\(d.file) already exists") }
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try Data(d.yaml.utf8).write(to: URL(fileURLWithPath: path), options: .atomic)
        return path
    }
}

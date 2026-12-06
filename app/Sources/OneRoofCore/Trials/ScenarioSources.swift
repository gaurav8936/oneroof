import Foundation

// LAB-2755 · Two more places a scenario can be drafted from (design 08_trials § 5.9 "an Intake example becomes a
// scenario in one click"; New System answer 6 "how will you know it works?"), beside Coverage's gaps (T5d):
//
//   an Intake example   one of an intent's examples (`intents.json` examples · near_misses · negatives) becomes the
//                       request's text, verbatim; the draft runs all-mock and its expectations are what happened (F4's
//                       "Make this a scenario", `Rehearse.draft`), so the person sees at once whether the example
//                       routes where they meant. Named `intake-<intent>-<lane>-<n>`, tags `draft` and `intake`,
//                       source `{kind: intake, ref: <intent>/<lane>#<n>}`.
//   New System answer 6 the project remembers its answers (`new-system.json`); drafting from answer 6 again writes the
//                       first trial set's drafts that are missing (one per stand-in sample whose intents the contract
//                       keeps, exactly as Create project did), and never overwrites a draft the person has edited.
//
// Every draft is a ghost (`ghost: true`): the suite skips it until the line is deleted. A reference refuses (read-only).

public struct IntakeExampleSource: Equatable, Sendable, Identifiable {
    public var intent: String
    public var lane: ExampleLane
    /// 1-based, in file order.
    public var n: Int
    public var text: String
    public var id: String { "\(intent)/\(lane.rawValue)#\(n)" }
    /// "vendor_bank_change · Yes 1".
    public var label: String { "\(intent) · \(lane.title) \(n)" }
    public var draftId: String { "intake-" + CoverageDraft.slug("\(intent)-\(lane.rawValue)-\(n)") }
}

public enum ScenarioSources {
    /// Every example on every intent card, in board order (yes, near miss, no).
    public static func intakeExamples(_ p: SystemProject) -> [IntakeExampleSource] {
        IntakeBoard(project: p).cards.flatMap { c in
            ExampleLane.allCases.flatMap { lane in
                (c.examples[lane] ?? []).enumerated().map { IntakeExampleSource(intent: c.id, lane: lane, n: $0.offset + 1, text: $0.element) }
            }
        }
    }

    /// The request a text example becomes (the first channel the contract accepts, `rest` by default).
    static func request(_ text: String, project p: SystemProject) -> JSONValue {
        let channels = (p.files["intake/contract.json"]?["channels"]?.array ?? []).compactMap(\.string)
        return .object(["channel": .string(channels.first ?? "rest"), "text": .string(text)])
    }

    /// Drafts (does not write) a ghost scenario from an Intake example.
    public static func draft(_ e: IntakeExampleSource, project p: SystemProject) throws -> CoverageDraftResult {
        let all = ScenarioCodec.load(p).scenarios
        let taken = Set(all.map(\.id))
        var id = e.draftId, k = 2
        while taken.contains(id) { id = e.draftId + "-\(k)"; k += 1 }
        var s = Scenario(id: id)
        s.title = "Drafted from the Intake example \(e.label): “\(e.text.prefix(80))”"
        s.tags = ["draft", "intake"]
        let card = IntakeBoard(project: p).card(e.intent)
        s.traces = Traces(useCase: card?.useCase, intents: [e.intent], source: ScenarioSource(kind: "intake", ref: e.id), issue: nil)
        s.request = .inline(request(e.text, project: p))
        s.modes = [.mock]
        s.safeOn = [.emulator]
        let run = ScenarioRunner(project: p, mode: .mock, parallel: false).run(s)
        if case .skipped(let why) = run.result { throw RehearseError("the draft did not run: \(why)") }
        guard let rid = CoverageDraft.recipe(for: run, project: p) else { throw RehearseError("\(p.name) has no recipe to rehearse on") }
        let session = try RehearseSession.open(projectRoot: p.root, recipe: rid)
        let reh = Rehearse.rehearse(s, session: session, run: run)
        var d = Rehearse.draft(from: reh, scenario: s, existing: taken)
        var out = d.scenario
        out.id = s.id; out.title = s.title; out.tags = s.tags; out.traces = s.traces; out.modes = s.modes
        out.extra["ghost"] = .bool(true)
        d.scenario = out
        d.file = "\(TrialsLayout.scenariosFolder)/\(out.id).yaml"
        let present = run.evidence?.intake["intents_present"]?.array.compactMap(\.string) ?? []
        let meant: String
        switch e.lane {
        case .yes: meant = present.contains(e.intent) ? "it is recognised as \(e.intent), as the example means" : "it is NOT recognised as \(e.intent) (a yes example): look at the card's keywords or threshold"
        case .nearMiss, .no: meant = present.contains(e.intent) ? "it IS recognised as \(e.intent) (a \(e.lane.title.lowercased()) example): the card is too eager" : "it is not taken as \(e.intent), as the example means"
        }
        d.yaml = """
        # Drafted by Trials from the Intake example \(e.label) (LAB-2755): the example's text is the request, verbatim.
        # On the all-mock run \(meant).
        # A ghost scenario: the suite skips it until you delete the `ghost: true` line. Its expectations are what the run
        # did; loosen them to what matters before you accept it.

        """ + ScenarioCodec.yaml(out)
        return CoverageDraftResult(draft: d, reachesGap: e.lane == .yes ? present.contains(e.intent) : !present.contains(e.intent), outcome: reh.actualOutcome)
    }

    /// Drafts and writes the ghost into `trials/scenarios/` (refused on a reference). Returns the written path.
    @discardableResult
    public static func write(_ e: IntakeExampleSource, project p: SystemProject) throws -> (path: String, result: CoverageDraftResult) {
        if p.readOnly || p.system["read_only"]?.bool == true { throw RehearseError("\(p.name) is read-only (a reference): copy it to draft scenarios") }
        let r = try draft(e, project: p)
        guard let rid = p.recipes.compactMap({ $0["id"]?.string }).first else { throw RehearseError("no recipe") }
        let session = try RehearseSession.open(projectRoot: p.root, recipe: rid)
        return (try session.write(r.draft), r)
    }

    // MARK: New System answer 6

    /// The project's New System answers (`new-system.json`), when it was made by New system.
    public static func newSystemAnswers(_ p: SystemProject) -> SixAnswers? {
        let url = URL(fileURLWithPath: p.root).appendingPathComponent(NewSystem.recordFile)
        guard let d = try? Data(contentsOf: url), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let a = o["answers"], let ad = try? JSONSerialization.data(withJSONObject: a) else { return nil }
        return try? JSONDecoder().decode(SixAnswers.self, from: ad)
    }

    /// Answer 6 in the person's words, when the project has it.
    public static func answer6(_ p: SystemProject) -> String? {
        guard let a = newSystemAnswers(p), a.answered(6) else { return nil }
        return a.knows
    }

    /// Writes the first trial set's drafts that are missing (answer 6), skipping any draft file that is already there.
    /// Returns the files written (relative paths); empty when every draft is already in the project.
    @discardableResult
    public static func draftFromAnswer6(_ p: SystemProject) throws -> [String] {
        if p.readOnly || p.system["read_only"]?.bool == true { throw RehearseError("\(p.name) is read-only (a reference): copy it to draft scenarios") }
        guard let a = newSystemAnswers(p) else { throw RehearseError("\(p.name) was not made by New system: there is no answer 6 to draft from (\(NewSystem.recordFile))") }
        guard a.answered(6) else { throw RehearseError("answer 6 (how will you know it works?) was left empty when \(p.name) was made") }
        let recipes = p.recipes.compactMap { $0["id"]?.string }
        guard !recipes.isEmpty else { throw RehearseError("\(p.name) has no recipe to rehearse on") }
        return try NewSystem.draftTrials(NewSystemPlan(a), project: p.root, recipes: recipes, titles: [:], skipExisting: true)
    }
}

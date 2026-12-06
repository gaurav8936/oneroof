import Foundation

// LAB-2561 · Trials T1 · Failure replayed (design 08_trials § 5.7, screen 07_failure-replayed). One scenario of a stored
// run, replayed on the system map (F7) with nothing run again: the expected path dashed, the actual path solid, the
// divergence step numbered, ◀ Step ▶, what the diverging block saw (the text, the scores, the rule that decided), which
// probes held and which broke, and the two ways out.
//
// It is the whole system's path, not one recipe's: the intake's own steps (`intake.<step>`, the trace's `block_id`),
// then the recipe's steps as F4's `Rehearse.rehearse(_:session:run:)` builds them from the stored run (`<recipe>/<block>`
// through `SystemMap.mapId`), then the gate and the people. The same steps are handed to F4's overlay model as a
// `Rehearsal` in map ids (`mapRehearsal`), so `RehearseOverlayModel.load(_:)` lights them on the map canvas.
//
// The divergence is the earliest step that explains the failure:
//   • an intake expectation that broke, at the step that produced the value (`intents_present` → the recogniser,
//     `decision` and `recipe` → the decision, `request` → the request);
//   • F4's recipe-level divergence (an avoided block reached, a step that answered otherwise, an expected wire that did
//     not fire, the first step off the accepted path);
//   • the first step off the expected path;
//   • else the step where the run ended.

public struct ReplayStep: Codable, Equatable, Sendable {
    public enum Phase: String, Codable, Sendable { case intake, recipe, gate, end }
    /// 1-based.
    public var n: Int
    public var phase: Phase
    /// The block's id on the system map.
    public var block: String
    /// What the screen calls it: `recogniser · intent scoring`, `matcher`, `review waits`.
    public var name: String
    public var result: String?
    public var mode: String
    public var decidedBy: String?
    public var input: String
    public var output: String
    public var who: String?
    /// The map wires that fired after this step, with their condition chips (F4's hops, in map ids).
    public var hops: [RehearsalHop]
    public var wires: [String] { hops.map(\.id) }
    /// On the expected path (nil when nothing says what is expected).
    public var expected: Bool?
    public var diverges: Bool

    enum CodingKeys: String, CodingKey { case n, phase, block, name, result, mode, decidedBy = "decided_by", input, output, who, hops, expected, diverges }
}

/// What the diverging block saw and decided (§ 5.7, level 4).
public struct ReplaySaw: Codable, Equatable, Sendable {
    public struct Score: Codable, Equatable, Sendable {
        public var intent: String
        public var score: Double
        public var present: Bool
    }
    public var step: Int
    public var block: String
    public var name: String
    /// The text the block read (the request's words for an intake step).
    public var text: String
    public var output: String
    /// Intent scores, highest first (the recogniser only).
    public var scores: [Score]
    /// The threshold that decided (the recogniser), from `intake/intents.json` / `controls.defaults`.
    public var threshold: Double?
    /// The rule that decided, in words: "present at ≥ 0.80", "decided by rules", "result = escalate".
    public var rule: String
}

public struct ReplayDivergence: Codable, Equatable, Sendable {
    public var step: Int
    public var of: Int
    public var block: String
    public var name: String
    public var message: String
}

public struct TrialReplay: Codable, Equatable, Sendable {
    public var run: Int
    public var scenario: ScenarioID
    public var title: String?
    public var code: String?
    public var result: String
    /// The request's sample (`r03`), when it sends one.
    public var sample: String?
    public var steps: [ReplayStep]
    /// The expected path on the map, in order (dashed).
    public var expectedBlocks: [String]
    public var expectedWires: [String]
    /// Where the expectation came from: `scenario` (its outcome and path), `baseline`, or `none`.
    public var expectedSource: String
    public var expectedOutcome: String
    public var actualOutcome: String
    public var divergence: ReplayDivergence?
    public var saw: ReplaySaw?
    /// Every expectation and invariant, held or broken, in order.
    public var probes: [ScenarioFinding]
    /// The scenario's own probes (given / when / then, T0e) and how each did; empty for a scenario written with `expect:`.
    public var probeResults: [ProbeResult] = []
    /// F4's step model in map ids, for `RehearseOverlayModel.load(_:)`.
    public var mapRehearsal: Rehearsal

    public var broken: [ScenarioFinding] { probes.filter { !$0.ok } }
    public var held: [ScenarioFinding] { probes.filter(\.ok) }
    /// Blocks on the actual path, in order (solid).
    public var actualBlocks: [String] { steps.map(\.block).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } } }
    public var actualWires: [String] { steps.flatMap(\.wires) }

    enum CodingKeys: String, CodingKey {
        case run, scenario, title, code, result, sample, steps, expectedBlocks = "expected_blocks", expectedWires = "expected_wires"
        case expectedSource = "expected_source", expectedOutcome = "expected_outcome", actualOutcome = "actual_outcome", divergence, saw, probes
        case probeResults = "probe_results"
        case mapRehearsal = "map_rehearsal"
    }
}

public enum TrialReplayError: Error, LocalizedError, Equatable {
    case noScenario(String, Int)
    case notRun(String, String)
    public var errorDescription: String? {
        switch self {
        case .noScenario(let id, let n): return "run #\(n) has no scenario \(id)"
        case .notRun(let id, let why): return "\(id) did not run (\(why)): there is nothing to replay"
        }
    }
}

extension TrialReplay {
    /// Replays one scenario of a stored run on the project's system map.
    public static func build(run: StoredRun, scenario id: ScenarioID, project: SystemProject, map: SystemMap, scenarios: [Scenario]? = nil) throws -> TrialReplay {
        guard let ss = run.scenario(id) else { throw TrialReplayError.noScenario(id, run.number) }
        guard let ev = ss.evidence?.evidence else { throw TrialReplayError.notRun(id, ss.skipReason ?? ss.result) }
        let all = scenarios ?? ScenarioCodec.load(project).scenarios
        let s = all.first { $0.id == id } ?? Scenario(id: id, title: ss.title)
        let mapGraph = map.graph()
        let wireIds = Set(mapGraph.wires.map(\.id)), blockIds = Set(mapGraph.blocks.map(\.id))
        func wire(_ a: String, _ b: String) -> String? { let w = "\(a)>\(b)"; return wireIds.contains(w) ? w : nil }
        /// A map wire as a hop, chipped by its condition, else by the value the step passed on.
        func hop(_ a: String, _ b: String, value: String?) -> RehearsalHop? {
            guard let w = wire(a, b) else { return nil }
            let chip = mapGraph.wire(w)?.when?.chip ?? value ?? "next"
            return RehearsalHop(id: w, from: a, to: b, chip: chip, value: value, says: nil, onGraph: true)
        }
        func entry(_ recipe: String) -> String? {
            guard let r = map.recipe(recipe), let e = RuntimeCaseSource.entry(r.graph) else { return nil }
            return SystemMap.id(recipe: recipe, block: e)
        }
        func terminal(_ decision: String?) -> String? {
            switch decision { case "refuse": return SystemMap.refused; case "person": return SystemMap.person; default: return nil }
        }

        // 1. The intake's own steps.
        var steps: [ReplayStep] = []
        let intake = ev.intakeSteps
        for t in intake {
            let block = t["block_id"]?.string ?? "intake.\(t["step"]?.string ?? "?")"
            steps.append(ReplayStep(n: 0, phase: .intake, block: block, name: intakeName(block, t["step"]?.string), result: t["output"]?["decision"]?.string ?? t["result"]?.string,
                                    mode: t["mode"]?.string ?? "real", decidedBy: t["decided_by"]?.string, input: Rehearse.text(t["input"]), output: Rehearse.text(t["output"]),
                                    who: nil, hops: [], expected: nil, diverges: false))
        }
        for i in steps.indices.dropLast() { if let h = hop(steps[i].block, steps[i + 1].block, value: steps[i].result) { steps[i].hops = [h] } }

        // 2. Where the intake sent it: a person, a refusal, or a recipe (F4's steps from the stored run).
        let decision = ev.intake["decision"]?.string
        let actualRecipe = ev.intake["recipe"]?.string
        var recipeRehearsal: Rehearsal?
        if let t = terminal(decision) {
            if let last = steps.indices.last, let h = hop(steps[last].block, t, value: decision) { steps[last].hops.append(h) }
            steps.append(ReplayStep(n: 0, phase: .end, block: t, name: t == SystemMap.refused ? "refused" : "with a person", result: decision, mode: "person",
                                    decidedBy: nil, input: "", output: Rehearse.text(ev.intake["reason"]), who: nil, hops: [], expected: nil, diverges: false))
        } else if decision == "route", let r = actualRecipe, map.recipe(r) != nil, let session = try? RehearseSession.open(projectRoot: project.root, recipe: r) {
            let reh = Rehearse.rehearse(s, session: session, run: ss.scenarioRun)
            recipeRehearsal = reh
            let ns = { (b: String) in SystemMap.mapId(traceBlock: b, recipe: r) }
            if let last = steps.indices.last, let first = reh.steps.dropFirst().first, let h = hop(steps[last].block, ns(first.block), value: decision) { steps[last].hops.append(h) }
            for st in reh.steps.dropFirst() {
                let hs = st.hops.compactMap { h -> RehearsalHop? in
                    let id = SystemMap.id(recipe: r, block: h.id)
                    guard wireIds.contains(id) else { return nil }
                    var m = h; m.id = id; m.from = ns(h.from); m.to = ns(h.to); m.onGraph = true
                    return m
                }
                steps.append(ReplayStep(n: 0, phase: st.phase == .gate ? .gate : .recipe, block: ns(st.block), name: st.name, result: st.result, mode: st.mode,
                                        decidedBy: st.decidedBy, input: st.input, output: st.output, who: st.who, hops: hs, expected: nil, diverges: false))
            }
        }
        for i in steps.indices { steps[i].n = i + 1 }

        // 3. The expected path: intake as the baseline (else this run) passed it, then where the scenario says it ends.
        let baseline = try? Baselines.load(project, id)
        let ox = s.expect.outcome
        let expDecision = ox?.decision ?? baseline?.outcome.decision
        var expRecipe: String?
        if case .some(.some(let r)) = ox?.recipe { expRecipe = r } else if case .some(.none) = ox?.recipe { expRecipe = nil } else { expRecipe = baseline?.outcome.recipe }
        let source = ox != nil ? "scenario" : (baseline != nil ? "baseline" : "none")
        var exBlocks: [String] = [], exWires: [String] = []
        if source != "none" {
            let byName = Dictionary(intake.compactMap { t -> (String, String)? in
                guard let n = t["step"]?.string, let b = t["block_id"]?.string else { return nil }; return (n, b) }, uniquingKeysWith: { a, _ in a })
            var ib: [String] = []
            if let b = baseline {
                for st in b.outcome.steps {
                    let id = byName[st.block] ?? "intake." + st.block.lowercased().replacingOccurrences(of: " ", with: "_").replacingOccurrences(of: "?", with: "")
                    if blockIds.contains(id), !ib.contains(id) { ib.append(id) }
                }
            }
            if ib.isEmpty { ib = steps.filter { $0.phase == .intake }.map(\.block) }
            exBlocks = ib
            for i in ib.indices.dropLast() { if let w = wire(ib[i], ib[i + 1]) { exWires.append(w) } }
            if let t = terminal(expDecision) {
                if let last = ib.last, let w = wire(last, t) { exWires.append(w) }
                exBlocks.append(t)
            } else if expDecision == "route" || expRecipe != nil, let r = expRecipe, let rr = map.recipe(r) {
                let x = Rehearse.expectation(s, graph: rr.graph, project: project)
                var rb = x.blocks.map { SystemMap.id(recipe: r, block: $0) }
                if rb.isEmpty, let e = entry(r) { rb = [e] }
                if let last = ib.last, let e = entry(r), let w = wire(last, e) { exWires.append(w) }
                for b in rb where !exBlocks.contains(b) { exBlocks.append(b) }
                exWires += x.wires.map { SystemMap.id(recipe: r, block: $0) }.filter { wireIds.contains($0) }
            }
            // Both ends of every expected wire are expected too (the gate after `router>review`, as F4 does).
            for w in exWires { if let gw = mapGraph.wire(w) { for b in [gw.from.block, gw.to.block] where !exBlocks.contains(b) { exBlocks.append(b) } } }
            let exSet = Set(exBlocks)
            for i in steps.indices { steps[i].expected = exSet.contains(steps[i].block) }
        }

        // 4. The divergence: the earliest step that explains the failure.
        var div: ReplayDivergence?
        let broken = (ss.expectations + ss.rules).filter { !$0.ok }
        if ss.result != "pass", !broken.isEmpty {
            var cands: [(Int, String)] = []
            func at(_ block: String) -> Int? { steps.firstIndex { $0.block == block } }
            for f in broken {
                let target: String?
                switch f.id {
                case "intents_present": target = "intake.intent_scoring"
                case "decision", "recipe": target = "intake.decision"
                case "request": target = "intake.schema"
                default: target = nil
                }
                if let t = target, let i = at(t) { cands.append((i, f.message)) }
            }
            if let d = recipeRehearsal?.divergence, let r = actualRecipe {
                let mid = SystemMap.mapId(traceBlock: d.block, recipe: r)
                if let i = steps.firstIndex(where: { $0.block == mid && $0.phase != .intake }) { cands.append((i, d.message)) }
            }
            if source != "none", let i = steps.firstIndex(where: { $0.expected == false }) {
                // The step before the first unexpected block is where the path turned.
                let turn = max(0, i - 1)
                cands.append((steps[turn].phase == .intake ? turn : i, "the path left the expected one after \(steps[turn].name) · " + broken[0].message))
            }
            let best = cands.min { $0.0 < $1.0 } ?? (steps.indices.last ?? 0, broken[0].message)
            if steps.indices.contains(best.0) {
                steps[best.0].diverges = true
                div = ReplayDivergence(step: best.0 + 1, of: steps.count, block: steps[best.0].block, name: steps[best.0].name, message: best.1)
            }
        }

        let saw = div.map { d in Self.saw(steps[d.step - 1], trace: intake.first { $0["block_id"]?.string == d.block }, intakeAnswer: ev.intake, project: project) }
        var sample: String?
        if case .sample(let x, _)? = s.request { sample = x }
        let actualText = ss.outcome.map(Rehearse.actualText) ?? ""
        var replay = TrialReplay(run: run.number, scenario: id, title: ss.title, code: ss.code, result: ss.result, sample: sample, steps: steps,
                                 expectedBlocks: exBlocks, expectedWires: exWires, expectedSource: source, expectedOutcome: Rehearse.expectedText(ox),
                                 actualOutcome: actualText, divergence: div, saw: saw, probes: ss.expectations + ss.rules,
                                 mapRehearsal: Rehearsal(project: project.name, recipe: "system-map", scenario: id, chip: id, outcomeLabel: "", ghost: false,
                                                         reachesRecipe: recipeRehearsal != nil, refused: [], steps: [], intake: [],
                                                         expected: RehearsalExpectation(source: source, blocks: [], wires: [], avoids: [], outcome: ""),
                                                         actualOutcome: actualText, matches: ss.passed, result: ss.result, findings: broken.map(\.message),
                                                         summary: RehearsalSummary(steps: steps.count, codeMs: 0, mocks: 0, faults: 0, modelSteps: 0, hostedCalls: 0, usd: ss.outcome?.usd ?? 0)))
        replay.probeResults = ss.probes ?? []
        replay.mapRehearsal = replay.asRehearsal(project: project.name, chip: Rehearse.chip(s))
        return replay
    }

    /// The steps as F4's `Rehearsal`, in map ids. Every step is a block on the map canvas, so none is marked `intake`
    /// (the overlay lights only non-intake steps; on the map the intake's steps are blocks too).
    func asRehearsal(project: String, chip: String) -> Rehearsal {
        let rs = steps.map { st in
            RehearsalStep(n: st.n, phase: st.phase == .gate ? .gate : .recipe, block: st.block, name: st.name,
                          tag: st.phase == .gate ? (st.result == "waits" ? "waits" : "person") : Rehearse.tag(mode: st.mode, fault: nil, phase: .recipe),
                          mode: st.mode, decidedBy: st.decidedBy, result: st.result, ms: 0, input: st.input, output: st.output, fault: nil, who: st.who,
                          hops: st.hops,
                          expected: st.expected, diverges: st.diverges)
        }
        var r = mapRehearsal
        r.chip = chip
        r.steps = rs
        r.expected = RehearsalExpectation(source: expectedSource, blocks: expectedBlocks, wires: expectedWires, avoids: [], outcome: expectedOutcome)
        r.divergence = divergence.map { RehearsalDivergence(step: $0.step, block: $0.block, message: $0.message) }
        return r
    }

    /// What the replay canvas shows: both paths (the default), the actual path only (no ghost), or the expected path
    /// lit as if it ran (no divergence).
    public enum Shows: String, CaseIterable, Sendable { case expected, actual, both }

    /// The step model F4's overlay draws for `shows`.
    public func overlay(_ shows: Shows) -> Rehearsal {
        var m = mapRehearsal
        switch shows {
        case .both: return m
        case .actual:
            m.expected = RehearsalExpectation(source: m.expected.source, blocks: [], wires: [], avoids: [], outcome: m.expected.outcome)
            return m
        case .expected:
            let wires = expectedWires
            m.steps = expectedBlocks.enumerated().map { i, b in
                let hops = wires.filter { $0.hasPrefix(b + ">") }.map { w in
                    RehearsalHop(id: w, from: b, to: String(w.dropFirst(b.count + 1)), chip: "expected", value: nil, says: nil, onGraph: true)
                }
                return RehearsalStep(n: i + 1, phase: .recipe, block: b, name: TrialsOverview.blockName(b), tag: "real", mode: "expected", decidedBy: nil,
                                     result: nil, ms: 0, input: "", output: "", fault: nil, who: nil, hops: hops, expected: true, diverges: false)
            }
            m.expected = RehearsalExpectation(source: m.expected.source, blocks: [], wires: [], avoids: [], outcome: m.expected.outcome)
            m.divergence = nil
            return m
        }
    }

    /// Text cut to `n` characters on one line (the "what it saw" quote).
    public static func short(_ s: String, _ n: Int = 160) -> String { Rehearse.short(s, n) }

    static func intakeName(_ block: String, _ step: String?) -> String {
        let label = SystemMap.intakeSteps.first { $0.id == block }?.label
        let s = step ?? block
        if block == "intake.intent_scoring" { return "intent recogniser" }
        return label.map { $0 == s ? $0 : "\($0) · \(s)" } ?? s
    }

    static func saw(_ st: ReplayStep, trace: JSONValue?, intakeAnswer: JSONValue, project: SystemProject) -> ReplaySaw {
        var scores: [ReplaySaw.Score] = []
        var threshold: Double?
        var rule = st.decidedBy.map { "decided by \($0)" } ?? ""
        var text = st.input
        if st.block == "intake.intent_scoring" {
            // The threshold the run used (the intake answer says it), else the project's: controls first, as the engine reads them.
            threshold = intakeAnswer["threshold"]?.double ?? project.controlDefaults["intent_threshold"]?.double ?? project.intentsFile["threshold"]?.double
            let th = threshold ?? 0
            let raw = trace?["output"]?.array ?? []
            scores = raw.compactMap { v in
                guard let i = v["id"]?.string, let sc = v["score"]?.double else { return nil }
                return ReplaySaw.Score(intent: i, score: (sc * 100).rounded() / 100, present: sc >= th)
            }.sorted { $0.score > $1.score }
            if let t = threshold { rule = "an intent is present at a score ≥ \(fmt(t)) (the intake threshold, intake/controls.defaults.yaml)" }
            text = trace?["input"]?.string ?? st.input
        } else if st.phase == .recipe, let r = st.result {
            rule = (st.decidedBy.map { "decided by \($0)" } ?? "") + " · result \(r)"
        }
        return ReplaySaw(step: st.n, block: st.block, name: st.name, text: text, output: st.output, scores: scores, threshold: threshold, rule: rule)
    }

    static func fmt(_ d: Double) -> String { String(format: "%.2f", d) }

    /// The map's blocks and wires on either path (the focused replay canvas); ids stay map ids.
    public func focus(_ g: Graph) -> Graph {
        let keep = Set(expectedBlocks + actualBlocks)
        var out = Graph(settings: g.settings)
        out.blocks = g.blocks.filter { keep.contains($0.id) }
        out.wires = g.wires.filter { keep.contains($0.from.block) && keep.contains($0.to.block) }
        return out
    }

    /// One line for the replay strip: "Diverged at step 3 of 11: the intent recogniser. Everything after it follows from there."
    public var headline: String {
        guard let d = divergence else { return result == "pass" ? "No divergence: every probe held." : "No step explains it: \(broken.first?.message ?? result)" }
        return "Diverged at step \(d.step) of \(d.of): the \(d.name). Everything after it follows from there."
    }
}

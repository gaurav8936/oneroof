import Foundation

// LAB-2522 / LAB-2616 / LAB-2617 · V2 F4 · Rehearse (design reference V2 § 12.1, § 16; Scenarios § 22.12, D50, SCN-H5d).
// One core function turns "this recipe, this scenario" into the step list the Rehearse overlay draws and
// `roof trials rehearse` prints, so the two can never disagree:
//
//   RehearseSession.open(projectRoot:recipe:) → session.rehearse(scenarioId) → Rehearsal
//
// The samples are the project's scenarios that touch the recipe (D50, "Rehearse reads scenarios"), never a list of its
// own. A rehearsal runs the scenario once through `ScenarioRunner` on a fresh in-process emulator (D51: the person's
// emulator and its state file are never touched), with the scenario's faults and the cast answering its gates, then
// maps every trace step to a block id (case steps carry `block_id`, F4a) and every hop to the wire it fired. Stepping
// forward and back is over that recorded run: an all-mock run is deterministic, so replaying it is the same as calling
// the emulator again per step (§ 16 names `/emulator/run?sample=03&step=n`, which the emulator never had).
//
// A recipe with ghost blocks (D33) or an error problem at the Rehearse place (F2's checks, C10 counts ghosts there)
// is refused, with every reason, before anything runs.

// MARK: The step model

/// A wire that fired: the hop the emulator recorded (`{id, from, to, when, says, after_step}`), with its condition chip.
public struct RehearsalHop: Codable, Equatable, Sendable {
    /// The wire id: the hop's own (`guard>mapper`, `review.on_approve`), else `<from>><to>`.
    public var id: String
    public var from: String
    public var to: String
    /// The condition as the canvas chips it (`result ∈ ok · escalate`, `approve`, `always`).
    public var chip: String
    /// The value that made it fire (`escalate`), when the condition reads one.
    public var value: String?
    public var says: String?
    /// The recipe's graph has a wire with this id (a hop to `end` or `finish` after the last stage may not).
    public var onGraph: Bool

    enum CodingKeys: String, CodingKey { case id, from, to, chip, value, says, onGraph = "on_graph" }
}

public struct RehearsalStep: Codable, Equatable, Sendable {
    public enum Phase: String, Codable, Sendable { case intake, recipe, gate }
    /// 1-based.
    public var n: Int
    public var phase: Phase
    /// The block id on the recipe's canvas. The request step is `intake` (the intake is not on a recipe's canvas).
    public var block: String
    public var name: String
    /// How the step was played, as the overlay marks it: real · mock · plug-in · fault · missing · person · waits.
    public var tag: String
    /// The trace's own mode (`real`, `mock`, `plug-in · command`, `no recording`, …).
    public var mode: String
    public var decidedBy: String?
    public var result: String?
    /// Wall time of the step. Volatile (it is measured); `Rehearsal.withoutTimings` zeroes it for comparisons.
    public var ms: Int
    public var input: String
    public var output: String
    /// The fault the scenario put on this block (`timeout`, `malformed`, …).
    public var fault: String?
    /// The person at a gate (`rev-acme-gc-reg`).
    public var who: String?
    /// The wires that fired after this step.
    public var hops: [RehearsalHop]
    /// On the expected path (nil when the scenario expects no path and has no baseline).
    public var expected: Bool?
    /// The first step where the actual run left the expectation: the overlay rings this block red.
    public var diverges: Bool

    enum CodingKeys: String, CodingKey {
        case n, phase, block, name, tag, mode, decidedBy = "decided_by", result, ms, input, output, fault, who, hops, expected, diverges
    }
}

/// What the scenario expects, on this recipe's canvas: ghosted under the actual path.
public struct RehearsalExpectation: Codable, Equatable, Sendable {
    /// `scenario` (its `expect.path`), `baseline` (the accepted outcome's steps and wires) or `none`.
    public var source: String
    /// Expected blocks on this canvas, in order.
    public var blocks: [String]
    /// Expected wire ids on this canvas.
    public var wires: [String]
    public var avoids: [String]
    /// "ends person · gc-reg · escalated · after the people approved".
    public var outcome: String
}

public struct RehearsalDivergence: Codable, Equatable, Sendable {
    public var step: Int
    public var block: String
    public var message: String
}

public struct RehearsalSummary: Codable, Equatable, Sendable {
    public var steps: Int
    /// Milliseconds of real (code) steps. Volatile, like `RehearsalStep.ms`.
    public var codeMs: Int
    public var mocks: Int
    public var faults: Int
    public var modelSteps: Int
    public var hostedCalls: Int
    public var usd: Double

    enum CodingKeys: String, CodingKey { case steps, codeMs = "code_ms", mocks, faults, modelSteps = "model_steps", hostedCalls = "hosted_calls", usd }
}

/// One rehearsal: what the overlay draws and the CLI prints (`--json`).
public struct Rehearsal: Codable, Equatable, Sendable {
    public var format = 1
    public var project: String
    public var recipe: String
    public var recipeVersion: String?
    public var scenario: ScenarioID
    public var title: String?
    /// The sample request the scenario sends (`r01`), when it sends one.
    public var sample: String?
    /// The chip's name (`r01` for a sample's own scenario, else the scenario id) and its expected outcome (`review`).
    public var chip: String
    public var outcomeLabel: String
    /// The scenario is a draft (`ghost: true`, H5d).
    public var ghost: Bool
    /// The run entered this recipe (an intake refusal or a hold for a person never does).
    public var reachesRecipe: Bool
    /// Why Rehearse would not run (ghost blocks, error problems); empty when it ran.
    public var refused: [String]
    public var steps: [RehearsalStep]
    /// The intake's own steps (schema, input gate, intent scoring, allowed?, decision): the detail of step 1.
    public var intake: [RehearsalStep]
    public var expected: RehearsalExpectation
    public var actualOutcome: String
    /// The scenario's expectations, rules and people all held.
    public var matches: Bool
    /// pass · fail · skipped · refused.
    public var result: String
    /// Every expectation, rule or people finding that did not hold, in order.
    public var findings: [String]
    public var divergence: RehearsalDivergence?
    /// The event worth reading first (an escalation, a fault).
    public var notable: String?
    public var summary: RehearsalSummary
    /// LAB-2818: which story a sample id chose when the sample has more than one (nil when named by id, or only one).
    public var picked: String?

    enum CodingKeys: String, CodingKey {
        case format, project, recipe, recipeVersion = "recipe_version", scenario, title, sample, chip, outcomeLabel = "outcome_label", ghost
        case reachesRecipe = "reaches_recipe", refused, steps, intake, expected, actualOutcome = "actual_outcome", matches, result, findings
        case divergence, notable, summary, picked
    }

    /// The same rehearsal with every measured time set to 0, so two runs of one scenario compare equal.
    public var withoutTimings: Rehearsal {
        var r = self
        r.steps = r.steps.map { var s = $0; s.ms = 0; return s }
        r.intake = r.intake.map { var s = $0; s.ms = 0; return s }
        r.summary.codeMs = 0
        return r
    }

    /// The blocks lit after step `cursor` (0-based): every step's block so far, and where its wires led.
    public func litBlocks(through cursor: Int) -> Set<String> {
        var out = Set<String>()
        for s in steps.prefix(max(0, cursor + 1)) {
            if s.phase != .intake { out.insert(s.block) }
            for h in s.hops { out.insert(h.from) }
        }
        // The last step's wires lead somewhere: light the end of the path once the run is over.
        if cursor >= steps.count - 1, let last = steps.last { for h in last.hops { out.insert(h.to) } }
        return out
    }

    /// The wires fired up to step `cursor` (0-based), in order.
    public func firedHops(through cursor: Int) -> [RehearsalHop] { steps.prefix(max(0, cursor + 1)).flatMap(\.hops) }

    /// Canonical JSON: sorted keys, pretty-printed (what `--json` prints).
    public var json: Data {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? e.encode(self)) ?? Data("{}".utf8)
    }

    public static func decode(_ data: Data) throws -> Rehearsal { try JSONDecoder().decode(Rehearsal.self, from: data) }
}

// MARK: The session (one recipe, its scenarios)

public struct RehearseError: Error, LocalizedError, Equatable {
    public var message: String
    public init(_ m: String) { message = m }
    public var errorDescription: String? { message }
}

public struct RehearseSession: Sendable {
    public let project: SystemProject
    /// The recipe id (`docket-change-to-action`).
    public let recipe: String
    /// `recipes/<file>` in the project.
    public let recipeFile: String
    /// The graph Rehearse maps steps onto: the canvas's own when the overlay opens it, else the file's.
    public let graph: Graph
    /// Why Rehearse refuses this recipe (ghost blocks, error problems); empty = it may run.
    public let blockers: [String]
    /// The scenarios that touch this recipe (the chips), by id.
    public let scenarios: [Scenario]
    /// Every scenario in the project (a scenario that does not touch the recipe may still be rehearsed by name).
    public let all: [Scenario]

    public init(project: SystemProject, recipe: String, recipeFile: String, graph: Graph, blockers: [String], all: [Scenario]) {
        self.project = project; self.recipe = recipe; self.recipeFile = recipeFile; self.graph = graph; self.blockers = blockers; self.all = all
        scenarios = Rehearse.touching(recipe, all, project: project)
    }

    /// Loads the project, finds the recipe (`docket-change-to-action`, `recipes/docket-change-to-action.yaml` or its
    /// path), reads its graph (sidecar ghosts included) and runs the canvas checks at the Rehearse place.
    /// `graph` and `ghosts` replace the file's: the overlay passes what the canvas shows, unsaved ghosts included.
    public static func open(projectRoot: String, recipe: String, graph: Graph? = nil, ghosts: [Block]? = nil) throws -> RehearseSession {
        let project: SystemProject
        do { project = try SystemProject.load(projectRoot) } catch {
            throw RehearseError("no system project at \(projectRoot): " + ((error as? LocalizedError)?.errorDescription ?? "\(error)"))
        }
        guard let rel = Rehearse.recipeFile(recipe, in: project) else {
            let known = project.recipes.compactMap { $0["recipe"]?.string ?? $0["id"]?.string }.sorted()
            throw RehearseError("no recipe \(recipe) in \(project.name) (recipes: \(known.joined(separator: ", ")))")
        }
        var g: Graph, layoutGhosts: [Block]
        if let graph { g = graph; layoutGhosts = ghosts ?? [] } else {
            do {
                let (fg, fl) = try RecipeCodec().load(URL(fileURLWithPath: (project.root as NSString).appendingPathComponent(rel)))
                g = fg; layoutGhosts = fl.ghosts
            } catch { throw RehearseError("\(rel) does not read as a recipe graph: " + ((error as? LocalizedError)?.errorDescription ?? "\(error)")) }
        }
        let id = project.files[rel]?["recipe"]?.string ?? project.files[rel]?["id"]?.string ?? SystemProject.stem(rel)
        let ctx = CheckContext.load(project: project.root, place: .rehearse)
        let blockers = Rehearse.blockers(g, ghosts: layoutGhosts, context: ctx)
        return RehearseSession(project: project, recipe: id, recipeFile: rel, graph: g, blockers: blockers, all: ScenarioCodec.load(project).scenarios)
    }

    /// A scenario by id, or by the sample it sends (`r01` → the sample's own scenario, the one that extends nothing).
    public func scenario(_ key: String) -> Scenario? { pick(key)?.scenario }

    /// LAB-2818 · The scenario a key names, and, when a sample id had more than one story to choose from, which one was
    /// chosen and why. By sample the order is: a story that is not a fault story (tagged `fault` or injecting `faults:`)
    /// before one that is, then the sample's own story (it extends nothing, its source is the sample) before a variant,
    /// then file order. It picked the first story on the sample, even a fault story (renewals r02 → price-code-fails).
    public func pick(_ key: String) -> (scenario: Scenario, note: String?)? {
        if let s = all.first(where: { $0.id == key }) { return (s, nil) }
        let bySample = all.filter { if case .sample(let id, _)? = $0.request { return id == key } else { return false } }
        guard !bySample.isEmpty else { return nil }
        func rank(_ s: Scenario) -> Int {
            (Rehearse.isFault(s) ? 4 : 0) + (s.extends == nil ? 0 : 2) + (s.traces?.source?.kind == "sample" ? 0 : 1)
        }
        let best = bySample.enumerated().min { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }!.element
        guard bySample.count > 1 else { return (best, nil) }
        let others = bySample.filter { $0.id != best.id }.map { $0.id + (Rehearse.isFault($0) ? " (fault)" : "") }
        let why = Rehearse.isFault(best) ? "every story on it is a fault story" : "the non-fault story"
        return (best, "sample \(key) → \(best.id), \(why); also on \(key): " + others.joined(separator: ", "))
    }

    /// THE core function: rehearse one scenario on this recipe.
    public func rehearse(_ key: String) throws -> Rehearsal {
        guard let (s, note) = pick(key) else {
            throw RehearseError("no scenario or sample \(key) in \(project.name) (touching \(recipe): \(scenarios.map(\.id).joined(separator: ", ")))")
        }
        var r = Rehearse.rehearse(s, session: self)
        r.picked = note
        return r
    }
}

// MARK: Building a rehearsal

public enum Rehearse {
    /// A fault story: tagged `fault`, or it injects faults (as `Efficacy.isFaultStory` reads a file).
    public static func isFault(_ s: Scenario) -> Bool {
        (s.tags ?? []).contains("fault") || !(s.extra["faults"]?.array ?? []).isEmpty
    }

    /// A recipe's file in the project: by id, file stem, or relative / absolute path.
    public static func recipeFile(_ key: String, in p: SystemProject) -> String? {
        let recipes = p.files.keys.filter { $0.hasPrefix("recipes/") && !$0.dropFirst(8).contains("/") }.sorted()
        var k = key
        if k.hasPrefix(p.root + "/") { k = String(k.dropFirst(p.root.count + 1)) }
        if recipes.contains(k) { return k }
        return recipes.first { p.files[$0]?["recipe"]?.string == key || p.files[$0]?["id"]?.string == key }
            ?? recipes.first { SystemProject.stem($0) == key }
    }

    /// The scenarios that touch a recipe (D50): the recipe their outcome expects, else the one their accepted baseline
    /// ran (a scenario that `extends` another replaces the parent's whole outcome, so `r01-matcher-times-out` names
    /// none of its own).
    public static func touching(_ recipe: String, _ all: [Scenario], project: SystemProject) -> [Scenario] {
        all.filter { s in
            if case .some(.some(let r)) = s.expect.outcome?.recipe { return r == recipe }
            if case .some(.none) = s.expect.outcome?.recipe { return false }
            if let b = try? Baselines.load(project, s.id), let r = b.outcome.recipe { return r == recipe }
            return false
        }.sorted { $0.id < $1.id }
    }

    /// Why Rehearse refuses a graph: every ghost block (D33), then every error problem at the Rehearse place.
    public static func blockers(_ g: Graph, ghosts: [Block] = [], context: CheckContext) -> [String] {
        var out: [String] = []
        var seen = Set<String>()
        for b in g.ghosts + ghosts where seen.insert(b.id).inserted {
            out.append("ghost block \(b.label): fill the slot or delete it before rehearsing (D33)")
        }
        var ctx = context
        ctx.place = .rehearse
        var g2 = g
        for b in ghosts where !g2.ghosts.contains(where: { $0.id == b.id }) { g2.ghosts.append(b) }
        for p in CanvasChecks.run(g2, ctx) where p.severity == .error {
            // C10 repeats a ghost as "not reachable"; the ghost line above already says it.
            if p.check == "C10", !Set(p.blocks).isDisjoint(with: seen) { continue }
            out.append("\(p.check): \(p.message)")
        }
        return out
    }

    /// The chip's name: the sample id for a sample's own scenario, else the scenario id.
    public static func chip(_ s: Scenario) -> String {
        if s.extends == nil, s.traces?.source?.kind == "sample", case .sample(let id, _)? = s.request { return id }
        return s.id
    }

    /// The chip's outcome, from what the scenario expects (§ 12.1: routed / person / refused / review).
    public static func outcomeLabel(_ o: OutcomeExpect?) -> String {
        guard let o else { return "?" }
        if o.decision == "refuse" || o.ends == .refusal { return "refused" }
        if o.decision == "person" { return "person" }
        if o.ends == .finish { return "finished" }
        // "→ review" is a route that ends escalated to a reviewer (the design's sample 03); a plain route is "→ routed".
        if o.decision == "route" { return o.review?.escalated == true ? "review" : "routed" }
        return o.ends?.rawValue ?? "?"
    }

    static func short(_ s: String, _ n: Int = 160) -> String {
        let one = s.replacingOccurrences(of: "\n", with: " ")
        return one.count > n ? String(one.prefix(n - 1)) + "…" : one
    }

    static func text(_ v: JSONValue?) -> String {
        guard let v, v != .null else { return "" }
        if let s = v.string { return short(s) }
        return short(v.text)
    }

    /// `result ∈ ok · escalate` from a hop's `when`.
    static func chip(_ when: JSONValue?) -> String {
        guard let w = when, case .object(let o) = w, !o.isEmpty else { return "always" }
        if let a = o["gate_answer"]?.string { return a }
        let c = TransitionCondition.from(w)
        if let out = c.output {
            if let e = c.equals { return "\(out) = \(e)" }
            if let i = c.in { return i.count == 1 ? "\(out) = \(i[0])" : "\(out) ∈ \(i.joined(separator: " · "))" }
            if let n = c.notIn { return "\(out) ∉ \(n.joined(separator: " · "))" }
            if let x = c.atLeast { return "\(out) ≥ \(x.formatted())" }
            if let x = c.atMost { return "\(out) ≤ \(x.formatted())" }
            if c.present == true { return out }
            if c.present == false { return "no \(out)" }
        }
        if let v = c.verdict { return "verdict = \(v)" }
        if c.roundsLeft == true { return "rounds left" }
        if c.budgetLeft == false { return "over budget" }
        return w.text
    }

    static func tag(mode: String, fault: String?, phase: RehearsalStep.Phase) -> String {
        if fault != nil { return "fault" }
        if mode == "real" { return "real" }
        if mode == "mock" { return "mock" }
        if mode.hasPrefix("plug-in") { return "plug-in" }
        if mode == "no recording" || mode == "missing" { return "missing" }
        return mode
    }

    /// One scenario on the session's recipe. Trials T1 (Failure replayed): `stored` is a run read back from a stored
    /// trial run; the steps are built from it and nothing runs again.
    public static func rehearse(_ scenario: Scenario, session: RehearseSession, run stored: ScenarioRun? = nil) -> Rehearsal {
        let g = session.graph, project = session.project
        let ghostScenario = scenario.extra["ghost"]?.bool == true
        var s = scenario
        s.extra["ghost"] = nil   // a draft rehearses; only the suite skips it
        var sample: String?
        if case .sample(let id, _)? = s.request { sample = id }
        var r = Rehearsal(project: project.name, recipe: session.recipe, recipeVersion: g.settings["version"]?.string, scenario: s.id, title: s.title,
                          sample: sample, chip: chip(s), outcomeLabel: outcomeLabel(s.expect.outcome), ghost: ghostScenario, reachesRecipe: false,
                          refused: session.blockers, steps: [], intake: [],
                          expected: RehearsalExpectation(source: "none", blocks: [], wires: [], avoids: [], outcome: expectedText(s.expect.outcome)),
                          actualOutcome: "", matches: false, result: "refused", findings: [], divergence: nil, notable: nil,
                          summary: RehearsalSummary(steps: 0, codeMs: 0, mocks: 0, faults: 0, modelSteps: 0, hostedCalls: 0, usd: 0))
        r.expected = expectation(s, graph: g, project: project)
        guard session.blockers.isEmpty else { return r }

        let run = stored ?? ScenarioRunner(project: project, mode: .mock, parallel: false).run(s)
        r.result = run.result.label
        if case .skipped(let why) = run.result { r.findings = [why]; return r }
        r.findings = (run.expectations + run.rules).filter { !$0.ok }.map { $0.id.hasPrefix("R") && $0.id.count <= 3 ? "\($0.id) \($0.message)" : $0.message }
        r.matches = run.result == .pass
        guard let e = run.evidence else { return r }
        let outcome = run.outcome ?? NormalisedOutcome(e)
        r.actualOutcome = actualText(outcome)
        r.reachesRecipe = !e.caseSteps.isEmpty

        let faults: [(at: String, kind: String)] = (s.extra["faults"]?.array ?? []).compactMap { f in
            guard let at = f["at"]?.string, let k = f["kind"]?.string else { return nil }
            return (at, k)
        }
        func faultAt(_ block: String, _ role: String?) -> String? { faults.first { $0.at == block || $0.at == role }?.kind }
        let finalCase = e.finalCase
        let runState = finalCase["path"]?["state"]
        // Trials T0h: a gate's timeout and deputy hops are clock events on the gate, not wires: shown as gate steps below.
        let allHops = e.hops.filter { $0["when"]?["timeout"] == nil }

        func hop(_ h: JSONValue, fromStep: RehearsalStep?) -> RehearsalHop {
            let from = h["from"]?.string ?? "?", to = h["to"]?.string ?? "?"
            let id = h["id"]?.string ?? "\(from)>\(to)"
            let w = h["when"]
            var value: String?
            if let a = w?["gate_answer"]?.string { value = a }
            else if let out = w?["output"]?.string {
                value = runState?["\(from).\(out)"]?.string ?? (out == "result" ? fromStep?.result : nil)
            }
            return RehearsalHop(id: id, from: from, to: to, chip: g.wire(id)?.when?.chip ?? chip(w), value: value, says: h["says"]?.string,
                                onGraph: g.wire(id) != nil)
        }

        // 1. The request: the intake's decision, its steps kept as detail.
        r.intake = e.intakeSteps.enumerated().map { i, t in
            let mode = t["mode"]?.string ?? "real"
            return RehearsalStep(n: i + 1, phase: .intake, block: t["block_id"]?.string ?? "intake.\(t["step"]?.string ?? "\(i)")",
                                 name: t["step"]?.string ?? "step \(i + 1)", tag: tag(mode: mode, fault: nil, phase: .intake), mode: mode,
                                 decidedBy: t["decided_by"]?.string, result: t["output"]?["decision"]?.string, ms: Int(t["ms"]?.double ?? 0),
                                 input: text(t["input"]), output: text(t["output"]), fault: nil, who: nil, hops: [], expected: nil, diverges: false)
        }
        let body = ScenarioRunner.requestBody(s.request, project: project).body
        var steps: [RehearsalStep] = [RehearsalStep(
            n: 1, phase: .intake, block: "intake", name: "request", tag: "real", mode: "real", decidedBy: "code", result: e.intake["decision"]?.string,
            ms: r.intake.reduce(0) { $0 + $1.ms }, input: short(body?["text"]?.string ?? body?["subject"]?.string ?? text(body)),
            output: short(e.intake["reason"]?.string ?? [e.intake["decision"]?.string, e.intake["recipe"]?.string].compactMap { $0 }.joined(separator: " → ")),
            fault: nil, who: nil, hops: [], expected: nil, diverges: false)]

        // 2. The recipe's steps, each with the wires that fired after it.
        let before = e.caseSteps
        let after = finalCase["steps"]?.array ?? before
        func caseStep(_ c: JSONValue, index: Int) -> RehearsalStep {
            let block = c["block_id"]?.string ?? c["role"]?.string ?? "?"
            let mode = c["mode"]?.string ?? "real"
            let f = faultAt(block, c["role"]?.string)
            var st = RehearsalStep(n: 0, phase: .recipe, block: block, name: (c["role"]?.string ?? block).replacingOccurrences(of: "_", with: " "),
                                   tag: tag(mode: mode, fault: f, phase: .recipe), mode: mode, decidedBy: c["decided_by"]?.string,
                                   result: c["result"]?.string, ms: Int(c["ms"]?.double ?? 0), input: text(c["input"]),
                                   output: short(c["output_summary"]?.string ?? text(c["output"])), fault: f, who: nil, hops: [], expected: nil, diverges: false)
            st.hops = allHops.filter { Int($0["after_step"]?.double ?? -1) == index + 1 && $0["when"]?["gate_answer"] == nil }.map { hop($0, fromStep: st) }
            return st
        }
        for (i, c) in before.enumerated() { steps.append(caseStep(c, index: i)) }
        // Hops recorded before any step (a walk that stopped at once) belong to the request.
        steps[0].hops = allHops.filter { Int($0["after_step"]?.double ?? -1) == 0 && $0["when"]?["gate_answer"] == nil }.map { hop($0, fromStep: nil) }

        // 3. The gate: where the case waits, then each person's answer (the scenario's people, else the cast).
        if let gate = e.caseValue["path"]?["at"]?.string {
            let rv = e.caseValue["review"]
            let who = rv?["reviewer_id"]?.string
            let line = [rv?["reviewer"]?.string.map { "waits with \($0)" } ?? who.map { "waits with \($0)" },
                        rv?["queue"]?.string.map { "queue \($0)" }, rv?["escalated"]?.bool == true ? "escalated" : nil].compactMap { $0 }.joined(separator: " · ")
            steps.append(RehearsalStep(n: 0, phase: .gate, block: gate, name: "\(gate.replacingOccurrences(of: "_", with: " ")) waits", tag: "waits", mode: "person",
                                       decidedBy: nil, result: "waits", ms: 0, input: text(e.caseValue["review"]?["reason"]), output: line,
                                       fault: nil, who: who, hops: [], expected: nil, diverges: false))
            var answerHops = allHops.filter { $0["when"]?["gate_answer"] != nil }
            // The people and the clock in the order they happened: each reminder, deputy or timeout on the virtual clock
            // is a gate step of its own (`+72h · reminded …`); each answer comes with its gate-answer wire.
            var order: [JSONValue] = []
            var answersLeft = e.answers[...]
            for ev in e.clock {
                if ev["event"]?.string == "answer" { if let a = answersLeft.popFirst() { order.append(a) } }
                else { order.append(.object(["clock": ev])) }
            }
            order += answersLeft
            for a in order {
                if let ev = a["clock"] {
                    let g3 = ev["gate"]?.string ?? gate
                    steps.append(RehearsalStep(n: 0, phase: .gate, block: g3, name: NormalisedOutcome.clockLine(ev), tag: "clock", mode: "person",
                                               decidedBy: "clock", result: ev["event"]?.string, ms: 0, input: "at \(g3)", output: "", fault: nil,
                                               who: ev["who"]?.string, hops: [], expected: nil, diverges: false))
                    continue
                }
                let g2 = a["gate"]?.string ?? gate, who = a["who"]?.string, ans = a["answer"]?.string
                var st = RehearsalStep(n: 0, phase: .gate, block: g2, name: "\(who ?? "a person") \(ans ?? "answers")", tag: "person", mode: "person",
                                       decidedBy: "person", result: ans, ms: 0, input: "at \(g2)", output: "", fault: nil, who: who, hops: [],
                                       expected: nil, diverges: false)
                if let i = answerHops.firstIndex(where: { $0["from"]?.string == g2 && $0["when"]?["gate_answer"]?.string == ans }) {
                    st.hops = [hop(answerHops.remove(at: i), fromStep: st)]
                    st.output = st.hops[0].says ?? "→ \(st.hops[0].to)"
                }
                steps.append(st)
            }
            // Stages after the gate (none in Acme yet), with their own wires.
            for (i, c) in after.enumerated() where i >= before.count { steps.append(caseStep(c, index: i)) }
            if let ap = e.afterPeople, let state = ap["state"]?.string, var last = steps.last {
                last.output = last.output.isEmpty ? "state \(state)" : last.output + " · state \(state)"
                steps[steps.count - 1] = last
            }
        }
        for i in steps.indices { steps[i].n = i + 1 }

        // 4. Expected vs actual.
        let x = r.expected
        if x.source != "none" {
            let exBlocks = Set(x.blocks), exWires = Set(x.wires)
            for i in steps.indices {
                switch steps[i].phase {
                case .intake: steps[i].expected = true
                case .recipe: steps[i].expected = exBlocks.contains(steps[i].block)
                case .gate: steps[i].expected = exBlocks.contains(steps[i].block) || steps[i].hops.contains { exWires.contains($0.id) }
                                || exWires.contains { $0.hasPrefix(steps[i].block + ".") } || x.wires.contains { g.wire($0)?.to.block == steps[i].block }
                }
            }
        }
        r.divergence = divergence(steps, expected: x, scenario: s, run: run, graph: g)
        if let d = r.divergence { steps[d.step - 1].diverges = true }
        r.steps = steps

        r.notable = steps.first { $0.tag == "fault" }.map { "\($0.name): \($0.fault!) fault — \($0.output)" }
            ?? steps.first { $0.phase == .recipe && $0.result == "escalate" }.map { "\($0.name) escalated: \($0.output)" }
            ?? steps.first { $0.tag == "missing" }.map { "\($0.name): \($0.output)" }
        r.summary = RehearsalSummary(steps: steps.count, codeMs: steps.filter { $0.tag == "real" }.reduce(0) { $0 + $1.ms },
                                     mocks: steps.filter { $0.tag == "mock" }.count, faults: steps.filter { $0.tag == "fault" }.count,
                                     modelSteps: e.modelSteps, hostedCalls: e.hostedCalls, usd: (e.usd * 1_000_000).rounded() / 1_000_000)
        return r
    }

    /// The expected path on this canvas: the scenario's `expect.path`, else its accepted baseline's steps and wires.
    static func expectation(_ s: Scenario, graph g: Graph, project: SystemProject) -> RehearsalExpectation {
        let ids = Set(g.blocks.map(\.id))
        let text = expectedText(s.expect.outcome)
        if let pv = s.expect.extra["path"], pv != .null, let p = try? PathExpect.from(pv) {
            var blocks: [String] = []
            for b in p.passes + p.steps.map(\.block) where ids.contains(b) && !blocks.contains(b) { blocks.append(b) }
            var wires: [String] = []
            for w in p.wires {
                let found: [String]
                if let id = w.id { found = g.wire(id) != nil ? [id] : [] }
                else {
                    found = g.wires.filter { $0.from.block == w.from && $0.to.block == w.to }.map(\.id)
                }
                for f in found where !wires.contains(f) { wires.append(f) }
            }
            // A wire's ends are expected blocks too (the gate after `router>review`).
            for w in wires { if let gw = g.wire(w) { for b in [gw.from.block, gw.to.block] where ids.contains(b) && !blocks.contains(b) { blocks.append(b) } } }
            return RehearsalExpectation(source: "scenario", blocks: blocks, wires: wires, avoids: p.avoids, outcome: text)
        }
        if let b = try? Baselines.load(project, s.id) {
            let blocks = b.outcome.steps.map(\.block).filter { ids.contains($0) }
            let wires = (b.outcome.wires ?? []).filter { g.wire($0) != nil }
            return RehearsalExpectation(source: "baseline", blocks: blocks, wires: wires, avoids: [], outcome: text)
        }
        return RehearsalExpectation(source: "none", blocks: [], wires: [], avoids: [], outcome: text)
    }

    /// The first step where the run left the expectation, with the first finding that did not hold.
    static func divergence(_ steps: [RehearsalStep], expected x: RehearsalExpectation, scenario s: Scenario, run: ScenarioRun, graph g: Graph) -> RehearsalDivergence? {
        let failed = (run.expectations + run.rules).filter { !$0.ok }
        guard !failed.isEmpty else { return nil }
        var candidates: [(Int, String)] = []
        let path = s.expect.extra["path"].flatMap { try? PathExpect.from($0) }
        // A block the scenario says it must never reach.
        if let i = steps.firstIndex(where: { $0.phase != .intake && x.avoids.contains($0.block) }) {
            candidates.append((i, "reached \(steps[i].block), which the scenario says it must avoid"))
        }
        // A named step that did something else.
        for (block, want) in path?.steps ?? [] {
            guard let i = steps.lastIndex(where: { $0.block == block && $0.phase == .recipe }) else { continue }
            let st = steps[i]
            if let r = want.result, r != (st.result ?? "") { candidates.append((i, "\(block) answered \(st.result ?? "nothing"), expected \(r)")) }
            else if let m = want.mode, m != st.mode { candidates.append((i, "\(block) ran \(st.mode), expected \(m)")) }
            else if let d = want.decidedBy, d != (st.decidedBy ?? "") { candidates.append((i, "\(block) was decided by \(st.decidedBy ?? "nobody"), expected \(d)")) }
        }
        // An expected wire that did not fire: where its `from` block ran, the path turned there.
        let fired = Set(steps.flatMap(\.hops).map(\.id))
        for w in x.wires where !fired.contains(w) {
            if let from = g.wire(w)?.from.block, let i = steps.lastIndex(where: { $0.block == from }) {
                candidates.append((i, "wire \(w) did not fire after \(from)"))
            }
        }
        // Baseline: the first step that differs from the accepted path.
        if x.source == "baseline" {
            let actual = steps.filter { $0.phase == .recipe }
            for (k, st) in actual.enumerated() where k >= x.blocks.count || x.blocks[k] != st.block {
                candidates.append((st.n - 1, "\(st.block) ran where the accepted path " + (k < x.blocks.count ? "ran \(x.blocks[k])" : "had ended")))
                break
            }
        }
        if let best = candidates.min(by: { $0.0 < $1.0 }) {
            return RehearsalDivergence(step: best.0 + 1, block: steps[best.0].block, message: best.1 + " · " + failed[0].message)
        }
        // Nothing on the path explains it (an outcome or a rule): the block where the run ended.
        let last = steps.lastIndex { $0.phase != .intake } ?? 0
        return RehearsalDivergence(step: last + 1, block: steps[last].block, message: failed[0].message)
    }

    static func expectedText(_ o: OutcomeExpect?) -> String {
        guard let o else { return "nothing written" }
        var parts: [String] = []
        if let d = o.decision { parts.append(d) }
        if let e = o.ends { parts.append("ends \(e.rawValue)") }
        if let st = o.state { parts.append(st) }
        if let q = o.review?.queue { parts.append(q) }
        if let w = o.review?.reviewer { parts.append(w) }
        if o.review?.escalated == true { parts.append("escalated") }
        if let ap = o.extra["after_people"]?["state"]?.string { parts.append("then \(ap)") }
        return parts.isEmpty ? "nothing written" : parts.joined(separator: " · ")
    }

    static func actualText(_ o: NormalisedOutcome) -> String {
        var parts: [String] = []
        if let d = o.decision { parts.append(d) }
        if let e = o.end { parts.append("ends \(e)") }
        if let st = o.state { parts.append(st) }
        if let q = o.review?.queue { parts.append(q) }
        if let w = o.review?.reviewer { parts.append(w) }
        if o.review?.escalated == true { parts.append("escalated") }
        if let ap = o.afterPeople?.state { parts.append("then \(ap)") }
        return parts.joined(separator: " · ")
    }
}

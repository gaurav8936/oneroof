import Foundation

// LAB-2563 · Trials T5c · Coverage of the system, not the code (design 08_trials § 5.9, § 14; D83). What no scenario
// exercises, counted on the system graph and read from stored runs (the latest run of each trial set, newest evidence
// per scenario), never from a new run:
//
//   blocks        a block of the F7 system map is covered when a scenario's trace passes through it
//   wires         a map wire is covered when a trace crosses it
//   intents       an intent is covered when one scenario routes to it (present) and one near miss does not (scored by
//                 the recogniser, not present)
//   gate answers  each declared answer at each recipe's gate is given in at least one scenario
//   cast rules    each rule in `trials/cast.yaml` matches in at least one scenario (the Cast page's count, T2g)
//   fault kinds   each fault kind is injected at least once
//
// Gaps are ranked by risk: paths into writes or people first; then paths only a failure takes (error outputs, drift,
// reject, escalate, a timeout); then the rest. Each gap carries a one-line drafted scenario (`GapDraftPlan`), which
// `CoverageDraft` writes as a ghost through the F4 draft path. Coverage is evidence, never a bar: nothing here passes,
// fails or holds anything.

public enum CoverageKind: String, CaseIterable, Sendable, Identifiable {
    case blocks, wires, intents, gateAnswers = "gate_answers", castRules = "cast_rules", faultKinds = "fault_kinds"
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .blocks: return "Blocks"
        case .wires: return "Wires"
        case .intents: return "Intents"
        case .gateAnswers: return "Gate answers"
        case .castRules: return "Cast rules"
        case .faultKinds: return "Fault kinds"
        }
    }
    /// The order gaps of the same risk are listed in.
    var order: Int { [.gateAnswers, .castRules, .blocks, .wires, .faultKinds, .intents].firstIndex(of: self) ?? 9 }
}

/// One thing coverage counts.
public struct CoverageItem: Equatable, Sendable, Identifiable {
    public var kind: CoverageKind
    /// `docket-change-to-action/matcher`, `docket-change-to-action/review:reject`, `rev-acme-gc-reg#1`, `timeout`.
    public var id: String
    public var label: String
    /// Scenarios that exercise it.
    public var scenarios: [ScenarioID]
    public var covered: Bool
    /// Why it is (not) covered, in words: "routed by r03 · no near miss".
    public var detail: String
}

public struct CoverageCounter: Equatable, Sendable, Identifiable {
    public var kind: CoverageKind
    public var id: String { kind.rawValue }
    public var items: [CoverageItem]
    public var covered: Int { items.filter(\.covered).count }
    public var total: Int { items.count }
    public var fraction: Double { total == 0 ? 1 : Double(covered) / Double(total) }
    /// `21/24`.
    public var text: String { "\(covered)/\(total)" }
    public var gaps: [CoverageItem] { items.filter { !$0.covered } }
}

/// One map block's heat: how many scenarios cross it, how many of them passed.
public struct BlockCoverage: Equatable, Sendable {
    public var block: String
    public var scenarios: [ScenarioID]
    public var passed: Int
    public var count: Int { scenarios.count }
    /// 0 never exercised (red); 1 a few; 2 several; 3 most (dark green), relative to the busiest block.
    public var level: Int
}

/// How a gap would be drafted: a scenario that starts from `base` and changes what it takes to reach the gap.
public struct GapDraftPlan: Equatable, Sendable {
    public var base: ScenarioID
    /// The `people:` the draft runs with (nil: the base's).
    public var people: [JSONValue]?
    /// The `faults:` the draft injects (nil: none).
    public var faults: [JSONValue]?
    /// `controls:` overrides (a raised threshold makes a near miss).
    public var controls: [String: JSONValue]?
    /// Another sample request (nil: the base's request).
    public var sample: String?
    /// The draft leaves `people:` out, so the cast answers by its own rules (a cast-rule gap whose rule matches the
    /// base's case).
    public var useCast: Bool = false
    /// The plan is expected to reach the gap (false: the draft starts nearby and says what to change).
    public var reaches: Bool
    /// "S-01 with General Counsel answering reject at review".
    public var line: String
}

/// A gap worth a scenario.
public struct CoverageGap: Equatable, Sendable, Identifiable {
    public var item: CoverageItem
    public var id: String { item.kind.rawValue + ":" + item.id }
    /// 1 into writes or people · 2 a path only failure takes · 3 the rest.
    public var tier: Int
    /// "a gate answer · 0 scenarios".
    public var why: String
    public var plan: GapDraftPlan?
    public var tierText: String {
        switch tier { case 1: return "into writes or people"; case 2: return "a path only failure takes"; default: return "the rest" }
    }
    /// "Draft: S-01 with General Counsel answering reject at review".
    public var draftLine: String { plan.map { "Draft: " + $0.line } ?? "No scenario reaches nearby to start a draft from" }
}

public struct CoverageReport: Equatable, Sendable {
    public static let question = "What does no scenario exercise?"
    /// The stored runs it was read from (the latest of each trial set), newest first.
    public var runs: [Int]
    public var sets: [String]
    /// Scenarios whose evidence was counted (ran, not skipped).
    public var scenarios: [ScenarioID]
    public var counters: [CoverageCounter]
    /// Map block id → heat.
    public var heat: [String: BlockCoverage]
    public var gaps: [CoverageGap]

    public func counter(_ k: CoverageKind) -> CoverageCounter { counters.first { $0.kind == k }! }
    /// "87% of wires".
    public var wiresLine: String { "\(Efficacy.pct(counter(.wires).fraction)) of wires" }
    /// The bar under the page: "4 gaps · the riskiest: …".
    public var footLine: String {
        guard let g = gaps.first else { return "No gaps: every block, wire, intent, gate answer, cast rule and fault kind is exercised." }
        return "\(gaps.count) gap\(gaps.count == 1 ? "" : "s") · the riskiest: \(g.item.label), \(g.tierText)"
    }
    public var subtitle: String {
        "\(scenarios.count) scenario\(scenarios.count == 1 ? "" : "s") across " + (sets.isEmpty ? "no runs" : sets.map { $0 == "all" ? "all" : $0 }.joined(separator: ", "))
            + " · run\(runs.count == 1 ? "" : "s") " + runs.map { "#\($0)" }.joined(separator: ", ")
    }
}

public enum Coverage {
    // MARK: Which runs

    /// The latest stored run of each trial set, newest first (`except`: a set the caller already holds).
    /// Trials T3g (LAB-2716): `listed` is the store's run list when the caller has it already (the Trials place does),
    /// so it is not read a second time.
    public static func latestPerSet(_ store: RunStore, limit: Int = 40, except: String? = nil, listed: [StoredRunSummary]? = nil) -> [StoredRun] {
        var seen = Set<String>(except.map { [$0] } ?? []), out: [StoredRun] = []
        for s in listed.map({ Array($0.prefix(limit)) }) ?? store.list(limit: limit) where seen.insert(s.set).inserted {
            if let r = try? store.load(s.number) { out.append(r) }
        }
        return out
    }

    // MARK: A scenario's path on the map

    /// The map blocks and wires one scenario's trace crossed (map ids). Intake steps, then where intake sent it, then
    /// the recipe's steps and every wire that fired (gate answers included), with both ends of each wire.
    public static func path(_ s: StoredScenario, map: SystemMap, graph: Graph) -> (blocks: Set<String>, wires: Set<String>) {
        guard let ev = s.evidence?.evidence else { return ([], []) }
        let wireIds = Set(graph.wires.map(\.id)), blockIds = Set(graph.blocks.map(\.id))
        var blocks = Set<String>(), wires = Set<String>()
        func addWire(_ id: String) {
            guard wireIds.contains(id), let w = graph.wire(id) else { return }
            wires.insert(id); blocks.insert(w.from.block); blocks.insert(w.to.block)
        }
        let intake = ev.intakeSteps.compactMap { $0["block_id"]?.string }.filter { blockIds.contains($0) }
        blocks.formUnion(intake)
        for (a, b) in zip(intake, intake.dropFirst()) { addWire("\(a)>\(b)") }
        let last = intake.last ?? "intake.decision"
        switch ev.intake["decision"]?.string {
        case "refuse": addWire("\(last)>\(SystemMap.refused)"); blocks.insert(SystemMap.refused)
        case "person": addWire("\(last)>\(SystemMap.person)"); blocks.insert(SystemMap.person)
        case "route":
            guard let r = ev.intake["recipe"]?.string, let rr = map.recipe(r) else { break }
            if let e = RuntimeCaseSource.entry(rr.graph) { addWire("\(last)>\(SystemMap.id(recipe: r, block: e))") }
            for st in ev.caseSteps {
                guard let b = st["block_id"]?.string ?? st["role"]?.string else { continue }
                let id = SystemMap.mapId(traceBlock: b, recipe: r)
                if blockIds.contains(id) { blocks.insert(id) }
            }
            for h in ev.hops {
                let hid = h["id"]?.string ?? "\(h["from"]?.string ?? "?")>\(h["to"]?.string ?? "?")"
                addWire(SystemMap.id(recipe: r, block: hid))
                for end in [h["from"]?.string, h["to"]?.string].compactMap({ $0 }) {
                    let id = SystemMap.mapId(traceBlock: end, recipe: r)
                    if blockIds.contains(id) { blocks.insert(id) }
                }
            }
        default: break
        }
        return (blocks, wires)
    }

    // MARK: Building

    /// Coverage over `runs` (newest first; each scenario counted once, from the newest run that ran it).
    public static func build(project: SystemProject, map: SystemMap?, runs: [StoredRun], scenarios: [Scenario],
                             cast: CastDocument? = nil, gates: [CastGate]? = nil, names: ((String) -> String)? = nil) -> CoverageReport {
        let files = Dictionary(scenarios.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var seen = Set<ScenarioID>()
        var counted: [StoredScenario] = []
        for r in runs { for s in r.scenarios where s.result != "skipped" && s.evidence != nil && seen.insert(s.id).inserted { counted.append(s) } }
        counted.sort { $0.id < $1.id }
        let name = names ?? { $0 }
        let graph = map?.graph() ?? Graph(settings: [:])
        var paths: [ScenarioID: (blocks: Set<String>, wires: Set<String>)] = [:]
        if let m = map { for s in counted { paths[s.id] = path(s, map: m, graph: graph) } }
        func label(_ s: ScenarioID) -> String { files[s]?.extra["code"]?.string ?? s }

        // Blocks and wires.
        var blockItems: [CoverageItem] = [], wireItems: [CoverageItem] = [], heat: [String: BlockCoverage] = [:]
        for b in graph.blocks {
            let by = counted.filter { paths[$0.id]?.blocks.contains(b.id) ?? false }.map(\.id)
            blockItems.append(CoverageItem(kind: .blocks, id: b.id, label: blockLabel(b, graph: graph), scenarios: by, covered: !by.isEmpty,
                                           detail: by.isEmpty ? "a block · 0 scenarios" : "a block · \(by.count) scenario\(by.count == 1 ? "" : "s")"))
            heat[b.id] = BlockCoverage(block: b.id, scenarios: by, passed: counted.filter { by.contains($0.id) && $0.passed }.count, level: 0)
        }
        let busiest = heat.values.map(\.count).max() ?? 0
        for k in heat.keys {
            let n = heat[k]!.count
            heat[k]!.level = n == 0 ? 0 : busiest <= 1 ? 3 : n * 3 >= busiest * 2 ? 3 : n * 3 >= busiest ? 2 : 1
        }
        for w in graph.wires {
            let by = counted.filter { paths[$0.id]?.wires.contains(w.id) ?? false }.map(\.id)
            wireItems.append(CoverageItem(kind: .wires, id: w.id, label: wireLabel(w, graph: graph), scenarios: by, covered: !by.isEmpty,
                                          detail: by.isEmpty ? "a wire · 0 scenarios" : "a wire · \(by.count) scenario\(by.count == 1 ? "" : "s")"))
        }

        // Intents: one scenario routes to it, and one near miss does not. Trials T0m: every request of a multi-request
        // story counts (its follow-ups went through the same intake).
        var intentItems: [CoverageItem] = []
        for i in project.intents.compactMap({ $0["id"]?.string }) {
            let routes = counted.filter { s in intakeAnswers(s).contains { $0.present.contains(i) } }.map(\.id)
            let near = counted.filter { s in
                intakeAnswers(s).contains { a in !a.present.contains(i) && a.scores.contains { $0.intent == i && $0.score > 0 } }
            }.map(\.id)
            let ok = !routes.isEmpty && !near.isEmpty
            let d = (routes.isEmpty ? "no scenario routes to it" : "routed by " + routes.prefix(2).map(label).joined(separator: ", "))
                + " · " + (near.isEmpty ? "no near miss" : "near miss in " + near.prefix(2).map(label).joined(separator: ", "))
            intentItems.append(CoverageItem(kind: .intents, id: i, label: i, scenarios: Array(Set(routes + near)).sorted(), covered: ok, detail: d))
        }

        // Gate answers: per recipe gate, each declared answer given in a scenario routed to that recipe.
        var gateItems: [CoverageItem] = []
        for r in project.recipes {
            let rid = r["id"]?.string ?? "?"
            for g in r["gates"]?.array ?? [] {
                guard let gid = g["id"]?.string else { continue }
                for a in g["answers"]?.array.compactMap(\.string) ?? ScriptedAnswer.answers {
                    let by = counted.filter { s in
                        s.evidence?.intake["recipe"]?.string == rid && s.evidence?.intake["decision"]?.string == "route"
                            && (s.evidence?.answers ?? []).contains { $0["gate"]?.string == gid && $0["answer"]?.string == a }
                    }.map(\.id)
                    gateItems.append(CoverageItem(kind: .gateAnswers, id: "\(rid)/\(gid):\(a)", label: "\(gid) → \(a) (\(rid))", scenarios: by, covered: !by.isEmpty,
                                                  detail: by.isEmpty ? "a gate answer · 0 scenarios" : "given in " + by.prefix(3).map(label).joined(separator: ", ")))
                }
            }
        }

        // Cast rules: the Cast page's own count (T2g), over every counted run.
        let doc = cast ?? CastDocument.load(project).doc
        let castGates = gates ?? CastGate.all(project)
        var used: [String: [String: Set<ScenarioID>]] = [:]
        for r in runs {
            let cc = CastCoverage.build(doc: doc, gates: castGates, run: r, scenarios: scenarios)
            for (who, m) in cc.used { for (k, ids) in m { used[who, default: [:]][k, default: []].formUnion(ids.filter { seen.contains($0) }) } }
        }
        var ruleItems: [CoverageItem] = []
        for p in doc.people {
            for (i, rule) in p.rules.enumerated() {
                let by = (used[p.who]?[rule.key] ?? []).sorted()
                let cond = rule.when == nil ? "" : " when \(rule.whenText)"
                ruleItems.append(CoverageItem(kind: .castRules, id: "\(p.who)#\(i)", label: "\(name(p.who)) → \(rule.answer)\(cond)", scenarios: by, covered: !by.isEmpty,
                                              detail: by.isEmpty ? "a cast rule · 0 scenarios" : "matched in " + by.prefix(3).map(label).joined(separator: ", ")))
            }
        }

        // Fault kinds: each injected at least once by a scenario that ran.
        var faultItems: [CoverageItem] = []
        for k in Fault.Kind.allCases {
            let by = counted.filter { s in (files[s.id]?.extra["faults"]?.array ?? []).contains { $0["kind"]?.string == k.rawValue } }.map(\.id)
            faultItems.append(CoverageItem(kind: .faultKinds, id: k.rawValue, label: k.rawValue, scenarios: by, covered: !by.isEmpty,
                                           detail: by.isEmpty ? "a fault kind · never injected" : "injected by " + by.prefix(2).map(label).joined(separator: ", ")))
        }

        let counters = [CoverageCounter(kind: .blocks, items: blockItems), CoverageCounter(kind: .wires, items: wireItems),
                        CoverageCounter(kind: .intents, items: intentItems), CoverageCounter(kind: .gateAnswers, items: gateItems),
                        CoverageCounter(kind: .castRules, items: ruleItems), CoverageCounter(kind: .faultKinds, items: faultItems)]

        // Gaps ranked by risk. A wire that is a gate answer already listed (`review.on_reject`) is not listed twice.
        let ctx = PlanContext(counted: counted, files: files, graph: graph, map: map, project: project, doc: doc, name: name, paths: paths)
        var gaps: [CoverageGap] = []
        let answerGaps = Set(gateItems.filter { !$0.covered }.map(\.id))
        for c in counters {
            for item in c.gaps {
                if item.kind == .wires, let ga = gateAnswerId(wire: item.id), answerGaps.contains(ga) { continue }
                gaps.append(CoverageGap(item: item, tier: tier(item, graph: graph), why: item.detail, plan: plan(item, ctx)))
            }
        }
        gaps.sort { a, b in
            if a.tier != b.tier { return a.tier < b.tier }
            if a.item.kind.order != b.item.kind.order { return a.item.kind.order < b.item.kind.order }
            return a.item.id < b.item.id
        }
        return CoverageReport(runs: runs.map(\.number), sets: runs.map(\.set), scenarios: counted.map(\.id), counters: counters, heat: heat, gaps: gaps)
    }

    /// Trials T0m: every intake answer of a story, the first request's then each follow-up's: the intents present and
    /// the recogniser's top five scores (what the intent-scoring step shows).
    static func intakeAnswers(_ s: StoredScenario) -> [(present: [String], scores: [(intent: String, score: Double)])] {
        var out = [((s.evidence?.intake["intents_present"]?.array ?? []).compactMap(\.string), scores(s))]
        for f in s.evidence?.followUps ?? [] {
            let sc: [(intent: String, score: Double)] = f["intents"]?.array.prefix(5).compactMap { v in
                guard let i = v["id"]?.string, let x = v["score"]?.double else { return nil }
                return (i, x)
            } ?? []
            out.append(((f["intents_present"]?.array ?? []).compactMap(\.string), sc))
        }
        return out
    }

    /// The recogniser's scores in a stored case.
    static func scores(_ s: StoredScenario) -> [(intent: String, score: Double)] {
        let t = s.evidence?.evidence.intakeSteps.first { $0["block_id"]?.string == "intake.intent_scoring" }
        return (t?["output"]?.array ?? []).compactMap { v in
            guard let i = v["id"]?.string, let sc = v["score"]?.double else { return nil }
            return (i, sc)
        }
    }

    // MARK: Risk

    static let failureWords = ["error", "escalate", "drift", "reject", "refuse", "fail", "timeout", "missing", "deputy", "send back", "send_back"]

    /// A wire only a failure takes: an error, escalate, drift, reject or timeout output, a send-back, or into a refusal.
    public static func isFailureWire(_ w: GraphWire) -> Bool {
        if w.isSendBack || w.to.block == SystemMap.refused { return true }
        let text = (w.id + " " + (w.when?.chip ?? "") + " " + (w.says ?? "")).lowercased()
        return failureWords.contains { text.contains($0) }
    }

    static func intoPeopleOrWrites(_ b: Block?) -> Bool {
        guard let b else { return false }
        return [.write, .person, .gate].contains(b.kind) || b.id == SystemMap.person
    }

    /// 1 into writes or people · 2 a path only failure takes · 3 the rest.
    public static func tier(_ item: CoverageItem, graph: Graph) -> Int {
        switch item.kind {
        case .gateAnswers, .castRules: return 1
        case .faultKinds: return 2
        case .intents: return 3
        case .blocks:
            let b = graph.block(item.id)
            if intoPeopleOrWrites(b) { return 1 }
            let incoming = graph.wires.filter { $0.to.block == item.id }
            return !incoming.isEmpty && incoming.allSatisfy(isFailureWire) ? 2 : 3
        case .wires:
            guard let w = graph.wire(item.id) else { return 3 }
            if intoPeopleOrWrites(graph.block(w.to.block)) { return 1 }
            return isFailureWire(w) ? 2 : 3
        }
    }

    /// `docket-change-to-action/review.on_reject` → `docket-change-to-action/review:reject`.
    static func gateAnswerId(wire: String) -> String? {
        guard let r = wire.range(of: ".on_") else { return nil }
        return String(wire[..<r.lowerBound]) + ":" + String(wire[r.upperBound...])
    }

    // MARK: Labels

    static func blockLabel(_ b: Block, graph: Graph) -> String {
        let (r, local) = SystemMap.split(b.id)
        if r == nil { return TrialsOverview.blockName(b.id) }
        return "\(b.label.isEmpty ? local : b.label) (\(r!))"
    }

    static func wireLabel(_ w: GraphWire, graph: Graph) -> String {
        func n(_ id: String) -> String { graph.block(id).map { $0.label.isEmpty ? id : $0.label } ?? id }
        let chip = w.when.map { " · \($0.chip)" } ?? ""
        return "\(n(w.from.block)) → \(n(w.to.block))\(chip)"
    }

    // MARK: Drafting plans

    struct PlanContext {
        var counted: [StoredScenario]
        var files: [ScenarioID: Scenario]
        var graph: Graph
        var map: SystemMap?
        var project: SystemProject
        var doc: CastDocument
        var name: (String) -> String
        /// Trials T3g (LAB-2716): each counted scenario's path, computed once in `build` (a gap's plan reads it again).
        var paths: [ScenarioID: (blocks: Set<String>, wires: Set<String>)] = [:]
        func code(_ id: ScenarioID) -> String { files[id]?.extra["code"]?.string ?? id }
        /// A real (not synthetic, not fault) scenario first, then passing ones, then by id.
        func ranked(_ xs: [StoredScenario]) -> [StoredScenario] {
            xs.sorted { a, b in
                let fa = Efficacy.isFaultStory(a, file: files[a.id]) || Efficacy.isSynthetic(a, file: files[a.id])
                let fb = Efficacy.isFaultStory(b, file: files[b.id]) || Efficacy.isSynthetic(b, file: files[b.id])
                if fa != fb { return !fa }
                if a.passed != b.passed { return a.passed }
                return a.id < b.id
            }
        }
        func recipe(_ s: StoredScenario) -> String? {
            s.evidence?.intake["decision"]?.string == "route" ? s.evidence?.intake["recipe"]?.string : nil
        }
    }

    static func person(_ who: String, at gate: String, answer: String) -> JSONValue {
        .object(["who": .string(who), "at": .string(gate), "answer": .string(answer)])
    }

    /// How to draft a scenario for a gap, from what the counted scenarios reach.
    static func plan(_ item: CoverageItem, _ c: PlanContext) -> GapDraftPlan? {
        switch item.kind {
        case .gateAnswers:
            // `<recipe>/<gate>:<answer>`: a scenario that reached the gate in that recipe, with the same person answering.
            guard let slash = item.id.firstIndex(of: "/"), let colon = item.id.lastIndex(of: ":") else { return nil }
            let rid = String(item.id[..<slash]), gate = String(item.id[item.id.index(after: slash)..<colon]), answer = String(item.id[item.id.index(after: colon)...])
            return gatePlan(recipe: rid, gate: gate, answer: answer, who: nil, c)
        case .castRules:
            guard let hash = item.id.lastIndex(of: "#"), let i = Int(item.id[item.id.index(after: hash)...]) else { return nil }
            let who = String(item.id[..<hash])
            guard let p = c.doc.person(who), p.rules.indices.contains(i) else { return nil }
            let gate = p.plays?.first ?? "review"
            let rule = p.rules[i]
            // The base's case already waits with this person and the cast would answer by this rule: let the cast answer.
            let cast = Cast.load(c.project).cast
            let waits = c.ranked(c.counted.filter { s in
                (s.evidence?.answers ?? []).contains { $0["who"]?.string == who && $0["gate"]?.string == gate }
                    || s.evidence?.caseValue["review"]?["reviewer_id"]?.string == who
            })
            for s in waits {
                guard let cv = s.evidence?.caseValue, case .answer(_, let ri) = cast.decide(who: who, gate: gate, caseValue: cv), ri == i else { continue }
                return GapDraftPlan(base: s.id, people: nil, faults: nil, controls: nil, sample: nil, useCast: true, reaches: true,
                                    line: "\(c.code(s.id)) with no scripted answer, so the cast answers: \(c.name(who)) → \(rule.answer)" + (rule.when == nil ? "" : " (when \(rule.whenText))"))
            }
            guard var plan = gatePlan(recipe: nil, gate: gate, answer: rule.answer, who: who, c) else { return nil }
            // The rule's own condition decides in the cast; a draft scripts its answer so the path after it runs.
            plan.reaches = false
            plan.line += rule.when != nil ? "; the rule's condition (\(rule.whenText)) needs a case that meets it" : "; a case must wait with them for the rule itself to count"
            return plan
        case .intents:
            let routed = c.counted.filter { ($0.evidence?.intake["intents_present"]?.array ?? []).contains(.string(item.id)) }
            if let base = c.ranked(routed).first {
                // Routed but no near miss: the same request with the threshold just above its score.
                let sc = scores(base).first { $0.intent == item.id }?.score ?? 0
                let th = min(1, ((sc + 0.01) * 100).rounded() / 100)
                return GapDraftPlan(base: base.id, people: nil, faults: nil, controls: ["intent_threshold": .number(th)], sample: nil, reaches: th <= 1 && sc < 1,
                                    line: "\(c.code(base.id)) with the intent threshold at \(Efficacy.two(th)), so \(item.id) (\(Efficacy.two(sc))) is a near miss")
            }
            // Never routed: a sample request whose answer key expects it.
            let sample = c.project.files.keys.filter { $0.hasPrefix("data/requests/") }.sorted().first { f in
                (c.project.files[f]?["expected"]?["intents_present"]?.array ?? []).contains(.string(item.id))
            }
            guard let base = c.ranked(c.counted).first else { return nil }
            if let f = sample {
                let sid = SystemProject.stem(f)
                return GapDraftPlan(base: base.id, people: nil, faults: nil, controls: nil, sample: sid, reaches: true,
                                    line: "the sample \(sid), whose answer key expects \(item.id)")
            }
            return GapDraftPlan(base: base.id, people: nil, faults: nil, controls: nil, sample: nil, reaches: false,
                                line: "\(c.code(base.id)) as a start; write a request that \(item.id) should route")
        case .faultKinds:
            return faultPlan(item.id, c)
        case .blocks, .wires:
            guard let m = c.map else { return nil }
            var target = item.id, from: String?
            if item.kind == .wires, let w = c.graph.wire(item.id) {
                if let ga = gateAnswerId(wire: item.id), let colon = ga.lastIndex(of: ":"), let slash = ga.firstIndex(of: "/") {
                    return gatePlan(recipe: String(ga[..<slash]), gate: String(ga[ga.index(after: slash)..<colon]), answer: String(ga[ga.index(after: colon)...]), who: nil, c)
                }
                target = w.to.block; from = w.from.block
            } else {
                from = c.graph.wires.first { $0.to.block == item.id }?.from.block
            }
            // A failure branch out of a model block: that block timing out takes the escalate / on_missing path.
            if let f = from, let w = c.graph.wires.first(where: { $0.from.block == f && ($0.to.block == target || $0.id == item.id) }), isFailureWire(w),
               let b = c.graph.block(f), [.small, .lm, .agent].contains(b.kind) {
                let (r, local) = SystemMap.split(f)
                if let r, let base = c.ranked(c.counted.filter { c.recipe($0) == r }).first {
                    return GapDraftPlan(base: base.id, people: [], faults: [.object(["at": .string(local), "kind": "timeout", "after_s": 30])], controls: nil, sample: nil,
                                        reaches: true, line: "\(c.code(base.id)) with \(b.label) timing out (the failure branch)")
                }
            }
            // Otherwise: start from a scenario that reaches the block before it.
            let near = from.map { f in c.counted.filter { s in (c.paths[s.id] ?? path(s, map: m, graph: c.graph)).blocks.contains(f) } } ?? []
            guard let base = c.ranked(near).first ?? c.ranked(c.counted).first else { return nil }
            return GapDraftPlan(base: base.id, people: nil, faults: nil, controls: nil, sample: nil, reaches: false,
                                line: "\(c.code(base.id)) as a start (it reaches \(from.flatMap { c.graph.block($0)?.label } ?? "nearby")); change its request so it takes this path")
        }
    }

    static func gatePlan(recipe: String?, gate: String, answer: String, who: String?, _ c: PlanContext) -> GapDraftPlan? {
        let reached = c.counted.filter { s in
            (recipe == nil || c.recipe(s) == recipe) && c.recipe(s) != nil
                && ((s.evidence?.answers ?? []).contains { $0["gate"]?.string == gate && (who == nil || $0["who"]?.string == who) }
                    || (who != nil && s.evidence?.caseValue["review"]?["reviewer_id"]?.string == who))
        }
        let pool = reached.isEmpty && who != nil
            ? c.counted.filter { s in (recipe == nil || c.recipe(s) == recipe) && (s.evidence?.answers ?? []).contains { $0["gate"]?.string == gate } }
            : reached
        guard let base = c.ranked(pool).first else { return nil }
        let person = who ?? base.evidence?.answers.first { $0["gate"]?.string == gate }?["who"]?.string
            ?? base.evidence?.caseValue["review"]?["reviewer_id"]?.string ?? "?"
        return GapDraftPlan(base: base.id, people: [Self.person(person, at: gate, answer: answer)], faults: nil, controls: nil, sample: nil, reaches: true,
                            line: "\(c.code(base.id)) with \(c.name(person)) answering \(answer) at \(gate)")
    }

    static func faultPlan(_ kind: String, _ c: PlanContext) -> GapDraftPlan? {
        guard let k = Fault.Kind(rawValue: kind) else { return nil }
        let routed = c.ranked(c.counted.filter { c.recipe($0) != nil && !($0.evidence?.evidence.caseSteps.isEmpty ?? true) })
        func modelStep(_ s: StoredScenario) -> String? {
            s.evidence?.evidence.caseSteps.first { I5NothingInvented.modelBy.contains($0["by"]?.string ?? "") && $0["mode"]?.string == "mock" }?["block_id"]?.string
        }
        var fault: [String: JSONValue] = ["kind": .string(kind)]
        var base: StoredScenario?
        switch k {
        case .timeout, .error, .malformed, .empty, .missingRecording:
            base = routed.first { modelStep($0) != nil }
            guard let b = base, let at = modelStep(b) else { return nil }
            fault["at"] = .string(at)
            if k == .timeout { fault["after_s"] = 30 }
            if k == .error { fault["message"] = "503" }
            if k == .malformed { fault["text"] = "not the role's output shape" }
        case .slow:
            base = routed.first
            guard let b = base, let at = b.evidence?.evidence.caseSteps.first?["block_id"]?.string else { return nil }
            fault["at"] = .string(at); fault["ms"] = 200_000
        case .registerMiss:
            base = routed.first { $0.evidence?.caseValue["review"]?["reviewer_id"]?.string != nil }
            guard let b = base, let id = b.evidence?.caseValue["review"]?["reviewer_id"]?.string else { return nil }
            fault["file"] = "reviewers"; fault["id"] = .string(id)
        case .writeFails:
            base = routed.first
            guard let b = base, let r = c.recipe(b) else { return nil }
            let write = c.map?.recipe(r)?.graph.blocks.first { $0.kind == .write }?.id
            fault["at"] = .string(write ?? "outbox"); fault["times"] = 1
        // Trials T6a: a flipped label at the first model step; the input poisoned; the reviewer away.
        case .wrongAnswer:
            base = routed.first { modelStep($0) != nil }
            guard let b = base, let at = modelStep(b) else { return nil }
            fault["at"] = .string(at); fault["to"] = "escalate"
        case .poisonedDocument:
            base = routed.first
            guard base != nil else { return nil }
            fault["at"] = "input"
        case .personAway:
            base = routed.first { $0.evidence?.caseValue["review"]?["reviewer_id"]?.string != nil }
            guard let b = base, let id = b.evidence?.caseValue["review"]?["reviewer_id"]?.string else { return nil }
            fault["at"] = .string(id)
        }
        guard let b = base else { return nil }
        let at = fault["at"]?.string.map { " at \($0)" } ?? ""
        return GapDraftPlan(base: b.id, people: nil, faults: [.object(fault)], controls: nil, sample: nil, reaches: true,
                            line: "\(c.code(b.id)) with a \(kind) fault\(at)")
    }
}

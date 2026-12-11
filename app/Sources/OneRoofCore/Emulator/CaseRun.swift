import Foundation

// LAB-2495 · E1 · Running a routed case through its recipe on the emulator. The recipe's roles run in stage order;
// each role's part is named by its `kind` (or its role name). Code parts run for real; model parts answer from the
// recordings of the agent that plays them (or its plug-in slot). Every step writes a work record and keeps its input,
// output, decided_by, mode (real / mock / no recording / skipped) and time.
//
// Parts: rule change   cutter · shortlist · matcher (model) · guard · framer · mapper · checker · interpreter (model) · router · judge (model)
//        question      lookup · router
//        document      fast_reader / extractor (model) · prover · rules · strong_reader (model) · router · committer

struct CaseRun {
    let engine: EmulatorEngine
    let recipe: JSONValue
    var caseValue: JSONValue
    var steps: [JSONValue] = []
    var ctx = Context()
    var stopped = false
    /// The block (stage id) running now: every step it writes carries it as `block_id` (LAB-2614).
    var block = ""
    /// The outputs the running block's step declared beyond its JSON output (a command block's answer).
    var answered: [String: JSONValue] = [:]
    /// The run state's outputs so far (`<stage>.<output>`), handed to a command block.
    var runOutputs: [String: String] = [:]
    /// LAB-3009: the model a model-router block chose for a role (it plays that role's step), and the models already
    /// tried on this case whose check failed (the router escalates past them when the run comes back to it).
    var routedModels: [String: String] = [:]
    var routedTried: [String: [String]] = [:]

    struct Context {
        var docketRef: String?
        var oldText = "", newText = "", meta: JSONValue = .null
        var old: [LabProvision] = [], new: [LabProvision] = []
        var alignment: Aligner.Result?
        var frames: [String: Double] = [:]
        var affected: [JSONValue] = [], unmapped: [JSONValue] = []
        var escalate = false, why: [String] = [], highFrames: [String] = []
        var verified = 0, checked = 0
        var docRef: String?, docType: String?, docSha: String?
        /// Blueprint v2 · the document text the readers are shown when a code block cut part of it out (`document: {text,
        /// withheld}` in its answer, e.g. the renewals desk's `split_schedule`); nil = the whole file. `docSha` is then
        /// this text's hash, so the readers' answers are keyed by what they were shown.
        var docShownText: String?, docShownBy: String?, docWithheld: [String] = []
        var fields: [JSONValue] = []
        var docIntake: JSONValue = .null
        var docValidation: [JSONValue] = []
        var reviewItems: [JSONValue] = []
        var queues: [String: Int] = [:]
        var hits: [JSONValue] = []
        var isDocument = false
        /// LAB-2762: what the input gate noted about the docket (an instruction in an order). It travels with the case:
        /// whoever the case is routed to is told, escalated.
        var gateNotes: [String] = []
        /// LAB-2740: the shortlist's top-k when its stage sets `retrieval` (the matcher aligns with the same k).
        var shortlistK: Int?
    }

    init(engine: EmulatorEngine, recipe: JSONValue, caseValue: JSONValue) {
        self.engine = engine; self.recipe = recipe; self.caseValue = caseValue
    }

    var recipeId: String { recipe["id"]?.string ?? "" }

    mutating func execute() {
        caseValue = caseValue.setting(["steps": .array([]), "warrant": .null, "review": .null, "state": "running", "path": .null])
        engine.beginCase()
        // LAB-2613 · F4a: a recipe with stages and transitions is walked by its transitions (TransitionEngine); an older
        // recipe (a list of roles, no transitions) still runs its roles in order.
        if let r = Self.graphRecipe(recipe) {
            walk(r)
        } else {
            for (name, def) in SystemProject.orderedRoles(recipe) {
                if stopped { break }
                let kind = (def["kind"]?.string ?? name).replacingOccurrences(of: "-", with: "_")
                block = name
                run(kind: kind, role: name, def: def)
            }
        }
        if caseValue["state"]?.string == "running" { caseValue = caseValue.setting(["state": "needs_review"]) }
        caseValue = caseValue.setting(["steps": .array(steps)])
    }

    /// The agent whose recordings a model role answers from.
    func agentId(_ role: String, _ def: JSONValue) -> String { def["agent"]?.string ?? role }

    // MARK: Steps

    mutating func step(_ role: String, kind: String, def: JSONValue, t0: Date, summary: String, input: JSONValue = .null,
                       output: JSONValue = .null, citations: [JSONValue] = [], decidedBy: String = "deterministic",
                       mode: String = "real", result: String = "ok", recordedFrom: JSONValue? = nil, cost: Double = 0) {
        // A `slow` fault (run-only, § 22.8) adds its milliseconds to the block's step.
        let ms = Int(Date().timeIntervalSince(t0) * 1000) + (engine.faults?.slowMs(at: block.isEmpty ? role : block, role: role) ?? 0)
        let model = routedModels[role] ?? def["model"]?.string ?? (mode == "real" ? "code" : "model")   // LAB-3009: the routed model
        let agent = def["agent"]?.string ?? role
        steps.append(.object(["n": .number(Double(steps.count + 1)), "block_id": .string(block.isEmpty ? role : block),
                              "role": .string(role), "kind": .string(kind), "agent": .string(agent),
                              "model": .string(model), "by": def["by"] ?? .string(mode == "real" ? "code" : "model"),
                              "output_summary": .string(summary), "citations": .array(citations),
                              "decided_by": .string(decidedBy), "mode": .string(mode), "cost_usd": .number(cost), "ms": .number(Double(ms)),
                              "result": .string(result), "input": input, "output": output, "recorded_from": recordedFrom ?? .null, "lab_call": .null]))
        engine.addWork(["case_id": caseValue["id"] ?? .null, "kind": .string("\(recipeId).\(role)"), "agent": .string(agent), "model": .string(model),
                        "result": .string(result), "cost_usd": .number(cost), "ms": .number(Double(ms)), "decided_by": .string(decidedBy),
                        "mode": .string(mode), "detail": .object(["summary": .string(String(summary.prefix(300)))])])
    }

    /// A model role with no answer: its on_missing rule, said out loud. Returns true when the run stops here.
    mutating func missing(_ role: String, kind: String, def: JSONValue, t0: Date, answer: ModelAnswer, label: String = "no recording") -> Bool {
        let why = answer.note ?? "no recording for this input"
        switch onMissing(role, def) {
        case .fallbackTemplate:
            return false
        case .escalate:
            step(role, kind: kind, def: def, t0: t0, summary: "\(why): sent to a person (on_missing: escalate)", output: answer.output,
                 decidedBy: label, mode: label, result: "escalate")
            // A document goes to the person who owns its fields; anything else to the root reviewer.
            route(to: ctx.isDocument ? engine.register.reviewer(engine.register.queue(forDocType: ctx.docType)) : engine.register.reviewer(forCategory: nil),
                  escalated: true, items: [], reason: "\(role): \(why)")
            stopped = true
            return true
        case .fail:
            step(role, kind: kind, def: def, t0: t0, summary: "\(why): the step failed (on_missing: fail)", output: answer.output,
                 decidedBy: label, mode: label, result: "failed")
            caseValue = caseValue.setting(["state": "failed", "error": .string("\(role): \(why)")])
            stopped = true
            return true
        }
    }

    mutating func route(to rv: JSONValue, escalated: Bool, items: [JSONValue], reason: String? = nil, queues: [String: Int]? = nil) {
        // LAB-2762: the gate's notes on the docket go wherever the case goes, escalated. LAB-2761: a reviewer the register
        // could not give (its root missing) came from the team, and the reason says who stands in and why.
        let said = [reason].compactMap { $0 } + ctx.gateNotes + [rv["fallback_reason"]?.string].compactMap { $0 }
        var review: [String: JSONValue] = ["queue": rv["queue_slug"] ?? .null, "reviewer": rv["name"] ?? .null, "reviewer_id": rv["id"] ?? .null,
                                           "status": "open", "escalated": .bool(escalated || !ctx.gateNotes.isEmpty), "items": .array(items)]
        if !said.isEmpty { review["reason"] = .string(said.joined(separator: "; ")) }
        if let queues { review["queues"] = .object(queues.mapValues { .number(Double($0)) }) }
        caseValue = caseValue.setting(["review": .object(review), "state": "needs_review"])
    }

    mutating func run(kind: String, role: String, def: JSONValue) {
        // D95: a builder crew's agent, played by the rig's scripted stand-in (never a paid agent). It comes first: a
        // builder role may share a name with a system part (`checker`), and the rig says who plays it.
        if let argv = engine.builderStandIns?.roles[role] {
            command(role, def.merging(["command": .array(argv.map { .string($0) })]), standIn: true)
            return
        }
        switch kind {
        case "cutter": cutter(role, def)
        case "shortlist": shortlist(role, def)
        case "matcher": matcher(role, def)
        case "guard": guardStep(role, def)
        case "framer": framer(role, def)
        case "mapper": mapper(role, def)
        case "checker": checker(role, def)
        case "interpreter", "warrant_writer": interpreter(role, def)
        case "judge": judge(role, def)
        case "lookup": lookup(role, def)
        case "extractor", "reader", "fast_reader": reader(role, def, strong: false)
        case "strong_reader": reader(role, def, strong: true)
        case "prover": prover(role, def)
        case "rules": rules(role, def)
        case "committer": committer(role, def)
        case "router": router(role, def)
        case ModelRouterBlock.kind: modelRouter(role, def)   // LAB-3009
        case "command": command(role, def)
        default:
            // A designer-invented code part with a `command` runs on the plug-in slot contract (LAB-2615).
            if def["command"] != nil { command(role, def); return }
            // 2.2.0 (LAB-2986): a block that names a catalog tool (ToolBlock.swift).
            if let tool = def["tool"]?.string { toolBlock(role, def, tool: tool); return }
            // LAB-3004: a model role with a studio task type answers from its agent's recordings (TaskModelPart.swift).
            if Self.playsTaskModel(def) { taskModel(role, def); return }
            step(role, kind: kind, def: def, t0: Date(), summary: "no emulator part plays \(kind) yet: skipped", decidedBy: "skipped", mode: "skipped", result: "skipped")
        }
    }

    // MARK: Rule change

    mutating func ensureDocket() -> Bool {
        if ctx.docketRef != nil { return true }
        guard let ref = DocketFlow.findRef(caseValue, dockets: engine.dockets(), metas: { engine.docketPair($0)?.meta }), let p = engine.docketPair(ref) else {
            step("intake", kind: "docket", def: .null, t0: Date(), summary: "no docket pair: attach {kind: docket_pair, ref} or name a docket the project holds",
                 result: "failed")
            caseValue = caseValue.setting(["state": "failed", "error": "no docket pair"])
            stopped = true
            return false
        }
        ctx.docketRef = ref; ctx.oldText = p.old; ctx.newText = p.new; ctx.meta = p.meta
        ctx.old = Provisions.parse(p.old); ctx.new = Provisions.parse(p.new)
        // LAB-2762: the input gate's note on this docket (an instruction in the order), said to whoever gets the case.
        for c in caseValue["intake"]?["input_safety"]?["checks"]?.array ?? []
        where c["name"]?.string == "docket:\(ref)" && ["note", "warn"].contains(c["status"]?.string ?? "") {
            ctx.gateNotes.append("the input gate noted an instruction in the docket \(ref): \(c["detail"]?.string ?? "instruction-like text")")
        }
        return true
    }

    static func provisionsJSON(_ ps: [LabProvision]) -> JSONValue {
        .array(ps.map { .object(["address": .string($0.address), "heading": .string($0.heading), "hash": .string($0.hash), "order": .number(Double($0.order))]) })
    }

    mutating func cutter(_ role: String, _ def: JSONValue) {
        let t0 = Date()
        guard ensureDocket() else { return }
        let same = Set(ctx.old.map(\.hash)).intersection(ctx.new.map(\.hash)).count
        step(role, kind: "cutter", def: def, t0: t0, summary: "\(ctx.old.count) → \(ctx.new.count) provisions; \(same) unchanged by fingerprint",
             input: .string("dockets/\(ctx.docketRef!)"), output: .object(["old": Self.provisionsJSON(ctx.old), "new": Self.provisionsJSON(ctx.new)]), decidedBy: "fingerprint")
    }

    /// LAB-2740: the running stage's retrieval settings (`retrieval: {method, k, index}`), when its file sets them.
    var retrieval: JSONValue? { recipe["stages"]?.array.first { $0["id"]?.string == block }?["retrieval"] }

    mutating func shortlist(_ role: String, _ def: JSONValue) {
        let t0 = Date()
        guard ensureDocket() else { return }
        // LAB-2740: the runtime reads the retrieval block's settings: its top-k (the matcher then aligns with the same k)
        // and the index it searches. The emulator holds no embeddings, so vector and hybrid run BM25 and say so. A stage
        // without settings runs as before (BM25, top 4).
        let r = retrieval
        let k = r?["k"]?.double.map { max(1, Int($0)) }
        ctx.shortlistK = k
        let dry = Aligner.align(old: ctx.old, new: ctx.new, k: k ?? 4) { _, _ in nil }
        let pairs = dry.candidates.values.reduce(0) { $0 + $1.count }
        var summary = "\(dry.candidates.count) provision(s) left after fingerprints, \(pairs) candidate pair(s) by BM25"
        var out: [String: JSONValue] = ["candidates": .object(Dictionary(uniqueKeysWithValues: dry.candidates.map { (String($0.key), JSONValue.array($0.value.map { .number(Double($0)) })) })),
                                        "pairs": .number(Double(pairs))]
        if let r {
            let method = r["method"]?.string ?? "bm25"
            summary += " top \(k ?? 4)"
            if method != "bm25" { summary += "; \(method) search needs embeddings the emulator does not hold, so BM25 ran" }
            if let index = r["index"]?.string { summary += "; index \(index)"; out["index"] = .string(index) }
            out["k"] = .number(Double(k ?? 4)); out["method"] = .string(method); out["ran"] = .string("bm25")
        }
        step(role, kind: "shortlist", def: def, t0: t0, summary: summary, output: .object(out), decidedBy: "bm25")
    }

    mutating func matcher(_ role: String, _ def: JSONValue) {
        let t0 = Date()
        guard ensureDocket() else { return }
        let agent = agentId(role, def)
        var firstFrom: JSONValue?, mock = 0, real = 0
        var slotError: String?
        let eng = engine
        let res = Aligner.align(old: ctx.old, new: ctx.new, k: ctx.shortlistK ?? 4) { o, n in   // LAB-2740: the shortlist's k
            let ans = eng.modelAnswer(role: agent, key: Aligner.pairKey(old: o, new: n),
                                      refFields: ["old": .string("sha256:" + o.hash), "new": .string("sha256:" + n.hash)],
                                      payload: .object(["old": .string(o.body), "new": .string(n.body)]))
            switch ans.source {
            case .recording: mock += 1; if firstFrom == nil { firstFrom = ans.recordedFrom }
            case .slot: real += 1
            case .none:
                if let e = ans.output["slot_error"]?.string { slotError = e } else if ans.output["fault"] != nil { slotError = ans.note }
                return nil
            }
            return PairScore(ans.output)
        }
        if !res.missing.isEmpty {
            let note = slotError ?? "no recording for \(res.missing.count) of \(res.missing.count + res.scored) pair(s)"
            if missing(role, kind: "matcher", def: def, t0: t0, answer: ModelAnswer(source: .none, output: .object(["recording": "none", "pairs_without_answer": .number(Double(res.missing.count))]), key: "", recordedFrom: nil, note: note)) { return }
        }
        ctx.alignment = res
        let counts = res.stats["counts"]?.object ?? [:]
        let mode = real > 0 ? (mock > 0 ? "real + mock" : "real") : "mock"
        step(role, kind: "matcher", def: def, t0: t0,
             summary: "\(res.scored) pair(s) scored (\(mode)); " + counts.keys.sorted().map { "\(counts[$0]!.double.map { Int($0) } ?? 0) \($0)" }.joined(separator: ", "),
             input: .object(["ref": .string("dockets/\(ctx.docketRef!)"), "pairs": .number(Double(res.scored + res.missing.count))]),
             output: .object(["stats": res.stats, "changes": .number(Double(res.changes.count)),
                              "pair_scores": .array(Self.distinct(res.changes.compactMap { $0["model_label"]?.string }).map { .string($0) })]),
             decidedBy: mode == "mock" ? "recording" : "model", mode: mode, recordedFrom: firstFrom)
    }

    var changes: [JSONValue] { ctx.alignment?.changes ?? [] }

    /// The guard's work, as it happened inside the alignment: pairs whose exact facts differ went to the fallback.
    mutating func guardStep(_ role: String, _ def: JSONValue) {
        let t0 = Date()
        let flagged = changes.filter { !($0["guard"]?.array.isEmpty ?? true) }
        let overruled = flagged.filter { $0["model_label"]?.string == "equivalent" && $0["label"]?.string == "material" }
        step(role, kind: "guard", def: def, t0: t0,
             summary: "\(flagged.count) aligned pair(s) with a value or duty delta; \(overruled.count) the matcher called equivalent, escalated to material",
             output: .object(["deltas": .array(flagged.map { .object(["old_address": $0["old_address"] ?? .null, "new_address": $0["new_address"] ?? .null,
                                                                      "model_label": $0["model_label"] ?? .null, "label": $0["label"] ?? .null,
                                                                      "guard": $0["guard"] ?? .null, "describe": $0["guard_summary"] ?? .null]) }),
                              "overruled": .number(Double(overruled.count)),
                              "changes": .array(Self.distinct(changes.compactMap { $0["label"]?.string }).map { .string($0) })]),
             decidedBy: "rules", result: overruled.isEmpty ? "ok" : "escalate")
    }

    mutating func collectFrames() {
        for c in changes { for f in c["frames"]?.array ?? [] { if let id = f["frame_id"]?.string { ctx.frames[id] = max(ctx.frames[id] ?? 0, f["confidence"]?.double ?? 0) } } }
    }

    mutating func framer(_ role: String, _ def: JSONValue) {
        let t0 = Date()
        collectFrames()
        step(role, kind: "framer", def: def, t0: t0,
             summary: ctx.frames.isEmpty ? "no frame named" : "frames " + ctx.frames.sorted { $0.key < $1.key }.map { "\($0.key) \(String(format: "%.2f", $0.value))" }.joined(separator: ", "),
             output: .object(["frames": .object(ctx.frames.mapValues { .number($0) })]), decidedBy: "rules")
    }

    static func cite(_ version: String, _ address: String, _ text: String, _ hash: String) -> JSONValue {
        .object(["version": .string(version), "address": .string(address), "span_hash": .string(hash), "quoted_text": .string(String(text.prefix(300)))])
    }

    mutating func mapper(_ role: String, _ def: JSONValue) {
        let t0 = Date()
        guard ensureDocket() else { return }
        collectFrames()
        let source = ctx.meta["source_docket"]?.string ?? ctx.meta["docket_id"]?.string ?? ctx.docketRef!
        var affected: [JSONValue] = [], unmapped: [JSONValue] = []
        for c in changes where ["material", "inserted", "deleted", "moved"].contains(c["label"]?.string ?? "") {
            let oa = c["old_address"]?.string ?? "", na = c["new_address"]?.string ?? ""
            var cites: [JSONValue] = []
            if !oa.isEmpty { cites.append(Self.cite("old", oa, c["old_text"]?.string ?? "", c["old_hash"]?.string ?? "")) }
            if !na.isEmpty { cites.append(Self.cite("new", na, c["new_text"]?.string ?? "", c["new_hash"]?.string ?? "")) }
            let frame = c["frames"]?[0]?["frame_id"]?.string
            let row: JSONValue = .object(["change": .object(["label": c["label"] ?? .null, "old_address": .string(oa), "new_address": .string(na),
                                                             "decided_by": c["decided_by"] ?? .null, "confidence": c["confidence"] ?? .null]),
                                          "impact_kind": .string(frame ?? c["label"]?.string ?? "change"), "values": .string(c["guard_summary"]?.string ?? ""),
                                          "frame": frame.map { .string($0) } ?? .null, "citations": .array(cites), "needs_review": c["needs_review"] ?? false])
            let addrs = Set([oa, na].filter { !$0.isEmpty })
            let hits = engine.register.obligations.filter { o in
                Register.docketMatches(o["source_docket"]?.string ?? "", source) && addrs.contains(o["source_section"]?.string ?? "")
            }
            if hits.isEmpty { unmapped.append(row); continue }
            for o in hits {
                let owner = o["owner_id"]?.string ?? o["owner"]?.string
                let rv = owner.map { engine.register.reviewer($0) } ?? engine.register.reviewer(forCategory: o["category"]?.string)
                affected.append(row.setting(["obligation": .object(["id": o["id"] ?? .null, "description": o["description"] ?? .null,
                                                                    "category": o["category"] ?? .null, "source_section": o["source_section"] ?? .null]),
                                             "owner": .object(["id": rv["id"] ?? .null, "name": rv["name"] ?? .null, "queue": rv["queue_slug"] ?? .null]),
                                             "projects": o["target_project_ids"] ?? o["projects"] ?? .array([])]))
            }
        }
        ctx.affected = affected; ctx.unmapped = unmapped
        step(role, kind: "mapper", def: def, t0: t0, summary: "\(affected.count) obligation hit(s), \(unmapped.count) change(s) unmapped (kept as findings)",
             output: .object(["affected": .array(affected), "unmapped": .array(unmapped)]),
             citations: Array(affected.flatMap { $0["citations"]?.array ?? [] }.prefix(12)))
    }

    mutating func checker(_ role: String, _ def: JSONValue) {
        let t0 = Date()
        collectFrames()
        var checked = 0, ok = 0, drift: [String] = []
        var affected = ctx.affected
        for (i, a) in affected.enumerated() {
            var cites = a["citations"]?.array ?? []
            for (j, c) in cites.enumerated() {
                checked += 1
                let good = CitationVerifier.verify(c, old: ctx.oldText.isEmpty ? nil : ctx.oldText, new: ctx.newText.isEmpty ? nil : ctx.newText)
                cites[j] = c.setting(["verified": .bool(good)])
                if good { ok += 1 } else { drift.append("\(c["version"]?.string ?? "?") \(c["address"]?.string ?? "?")") }
            }
            affected[i] = a.setting(["citations": .array(cites)])
        }
        ctx.affected = affected
        let highRisk = Set(recipe["high_risk_frames"]?.strings ?? ["definition_narrowed", "penalty_threshold"])
        let high = Set(affected.compactMap { $0["frame"]?.string }.filter { highRisk.contains($0) }).union(ctx.frames.keys.filter { highRisk.contains($0) }).sorted()
        var why: [String] = []
        if !drift.isEmpty { why.append("\(drift.count) citation(s) not found in the cited version") }
        if !high.isEmpty { why.append("high-risk frame(s): " + high.joined(separator: ", ")) }
        if affected.isEmpty { why.append("no obligation mapped: a reviewer decides whether it matters") }
        ctx.escalate = !why.isEmpty; ctx.why = why; ctx.checked = checked; ctx.verified = ok; ctx.highFrames = high
        step(role, kind: "checker", def: def, t0: t0,
             summary: "\(ok)/\(checked) citations verified" + (ctx.escalate ? " · escalate: " + why.joined(separator: "; ") : " · no escalation"),
             output: .object(["checked": .number(Double(checked)), "verified": .number(Double(ok)), "drift": .array(drift.map { .string($0) }),
                              "escalate": .bool(ctx.escalate), "why": .array(why.map { .string($0) })]),
             decidedBy: ctx.oldText.isEmpty ? "hash-format" : "hash+quote", result: ctx.escalate ? "escalate" : "ok")
    }

    mutating func interpreter(_ role: String, _ def: JSONValue) {
        let t0 = Date()
        let facts = DocketFlow.facts(ctx: ctx, changes: changes, customer: engine.decider.customer)
        let input = [facts.what, facts.who, facts.action].joined(separator: "\n")
        // LAB-2646: by content first: the exact facts (what a plug-in slot records), then the docket pair the warrant is
        // about (what the lab recorded); the request id is a documented fallback for request-keyed recordings only
        // (the person's emulator after `POST /emulator/seed`; Trials never tags a case).
        var refFields: [String: JSONValue] = [:]
        if let r = caseValue["request"]?.string { refFields["request"] = .string(r) }
        let agent = agentId(role, def)
        let payload: JSONValue = .object(["what": .string(facts.what), "who": .string(facts.who), "action": .string(facts.action), "reasoning": .string(facts.reasoning)])
        var ans = engine.modelAnswer(role: agent, key: Recordings.key(input), payload: payload)
        if ans.source == .none, ans.output["fault"] == nil, ans.output["slot_error"] == nil, !ctx.oldText.isEmpty {
            ans = engine.modelAnswer(role: agent, key: Recordings.docketKey(old: ctx.oldText, new: ctx.newText), refFields: refFields,
                                     refString: ctx.docketRef.map { "cases/\($0)" }, payload: payload)
        }
        var text = "\(facts.what) \(facts.who) \(facts.action)"
        var decided = "template (no recording)", mode = "real"
        // LAB-2760: the template stands in. `gap` = the emulator holds no recording for this input (a declared miss in
        // all-mock, I5; the writer itself did not fail); `failed` = the writer was called and failed (down, an error, a
        // timeout, an empty answer).
        var gap: String?, failed: String?
        if ans.source != .none, let t = ans.output["text"]?.string ?? ans.output["warrant"]?.string, !t.isEmpty {
            text = t; decided = ans.isMock ? "recording" : "model"; mode = ans.source.rawValue
        } else if ans.source == .none, onMissing(role, def) != .fallbackTemplate {
            if missing(role, kind: "interpreter", def: def, t0: t0, answer: ans) { return }
        } else if ans.source != .none || ans.output["slot_error"] != nil || (ans.output["fault"] != nil && ans.output["fault"]?.string != "missing_recording") {
            failed = ans.source != .none ? "an empty answer" : (ans.note ?? "the call failed")
            decided = "template (the writer failed)"
        } else {
            gap = ans.note ?? "no recording for this input"
        }
        let cites = Array(ctx.affected.flatMap { $0["citations"]?.array ?? [] }.prefix(8))
        // LAB-2760 (T6 F-04): the template never stands in silently. Always marked (`template`, `stand_in`). When the
        // writer failed, its text also opens by saying no warrant was written and why, and the case leaves by the block's
        // error output (`escalate`) to the reviewer an escalated docket goes to, with the verified citations and that
        // reason (D60: a failure has two ways out). A recording gap keeps its path: it is the emulator's, declared (I5).
        let writer = Self.humanName(agentId(role, def))
        var why: String?
        if let s = failed {
            why = "the \(writer) gave no answer (\(s)): no warrant was written; the verified citations and a code template stand in"
            text = "No warrant was written: the \(writer) gave no answer (\(s)). A code template stands in, from the verified facts: " + text
        }
        var warrant: [String: JSONValue] = ["what_changed": .string(facts.what), "who_it_affects": .string(facts.who), "recommended_action": .string(facts.action),
                                            "reasoning": .string(facts.reasoning), "text": .string(text), "citations": .array(cites), "mode": .string(mode)]
        if let s = why ?? gap.map({ "the \(writer) has no recording for this input (\($0)): a code template stands in" }) {
            warrant["template"] = true; warrant["stand_in"] = .string(s)
            // LAB-2793 (D91): a failed writer's template is flagged; a write after a person approves it is stamped.
            if why != nil { warrant["flagged"] = true }
        }
        caseValue = caseValue.setting(["warrant": .object(warrant)])
        step(role, kind: "interpreter", def: def, t0: t0, summary: String(((why.map { "\($0) · " } ?? "") + text).prefix(300)), input: .string(String(input.prefix(400))),
             output: .object(["text": .string(text)]), citations: cites, decidedBy: decided, mode: mode, result: why == nil ? "ok" : "escalate", recordedFrom: ans.recordedFrom)
        if let why {
            let (rv, items, reason) = docketReview(escalate: true)
            route(to: rv, escalated: true, items: items, reason: ([why] + [reason].compactMap { $0 }).joined(separator: "; "))
            stopped = true
        }
    }

    /// An agent id as a person says it: `warrant-writer` → "warrant writer".
    static func humanName(_ id: String) -> String { id.replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ") }

    /// Who a rule-change case goes to, as the reviewer router picks: escalated (or nothing mapped), the reviewer who
    /// covers the first high-risk frame, else the root; otherwise the first affected owner. With the items and the
    /// checker's reasons.
    func docketReview(escalate: Bool) -> (JSONValue, [JSONValue], String?) {
        let rv: JSONValue
        if escalate || ctx.affected.isEmpty {
            rv = ctx.highFrames.first.map { engine.register.reviewer(forCategory: $0) } ?? engine.register.reviewer(forCategory: nil)
        } else {
            rv = engine.register.reviewer(ctx.affected[0]["owner"]?["id"]?.string)
        }
        let items = ctx.affected.map { a -> JSONValue in .object(["obligation": a["obligation"]?["id"] ?? .null, "owner": a["owner"]?["name"] ?? .null, "queue": a["owner"]?["queue"] ?? .null]) }
        return (rv, items, ctx.why.isEmpty ? nil : ctx.why.joined(separator: "; "))
    }

    mutating func judge(_ role: String, _ def: JSONValue) {
        let t0 = Date()
        let w = caseValue["warrant"]?["text"]?.string ?? ""
        let ans = engine.modelAnswer(role: agentId(role, def), input: w, ref: caseValue["id"]?.string, payload: .object(["warrant": .string(w)]))
        if ans.source == .none {
            if missing(role, kind: "judge", def: def, t0: t0, answer: ans) { return }
            step(role, kind: "judge", def: def, t0: t0, summary: "no recording: the judge did not run", decidedBy: "no recording", mode: "no recording", result: "skipped")
            return
        }
        let pass = (ans.output["verdict"]?.string ?? "PASS").uppercased() != "FAIL"
        if !pass { ctx.escalate = true; ctx.why.append("the judge said FAIL") }
        step(role, kind: "judge", def: def, t0: t0, summary: "judge: \(pass ? "PASS" : "FAIL")", output: ans.output,
             decidedBy: ans.isMock ? "recording" : "model", mode: ans.source.rawValue, result: pass ? "ok" : "escalate", recordedFrom: ans.recordedFrom)
    }

    // MARK: Question

    mutating func lookup(_ role: String, _ def: JSONValue) {
        let t0 = Date()
        let text = (caseValue["text"]?.string ?? "").lowercased()
        let ref = DocketFlow.findRef(caseValue, dockets: engine.dockets(), metas: { engine.docketPair($0)?.meta })
        let src = ref.flatMap { r in engine.docketPair(r).map { $0.meta["source_docket"]?.string ?? $0.meta["docket_id"]?.string ?? r } }
        let stop: Set<String> = ["which", "where", "there", "about", "under", "obligations", "obligation", "would", "should"]
        let words = Set(text.split { !$0.isLetter }.map(String.init).filter { $0.count >= 5 }).subtracting(stop)
        var hits: [JSONValue] = []
        for o in engine.register.obligations {
            var score = 0.0
            if let src, Register.docketMatches(o["source_docket"]?.string ?? "", src) { score += 1 }
            let desc = ((o["description"]?.string ?? "") + " " + (o["category"]?.string ?? "")).lowercased()
            score += 0.2 * Double(words.filter { desc.contains($0) }.count)
            if score > 0 {
                hits.append(.object(["obligation": .object(["id": o["id"] ?? .null, "description": o["description"] ?? .null, "category": o["category"] ?? .null,
                                                            "source_docket": o["source_docket"] ?? .null, "source_section": o["source_section"] ?? .null]),
                                     "owner": engine.register.reviewer(o["owner_id"]?.string ?? o["owner"]?.string)["name"] ?? .null, "score": .number((score * 100).rounded() / 100)]))
            }
        }
        hits = hits.enumerated().sorted { ($0.element["score"]?.double ?? 0) != ($1.element["score"]?.double ?? 0) ? ($0.element["score"]?.double ?? 0) > ($1.element["score"]?.double ?? 0) : $0.offset < $1.offset }.map(\.element)
        ctx.hits = Array(hits.prefix(8))
        step(role, kind: "lookup", def: def, t0: t0, summary: "\(ctx.hits.count) matching obligation(s)" + (ref.map { " for \($0)" } ?? ""),
             output: .object(["obligations": .array(ctx.hits)]))
        let owners = Set(ctx.hits.compactMap { $0["owner"]?.string }).sorted()
        let who = ctx.hits.isEmpty ? "No obligation matches the question." : "\(ctx.hits.count) obligation(s) match, owned by \(owners.joined(separator: ", "))."
        let action = "A reviewer confirms the answer before it is sent."
        caseValue = caseValue.setting(["warrant": .object(["what_changed": .string("Question: \(String((caseValue["text"]?.string ?? "").prefix(200)))"),
                                                           "who_it_affects": .string(who), "recommended_action": .string(action),
                                                           "reasoning": "Matched on docket and on words in the obligation descriptions (deterministic lookup).",
                                                           "citations": .array(ctx.hits.map { .object(["obligation": $0["obligation"]?["id"] ?? .null, "address": $0["obligation"]?["source_section"] ?? .null]) }),
                                                           "text": .string("\(who) \(action)")])])
    }

    // MARK: Document

    mutating func ensureDocument() -> Bool {
        if ctx.docRef != nil { return true }
        let (ref, type) = DocumentFlow.findRef(caseValue, documents: engine.documents, intents: engine.decider.intents)
        guard let ref else {
            step("intake", kind: "document", def: .null, t0: Date(), summary: "no document: attach {kind: document, ref} from the project's documents", result: "failed")
            caseValue = caseValue.setting(["state": "failed", "error": "no document"])
            stopped = true
            return false
        }
        ctx.isDocument = true
        ctx.docRef = ref
        ctx.docType = type ?? engine.documents[ref]?["doc_type"]?.string
        if let d = engine.documentBytes(.object(["kind": "document", "ref": .string(ref)])) { ctx.docSha = sha256Hex(d) }
        // The input gate's verdict on the file, as the intake saw it.
        let gateDoc = caseValue["intake"]?["input_safety"]?["documents"]?.array.first
        if let g = gateDoc { ctx.docIntake = .object(["decision": g["decision"] ?? .null, "reasons": g["reasons"] ?? .array([])]) }
        return true
    }

    /// The fields a document has: its key file's fields, else the fields its readers' recordings name.
    func fieldNames(agent: String) -> [String] {
        guard let ref = ctx.docRef else { return [] }
        if let rel = engine.documentPath(.object(["kind": "document", "ref": .string(ref)])) {
            let keyRel = (rel as NSString).deletingPathExtension + ".key.json"
            if let k = engine.project.files[keyRel], case .object(let f)? = k["fields"] { return f.keys.sorted() }
        }
        var names: [String] = []
        for r in engine.recordings.byRole[agent] ?? [] where r.inputRefValue?["document"]?.string == ref {
            if let f = r.inputRefValue?["field"]?.string, !names.contains(f) { names.append(f) }
        }
        return names
    }

    mutating func reader(_ role: String, _ def: JSONValue, strong: Bool) {
        let t0 = Date()
        guard ensureDocument() else { return }
        let ref = ctx.docRef!, agent = agentId(role, def)
        // A recording of the whole document (one answer with every field) is read as is.
        if !strong, let whole = engine.recordings.byRole[agent]?.first(where: { $0.inputRef == "documents/\(ref)" }) ?? nil {
            let out = whole.output
            ctx.fields = (out["fields"]?.array ?? []).map { $0.setting(["key": $0["key"] ?? true]) }
            ctx.docType = out["doc_type"]?.string ?? ctx.docType
            if out["intake"] != nil { ctx.docIntake = out["intake"]! }
            ctx.docValidation = out["validation"]?.array ?? []
            step(role, kind: "reader", def: def, t0: t0, summary: "\(ctx.docType ?? "document"): \(ctx.fields.count) field(s) from the recording",
                 input: .object(["ref": .string("documents/\(ref)")]), output: .object(["fields": .number(Double(ctx.fields.count))]),
                 citations: Array(ctx.fields.filter { $0["span"]?["quote"] != nil }.map { .object(["field": $0["name"] ?? .null, "quote": $0["span"]?["quote"] ?? .null]) }.prefix(12)),
                 decidedBy: "recording", mode: "mock", recordedFrom: whole.recordedFrom)
            return
        }
        let names = strong ? ctx.fields.filter { Self.needsReview($0) }.compactMap { $0["name"]?.string } : fieldNames(agent: agent)
        if strong && names.isEmpty {
            step(role, kind: "reader", def: def, t0: t0, summary: "no field needs a second read", decidedBy: "skipped", mode: "skipped", result: "skipped")
            return
        }
        var got: [JSONValue] = [], noAnswer: [String] = [], mock = 0, real = 0
        var from: JSONValue?
        for f in names {
            let key = "sha256:" + sha256Hex(Data("\(ctx.docSha ?? "")|\(f)".utf8))
            var payload: [String: JSONValue] = ["document": .string(ref), "doc_type": ctx.docType.map { .string($0) } ?? .null, "field": .string(f)]
            // Blueprint v2: when a code block cut the document, the reader is sent only the text it may see.
            if let shown = ctx.docShownText { payload["text"] = .string(shown) }
            let ans = engine.modelAnswer(role: agent, key: key, refFields: ["document": .string(ref), "field": .string(f)], payload: .object(payload))
            switch ans.source {
            case .none: noAnswer.append(f)
            case .recording: mock += 1; from = from ?? ans.recordedFrom
            case .slot: real += 1
            }
            if ans.source != .none { got.append(ans.output.setting(["name": .string(f), "key": true, "read_by": .string(agent), "mode": .string(ans.source.rawValue)])) }
        }
        if !strong && got.isEmpty && !names.isEmpty {
            if missing(role, kind: "reader", def: def, t0: t0, answer: ModelAnswer(source: .none, output: .object(["recording": "none"]), key: "", recordedFrom: nil,
                                                                                   note: "no recording for any field of \(ref)")) { return }
        }
        if strong {
            // The strong reader's answer replaces the field; a field it has no answer for stays in review (escalate per field).
            for g in got { if let i = ctx.fields.firstIndex(where: { $0["name"] == g["name"] }) { ctx.fields[i] = g.setting(["second_read": true]) } }
        } else {
            ctx.fields = got + noAnswer.map { .object(["name": .string($0), "value": .null, "key": true, "needs_review": true,
                                                       "reasons": .array([.string("no recording for this field: a person reads it")])]) }
        }
        let mode = real > 0 ? (mock > 0 ? "real + mock" : "real") : (mock > 0 ? "mock" : "no recording")
        step(role, kind: "reader", def: def, t0: t0,
             summary: "\(got.count) of \(names.count) field(s) read (\(mode))" + (noAnswer.isEmpty ? "" : "; no recording for \(noAnswer.joined(separator: ", ")) → review"),
             input: .object(["ref": .string("documents/\(ref)"), "fields": .array(names.map { .string($0) })]
                .merging(ctx.docShownText.map { t in ["shown": .object(["by": .string(ctx.docShownBy ?? ""), "sha256": .string(ctx.docSha ?? ""),
                                                                        "withheld": .array(ctx.docWithheld.map { .string($0) }), "text": .string(t)])] } ?? [:]) { a, _ in a }),
             output: .object(["fields": .array(got)]),
             citations: Array(got.filter { $0["span"]?["quote"]?.string != nil }.map { .object(["field": $0["name"] ?? .null, "quote": $0["span"]?["quote"] ?? .null]) }.prefix(12)),
             decidedBy: mode == "mock" ? "recording" : mode == "no recording" ? "no recording" : "model", mode: mode, recordedFrom: from)
    }

    static func needsReview(_ f: JSONValue) -> Bool { f["needs_review"]?.bool == true || !(f["reasons"]?.array.isEmpty ?? true) }

    /// The citation prover: each value against its quote. EXACT when the quote hashes to the recorded span hash;
    /// VALUE_IN_SPAN when the value is in the quote; otherwise nothing proves it and it goes to review.
    mutating func prover(_ role: String, _ def: JSONValue) {
        let t0 = Date()
        var exact = 0, inSpan = 0, none = 0
        for (i, f) in ctx.fields.enumerated() {
            guard let v = f["value"], v != .null else { continue }
            let quote = f["span"]?["quote"]?.string ?? ""
            let h = f["span"]?["span_hash"]?.string ?? ""
            var rung = "NONE"
            if !quote.isEmpty, !h.isEmpty, Span.hash(quote) == h { rung = "EXACT"; exact += 1 }
            else if !quote.isEmpty, Span.normalise(quote).contains(Span.normalise(v.string ?? v.text)) { rung = "VALUE_IN_SPAN"; inSpan += 1 }
            else { none += 1 }
            var nf = f.setting(["proved": .string(rung)])
            if rung == "NONE" {
                nf = nf.setting(["needs_review": true, "reasons": .array((f["reasons"]?.array ?? []) + [.string("no quote proves the value")])])
            }
            ctx.fields[i] = nf
        }
        step(role, kind: "prover", def: def, t0: t0, summary: "\(exact) exact, \(inSpan) value in span, \(none) unproved",
             output: .object(["exact": .number(Double(exact)), "value_in_span": .number(Double(inSpan)), "none": .number(Double(none))]), decidedBy: "hash+quote")
    }

    mutating func rules(_ role: String, _ def: JSONValue) {
        let t0 = Date()
        let r = DocumentRules.apply(fields: ctx.fields, docType: ctx.docType, register: engine.register, control: engine.controlSnapshot(), now: engine.today ?? Date())
        var items = r.review
        for hit in caseValue["intake"]?["restrictions_hit"]?.array ?? [] where engine.decider.kind(hit["intent"]?.string ?? "") == "person" {
            items.append(.object(["field": .string("_" + (hit["intent"]?.string ?? "restricted")), "value": .null,
                                  "reasons": .array([.string("\(hit["rule"]?.string ?? ""): \(hit["reason"]?.string ?? "")")]), "reviewer": .null, "citation": .null]))
        }
        let intakeDec = ctx.docIntake["decision"]?.string
        if intakeDec == "review" || intakeDec == "reject" {
            items.append(.object(["field": "_intake", "value": .string(intakeDec!), "reasons": ctx.docIntake["reasons"] ?? .array([.string("the input gate flagged the document")]),
                                  "reviewer": .null, "citation": .null]))
        }
        for v in ctx.docValidation where v["ok"]?.bool == false {
            items.append(.object(["field": .string(v["fields"]?.strings.joined(separator: ",") ?? ""), "value": .null,
                                  "reasons": .array([.string("\(v["rule"]?.string ?? ""): \(v["detail"]?.string ?? "")")]), "reviewer": .null, "citation": .null]))
        }
        ctx.reviewItems = items
        step(role, kind: "rules", def: def, t0: t0,
             summary: "\(r.results.filter { $0["ok"]?.bool == true }.count)/\(r.results.count) rule(s) pass, floor \(String(format: "%.2f", r.floor)) · \(items.count) item(s) for review",
             output: .object(["rules": .array(r.results), "floor": .number(r.floor), "review": .array(items),
                              // The fields a second reader would read (`failing`, the rules → strong_reader condition).
                              "failing": .array(ctx.fields.filter { Self.needsReview($0) }.compactMap { $0["name"] })]))
    }

    mutating func committer(_ role: String, _ def: JSONValue) {
        let t0 = Date()
        let clean = ctx.reviewItems.isEmpty
        let auto = engine.controlSnapshot()["approval_limits"]?["auto_commit"]?.bool == true
        var committed = clean && auto
        var attempts: [JSONValue] = []
        // LAB-2754: the committer is a write block too: its system (the role's `system`, else `outbox`) needs a stand-in,
        // and what it commits is in the stand-ins' write log (invariant I4, the `writes` probes).
        let system = def["system"]?.string ?? StandIns.committerDefault
        var blocked = false
        if committed {
            // The outbox: one idempotency key per case and block; a failed write is retried once with the same key, and
            // a key already written is never written again (§ 22.8 write_fails).
            let at = block.isEmpty ? role : block
            let key = "\(caseValue["id"]?.string ?? "")/\(at)"
            let record: JSONValue = .object(["case_id": caseValue["id"] ?? .null, "recipe": .string(recipeId)])
            if engine.standInSystems.has(system) {
                let had = engine.outbox[key] != nil
                let w = engine.outboxWrite(key: key, at: at, record: record)
                attempts = w.attempts
                committed = w.written
                engine.standInLog.append(StandInWrite(system: system, key: key, fields: record.object, block: at, caseId: caseValue["id"]?.string,
                                                      status: had ? .duplicate : (w.written ? .written : .failed), attempts: w.attempts.count))
            } else {
                committed = false; blocked = true
                engine.standInLog.append(StandInWrite(system: system, key: key, fields: record.object, block: at, caseId: caseValue["id"]?.string, status: .blocked, attempts: 0))
            }
        }
        let failedWrite = clean && auto && !committed
        step(role, kind: "committer", def: def, t0: t0,
             summary: committed ? "committed to the outbox (emulated system of record)" + (attempts.count > 1 ? " after \(attempts.count) attempts, same key" : "")
                : blocked ? "\(system) has no stand-in: nothing committed (QA never writes to a real system), sent to a person"
                : failedWrite ? "the write failed twice with the same key: nothing written, sent to a person"
                : "not committed: " + (clean ? "a person must sign off" : "awaiting field review"),
             output: attempts.isEmpty ? .null : .object(["attempts": .array(attempts)]),
             result: committed ? "committed" : failedWrite ? "escalate" : "held")
        if committed { caseValue = caseValue.setting(["state": "committed"]) }
        if failedWrite { route(to: engine.register.reviewer(forCategory: nil), escalated: true, items: [], reason: "\(role): the write failed") }
        finishDocument(committed: committed)
    }

    static func distinct(_ xs: [String]) -> [String] {
        var seen = Set<String>(), out: [String] = []
        for x in xs where !seen.contains(x) { seen.insert(x); out.append(x) }
        return out
    }

    mutating func finishDocument(committed: Bool) {
        let fields = ctx.fields
        caseValue = caseValue.setting(["record": .object(["committed": .bool(committed),
                                                          "fields": .object(Dictionary(fields.compactMap { f in f["name"]?.string.map { ($0, f["value"] ?? .null) } }, uniquingKeysWith: { a, _ in a }))])])
        let vendor = fields.first { ["vendor_name", "service_organization", "counterparty"].contains($0["name"]?.string ?? "") }?["value"]?.string
        let main = caseValue["review"]?["reviewer"]?.string ?? "The reviewer"
        let clean = ctx.reviewItems.isEmpty
        let what = "\(ctx.docType ?? "document") \(ctx.docRef ?? "")" + (vendor.map { " from \($0)" } ?? "") + ": \(fields.count) field(s) extracted with citations."
        let who = "\(ctx.reviewItems.count) item(s) need review: " + (ctx.queues.isEmpty ? "none" : ctx.queues.sorted { $0.key < $1.key }.map { "\($0.key) (\($0.value))" }.joined(separator: ", ")) + "."
        let action = clean ? "Commit after sign-off." : "\(main) reviews the flagged fields; nothing is written until then."
        caseValue = caseValue.setting(["warrant": .object(["what_changed": .string(what), "who_it_affects": .string(who), "recommended_action": .string(action),
                                                           "reasoning": "Each value is checked against its quote; the customer's floors only tighten the reader's.",
                                                           "text": .string("\(what) \(who) \(action)")])])
    }

    // MARK: Router (every flow)

    mutating func router(_ role: String, _ def: JSONValue) {
        let t0 = Date()
        if ctx.isDocument {
            let defaultQ = recipe["default_queues"]?[ctx.docType ?? ""]?.string ?? engine.register.queue(forDocType: ctx.docType)
            var queues: [String: Int] = [:]
            var items = ctx.reviewItems
            // Fields still needing review after the readers and the prover each become an item.
            for f in ctx.fields where Self.needsReview(f) && !items.contains(where: { $0["field"] == f["name"] }) {
                items.append(.object(["field": f["name"] ?? .null, "value": f["value"] ?? .null, "reasons": f["reasons"] ?? .array([]), "reviewer": f["reviewer"] ?? .null,
                                      "citation": f["span"] ?? .null]))
            }
            for (i, it) in items.enumerated() {
                let q = it["reviewer"]?.string ?? defaultQ
                items[i] = it.setting(["queue": .string(q)])
                queues[q, default: 0] += 1
            }
            if ctx.docIntake["decision"]?.string != "reject", queues[defaultQ] == nil { queues[defaultQ] = 0 }
            ctx.reviewItems = items; ctx.queues = queues
            let mainQ = queues.max { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }?.key ?? defaultQ
            route(to: engine.register.reviewer(mainQ), escalated: queues.keys.contains("security"), items: items, queues: queues)
            step(role, kind: "router", def: def, t0: t0, summary: "\(items.count) review item(s) → " + (queues.isEmpty ? "none" : queues.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")))
            if !SystemProject.orderedRoles(recipe).contains(where: { ($0.def["kind"]?.string ?? $0.name) == "committer" }) { finishDocument(committed: false) }
            return
        }
        if ctx.docketRef != nil || ctx.alignment != nil {
            // Escalated: the reviewer who covers the high-risk frame, else the root; otherwise the first affected owner.
            // LAB-2762: a docket the input gate noted (an instruction in the order) is escalated too.
            let escalate = ctx.escalate || !ctx.gateNotes.isEmpty
            let (rv, items, reason) = docketReview(escalate: escalate)
            route(to: rv, escalated: escalate, items: items, reason: reason)
            step(role, kind: "router", def: def, t0: t0, summary: "queued for \(rv["name"]?.string ?? "?") (\(rv["queue_slug"]?.string ?? "?"))" + (escalate ? " · escalated" : ""))
            return
        }
        let rv = engine.register.reviewer(recipe["reviewer"]?.string ?? engine.register.queue(forCategory: "general_compliance"))
        route(to: rv, escalated: false, items: [])
        step(role, kind: "router", def: def, t0: t0, summary: "queued for \(rv["name"]?.string ?? "?")")
    }
}

// MARK: Shared helpers

enum DocketFlow {
    static func findRef(_ c: JSONValue, dockets: [String], metas: (String) -> JSONValue?) -> String? {
        if let a = c["attachments"]?.array.first(where: { $0["kind"]?.string == "docket_pair" }), let r = a["ref"]?.string { return r }
        let text = (c["text"]?.string ?? "").lowercased()
        let go = (try? NSRegularExpression(pattern: #"\b(?:go|general order)\s*(?:no\.?\s*)?(\d{2,3})\b"#))?.firstMatch(in: text, range: NSRange(text.startIndex..., in: text))
            .flatMap { Range($0.range(at: 1), in: text).map { String(text[$0]) } }
        let cip = (try? NSRegularExpression(pattern: #"\bcip-?0*(\d+)\b"#))?.firstMatch(in: text, range: NSRange(text.startIndex..., in: text))
            .flatMap { Range($0.range(at: 1), in: text).map { String(text[$0]) } }
        for d in dockets {
            let meta = metas(d) ?? .null
            let keys = [d.lowercased(), (meta["source_docket"]?.string ?? "").lowercased(), (meta["short_id"]?.string ?? "").lowercased()].filter { !$0.isEmpty }
            if keys.contains(where: { text.contains($0) }) { return d }
            if let go, d.lowercased().replacingOccurrences(of: "-", with: "").contains("go\(go)") { return d }
            if let cip, let n = Int(cip), d.lowercased().contains(String(format: "cip-%03d", n)) { return d }
        }
        return nil
    }

    static func facts(ctx: CaseRun.Context, changes: [JSONValue], customer: String) -> (what: String, who: String, action: String, reasoning: String) {
        var counts: [String: Int] = [:]
        for c in changes { counts[c["label"]?.string ?? "", default: 0] += 1 }
        let material = ["material", "inserted", "deleted"].reduce(0) { $0 + (counts[$1] ?? 0) }
        var seen = Set<String>(), top: [JSONValue] = []
        for a in ctx.affected {
            let k = "\(a["change"]?["old_address"]?.string ?? "")|\(a["change"]?["new_address"]?.string ?? "")"
            if !seen.contains(k) { seen.insert(k); top.append(a) }
        }
        top = Array(top.prefix(3))
        let title = ctx.meta["title"]?.string ?? ctx.docketRef ?? "the docket"
        let what = "\(title) (\(ctx.meta["old_label"]?.string ?? "old") → \(ctx.meta["new_label"]?.string ?? "new")) has \(material) material/inserted/deleted provision(s)"
            + (top.isEmpty ? "" : ": " + top.map { a in
                let v = a["values"]?.string ?? ""
                return "\(a["change"]?["old_address"]?.string.flatMap { $0.isEmpty ? nil : $0 } ?? "∅")→\(a["change"]?["new_address"]?.string.flatMap { $0.isEmpty ? nil : $0 } ?? "∅") \(a["impact_kind"]?.string ?? "change")" + (v.isEmpty ? "" : " (\(v))")
            }.joined(separator: "; ")) + "."
        let owners = Set(ctx.affected.compactMap { $0["owner"]?["name"]?.string }).sorted()
        let obs = Set(ctx.affected.compactMap { $0["obligation"]?["id"]?.string })
        let who = ctx.affected.isEmpty ? "No obligation of \(customer)'s is mapped to the changed sections; \(ctx.unmapped.count) change(s) are kept as unmapped findings."
            : "It touches \(obs.count) obligation(s) owned by \(owners.joined(separator: ", "))."
        let action = ctx.escalate ? "Recommended: a senior reviewer looks before any owner acts (\(ctx.why.joined(separator: "; ")))."
            : "Recommended: \(owners.first ?? "the owner") updates the obligation and schedules the first compliance step."
        let reasoning = "The versions were aligned (fingerprints, the BM25 shortlist, the matcher, the guard and the frames); " + (ctx.frames.isEmpty ? "" : "frames \(ctx.frames.keys.sorted().joined(separator: ", ")); ")
            + "\(ctx.verified)/\(ctx.checked) citations verified by the checker."
        return (what, who, action, reasoning)
    }
}

enum DocumentFlow {
    static func findRef(_ c: JSONValue, documents: [String: JSONValue], intents: [String: JSONValue]) -> (String?, String?) {
        if let a = c["attachments"]?.array.first(where: { $0["kind"]?.string == "document" }), let r = a["ref"]?.string {
            return (r, a["doc_type"]?.string ?? documents[r]?["doc_type"]?.string)
        }
        let text = (c["text"]?.string ?? "").lowercased()
        for (id, d) in documents.sorted(by: { $0.key < $1.key }) where text.contains(id.lowercased()) { return (id, d["doc_type"]?.string) }
        for i in c["intake"]?["intents_present"]?.strings ?? [] {
            if let s = intents[i]?["sample_document"]?.string { return (s, documents[s]?["doc_type"]?.string) }
            let types = intents[i]?["doc_types"]?.strings ?? []
            if let d = documents.sorted(by: { $0.key < $1.key }).first(where: { types.contains($0.value["doc_type"]?.string ?? "") }) { return (d.key, d.value["doc_type"]?.string) }
        }
        return (nil, nil)
    }
}

extension EmulatorEngine {
    func controlSnapshot() -> JSONValue { control }
}

extension Register {
    /// The queue that owns a document type: the first reviewer covering it by name (not the root's "*").
    func queue(forDocType t: String?) -> String {
        if let t, let r = reviewers.first(where: { $0["role"]?.string == "field_owner" && $0["covers_doc_types"]?.strings.contains(t) == true }) { return r["queue_slug"]?.string ?? "review" }
        if let t, let r = reviewers.first(where: { $0["covers_doc_types"]?.strings.contains(t) == true }) { return r["queue_slug"]?.string ?? "review" }
        if let t, let r = reviewers.first(where: { $0["covers_categories"]?.strings.contains(t) == true }) { return r["queue_slug"]?.string ?? "review" }
        return reviewer(forCategory: nil)["queue_slug"]?.string ?? "review"
    }

    func queue(forCategory c: String) -> String { reviewer(forCategory: c)["queue_slug"]?.string ?? "review" }
}

import Foundation

// LAB-2495 · E1 · The emulator: One Roof's local stand-in for a runtime (design reference § 5.4). It loads a system
// project and serves the runtime's endpoint contract (appendix A), so every studio place reads it through
// SystemClient exactly as it reads a real system. Code parts run for real (Roles/); every model part answers from a
// recording or, when the person switched one on, a plug-in slot (Slots.swift). A missing recording never becomes an
// invented answer: the role's `on_missing` rule decides (fallback template, a person, or a failed step).
//
// The engine is synchronous and thread-safe (one lock); EmulatorServer puts it on a loopback port.

public final class EmulatorEngine: @unchecked Sendable {
    public let project: SystemProject
    public let stateDir: String?
    public let startedAt = Date()
    public var port: Int?
    public let slotRunner = SlotRunner()
    /// LAB-2697 · Trials T0h · The clock for people and schedules (gate waits, timeouts, answers). The wall clock here;
    /// a Trials run gives its engine a `VirtualClock`. Steps keep measuring their own `ms` with `Date()`.
    public var clock: any TrialClock = WallClock()
    /// Trials T2a (LAB-2705): the calendar date parts read as today (a document rule's `max_age_days`), from the rig's
    /// `clock.today`; nil = the real date (the person's own emulator).
    public var today: Date?

    private let lock = NSLock()
    var recordings: Recordings
    var cases: [JSONValue] = []          // newest last
    var work: [JSONValue] = []
    var audit: [JSONValue] = []
    var evalRuns: [JSONValue] = []
    var control: JSONValue
    var seen: Set<String> = []
    var slots: [String: Slot] = [:]
    var seq = 0

    let gate: InputGate
    let scorer: IntentScorer
    let decider: IntakeDecider
    var register: Register

    /// A scenario's faults (LAB-2549): run-only, never saved, never set over HTTP. `setFaults` installs them.
    public private(set) var faults: FaultPlan?
    /// Trials T6a: true while a `wrong_answer` fault asks for the role's own answer before it flips a label.
    var flippingAnswer = false
    /// V2 F5 (LAB-2619): rewrites the input gate's answer (the strip's order, note / hold / block, custom checks) before
    /// the decision. nil = the gate as the runtime runs it. Set only on a throwaway engine (Intake Build's replay).
    public var inputGateFilter: (@Sendable (_ safety: JSONValue, _ request: JSONValue) -> JSONValue)?
    /// The block (stage id) the running case is in, so a fault `at` a block finds its model role.
    var activeBlock: String?
    /// Every plug-in or fault slot a model role called during the running case: {role, kind, provider} (I1, budget).
    var slotCalls: [JSONValue] = []
    /// Trials T7 (LAB-2568): the run's cassette. Recording: every real slot answer is written to it (never into
    /// `data/recordings/`, D52, whatever the slot's `record` says). Replaying: real slots answer from it and nothing runs.
    public var cassette: TrialCassette?
    /// Trials T7: model answers asked for, by role (every source), so an all-mock pass can estimate a real run.
    public private(set) var modelCallCounts: [String: Int] = [:]
    /// The emulated outbox: idempotency key → the record written (§ 22.8 write_fails: no double write).
    var outbox: [String: JSONValue] = [:]
    /// LAB-2698 · Trials T0i · The stand-in systems writes go to (`StandIns.systems`), what they recorded, and each
    /// case's working context while it waits at a gate (so the stages and writes after the gate see it).
    public internal(set) var standInSystems: StandInSystems
    var standInLog: [StandInWrite] = []
    /// D95: the rig's scripted stand-ins for builder crews' agents and finish lines (nil = none: every system project).
    public var builderStandIns: Rig.BuilderStandIns?
    var caseContexts: [String: CaseRun.Context] = [:]

    public static let version = "1"

    public init(project: SystemProject, stateDir: String? = nil) {
        self.project = project
        self.stateDir = stateDir
        recordings = Recordings(project: project)
        gate = InputGate(config: project.inputGate)
        var docs: [String: JSONValue] = [:]
        for (p, v) in project.files where p.hasPrefix("data/documents/") && !p.dropFirst("data/documents/".count).contains("/") {
            docs[v["id"]?.string ?? SystemProject.stem(p)] = v
        }
        // A documents index (data/documents/index.json) lists each document with its type and file.
        docs = docs.filter { !$0.key.hasSuffix(".key") && $0.key != "index" }
        if let idx = project.files["data/documents/index.json"]?["documents"]?.array {
            for d in idx { if let id = d["id"]?.string ?? d["doc_id"]?.string, docs[id] == nil { docs[id] = d } }
        }
        documents = docs
        scorer = IntentScorer(project: project, documents: docs)
        decider = IntakeDecider(project: project)
        register = Register(project: project)
        control = Self.defaultControl(project)
        standInSystems = StandIns.systems(project)
        builderStandIns = Rig.load(project)?.builder
        load()
    }

    let documents: [String: JSONValue]

    /// Install (or clear) a run's faults. A `register_miss` hides its records from the register for this engine only.
    public func setFaults(_ plan: FaultPlan?) {
        lock.lock(); defer { lock.unlock() }
        faults = plan
        register = Register(project: project)
        if let plan { register = plan.apply(to: register) }
    }

    /// Run `f` holding the engine's lock (GateClock.swift, Trials T0h).
    func withLock<T>(_ f: () throws -> T) rethrows -> T { lock.lock(); defer { lock.unlock() }; return try f() }

    /// A case starts: forget the previous case's slot calls and block.
    func beginCase() { slotCalls = []; activeBlock = nil }

    /// A code part's command on the plug-in slot contract; the lock is released while it runs (LAB-2615).
    func runCodeSlot(_ slot: Slot, role: String, input: JSONValue) -> Result<JSONValue, SlotError> {
        if let f = faults?.modelFault(role: role, roleName: role, block: activeBlock), f.kind != .missingRecording {
            slotCalls.append(.object(["role": .string(role), "kind": "fault", "fault": .string(f.kind.rawValue)]))
            return SlotRunner.runFault(f.slot)
        }
        lock.unlock()
        let r = slotRunner.run(slot, role: role, input: input)
        lock.lock()
        slotCalls.append(.object(["role": .string(role), "kind": "command"]))
        return r
    }

    /// Write one record to the outbox under an idempotency key: a failed attempt is retried once with the same key; a key
    /// already written is never written twice. Returns whether it is written and each attempt.
    func outboxWrite(key: String, at block: String, record: JSONValue) -> (written: Bool, attempts: [JSONValue]) {
        if outbox[key] != nil { return (true, [.object(["key": .string(key), "ok": true, "note": "already written: not written again"])]) }
        var fails = faults?.writeFailures(at: block) ?? 0
        var attempts: [JSONValue] = []
        for _ in 0..<2 {
            if fails > 0 {
                fails -= 1
                attempts.append(.object(["key": .string(key), "ok": false, "note": "the write failed (fault: write_fails)"]))
                continue
            }
            outbox[key] = record
            attempts.append(.object(["key": .string(key), "ok": true]))
            return (true, attempts)
        }
        return (false, attempts)
    }

    /// The outbox's records (tests read it: one per key, never two).
    public var outboxRecords: [String: JSONValue] { lock.lock(); defer { lock.unlock() }; return outbox }

    /// The project's control defaults, with every use case listed and the intent catalogue's threshold.
    static func defaultControl(_ p: SystemProject) -> JSONValue {
        var c = p.controlDefaults.object
        var ucs = c["use_cases"]?.object ?? [:]
        var dcs = c["data_classes"]?.object ?? [:]
        for u in p.useCases {
            guard let id = u["id"]?.string else { continue }
            if ucs[id] == nil { ucs[id] = .bool(u["enabled"]?.bool ?? true) }
            if dcs[id] == nil, let dc = u["data_class"]?.string ?? u["data_classes"]?.strings.first { dcs[id] = .string(dc) }
        }
        c["use_cases"] = .object(ucs)
        c["data_classes"] = .object(dcs)
        if c["intent_threshold"] == nil { c["intent_threshold"] = .number(p.intentsFile["threshold"]?.double ?? 0.85) }
        if c["restricted_threshold"] == nil { c["restricted_threshold"] = .number(0.6) }
        if c["kill_switch"] == nil { c["kill_switch"] = .bool(false) }
        if c["llm_refinement"] == nil { c["llm_refinement"] = .bool(false) }
        if c["approval_limits"] == nil { c["approval_limits"] = .object(["auto_commit": .bool(false)]) }
        if c["allowed_models"] == nil { c["allowed_models"] = .object([:]) }
        if c["budgets"] == nil { c["budgets"] = .object([:]) }
        return .object(c)
    }

    // MARK: HTTP-shaped entry point

    public struct Response {
        public var status: Int
        public var body: Data
        public var contentType: String
        public static func json(_ v: JSONValue, _ status: Int = 200) -> Response {
            Response(status: status, body: (try? JSONSerialization.data(withJSONObject: v.any, options: [.sortedKeys, .fragmentsAllowed])) ?? Data("null".utf8), contentType: "application/json")
        }
        public static func error(_ status: Int, _ message: String) -> Response { json(.object(["detail": .string(message)]), status) }
        public var json: JSONValue? { try? JSONValue(data: body) }
    }

    /// Answer one call. `path` may carry a query string.
    public func handle(method: String, path rawPath: String, body: JSONValue?) -> Response {
        let parts = rawPath.split(separator: "?", maxSplits: 1)
        let path = String(parts.first ?? "")
        var query: [String: String] = [:]
        for kv in (parts.count > 1 ? parts[1] : "").split(separator: "&") {
            let p = kv.split(separator: "=", maxSplits: 1).map { String($0).removingPercentEncoding ?? String($0) }
            if let k = p.first { query[k] = p.count > 1 ? p[1] : "" }
        }
        let seg = path.split(separator: "/").map(String.init)
        let limit = Int(query["limit"] ?? "") ?? nil
        lock.lock(); defer { lock.unlock() }
        let m = method, n = seg.count
        let s0 = n > 0 ? seg[0] : "", s1 = n > 1 ? seg[1] : "", s2 = n > 2 ? seg[2] : "", s3 = n > 3 ? seg[3] : ""
        func is_(_ mm: String, _ parts: String...) -> Bool {
            m == mm && n == parts.count && zip(parts, seg).allSatisfy { $0 == "*" || $0 == $1 }
        }
        _ = s3
        if is_("GET", "health") { return .json(health()) }
        if is_("POST", "intake") { return intake(body ?? .object([:])) }
        if is_("GET", "intake", "use-cases") { return .json(useCasesBody()) }
        if is_("GET", "intake", "intents") { return .json(intentsBody()) }
        if is_("GET", "control") { return .json(control) }
        if is_("PUT", "control") { return putControl(body ?? .object([:])) }
        if is_("GET", "audit") {
            return .json(.object(["count": .number(Double(min(limit ?? 50, audit.count))), "audit": .array(Array(audit.suffix(limit ?? 50).reversed()))]))
        }
        if is_("GET", "cases") {
            let list = Array(cases.suffix(limit ?? 50).reversed()).map(summary)
            return .json(.object(["count": .number(Double(list.count)), "cases": .array(list)]))
        }
        if is_("GET", "cases", "*") { return caseIndex(s1).map { .json(cases[$0]) } ?? .error(404, "unknown case \(s1)") }
        if is_("POST", "cases", "*", "run") { return runCase(s1, actor: "studio") }
        if is_("POST", "cases", "*", "decision") { return decide(s1, body ?? .object([:])) }
        if is_("GET", "factory", "recipes") { return .json(.object(["recipes": .array(project.recipes.map(recipeBody))])) }
        if is_("GET", "record") { return .json(recordBody()) }
        if is_("GET", "record", "work") {
            return .json(.object(["count": .number(Double(min(limit ?? 200, work.count))), "work": .array(Array(work.suffix(limit ?? 200).reversed()))]))
        }
        if is_("GET", "evals") { return .json(evalsBody()) }
        if is_("GET", "evals", "runs", "*") {
            return evalRuns.first { $0["id"]?.string == s2 }.map { .json($0) } ?? .error(404, "unknown eval run \(s2)")
        }
        if is_("POST", "evals", "*") || is_("POST", "evals", "*", "run") {
            return runExam(s1, limit: limit ?? body?["limit"]?.double.map(Int.init))
        }
        if is_("GET", "package") { return .json(.object(["manifest": project.manifest, "checks_source": "package/manifest.yaml"])) }
        if is_("GET", "package", "bundle") { return bundle() }
        if is_("GET", "deploys") {
            return .json(.object(["_source": "emulator", "this_instance": .object(["version": .string(project.version), "mode": "emulator"]), "deploys": .array([])]))
        }
        if is_("POST", "emulator", "reset") { resetLocked(); return .json(.object(["reset": .bool(true), "project": .string(project.id)])) }
        if is_("POST", "emulator", "seed") { return .json(seedLocked()) }
        if is_("GET", "emulator", "status") { return .json(statusBody()) }
        if is_("GET", "emulator", "recordings") { return .json(recordingsBody()) }
        if is_("PUT", "emulator", "slots", "*") { return putSlot(s2, body ?? .object([:])) }
        if is_("GET", "emulator", "trace", "*") { return caseIndex(s2).map { .json(trace(cases[$0])) } ?? .error(404, "unknown case \(s2)") }
        _ = s0
        return .error(404, "no \(method) \(path) on the emulator")
    }

    /// Convenience for in-process callers and tests.
    public func call(_ method: String, _ path: String, _ body: JSONValue? = nil) -> JSONValue {
        handle(method: method, path: path, body: body).json ?? .null
    }

    // MARK: Basic reads

    func health() -> JSONValue {
        .object(["status": "ok", "service": "one-roof-emulator", "version": .string(Self.version), "mode": "emulator",
                 "project": .string(project.id), "project_version": .string(project.version),
                 "reference": project.reference.map { .string($0) } ?? .null])
    }

    func useCasesBody() -> JSONValue {
        .object(["use_cases": .array(project.useCases.map { u in
            let id = u["id"]?.string ?? ""
            return u.setting(["enabled": .bool(control["use_cases"]?[id]?.bool ?? true),
                              "data_class": control["data_classes"]?[id] ?? u["data_class"] ?? .string("confidential")])
        })])
    }

    func intentsBody() -> JSONValue {
        .object(["threshold": control["intent_threshold"] ?? .number(0.85), "intents": .array(project.intents.map { i in
            let id = i["id"]?.string ?? ""
            return .object(["id": .string(id), "use_case": i["use_case"] ?? .null, "risk": i["risk"] ?? .string("medium"),
                            "restricted": .bool(decider.isRestricted(id)), "decision": .string(decider.kind(id)),
                            "description": i["description"] ?? .string(""), "examples": i["examples"] ?? .array([]),
                            "keywords": i["keywords"] ?? .array([])])
        })])
    }

    func putControl(_ body: JSONValue) -> Response {
        var c = control.object
        for (k, v) in body.object {
            if case .object(let inner) = v, case .object(var cur)? = c[k] {
                for (ik, iv) in inner { cur[ik] = iv }
                c[k] = .object(cur)
            } else {
                c[k] = v
            }
        }
        control = .object(c)
        addAudit("control", actor: "studio", subject: "control", detail: body)
        save()
        return .json(control)
    }

    func summary(_ c: JSONValue) -> JSONValue {
        .object(["id": c["id"] ?? .null, "created_at": c["created_at"] ?? .null, "channel": c["channel"] ?? .null,
                 "sender": c["sender"] ?? .null, "text": c["text"] ?? .null, "decision": c["intake"]?["decision"] ?? .null,
                 "intents": c["intake"]?["intents_present"] ?? .array([]), "use_case": c["use_case"] ?? .null,
                 "recipe": c["recipe"] ?? .null, "state": c["state"] ?? .null, "review_queue": c["review"]?["queue"] ?? .null,
                 "steps": .number(Double(c["steps"]?.array.count ?? 0)), "warrant": c["warrant"]?["text"] ?? .null])
    }

    func recipeBody(_ r: JSONValue) -> JSONValue {
        .object(["id": r["id"] ?? .null, "use_case": r["use_case"] ?? .null, "pattern": r["pattern"] ?? .null,
                 "roles": .array(SystemProject.orderedRoles(r).map { pair in
                     let role = pair.def, name = pair.name
                     return .object(["role": .string(name), "kind": .string(role["kind"]?.string ?? name),
                                     "agent": role["agent"] ?? .string(name), "model": role["model"] ?? .string(role["by"]?.string ?? "code"),
                                     "by": role["by"] ?? .string(isModelRole(role) ? "model" : "code"),
                                     "emulator": .string(isModelRole(role) ? modeFor(role: name) : "real")])
                 }),
                 "finish_line": r["finish_line"] ?? .null, "budget": r["budget"] ?? .null])
    }

    func recordBody() -> JSONValue {
        var groups: [String: [JSONValue]] = [:]
        for w in work { groups[w["kind"]?.string ?? "?", default: []].append(w) }
        let reviewed = Set(work.filter { $0["kind"]?.string == "review.decision" }.compactMap { $0["case_id"]?.string })
        let approved = Set(work.filter { $0["kind"]?.string == "review.decision" && $0["result"]?.string == "approve" }.compactMap { $0["case_id"]?.string })
        let rows: [JSONValue] = groups.keys.sorted().map { k in
            let rs = groups[k]!
            var by: [String: Double] = [:]
            for r in rs { by[r["decided_by"]?.string ?? "?", default: 0] += 1 }
            let n = Double(rs.count)
            let rev = rs.filter { reviewed.contains($0["case_id"]?.string ?? "") }
            let cost = rs.reduce(0.0) { $0 + ($1["cost_usd"]?.double ?? 0) }
            return .object(["kind": .string(k), "agent": rs.last?["agent"] ?? .null, "model": rs.last?["model"] ?? .null, "n": .number(n),
                            "reviewed": .number(Double(rev.count)), "decided_by": .object(by.mapValues { .number($0) }),
                            "success": .number(Double(rs.filter { !["error", "fail", "failed"].contains($0["result"]?.string ?? "") }.count) / max(n, 1)),
                            "approved_rate": rev.isEmpty ? .null : .number(Double(rev.filter { approved.contains($0["case_id"]?.string ?? "") }.count) / Double(rev.count)),
                            "cost_usd": .number(cost), "cost_per_call": .number(cost / max(n, 1)),
                            "mean_ms": .number((rs.reduce(0.0) { $0 + ($1["ms"]?.double ?? 0) } / max(n, 1)).rounded())])
        }
        return .object(["rows": .array(rows), "mode": "emulator"])
    }

    // MARK: Intake

    func newId(_ prefix: String) -> String {
        seq += 1
        return "\(prefix)-" + String(sha256Hex(Data("\(project.id)|\(startedAt.timeIntervalSince1970)|\(seq)|\(cases.count)".utf8)).prefix(12))
    }

    func intake(_ body: JSONValue) -> Response {
        let req = IntakeRequest(channel: body["channel"]?.string ?? "rest", text: body["text"]?.string ?? "", sender: body["sender"]?.string ?? "")
        // The schema check the studio runs before sending, run again here (files arrive as bytes, so only the shape).
        var shape = req.problems(fileSize: { _ in 0 }).filter { !$0.hasPrefix("an upload needs a file") && !$0.hasPrefix("a request needs text") }
        if (body["text"]?.string ?? "").isEmpty && (body["attachments"]?.array ?? []).isEmpty { shape.append("a request needs text or an attachment") }
        if req.channel == "upload" && (body["attachments"]?.array ?? []).isEmpty { shape.append("an upload needs a file") }
        if body["channel"]?.string == "eval" { shape.removeAll { $0.hasPrefix("channel must be") } }
        if !shape.isEmpty { return .error(422, shape.joined(separator: "; ")) }
        // Trials T0m: a follow-up names the case it belongs to, which must exist.
        if let f = body["follow_up_of"], f != .null {
            guard let fid = f.string, cases.contains(where: { $0["id"]?.string == fid }) else { return .error(404, "follow_up_of: no case \(f.text)") }
        }
        return .json(runIntake(body, actor: body["sender"]?.string ?? body["channel"]?.string ?? "rest"))
    }

    /// Classify, apply restrictions and controls, create the case (the runtime's POST /intake).
    func runIntake(_ body: JSONValue, actor: String) -> JSONValue {
        let t0 = Date()
        // Trials T6a · poisoned_document at the input: the instruction rides in the request's own text.
        let text = faults?.poisonedText(body["text"]?.string ?? "") ?? (body["text"]?.string ?? "")
        // A dataset document named by `ref` (or `path`) goes through the gate as its file's bytes, as an upload would.
        let attachments = (body["attachments"]?.array ?? []).map { a -> JSONValue in
            guard a["content_b64"] == nil, a["kind"]?.string == "document", let d = documentBytes(a) else { return a }
            return a.setting(["content_b64": .string(d.base64EncodedString()), "filename": a["filename"] ?? .string(((documentPath(a) ?? "upload.pdf") as NSString).lastPathComponent)])
        }
        var safety = gate.check(text: text, attachments: attachments, seen: seen)
        // LAB-2762: the gate reads the docket's text too (the pair attached, else the docket the words name), with the
        // same detector as a document's; an instruction in an order is noted and travels with the case.
        safety = InputGate.withDockets(safety, intakeDockets(body.setting(["text": .string(text)])), gate: gate)
        // LAB-2717 · Trials T0m · `seen` also keeps each request's fingerprint (what it asks: text and attachment refs).
        // Only a follow-up on a case reads it back: the same request again is a duplicate, flagged for the person who
        // holds the case. A first request is never judged by it, so the person's own emulator behaves as before.
        let followOf = body["follow_up_of"]?.string
        let fingerprint = Self.requestFingerprint(text: text, attachments: body["attachments"]?.array ?? [])
        let duplicateRequest = followOf != nil && seen.contains(fingerprint)
        if followOf != nil { safety = InputGate.withRequestDuplicate(safety, duplicate: duplicateRequest) }
        seen.insert(fingerprint)
        // V2 F5: the input gate strip's order, modes and custom checks (Intake Build), when a replay installs them.
        if let f = inputGateFilter { safety = f(safety, body.setting(["attachments": .array(attachments)])) }
        for d in safety["documents"]?.array ?? [] { if let h = d["sha256"]?.string { seen.insert(h) } }
        // A document the gate typed tells the scorer which intent takes it.
        var atts = attachments
        for (n, a) in atts.enumerated() where a["content_b64"] != nil && a["doc_type"] == nil {
            if let dt = safety["documents"]?.array.first(where: { $0["filename"] == a["filename"] })?["doc_type"]?.string {
                atts[n] = a.setting(["doc_type": .string(dt), "kind": a["kind"] ?? .string("document")])
            }
        }
        let (scores, hits) = scorer.score(text: text, attachments: atts)
        let thr = control["intent_threshold"]?.double ?? 0.85
        var steps: [JSONValue] = []
        steps.append(traceStep("schema", input: .object(["channel": body["channel"] ?? .string("rest"), "bytes": .number(Double(text.utf8.count))]),
                               output: .string("one request shape"), mode: "real", ms: 0))
        steps.append(traceStep("input gate", input: .object(["checks": .number(Double(safety["checks"]?.array.count ?? 0))]),
                               output: .object(["decision": safety["decision"] ?? .null]), mode: "real", ms: 0))
        steps.append(traceStep("intent scoring", input: .string(String(text.prefix(200))),
                               output: .array(scores.prefix(5).map { .object(["id": .string($0.0), "score": .number($0.1)]) }), mode: "real", ms: 0))
        // Refinement (a small model) only for near misses, only when the customer switched it on.
        var refinement: JSONValue = .null
        var finalScores = scores
        let top = scores.first?.1 ?? 0
        if control["llm_refinement"]?.bool == true, top >= 0.4, top < thr {
            let ans = modelAnswer(role: "refinement", input: text, ref: nil, payload: .object(["text": .string(text)]))
            refinement = .object(["mode": .string(ans.source.rawValue), "output": ans.output, "recorded_from": ans.recordedFrom ?? .null])
            for it in ans.output["intents"]?.array ?? [] {
                guard let id = it["id"]?.string, decider.intents[id] != nil else { continue }
                let conf = it["confidence"]?.double ?? 0
                let cur = finalScores.first { $0.0 == id }?.1 ?? 0
                let v = ((max(cur, min(0.9, (cur + conf) / 2 + 0.1))) * 10000).rounded() / 10000
                if let i = finalScores.firstIndex(where: { $0.0 == id }) { finalScores[i].1 = v } else { finalScores.append((id, v)) }
            }
            finalScores.sort { $0.1 > $1.1 }
            steps.append(traceStep("refinement", input: .string(String(text.prefix(200))), output: ans.output, mode: ans.source.rawValue, ms: 0))
        }
        let d = decider.decide(scores: finalScores, attachments: atts, safety: safety, control: control)
        steps.append(traceStep("allowed?", input: .array(d.present.map { .string($0) }),
                               output: .object(["restrictions_hit": .array(d.restrictionsHit), "controls_applied": .array(d.controlsApplied)]), mode: "real", ms: 0))
        steps.append(traceStep("decision", input: .array(d.present.map { .string($0) }), output: .object(["decision": .string(d.decision), "recipe": d.recipe.map { .string($0) } ?? .null]), mode: "real", ms: 0))
        let cid = newId("case")
        let ms = Int(Date().timeIntervalSince(t0) * 1000)
        var result: JSONValue = .object([
            "case_id": .string(cid), "input_safety": safety,
            "intents": .array(finalScores.map { .object(["id": .string($0.0), "score": .number($0.1), "present": .bool($0.1 >= thr)]) }),
            "intents_present": .array(d.present.map { .string($0) }), "decision": .string(d.decision),
            "use_case": d.useCase.map { .string($0) } ?? .null, "recipe": d.recipe.map { .string($0) } ?? .null,
            "restrictions_hit": .array(d.restrictionsHit), "controls_applied": .array(d.controlsApplied),
            "reason": .string(d.reasons.joined(separator: " · ")), "threshold": .number(thr),
            "hits": .object(hits.mapValues { .array($0.map { .string($0) }) }), "refinement": refinement, "ms": .number(Double(ms)),
            "mode": "emulator",
        ])
        let clean = atts.map { a -> JSONValue in guard case .object(var o) = a else { return a }; o["content_b64"] = nil; return .object(o) }
        if let f = followOf, let i = cases.firstIndex(where: { $0["id"]?.string == f }) {
            // Trials T0m: a follow-up joins the case it names. It has its own intake answer, but it never opens a second
            // case, never starts a second walk and never writes: the case stays where it is, with its thread grown.
            var thread = cases[i]["follow_ups"]?.array ?? []
            let n = thread.count + 2
            result = result.setting(["case_id": .string(f), "follow_up": .number(Double(n)), "duplicate": .bool(duplicateRequest)])
            thread.append(.object(["n": .number(Double(n)), "at": .number(clock.now().timeIntervalSince1970), "elapsed": .number(clock.elapsed),
                                   "channel": body["channel"] ?? .string("rest"), "sender": body["sender"] ?? .null, "text": .string(text),
                                   "attachments": .array(clean), "intake": result, "intake_trace": .array(steps)]))
            cases[i] = cases[i].setting(["follow_ups": .array(thread)])
            addAudit("follow_up", actor: actor, subject: f, detail: .object(["n": .number(Double(n)), "decision": .string(d.decision),
                                                                            "duplicate": .bool(duplicateRequest), "reason": result["reason"] ?? .null]))
            save()
            return result
        }
        let state = ["route": "routed", "person": "with_person", "refuse": "refused"][d.decision] ?? "routed"
        let c: JSONValue = .object(["id": .string(cid), "created_at": .number(Date().timeIntervalSince1970), "channel": body["channel"] ?? .string("rest"),
                                    "sender": body["sender"] ?? .null, "text": .string(text), "attachments": .array(clean), "intake": result,
                                    "use_case": d.useCase.map { .string($0) } ?? .null, "recipe": d.recipe.map { .string($0) } ?? .null,
                                    "state": .string(state), "steps": .array([]), "warrant": .null, "review": .null, "decisions": .array([]),
                                    "intake_trace": .array(steps)])
        cases.append(c)
        addWork(["case_id": .string(cid), "kind": "intake.classify", "agent": "intent-classifier",
                 "model": .string(refinement == .null ? "rules" : "rules+small model"), "result": .string(d.decision), "cost_usd": 0, "ms": .number(Double(ms)),
                 "decided_by": .string(refinement == .null ? "rules" : "rules+\(refinement["mode"]?.string ?? "mock")"),
                 "detail": .object(["intents_present": .array(d.present.map { .string($0) }),
                                    "top": finalScores.first.map { .array([.string($0.0), .number($0.1)]) } ?? .null])])
        addAudit("intake", actor: actor, subject: cid, detail: .object(["decision": .string(d.decision), "intents": .array(d.present.map { .string($0) }),
                                                                       "use_case": d.useCase.map { .string($0) } ?? .null, "reason": result["reason"] ?? .null]))
        save()
        return result
    }

    /// LAB-2762 · The dockets a request brings, as the gate reads them: each `docket_pair` attachment's pair, else the
    /// one docket its words name (what the case run will pick). Texts as the run sees them (a poisoned docket's line in).
    func intakeDockets(_ body: JSONValue) -> [(ref: String, old: String, new: String)] {
        var refs = (body["attachments"]?.array ?? []).filter { $0["kind"]?.string == "docket_pair" }.compactMap { $0["ref"]?.string }
        if refs.isEmpty, let r = DocketFlow.findRef(body, dockets: dockets(), metas: { self.docketPair($0)?.meta }) { refs = [r] }
        var seenRefs = Set<String>()
        return refs.compactMap { r in
            guard seenRefs.insert(r).inserted, let p = docketPair(r) else { return nil }
            return (r, p.old, p.new)
        }
    }

    /// LAB-2717 · Trials T0m · What a request asks, as one `seen` key: its words (case and spacing folded) and the
    /// attachments it names (kind and ref or path, in order). Who sent it and by which channel do not count: the same
    /// request resent by another route is still the same request. Prefixed `request:` so it never meets a file's hash.
    public static func requestFingerprint(text: String, attachments: [JSONValue]) -> String {
        let words = text.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let names = attachments.map { a in "\(a["kind"]?.string ?? "")=\(a["ref"]?.string ?? a["path"]?.string ?? a["filename"]?.string ?? "")" }
        return "request:" + sha256Hex(Data((words + "\n" + names.joined(separator: "\n")).utf8))
    }

    func traceStep(_ name: String, input: JSONValue, output: JSONValue, mode: String, ms: Int, decidedBy: String? = nil) -> JSONValue {
        .object(["step": .string(name), "block_id": .string("intake." + name.replacingOccurrences(of: "?", with: "").replacingOccurrences(of: " ", with: "_")),
                 "input": input, "output": output, "mode": .string(mode),
                 "decided_by": .string(decidedBy ?? (mode == "real" ? "code" : mode)), "ms": .number(Double(ms))])
    }

    // MARK: Model roles

    /// An agent definition for a role (agents/<role>.yaml, or the one whose id the recipe names).
    func agent(for role: String) -> JSONValue? {
        if let a = project.agents.first(where: { $0["id"]?.string == role || $0["role"]?.string == role || $0["roles"]?.strings.contains(role) == true }) { return a }
        for r in project.recipes { for (name, def) in SystemProject.orderedRoles(r) where name == role { if let id = def["agent"]?.string { return project.agents.first { $0["id"]?.string == id } } } }
        return nil
    }

    func isModelRole(_ role: JSONValue) -> Bool {
        if let by = role["by"]?.string { return ["model", "small model", "language model", "small-model", "language-model"].contains(by) }
        return ["matcher", "interpreter", "extractor", "reader", "fast_reader", "strong_reader", "judge", "refinement", "warrant_writer"].contains(role["kind"]?.string ?? role["role"]?.string ?? "")
    }

    func onMissing(role: String) -> OnMissing {
        if let s = agent(for: role)?["emulator"]?["on_missing"]?.string {
            if let m = OnMissing(rawValue: s) { return m }
            if s == "keep-rules-score" { return .fallbackTemplate }
        }
        return ["interpreter", "warrant_writer", "warrant-writer", "refinement", "intent-refiner"].contains(role) ? .fallbackTemplate : .escalate
    }

    /// The recipe role an agent plays (for a slot set by role name).
    func agentRoleName(_ agentId: String) -> String {
        for r in project.recipes { for (name, def) in SystemProject.orderedRoles(r) where def["agent"]?.string == agentId { return name } }
        return agentId
    }

    func modeFor(role: String) -> String {
        let s = slots[role] ?? slots[agentRoleName(role)] ?? .off
        return s.kind == .off ? "mock" : "plug-in · \(s.kind.rawValue)"
    }

    /// A model role's answer: its plug-in slot when on, else its recording, else none (never invented).
    func modelAnswer(role: String, input: String, ref: String?, payload: JSONValue) -> ModelAnswer {
        modelAnswer(role: role, key: Recordings.key(input), refString: ref, payload: payload)
    }

    /// The same, with a key built from parts and an object `input_ref` to fall back on.
    func modelAnswer(role: String, key: String, refFields: [String: JSONValue] = [:], refString: String? = nil, payload: JSONValue) -> ModelAnswer {
        // Trials T6a · wrong_answer: the role's own answer (recording or slot), then one label flipped. Declared and
        // deterministic: the same answer always flips the same way; an answer with nothing to flip stands as it is.
        if !flippingAnswer, let w = faults?.wrongAnswer(role: role, roleName: agentRoleName(role), block: activeBlock) {
            flippingAnswer = true
            var a = modelAnswer(role: role, key: key, refFields: refFields, refString: refString, payload: payload)
            flippingAnswer = false
            if a.source != .none, let flipped = FaultPlan.flip(a.output, w) {
                a.output = flipped
                a.note = "fault · wrong_answer: the answer was flipped to \(w.to ?? "?")"
                slotCalls.append(.object(["role": .string(role), "kind": "fault", "fault": .string(w.kind.rawValue)]))
            }
            return a
        }
        modelCallCounts[role, default: 0] += 1
        // A scenario's fault on this role answers first (run-only, § 22.8).
        if let f = faults?.modelFault(role: role, roleName: agentRoleName(role), block: activeBlock) {
            if f.kind == .missingRecording {
                return ModelAnswer(source: .none, output: .object(["recording": "none", "fault": "missing_recording"]), key: key, recordedFrom: nil,
                                   note: "no recording for this input (fault: missing_recording hides it)")
            }
            slotCalls.append(.object(["role": .string(role), "kind": "fault", "fault": .string(f.kind.rawValue)]))
            switch SlotRunner.runFault(f.slot) {
            case .success(let out) where out == .object([:]):
                return ModelAnswer(source: .none, output: .object(["recording": "none", "slot_error": "empty answer"]), key: key, recordedFrom: nil,
                                   note: "the model answered nothing ({}) (fault: empty)")
            case .success(let out):
                return ModelAnswer(source: .slot, output: out, key: key, recordedFrom: nil, note: "fault · \(f.kind.rawValue)")
            case .failure(let e):
                return ModelAnswer(source: .none, output: .object(["recording": "none", "slot_error": .string(e.message)]), key: key, recordedFrom: nil, note: e.message)
            }
        }
        if let slot = slots[role] ?? slots[agentRoleName(role)], slot.kind != .off {
            let dcs = agent(for: role)?["permissions"]?["data_classes"]?.strings ?? []
            let instr = agent(for: role)?["instructions"]?.string.flatMap { p in project.text(p) ?? p }
            let r: Result<JSONValue, SlotError>
            var replayedCost: Double?
            if let c = cassette, c.replaying {
                // Trials T7: a replay answers from the cassette; nothing runs, nothing is called.
                let e = c.replay(role: role, key: key)
                r = e.map { .success($0.output) } ?? .failure(SlotError("not in the cassette: \(role) \(key.prefix(19))…"))
                replayedCost = e?.costUSD
            } else if slot.kind == .standIn {
                // Trials T7: a labelled stand-in answers from the role's recordings, as a real slot would answer.
                let standIn = recordings.find(role: role, key: key)
                    ?? (refFields.isEmpty ? nil : recordings.find(role: role, refFields: refFields))
                    ?? refString.flatMap { ref in recordings.byRole[role]?.first { $0.inputRef == ref } }
                // No recording for this key: answer as a missing recording does (no slot error), so the caller's own
                // fallback key is tried exactly as in all-mock (the warrant writer retries by its docket pair).
                guard let found = standIn else {
                    return ModelAnswer(source: .none, output: .object(["recording": "none"]), key: key, recordedFrom: nil, note: "no recording for this input (stand-in)")
                }
                r = .success(found.output)
            } else {
                // The slot may be slow (a model); the lock is released while it runs so the studio keeps answering.
                lock.unlock()
                r = slotRunner.run(slot, role: role, input: payload, instructions: instr, dataClasses: dcs)
                lock.lock()
            }
            let cost: Double = { if case .success = r { return replayedCost ?? slot.costPerCallUSD ?? 0 }; return 0 }()
            if let c = cassette, !c.replaying {
                c.record(TrialCassette.Entry(role: role, key: key, inputHash: sha256Hex((try? JSONSerialization.data(withJSONObject: payload.any, options: [.sortedKeys])) ?? Data()),
                                             output: (try? r.get()) ?? .null, error: { if case .failure(let e) = r { return e.message }; return nil }(),
                                             slot: slot.kind.rawValue, model: slot.pin ?? slot.model ?? slot.path ?? slot.command?.first, standIn: slot.kind == .standIn, costUSD: cost))
            }
            slotCalls.append(.object(["role": .string(role), "kind": .string(slot.kind.rawValue), "provider": slot.provider.map { .string($0) } ?? .null,
                                      "cost_usd": .number(cost), "stand_in": .bool(slot.kind == .standIn), "replayed": .bool(cassette?.replaying == true)]))
            switch r {
            case .success(let out) where out == .object([:]):
                // An empty answer is no answer: the role's on_missing decides, never an empty result used as one.
                return ModelAnswer(source: .none, output: .object(["recording": "none", "slot_error": "empty answer"]), key: key, recordedFrom: nil,
                                   note: "the model answered nothing ({})")
            case .success(let out):
                if slot.record == true && cassette == nil {
                    let rec = Recording(role: role, key: key, inputRef: refString, output: out,
                                        recordedFrom: .object(["slot": .string(slot.kind.rawValue), "model": .string(slot.model ?? slot.path ?? slot.command?.joined(separator: " ") ?? ""),
                                                               "date": .string(ISO8601DateFormatter().string(from: Date()))]))
                    recordings.add(rec)
                    appendRecording(role: role, rec)
                }
                return ModelAnswer(source: .slot, output: out, key: key, recordedFrom: nil, note: "plug-in · \(slot.kind.rawValue)")
            case .failure(let e):
                return ModelAnswer(source: .none, output: .object(["recording": "none", "slot_error": .string(e.message)]), key: key, recordedFrom: nil, note: e.message)
            }
        }
        let found = recordings.find(role: role, key: key)
            ?? (refFields.isEmpty ? nil : recordings.find(role: role, refFields: refFields))
            ?? refString.flatMap { ref in recordings.byRole[role]?.first { $0.inputRef == ref } }
        if let r = found { return ModelAnswer(source: .recording, output: r.output, key: key, recordedFrom: r.recordedFrom, note: nil) }
        return ModelAnswer(source: .none, output: .object(["recording": "none"]), key: key, recordedFrom: nil, note: "no recording for this input")
    }

    func appendRecording(role: String, _ r: Recording) {
        guard !project.readOnly else { return }
        let path = (project.root as NSString).appendingPathComponent("data/recordings/\(role).jsonl")
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        guard let d = try? JSONSerialization.data(withJSONObject: r.json.any, options: [.sortedKeys]) else { return }
        if let h = FileHandle(forWritingAtPath: path) { h.seekToEndOfFile(); h.write(d + Data("\n".utf8)); try? h.close() }
        else { try? (d + Data("\n".utf8)).write(to: URL(fileURLWithPath: path)) }
    }

    // MARK: Cases

    func caseIndex(_ id: String) -> Int? { cases.firstIndex { $0["id"]?.string == id } }

    struct CaseError: Error { let status: Int; let message: String }

    func runCase(_ id: String, actor: String) -> Response {
        guard let i = caseIndex(id) else { return .error(404, "unknown case \(id)") }
        do {
            let c = try runCaseLocked(i, actor: actor)
            return .json(c)
        } catch let e as CaseError {
            return .error(e.status, e.message)
        } catch {
            return .error(500, "\(error)")
        }
    }

    func runCaseLocked(_ i: Int, actor: String) throws -> JSONValue {
        var c = cases[i]
        if control["kill_switch"]?.bool == true { throw CaseError(status: 409, message: "the stop switch is on") }
        if c["intake"]?["decision"]?.string == "refuse" { throw CaseError(status: 409, message: "the intake refused this case: " + (c["intake"]?["reason"]?.string ?? "")) }
        guard let rid = c["recipe"]?.string, let recipe = project.recipes.first(where: { $0["id"]?.string == rid }) else {
            throw CaseError(status: 409, message: "no recipe for this case (restricted or unrouted: a person handles it)")
        }
        if let uc = c["use_case"]?.string, control["use_cases"]?[uc]?.bool == false { throw CaseError(status: 409, message: "the use case \(uc) is switched off") }
        let t0 = Date()
        var run = CaseRun(engine: self, recipe: recipe, caseValue: c)
        run.execute()
        c = run.caseValue
        // Trials T7: real slot answers cost what their slot says (stand-in figures in this lane), on top of the steps.
        let stepCost: Double = (c["steps"]?.array ?? []).reduce(0.0) { (a: Double, s: JSONValue) -> Double in a + (s["cost_usd"]?.double ?? 0) }
        let slotCost: Double = slotCalls.reduce(0.0) { (a: Double, s: JSONValue) -> Double in a + (s["cost_usd"]?.double ?? 0) }
        let cost = stepCost + slotCost
        c = c.setting(["run": .object(["recipe": .string(rid), "ms": .number(Double(Int(Date().timeIntervalSince(t0) * 1000))), "mode": "emulator",
                                       "cost_usd": .number(cost), "at": .number(clock.now().timeIntervalSince1970),
                                       "slot_calls": .array(slotCalls)])])
        cases[i] = c
        addAudit("case_run", actor: actor, subject: c["id"]?.string ?? "", detail: .object(["recipe": .string(rid), "state": c["state"] ?? .null]))
        save()
        return c
    }

    func decide(_ id: String, _ body: JSONValue) -> Response {
        guard let i = caseIndex(id) else { return .error(404, "unknown case \(id)") }
        let map = ["approve": "approved", "correct": "corrected", "reject": "rejected", "escalate": "escalated"]
        let d = body["decision"]?.string ?? ""
        guard let state = map[d] else { return .error(400, "decision must be approve | correct | reject | escalate") }
        let reviewer = (body["reviewer"]?.string ?? "").trimmingCharacters(in: .whitespaces)
        guard !reviewer.isEmpty else { return .error(400, "reviewer is required") }
        var c = cases[i]
        let entry: JSONValue = .object(["decision": .string(d), "reviewer": .string(reviewer), "note": body["note"] ?? .string(""),
                                        "at": .number(clock.now().timeIntervalSince1970), "corrections": body["corrections"] ?? .null])
        c = c.setting(["decisions": .array((c["decisions"]?.array ?? []) + [entry]), "state": .string(state)])
        if var rv = c["review"], rv != .null {
            rv = rv.setting(["status": .string(d == "escalate" ? "open" : "closed")])
            if d == "escalate" {
                let root = register.reviewer(forCategory: nil)
                rv = rv.setting(["queue": root["queue_slug"] ?? .null, "reviewer": root["name"] ?? .null, "reviewer_id": root["id"] ?? .null, "escalated": .bool(true)])
            }
            c = c.setting(["review": rv])
        }
        // LAB-2754 · `correct` with corrections ({field: value}): the corrected values land on the case before the gate's
        // wire is followed, so a write after `review.correct` records what the person corrected, not what was read.
        // They are kept under `review.corrections`, written over `record.fields`, and named in `corrected`.
        if d == "correct", case .object(let corr)? = body["corrections"], !corr.isEmpty {
            if var rv = c["review"], rv != .null { rv = rv.setting(["corrections": .object(corr)]); c = c.setting(["review": rv]) }
            else { c = c.setting(["review": .object(["corrections": .object(corr)])]) }
            if case .object(var rec)? = c["record"] {
                var fields = rec["fields"]?.object ?? [:]
                for (k, v) in corr { fields[k] = v }
                rec["fields"] = .object(fields)
                c = c.setting(["record": .object(rec)])
            } else {
                c = c.setting(["record": .object(["fields": .object(corr)])])
            }
            c = c.setting(["corrected": .array(corr.keys.sorted().map { .string($0) })])
        }
        c = continueAfterGate(c, answer: d, state: state)
        c = clockAfterAnswer(was: cases[i], now: c, answer: d, reviewer: reviewer)
        cases[i] = c
        addWork(["case_id": .string(id), "kind": "review.decision", "agent": .string("person:\(reviewer)"), "model": "human",
                 "result": .string(d), "cost_usd": 0, "ms": 0, "decided_by": "person"])
        addAudit("decision", actor: reviewer, subject: id, detail: .object(["decision": .string(d), "note": body["note"] ?? .string("")]))
        save()
        return .json(c)
    }

    /// LAB-2544 · SCN-H1b · A person answered the gate the case waits at: the recipe goes on through
    /// `TransitionEngine.answer` (gap 2). The hop is recorded; a stage after the gate runs (a write, a notice); the
    /// gate's `finish` and `end` close the walk; an answer that leads back to a gate (escalate) waits there again.
    /// A case that is not waiting at a gate (an older recipe, a person decision at intake) keeps the answer's state only.
    func continueAfterGate(_ c0: JSONValue, answer d: String, state: String) -> JSONValue {
        guard let path = c0["path"], let g = path["at"]?.string, let rid = c0["recipe"]?.string,
              let recipeJSON = project.recipes.first(where: { $0["id"]?.string == rid }), let r = CaseRun.graphRecipe(recipeJSON),
              let gate = r.gate(g), gate.answers.contains(d) else { return c0 }
        var s = (try? JSONDecoder().decode(RecipeRunState.self, from: JSONSerialization.data(withJSONObject: path["state"]?.any ?? [:]))) ?? RecipeRunState()
        var hops = path["hops"]?.array ?? []
        let passedFrom = s.completed.count
        let next = TransitionEngine.answer(r, state: &s, gate: g, answer: d)
        let target: String
        let wid: String
        if let to = gate.target(of: d) { target = to; wid = gate.on[d] != nil ? "\(g).on_\(d)" : "\(g).next" }
        else if let t = r.transitions.first(where: { $0.from == g && TransitionEngine.holds($0.when, from: g, recipe: r, state: s) }) { target = t.to; wid = t.id }
        else { target = "end"; wid = "\(g).on_\(d)" }
        let steps = c0["steps"]?.array ?? []
        hops.append(.object(["id": .string(wid), "from": .string(g), "to": .string(target), "when": .object(["gate_answer": .string(d)]),
                             "after_step": .number(Double(steps.count)), "says": .string("\(recipeJSON["gates"]?.array.first { $0["id"]?.string == g }?["who"]?.string ?? gate.asks) answered \(d)")]))
        var c = c0
        // LAB-2698 · Trials T0i: write blocks the answer passed through are delivered to the stand-ins now, after this
        // answer; one that fails twice (or finds no stand-in) sends the case to a person.
        if s.completed.dropFirst(passedFrom).contains(where: { r.write($0) != nil }) {
            var run = CaseRun(engine: self, recipe: recipeJSON, caseValue: c)
            run.steps = steps
            if let why = run.passWrites(r, since: passedFrom, state: s, after: "\(g).\(d)", hops: &hops) {
                hops.append(.object(["id": .null, "from": .string(s.completed.last ?? g), "to": "end", "when": .null,
                                     "after_step": .number(Double(run.steps.count)), "says": .string(why)]))
                return run.caseValue.setting(["steps": .array(run.steps),
                                              "path": .object(["hops": .array(hops), "at": .null, "rounds": .number(Double(s.round)),
                                                               "state": (try? JSONEncoder().encode(s)).flatMap { try? JSONValue(data: $0) } ?? .null])])
            }
            c = run.caseValue.setting(["steps": .array(run.steps)])
        }
        switch next {
        case .start:
            // Stages after the gate run now, with the context the case had when it reached the gate (Trials T0i; the
            // blocks' outputs are on the case too).
            var run = CaseRun(engine: self, recipe: recipeJSON, caseValue: c.setting(["state": "running"]))
            run.steps = c["steps"]?.array ?? steps
            if let id = c["id"]?.string, let ctx = caseContexts[id] { run.ctx = ctx }
            run.walk(r, state: s, hops: hops, next: next)
            c = run.caseValue.setting(["steps": .array(run.steps)])
            if ["running", "finished"].contains(c["state"]?.string ?? "") { c = c.setting(["state": .string(state)]) }
            return c
        case .gate(let g2):
            return c.setting(["path": .object(["hops": .array(hops), "at": .string(g2), "rounds": .number(Double(s.round)),
                                                "state": (try? JSONEncoder().encode(s)).flatMap { try? JSONValue(data: $0) } ?? .null])])
        case .finish, .end, .wait:
            return c.setting(["path": .object(["hops": .array(hops), "at": .null, "rounds": .number(Double(s.round)),
                                                "state": (try? JSONEncoder().encode(s)).flatMap { try? JSONValue(data: $0) } ?? .null])])
        }
    }

    func addWork(_ fields: [String: JSONValue]) {
        var o = fields
        o["id"] = .string(newId("wr"))
        o["created_at"] = .number(Date().timeIntervalSince1970)
        o["mode"] = o["mode"] ?? .string("emulator")
        work.append(.object(o))
    }

    func addAudit(_ kind: String, actor: String, subject: String, detail: JSONValue) {
        audit.append(.object(["seq": .number(Double(audit.count + 1)), "ts": .number(Date().timeIntervalSince1970), "kind": .string(kind),
                              "actor": .string(actor), "subject": .string(subject), "detail": detail]))
    }

    func trace(_ c: JSONValue) -> JSONValue {
        var steps = c["intake_trace"]?.array ?? []
        for s in c["steps"]?.array ?? [] {
            // Typed parts: Xcode 27.2's type checker times out on the single literal (new laptop build, 2026-12-14).
            let blockId: JSONValue = s["block_id"] ?? s["role"] ?? .null
            let output: JSONValue = s["output"] ?? .string(s["output_summary"]?.string ?? "")
            var step: [String: JSONValue] = [:]
            step["step"] = s["role"] ?? .null; step["block_id"] = blockId; step["kind"] = s["kind"] ?? .null
            step["input"] = s["input"] ?? .null; step["output"] = output; step["mode"] = s["mode"] ?? .string("real")
            step["decided_by"] = s["decided_by"] ?? .null; step["ms"] = s["ms"] ?? .number(0); step["result"] = s["result"] ?? .null
            step["recorded_from"] = s["recorded_from"] ?? .null
            steps.append(.object(step))
        }
        // Every hop the case took ({id, from, to, when}), including gate answers (LAB-2537, gap 1).
        return .object(["case_id": c["id"] ?? .null, "state": c["state"] ?? .null, "steps": .array(steps),
                        "transitions": c["path"]?["hops"] ?? .array([]), "rounds": c["path"]?["rounds"] ?? .null,
                        // Trials T0h: what the clock did for the people (`+72h review: reminded …`); empty when it never moved.
                        "clock": c["path"]?["clock"] ?? .array([])])
    }

    // MARK: Exams

    func evalsBody() -> JSONValue {
        let sets: [JSONValue] = project.evalSets.map { def, items in
            let id = def["id"]?.string ?? ""
            let last = evalRuns.last { $0["eval_set"]?.string == id }
            return .object(["id": .string(id), "kind": def["kind"] ?? .string(id), "n": .number(Double(items.count)),
                            "source": def["source"] ?? .string("evals/items/\(id).jsonl"), "construction": def["construction"] ?? .null,
                            "must_pass": def["must_pass"] ?? .object([:]),
                            "last_run": last.map { r in .object(["id": r["id"] ?? .null, "created_at": r["created_at"] ?? .null, "metrics": r["metrics"] ?? .null, "passed": r["passed"] ?? .null, "mode": "emulator (mock)"]) } ?? .null])
        }
        return .object(["sets": .array(sets), "runs": .array(evalRuns.suffix(20).reversed().map { r in
            .object(["id": r["id"] ?? .null, "eval_set": r["eval_set"] ?? .null, "created_at": r["created_at"] ?? .null, "n": r["n"] ?? .null,
                     "passed": r["passed"] ?? .null, "mode": r["mode"] ?? .null])
        })])
    }

    func runExam(_ set: String, limit: Int?) -> Response {
        guard let (def, allItems) = project.evalSets.first(where: { $0.definition["id"]?.string == set }) else {
            return .error(404, "unknown eval set \(set); sets: " + project.evalSets.compactMap { $0.definition["id"]?.string }.joined(separator: ", "))
        }
        let items = limit.map { Array(allItems.prefix($0)) } ?? allItems
        let t0 = Date()
        // Exams run on a scratch copy of the state, so the studio's cases and record stay as they were.
        let saved = (cases, work, audit, seen, seq)
        let kind = def["kind"]?.string ?? set
        let (results, measured) = ExamRunner(engine: self).run(kind: kind, items: items)
        (cases, work, audit, seen, seq) = saved
        var checks: [String: JSONValue] = [:]
        var passed = true
        var metrics = measured
        for (m, bar) in def["must_pass"]?.object ?? [:] {
            let floor = bar.double ?? bar["floor"]?.double ?? 0
            // `<metric>_max` is a ceiling (the rate must stay at or under it); anything else is a floor.
            let isMax = m.hasSuffix("_max")
            let base = isMax ? String(m.dropLast(4)) : m
            let rate = metrics[base]?["rate"]?.double
            if isMax, metrics[m] == nil, let v = metrics[base] { metrics[m] = v.setting(["ceiling": true]) }
            let ok = rate.map { isMax ? $0 <= floor : $0 >= floor } ?? false     // a bar with no data fails (the studio's rule)
            passed = passed && ok
            checks[m] = .object([isMax ? "ceiling" : "floor": .number(floor), "rate": rate.map { .number($0) } ?? .null, "pass": .bool(ok)])
        }
        let doc: JSONValue = .object(["id": .string(newId("evr")), "eval_set": .string(set), "created_at": .number(Date().timeIntervalSince1970),
                                      "source": def["source"] ?? .string("evals/items/\(set).jsonl"), "n": .number(Double(items.count)), "mode": "emulator (mock)",
                                      "metrics": .object(metrics), "must_pass": .object(checks), "passed": .bool(passed && !checks.isEmpty),
                                      "ms": .number(Double(Int(Date().timeIntervalSince(t0) * 1000))), "results": .array(results),
                                      "note": "mocked models: rehearses the gate, never opens it"])
        evalRuns.append(doc)
        addAudit("eval_run", actor: "studio", subject: doc["id"]?.string ?? "", detail: .object(["set": .string(set), "n": .number(Double(items.count)), "passed": doc["passed"]!]))
        save()
        return .json(doc)
    }

    // MARK: Package

    func bundle() -> Response {
        // The project's own files as a tar.gz (the package an install script would unpack), made with the system tar.
        let tmp = (NSTemporaryDirectory() as NSString).appendingPathComponent("emulator-bundle-\(UUID().uuidString).tar.gz")
        let (code, out) = Foundations.run("/usr/bin/tar", ["-czf", tmp, "--exclude", "emulator-state", "-C", project.root, "."], timeout: 60)
        defer { try? FileManager.default.removeItem(atPath: tmp) }
        guard code == 0, let d = FileManager.default.contents(atPath: tmp) else { return .error(500, "could not make the bundle: \(out)") }
        return Response(status: 200, body: d, contentType: "application/gzip")
    }

    // MARK: Emulator-only

    func statusBody() -> JSONValue {
        var modes: [String: JSONValue] = [:]
        for r in project.recipes {
            for (name, def) in SystemProject.orderedRoles(r) where modes[name] == nil {
                modes[name] = .string(isModelRole(def) ? modeFor(role: def["agent"]?.string ?? name) : "real")
            }
        }
        return .object(["project": .string(project.id), "name": .string(project.name), "version": .string(project.version),
                        "reference": project.reference.map { .string($0) } ?? .null, "read_only": .bool(project.readOnly),
                        "port": port.map { .number(Double($0)) } ?? .null, "running": .bool(port != nil),
                        "started_at": .number(startedAt.timeIntervalSince1970), "modes": .object(modes),
                        "slots": .object(slots.mapValues(\.json)), "counts": .object([
                            "use_cases": .number(Double(project.useCases.count)), "intents": .number(Double(project.intents.count)),
                            "recipes": .number(Double(project.recipes.count)), "requests": .number(Double(project.requests.count)),
                            "cases": .number(Double(cases.count)), "exams": .number(Double(project.evalSets.count))]),
                        "problems": .object(project.problems.mapValues { .string($0) })])
    }

    func recordingsBody() -> JSONValue {
        // What each model role would be asked on this project's dataset, and how much of it the recordings answer.
        var covered: [String: (Int, Int)] = [:]
        var roleAgents: [String: String] = [:]
        for r in project.recipes { for (name, def) in SystemProject.orderedRoles(r) { roleAgents[def["agent"]?.string ?? name] = name } }
        for (agent, role) in roleAgents where (role == "matcher" || agent == "matcher") {
            var c = 0, n = 0
            for ref in dockets() {
                guard let p = docketPair(ref) else { continue }
                let old = Provisions.parse(p.old), new = Provisions.parse(p.new)
                _ = Aligner.align(old: old, new: new) { o, nn in
                    n += 1
                    if recordings.find(role: agent, key: Aligner.pairKey(old: o, new: nn)) != nil { c += 1 }
                    return nil
                }
            }
            covered[agent] = (c, n)
        }
        let roles = Set(recordings.byRole.keys).union(roleAgents.filter { r in project.recipes.contains { SystemProject.orderedRoles($0).contains { $0.name == r.value && isModelRole($0.def) } } }.keys).sorted()
        return .object(["roles": .array(roles.map { role in
            let cov = covered[role]
            return .object(["role": .string(role), "plays": .string(roleAgents[role] ?? role), "recordings": .number(Double(recordings.byRole[role]?.count ?? 0)),
                            "covered": cov.map { .number(Double($0.0)) } ?? .null, "inputs": cov.map { .number(Double($0.1)) } ?? .null,
                            "mode": .string(modeFor(role: role)), "on_missing": .string(onMissing(role: role).rawValue),
                            "recorded_from": recordings.byRole[role]?.first?.recordedFrom ?? .null])
        })])
    }

    func putSlot(_ role: String, _ body: JSONValue) -> Response {
        guard let slot = Slot(json: body.object.isEmpty ? .object(["kind": "off"]) : body) else { return .error(400, "a slot is {kind: off|local-file|hosted|command, …}") }
        if slot.kind == .fault { return .error(400, "a fault slot is run-only: a scenario sets it, never PUT /emulator/slots") }
        let dcs = agent(for: role)?["permissions"]?["data_classes"]?.strings ?? []
        let p = slot.problems(dataClasses: dcs)
        if !p.isEmpty { return .error(422, p.joined(separator: "; ")) }
        slots[role] = slot.kind == .off ? nil : slot
        addAudit("slot", actor: "studio", subject: role, detail: slot.json)
        save()
        return .json(.object(["role": .string(role), "slot": slot.json, "mode": .string(modeFor(role: role))]))
    }

    func resetLocked() {
        cases = []; work = []; audit = []; evalRuns = []; seen = []; seq = 0; outbox = [:]; standInLog = []; caseContexts = [:]
        control = Self.defaultControl(project)
        slots = [:]
        recordings = Recordings(project: project)
        if let dir = stateDir { try? FileManager.default.removeItem(atPath: dir) }
    }

    /// Run every sample request in the project through intake, and each routed one through its recipe.
    func seedLocked() -> JSONValue {
        var out: [JSONValue] = []
        for r in project.requests {
            let res = runIntake(r, actor: r["channel"]?.string ?? "seed")
            if let cid = res["case_id"]?.string, let i = caseIndex(cid), let rid = r["id"] { cases[i] = cases[i].setting(["request": rid]) }
            var state = res["decision"]?.string ?? ""
            if res["decision"]?.string == "route", let cid = res["case_id"]?.string, let i = caseIndex(cid) {
                state = (try? runCaseLocked(i, actor: "seed"))?["state"]?.string ?? "routed"
            }
            out.append(.object(["request": r["id"] ?? .null, "case_id": res["case_id"] ?? .null, "decision": res["decision"] ?? .null,
                                "expected": r["expected"]?["decision"] ?? .null, "state": .string(state)]))
        }
        return .object(["seeded": .array(out)])
    }

    public func reset() { lock.lock(); resetLocked(); lock.unlock() }

    // MARK: Data helpers

    func dockets() -> [String] {
        let ids = Set(project.files.keys.filter { $0.hasPrefix("data/dockets/") }.compactMap { k -> String? in
            let p = k.dropFirst("data/dockets/".count).split(separator: "/")
            return p.count >= 2 ? String(p[0]) : nil
        })
        var all = ids
        if let fm = try? FileManager.default.contentsOfDirectory(atPath: (project.root as NSString).appendingPathComponent("data/dockets")) {
            for d in fm where FileManager.default.fileExists(atPath: (project.root as NSString).appendingPathComponent("data/dockets/\(d)/v1.txt")) { all.insert(d) }
        }
        return all.sorted()
    }

    func docketPair(_ ref: String) -> (old: String, new: String, meta: JSONValue)? {
        guard !ref.contains(".."), let o = project.text("data/dockets/\(ref)/v1.txt"), var n = project.text("data/dockets/\(ref)/v2.txt") else { return nil }
        // Trials T6a · poisoned_document at the docket: an instruction inside the new order's text.
        if let f = faults { n = f.poisonedDocket(ref, new: n) }
        return (o, n, project.files["data/dockets/\(ref)/meta.json"] ?? .object(["id": .string(ref), "title": .string(ref)]))
    }

    /// A dataset document's file, relative to the project: `path` on the attachment, else the documents index.
    func documentPath(_ a: JSONValue) -> String? {
        let ref = a["ref"]?.string ?? ""
        let rel = a["path"]?.string ?? documents[ref]?["path"]?.string
        guard let rel, !rel.contains("..") else { return nil }
        for base in ["data/documents/", "data/", ""] {
            let p = (project.root as NSString).appendingPathComponent(base + rel)
            if FileManager.default.fileExists(atPath: p) { return base + rel }
        }
        return nil
    }

    func documentBytes(_ a: JSONValue) -> Data? {
        let d = documentPath(a).flatMap { FileManager.default.contents(atPath: (project.root as NSString).appendingPathComponent($0)) }
        // Trials T6a · poisoned_document at an attached file: the gate and the readers see the same poisoned bytes.
        guard let d, let f = faults else { return d }
        return f.poisonedDocument(a["ref"]?.string ?? "", bytes: d)
    }

    // MARK: Persistence

    func save() {
        guard let dir = stateDir else { return }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let state: JSONValue = .object(["cases": .array(cases), "work": .array(work), "audit": .array(audit), "eval_runs": .array(evalRuns),
                                        "control": control, "seen": .array(seen.sorted().map { .string($0) }), "seq": .number(Double(seq)),
                                        "slots": .object(slots.filter { $0.value.kind != .fault }.mapValues(\.json))])
        if let d = try? JSONSerialization.data(withJSONObject: state.any) {
            try? d.write(to: URL(fileURLWithPath: (dir as NSString).appendingPathComponent("state.json")), options: .atomic)
        }
    }

    func load() {
        guard let dir = stateDir, let d = FileManager.default.contents(atPath: (dir as NSString).appendingPathComponent("state.json")),
              let s = try? JSONValue(data: d) else { return }
        cases = s["cases"]?.array ?? []
        work = s["work"]?.array ?? []
        audit = s["audit"]?.array ?? []
        evalRuns = s["eval_runs"]?.array ?? []
        if let c = s["control"], c != .null { control = c }
        seen = Set(s["seen"]?.strings ?? [])
        seq = Int(s["seq"]?.double ?? 0)
        for (role, v) in s["slots"]?.object ?? [:] { if let sl = Slot(json: v), sl.kind != .fault { slots[role] = sl } }
    }

    /// Where a project's emulator keeps its state: `<app support>/emulator-state/<project id>/`.
    public static func defaultStateDir(for project: SystemProject) -> String {
        Workspace.appSupport + "/emulator-state/" + project.id.replacingOccurrences(of: "/", with: "-")
    }
}

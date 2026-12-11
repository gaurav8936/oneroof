import Foundation

// LAB-2613 · V2 F4a · The graph executor. A system recipe with stages and transitions runs by its transitions, through
// the same TransitionEngine the Factory uses, not in stage order: each block runs its part, writes `<stage>.result` and
// every output it declares into the run state, and the first transition whose condition holds says where the case goes
// next. A gate pauses the case where a person answers (POST /cases/{id}/decision continues it, LAB-2544). Every hop is
// recorded as {id, from, to, when} (gap 1, SCN-H1a), so the path level can assert which wires fired.
//
// The run state, the hops and the gate the case waits at live on the case under `path`, so a decision continues the
// walk where it stopped.
//
// LAB-2615 · A command block: a code part a designer invented runs as any executable on the plug-in slot contract (one
// JSON request on stdin, one JSON answer on stdout): `{role, input: {case, outputs, block}}` in, `{result, outputs,
// summary}` out. A command that does not answer follows the block's `on_missing` (escalate by default).

extension CaseRun {
    /// A recipe the executor can walk: stages, and at least one transition. Nil = run its roles in order (older files).
    static func graphRecipe(_ recipe: JSONValue) -> RecipeV2? {
        guard !(recipe["transitions"]?.array ?? []).isEmpty, var r = try? RecipeV2.from(tree: recipe), !r.stages.isEmpty else { return nil }
        // System recipes give their budget per case (`per_case_usd`); the engine's own reads `dollars`.
        if let usd = recipe["budget"]?["per_case_usd"]?.double, recipe["budget"]?["dollars"] == nil { r.budget.dollars = usd }
        return r
    }

    /// The role definition for a stage, with its role name.
    func roleDef(_ r: RecipeV2, stage: String) -> (name: String, def: JSONValue) {
        let st = r.stage(stage)
        let name = st?.role ?? st?.group.flatMap { r.group($0)?.role } ?? stage
        let def = recipe["roles"]?[name] ?? SystemProject.orderedRoles(recipe).first { $0.name == name }?.def ?? .object([:])
        return (name, def.merging(["role": .string(name)]))
    }

    /// A block's `on_missing`: the recipe's role (per block) first, then its agent's, then the default.
    func onMissing(_ role: String, _ def: JSONValue) -> OnMissing {
        if let s = def["on_missing"]?.string {
            if let m = OnMissing(rawValue: s) { return m }
            if s == "keep-rules-score" { return .fallbackTemplate }
        }
        if def["command"] != nil || def["kind"]?.string == "command" { return .escalate }
        return engine.onMissing(role: agentId(role, def))
    }

    mutating func walk(_ r: RecipeV2) {
        // A fresh run: no outputs carried from an earlier run of this case, no context kept for a gate (Trials T0i).
        caseValue = caseValue.setting(["outputs": .null])
        if let id = caseValue["id"]?.string { engine.caseContexts[id] = nil }
        var s = RecipeRunState()
        walk(r, state: s, hops: [], next: Self.start(r, state: &s))
    }

    /// Where a system recipe starts: the stages no wire leads to (a gate's answers included), in file order, so the
    /// order the stages are written in never decides the path. A recipe that is all loop starts where the engine says.
    static func start(_ r: RecipeV2, state s: inout RecipeRunState) -> TransitionEngine.Next {
        var incoming = Set(r.transitions.filter { $0.from != $0.to }.map(\.to))
        for g in r.gates { for a in g.answers { if let t = g.target(of: a) { incoming.insert(t) } } }
        let roots = r.stages.filter { !incoming.contains($0.id) && $0.waitsFor.isEmpty }.map(\.id)
        guard !roots.isEmpty else { return TransitionEngine.start(r, state: &s) }
        s.active = roots
        return .start(roots)
    }

    /// Walk on from `next` (a run's start, or where a gate's answer sent it).
    mutating func walk(_ r: RecipeV2, state start: RecipeRunState, hops startHops: [JSONValue], next first: TransitionEngine.Next) {
        var s = start
        var hops = startHops
        var next = first
        runOutputs = s.outputs
        var guardSteps = 0
        // Stages started together run one after another (the emulator is one thread); the rest wait here.
        var queued: [String] = []
        loop: while guardSteps < 200 {
            guardSteps += 1
            if case .wait = next, !queued.isEmpty { next = .start([queued.removeFirst()]) }
            switch next {
            case .start(let ids):
                guard let stage = ids.first else { next = .end("nothing to start"); continue }
                queued += ids.dropFirst().filter { !queued.contains($0) }
                // One block at a time (joins wait in the engine's own `pending`).
                let before = steps.count
                runBlock(r, stage: stage)
                let mine = steps[before...].filter { $0["block_id"]?.string == stage }
                let result = mine.last?["result"]?.string ?? (stopped && caseValue["state"]?.string == "failed" ? "failed" : "ok")
                record(r, stage: stage, result: result, steps: Array(mine), into: &s)
                if caseValue["state"]?.string == "failed" && result == "failed" {
                    hops.append(hop(id: nil, from: stage, to: "end", when: nil, says: caseValue["error"]?.string, after: steps.count))
                    break loop
                }
                // Which wire fires: the first outgoing transition whose condition holds (what `after` takes).
                let fired = TransitionEngine.overBudget(r, s) == nil
                    ? r.transitions.first { $0.from == stage && TransitionEngine.holds($0.when, from: stage, recipe: r, state: s) } : nil
                let passedFrom = s.completed.count
                next = TransitionEngine.after(r, state: &s, finished: stage)
                if let t = fired { hops.append(hop(id: t.id, from: t.from, to: t.to, when: t.when, says: t.says, after: steps.count)) }
                // Trials T0i: write blocks the transitions passed through go to the stand-ins now, after this stage.
                if let why = passWrites(r, since: passedFrom + 1, state: s, after: stage, hops: &hops) { next = .end(why) }
            case .gate(let g):
                arriveAtGate(g)
                // Trials T0i: the case's working context waits with it, for the stages and writes after the gate.
                if let id = caseValue["id"]?.string { engine.caseContexts[id] = ctx }
                caseValue = caseValue.setting(["path": pathValue(hops, s, at: g)])
                return
            case .finish:
                if hops.last?["to"]?.string != "finish" { hops.append(hop(id: nil, from: s.completed.last ?? "", to: "finish", when: nil, says: nil, after: steps.count)) }
                // D95: a builder recipe's finish line, played by the rig's recorded verdict. FAIL goes back to its
                // `on_fail` stage while rounds are left (TransitionEngine.finishFailed), else the run ends there.
                if let argv = engine.builderStandIns?.finishLines[r.id], !r.finishCheck.isEmpty {
                    let (pass, reason) = finishLine(r, argv: argv, state: s)
                    if !pass {
                        next = TransitionEngine.finishFailed(r, state: &s, reason: reason)
                        if case .start(let ids) = next { hops.append(hop(id: nil, from: "finish", to: ids.first ?? "", when: nil, says: reason, after: steps.count)) }
                        continue loop
                    }
                }
                if caseValue["state"]?.string == "running" { caseValue = caseValue.setting(["state": "finished"]) }
                break loop
            case .end(let why):
                if let over = TransitionEngine.overBudget(r, s) {
                    // Over the recipe's budget: the run stops and a person looks (fail safe), saying why.
                    hops.append(hop(id: nil, from: s.completed.last ?? "", to: "end", when: nil, says: over, after: steps.count))
                    route(to: engine.register.reviewer(forCategory: nil), escalated: true, items: caseValue["review"]?["items"]?.array ?? [], reason: over)
                    break loop
                }
                hops.append(hop(id: nil, from: s.completed.last ?? "", to: "end", when: nil, says: why, after: steps.count))
                // D95: a builder run that ends short of its finish line is a failed run the owner sees on the Factory board
                // (`FactoryRunner.act`: `.end` → failed): the case goes to the root reviewer with the reason, never silently.
                if r.kind == .builder, caseValue["review"] == nil || caseValue["review"] == .null {
                    route(to: engine.register.reviewer(forCategory: nil), escalated: true, items: [], reason: "the builder run ended short of its finish line: " + why)
                    break loop
                }
                // A case already with a person (an on_missing escalation) stays there; anything else failed.
                if caseValue["state"]?.string == "running" || caseValue["review"] == nil || caseValue["review"] == .null {
                    if caseValue["state"]?.string != "failed" { caseValue = caseValue.setting(["state": "failed", "error": .string(why)]) }
                }
                break loop
            case .wait:
                hops.append(hop(id: nil, from: s.completed.last ?? "", to: "end", when: nil, says: "nothing left to run", after: steps.count))
                break loop
            }
        }
        caseValue = caseValue.setting(["path": pathValue(hops, s, at: nil)])
    }

    /// The case waits at a gate: with the reviewer the router chose, else (no router ran) the root reviewer.
    mutating func arriveAtGate(_ g: String) {
        if caseValue["review"] == nil || caseValue["review"] == .null {
            route(to: engine.register.reviewer(forCategory: nil), escalated: true, items: [], reason: "reached \(g) with no reviewer chosen: the root reviewer")
        }
        if caseValue["state"]?.string == "running" || caseValue["state"]?.string == "failed" { caseValue = caseValue.setting(["state": "needs_review"]) }
    }

    /// Run one block's part.
    mutating func runBlock(_ r: RecipeV2, stage: String) {
        let (name, def) = roleDef(r, stage: stage)
        block = stage
        engine.activeBlock = stage
        answered = [:]
        stopped = false
        let kind = (def["kind"]?.string ?? name).replacingOccurrences(of: "-", with: "_")
        run(kind: kind, role: name, def: def)
    }

    /// `<stage>.result` and every declared output into the run state; the money and minutes the block spent.
    mutating func record(_ r: RecipeV2, stage: String, result: String, steps mine: [JSONValue], into s: inout RecipeRunState) {
        s.outputs["\(stage).result"] = result
        let out = mine.last?["output"] ?? .null
        var carried: [String: JSONValue] = [:]
        for name in r.stage(stage)?.outputs ?? [] where name != "result" {
            let v = answered[name] ?? out[name] ?? alias(name, stage: stage, output: out)
            if let v, let text = Self.outputText(v) { s.outputs["\(stage).\(name)"] = text }
            if let v, v != .null { carried["\(stage).\(name)"] = v }
        }
        // Trials T0i: the outputs as produced, on the case (a write's fields and a post-gate stage read them).
        carry(carried)
        if let v = mine.last?["verdict"]?.string ?? out["verdict"]?.string { s.verdicts[stage] = v.uppercased() }
        s.dollars += mine.reduce(0) { $0 + ($1["cost_usd"]?.double ?? 0) }
        s.minutes += mine.reduce(0) { $0 + ($1["ms"]?.double ?? 0) } / 60_000
        runOutputs = s.outputs
    }

    /// Outputs a part writes under another name: the warrant is the interpreter's text, the queue is the router's.
    func alias(_ name: String, stage: String, output: JSONValue) -> JSONValue? {
        switch name {
        case "warrant": return caseValue["warrant"]?["text"] ?? output["text"]
        case "queue": return caseValue["review"]?["queue"]
        // LAB-3071: the documents router's queues (queue → review items), as it routed them.
        case "queues": return caseValue["review"]?["queues"]
        case "verified": return output["verified"]
        // LAB-3071: the citation prover marks the fields in place (proved: EXACT · VALUE_IN_SPAN · NONE); its `proved`
        // output is those fields, so a step after it (and the DAG runner in Factory › Agent run) reads them.
        case "proved": return ctx.fields.isEmpty ? nil : .array(ctx.fields)
        default: return nil
        }
    }

    /// An output value as the run state holds it (text): booleans and numbers as text, a list of values joined with
    /// commas, a list or map of records by its count; an empty list or map is "" (not present).
    static func outputText(_ v: JSONValue) -> String? {
        switch v {
        case .null: return nil
        case .string(let s): return s
        case .bool(let b): return b ? "true" : "false"
        case .number(let d): return d == d.rounded() && abs(d) < 1e15 ? String(Int(d)) : String(d)
        case .array(let a):
            if a.isEmpty { return "" }
            let scalars = a.compactMap { x -> String? in if case .string(let s) = x { return s }; return nil }
            return scalars.count == a.count ? scalars.joined(separator: ",") : String(a.count)
        case .object(let o): return o.isEmpty ? "" : String(o.count)
        }
    }

    func hop(id: String?, from: String, to: String, when: TransitionCondition?, says: String?, after: Int) -> JSONValue {
        var o: [String: JSONValue] = ["from": .string(from), "to": .string(to), "after_step": .number(Double(after))]
        o["id"] = id.map { .string($0) } ?? .null
        o["when"] = when.map { $0.isAlways ? .null : $0.json } ?? .null
        if let says { o["says"] = .string(says) }
        return .object(o)
    }

    func pathValue(_ hops: [JSONValue], _ s: RecipeRunState, at gate: String?) -> JSONValue {
        let state = (try? JSONEncoder().encode(s)).flatMap { try? JSONValue(data: $0) } ?? .null
        return .object(["hops": .array(hops), "at": gate.map { .string($0) } ?? .null, "rounds": .number(Double(s.round)), "state": state])
    }

    // MARK: A builder recipe's finish line (D95)

    /// Runs the finish-line stand-in once: `{recipe, check, round, outputs}` in, `{verdict, reasons}` out. A stand-in
    /// that does not answer counts as FAIL (never a pass).
    mutating func finishLine(_ r: RecipeV2, argv raw: [String], state s: RecipeRunState) -> (pass: Bool, reason: String) {
        let t0 = Date()
        let argv = commandArgv(.object(["command": .array(raw.map { .string($0) })]))
        let input: JSONValue = .object(["recipe": .string(r.id), "check": .string(r.finishCheck), "round": .number(Double(s.round)),
                                        "case": .object(["id": caseValue["id"] ?? .null, "text": caseValue["text"] ?? .null]),
                                        "outputs": .object(s.outputs.mapValues { .string($0) })])
        let res = engine.runCodeSlot(Slot(kind: .command, command: argv, timeout: 30), role: "finish_line", input: input)
        block = "finish_line"
        let pass: Bool, reason: String, out: JSONValue
        switch res {
        case .failure(let e): pass = false; reason = "the finish line gave no verdict: \(e.message)"; out = .object(["error": .string(e.message)])
        case .success(let o):
            pass = o["verdict"]?.string?.uppercased() == "PASS"
            let why = (o["reasons"]?.array.compactMap(\.string) ?? []).joined(separator: "; ")
            reason = pass ? "the finish line passed" : "the finish line said FAIL" + (why.isEmpty ? "" : ": " + why)
            out = o
        }
        step("finish_line", kind: "finish line", def: .object(["by": "code", "agent": .string("finish line: \(r.finishCheck)"), "model": "stand-in"]), t0: t0,
             summary: "\(r.finishCheck): " + (pass ? "PASS" : reason), input: input, output: out, decidedBy: "stand-in", mode: "stand-in",
             result: pass ? "PASS" : "FAIL")
        return (pass, reason)
    }

    // MARK: The command block (LAB-2615)

    /// The command's argv: `command: [exe, args…]` or `command: "exe args"`; a relative executable is the project's.
    func commandArgv(_ def: JSONValue) -> [String] {
        var argv: [String]
        if case .array(let a)? = def["command"] { argv = a.compactMap(\.string) }
        else { argv = (def["command"]?.string ?? "").split(separator: " ").map(String.init) }
        if let exe = argv.first, !exe.hasPrefix("/"), exe.contains("/") {
            let p = (engine.project.root as NSString).appendingPathComponent(exe)
            if FileManager.default.fileExists(atPath: p) { argv[0] = p }
        }
        return argv
    }

    mutating func command(_ role: String, _ def: JSONValue, standIn: Bool = false) {
        let t0 = Date()
        let argv = commandArgv(def)
        let c = caseValue
        // Renewals example · `carried`: the block outputs as produced (`<stage>.<output>` → records, not their count), so a
        // command after a reader can read the fields themselves; `today`: the run's date (the trials rig's virtual
        // clock when it sets one), so a date rule in a command is deterministic. Both are additive: older commands
        // ignore them.
        var input: JSONValue = .object(["block": .string(block.isEmpty ? role : block),
                                        "case": .object(["id": c["id"] ?? .null, "text": c["text"] ?? .null, "channel": c["channel"] ?? .null,
                                                         "sender": c["sender"] ?? .null, "attachments": c["attachments"] ?? .array([]),
                                                         "use_case": c["use_case"] ?? .null, "intents": c["intake"]?["intents_present"] ?? .array([])]),
                                        "outputs": .object(runOutputs.mapValues { .string($0) }),
                                        "carried": .object(carriedOutputs)])
        if let today = engine.today {
            let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.timeZone = TimeZone(identifier: "UTC"); f.locale = Locale(identifier: "en_US_POSIX")
            input = input.setting(["today": .string(f.string(from: today))])
        }
        let slot = Slot(kind: .command, command: argv, timeout: def["timeout"]?.double ?? 30)
        let res = engine.runCodeSlot(slot, role: role, input: input)
        switch res {
        case .failure(let e):
            if missing(role, kind: "command", def: def, t0: t0, answer: ModelAnswer(source: .none, output: .object(["error": .string(e.message)]), key: "", recordedFrom: nil, note: e.message),
                       label: "no answer") { return }
            step(role, kind: "command", def: def, t0: t0, summary: "\(e.message): skipped", decidedBy: "no answer", mode: "skipped", result: "skipped")
        case .success(let out):
            var outputs = out["outputs"]?.object ?? [:]
            for (k, v) in out.object where !["result", "outputs", "summary", "citations"].contains(k) && outputs[k] == nil { outputs[k] = v }
            answered = outputs
            let result = out["result"]?.string ?? "ok"
            // Blueprint v2: a code block that answers `document: {text, withheld}` decides what the readers after it are
            // shown (the renewals desk cuts Schedule A, the fees, before the hosted readers): the readers key their
            // answers by that text and a real reader slot is sent only that text.
            if let shown = outputs["document"]?["text"]?.string, ensureDocument() {
                ctx.docShownText = shown
                ctx.docShownBy = block.isEmpty ? role : block
                ctx.docWithheld = outputs["document"]?["withheld"]?.array.compactMap(\.string) ?? []
                ctx.docSha = sha256Hex(Data(shown.utf8))
            }
            // D95: a builder stand-in's verdict feeds the transitions (`verdict: PASS|FAIL`) and its reasons the send-back.
            if let v = out["verdict"]?.string { outputs["verdict"] = .string(v.uppercased()) }
            step(role, kind: standIn ? "builder stand-in" : "command", def: def, t0: t0,
                 summary: out["summary"]?.string ?? "\(argv.first.map { ($0 as NSString).lastPathComponent } ?? "command") answered \(result)",
                 input: input, output: .object(outputs), citations: out["citations"]?.array ?? [], decidedBy: standIn ? "stand-in" : "command",
                 mode: standIn ? "stand-in" : "real", result: result)
        }
    }
}

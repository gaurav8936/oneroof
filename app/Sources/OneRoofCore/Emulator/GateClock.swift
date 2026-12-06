import Foundation

// LAB-2697 · Trials T0h · Gate waits and gate timeouts on the engine's clock (`EmulatorEngine.clock`, TrialClock.swift).
// A case waiting at a gate started waiting at `path.waiting_since` (the clock's time when it got there; older cases
// fall back to the run's `at`). When the clock passes `waiting_since + timeout.after`, the gate's `then` happens:
//
//   remind      the person is reminded (hop `<gate>.timeout`) and the gate waits another `after`; when that runs out
//               too (after `timeout.reminders` reminders, default 1, LAB-2738), the **deputy** takes the case (hop `<gate>.deputy`): the waiting reviewer's escalation target in
//               the register (team.yaml `escalates_to`), else the root reviewer; a gate's `timeout.deputy` names one. A person with no one above them is
//               reminded again. Then the deputy's wait starts.
//   end         the case stops at the gate, `timed_out`: no owner, so invariant I3 says so.
//   <stage>     the recipe goes on from that stage (TransitionEngine.timedOut), hop `<gate>.timeout`.
//
// Every one of these, and every answer, is written to `path.clock` as {at_s, at, gate, event, who, …}, so the trace
// shows `+72h review: reminded …`. Only people and schedules use this clock (provisional Q3): steps keep their `ms`.

extension EmulatorEngine {
    /// Where offsets count from: a virtual clock's start, else the case's creation.
    func clockBase(_ c: JSONValue) -> Date {
        if let v = clock as? VirtualClock { return v.start }
        return c["created_at"]?.double.map { Date(timeIntervalSince1970: $0) } ?? startedAt
    }

    /// When the case started waiting at its gate.
    func waitingSince(_ c: JSONValue) -> Date {
        if let t = c["path"]?["waiting_since"]?.double ?? c["run"]?["at"]?.double { return Date(timeIntervalSince1970: t) }
        return clock.now()
    }

    /// The gate the case waits at, with its recipe (nil when it waits nowhere or the recipe has no such gate).
    func waitingGate(_ c: JSONValue) -> (recipe: RecipeV2, json: JSONValue, gate: RecipeGateV2)? {
        guard let g = c["path"]?["at"]?.string, let rid = c["recipe"]?.string,
              let json = project.recipes.first(where: { $0["id"]?.string == rid }), let r = CaseRun.graphRecipe(json), let gate = r.gate(g) else { return nil }
        return (r, json, gate)
    }

    /// Seconds until the gate the case waits at times out next; nil when it does not wait or waits for ever.
    public func timeoutLeft(case id: String) -> Double? {
        withLock {
            guard let i = caseIndex(id), let w = waitingGate(cases[i]), let after = RecipeV2.seconds(w.gate.timeoutAfter) else { return nil }
            return max(0, waitingSince(cases[i]).addingTimeInterval(after).timeIntervalSince(clock.now()))
        }
    }

    /// Let `seconds` pass (a virtual clock moves; the wall clock moves by itself), then fire every gate timeout that
    /// fell due, each at its own instant and in order. Returns the clock events written.
    @discardableResult
    public func advanceClock(by seconds: Double) -> [JSONValue] {
        withLock {
            (clock as? VirtualClock)?.advance(by: seconds)
            var events: [JSONValue] = []
            for i in cases.indices {
                var fired = 0
                // A remind-forever gate (nobody above the person) still stops: at most 50 timeouts per call.
                while fired < 50, let w = waitingGate(cases[i]), let after = RecipeV2.seconds(w.gate.timeoutAfter) {
                    let due = waitingSince(cases[i]).addingTimeInterval(after)
                    guard due <= clock.now() else { break }
                    let before = (cases[i]["path"]?["clock"]?.array ?? []).count
                    cases[i] = fireTimeout(cases[i], w.recipe, w.json, w.gate, at: due)
                    events += (cases[i]["path"]?["clock"]?.array ?? []).dropFirst(before)
                    fired += 1
                }
            }
            if !events.isEmpty { save() }
            return events
        }
    }

    func clockEvent(_ c: JSONValue, at t: Date, gate: String, event: String, _ more: [String: JSONValue] = [:]) -> JSONValue {
        let off = t.timeIntervalSince(clockBase(c))
        var o = more
        o["at_s"] = .number(off.rounded()); o["at"] = .string(TrialTime.offset(off)); o["gate"] = .string(gate); o["event"] = .string(event)
        return .object(o)
    }

    /// The deputy of a reviewer at a gate: the gate's named `timeout.deputy` (LAB-2738) when the register knows them,
    /// else their escalation target in the register, else the root reviewer.
    func deputy(of reviewerId: String?, gate: RecipeGateV2? = nil) -> JSONValue {
        if let named = gate?.timeoutDeputy, !named.isEmpty {
            let r = register.reviewer(named)
            if r["id"]?.string == named { return r }
        }
        let me = register.reviewer(reviewerId)
        if let up = me["escalation_target_id"]?.string ?? me["escalates_to"]?.string, !up.isEmpty { return register.reviewer(up) }
        return register.reviewer(forCategory: nil)
    }

    /// One timeout at instant `t`: the gate's `then` (see the top of this file).
    func fireTimeout(_ c0: JSONValue, _ r: RecipeV2, _ json: JSONValue, _ gate: RecipeGateV2, at t: Date) -> JSONValue {
        var c = c0
        var path = c["path"]?.object ?? [:]
        let g = gate.id, after = gate.timeoutAfter ?? "?"
        var hops = path["hops"]?.array ?? []
        var events = path["clock"]?.array ?? []
        let steps = c["steps"]?.array ?? []
        let who = c["review"]?["reviewer_id"]?.string ?? c["review"]?["reviewer"]?.string ?? "nobody"
        func hop(_ id: String, to: String, _ says: String) -> JSONValue {
            .object(["id": .string(id), "from": .string(g), "to": .string(to), "when": .object(["timeout": .string(after)]),
                     "after_step": .number(Double(steps.count)), "says": .string(says)])
        }
        switch gate.timeoutThen ?? "remind" {
        case "remind":
            let reminded = Int(path["reminders"]?.double ?? 0)
            let dep = deputy(of: who, gate: gate)
            let depId = dep["id"]?.string ?? ""
            if reminded >= gate.reminders, !depId.isEmpty, depId != who {
                // Still no answer after the gate's reminders (one by default, LAB-2738): the deputy takes the case.
                var rv = c["review"]?.object ?? [:]
                rv["queue"] = dep["queue_slug"] ?? .null; rv["reviewer"] = dep["name"] ?? .null; rv["reviewer_id"] = .string(depId)
                rv["escalated"] = .bool(true); rv["status"] = .string("open")
                c = c.setting(["review": .object(rv)])
                hops.append(hop("\(g).deputy", to: g, "\(who) did not answer \(g) in \(after)" + (gate.reminders == 0 ? "" : " after \(gate.reminders == 1 ? "a reminder" : "\(gate.reminders) reminders")") + ": the deputy \(depId) takes it"))
                events.append(clockEvent(c, at: t, gate: g, event: "deputy", ["who": .string(depId), "for": .string(who)]))
                path["reminders"] = .number(0)
            } else {
                hops.append(hop("\(g).timeout", to: g, "nobody answered \(g) in \(after): \(who) is reminded"))
                events.append(clockEvent(c, at: t, gate: g, event: "reminder", ["who": .string(who)]))
                path["reminders"] = .number(Double(reminded + 1))
            }
            path["hops"] = .array(hops); path["clock"] = .array(events); path["waiting_since"] = .number(t.timeIntervalSince1970)
            return c.setting(["path": .object(path)])
        case "end":
            hops.append(hop("\(g).timeout", to: "end", "nobody answered \(g) in \(after): the case stops there"))
            events.append(clockEvent(c, at: t, gate: g, event: "timeout", ["who": .string(who), "then": "end"]))
            path["hops"] = .array(hops); path["clock"] = .array(events); path["at"] = .null
            return c.setting(["path": .object(path), "state": "timed_out", "error": .string("Nobody answered \(g) in \(after).")])
        case let stage:
            var s = (try? JSONDecoder().decode(RecipeRunState.self, from: JSONSerialization.data(withJSONObject: path["state"]?.any ?? [:]))) ?? RecipeRunState()
            let passedFrom = s.completed.count
            guard var next = TransitionEngine.timedOut(r, state: &s, gate: g, since: waitingSince(c0), now: t) else { return c0 }
            hops.append(hop("\(g).timeout", to: stage, "nobody answered \(g) in \(after): on to \(stage)"))
            events.append(clockEvent(c, at: t, gate: g, event: "timeout", ["who": .string(who), "then": .string(stage)]))
            var run = CaseRun(engine: self, recipe: json, caseValue: c.setting(["state": "running"]))
            run.steps = steps
            if let id = c["id"]?.string, let ctx = caseContexts[id] { run.ctx = ctx }
            // Trials T0i: a timeout that leads into a write block delivers it to the stand-ins, after `<gate>.timeout`.
            if let why = run.passWrites(r, since: passedFrom, state: s, after: "\(g).timeout", hops: &hops) { next = .end(why) }
            run.walk(r, state: s, hops: hops, next: next)
            c = run.caseValue.setting(["steps": .array(run.steps)])
            var p = c["path"]?.object ?? [:]
            p["clock"] = .array(events)
            if p["at"]?.string != nil { p["waiting_since"] = .number(t.timeIntervalSince1970) }
            return c.setting(["path": .object(p)])
        }
    }

    /// After a person answered: keep the clock's record (the walk rebuilds `path`), add the answer, and start a new
    /// wait when the answer led to a gate again (an escalation re-opens it).
    func clockAfterAnswer(was c0: JSONValue, now c: JSONValue, answer: String, reviewer: String) -> JSONValue {
        guard let g = c0["path"]?["at"]?.string, case .object(var p)? = c["path"] else { return c }
        var events = c0["path"]?["clock"]?.array ?? []
        events.append(clockEvent(c0, at: clock.now(), gate: g, event: "answer", ["who": .string(reviewer), "answer": .string(answer)]))
        p["clock"] = .array(events)
        if p["at"]?.string != nil { p["waiting_since"] = .number(clock.now().timeIntervalSince1970); p["reminders"] = .number(0) }
        return c.setting(["path": .object(p)])
    }
}

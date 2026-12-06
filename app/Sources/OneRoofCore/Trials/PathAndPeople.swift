import Foundation

// LAB-2546 / LAB-2547 · SCN-H1c, SCN-H1d · The path and budget levels of a scenario (§ 22.3) and the people who answer
// its gates (§ 22.5.3, D47). They are read from the scenario's own keys (`expect.path`, `expect.budget`, `people`), which
// the codec keeps verbatim, so a file round-trips exactly as written.
//
//   path:   passes (an ordered subsequence of the trace), wires ({from, to, when?} or {id}, each must have fired),
//           avoids (blocks never reached), steps ({block: {result, mode, decided_by}}), rounds_max
//   budget: usd_max, seconds_max, model_steps_max, hosted_calls
//   people: [{who, at, answer, note?, corrections?}]; without `people:` the cast's defaults answer; `people: []` = nobody

public struct WireExpect: Equatable, Sendable {
    public var id: String?
    public var from: String?
    public var to: String?
    public var when: TransitionCondition?
    public var label: String {
        if let id { return id }
        return "\(from ?? "?") → \(to ?? "?")" + (when.map { " when \($0.json.text)" } ?? "")
    }
}

public struct StepExpect: Equatable, Sendable {
    public var result: String?
    public var mode: String?
    public var decidedBy: String?
}

public struct PathExpect: Equatable, Sendable {
    public var passes: [String] = []
    public var wires: [WireExpect] = []
    public var avoids: [String] = []
    public var steps: [(block: String, expect: StepExpect)] = []
    public var roundsMax: Int?
    /// Trials T0e (`asks:`): gates (or blocks) the case must reach: a wire into it fired, or the case waited there.
    public var reaches: [String] = []
    /// Trials T7: the run is mixed or real, so a model step's `mode: mock` holds when it answered for real.
    public var realMode = false
    /// Keys this version does not know (reported as not checkable).
    public var unknown: [String] = []

    public static func == (a: PathExpect, b: PathExpect) -> Bool {
        a.passes == b.passes && a.wires == b.wires && a.avoids == b.avoids && a.roundsMax == b.roundsMax && a.unknown == b.unknown
            && a.reaches == b.reaches
            && a.steps.map(\.block) == b.steps.map(\.block) && a.steps.map(\.expect) == b.steps.map(\.expect)
    }

    static let keys: Set<String> = ["passes", "wires", "avoids", "steps", "rounds_max", "reaches"]

    public static func from(_ v: JSONValue) throws -> PathExpect {
        guard case .object(let o) = v else { throw Fault.Problem(message: "expect.path must be a map (passes, wires, avoids, steps, rounds_max)") }
        var p = PathExpect()
        p.passes = try names(o["passes"], "expect.path.passes")
        p.avoids = try names(o["avoids"], "expect.path.avoids")
        p.reaches = try names(o["reaches"], "expect.path.reaches")
        for w in o["wires"]?.array ?? [] {
            guard case .object(let wo) = w else { throw Fault.Problem(message: "expect.path.wires: each wire is {from, to, when} or {id}") }
            let x = WireExpect(id: wo["id"]?.string, from: wo["from"]?.string, to: wo["to"]?.string, when: wo["when"].map { TransitionCondition.from($0) })
            guard x.id != nil || (x.from != nil && x.to != nil) else { throw Fault.Problem(message: "expect.path.wires: a wire needs from and to, or its id") }
            p.wires.append(x)
        }
        if let st = o["steps"] {
            guard case .object(let so) = st else { throw Fault.Problem(message: "expect.path.steps must be a map of block → {result, mode, decided_by}") }
            for k in so.keys.sorted() {
                let e = so[k]!
                p.steps.append((k, StepExpect(result: e["result"]?.string, mode: e["mode"]?.string, decidedBy: e["decided_by"]?.string)))
            }
        }
        if let r = o["rounds_max"] {
            guard let n = r.double else { throw Fault.Problem(message: "expect.path.rounds_max must be a number") }
            p.roundsMax = Int(n)
        }
        p.unknown = o.keys.filter { !keys.contains($0) }.sorted()
        return p
    }

    static func names(_ v: JSONValue?, _ key: String) throws -> [String] {
        guard let v, v != .null else { return [] }
        guard case .array(let a) = v else { throw Fault.Problem(message: "\(key) must be a list of blocks") }
        return a.compactMap(\.string)
    }

    /// One finding per assertion. `blocks` is the trace (intake and case steps) in order; `hops` every wire that fired.
    public func check(_ e: ScenarioEvidence) -> [ScenarioFinding] {
        var out: [ScenarioFinding] = []
        let trace = e.trace
        func names(_ s: JSONValue) -> [String] { [s["step"]?.string, s["block_id"]?.string].compactMap { $0 } }
        // passes: an ordered subsequence.
        if !passes.isEmpty {
            var i = 0, missing: String?
            for want in passes {
                while i < trace.count && !names(trace[i]).contains(want) { i += 1 }
                if i == trace.count { missing = want; break }
                i += 1
            }
            let seen = trace.compactMap { $0["step"]?.string }
            out.append(ScenarioFinding(id: "path.passes", ok: missing == nil,
                                       message: missing == nil ? "path passes " + passes.joined(separator: " → ")
                                           : "path does not pass \(missing!) in order (it went " + seen.joined(separator: " → ") + ")"))
        }
        let hops = e.hops
        for w in wires {
            let hit = hops.contains { h in
                if let id = w.id { return h["id"]?.string == id }
                guard h["from"]?.string == w.from, h["to"]?.string == w.to else { return false }
                guard let want = w.when else { return true }
                return TransitionCondition.from(h["when"]) == want
            }
            let fired = hops.map { ($0["id"]?.string ?? "\($0["from"]?.string ?? "?")>\($0["to"]?.string ?? "?")") }
            out.append(ScenarioFinding(id: "path.wires", ok: hit,
                                       message: hit ? "wire \(w.label) fired" : "wire \(w.label) did not fire (fired: " + fired.joined(separator: ", ") + ")"))
        }
        for a in avoids {
            let hit = trace.contains { names($0).contains(a) }
            out.append(ScenarioFinding(id: "path.avoids", ok: !hit, message: hit ? "path reached \(a), which it must avoid" : "path avoids \(a)"))
        }
        for (block, x) in steps {
            guard let s = trace.last(where: { names($0).contains(block) }) else {
                out.append(ScenarioFinding(id: "path.steps", ok: false, message: "step \(block) never ran"))
                continue
            }
            func cmp(_ key: String, _ want: String?, _ got: String?) {
                guard let want else { return }
                let ok = (got ?? "") == want
                out.append(ScenarioFinding(id: "path.steps", ok: ok, message: "step \(block) \(key) \(got ?? "none")" + (ok ? "" : ", expected \(want)")))
            }
            cmp("result", x.result, s["result"]?.string)
            // Trials T7: in mixed and real mode an expected `mock` (a model answered, from its recording) holds when the
            // model answered for real, and `recording` holds as `model`: the path is the same, only who answered differs.
            // Trials T3g (LAB-2716): a model step the fixed template answered (on_missing: fallback-template, said in
            // `decided_by: template (no recording)`) had no recording, though its trace mode is `real` (code wrote the
            // words). `mode: no recording` is the declaration I5 asks for, so it matches that step too.
            let templated = (s["decided_by"]?.string ?? "").hasPrefix("template")
            if realMode, x.mode == "mock", let got = s["mode"]?.string, ["real", "real + mock"].contains(got) { cmp("mode", got, got) }
            else { cmp("mode", x.mode, x.mode == "no recording" && templated ? "no recording" : s["mode"]?.string) }
            if realMode, x.decidedBy == "recording", s["decided_by"]?.string == "model" { cmp("decided_by", "model", "model") }
            else { cmp("decided_by", x.decidedBy, s["decided_by"]?.string) }
        }
        if let m = roundsMax {
            let r = e.rounds ?? 1
            out.append(ScenarioFinding(id: "path.rounds_max", ok: r <= m, message: "rounds \(r)" + (r <= m ? "" : ", expected at most \(m)")))
        }
        for g in reaches {
            let waited = [e.caseValue, e.finalCase].contains { $0["path"]?["at"]?.string == g }
            let hit = waited || hops.contains { $0["to"]?.string == g }
            let ended = e.caseValue["state"]?.string ?? "none"
            out.append(ScenarioFinding(id: "path.reaches", ok: hit, message: hit ? "the case reaches \(g)" : "the case never reaches \(g) (it ended \(ended))"))
        }
        return out
    }
}

public struct BudgetExpect: Equatable, Sendable {
    public var usdMax: Double?
    public var secondsMax: Double?
    public var modelStepsMax: Int?
    public var hostedCalls: Int?
    /// Trials T0h (`within: {wait}`): people time on the virtual clock, in seconds.
    public var waitMax: Double?
    /// LAB-2765b (owner, 5 Dec · D90): the real-mode time limit (`within: {real_seconds}`). `seconds_max` applies in mock
    /// and mixed mode only; in real mode a scenario is failed on time only by this, and without it the measured time is
    /// reported, never failed.
    public var realSecondsMax: Double?
    public var unknown: [String] = []

    static let keys: Set<String> = ["usd_max", "seconds_max", "model_steps_max", "hosted_calls", "wait_max", "real_seconds_max"]

    public static func from(_ v: JSONValue) throws -> BudgetExpect {
        guard case .object(let o) = v else { throw Fault.Problem(message: "expect.budget must be a map (usd_max, seconds_max, model_steps_max, hosted_calls)") }
        func num(_ k: String) throws -> Double? {
            guard let x = o[k], x != .null else { return nil }
            guard let d = x.double else { throw Fault.Problem(message: "expect.budget.\(k) must be a number") }
            return d
        }
        return BudgetExpect(usdMax: try num("usd_max"), secondsMax: try num("seconds_max"), modelStepsMax: try num("model_steps_max").map { Int($0) },
                            hostedCalls: try num("hosted_calls").map { Int($0) }, waitMax: try num("wait_max"), realSecondsMax: try num("real_seconds_max"),
                            unknown: o.keys.filter { !keys.contains($0) }.sorted())
    }

    /// The finding id of a real-mode time that is reported, not checked (no `within.real_seconds`).
    public static let realSecondsReported = "budget.real_seconds"

    public func check(_ e: ScenarioEvidence, mode: RunMode = .mock) -> [ScenarioFinding] {
        var out: [ScenarioFinding] = []
        if let m = usdMax {
            let usd = e.usd
            out.append(ScenarioFinding(id: "budget.usd_max", ok: usd <= m + 1e-9, message: String(format: "spent $%.4f", usd) + (usd <= m + 1e-9 ? "" : String(format: ", expected at most $%.4f", m))))
        }
        if mode == .real {
            // D90: wall time in real mode depends on the real slots (a python matcher, a hosted model's queue), so the
            // mock-mode `seconds` is not a real-mode limit. `real_seconds` is; without it the time is reported only.
            let s = e.seconds
            if let m = realSecondsMax {
                out.append(ScenarioFinding(id: "budget.real_seconds_max", ok: s <= m, message: String(format: "took %.3f s in real mode", s) + (s <= m ? "" : String(format: ", expected at most %.3f s (within.real_seconds)", m))))
            } else if secondsMax != nil {
                out.append(ScenarioFinding(id: Self.realSecondsReported, ok: true, message: String(format: "took %.3f s in real mode (reported, not a limit: set within.real_seconds to limit it)", s)))
            }
        } else if let m = secondsMax {
            let s = e.seconds
            out.append(ScenarioFinding(id: "budget.seconds_max", ok: s <= m, message: String(format: "took %.3f s", s) + (s <= m ? "" : String(format: ", expected at most %.3f s", m))))
        }
        if let m = modelStepsMax {
            let n = e.modelSteps
            out.append(ScenarioFinding(id: "budget.model_steps_max", ok: n <= m, message: "\(n) model step(s)" + (n <= m ? "" : ", expected at most \(m)")))
        }
        if let m = hostedCalls {
            let n = e.hostedCalls
            out.append(ScenarioFinding(id: "budget.hosted_calls", ok: n == m, message: "\(n) hosted call(s)" + (n == m ? "" : ", expected \(m)")))
        }
        if let m = waitMax {
            let w = e.waited
            out.append(ScenarioFinding(id: "budget.wait_max", ok: w <= m, message: "people time \(TrialTime.offset(w))" + (w <= m ? "" : ", expected at most \(TrialTime.offset(m))")))
        }
        return out
    }
}

// MARK: People

/// One scripted answer at a gate (§ 22.13 `ScriptedAnswer`).
public struct ScriptedAnswer: Equatable, Sendable {
    public var who: String
    public var at: String?
    public var answer: String
    public var note: String?
    public var corrections: JSONValue?
    /// Trials T0h: how long the person takes to answer, on the virtual clock (`after: 2h`); nil = the cast's
    /// `answers_after`, else at once.
    public var after: Double?

    public static let answers = ["approve", "correct", "reject", "escalate"]
    /// Trials T0h: the person does not answer at this gate (away): the gate's clock runs to its timeout.
    public static let noAnswer = "none"

    public init(who: String, at: String? = nil, answer: String, note: String? = nil, corrections: JSONValue? = nil, after: Double? = nil) {
        self.who = who; self.at = at; self.answer = answer; self.note = note; self.corrections = corrections; self.after = after
    }

    /// False for `none`: the person does not answer.
    public var givesAnswer: Bool { answer != Self.noAnswer }

    public static func from(_ v: JSONValue, _ key: String) throws -> ScriptedAnswer {
        guard case .object(let o) = v, let who = o["who"]?.string, !who.isEmpty else { throw Fault.Problem(message: "\(key): each person is {who, at, answer}") }
        guard let a = (o["answer"] ?? o["default"])?.string, answers.contains(a) || a == noAnswer else {
            throw Fault.Problem(message: "\(key): \(who)'s answer must be one of " + (answers + [noAnswer]).joined(separator: ", "))
        }
        var after: Double?
        if let x = o["after"], x != .null {
            guard let s = TrialTime.seconds(x) else { throw Fault.Problem(message: "\(key): \(who)'s after must be a time (2h, 30m)") }
            after = s
        }
        return ScriptedAnswer(who: who, at: o["at"]?.string, answer: a, note: o["note"]?.string, corrections: o["corrections"], after: after)
    }
}

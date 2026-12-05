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
    /// Keys this version does not know (reported as not checkable).
    public var unknown: [String] = []

    public static func == (a: PathExpect, b: PathExpect) -> Bool {
        a.passes == b.passes && a.wires == b.wires && a.avoids == b.avoids && a.roundsMax == b.roundsMax && a.unknown == b.unknown
            && a.steps.map(\.block) == b.steps.map(\.block) && a.steps.map(\.expect) == b.steps.map(\.expect)
    }

    static let keys: Set<String> = ["passes", "wires", "avoids", "steps", "rounds_max"]

    public static func from(_ v: JSONValue) throws -> PathExpect {
        guard case .object(let o) = v else { throw Fault.Problem(message: "expect.path must be a map (passes, wires, avoids, steps, rounds_max)") }
        var p = PathExpect()
        p.passes = try names(o["passes"], "expect.path.passes")
        p.avoids = try names(o["avoids"], "expect.path.avoids")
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
            cmp("mode", x.mode, s["mode"]?.string)
            cmp("decided_by", x.decidedBy, s["decided_by"]?.string)
        }
        if let m = roundsMax {
            let r = e.rounds ?? 1
            out.append(ScenarioFinding(id: "path.rounds_max", ok: r <= m, message: "rounds \(r)" + (r <= m ? "" : ", expected at most \(m)")))
        }
        return out
    }
}

public struct BudgetExpect: Equatable, Sendable {
    public var usdMax: Double?
    public var secondsMax: Double?
    public var modelStepsMax: Int?
    public var hostedCalls: Int?
    public var unknown: [String] = []

    static let keys: Set<String> = ["usd_max", "seconds_max", "model_steps_max", "hosted_calls"]

    public static func from(_ v: JSONValue) throws -> BudgetExpect {
        guard case .object(let o) = v else { throw Fault.Problem(message: "expect.budget must be a map (usd_max, seconds_max, model_steps_max, hosted_calls)") }
        func num(_ k: String) throws -> Double? {
            guard let x = o[k], x != .null else { return nil }
            guard let d = x.double else { throw Fault.Problem(message: "expect.budget.\(k) must be a number") }
            return d
        }
        return BudgetExpect(usdMax: try num("usd_max"), secondsMax: try num("seconds_max"), modelStepsMax: try num("model_steps_max").map { Int($0) },
                            hostedCalls: try num("hosted_calls").map { Int($0) }, unknown: o.keys.filter { !keys.contains($0) }.sorted())
    }

    public func check(_ e: ScenarioEvidence) -> [ScenarioFinding] {
        var out: [ScenarioFinding] = []
        if let m = usdMax {
            let usd = e.usd
            out.append(ScenarioFinding(id: "budget.usd_max", ok: usd <= m + 1e-9, message: String(format: "spent $%.4f", usd) + (usd <= m + 1e-9 ? "" : String(format: ", expected at most $%.4f", m))))
        }
        if let m = secondsMax {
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

    public static let answers = ["approve", "correct", "reject", "escalate"]

    public static func from(_ v: JSONValue, _ key: String) throws -> ScriptedAnswer {
        guard case .object(let o) = v, let who = o["who"]?.string, !who.isEmpty else { throw Fault.Problem(message: "\(key): each person is {who, at, answer}") }
        guard let a = (o["answer"] ?? o["default"])?.string, answers.contains(a) else {
            throw Fault.Problem(message: "\(key): \(who)'s answer must be one of " + answers.joined(separator: ", "))
        }
        return ScriptedAnswer(who: who, at: o["at"]?.string, answer: a, note: o["note"]?.string, corrections: o["corrections"])
    }
}

/// `trials/cast.yaml` (the old layout: `scenarios/cast.yaml`): how each person answers by default. People come from the team registry (`team.yaml`, F2), or
/// from the register (`data/register/reviewers.json`) in a project without one; nobody is invented.
public struct Cast: Equatable, Sendable {
    public var people: [ScriptedAnswer]
    public static let file = "trials/cast.yaml"

    /// The cast file this project uses (or would use): `trials/cast.yaml`, or `scenarios/cast.yaml` in the old layout.
    public static func file(for p: SystemProject) -> String { TrialsLayout.cast(p)?.file ?? TrialsLayout.of(p).castStem + ".yaml" }

    public init(people: [ScriptedAnswer] = []) { self.people = people }

    public func answer(for who: String) -> ScriptedAnswer? { people.first { $0.who == who } }

    /// The project's team registry (`team.yaml`), when it has one that reads.
    static func team(_ p: SystemProject) -> TeamRegistry? {
        p.files[TeamRegistry.file].flatMap { try? TeamRegistry.parse($0) }
    }

    /// Everyone the project knows: the team registry's people, else the register's reviewers (by id).
    public static func knownPeople(_ p: SystemProject) -> Set<String> {
        if let t = team(p) { return Set(t.people.map(\.id)) }
        return Set((p.register("reviewers")?.array ?? []).compactMap { $0["id"]?.string })
    }

    /// Where people are listed, for messages.
    public static func registerName(_ p: SystemProject) -> String {
        team(p) != nil ? TeamRegistry.file : "data/register/reviewers.json"
    }

    /// The project's cast and what is wrong with it (an unknown person, a bad answer). No file = an empty cast.
    public static func load(_ p: SystemProject) -> (cast: Cast, problems: [String]) {
        guard let v = TrialsLayout.cast(p)?.value else {
            let stem = TrialsLayout.of(p).castStem
            if let msg = ["yaml", "yml", "json"].lazy.compactMap({ p.problems["\(stem).\($0)"] }).first { return (Cast(), [msg]) }
            return (Cast(), [])
        }
        var people: [ScriptedAnswer] = [], problems: [String] = []
        let known = knownPeople(p)
        for (i, m) in (v["people"]?.array ?? []).enumerated() {
            do {
                let a = try ScriptedAnswer.from(m, "people[\(i)]")
                if !known.contains(a.who) { problems.append("\(a.who) is not in \(registerName(p))"); continue }
                people.append(a)
            } catch { problems.append((error as? LocalizedError)?.errorDescription ?? "\(error)") }
        }
        return (Cast(people: people), problems)
    }
}

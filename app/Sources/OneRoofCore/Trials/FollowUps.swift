import Foundation

// LAB-2717 · Trials T0m · Multi-request stories (design 08_trials § 7). `given:` takes a list: the first request opens
// the case, and every request after it is a follow-up on that same case.
//
//   given:
//     - request: {sample: r01}
//     - request: {sample: r01}                        the same request again: the duplicate check fires
//       after: 1h                                     optional: time passes on the virtual clock before it arrives
//       note: "resubmitted"
//     - request: {eval: int-091}                      a request from an eval item (`evals/items/*.jsonl`), as written
//
// The runner sends the first request, runs its case to where it stops (a gate or an end), then sends each follow-up
// with `follow_up_of: <case id>`. The emulator gives each follow-up its own intake answer, but it never opens a second
// case, starts a second walk or writes: the follow-up joins the case's thread (`follow_ups`), and the people answer
// the case as before. Each follow-up goes through the input gate with the engine's `seen` set, so the same file twice is
// a duplicate (as always), and so is the same request twice (Trials T0m: `seen` keeps each request's fingerprint).
//
// `then: - follow_up: {n: 2, decision: person, duplicate: true}` checks one follow-up's answer; the normalised outcome
// carries one line per follow-up (`follow_ups`), nil for a single-request story, so every older baseline reads the same.

/// One follow-up in a story's `given:` list (the second item on).
public struct FollowUp: Equatable, Sendable {
    public var request: ScenarioRequest
    /// Seconds on the virtual clock before it arrives (0 = right after the case stopped).
    public var after: Double
    public var note: String?

    public static let keys: Set<String> = ["request", "after", "note"]

    public static func from(_ v: JSONValue, _ key: String) throws -> FollowUp {
        guard case .object(let o) = v, let r = o["request"] else {
            throw ProbeCompiler.Problem("\(key): each request after the first is {request, after, note}")
        }
        if let bad = o.keys.sorted().first(where: { !keys.contains($0) }) {
            throw ProbeCompiler.Problem("\(key): a follow-up has no \(bad) (request, after, note)")
        }
        let request: ScenarioRequest
        do { request = try ScenarioCodec.decodeRequest(r, nil) } catch { throw ProbeCompiler.Problem("\(key).request: " + ((error as? LocalizedError)?.errorDescription ?? "\(error)")) }
        var after = 0.0
        if let a = o["after"], a != .null {
            guard let s = TrialTime.seconds(a), s >= 0 else { throw ProbeCompiler.Problem("\(key).after must be a time (30m, 2h)") }
            after = s
        }
        if let n = o["note"], n != .null, n.string == nil { throw ProbeCompiler.Problem("\(key).note must be text") }
        return FollowUp(request: request, after: after, note: o["note"]?.string)
    }
}

extension Scenario {
    /// Trials T0m: the follow-ups after the first request (`given:` items two on), in order; [] for a one-request story.
    /// The codec checked their shape at load.
    public var followUps: [FollowUp] {
        (extra[ProbeCompiler.givenMoreKey]?.array ?? []).enumerated().compactMap { try? FollowUp.from($1, "given[\($0 + 1)]") }
    }
}

/// `follow_up: {n, decision, intent | intents, recipe, duplicate, reason}` as the runner checks it.
public struct FollowUpExpect: Equatable, Sendable {
    /// Which request of the story (2 = the first follow-up); nil = the follow-up in the probe's list position.
    public var n: Int?
    public var decision: String?
    public var intentsInclude: [String]
    public var intentsPresent: [String]?
    /// `.some(nil)` = no recipe.
    public var recipe: String??
    public var duplicate: Bool?
    public var reasonContains: String?

    public static let keys: Set<String> = ["n", "decision", "intent", "intents", "recipe", "duplicate", "reason"]

    public static func from(_ v: JSONValue, _ key: String) throws -> FollowUpExpect {
        guard case .object(let o) = v else { throw ProbeCompiler.Problem("\(key): follow_up is {n, decision, intents, recipe, duplicate, reason}") }
        if let bad = o.keys.sorted().first(where: { !keys.contains($0) }) {
            throw ProbeCompiler.Problem("\(key): follow_up has no \(bad) (" + keys.sorted().joined(separator: ", ") + ")")
        }
        var x = FollowUpExpect(n: nil, decision: nil, intentsInclude: [], intentsPresent: nil, recipe: nil, duplicate: nil, reasonContains: nil)
        if let n = o["n"], n != .null {
            guard let d = n.double, d >= 2, d == d.rounded() else { throw ProbeCompiler.Problem("\(key).n is the request's place in the story, 2 or more") }
            x.n = Int(d)
        }
        if let d = o["decision"], d != .null {
            guard let ds = d.string, ["route", "person", "refuse"].contains(ds) else { throw ProbeCompiler.Problem("\(key).decision is route, person or refuse") }
            x.decision = ds
        }
        func strs(_ k: String) throws -> [String]? {
            switch o[k] {
            case nil, .null?: return nil
            case .string(let s)?: return [s]
            case .array(let a)?: return try a.map { guard let s = $0.string else { throw ProbeCompiler.Problem("\(key).\(k) must be text or a list of text") }; return s }
            default: throw ProbeCompiler.Problem("\(key).\(k) must be text or a list of text")
            }
        }
        x.intentsInclude = try strs("intent") ?? []
        x.intentsPresent = try strs("intents")
        if let r = o["recipe"] {
            if r == .null { x.recipe = .some(nil) } else {
                guard let rs = r.string, !rs.isEmpty else { throw ProbeCompiler.Problem("\(key).recipe must be a recipe id or null") }
                x.recipe = .some(rs)
            }
        }
        if let d = o["duplicate"], d != .null {
            guard let b = d.bool else { throw ProbeCompiler.Problem("\(key).duplicate must be true or false") }
            x.duplicate = b
        }
        if let r = o["reason"], r != .null {
            guard let rs = r.string, !rs.isEmpty else { throw ProbeCompiler.Problem("\(key).reason must be text the reason says") }
            x.reasonContains = rs
        }
        return x
    }

    /// The findings for this follow-up: it joined the first request's case (always checked), then each key written.
    /// `index` is the probe's place among the follow-up probes (used when `n` is not written).
    public func check(_ e: ScenarioEvidence, index: Int) -> [ScenarioFinding] {
        let n = self.n ?? index + 2
        let tag = "follow_up #\(n)"
        guard let a = e.followUps.first(where: { Int($0["follow_up"]?.double ?? 0) == n }) else {
            return [ScenarioFinding(id: "follow_up", ok: false, message: "\(tag): the story sent \(e.followUps.count + 1) request(s); no request #\(n) joined the case")]
        }
        var out: [ScenarioFinding] = []
        func add(_ id: String, _ ok: Bool, _ message: String, _ expected: String) {
            out.append(ScenarioFinding(id: "follow_up.\(id)", ok: ok, message: "\(tag) \(message)" + (ok ? "" : ", expected \(expected)")))
        }
        let first = e.intake["case_id"]?.string
        let joined = a["case_id"]?.string
        add("same_case", joined != nil && joined == first, joined == first ? "joined the case" : "landed on \(joined ?? "no case")", "the first request's case")
        let got = (a["intents_present"]?.array ?? []).compactMap(\.string).sorted()
        if let d = decision { add("decision", a["decision"]?.string == d, "decision \(a["decision"]?.string ?? "none")", d) }
        if let want = intentsPresent { add("intents", Set(want) == Set(got), "intents [\(got.joined(separator: ", "))]", "[\(want.sorted().joined(separator: ", "))]") }
        for i in intentsInclude { add("intent", got.contains(i), "intents [\(got.joined(separator: ", "))]" + (got.contains(i) ? " include \(i)" : ""), "to include \(i)") }
        if let r = recipe { add("recipe", a["recipe"]?.string == r, "recipe \(a["recipe"]?.string ?? "none")", r ?? "none") }
        if let d = duplicate {
            let isDup = a["duplicate"]?.bool ?? false
            add("duplicate", isDup == d, isDup ? "is a duplicate (the duplicate check fired)" : "is new (the duplicate check passed)", d ? "a duplicate" : "new")
        }
        if let rc = reasonContains {
            let reason = a["reason"]?.string ?? ""
            let ok = reason.localizedCaseInsensitiveContains(rc)
            out.append(ScenarioFinding(id: "follow_up.reason", ok: ok, message: ok ? "\(tag) reason says \"\(rc)\"" : "\(tag) reason \"\(reason)\" does not say \"\(rc)\""))
        }
        return out
    }

    /// Every `follow_up` probe item of an expectation, checked.
    public static func checkAll(_ items: [JSONValue], _ e: ScenarioEvidence) -> [ScenarioFinding] {
        items.enumerated().flatMap { i, item in (try? from(item, "follow_up")).map { $0.check(e, index: i) } ?? [] }
    }
}

public enum FollowUpLine {
    /// One follow-up's intake answer as a normalised outcome line:
    /// `#2 person [reg_change_assess] duplicate: input safety flagged the input for review: duplicate: …`.
    /// The clock offset leads when time passed before it arrived (`#2 +1h …`).
    public static func line(_ a: JSONValue, elapsed: Double?) -> String {
        let n = Int(a["follow_up"]?.double ?? 0)
        let intents = (a["intents_present"]?.array ?? []).compactMap(\.string).sorted().joined(separator: ", ")
        let at = (elapsed ?? 0) > 0 ? " " + TrialTime.offset(elapsed!) : ""
        let recipe = a["recipe"]?.string.map { " → \($0)" } ?? ""
        let dup = (a["duplicate"]?.bool ?? false) ? "duplicate" : "new"
        return "#\(n)\(at) \(a["decision"]?.string ?? "?") [\(intents)]\(recipe) \(dup): \(a["reason"]?.string ?? "")"
    }
}

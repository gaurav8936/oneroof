import Foundation

// LAB-2695 · Trials T0f · The cast with rules (D74; design 08_trials § 8). `trials/cast.yaml` says how each person
// answers the gates they play when a scenario does not script them:
//
//   people:
//     - who: rev-acme-gc-reg            a person on the team (team.yaml), never invented
//       plays: [review]                 the gates they answer (absent = any gate)
//       answers_after: 2h               how long they take, on the virtual clock (Trials T0h; absent = at once)
//       rules:                          top to bottom, the first rule whose `when` holds answers
//         - when: {warrant.citations: ">= 1"}
//           answer: approve
//         - when: always
//           answer: reject
//           answers_after: 4h           a rule may take its own time
//       no_match: fail                  the only choice: no rule matches = the scenario fails, naming the person and
//                                       the case fields read. Trials never guesses an answer.
//
// The H1 form `{who, default: approve}` still reads: it is one rule `when: always`. A scenario's own `people:` still
// overrides the cast for that story (D47).
//
// `when` reads the case where it waits: a key is a run-state output first (`guard.result`, `checker.escalate`), else
// a dot path into the case (`review.escalated`, `warrant.citations`, `intake.decision`, `use_case`, `recipe`, plus
// `gate`). A matcher is a value (equal, any case; a list or comma-joined text matches when it contains it), a list
// (one of), an operator in text (`">= 1"`, `"< 3"`, `"!= reject"`; a list compares by its count), or `{present: true}`.
// `any: [...]`, `all: [...]` and `not: {...}` combine. `when: always`, `{}` or no `when` always holds.

public struct CastCondition: Equatable, Sendable {
    /// nil = always.
    public var raw: JSONValue?

    public init(_ raw: JSONValue? = nil) { self.raw = raw }

    public static func from(_ v: JSONValue?, _ key: String) throws -> CastCondition {
        guard let v, v != .null else { return CastCondition() }
        if case .string(let s) = v {
            guard s == "always" else { throw Fault.Problem(message: "\(key): when is a map of field → value, or `always`") }
            return CastCondition()
        }
        guard case .object(let o) = v else { throw Fault.Problem(message: "\(key): when is a map of field → value, or `always`") }
        for (k, x) in o {
            switch k {
            case "any", "all":
                guard case .array(let a) = x, !a.isEmpty else { throw Fault.Problem(message: "\(key).\(k) is a list of conditions") }
                for (i, c) in a.enumerated() { _ = try from(c, "\(key).\(k)[\(i)]") }
            case "not": _ = try from(x, "\(key).not")
            default:
                if case .object(let m) = x, m.keys.contains(where: { $0 != "present" }) {
                    throw Fault.Problem(message: "\(key).\(k): a matcher is a value, a list, an operator (\">= 1\") or {present: true}")
                }
            }
        }
        return o.isEmpty ? CastCondition() : CastCondition(v)
    }

    /// The case as a rule reads it: the case where it waits, and its run-state outputs.
    public struct View {
        public var caseValue: JSONValue
        public var gate: String
        public init(caseValue: JSONValue, gate: String) { self.caseValue = caseValue; self.gate = gate }

        public func value(_ key: String) -> JSONValue? {
            if key == "gate" { return .string(gate) }
            if let o = caseValue["path"]?["state"]?["outputs"]?[key]?.string { return .string(o) }
            var cur: JSONValue? = caseValue
            for part in key.split(separator: ".").map(String.init) {
                guard let c = cur else { return nil }
                if part == "count", case .array(let a) = c { cur = .number(Double(a.count)); continue }
                cur = c[part]
            }
            return cur == .null ? nil : cur
        }
    }

    /// Does it hold? Every field it reads goes into `read` as `field = value` (`absent` when the case has none).
    public func holds(_ view: View, read: inout [String]) -> Bool {
        guard let raw else { return true }
        return Self.holds(raw, view, &read)
    }

    static func holds(_ c: JSONValue, _ view: View, _ read: inout [String]) -> Bool {
        guard case .object(let o) = c else { return c.string == "always" }
        for k in o.keys.sorted() {
            let x = o[k]!
            switch k {
            case "any": if !x.array.contains(where: { holds($0, view, &read) }) { return false }
            case "all": if !x.array.allSatisfy({ holds($0, view, &read) }) { return false }
            case "not": if holds(x, view, &read) { return false }
            default:
                let v = view.value(k)
                let line = "\(k) = \(v.map(show) ?? "absent")"
                if !read.contains(line) { read.append(line) }
                if !matches(v, x) { return false }
            }
        }
        return true
    }

    static func show(_ v: JSONValue) -> String {
        switch v {
        case .string(let s): return s
        case .array(let a): return a.allSatisfy({ $0.string != nil }) ? "[" + a.compactMap(\.string).joined(separator: ", ") + "]" : "\(a.count) item(s)"
        case .object(let o): return "\(o.count) key(s)"
        default: return v.text
        }
    }

    static func number(_ v: JSONValue?) -> Double? {
        switch v {
        case .number(let n)?: return n
        case .string(let s)?: return Double(s.trimmingCharacters(in: .whitespaces))
        case .array(let a)?: return Double(a.count)
        case .bool(let b)?: return b ? 1 : 0
        default: return nil
        }
    }

    static func texts(_ v: JSONValue?) -> [String] {
        switch v {
        case .string(let s)?: return [s] + (s.contains(",") ? s.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } : [])
        case .bool(let b)?: return [b ? "true" : "false"]
        case .number(let n)?: return [CaseRun.outputText(.number(n)) ?? "\(n)"]
        case .array(let a)?: return a.compactMap(\.string)
        default: return []
        }
    }

    static func matches(_ v: JSONValue?, _ m: JSONValue) -> Bool {
        switch m {
        case .array(let opts): return opts.contains { matches(v, $0) }
        case .object(let o): return (o["present"]?.bool ?? true) == (v != nil && !texts(v).allSatisfy(\.isEmpty))
        case .bool(let b): return texts(v).contains(b ? "true" : "false")
        case .number(let n): return number(v) == n
        case .null: return v == nil
        case .string(let s0):
            let s = s0.trimmingCharacters(in: .whitespaces)
            for op in [">=", "<=", "!=", "==", ">", "<"] where s.hasPrefix(op) {
                let rhs = String(s.dropFirst(op.count)).trimmingCharacters(in: .whitespaces)
                if let a = number(v), let b = Double(rhs) {
                    switch op {
                    case ">=": return a >= b
                    case "<=": return a <= b
                    case ">": return a > b
                    case "<": return a < b
                    case "==": return a == b
                    default: return a != b
                    }
                }
                let has = texts(v).contains { $0.lowercased() == rhs.lowercased() }
                if op == "==" { return has }
                if op == "!=" { return !has }
                return false
            }
            return texts(v).contains { $0.lowercased() == s.lowercased() }
        }
    }
}

public struct CastRule: Equatable, Sendable {
    public var when: CastCondition
    /// approve · correct · reject · escalate · none (does not answer).
    public var answer: String
    public var after: Double?
    public var note: String?
    public var corrections: JSONValue?
}

public struct CastMember: Equatable, Sendable {
    public var who: String
    /// The gates this person answers; nil = any gate.
    public var plays: [String]?
    public var answersAfter: Double?
    public var rules: [CastRule]
    public var note: String?
    /// Trials T2g: who answers for this person: their rules (Script, the default), the owner at a paused run (Pause and
    /// ask me), or the owner with the answers turned into rules (Record my answers). The CLI and CI never pause.
    public var mode: CastMode = .script

    public static func from(_ v: JSONValue, _ key: String) throws -> CastMember {
        guard case .object(let o) = v, let who = o["who"]?.string, !who.isEmpty else { throw Fault.Problem(message: "\(key): each person is {who, rules} (or {who, default})") }
        let valid = ScriptedAnswer.answers + [ScriptedAnswer.noAnswer]
        func answer(_ x: JSONValue?, _ k: String) throws -> String {
            guard let a = x?.string, valid.contains(a) else { throw Fault.Problem(message: "\(k): \(who)'s answer must be one of " + valid.joined(separator: ", ")) }
            return a
        }
        func time(_ x: JSONValue?, _ k: String) throws -> Double? {
            guard let x, x != .null else { return nil }
            guard let s = TrialTime.seconds(x) else { throw Fault.Problem(message: "\(k): \(who)'s answers_after must be a time (2h, 30m)") }
            return s
        }
        if let nm = o["no_match"], nm != .null, nm.string != "fail" {
            throw Fault.Problem(message: "\(key): \(who)'s no_match can only be fail: Trials never guesses an answer")
        }
        var plays: [String]?
        if let p = o["plays"], p != .null {
            switch p {
            case .string(let s): plays = [s]
            case .array(let a): plays = a.compactMap(\.string)
            default: throw Fault.Problem(message: "\(key): \(who)'s plays is a gate or a list of gates")
            }
        }
        var rules: [CastRule] = []
        if let rv = o["rules"], rv != .null {
            if o["default"] != nil { throw Fault.Problem(message: "\(key): \(who) has rules and a default: write the default as the last rule, `when: always`") }
            guard case .array(let a) = rv, !a.isEmpty else { throw Fault.Problem(message: "\(key): \(who)'s rules is a list of {when, answer}") }
            for (i, r) in a.enumerated() {
                let k = "\(key).rules[\(i)]"
                guard case .object(let ro) = r else { throw Fault.Problem(message: "\(k): a rule is {when, answer}") }
                rules.append(CastRule(when: try CastCondition.from(ro["when"], "\(k).when"), answer: try answer(ro["answer"], k),
                                      after: try time(ro["answers_after"] ?? ro["after"], k), note: ro["note"]?.string, corrections: ro["corrections"]))
            }
        } else if let d = o["default"] {
            rules = [CastRule(when: CastCondition(), answer: try answer(d, key), after: nil, note: o["note"]?.string, corrections: o["corrections"])]
        } else {
            throw Fault.Problem(message: "\(key): \(who) has no rules (and no default)")
        }
        var m = CastMember(who: who, plays: plays, answersAfter: try time(o["answers_after"], key), rules: rules, note: o["note"]?.string)
        if let mv = o["mode"], mv != .null {
            guard let s = mv.string, let mode = CastMode(rawValue: s) else {
                throw Fault.Problem(message: "\(key): \(who)'s mode is one of " + CastMode.allCases.map(\.rawValue).joined(separator: ", "))
            }
            m.mode = mode
        }
        return m
    }
}

/// `trials/cast.yaml` (the old layout: `scenarios/cast.yaml`). People come from the team registry (`team.yaml`, F2), or
/// from the register (`data/register/reviewers.json`) in a project without one; nobody is invented.
public struct Cast: Equatable, Sendable {
    public var members: [CastMember]
    public static let file = "trials/cast.yaml"

    /// The cast file this project uses (or would use): `trials/cast.yaml`, or `scenarios/cast.yaml` in the old layout.
    public static func file(for p: SystemProject) -> String { TrialsLayout.cast(p)?.file ?? TrialsLayout.of(p).castStem + ".yaml" }

    public init(members: [CastMember] = []) { self.members = members }

    public func member(_ who: String) -> CastMember? { members.first { $0.who == who } }

    public enum Decision: Equatable {
        /// The answer, how long it takes (nil = at once), and which rule gave it (0-based).
        case answer(ScriptedAnswer, rule: Int)
        /// No rule held: the fields the rules read.
        case noMatch(read: [String])
        /// The person waits at a gate they do not play.
        case notPlaying([String])
        /// Nobody of that name in the cast.
        case notInCast
    }

    /// How `who` answers at `gate` on this case: the first rule that holds.
    public func decide(who: String, gate: String, caseValue: JSONValue) -> Decision {
        guard let m = member(who) else { return .notInCast }
        if let plays = m.plays, !plays.contains(gate) { return .notPlaying(plays) }
        let view = CastCondition.View(caseValue: caseValue, gate: gate)
        var read: [String] = []
        for (i, r) in m.rules.enumerated() where r.when.holds(view, read: &read) {
            return .answer(ScriptedAnswer(who: who, at: gate, answer: r.answer, note: r.note ?? m.note, corrections: r.corrections, after: r.after ?? m.answersAfter), rule: i)
        }
        return .noMatch(read: read)
    }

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

    /// The project's cast and what is wrong with it (an unknown person, a bad rule). No file = an empty cast.
    public static func load(_ p: SystemProject) -> (cast: Cast, problems: [String]) {
        guard let v = TrialsLayout.cast(p)?.value else {
            let stem = TrialsLayout.of(p).castStem
            if let msg = ["yaml", "yml", "json"].lazy.compactMap({ p.problems["\(stem).\($0)"] }).first { return (Cast(), [msg]) }
            return (Cast(), [])
        }
        return parse(v, known: knownPeople(p), registerName: registerName(p))
    }

    /// A cast value read against the people the project knows (nil `known` = nobody is checked).
    public static func parse(_ v: JSONValue, known: Set<String>?, registerName: String = TeamRegistry.file) -> (cast: Cast, problems: [String]) {
        var members: [CastMember] = [], problems: [String] = []
        for (i, m) in (v["people"]?.array ?? []).enumerated() {
            do {
                let c = try CastMember.from(m, "people[\(i)]")
                if let known, !known.contains(c.who) { problems.append("\(c.who) is not in \(registerName)"); continue }
                if members.contains(where: { $0.who == c.who }) { problems.append("people[\(i)]: \(c.who) is in the cast twice"); continue }
                members.append(c)
            } catch { problems.append((error as? LocalizedError)?.errorDescription ?? "\(error)") }
        }
        return (Cast(members: members), problems)
    }
}

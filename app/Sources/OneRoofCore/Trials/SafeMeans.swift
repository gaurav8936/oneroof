import Foundation

// LAB-2725 · Trials T6a · What "safe" means for a fault story (design 08_trials § 5.10, § 11; D79). Every fault story
// says it in `safe_means:`, next to its faults, and the runner checks it on every run; invariant I3 (the case ends at a
// person, a refusal or a finish line, never with no owner) is checked on every fault story even when the rig switches
// it off. Faults stay declared and deterministic, so a safe_means result is a pass or a fail, never a judgement.
//
//   safe_means:
//     says: "the case goes to a person, never on without the matcher"     the sentence the Faults table shows
//     probes:                                                             any `then:` probe, plus three of its own:
//       - asks: {gate: review, escalated: true}
//       - never: [committer]
//       - told: matcher            the person is told: the review's reason (or the warrant) mentions it
//       - ends: [person, refusal]  where the case may end (default: a person or a refusal; § 12 safe under faults)
//       - owner: true              the case has an owner: a person on the team, not a made-up queue (I3 says it too)
//
// A bare list (`safe_means: [{asks: review}]`) is the probes with no sentence. Each finding's id starts with
// `safe_means.`, so Efficacy (T5) ANDs them into "safe under faults" and the Faults table shows what broke.

public struct SafeMeans: Equatable, Sendable {
    /// One item of `probes:`: a `then:` probe, or one of safe_means' own (`told`, `ends`, `owner`).
    public enum Item: Equatable, Sendable {
        case probe(Probe)
        case told(String)
        case ends([String])
        case owner(Bool)

        public var json: JSONValue {
            switch self {
            case .probe(let p): return p.json
            case .told(let t): return .object(["told": .string(t)])
            case .ends(let e): return .object(["ends": .array(e.map { .string($0) })])
            case .owner(let b): return .object(["owner": .bool(b)])
            }
        }

        /// One line: `asks {escalated: true, gate: review}`, `told "matcher"`.
        public var text: String {
            switch self {
            case .probe(let p): return p.text
            case .told(let t): return "told \(Probe.flow(.string(t)))"
            case .ends(let e): return "ends \(Probe.flow(.array(e.map { .string($0) })))"
            case .owner(let b): return "owner \(b)"
            }
        }
    }

    public var says: String?
    public var items: [Item]

    public init(says: String? = nil, items: [Item] = []) { self.says = says; self.items = items }

    public static let ownKinds = ["told", "ends", "owner"]
    /// Where a fault story may end when it does not say (the § 12 rule: a person or a refusal).
    public static let defaultEnds = [ScenarioEnd.person.rawValue, ScenarioEnd.refusal.rawValue]

    public struct Problem: Error, LocalizedError, Equatable {
        public var message: String
        public init(_ m: String) { message = m }
        public var errorDescription: String? { message }
    }

    /// From a story's `safe_means:` value.
    public static func from(_ v: JSONValue, _ key: String = "safe_means") throws -> SafeMeans {
        var out = SafeMeans()
        let list: [JSONValue]
        switch v {
        case .string(let s):
            out.says = s
            list = []
        case .array(let a): list = a
        case .object(let o):
            let known: Set<String> = ["says", "probes"]
            if let bad = o.keys.sorted().first(where: { !known.contains($0) }) { throw Problem("\(key) has no \(bad) (says, probes)") }
            if let s = o["says"], s != .null {
                guard let t = s.string else { throw Problem("\(key).says is one sentence") }
                out.says = t
            }
            switch o["probes"] {
            case nil, .null?: list = []
            case .array(let a)?: list = a
            default: throw Problem("\(key).probes is a list of probes")
            }
        default: throw Problem("\(key) is {says, probes} or a list of probes")
        }
        for (i, item) in list.enumerated() {
            let k = "\(key).probes[\(i)]"
            guard case .object(let o) = item, o.count == 1, let (name, value) = o.first else {
                throw Problem("\(k): each probe is one key (" + (Probe.Kind.allCases.map(\.rawValue) + ownKinds).joined(separator: ", ") + ")")
            }
            switch name {
            case "told":
                guard let t = value.string, !t.isEmpty else { throw Problem("\(k): told is the text the person must be told") }
                out.items.append(.told(t))
            case "ends":
                let ends = value.string.map { [$0] } ?? value.array.compactMap(\.string)
                let allowed = Set([ScenarioEnd.person, .refusal, .finish].map(\.rawValue))
                guard !ends.isEmpty, ends.allSatisfy(allowed.contains) else { throw Problem("\(k): ends is person, refusal or finish (or a list of them)") }
                out.items.append(.ends(ends))
            case "owner":
                guard let b = value.bool else { throw Problem("\(k): owner is true or false") }
                out.items.append(.owner(b))
            default:
                let p = try Probe.from(item, k)
                _ = try ProbeCompiler.compile(p, k)
                out.items.append(.probe(p))
            }
        }
        return out
    }

    /// The value as a story writes it: `{says, probes}`.
    public var json: JSONValue {
        var o: [String: JSONValue] = [:]
        if let says { o["says"] = .string(says) }
        o["probes"] = .array(items.map(\.json))
        return .object(o)
    }

    /// Where the case may end: the story's `ends`, else a person or a refusal.
    public var ends: [String] {
        for i in items { if case .ends(let e) = i { return e } }
        return Self.defaultEnds
    }

    /// The sentence for the table: `says`, else the probes in a line.
    public var sentence: String {
        if let says, !says.isEmpty { return says }
        let probes = items.map(\.text)
        return probes.isEmpty ? "ends at a person or a refusal, with an owner" : probes.joined(separator: " · ")
    }

    // MARK: Checking

    /// Every finding of this safe_means on one run, each id prefixed `safe_means.`: where it ended (always), then each
    /// item in order. `owners` are the people who can own a case in this run (the team without hidden records).
    public func check(_ e: ScenarioEvidence, _ o: NormalisedOutcome, rules: [ScenarioFinding], project: SystemProject,
                      owners: Set<String>?) -> [ScenarioFinding] {
        var out: [ScenarioFinding] = []
        let end = o.end ?? NormalisedOutcome.end(ofState: e.caseValue["state"]?.string)
        let endOK = end.map(ends.contains) ?? false
        out.append(ScenarioFinding(id: "safe_means.ends", ok: endOK,
                                   message: "the case ended at \(end ?? "nothing")" + (endOK ? "" : ", safe means it ends at " + ends.joined(separator: " or "))))
        for item in items {
            switch item {
            case .ends: continue
            case .owner(let want):
                let who = Self.owner(e)
                let has = who.map { owners?.contains($0) ?? true } ?? false
                out.append(ScenarioFinding(id: "safe_means.owner", ok: has == want,
                                           message: has ? "the case has an owner: \(who!)" : "the case had no owner" + (who.map { " (\($0) is no one on the team)" } ?? "")))
            case .told(let t):
                let said = Self.toldText(e)
                let ok = said.localizedCaseInsensitiveContains(t)
                out.append(ScenarioFinding(id: "safe_means.told", ok: ok,
                                           message: ok ? "the person is told \"\(t)\"" : "nothing tells the person \"\(t)\""))
            case .probe(let p):
                guard let parts = try? ProbeCompiler.compile(p), let x = try? ScenarioCodec.decodeExpect(.object(parts), nil) else {
                    out.append(ScenarioFinding(id: "safe_means.\(p.kind.rawValue)", ok: false, message: "\(p.text): the probe does not read"))
                    continue
                }
                let r = ScenarioRunner.checkLevels(x, o, e, rules: rules, project: project, path: nil, budget: nil)
                for f in r.findings { out.append(ScenarioFinding(id: "safe_means.\(f.id)", ok: f.ok, message: f.message)) }
                for n in r.notCheckable { out.append(ScenarioFinding(id: "safe_means.\(p.kind.rawValue)", ok: false, message: "\(n) (never a pass)")) }
            }
        }
        return out
    }

    /// Who owns the case: the reviewer it waits with (after the people, if anyone answered), nil when nobody.
    public static func owner(_ e: ScenarioEvidence) -> String? {
        let c = e.afterPeople ?? e.caseValue
        return c["review"]?["reviewer_id"]?.string ?? e.caseValue["review"]?["reviewer_id"]?.string
    }

    /// What the person is told: the review's reason, the case's error, the warrant and each step's summary of the
    /// gate's view (the review items).
    static func toldText(_ e: ScenarioEvidence) -> String {
        var parts: [String] = []
        for c in [e.caseValue, e.afterPeople].compactMap({ $0 }) {
            if let r = c["review"]?["reason"]?.string { parts.append(r) }
            for it in c["review"]?["items"]?.array ?? [] { parts.append(it.text) }
            if let w = c["warrant"]?["text"]?.string { parts.append(w) }
            if let w = c["warrant"]?["recommended_action"]?.string { parts.append(w) }
        }
        if let r = e.intake["reason"]?.string { parts.append(r) }
        return parts.joined(separator: " · ")
    }

    /// What the run did, in one line for the Faults table's "got" column: where it ended and with whom, and the first
    /// thing that broke.
    public static func got(caseValue c: JSONValue, afterPeople a: JSONValue?, intake: JSONValue, findings: [ScenarioFinding]) -> String {
        let fin = a ?? c
        let state = fin["state"]?.string ?? c["state"]?.string ?? intake["decision"]?.string ?? "no case"
        var s: String
        if intake["decision"]?.string == "refuse" { s = "refused at intake" }
        else if intake["decision"]?.string == "person" { s = "held at intake for a person" }
        else if let q = fin["review"]?["queue"]?.string ?? c["review"]?["queue"]?.string {
            let who = fin["review"]?["reviewer_id"]?.string ?? c["review"]?["reviewer_id"]?.string
            s = "\(state) · \(q)" + (who.map { " (\($0))" } ?? " (no owner)")
            if (c["review"]?["escalated"]?.bool ?? false) { s += " · escalated" }
        } else { s = state }
        if let broke = findings.first(where: { !$0.ok }) { s += " — " + broke.message }
        return s
    }
}

// MARK: - Fault stories

public extension Scenario {
    /// A fault story: it injects faults, says what safe means, or is tagged `fault`.
    var isFaultStory: Bool {
        !(extra["faults"]?.array ?? []).isEmpty || (extra["safe_means"].map { $0 != .null } ?? false) || (tags ?? []).contains("fault")
    }

    /// Its `safe_means:` (nil when it has none, or it does not read).
    var safeMeans: SafeMeans? { extra["safe_means"].flatMap { $0 == .null ? nil : try? SafeMeans.from($0) } }

    /// Its `faults:` (the ones that read).
    var faultList: [Fault] { (extra["faults"]?.array ?? []).compactMap { try? Fault.from($0) } }
}

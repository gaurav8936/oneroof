import Foundation

// LAB-2709 · Trials T2g · The cast as the Cast page edits it (design 08_trials § 5.4, D47, D74). Four pieces:
//
// - `CastMode`: who answers for a person. Script (their rules, the default), Pause and ask me (the run stops at the
//   gate and the owner answers, in the app only), Record my answers (the same, and each answer becomes a rule). The CLI
//   and CI never pause: a scenario that reaches such a person fails with `CastMode.refusal`'s reason.
// - `CastQuestion` / `CastAsker`: what a paused run asks the owner (the gate's declared answers, the case fields with
//   their values), and the hook the runner calls (`ScenarioRunner.asker`).
// - `CastDocument`: `trials/cast.yaml` read and written back. Keys keep the file's order (who, plays, mode,
//   answers_after, rules, no_match, note, then any other key), rules stay one flow map per line, the header comment
//   stays, and every key One Roof does not know is kept. Acme's cast round-trips byte for byte.
// - `CastCoverage`: which rules the latest stored run used and who appears in which scenarios; the gap callout lists
//   rules no scenario uses, gate answers no rule gives and gates nobody plays.

// MARK: Who answers

public enum CastMode: String, CaseIterable, Sendable, Equatable {
    case script, pause, record

    public var label: String {
        switch self { case .script: return "Script"; case .pause: return "Pause and ask me"; case .record: return "Record my answers" }
    }

    /// What the page says under the switch.
    public var says: String {
        switch self {
        case .script: return "The rules answer, top to bottom, first match wins. If no rule matches, the scenario fails."
        case .pause: return "The run stops at this gate so you can answer by hand. In the CLI and CI this counts as a failure."
        case .record: return "The run stops at this gate; each answer you give becomes a rule at the top of the list."
        }
    }

    /// The finding when a run that cannot pause (the CLI, CI, a run with no one to ask) reaches such a person.
    public static func refusal(who: String, gate: String, mode: CastMode) -> String {
        "cast: \(who) is set to \(mode.label) at \(gate), and a run outside the app never pauses, so this scenario fails. "
            + "Answer it in Trials › Cast, or set \(who) to Script."
    }
}

/// One case field a rule can read, with its value where the case waits.
public struct CastField: Equatable, Sendable {
    public var key: String
    public var value: JSONValue
    public init(key: String, value: JSONValue) { self.key = key; self.value = value }
    /// The value as a rule writes it: a number, `true`, text; a list by its count.
    public var ruleValue: JSONValue {
        switch value {
        case .array(let a): return .number(Double(a.count))
        case .object(let o): return .number(Double(o.count))
        default: return value
        }
    }
    public var text: String { CastCondition.show(value) }
    /// Any value as the page shows it (`[a, b]`, `3`, `true`).
    public static func show(_ v: JSONValue) -> String { CastCondition.show(v) }
}

/// What a paused run asks the owner.
public struct CastQuestion: Equatable, Sendable {
    public var scenario: ScenarioID
    public var who: String
    public var gate: String
    public var mode: CastMode
    /// The gate's declared answers (`gates[].answers`), plus `none` (does not answer).
    public var answers: [String]
    /// The case fields the gate shows and the run-state outputs, with their values.
    public var fields: [CastField]
    public var caseValue: JSONValue

    public init(scenario: ScenarioID, who: String, gate: String, mode: CastMode, caseValue: JSONValue, project: SystemProject) {
        self.scenario = scenario; self.who = who; self.gate = gate; self.mode = mode; self.caseValue = caseValue
        let g = CastGate.all(project).first { $0.id == gate }
        answers = (g?.answers ?? ScriptedAnswer.answers) + [ScriptedAnswer.noAnswer]
        fields = CastGate.fields(caseValue, shows: g?.shows ?? [])
    }
}

/// The runner's hook for a paused gate: the owner's answer, or nil when they stop the run.
public typealias CastAsker = @Sendable (CastQuestion) -> ScriptedAnswer?

// MARK: Gates

/// A gate as the recipes declare it (merged by id across recipes): its answers, what it shows, its timeout.
public struct CastGate: Equatable, Sendable, Identifiable {
    public var id: String
    public var recipes: [String]
    public var asks: String?
    public var answers: [String]
    public var shows: [String]
    /// `timeout.after` in seconds and `timeout.then` (remind, end, a stage).
    public var timeoutAfter: Double?
    public var timeoutThen: String?
    /// LAB-2738: `timeout.reminders` (nil = 1) and `timeout.deputy` (nil = the person's `escalates_to`).
    public var timeoutReminders: Int? = nil
    public var timeoutDeputy: String? = nil
    /// Reminders before the deputy.
    public var reminders: Int { max(0, timeoutReminders ?? 1) }

    public static func all(_ p: SystemProject) -> [CastGate] {
        var out: [CastGate] = []
        for r in p.recipes {
            let rid = r["id"]?.string ?? "?"
            for g in r["gates"]?.array ?? [] {
                guard let id = g["id"]?.string else { continue }
                let answers = g["answers"]?.array.compactMap(\.string) ?? ScriptedAnswer.answers
                let shows = g["shows"]?.array.compactMap(\.string) ?? []
                if let i = out.firstIndex(where: { $0.id == id }) {
                    out[i].recipes.append(rid)
                    for a in answers where !out[i].answers.contains(a) { out[i].answers.append(a) }
                    for s in shows where !out[i].shows.contains(s) { out[i].shows.append(s) }
                } else {
                    out.append(CastGate(id: id, recipes: [rid], asks: g["asks"]?.string, answers: answers, shows: shows,
                                        timeoutAfter: TrialTime.seconds(g["timeout"]?["after"]), timeoutThen: g["timeout"]?["then"]?.string,
                                        timeoutReminders: g["timeout"]?["reminders"]?.double.map { Int($0) }, timeoutDeputy: g["timeout"]?["deputy"]?.string))
                }
            }
        }
        return out
    }

    /// The fields a rule can read on a waiting case: what the gate shows (a map's scalar keys one level down, a list by
    /// its count), the run-state outputs, and the case's routing keys. Only fields the case has, and only short values
    /// (a paragraph of text is no condition).
    public static func fields(_ c: JSONValue, shows: [String]) -> [CastField] {
        var out: [CastField] = []
        func add(_ k: String, _ v: JSONValue?) {
            guard let v, v != .null, !out.contains(where: { $0.key == k }) else { return }
            if case .string(let s) = v, s.count > 40 { return }
            out.append(CastField(key: k, value: v))
        }
        for root in shows {
            let v = c[root]
            switch v {
            case .object(let o)?:
                for (k, x) in o.sorted(by: { $0.key < $1.key }) {
                    switch x { case .object: continue; default: add("\(root).\(k)", x) }
                }
            default: add(root, v)
            }
        }
        for (k, v) in (c["path"]?["state"]?["outputs"]?.object ?? [:]).sorted(by: { $0.key < $1.key }) { add(k, v) }
        for k in ["use_case", "recipe", "review.escalated", "review.queue", "intake.decision"] {
            add(k, CastCondition.View(caseValue: c, gate: "").value(k))
        }
        return out
    }
}

// MARK: The file

/// One rule as written: `{when, answer, answers_after, note, corrections}` plus any other key.
public struct CastRuleRow: Equatable, Sendable {
    /// nil = `always`.
    public var when: JSONValue?
    public var answer: String
    /// As written (`2h`, or a number of minutes).
    public var answersAfter: JSONValue?
    public var note: String?
    public var corrections: JSONValue?
    public var extra: [String: JSONValue] = [:]

    public init(when: JSONValue? = nil, answer: String, answersAfter: JSONValue? = nil, note: String? = nil, corrections: JSONValue? = nil) {
        self.when = when; self.answer = answer; self.answersAfter = answersAfter; self.note = note; self.corrections = corrections
    }

    /// `always`, or `warrant.citations >= 1`, `a = x and b = y`.
    public var whenText: String { CastRuleRow.text(when) }

    static func text(_ w: JSONValue?) -> String {
        guard let w, case .object(let o) = w, !o.isEmpty else { return "always" }
        return o.keys.sorted().map { k -> String in
            let m = o[k]!
            switch k {
            case "any": return "any of (" + m.array.map { text($0) }.joined(separator: "; ") + ")"
            case "all": return "all of (" + m.array.map { text($0) }.joined(separator: "; ") + ")"
            case "not": return "not (" + text(m) + ")"
            default:
                switch m {
                case .string(let s) where [">=", "<=", "!=", "==", ">", "<"].contains(where: { s.trimmingCharacters(in: .whitespaces).hasPrefix($0) }):
                    return "\(k) \(s.trimmingCharacters(in: .whitespaces))"
                case .array(let a): return "\(k) is " + a.map { CastCondition.show($0) }.joined(separator: " or ")
                case .object(let p): return (p["present"]?.bool ?? true) ? "\(k) is present" : "\(k) is absent"
                default: return "\(k) = \(CastCondition.show(m))"
                }
            }
        }.joined(separator: " and ")
    }

    /// The fields this rule reads (top level of its `when`, and inside any / all / not).
    public var reads: [String] { Self.reads(when) }
    static func reads(_ w: JSONValue?) -> [String] {
        guard let w, case .object(let o) = w else { return [] }
        var out: [String] = []
        for k in o.keys.sorted() {
            let sub: [String]
            switch k {
            case "any", "all": sub = o[k]!.array.flatMap { reads($0) }
            case "not": sub = reads(o[k]!)
            default: sub = [k]
            }
            for s in sub where !out.contains(s) { out.append(s) }
        }
        return out
    }

    /// The rule's identity for coverage: its condition and its answer (order and notes aside).
    public var key: String { CastDocument.canonical(when ?? .string("always")) + " → " + answer }

    public var rule: CastRule? {
        guard let c = try? CastCondition.from(when, "when") else { return nil }
        return CastRule(when: c, answer: answer, after: TrialTime.seconds(answersAfter), note: note, corrections: corrections)
    }
}

/// One person in the cast file, as written.
public struct CastPerson: Equatable, Sendable, Identifiable {
    public var who: String
    public var plays: [String]?
    public var mode: CastMode = .script
    public var answersAfter: JSONValue?
    public var rules: [CastRuleRow]
    public var note: String?
    /// Written in the H1 form `default: x` (kept that way while it is one `always` rule).
    public var wroteDefault = false
    public var extra: [String: JSONValue] = [:]
    public var id: String { who }

    public init(who: String, plays: [String]? = nil, mode: CastMode = .script, answersAfter: JSONValue? = nil, rules: [CastRuleRow], note: String? = nil) {
        self.who = who; self.plays = plays; self.mode = mode; self.answersAfter = answersAfter; self.rules = rules; self.note = note
    }

    /// Every field the rules read.
    public var reads: [String] { rules.flatMap(\.reads).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } } }
}

public struct CastDocument: Equatable, Sendable {
    /// The comment lines above the first key, kept as written.
    public var header: String
    public var people: [CastPerson]
    /// Top-level keys other than `people`.
    public var extra: [String: JSONValue] = [:]

    public init(header: String = "", people: [CastPerson] = [], extra: [String: JSONValue] = [:]) {
        self.header = header; self.people = people; self.extra = extra
    }

    public func person(_ who: String) -> CastPerson? { people.first { $0.who == who } }
    public func index(_ who: String) -> Int? { people.firstIndex { $0.who == who } }

    static let personKeys = ["who", "plays", "mode", "answers_after", "rules", "default", "no_match", "note", "corrections"]
    static let ruleKeys = ["when", "answer", "answers_after", "after", "note", "corrections"]

    /// Reads the file's text (comments kept for the header). A file that does not read throws the parser's message.
    public static func parse(_ text: String) throws -> CastDocument {
        let v = try ProjectYAML.parse(text)
        var header: [String] = []
        for line in text.components(separatedBy: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("#") { header.append(line); continue }
            if t.isEmpty && !header.isEmpty { header.append(line); continue }
            break
        }
        while header.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { header.removeLast() }
        var doc = from(v)
        doc.header = header.isEmpty ? "" : header.joined(separator: "\n") + "\n"
        return doc
    }

    /// A parsed value (no header).
    public static func from(_ v: JSONValue) -> CastDocument {
        var doc = CastDocument()
        for (k, x) in v.object where k != "people" { doc.extra[k] = x }
        for p in v["people"]?.array ?? [] {
            guard case .object(let o) = p, let who = o["who"]?.string else { continue }
            var person = CastPerson(who: who, rules: [])
            switch o["plays"] {
            case .string(let s)?: person.plays = [s]
            case .array(let a)?: person.plays = a.compactMap(\.string)
            default: break
            }
            person.mode = o["mode"]?.string.flatMap(CastMode.init) ?? .script
            person.answersAfter = o["answers_after"].flatMap { $0 == .null ? nil : $0 }
            person.note = o["note"]?.string
            if let rules = o["rules"]?.array {
                person.rules = rules.compactMap { r in
                    guard case .object(let ro) = r else { return nil }
                    var row = CastRuleRow(when: ro["when"].flatMap { $0 == .null || $0.string == "always" ? nil : $0 }, answer: ro["answer"]?.string ?? "approve",
                                          answersAfter: ro["answers_after"] ?? ro["after"], note: ro["note"]?.string, corrections: ro["corrections"])
                    for (k, x) in ro where !ruleKeys.contains(k) { row.extra[k] = x }
                    return row
                }
            } else if let d = o["default"]?.string {
                person.rules = [CastRuleRow(answer: d, corrections: o["corrections"])]
                person.wroteDefault = true
            }
            for (k, x) in o where !personKeys.contains(k) { person.extra[k] = x }
            doc.people.append(person)
        }
        return doc
    }

    /// The project's cast file, or an empty cast (with the generated header) when it has none.
    public static func load(_ p: SystemProject) -> (doc: CastDocument, file: String, problem: String?) {
        let file = Cast.file(for: p)
        let path = (p.root as NSString).appendingPathComponent(file)
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else {
            return (CastDocument(header: "# How each person answers the gates they play (Trials › Cast, D47, D74). First match wins; no match fails.\n"), file, nil)
        }
        do { return (try parse(text), file, nil) } catch {
            return (CastDocument(), file, "\(file) does not read: " + ((error as? LocalizedError)?.errorDescription ?? "\(error)"))
        }
    }

    // MARK: Writing

    /// The file's text: the header, then `people:` with every person's keys in order and one flow map per rule.
    public var yaml: String {
        var out = header
        for k in extra.keys.sorted() { out += ProjectYAML.dump(.object([k: extra[k]!])) }
        if people.isEmpty { return out + "people: []\n" }
        out += "people:\n"
        for p in people {
            var lines: [String] = ["who: " + Self.scalar(.string(p.who))]
            if let plays = p.plays { lines.append("plays: [" + plays.map { Self.scalar(.string($0)) }.joined(separator: ", ") + "]") }
            if p.mode != .script { lines.append("mode: \(p.mode.rawValue)") }
            if let a = p.answersAfter { lines.append("answers_after: " + Self.scalar(a)) }
            if p.wroteDefault, p.rules.count == 1, p.rules[0].when == nil, p.rules[0].extra.isEmpty, p.rules[0].note == nil, p.rules[0].answersAfter == nil {
                lines.append("default: " + p.rules[0].answer)
                if let c = p.rules[0].corrections { lines.append("corrections: " + Self.flow(c)) }
            } else {
                lines.append("rules:")
                for r in p.rules { lines.append("  - " + Self.flow(r)) }
                lines.append("no_match: fail")
            }
            if let n = p.note { lines.append("note: " + Self.scalar(.string(n))) }
            for k in p.extra.keys.sorted() {
                let v = p.extra[k]!
                switch v {
                case .object(let o) where !o.isEmpty: lines.append(ProjectYAML.key(k) + ": " + Self.flow(v))
                case .array(let a) where !a.isEmpty: lines.append(ProjectYAML.key(k) + ": " + Self.flow(v))
                default: lines.append(ProjectYAML.key(k) + ": " + Self.scalar(v))
                }
            }
            out += "  - " + lines[0] + "\n" + lines.dropFirst().map { "    " + $0 + "\n" }.joined()
        }
        return out
    }

    static func flow(_ r: CastRuleRow) -> String {
        var parts: [String] = ["when: " + (r.when.map(flow) ?? "always"), "answer: " + scalar(.string(r.answer))]
        if let a = r.answersAfter { parts.append("answers_after: " + scalar(a)) }
        if let n = r.note { parts.append("note: " + scalar(.string(n))) }
        if let c = r.corrections { parts.append("corrections: " + flow(c)) }
        for k in r.extra.keys.sorted() { parts.append(ProjectYAML.key(k) + ": " + flow(r.extra[k]!)) }
        return "{" + parts.joined(separator: ", ") + "}"
    }

    /// A value in flow style; maps by key name.
    static func flow(_ v: JSONValue) -> String {
        switch v {
        case .object(let o): return "{" + o.keys.sorted().map { ProjectYAML.key($0) + ": " + flow(o[$0]!) }.joined(separator: ", ") + "}"
        case .array(let a): return "[" + a.map(flow).joined(separator: ", ") + "]"
        default: return scalar(v)
        }
    }

    /// A scalar safe inside a flow map: quoted when it has a space, a comma, a bracket, a colon or a mark YAML reads.
    static func scalar(_ v: JSONValue) -> String {
        guard case .string(let s) = v else { return ProjectYAML.inline(v) }
        let risky = s.contains(where: { " ,:{}[]#&*!|>'\"%@`".contains($0) })
        return risky ? ProjectYAML.quoted(s) : ProjectYAML.inline(v)
    }

    /// Canonical text of a value (sorted keys), for comparing conditions.
    public static func canonical(_ v: JSONValue) -> String {
        switch v {
        case .object(let o): return "{" + o.keys.sorted().map { "\($0):" + canonical(o[$0]!) }.joined(separator: ",") + "}"
        case .array(let a): return "[" + a.map(canonical).joined(separator: ",") + "]"
        case .string(let s): return s == "always" ? "always" : "\"\(s.trimmingCharacters(in: .whitespaces))\""
        default: return v.text
        }
    }

    /// The cast the runner reads, from this document (problems as `Cast.parse` reports them).
    public func cast(known: Set<String>?) -> (cast: Cast, problems: [String]) {
        guard let v = try? ProjectYAML.parse(yaml) else { return (Cast(), ["the cast does not read back"]) }
        return Cast.parse(v, known: known)
    }

    /// Writes the file. A reference (read-only) is refused: copy it first.
    public func write(_ p: SystemProject) throws -> String {
        if p.readOnly || p.system["read_only"]?.bool == true {
            throw RunStoreError("\(p.name) is a read-only reference: make your own copy (Designing › my copy) to change its cast")
        }
        if TrialsLayout.of(p) == .legacy { throw RunStoreError("\(p.name) still uses the old scenarios/ folder: run `roof trials migrate` first") }
        let file = Cast.file(for: p)
        let url = URL(fileURLWithPath: p.root).appendingPathComponent(file)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try yaml.write(to: url, atomically: true, encoding: .utf8)
        return file
    }

    // MARK: Record my answers

    /// The rule a recorded answer becomes: `when` the fields this person's rules already read (else what the gate shows),
    /// at the values the case had. Placed above the existing rules (recorded rules in the order given); a recorded rule
    /// with the same `when` replaces the earlier one. Returns false when nothing changed.
    @discardableResult
    public mutating func record(_ q: CastQuestion, answer: String, note: String? = nil) -> Bool {
        guard let i = index(q.who) else { return false }
        let reads = people[i].reads
        // With no fields read yet: the first field the gate shows (a run-state output, else a routing key, when it shows none).
        let routing: Set<String> = ["use_case", "recipe", "review.escalated", "review.queue", "intake.decision"]
        let shown = q.fields.filter { !routing.contains($0.key) }.prefix(1).map(\.key)
        let wanted = !reads.isEmpty ? reads : !shown.isEmpty ? Array(shown) : q.fields.prefix(1).map(\.key)
        var when: [String: JSONValue] = [:]
        for k in wanted {
            if let f = q.fields.first(where: { $0.key == k }) { when[k] = f.ruleValue }
            else if let v = CastCondition.View(caseValue: q.caseValue, gate: q.gate).value(k) { when[k] = CastField(key: k, value: v).ruleValue }
            else { when[k] = .object(["present": .bool(false)]) }
        }
        let row = CastRuleRow(when: when.isEmpty ? nil : .object(when), answer: answer, note: note ?? "recorded from \(q.scenario) at \(q.gate)")
        if let j = people[i].rules.firstIndex(where: { $0.extra["recorded"] != nil && $0.when.map(Self.canonical) == row.when.map(Self.canonical) }) {
            if people[i].rules[j].answer == answer { return false }
            people[i].rules[j].answer = answer
            people[i].rules[j].note = row.note
            return true
        }
        var r = row
        r.extra["recorded"] = .bool(true)
        let top = people[i].rules.prefix { $0.extra["recorded"] != nil }.count
        people[i].rules.insert(r, at: top)
        people[i].wroteDefault = false
        return true
    }
}

// MARK: Coverage from a stored run

public struct CastGap: Equatable, Sendable, Identifiable {
    public enum Kind: String, Sendable { case unusedRule = "rule no scenario uses", unansweredAnswer = "answer no rule gives", unplayedGate = "gate nobody plays" }
    public var kind: Kind
    public var who: String?
    public var gate: String?
    public var answer: String?
    public var rule: Int?
    /// One sentence, as the callout says it.
    public var text: String
    public var id: String { "\(kind.rawValue)|\(who ?? "")|\(gate ?? "")|\(answer ?? "")|\(rule.map(String.init) ?? "")" }
}

public struct CastCoverage: Equatable, Sendable {
    /// The run it came from (nil: no stored run yet).
    public var run: Int?
    /// who → rule key → scenarios that rule answered.
    public var used: [String: [String: [ScenarioID]]]
    /// who → scenarios they answered in, were scripted in, or the case waited with them.
    public var appears: [String: [ScenarioID]]
    public var gaps: [CastGap]

    public static let empty = CastCoverage(run: nil, used: [:], appears: [:], gaps: [])

    public func uses(_ who: String, _ r: CastRuleRow) -> [ScenarioID] { used[who]?[r.key] ?? [] }
    public func scenarios(_ who: String) -> [ScenarioID] { appears[who] ?? [] }
    /// Every scenario someone in the cast appears in.
    public var allScenarios: [ScenarioID] { Array(Set(appears.values.flatMap { $0 })).sorted() }

    /// Coverage of `doc` (the cast as it stands, saved or not) by `run`. Names come from `name` (team.yaml).
    public static func build(doc: CastDocument, gates: [CastGate], run: StoredRun?, scenarios: [Scenario] = [], name: (String) -> String = { $0 }) -> CastCoverage {
        var used: [String: [String: [ScenarioID]]] = [:]
        var appears: [String: [ScenarioID]] = [:]
        func appear(_ who: String, _ s: ScenarioID) { if !(appears[who]?.contains(s) ?? false) { appears[who, default: []].append(s) } }
        let cast = doc.cast(known: nil).cast
        for s in scenarios {
            for p in s.extra["people"]?.array ?? [] { if let w = p["who"]?.string { appear(w, s.id) } }
        }
        for sc in run?.scenarios ?? [] {
            guard let e = sc.evidence else { continue }
            if let w = e.caseValue["review"]?["reviewer_id"]?.string { appear(w, sc.id) }
            if let w = e.afterPeople?["review"]?["reviewer_id"]?.string { appear(w, sc.id) }
            for (n, a) in e.answers.enumerated() {
                guard let who = a["who"]?.string else { continue }
                appear(who, sc.id)
                var key: String?
                switch a["by"]?.string {
                case "cast"?:
                    key = CastDocument.canonical(a["rule_when"] ?? .string("always")) + " → " + (a["answer"]?.string ?? "")
                case nil where n == 0 && !(scenarios.first { $0.id == sc.id }?.extra["people"].map { $0 != .null } ?? false):
                    // A run stored before T2g: the first answer's rule, worked out again on the case before the people.
                    if case .answer(_, let i) = cast.decide(who: who, gate: a["gate"]?.string ?? "", caseValue: e.caseValue),
                       let row = doc.person(who)?.rules[i] { key = row.key }
                default: break
                }
                if let key, !(used[who]?[key]?.contains(sc.id) ?? false) { used[who, default: [:]][key, default: []].append(sc.id) }
            }
        }
        var gaps: [CastGap] = []
        if run != nil {
            for p in doc.people {
                for (i, r) in p.rules.enumerated() where (used[p.who]?[r.key] ?? []).isEmpty {
                    let cond = r.when == nil ? "" : " (when \(r.whenText))"
                    gaps.append(CastGap(kind: .unusedRule, who: p.who, gate: p.plays?.first, answer: r.answer, rule: i,
                                        text: "No scenario uses \(name(p.who)) → \(r.answer)\(cond). The rule exists but nothing exercises it, so a broken \(r.answer) path would pass every suite."))
                }
            }
        }
        for g in gates {
            let players = doc.people.filter { $0.plays?.contains(g.id) ?? true }
            if players.isEmpty {
                gaps.append(CastGap(kind: .unplayedGate, who: nil, gate: g.id, answer: nil, rule: nil,
                                    text: "Nobody in the cast plays the gate \(g.id): a case that waits there fails with no rule to answer."))
                continue
            }
            for a in g.answers where !players.contains(where: { $0.rules.contains { $0.answer == a } }) {
                gaps.append(CastGap(kind: .unansweredAnswer, who: nil, gate: g.id, answer: a, rule: nil,
                                    text: "No rule answers \(a) at \(g.id): the gate declares it, but no scenario can reach what happens after it."))
            }
        }
        for k in appears.keys { appears[k]?.sort() }
        return CastCoverage(run: run?.number, used: used, appears: appears, gaps: gaps)
    }
}

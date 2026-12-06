import Foundation

// LAB-2694 · Trials T0e · Given / When / Then and probes (D73; design 08_trials § 7). A scenario may be written as a
// story:
//
//   given:  [{request: {sample: r01}}, …]        the request; more requests are follow-ups on the same case (Trials
//                                                T0m): [{request, after, note}], a request by sample, eval item or inline
//   when:   {people: […], faults: […], controls: {…}}
//   then:   [{routed_to: …}, {asks: …}, {writes: …}, {never: …}, {within: …}, {tap: …}, {expect_path: …},
//            {to_person: …}, {refused: …}, {follow_up: …}]
//
// Probes are the authoring language; the expectation levels are how they are checked. Each probe compiles to the
// existing outcome, path and budget entries (plus two small levels of its own: `never` and `taps`), so the runner, the
// cross-place checks (X10) and the baselines read a probe-written scenario exactly as an `expect:`-written one. The
// baseline still holds whatever no probe states. `expect:` keeps loading, and a file may use both.
//
//   routed_to: {intent | intents, recipe: id[@version]}   → outcome.decision route, intents_include / intents_present,
//                                                            recipe, recipe_version
//   asks: <gate> | {gate, state, queue, reviewer, escalated, after_people}
//                                                          → path.reaches [gate], outcome.ends person, outcome.state
//                                                            (the state while it waits, Trials T2h), outcome.review,
//                                                            outcome.after_people
//   to_person: {intent | intents, recipe, reason}          → outcome.decision person, ends person: intake hands the whole
//                                                            request to a person (Trials T2h)
//   refused: {intent | intents, recipe, reason}            → outcome.decision refuse, ends refusal (Trials T2h); `recipe:
//                                                            null` = refused before any recipe
//   follow_up: {n, decision, intents, recipe, duplicate, reason} (or a list)
//                                                          → outcome.follow_ups: the n-th request of the story joined
//                                                            the first one's case, with this intake answer (Trials T0m)
//   writes: {system, count, fields, after} (or a list)     → outcome.writes (read from the stand-ins' write log;
//                                                            "not checkable yet" until the stand-ins of Trials T0i)
//   never: <block> | [blocks] | {blocks, restricted_to_hosted, writes}
//                                                          → path.avoids; never.restricted_to_hosted (invariant I1
//                                                            restated); never.writes (stand-ins, T0i)
//   within: {seconds, dollars, model_calls, hosted_calls, wait, real_seconds}
//                                                          → budget.seconds_max, usd_max, model_steps_max, hosted_calls,
//                                                            wait_max (people time on the virtual clock, T0h),
//                                                            real_seconds_max (D90: `seconds` holds in mock and mixed
//                                                            mode; real mode reads only `real_seconds`, and without it
//                                                            reports the measured time, never fails on it)
//   tap: <block>.<value> | [..]                            → taps: recorded into the run, never a finding
//   expect_path: [blocks] | {passes, wires, avoids, steps, rounds_max}
//                                                          → path.*

/// One `then:` item.
public struct Probe: Equatable, Sendable {
    public enum Kind: String, CaseIterable, Sendable {
        case routedTo = "routed_to", asks, writes, never, within, tap, expectPath = "expect_path"
        /// Trials T2h: the intake's other two answers, as probes (a story that never reaches a recipe).
        case toPerson = "to_person", refused
        /// Trials T0m: a follow-up request in a multi-request story.
        case followUp = "follow_up"
    }
    public var kind: Kind
    /// The probe's value as written (`{system: tracker, count: 1}` for `writes: {…}`).
    public var value: JSONValue

    public init(kind: Kind, value: JSONValue) { self.kind = kind; self.value = value }

    /// The `then:` item as written: `{<kind>: <value>}`.
    public var json: JSONValue { .object([kind.rawValue: value]) }

    /// One line for reports: `writes {count: 1, system: tracker}`.
    public var text: String { "\(kind.rawValue) \(Self.flow(value))" }

    /// A value in YAML flow style, keys sorted: `{dollars: 0.05, seconds: 2}`.
    public static func flow(_ v: JSONValue) -> String {
        switch v {
        case .null: return "null"
        case .bool(let b): return b ? "true" : "false"
        case .number(let n): return n == n.rounded() && abs(n) < 1e15 ? String(Int(n)) : String(format: "%g", n)
        case .string(let s):
            let plain = !s.isEmpty && !s.contains(where: { ":,[]{}#\"'".contains($0) }) && s.trimmingCharacters(in: .whitespaces) == s
            return plain ? s : "\"" + s.replacingOccurrences(of: "\"", with: "\\\"") + "\""
        case .array(let a): return "[" + a.map(flow).joined(separator: ", ") + "]"
        case .object(let o): return "{" + o.keys.sorted().map { "\($0): \(flow(o[$0]!))" }.joined(separator: ", ") + "}"
        }
    }

    /// The expectation level the probe belongs to, for `extends:` (a child that writes a level replaces the parent's
    /// probes on it, as it replaces the parent's `expect:` level).
    public var level: String {
        switch kind {
        case .routedTo, .asks, .writes, .toPerson, .refused, .followUp: return "outcome"
        case .expectPath: return "path"
        case .within: return "budget"
        case .tap: return "taps"
        case .never:
            if case .object(let o) = value, o.keys.contains(where: { !["blocks", "block"].contains($0) }) { return "never" }
            return "path"
        }
    }

    public static func from(_ item: JSONValue, _ key: String) throws -> Probe {
        guard case .object(let o) = item, o.count == 1, let (k, v) = o.first else {
            throw ProbeCompiler.Problem("\(key): each probe is one key: " + Kind.allCases.map(\.rawValue).joined(separator: ", "))
        }
        guard let kind = Kind(rawValue: k) else {
            throw ProbeCompiler.Problem("\(key): \(k) is not a probe (" + Kind.allCases.map(\.rawValue).joined(separator: ", ") + ")")
        }
        return Probe(kind: kind, value: v)
    }
}

/// A write a stand-in system recorded (Trials T0i, `StandIns.swift`: the emulator's walk delivers write blocks to the
/// run's stand-ins; a target with none has no log, and `writes` is then not checkable).
public struct StandInWrite: Equatable, Sendable {
    /// What happened to the write (T0i): delivered, already there under its key, failed twice, or no stand-in.
    public enum Status: String, Codable, Sendable { case written, duplicate, failed, blocked }
    public var system: String
    public var key: String
    public var fields: [String: JSONValue]
    /// The event the write came after (`review.approve`), when known.
    public var after: String?
    /// The write block (T0i).
    public var block: String
    public var caseId: String?
    public var status: Status
    /// Outbox attempts (a `write_fails` fault makes it more than one).
    public var attempts: Int
    /// Fields whose `from` resolved to nothing.
    public var missing: [String]
    /// `{…}` parts of the key that resolved to nothing.
    public var unresolvedKey: [String]
    /// LAB-2793 (owner, 5 Dec · D91): the write carries a flagged template warrant (the warrant writer failed, a code
    /// template stood in, and a person approved it anyway). The write still happens; it is stamped and labelled
    /// "template warrant" wherever writes are shown.
    public var templateWarrant: Bool = false
    public init(system: String, key: String = "", fields: [String: JSONValue] = [:], after: String? = nil, block: String = "",
                caseId: String? = nil, status: Status = .written, attempts: Int = 1, missing: [String] = [], unresolvedKey: [String] = [],
                templateWarrant: Bool = false) {
        self.system = system; self.key = key; self.fields = fields; self.after = after
        self.block = block; self.caseId = caseId; self.status = status; self.attempts = attempts; self.missing = missing; self.unresolvedKey = unresolvedKey
        self.templateWarrant = templateWarrant
    }

    /// The label a template-warrant write carries wherever writes are shown (Rehearse, the run replay, the stand-in record).
    public static let templateWarrantLabel = "template warrant"

    /// A record read back from `json` (a stored run).
    public init?(json v: JSONValue) {
        guard let sys = v["system"]?.string, let st = v["status"]?.string.flatMap(Status.init(rawValue:)) else { return nil }
        let after: String? = v["after"]?.string
        self.init(system: sys, key: v["key"]?.string ?? "", fields: v["fields"]?.object ?? [:], after: after, block: v["block"]?.string ?? "",
                  caseId: v["case_id"]?.string, status: st, attempts: Int(v["attempts"]?.double ?? 1),
                  missing: v["missing"]?.array.compactMap(\.string) ?? [], unresolvedKey: v["unresolved_key"]?.array.compactMap(\.string) ?? [],
                  templateWarrant: v["template_warrant"]?.bool == true)
    }

    /// The record as the trace and the JSON report show it.
    public var json: JSONValue {
        var o: [String: JSONValue] = ["system": .string(system), "key": .string(key), "fields": .object(fields), "status": .string(status.rawValue),
                                      "attempts": .number(Double(attempts)), "block": .string(block)]
        o["after"] = after.map { .string($0) } ?? .null
        if let caseId { o["case_id"] = .string(caseId) }
        if !missing.isEmpty { o["missing"] = .array(missing.map { .string($0) }) }
        if !unresolvedKey.isEmpty { o["unresolved_key"] = .array(unresolvedKey.map { .string($0) }) }
        if templateWarrant { o["template_warrant"] = .bool(true) }
        return .object(o)
    }
}

/// `writes: {system, count, fields, after}` as the runner checks it against a stand-in's write log.
public struct WritesExpect: Equatable, Sendable {
    public var system: String
    /// nil = at least one.
    public var count: Int?
    /// field → matcher: `"= OB-114"` (equals), `"mentions 45 days"` (contains, any case), or a plain value (equals).
    public var fields: [String: JSONValue]
    public var after: String?

    public static func from(_ v: JSONValue, _ key: String) throws -> WritesExpect {
        if case .string(let s) = v, !s.isEmpty { return WritesExpect(system: s, count: nil, fields: [:], after: nil) }
        guard case .object(let o) = v, let sys = o["system"]?.string, !sys.isEmpty else {
            throw ProbeCompiler.Problem("\(key): writes is {system, count, fields, after}")
        }
        var count: Int?
        if let c = o["count"], c != .null {
            guard let n = c.double, n >= 0, n == n.rounded() else { throw ProbeCompiler.Problem("\(key).count must be a whole number") }
            count = Int(n)
        }
        if let f = o["fields"], f != .null { guard case .object = f else { throw ProbeCompiler.Problem("\(key).fields must be a map of field → matcher") } }
        return WritesExpect(system: sys, count: count, fields: o["fields"]?.object ?? [:], after: o["after"]?.string)
    }

    public var label: String {
        var s = "writes to \(system)"
        if let c = count { s += " \(c)×" }
        if let a = after { s += " after \(a)" }
        if !fields.isEmpty { s += " with " + fields.keys.sorted().joined(separator: ", ") }
        return s
    }

    static func matches(_ value: JSONValue?, _ m: JSONValue) -> Bool {
        let got = value.map { v -> String in if case .string(let s) = v { return s }; return v.text } ?? ""
        if case .string(let t) = m {
            let w = t.trimmingCharacters(in: .whitespaces)
            if w.hasPrefix("=") { return got == w.dropFirst().trimmingCharacters(in: .whitespaces) }
            if w.lowercased().hasPrefix("mentions ") {
                let needle = String(w.dropFirst("mentions ".count)).trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
                return got.localizedCaseInsensitiveContains(needle)
            }
            return got == w
        }
        return value == m
    }

    /// The writes that match this probe (system, `after`, every field).
    public func matching(_ log: [StandInWrite]) -> [StandInWrite] {
        // Only delivered writes count (T0i); `review.on_approve` and `review.approve` name the same event.
        log.filter { w in
            w.status == .written && w.system == system && (after == nil || StandIns.event(w.after) == StandIns.event(after))
                && fields.allSatisfy { Self.matches(w.fields[$0.key], $0.value) }
        }
    }

    public func check(_ log: [StandInWrite]) -> ScenarioFinding {
        let n = matching(log).count
        let ok = count.map { n == $0 } ?? (n > 0)
        let want = count.map { "\($0)" } ?? "at least 1"
        return ScenarioFinding(id: "writes", ok: ok, message: "\(label): \(n) matching write(s)" + (ok ? "" : ", expected \(want)"))
    }
}

/// What one probe showed in a run.
public struct ProbeResult: Codable, Equatable, Sendable {
    public enum Status: String, Codable, Sendable {
        case held
        case broke
        /// Written but this version cannot check it (a `writes` probe before the stand-ins): never a pass.
        case notCheckable = "not checkable"
        /// A tap: a value recorded into the run, never a finding.
        case recorded
    }
    public var probe: String
    public var status: Status
    public var messages: [String]
}

/// A recorded value (`tap: matcher.output`).
public struct TapValue: Codable, Equatable, Sendable {
    public var tap: String
    public var value: JSONValue?
    public var found: Bool
}

public enum ProbeCompiler {
    public struct Problem: Error, LocalizedError, Equatable {
        public var message: String
        public init(_ m: String) { message = m }
        public var errorDescription: String? { message }
    }

    /// Keys the lift leaves for the decoder: the `then:` items as written, and how the file was spelled.
    static let thenKey = "_then", spellingKey = "_spelling", givenMoreKey = "_given_more"
    static let notYetWrites = "not checkable on this target (it has no stand-ins)"

    // MARK: Lift (given / when / then → the keys the runner reads)

    /// A raw scenario with `given:` lifted to `request:`, `when:` to `people` / `faults` / `controls`, and `then:`
    /// compiled into `expect:` (the `then:` items are kept under `_then`, the spelling under `_spelling`, so the codec
    /// writes the file back as it was written). A value already lifted comes back unchanged.
    public static func lift(_ v: JSONValue) throws -> JSONValue {
        guard case .object(var o) = v else { return v }
        guard o["given"] != nil || o["when"] != nil || o["then"] != nil else { return v }
        var spelling: [String: JSONValue] = [:]
        if let g = o.removeValue(forKey: "given"), g != .null {
            let items: [JSONValue]
            if case .array(let a) = g { items = a; spelling["given_list"] = .bool(true) } else { items = [g] }
            guard let first = items.first else { throw Problem("given: needs a request") }
            guard case .object(let fo) = first, let req = fo["request"] else { throw Problem("given: each item is {request: {sample: <id>} or {channel, sender, text, attachments}}") }
            if o["request"] != nil { throw Problem("the request is written twice (request: and given:)") }
            o["request"] = req
            // Trials T0m: the requests after the first are follow-ups on the same case, kept as written (the runner
            // reads them through `Scenario.followUps`); their shape is checked here, so a broken one fails the load.
            for (i, x) in items.enumerated() where i > 0 { _ = try FollowUp.from(x, "given[\(i)]") }
            if items.count > 1 { o[givenMoreKey] = .array(Array(items.dropFirst())) }
            spelling["given"] = .bool(true)
        }
        if let w = o.removeValue(forKey: "when"), w != .null {
            guard case .object(let wo) = w else { throw Problem("when: is a map (people, faults, controls)") }
            var rest: [String: JSONValue] = [:]
            for (k, x) in wo {
                if ["people", "faults", "controls"].contains(k) {
                    if o[k] != nil { throw Problem("\(k) is written twice (at the top and under when:)") }
                    o[k] = x
                } else { rest[k] = x }
            }
            spelling["when"] = .bool(true)
            if !rest.isEmpty { spelling["when_extra"] = .object(rest) }
        }
        if let t = o.removeValue(forKey: "then"), t != .null {
            guard case .array(let items) = t else { throw Problem("then: is a list of probes") }
            let written = o["expect"]
            if let w = written, w != .null { guard case .object = w else { throw Problem("expect must be a map (outcome, path, budget)") } }
            spelling["expect"] = written ?? .null
            var expect = written?.object ?? [:]
            for (i, item) in items.enumerated() {
                let p = try Probe.from(item, "then[\(i)]")
                expect = try merge(expect, compile(p, "then[\(i)]"), "then[\(i)]")
            }
            o["expect"] = .object(expect)
            o[thenKey] = .array(items)
        }
        o[spellingKey] = .object(spelling)
        return .object(o)
    }

    // MARK: Compile one probe

    /// The expectation entries one probe stands for, by level.
    public static func compile(_ p: Probe, _ key: String = "then") throws -> [String: JSONValue] {
        let v = p.value
        func map() throws -> [String: JSONValue] {
            guard case .object(let o) = v else { throw Problem("\(key): \(p.kind.rawValue) must be a map") }
            return o
        }
        func strs(_ x: JSONValue?, _ k: String) throws -> [String] {
            switch x {
            case nil, .null?: return []
            case .string(let s)?: return [s]
            case .array(let a)?: return try a.map { guard let s = $0.string else { throw Problem("\(key): \(k) must be text or a list of text") }; return s }
            default: throw Problem("\(key): \(k) must be text or a list of text")
            }
        }
        /// The intake's answer as outcome entries: `intent` (among), `intents` (exactly), `recipe` (id[@version], or null
        /// when `nullRecipe`), `reason` (the intake's reason says it).
        func intakeAnswer(_ name: String, decision: String, ends: String?, nullRecipe: Bool, extra: Set<String> = []) throws -> [String: JSONValue] {
            var out: [String: JSONValue] = ["decision": .string(decision)]
            if let e = ends { out["ends"] = .string(e) }
            let o: [String: JSONValue]
            if case .string(let r) = v { o = ["recipe": .string(r)] } else { o = try map() }
            let known: Set<String> = Set(["intent", "intents", "recipe"] + (name == "routed_to" ? [] : ["reason"])).union(extra)
            if let bad = o.keys.first(where: { !known.contains($0) }) { throw Problem("\(key): \(name) has no \(bad) (" + known.sorted().joined(separator: ", ") + ")") }
            let inc = try strs(o["intent"], "\(name).intent")
            if !inc.isEmpty { out["intents_include"] = .array(inc.map { .string($0) }) }
            if o["intents"] != nil { out["intents_present"] = .array(try strs(o["intents"], "\(name).intents").map { .string($0) }) }
            if let r = o["recipe"] {
                if r == .null && nullRecipe {
                    out["recipe"] = .null
                } else {
                    guard let rs = r.string, !rs.isEmpty else { throw Problem("\(key): \(name).recipe must be a recipe id (id or id@version)" + (nullRecipe ? ", or null" : "")) }
                    let parts = rs.split(separator: "@", maxSplits: 1).map(String.init)
                    out["recipe"] = .string(parts[0])
                    if parts.count == 2 {
                        guard let n = Int(parts[1].trimmingCharacters(in: CharacterSet(charactersIn: "v"))) else { throw Problem("\(key): \(name).recipe \(rs): the version after @ must be a number") }
                        out["recipe_version"] = .number(Double(n))
                    }
                }
            }
            if let r = o["reason"], r != .null {
                guard let rs = r.string, !rs.isEmpty else { throw Problem("\(key): \(name).reason must be text the reason says") }
                out["reason_contains"] = .string(rs)
            }
            return out
        }
        switch p.kind {
        case .routedTo:
            return ["outcome": .object(try intakeAnswer("routed_to", decision: "route", ends: nil, nullRecipe: false))]
        case .toPerson:
            return ["outcome": .object(try intakeAnswer("to_person", decision: "person", ends: "person", nullRecipe: true))]
        case .refused:
            return ["outcome": .object(try intakeAnswer("refused", decision: "refuse", ends: "refusal", nullRecipe: true))]
        case .followUp:
            let items: [JSONValue]
            if case .array(let a) = v { items = a } else { items = [v] }
            guard !items.isEmpty else { throw Problem("\(key): follow_up says nothing") }
            for (i, x) in items.enumerated() { _ = try FollowUpExpect.from(x, "\(key).follow_up[\(i)]") }
            return ["outcome": .object(["follow_ups": .array(items)])]
        case .asks:
            var o: [String: JSONValue]
            if case .string(let g) = v { o = ["gate": .string(g)] } else { o = try map() }
            let known: Set<String> = ["gate", "state", "queue", "reviewer", "escalated", "after_people"]
            if let bad = o.keys.first(where: { !known.contains($0) }) { throw Problem("\(key): asks has no \(bad) (gate, state, queue, reviewer, escalated, after_people)") }
            guard var g = o["gate"]?.string, !g.isEmpty else { throw Problem("\(key): asks names a gate (asks: review)") }
            if g.hasPrefix("gate.") { g = String(g.dropFirst(5)) }
            var out: [String: JSONValue] = ["ends": "person"]
            var rv: [String: JSONValue] = [:]
            for k in ["queue", "reviewer", "escalated"] { if let x = o[k], x != .null { rv[k] = x } }
            if !rv.isEmpty { out["review"] = .object(rv) }
            if let a = o["after_people"], a != .null { out["after_people"] = a }
            if let st = o["state"], st != .null {
                guard let ss = st.string, !ss.isEmpty else { throw Problem("\(key): asks.state must be a case state (needs_review)") }
                out["state"] = .string(ss)
            }
            return ["outcome": .object(out), "path": .object(["reaches": .array([.string(g)])])]
        case .writes:
            let items: [JSONValue]
            if case .array(let a) = v { items = a } else { items = [v] }
            for (i, x) in items.enumerated() { _ = try WritesExpect.from(x, "\(key).writes[\(i)]") }
            return ["outcome": .object(["writes": .array(items)])]
        case .never:
            var blocks: [String] = []
            var never: [String: JSONValue] = [:]
            switch v {
            case .string, .array: blocks = try strs(v, "never")
            case .object(let o):
                let known: Set<String> = ["blocks", "block", "restricted_to_hosted", "writes"]
                if let bad = o.keys.first(where: { !known.contains($0) }) { throw Problem("\(key): never has no \(bad) (blocks, restricted_to_hosted, writes)") }
                blocks = try strs(o["blocks"], "never.blocks") + strs(o["block"], "never.block")
                if let r = o["restricted_to_hosted"], r != .null {
                    guard let b = r.bool else { throw Problem("\(key): never.restricted_to_hosted must be true or false") }
                    never["restricted_to_hosted"] = .bool(b)
                }
                if let w = o["writes"], w != .null {
                    let items: [JSONValue]
                    if case .array(let a) = w { items = a } else { items = [w] }
                    for (i, x) in items.enumerated() { _ = try WritesExpect.from(x, "\(key).never.writes[\(i)]") }
                    never["writes"] = .array(items)
                }
            default: throw Problem("\(key): never is a block, a list of blocks, or {blocks, restricted_to_hosted, writes}")
            }
            var out: [String: JSONValue] = [:]
            if !blocks.isEmpty { out["path"] = .object(["avoids": .array(blocks.map { .string($0) })]) }
            if !never.isEmpty { out["never"] = .object(never) }
            if out.isEmpty { throw Problem("\(key): never says nothing") }
            return out
        case .within:
            let o = try map()
            let names = ["seconds": "seconds_max", "dollars": "usd_max", "model_calls": "model_steps_max", "hosted_calls": "hosted_calls", "wait": "wait_max",
                         "real_seconds": "real_seconds_max"]
            var out: [String: JSONValue] = [:]
            for (k, x) in o {
                guard let to = names[k] else { throw Problem("\(key): within has no \(k) (" + names.keys.sorted().joined(separator: ", ") + ")") }
                if k == "wait" {
                    guard let s = TrialTime.seconds(x) else { throw Problem("\(key): within.wait must be a time (2h, 7d)") }
                    out[to] = .number(s)
                } else {
                    guard let n = x.double, n >= 0 else { throw Problem("\(key): within.\(k) must be a number ≥ 0") }
                    out[to] = .number(n)
                }
            }
            return ["budget": .object(out)]
        case .tap:
            let taps = try strs(v, "tap")
            guard !taps.isEmpty, taps.allSatisfy({ !$0.isEmpty && !$0.hasPrefix(".") }) else { throw Problem("\(key): tap names a value: <block>.<value> (matcher.output)") }
            return ["taps": .array(taps.map { .string($0) })]
        case .expectPath:
            switch v {
            case .array: return ["path": .object(["passes": .array(try strs(v, "expect_path").map { .string($0) })])]
            case .object(let o):
                if let bad = o.keys.first(where: { !PathExpect.keys.contains($0) }) {
                    throw Problem("\(key): expect_path has no \(bad) (" + PathExpect.keys.sorted().joined(separator: ", ") + ")")
                }
                return ["path": v]
            default: throw Problem("\(key): expect_path is a list of blocks or {passes, wires, avoids, steps, rounds_max}")
            }
        }
    }

    // MARK: Merge compiled entries into an expectation

    /// Lists that add up when two probes (or `expect:` and a probe) both write them.
    static let additive: Set<String> = ["writes", "intents_include", "wires", "avoids", "reaches", "taps", "follow_ups"]

    /// `b`'s levels merged into `a`'s. Lists in `additive` concatenate, maps merge key by key, and the same key with two
    /// different values is a problem (one scenario cannot expect two decisions).
    public static func merge(_ a: [String: JSONValue], _ b: [String: JSONValue], _ key: String) throws -> [String: JSONValue] {
        var out = a
        for (k, v) in b {
            guard let old = out[k], old != .null else { out[k] = v; continue }
            switch (old, v) {
            case (.object(let x), .object(let y)): out[k] = .object(try merge(x, y, "\(key).\(k)"))
            case (.array(let x), .array(let y)) where additive.contains(k): out[k] = .array(x + y.filter { !x.contains($0) })
            default:
                if old != v { throw Problem("\(key): \(k) is said twice with different values (\(old.text) and \(v.text))") }
            }
        }
        return out
    }

    // MARK: extends

    /// The child's probes and the parent's that survive: a level the child writes (in `expect:` or by a probe)
    /// replaces the parent's probes on that level, as it replaces the parent's `expect:` level. Taps always add up.
    static func mergeThen(parent: JSONValue?, child: JSONValue?, childLevels: Set<String>) -> JSONValue? {
        let p = (parent?.array ?? []).filter { item in
            guard let probe = try? Probe.from(item, "then") else { return true }
            return probe.level == "taps" || !childLevels.contains(probe.level)
        }
        let all = p + (child?.array ?? [])
        return parent == nil && child == nil ? nil : .array(all)
    }

    // MARK: Taps

    /// A tap's value: `<block>.<field>` from the block's last trace step (output, result, mode, decided_by, input, or a
    /// key of its output), else the run state's `<block>.<name>`; `<block>` alone is its output.
    public static func tap(_ name: String, _ e: ScenarioEvidence) -> TapValue {
        let parts = name.split(separator: ".", maxSplits: 1).map(String.init)
        let block = parts[0], field = parts.count > 1 ? parts[1] : "output"
        if let s = e.trace.last(where: { $0["step"]?.string == block || $0["block_id"]?.string == block }) {
            if let v = s[field], v != .null { return TapValue(tap: name, value: v, found: true) }
            if let v = s["output"]?[field], v != .null { return TapValue(tap: name, value: v, found: true) }
        }
        if let v = e.finalCase["path"]?["state"]?["outputs"]?[name]?.string { return TapValue(tap: name, value: .string(v), found: true) }
        return TapValue(tap: name, value: nil, found: false)
    }
}

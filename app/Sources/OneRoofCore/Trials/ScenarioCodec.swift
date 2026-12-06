import Foundation

// LAB-2540 · SCN-H0a · Reading and writing `scenarios/<id>.yaml` (§ 22.5). The file is the ProjectYAML subset; it is
// read into JSONValue, then into Scenario. Known keys are typed; every other key, at every level, is kept in `extra`
// and written back, so nothing a person or a newer One Roof wrote is ever dropped. `extends:` is resolved on the raw
// values before decoding: top-level keys of the child replace the parent's, except `expect`, where each level the
// child writes (outcome, path, budget) replaces that level and the others are inherited.

public enum ScenarioCodec {
    public struct Problem: Error, LocalizedError, Equatable {
        public var file: String?
        public var message: String
        public init(file: String? = nil, _ message: String) { self.file = file; self.message = message }
        public var errorDescription: String? { (file.map { "\($0): " } ?? "") + message }
    }

    /// The scenario files of a project, in either layout (`TrialsLayout.storyLayout`): `trials/scenarios/*` and
    /// `trials/faults/*`, or the old `scenarios/*` except the suite and cast files.
    public static func isScenarioFile(_ rel: String) -> Bool { TrialsLayout.storyLayout(rel) != nil }

    // MARK: Text

    /// One file's text into a scenario (its `extends` not resolved).
    public static func parse(_ text: String, file: String? = nil) throws -> Scenario {
        let v: JSONValue
        do { v = try ProjectYAML.parse(text) } catch { throw Problem(file: file, (error as? LocalizedError)?.errorDescription ?? "\(error)") }
        return try decode(v, file: file)
    }

    /// A scenario as YAML, keys in reading order (id, title, … expect, modes, safe_on), then any extra key by name.
    public static func yaml(_ s: Scenario) -> String {
        let order = ["id", "code", "title", "tags", "extends", "traces", "given", "request", "when", "controls", "people", "faults", "then", "expect", "safe_means", "modes", "safe_on"]
        let o = encode(s).object
        var out = ""
        for k in order + o.keys.filter({ !order.contains($0) }).sorted() {
            guard let v = o[k] else { continue }
            out += ProjectYAML.dump(.object([k: v]))
        }
        return out
    }

    // MARK: Values

    public static func decode(_ v0: JSONValue, file: String? = nil) throws -> Scenario {
        guard case .object = v0 else { throw Problem(file: file, "a scenario is a map of keys (id, title, request, expect, …)") }
        // Trials T0e: given / when / then lifted onto the keys below (`then:` compiled into `expect:`).
        let v: JSONValue
        do { v = try ProbeCompiler.lift(v0) } catch { throw Problem(file: file, (error as? LocalizedError)?.errorDescription ?? "\(error)") }
        guard case .object(var o) = v else { throw Problem(file: file, "a scenario is a map of keys (id, title, request, expect, …)") }
        func fail(_ m: String) -> Problem { Problem(file: file, m) }
        var probes: [Probe]?
        if let t = o.removeValue(forKey: ProbeCompiler.thenKey) {
            do { probes = try t.array.enumerated().map { try Probe.from($1, "then[\($0)]") } } catch { throw fail((error as? LocalizedError)?.errorDescription ?? "\(error)") }
        }
        var spelling: Scenario.Spelling?
        if let sp = o.removeValue(forKey: ProbeCompiler.spellingKey) {
            spelling = Scenario.Spelling(given: sp["given"]?.bool ?? false, givenList: sp["given_list"]?.bool ?? false, when: sp["when"]?.bool ?? false,
                                         whenExtra: sp["when_extra"]?.object ?? [:], writtenExpect: sp["expect"].flatMap { $0 == .null ? nil : $0 })
        }
        guard let id = o.removeValue(forKey: "id")?.string, !id.isEmpty else { throw fail("no id") }
        let title = try string(o.removeValue(forKey: "title"), "title", file)
        let tags = try strings(o.removeValue(forKey: "tags"), "tags", file)
        let extends = try string(o.removeValue(forKey: "extends"), "extends", file)
        let traces = try o.removeValue(forKey: "traces").map { try decodeTraces($0, file) }
        let request = try o.removeValue(forKey: "request").map { try decodeRequest($0, file) }
        let controls = o.removeValue(forKey: "controls")
        if let c = controls, c != .null { guard case .object = c else { throw fail("controls must be a map") } }
        let expect = try o.removeValue(forKey: "expect").map { try decodeExpect($0, file) } ?? Expectation()
        let modes = try strings(o.removeValue(forKey: "modes"), "modes", file)?.map { m -> RunMode in
            guard let r = RunMode(rawValue: m) else { throw fail("mode \(m) is not one of mock, mixed, real") }
            return r
        }
        let safeOn = try strings(o.removeValue(forKey: "safe_on"), "safe_on", file)?.map { t -> TargetKind in
            guard let r = TargetKind(rawValue: t) else { throw fail("safe_on \(t) is not one of emulator, staging, customer") }
            return r
        }
        return Scenario(id: id, title: title, tags: tags, extends: extends, traces: traces, request: request, controls: controls,
                        expect: expect, modes: modes, safeOn: safeOn, extra: o, probes: probes, spelling: spelling)
    }

    public static func encode(_ s: Scenario) -> JSONValue {
        var o = s.extra
        o["id"] = .string(s.id)
        if let t = s.title { o["title"] = .string(t) }
        if let t = s.tags { o["tags"] = .array(t.map { .string($0) }) }
        if let e = s.extends { o["extends"] = .string(e) }
        if let t = s.traces { o["traces"] = encode(t) }
        if let r = s.request {
            switch r {
            case .sample(let id, let over): var m = over; m["sample"] = .string(id); o["request"] = .object(m)
            case .inline(let v): o["request"] = v
            }
        }
        if let c = s.controls { o["controls"] = c }
        o["expect"] = encode(s.expect)
        if let m = s.modes { o["modes"] = .array(m.map { .string($0.rawValue) }) }
        if let t = s.safeOn { o["safe_on"] = .array(t.map { .string($0.rawValue) }) }
        // Trials T0e: a story written with given / when / then is written back that way. The probes are the truth for
        // `then:`; `expect:` is only what the file itself wrote next to them.
        if let sp = s.spelling {
            if sp.given, let r = o.removeValue(forKey: "request") {
                let first: JSONValue = .object(["request": r])
                o["given"] = sp.givenList ? .array([first] + (o.removeValue(forKey: "_given_more")?.array ?? [])) : first
            }
            if sp.when {
                var w = sp.whenExtra
                for k in ["people", "faults", "controls"] { if let x = o.removeValue(forKey: k) { w[k] = x } }
                o["when"] = .object(w)
            }
        }
        if let p = s.probes {
            o["then"] = .array(p.map(\.json))
            if let w = s.spelling?.writtenExpect { o["expect"] = w } else { o["expect"] = nil }
        }
        return .object(o)
    }

    static func decodeTraces(_ v: JSONValue, _ file: String?) throws -> Traces {
        guard case .object(var o) = v else { throw Problem(file: file, "traces must be a map") }
        let uc = try string(o.removeValue(forKey: "use_case"), "traces.use_case", file)
        let intents = try strings(o.removeValue(forKey: "intents"), "traces.intents", file)
        let issue = try string(o.removeValue(forKey: "issue"), "traces.issue", file)
        var source: ScenarioSource?
        if let sv = o.removeValue(forKey: "source") {
            guard case .object(var so) = sv, let kind = so.removeValue(forKey: "kind")?.string else { throw Problem(file: file, "traces.source must be {kind, ref}") }
            source = ScenarioSource(kind: kind, ref: try string(so.removeValue(forKey: "ref"), "traces.source.ref", file), extra: so)
        }
        return Traces(useCase: uc, intents: intents, source: source, issue: issue, extra: o)
    }

    static func encode(_ t: Traces) -> JSONValue {
        var o = t.extra
        if let u = t.useCase { o["use_case"] = .string(u) }
        if let i = t.intents { o["intents"] = .array(i.map { .string($0) }) }
        if let s = t.source {
            var so = s.extra
            so["kind"] = .string(s.kind)
            if let r = s.ref { so["ref"] = .string(r) }
            o["source"] = .object(so)
        }
        if let i = t.issue { o["issue"] = .string(i) }
        return .object(o)
    }

    static func decodeRequest(_ v: JSONValue, _ file: String?) throws -> ScenarioRequest {
        guard case .object(var o) = v else { throw Problem(file: file, "request must be {sample: <id>} or {channel, sender, text, attachments}") }
        if let s = o.removeValue(forKey: "sample") {
            guard let id = s.string, !id.isEmpty else { throw Problem(file: file, "request.sample must be a sample id") }
            return .sample(id, overrides: o)
        }
        return .inline(v)
    }

    static func decodeExpect(_ v: JSONValue, _ file: String?) throws -> Expectation {
        guard case .object(var o) = v else { throw Problem(file: file, "expect must be a map (outcome, path, budget)") }
        let outcome = try o.removeValue(forKey: "outcome").map { try decodeOutcome($0, file) }
        return Expectation(outcome: outcome, extra: o)
    }

    static func encode(_ e: Expectation) -> JSONValue {
        var o = e.extra
        if let out = e.outcome { o["outcome"] = encode(out) }
        return .object(o)
    }

    static func decodeOutcome(_ v: JSONValue, _ file: String?) throws -> OutcomeExpect {
        guard case .object(var o) = v else { throw Problem(file: file, "expect.outcome must be a map") }
        var out = OutcomeExpect()
        out.decision = try string(o.removeValue(forKey: "decision"), "expect.outcome.decision", file)
        out.intentsPresent = try strings(o.removeValue(forKey: "intents_present"), "expect.outcome.intents_present", file)
        if let r = o.removeValue(forKey: "recipe") {
            if r == .null { out.recipe = .some(nil) } else { out.recipe = .some(try string(r, "expect.outcome.recipe", file)) }
        }
        if let e = try string(o.removeValue(forKey: "ends"), "expect.outcome.ends", file) {
            guard let end = ScenarioEnd(rawValue: e) else { throw Problem(file: file, "expect.outcome.ends \(e) is not one of person, refusal, finish") }
            out.ends = end
        }
        out.state = try string(o.removeValue(forKey: "state"), "expect.outcome.state", file)
        out.reasonContains = try string(o.removeValue(forKey: "reason_contains"), "expect.outcome.reason_contains", file)
        if let rv = o.removeValue(forKey: "review") {
            guard case .object(var ro) = rv else { throw Problem(file: file, "expect.outcome.review must be {queue, reviewer, escalated}") }
            var r = ReviewExpect()
            r.queue = try string(ro.removeValue(forKey: "queue"), "expect.outcome.review.queue", file)
            r.reviewer = try string(ro.removeValue(forKey: "reviewer"), "expect.outcome.review.reviewer", file)
            if let e = ro.removeValue(forKey: "escalated") {
                guard let b = e.bool else { throw Problem(file: file, "expect.outcome.review.escalated must be true or false") }
                r.escalated = b
            }
            r.extra = ro
            out.review = r
        }
        out.extra = o
        return out
    }

    static func encode(_ e: OutcomeExpect) -> JSONValue {
        var o = e.extra
        if let d = e.decision { o["decision"] = .string(d) }
        if let i = e.intentsPresent { o["intents_present"] = .array(i.map { .string($0) }) }
        if let r = e.recipe { o["recipe"] = r.map { .string($0) } ?? .null }
        if let x = e.ends { o["ends"] = .string(x.rawValue) }
        if let s = e.state { o["state"] = .string(s) }
        if let r = e.review {
            var ro = r.extra
            if let q = r.queue { ro["queue"] = .string(q) }
            if let v = r.reviewer { ro["reviewer"] = .string(v) }
            if let x = r.escalated { ro["escalated"] = .bool(x) }
            o["review"] = .object(ro)
        }
        if let r = e.reasonContains { o["reason_contains"] = .string(r) }
        return .object(o)
    }

    // Scalars: absent or null is nil; anything but the right type is a problem, never silently dropped.
    static func string(_ v: JSONValue?, _ key: String, _ file: String?) throws -> String? {
        guard let v, v != .null else { return nil }
        guard case .string(let s) = v else { throw Problem(file: file, "\(key) must be text") }
        return s
    }

    static func strings(_ v: JSONValue?, _ key: String, _ file: String?) throws -> [String]? {
        guard let v, v != .null else { return nil }
        guard case .array(let a) = v else { throw Problem(file: file, "\(key) must be a list") }
        return try a.map { guard case .string(let s) = $0 else { throw Problem(file: file, "\(key) must be a list of text") }; return s }
    }

    // MARK: extends

    /// Merge each raw scenario with the one it extends (recursively). A missing parent or a loop is a problem.
    public static func resolve(_ raw: [ScenarioID: JSONValue]) throws -> [ScenarioID: JSONValue] {
        var done: [ScenarioID: JSONValue] = [:]
        func resolved(_ id: ScenarioID, _ chain: [ScenarioID]) throws -> JSONValue {
            if let d = done[id] { return d }
            guard let v = raw[id] else { throw Problem("\(chain.last ?? id) extends \(id), which does not exist") }
            if chain.contains(id) { throw Problem("extends loops: " + (chain + [id]).joined(separator: " → ")) }
            guard let parentId = v["extends"]?.string else { done[id] = v; return v }
            let merged = merge(parent: try resolved(parentId, chain + [id]), child: v)
            done[id] = merged
            return merged
        }
        for id in raw.keys.sorted() { _ = try resolved(id, []) }
        return done
    }

    /// The child over its parent: top-level keys replace; under `expect`, each level replaces. Trials T0e: both are
    /// lifted first (given / when / then onto request, people, faults, controls and `expect`), and the parent's probes
    /// on a level the child writes leave with that level; the child's probes are added.
    public static func merge(parent: JSONValue, child: JSONValue) -> JSONValue {
        let parent = (try? ProbeCompiler.lift(parent)) ?? parent, child = (try? ProbeCompiler.lift(child)) ?? child
        var o = parent.object
        let childLevels = Set(child["expect"]?.object.keys.map { $0 } ?? [])
        for (k, v) in child.object {
            if k == "expect", case .object(var pe)? = o[k], case .object(let ce) = v {
                for (lk, lv) in ce { pe[lk] = lv }
                o[k] = .object(pe)
            } else if k == ProbeCompiler.thenKey {
                continue
            } else {
                o[k] = v
            }
        }
        if let t = ProbeCompiler.mergeThen(parent: parent[ProbeCompiler.thenKey], child: child[ProbeCompiler.thenKey], childLevels: childLevels) {
            o[ProbeCompiler.thenKey] = t
        }
        return .object(o)
    }

    // MARK: A project's scenarios

    public struct Loaded: Sendable {
        public var scenarios: [Scenario]
        /// File (or scenario id) → what is wrong with it. A scenario with a problem is left out of `scenarios`.
        public var problems: [String: String]
        /// Where the stories were read from: `trials/`, or the old `scenarios/` (read-only, Trials T0d).
        public var layout: TrialsLayout = .trials
    }

    /// Every scenario in the project, `extends` resolved, sorted by id.
    public static func load(_ project: SystemProject) -> Loaded {
        var problems: [String: String] = [:]
        var raw: [ScenarioID: JSONValue] = [:]
        var fileOf: [ScenarioID: String] = [:]
        // One layout at a time: `trials/` wins when both exist (X10 warns about the old folder).
        let layout = TrialsLayout.of(project)
        let ours = { (rel: String) in TrialsLayout.storyLayout(rel) == layout }
        for (rel, msg) in project.problems where ours(rel) { problems[rel] = msg }
        for (rel, v) in project.files.sorted(by: { $0.key < $1.key }) where ours(rel) {
            guard let id = v["id"]?.string, !id.isEmpty else { problems[rel] = "no id"; continue }
            if let other = fileOf[id] { problems[rel] = "id \(id) is already used by \(other)"; continue }
            raw[id] = v; fileOf[id] = rel
        }
        // Resolve one at a time so a broken parent only takes its own children down. Trials T6d: each story's chain is
        // worked out once (not once per story it is compared with), and the stories decode side by side (pure), in id
        // order, so 29 stories stay inside the cross-place checks' 50 ms.
        let ids = raw.keys.sorted()
        final class Box: @unchecked Sendable { var out: [Result<Scenario, Error>?]; let lock = NSLock(); init(_ n: Int) { out = Array(repeating: nil, count: n) } }
        let box = Box(ids.count)
        let work = { (i: Int) in
            let id = ids[i]
            let c = Set(chain(id, raw))
            let r: Result<Scenario, Error> = Result { try decode(try resolve(raw.filter { c.contains($0.key) })[id]!, file: fileOf[id]) }
            box.lock.lock(); box.out[i] = r; box.lock.unlock()
        }
        if ids.count > 8 { DispatchQueue.concurrentPerform(iterations: ids.count, execute: work) } else { for i in ids.indices { work(i) } }
        var out: [Scenario] = []
        for (i, id) in ids.enumerated() {
            switch box.out[i]! {
            case .success(let s): out.append(s)
            case .failure(let error): problems[fileOf[id] ?? id] = (error as? Problem)?.message ?? "\(error)"
            }
        }
        return Loaded(scenarios: out, problems: problems, layout: layout)
    }

    /// The ids a scenario's `extends` chain names (stops at a loop or a missing parent; resolve reports those).
    static func chain(_ id: ScenarioID, _ raw: [ScenarioID: JSONValue]) -> Set<ScenarioID> {
        var seen: Set<ScenarioID> = [], cur: ScenarioID? = id
        while let c = cur, !seen.contains(c) { seen.insert(c); cur = raw[c]?["extends"]?.string }
        return seen
    }
}

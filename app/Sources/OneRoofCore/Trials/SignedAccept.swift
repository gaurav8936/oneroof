import Foundation

// LAB-2715 · Trials T3f · Signed acceptance (D85, D89; design 08_trials § 10). Two acts, both signed, both counted:
//
//   1. **Accept the differences** (a *changed* result: every probe held, the normalised outcome moved). Writes
//      `trials/.baseline/<id>.json`, as H2 did, with `accepted_by` = the signer.
//   2. **Accept new behaviour** (a probe broke and the expectation is what is wrong). Edits each broken probe in the
//      scenario file to what the run did, and appends one entry to the file's `accepted:` list:
//        accepted:
//          - {at: …, by: owner, note: "…", now: ["then[1] asks {…}"], run: 12, was: ["then[1] asks {…}"]}
//      The edit goes through `ProjectEdits` (comments, order and untouched lines kept), so the pull request diff shows
//      exactly the probe and the entry. Accepting never edits an expectation *silently*.
//
// **The signer is a `team.yaml` id, never a free-text name** (the repo is public and the release check scans it for
// names): a person's id (`rev-acme-gc-reg`), a role card's id (`escalation`), or an id in the optional `signers:` list
// (`{id: owner, says: …}`), for people who sign but review nothing. `suites.yaml defaults.accept.signatures` says how
// many distinct signers an acceptance needs (1, D85).
//
// An invariant (I1–I7) never takes an acceptance: it is a rule of the system, fixed in the system. A new behaviour that
// cannot be written as probes (the scenario still fails after the edit) is refused, and the file is left as it was.

public enum Signers {
    /// Every id that may sign, with what it is: "person · General Counsel", "role card · Escalation reviewer", "signer".
    public static func all(_ p: SystemProject) -> [(id: String, what: String)] {
        guard let team = p.files["team.yaml"] ?? p.files["team/team.yaml"] else { return [] }
        var out: [(String, String)] = []
        var seen = Set<String>()
        func add(_ id: String?, _ what: String) { if let id, !id.isEmpty, seen.insert(id).inserted { out.append((id, what)) } }
        for s in team["signers"]?.array ?? [] { add(s["id"]?.string, "signer" + ((s["title"]?.string ?? s["says"]?.string).map { " · \($0)" } ?? "")) }
        for r in team["people"]?.array ?? [] { add(r["id"]?.string, "person" + (r["name"]?.string.map { " · \($0)" } ?? "")) }
        for r in team["roles"]?.array ?? [] { add(r["id"]?.string, "role card" + (r["name"]?.string.map { " · \($0)" } ?? "")) }
        return out
    }

    public struct Refusal: Error, LocalizedError, Equatable {
        public var message: String
        public init(_ m: String) { message = m }
        public var errorDescription: String? { message }
    }

    /// The signers, checked: each is a `team.yaml` id, and there are at least `signatures` distinct ones. Accepts
    /// `owner,rev-acme-gc-reg` as two.
    public static func check(_ given: [String], project p: SystemProject, signatures: Int = 1) throws -> [String] {
        let by = given.flatMap { $0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } }.filter { !$0.isEmpty }
        let ids = all(p)
        guard !ids.isEmpty else {
            throw Refusal("\(p.name) has no team.yaml with people, role cards or signers: an acceptance is signed by a team id, so add the signer there first")
        }
        guard !by.isEmpty else {
            throw Refusal("an acceptance is signed: give --by <team id> (" + ids.prefix(8).map(\.id).joined(separator: ", ") + (ids.count > 8 ? ", …" : "") + ")")
        }
        let known = Set(ids.map(\.id))
        let unknown = by.filter { !known.contains($0) }
        if !unknown.isEmpty {
            throw Refusal("\(unknown.joined(separator: ", ")) is not an id in team.yaml: sign with a team id, never a name (" +
                          ids.prefix(8).map(\.id).joined(separator: ", ") + (ids.count > 8 ? ", …" : "") + ")")
        }
        var distinct: [String] = []
        for b in by where !distinct.contains(b) { distinct.append(b) }
        if distinct.count < signatures {
            throw Refusal("this project needs \(signatures) different signers (suites.yaml defaults.accept.signatures); got \(distinct.joined(separator: ", "))")
        }
        return distinct
    }
}

public enum SignedAccept {
    /// One scenario file edit, worked out but not written.
    public struct Edit: Equatable, Sendable {
        public var scenario: ScenarioID
        public var file: String
        public var before: String
        public var after: String
        /// The probes as they were, and as they are now ("removed" for a probe that is gone).
        public var was: [String]
        public var now: [String]
    }

    public typealias Refusal = Signers.Refusal

    /// "owner" or ["owner", "rev-acme-gc-reg"].
    static func byValue(_ by: [String]) -> JSONValue { by.count == 1 ? .string(by[0]) : .array(by.map { .string($0) }) }

    // MARK: Accept the differences

    /// Writes each changed scenario's baseline from a stored run, signed. Returns one line per scenario.
    @discardableResult
    public static func acceptDifferences(project p: SystemProject, ids: [ScenarioID], run: StoredRun, by: [String], note: String, at: Date = Date()) throws -> [String] {
        let note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !note.isEmpty else { throw Refusal("write why the new outcome is right: an acceptance carries a note") }
        var out: [String] = []
        for id in ids {
            guard let s = run.scenario(id), let o = s.outcome else { throw Refusal("\(id) is not in run #\(run.number), or has no outcome there") }
            guard s.result == "pass" || s.result == "changed" else { throw Refusal("\(id) failed in run #\(run.number): accept its new behaviour instead (a probe broke)") }
            let wrote = try Baselines.write(p, id, outcome: o, note: note, by: by.joined(separator: ","), at: at)
            out.append(wrote ? "accepted the differences of \(id) → \(Baselines.folderOf(p))/\(id).json (signed \(by.joined(separator: ", ")))" : "\(id): baseline unchanged")
        }
        return out
    }

    /// Trials T4 × T3f: Impact's "Save and accept n differences", signed. Writes the pending files (formatting kept),
    /// then each changed or better scenario's baseline from the previewed outcome, `accepted_by` = the signers.
    public static func saveAndAcceptImpact(project p: SystemProject, pending: [String: JSONValue], accept: [(id: ScenarioID, outcome: NormalisedOutcome, verdict: String)],
                                           headline: String, by: [String], at: Date = Date()) throws -> String {
        guard !by.isEmpty else { throw Refusal("an acceptance is signed: pick a team.yaml id") }
        let written = pending.isEmpty ? [] : try ProjectEdits.save(pending, project: p.root, readOnly: p.readOnly)
        let saved = try SystemProject.load(p.root, readOnly: p.readOnly)
        var accepted: [String] = []
        for a in accept {
            if try Baselines.write(saved, a.id, outcome: a.outcome, note: "impact: \(headline) (\(a.verdict))", by: by.joined(separator: ","), at: at) { accepted.append(a.id) }
        }
        return "Saved " + (written.isEmpty ? "nothing new" : written.joined(separator: ", ")) + " · accepted \(accepted.count) difference(s) signed by \(by.joined(separator: ", "))"
    }

    // MARK: Accept new behaviour

    /// The file a scenario was read from (as the project holds it).
    public static func file(of id: ScenarioID, in p: SystemProject) -> String? {
        let layout = TrialsLayout.of(p)
        return p.files.keys.sorted().first { TrialsLayout.storyLayout($0) == layout && p.files[$0]?["id"]?.string == id }
    }

    /// Works out the edit "accept new behaviour" makes: each broken probe (or `expect:` entry) rewritten to what the
    /// stored scenario did, plus the `accepted:` entry. Throws when the result cannot be accepted (an invariant broke,
    /// nothing broke, the probe comes from the scenario it extends).
    public static func newBehaviour(project p: SystemProject, scenario s: StoredScenario, run: Int?, by: [String], note: String,
                                    at: Date = Date()) throws -> Edit {
        let note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !note.isEmpty else { throw Refusal("write why the new behaviour is right: an acceptance carries a note") }
        if p.readOnly { throw Refusal("\(p.root) is read-only: copy it to a new project to accept anything") }
        if TrialsLayout.of(p) == .legacy { throw Refusal(TrialsLayout.readOnlyMessage(p.name)) }
        guard s.result == "fail" else { throw Refusal("\(s.id) did not fail" + (s.result == "changed" ? ": accept its differences instead (no probe broke)" : "")) }
        if let inv = s.rules.first(where: { !$0.ok }) {
            throw Refusal("\(s.id) broke invariant \(inv.id) (\(inv.message)): an invariant is a rule of the system, so it is fixed, never accepted")
        }
        guard let rel = file(of: s.id, in: p) else { throw Refusal("no file for scenario \(s.id)") }
        let path = (p.root as NSString).appendingPathComponent(rel)
        let before = try String(contentsOfFile: path, encoding: .utf8)
        guard case .object(var raw) = try DocFile.parse(before).root.json else { throw Refusal("\(rel) is not a map") }
        guard let o = s.outcome else { throw Refusal("\(s.id) has no outcome in the run (it never ran): nothing to accept") }
        let e = s.evidence?.evidence
        var was: [String] = [], now: [String] = []

        // Probes (`then:`).
        if case .array(var items)? = raw["then"] {
            let statuses = s.probes ?? []
            var drop: [Int] = []
            for (i, item) in items.enumerated() {
                guard let probe = try? Probe.from(item, "then[\(i)]") else { continue }
                let st = statuses.count == items.count ? statuses[i] : statuses.first { $0.probe == probe.text }
                guard st?.status == .broke else { continue }
                guard let v = derive(probe.kind, probe.value, o, e) else {
                    throw Refusal("\(s.id): then[\(i)] \(probe.text) cannot be rewritten to what the run did (" +
                                  (st?.messages.first ?? "it broke") + "): edit the scenario by hand, or fix the system")
                }
                was.append("then[\(i)] \(probe.text)")
                if v == .null { drop.append(i); now.append("then[\(i)] removed") }
                else { items[i] = .object([probe.kind.rawValue: v]); now.append("then[\(i)] \(Probe(kind: probe.kind, value: v).text)") }
            }
            for i in drop.reversed() { items.remove(at: i) }
            raw["then"] = .array(items)
        }
        // `expect:` entries.
        if case .object(var ex)? = raw["expect"] {
            let broken = (s.expectations).filter { !$0.ok }.map(\.id)
            if case .object(var oc)? = ex["outcome"] {
                for key in ["decision", "intents_present", "recipe", "ends", "state"] where oc[key] != nil && broken.contains(key) {
                    let v: JSONValue? = {
                        switch key {
                        case "decision": return o.decision.map { .string($0) }
                        case "intents_present": return .array(o.intents.map { .string($0) })
                        case "recipe": return o.recipe.map { .string($0) } ?? .null
                        case "ends": return o.end.map { .string($0) }
                        default: return o.state.map { .string($0) }
                        }
                    }()
                    guard let v else { throw Refusal("\(s.id): expect.outcome.\(key) cannot be rewritten (the run has none)") }
                    was.append("expect.outcome.\(key) \(Probe.flow(oc[key]!))"); now.append("expect.outcome.\(key) \(Probe.flow(v))")
                    oc[key] = v
                }
                if case .object(var rv)? = oc["review"] {
                    for k in ["queue", "reviewer", "escalated"] where rv[k] != nil && broken.contains("review.\(k)") {
                        let v: JSONValue = k == "escalated" ? (o.review.map { .bool($0.escalated) } ?? .null)
                            : ((k == "queue" ? o.review?.queue : o.review?.reviewer).map { .string($0) } ?? .null)
                        was.append("expect.outcome.review.\(k) \(Probe.flow(rv[k]!))"); now.append("expect.outcome.review.\(k) \(Probe.flow(v))")
                        rv[k] = v
                    }
                    oc["review"] = .object(rv)
                }
                ex["outcome"] = .object(oc)
            }
            if let path = ex["path"], broken.contains(where: { $0.hasPrefix("path.") }) {
                guard let v = derivePath(path, o, e) else { throw Refusal("\(s.id): expect.path cannot be rewritten to what the run did: edit it by hand") }
                if v != path { was.append("expect.path \(Probe.flow(path))"); now.append("expect.path \(Probe.flow(v))"); ex["path"] = v }
            }
            if let b = ex["budget"], broken.contains(where: { $0.hasPrefix("budget.") }) {
                let keys = ["seconds_max": "seconds", "usd_max": "dollars", "model_steps_max": "model_calls", "hosted_calls": "hosted_calls", "wait_max": "wait",
                            "real_seconds_max": "real_seconds"]
                var w: [String: JSONValue] = [:]
                for (k, v) in b.object { if let m = keys[k] { w[m] = v } }
                guard let nw = derive(.within, .object(w), o, e) else { throw Refusal("\(s.id): expect.budget cannot be rewritten") }
                var nb = b.object
                for (k, m) in keys where nb[k] != nil { nb[k] = nw[m] ?? nb[k] }
                if .object(nb) != b { was.append("expect.budget \(Probe.flow(b))"); now.append("expect.budget \(Probe.flow(.object(nb)))"); ex["budget"] = .object(nb) }
            }
            raw["expect"] = .object(ex)
        }
        guard !was.isEmpty else {
            let first = (s.expectations + s.rules).first { !$0.ok }
            throw Refusal("\(s.id): nothing in \(rel) can take the new behaviour" + (first.map { " (\($0.id): \($0.message))" } ?? "") +
                          ((raw["extends"]?.string).map { ": the broken expectation may come from \($0), accept it there" } ?? ""))
        }
        var entry: [String: JSONValue] = ["by": byValue(by), "at": .string(Baselines.iso(at)), "note": .string(note),
                                          "was": .array(was.map { .string($0) }), "now": .array(now.map { .string($0) })]
        if let run { entry["run"] = .number(Double(run)) }
        raw["accepted"] = .array((raw["accepted"]?.array ?? []) + [.object(entry)])
        guard var doc = try? DocFile.parse(before) else { throw Refusal("\(rel) cannot be read") }
        doc.root = DocTree.merge(doc.root, DocNode.from(.object(raw)))
        return Edit(scenario: s.id, file: rel, before: before, after: doc.text, was: was, now: now)
    }

    /// Writes an edit (or puts the old text back).
    public static func write(_ edit: Edit, project root: String, undo: Bool = false) throws {
        let path = (root as NSString).appendingPathComponent(edit.file)
        try (undo ? edit.before : edit.after).write(toFile: path, atomically: true, encoding: .utf8)
    }

    /// Accept new behaviour, end to end: work out the edit, write it, re-run the scenario with `verify` (on the same
    /// files the failing run used), and put the file back when it still fails. Returns the edit and the re-run.
    public static func acceptNewBehaviour(project p: SystemProject, scenario s: StoredScenario, run: Int?, by: [String], note: String,
                                          at: Date = Date(), verify: (SystemProject) -> ScenarioRun?) throws -> (edit: Edit, rerun: ScenarioRun?) {
        let edit = try newBehaviour(project: p, scenario: s, run: run, by: by, note: note, at: at)
        try write(edit, project: p.root)
        guard let reloaded = try? SystemProject.load(p.root, readOnly: p.readOnly) else { try write(edit, project: p.root, undo: true); throw Refusal("\(edit.file) does not load after the edit; left as it was") }
        let rerun = verify(reloaded)
        if let r = rerun, r.result == .fail {
            try write(edit, project: p.root, undo: true)
            let left = (r.expectations + r.rules).filter { !$0.ok }.map(\.message)
            throw Refusal("\(s.id) still fails with the probes rewritten (" + left.prefix(3).joined(separator: "; ") + "): edit the scenario by hand, or fix the system. \(edit.file) is as it was")
        }
        return (edit, rerun)
    }

    // MARK: Deriving a probe from what the run did

    /// The names a trace step answers to (the checker's own rule).
    static func names(_ s: JSONValue) -> [String] { [s["step"]?.string, s["block_id"]?.string].compactMap { $0 } }

    /// `.null` = drop the probe; nil = cannot be written.
    static func derive(_ kind: Probe.Kind, _ v: JSONValue, _ o: NormalisedOutcome, _ e: ScenarioEvidence?) -> JSONValue? {
        switch kind {
        case .tap: return v
        case .routedTo:
            guard o.decision == "route", let rec = o.recipe else { return nil }
            func recipe(_ old: String?) -> String {
                guard let old, let at = old.firstIndex(of: "@") else { return rec }
                return String(old[..<at]) == rec ? old : rec
            }
            if case .string(let s) = v { return .string(recipe(s)) }
            guard case .object(var m) = v else { return nil }
            if m["intents"] != nil { m["intents"] = .array(o.intents.map { .string($0) }) }
            if let i = m["intent"]?.string, !o.intents.contains(i) { m["intent"] = o.intents.first.map { .string($0) } ?? .null }
            if m["recipe"] != nil { m["recipe"] = .string(recipe(m["recipe"]?.string)) }
            return .object(m)
        case .asks:
            guard o.end == "person" || o.review != nil else { return nil }
            let waits = e?.caseValue["path"]?["at"]?.string
            if case .string(let g) = v { return .string(waits ?? g) }
            guard case .object(var m) = v else { return nil }
            if let w = waits { m["gate"] = .string(w) }
            if m["queue"] != nil { m["queue"] = o.review?.queue.map { .string($0) } ?? .null }
            if m["reviewer"] != nil { m["reviewer"] = o.review?.reviewer.map { .string($0) } ?? .null }
            if m["escalated"] != nil { m["escalated"] = o.review.map { .bool($0.escalated) } ?? .null }
            if m["state"] != nil { m["state"] = o.state.map { .string($0) } ?? .null }   // Trials T2h
            if case .object(var ap)? = m["after_people"] {
                guard let a = o.afterPeople else { m["after_people"] = nil; return .object(m) }
                if ap["state"] != nil { ap["state"] = a.state.map { .string($0) } ?? .null }
                if case .object(var r)? = ap["review"] {
                    if r["queue"] != nil { r["queue"] = a.review?.queue.map { .string($0) } ?? .null }
                    if r["reviewer"] != nil { r["reviewer"] = a.review?.reviewer.map { .string($0) } ?? .null }
                    if r["escalated"] != nil { r["escalated"] = a.review.map { .bool($0.escalated) } ?? .null }
                    ap["review"] = .object(r)
                }
                m["after_people"] = .object(ap)
            }
            return .object(m)
        case .within:
            guard case .object(var m) = v else { return nil }
            func up(_ x: Double, _ step: Double) -> Double { (x / step).rounded(.up) * step }
            if let old = m["seconds"]?.double, let s = e?.seconds, s > old { m["seconds"] = .number(up(s, 0.1)) }
            if let old = m["real_seconds"]?.double, let s = e?.seconds, s > old { m["real_seconds"] = .number(up(s, 0.1)) }
            if let old = m["dollars"]?.double, o.usd > old { m["dollars"] = .number(up(o.usd, 0.0001)) }
            if let old = m["model_calls"]?.double, let n = e?.modelSteps, Double(n) > old { m["model_calls"] = .number(Double(n)) }
            if m["hosted_calls"] != nil, let n = e?.hostedCalls { m["hosted_calls"] = .number(Double(n)) }
            if let w = m["wait"], let old = TrialTime.seconds(w), let got = e?.waited, got > old { m["wait"] = .string(String(TrialTime.offset(got).dropFirst())) }
            return .object(m)
        case .never:
            guard let e else { return nil }
            let hit = Set(e.trace.flatMap(names))
            switch v {
            case .string(let b): return hit.contains(b) ? .null : v
            case .array(let a):
                let left = a.filter { !hit.contains($0.string ?? "") }
                return left.isEmpty ? .null : .array(left)
            case .object(var m):
                if m["restricted_to_hosted"] != nil || m["writes"] != nil {
                    // A restated invariant (I1) or a forbidden write is not taken back by accepting.
                    let blocks = (m["blocks"]?.array ?? []) + (m["block"].map { [$0] } ?? [])
                    if blocks.allSatisfy({ !hit.contains($0.string ?? "") }) { return nil }
                }
                if let bs = m["blocks"]?.array { m["blocks"] = .array(bs.filter { !hit.contains($0.string ?? "") }) }
                if let b = m["block"]?.string, hit.contains(b) { m["block"] = nil }
                if (m["blocks"]?.array.isEmpty ?? true) && m["block"] == nil && m["restricted_to_hosted"] == nil && m["writes"] == nil { return .null }
                return .object(m)
            default: return nil
            }
        case .expectPath:
            if case .array(let a) = v {
                guard let e else { return nil }
                let kept = subsequence(a.compactMap(\.string), e.trace)
                return kept.isEmpty ? .null : .array(kept.map { .string($0) })
            }
            return derivePath(v, o, e)
        case .toPerson, .refused:
            // Trials T2h: the intake's other two answers, rewritten like routed_to; a run that answered differently
            // cannot be written into this probe.
            guard o.decision == (kind == .toPerson ? "person" : "refuse") else { return nil }
            if case .string = v { return o.recipe.map { .string($0) } ?? .object(["recipe": .null]) }
            guard case .object(var m) = v else { return nil }
            if m["intents"] != nil { m["intents"] = .array(o.intents.map { .string($0) }) }
            if let i = m["intent"]?.string, !o.intents.contains(i) { m["intent"] = o.intents.first.map { .string($0) } ?? .null }
            if m["recipe"] != nil { m["recipe"] = o.recipe.map { .string($0) } ?? .null }
            if let r = m["reason"]?.string, !(o.reason ?? "").localizedCaseInsensitiveContains(r) { m["reason"] = nil }
            return .object(m)
        case .followUp:
            // Trials T0m: each follow-up item takes what that follow-up's intake answered.
            guard let e else { return nil }
            func one(_ item: JSONValue, _ i: Int) -> JSONValue? {
                guard case .object(var m) = item else { return nil }
                let n = m["n"]?.double.map { Int($0) } ?? i + 2
                guard let a = e.followUps.first(where: { Int($0["follow_up"]?.double ?? 0) == n }) else { return nil }
                let got = (a["intents_present"]?.array ?? []).compactMap(\.string).sorted()
                if m["decision"] != nil { m["decision"] = a["decision"] ?? .null }
                if m["intents"] != nil { m["intents"] = .array(got.map { .string($0) }) }
                if let x = m["intent"]?.string, !got.contains(x) { m["intent"] = got.first.map { .string($0) } ?? .null }
                if m["recipe"] != nil { m["recipe"] = a["recipe"] ?? .null }
                if m["duplicate"] != nil { m["duplicate"] = .bool(a["duplicate"]?.bool ?? false) }
                if let r = m["reason"]?.string, !(a["reason"]?.string ?? "").localizedCaseInsensitiveContains(r) { m["reason"] = nil }
                return .object(m)
            }
            if case .array(let items) = v {
                let out = items.enumerated().map { one($1, $0) }
                return out.contains { $0 == nil } ? nil : .array(out.compactMap { $0 })
            }
            return one(v, 0)
        case .writes:
            guard let log = e?.writes, let w = try? WritesExpect.from(v, "writes") else { return nil }
            let n = w.matching(log).count
            if n == 0 { return .null }
            if case .object(var m) = v { m["count"] = .number(Double(n)); return .object(m) }
            return .object(["system": v, "count": .number(Double(n))])
        }
    }

    /// The blocks of `want` the trace passes, in order (the checker's greedy subsequence).
    static func subsequence(_ want: [String], _ trace: [JSONValue]) -> [String] {
        var i = 0, out: [String] = []
        for w in want {
            var j = i
            while j < trace.count && !names(trace[j]).contains(w) { j += 1 }
            if j < trace.count { out.append(w); i = j + 1 }
        }
        return out
    }

    /// `{passes, wires, avoids, steps, rounds_max}` rewritten to what the run did.
    static func derivePath(_ v: JSONValue, _ o: NormalisedOutcome, _ e: ScenarioEvidence?) -> JSONValue? {
        guard case .object(var m) = v, let e else { return nil }
        if let p = m["passes"]?.array { m["passes"] = .array(subsequence(p.compactMap(\.string), e.trace).map { .string($0) }) }
        let hops = e.hops
        if let ws = m["wires"]?.array {
            m["wires"] = .array(ws.filter { w in
                hops.contains { h in
                    if let id = w["id"]?.string { return h["id"]?.string == id }
                    guard h["from"]?.string == w["from"]?.string, h["to"]?.string == w["to"]?.string else { return false }
                    guard let want = w["when"] else { return true }
                    return TransitionCondition.from(h["when"]) == TransitionCondition.from(want)
                }
            })
        }
        let hit = Set(e.trace.flatMap(names))
        if let av = m["avoids"]?.array { m["avoids"] = .array(av.filter { !hit.contains($0.string ?? "") }) }
        if case .object(var st)? = m["steps"] {
            for (block, x) in st {
                guard let s = e.trace.last(where: { names($0).contains(block) }) else { st[block] = nil; continue }
                guard case .object(var xo) = x else { continue }
                for k in ["result", "mode", "decided_by"] where xo[k] != nil { xo[k] = s[k] ?? .null }
                st[block] = .object(xo)
            }
            m["steps"] = .object(st)
        }
        if let r = m["rounds_max"]?.double, let got = e.rounds, Double(got) > r { m["rounds_max"] = .number(Double(got)) }
        for k in ["passes", "wires", "avoids"] where m[k]?.array.isEmpty == true { m[k] = nil }
        if m["steps"]?.object.isEmpty == true { m["steps"] = nil }
        return .object(m)
    }

    // MARK: History and the counter

    public struct HistoryRow: Equatable, Sendable {
        public enum Kind: String, Sendable { case newBehaviour = "new behaviour", differences }
        public var kind: Kind
        public var scenario: ScenarioID
        public var by: String
        public var at: String
        public var note: String
        public var run: Int?
        public var was: [String]
        public var now: [String]
        public var line: String {
            "\(at) · \(scenario) · \(kind.rawValue) · signed \(by)" + (run.map { " · run #\($0)" } ?? "") + " · \(note)"
        }
    }

    /// Every acceptance in the project, newest first: `accepted:` entries in the scenario files (new behaviour) and the
    /// baselines signed by a team id (differences; H2's unsigned `roof scenarios accept` baselines are not counted, nor is
    /// a story's first baseline, Trials T3g).
    /// Its count is the "accepted without a fix" counter.
    public static func history(_ p: SystemProject) -> [HistoryRow] {
        var rows: [HistoryRow] = []
        let layout = TrialsLayout.of(p)
        for (rel, v) in p.files where TrialsLayout.storyLayout(rel) == layout {
            let id = v["id"]?.string ?? SystemProject.stem((rel as NSString).lastPathComponent)
            for a in v["accepted"]?.array ?? [] {
                let by = a["by"]?.string ?? a["by"]?.array.compactMap(\.string).joined(separator: ", ") ?? "?"
                rows.append(HistoryRow(kind: .newBehaviour, scenario: id, by: by, at: a["at"]?.string ?? "", note: a["note"]?.string ?? "",
                                       run: a["run"]?.double.map { Int($0) }, was: a["was"]?.array.compactMap(\.string) ?? [],
                                       now: a["now"]?.array.compactMap(\.string) ?? []))
            }
        }
        let signers = Set(Signers.all(p).map(\.id))
        let dir = Baselines.dir(p)
        for f in ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).sorted() where f.hasSuffix(".json") {
            let id = String(f.dropLast(5))
            guard let b = try? Baselines.load(p, id) else { continue }
            let by = b.acceptedBy.split(separator: ",").map(String.init)
            guard !by.isEmpty, by.allSatisfy(signers.contains) else { continue }
            if b.first == true { continue }   // Trials T3g: a story's first baseline accepts no difference
            rows.append(HistoryRow(kind: .differences, scenario: id, by: by.joined(separator: ", "), at: b.acceptedAt, note: b.note, run: nil, was: [], now: []))
        }
        return rows.sorted { ($0.at, $0.scenario) > ($1.at, $1.scenario) }
    }
}

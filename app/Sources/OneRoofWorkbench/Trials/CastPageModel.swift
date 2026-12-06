import SwiftUI
import Observation
import OneRoofCore

// LAB-2709 · Trials T2g · the Cast page's state (design 08_trials § 5.4; handoff 04_cast). One card per person in
// `trials/cast.yaml` (names and role cards from `team.yaml`, F2), their rules in first-match order, timing on the
// virtual clock, who answers (Script · Pause and ask me · Record my answers), and the gap callout from the latest stored
// run. Edits change a draft; Save writes the file through `CastDocument` (key order kept); a reference is read-only.
// After a rule changes the page offers to re-run the trials that person appears in, with the draft rules.

/// The re-run the page offers after a change.
public struct CastRerunOffer: Equatable, Sendable {
    public var who: String
    public var name: String
    public var scenarios: [ScenarioID]
    public var label: String {
        scenarios.isEmpty ? "No stored trial has \(name) yet" : "Re-run the \(scenarios.count) trial\(scenarios.count == 1 ? "" : "s") \(name) appears in"
    }
}

/// A person's timing on the virtual clock: their answer time, the gate's reminder and the deputy.
public struct CastTiming: Equatable, Sendable {
    public var answersAfter: Double?
    public var gate: String?
    public var reminderAt: Double?
    public var deputyAt: Double?
    public var deputy: String?
    public var then: String?
    /// LAB-2738: reminders before the deputy (the gate's `timeout.reminders`, default 1), and where the deputy comes
    /// from: the gate names one, else the person's own (`escalates_to`), else the root reviewer.
    public var reminders = 1
    public var deputySource: String?

    /// "answers after 2 h (clock fast-forwards)".
    public var line: String {
        guard let a = answersAfter, a > 0 else { return "answers at once" }
        return "answers after \(CastTiming.hours(a)) (clock fast-forwards)"
    }
    /// What happens if they wait too long, in one line.
    public var waitLine: String? {
        guard let g = gate, let r = reminderAt else { return nil }
        switch then {
        case "remind"?:
            let first = reminders == 0 ? "\(g) hands over at once" : reminders == 1 ? "\(g) reminds at \(TrialTime.offset(r))" : "\(g) reminds \(reminders)× from \(TrialTime.offset(r))"
            return first + (deputyAt.map { ", then \(deputy ?? "the deputy") takes it at \(TrialTime.offset($0))" } ?? "")
        case "end"?: return "\(g) ends the case at \(TrialTime.offset(r))"
        case let s?: return "\(g) moves on to \(s) at \(TrialTime.offset(r))"
        default: return nil
        }
    }
    /// True when the reminder fires before they answer.
    public var remindedFirst: Bool { (answersAfter ?? 0) > (reminderAt ?? .infinity) }

    static func hours(_ s: Double) -> String {
        if s >= 3600, s.truncatingRemainder(dividingBy: 3600) == 0 { return "\(Int(s / 3600)) h" }
        if s >= 60, s.truncatingRemainder(dividingBy: 60) == 0 { return "\(Int(s / 60)) min" }
        return TrialTime.offset(s).dropFirst().description
    }
}

@Observable
public final class CastPageModel {
    public private(set) var project: SystemProject
    public private(set) var file: String
    /// The cast as saved, and the draft the page edits.
    public private(set) var saved: CastDocument
    public private(set) var doc: CastDocument
    public private(set) var gates: [CastGate]
    public private(set) var team: TeamRegistry?
    public private(set) var run: StoredRun?
    public private(set) var coverage: CastCoverage
    public private(set) var scenarios: [Scenario]
    /// The file did not read (shown instead of the cards; nothing is saved over it).
    public private(set) var problem: String?
    public var selected: String?
    /// The rule open in the inspector (index into the selected person's rules).
    public var selectedRule: Int?
    public var message: String?
    public private(set) var rerunOffer: CastRerunOffer?
    /// A paused run's question, waiting for the owner.
    public private(set) var paused: CastQuestion?
    public private(set) var isRunning = false
    /// What the owner answered in the last paused run (scenario, who, answer), in order.
    public private(set) var answered: [(scenario: ScenarioID, who: String, answer: String)] = []

    @ObservationIgnored weak var place: TrialsPlaceModel?
    @ObservationIgnored var undoStack: [CastDocument] = []
    @ObservationIgnored private var reply: String??
    @ObservationIgnored private let replyReady = DispatchSemaphore(value: 0)

    public init(project: SystemProject, run: StoredRun?) {
        self.project = project
        let l = CastDocument.load(project)
        file = l.file; saved = l.doc; doc = l.doc; problem = l.problem
        gates = CastGate.all(project)
        team = TeamRegistry.load(project: project.root)
        scenarios = ScenarioCodec.load(project).scenarios
        self.run = run
        coverage = .empty
        selected = doc.people.first?.who
        recompute()
    }

    // MARK: Reading

    public var readOnly: Bool { project.readOnly || project.system["read_only"]?.bool == true }
    public var isDirty: Bool { doc != saved }
    public var ruleCount: Int { doc.people.reduce(0) { $0 + $1.rules.count } }
    public var person: CastPerson? { selected.flatMap { doc.person($0) } }

    /// "General Counsel — Regulatory", else the id.
    public func name(_ who: String) -> String { team?.person(who)?.name ?? who }
    /// The role card's name ("Escalation reviewer"), else the register queue.
    public func role(_ who: String) -> String? {
        guard let p = team?.person(who) else { return nil }
        return p.role.flatMap { team?.role($0)?.name } ?? p.queue
    }
    /// "Escalation reviewer · plays review · in 2 scenarios".
    public func subtitle(_ p: CastPerson) -> String {
        let n = coverage.scenarios(p.who).count
        return [role(p.who), "plays " + (p.plays?.joined(separator: ", ") ?? "any gate"), "in \(n) scenario\(n == 1 ? "" : "s")"]
            .compactMap { $0 }.joined(separator: " · ")
    }

    /// The gates a person plays (every gate when `plays` is absent).
    public func gates(of p: CastPerson) -> [CastGate] { gates.filter { p.plays?.contains($0.id) ?? true } }

    /// The answers a rule of this person can give: the gates' declared answers, then `none` (never answers).
    public func answerChoices(_ who: String) -> [String] {
        guard let p = doc.person(who) else { return ScriptedAnswer.answers + [ScriptedAnswer.noAnswer] }
        var out: [String] = []
        for g in gates(of: p) { for a in g.answers where !out.contains(a) { out.append(a) } }
        if out.isEmpty { out = ScriptedAnswer.answers }
        return out + [ScriptedAnswer.noAnswer]
    }

    /// The fields a rule of this person can read: those their rules read, those the latest run's cases had where they
    /// waited at a gate the person plays, and the fields the gates show. Each with an example value when one was seen.
    public func fieldChoices(_ who: String) -> [CastField] {
        guard let p = doc.person(who) else { return [] }
        var out: [CastField] = []
        func add(_ f: CastField) { if !out.contains(where: { $0.key == f.key }) { out.append(f) } }
        let playable = Set(gates(of: p).map(\.id))
        let shows = gates(of: p).flatMap(\.shows)
        for sc in run?.scenarios ?? [] {
            guard let e = sc.evidence, let at = e.caseValue["path"]?["at"]?.string, playable.contains(at) else { continue }
            for f in CastGate.fields(e.caseValue, shows: shows) { add(f) }
        }
        for k in p.reads where !out.contains(where: { $0.key == k }) { out.insert(CastField(key: k, value: .null), at: 0) }
        for s in shows where !out.contains(where: { $0.key == s || $0.key.hasPrefix(s + ".") }) { add(CastField(key: s, value: .null)) }
        return out
    }

    public func timing(_ who: String) -> CastTiming {
        guard let p = doc.person(who) else { return CastTiming() }
        var t = CastTiming(answersAfter: TrialTime.seconds(p.answersAfter))
        if let g = gates(of: p).first(where: { $0.timeoutAfter != nil }) {
            t.gate = g.id; t.reminderAt = g.timeoutAfter; t.then = g.timeoutThen
            if (g.timeoutThen ?? "remind") == "remind", let a = g.timeoutAfter {
                t.then = "remind"
                t.reminders = g.reminders
                t.deputyAt = Double(g.reminders + 1) * a
                if g.reminders == 0 { t.reminderAt = nil }
                let up = team?.person(who)?.escalatesTo
                let root = team?.roles.first { $0.registerRole == "root_router" }?.people.first
                if let named = g.timeoutDeputy, team?.person(named) != nil {
                    t.deputy = name(named); t.deputySource = "named at gate \(g.id)"
                } else if let up {
                    t.deputy = name(up); t.deputySource = "\(name(who))'s own deputy (team.yaml)"
                } else {
                    t.deputy = root.map(name); t.deputySource = "the root reviewer (nobody above \(name(who)))"
                }
            }
        }
        return t
    }

    // MARK: Waiting too long (LAB-2738 / LAB-2753): written straight to the recipe gate and team.yaml

    /// The gate whose timeout this person's timing reads (their first gate with a reminding timeout).
    public func remindingGate(_ who: String) -> CastGate? {
        guard let p = doc.person(who) else { return nil }
        return gates(of: p).first { $0.timeoutAfter != nil && ($0.timeoutThen ?? "remind") == "remind" }
    }

    /// Reminders before the deputy at `gate` (nil = back to the default, one). Writes every recipe with that gate.
    public func setReminders(gate: String, _ n: Int?) {
        writeTimeout("gate \(gate): " + (n.map { "\($0) reminder\($0 == 1 ? "" : "s") before the deputy" } ?? "reminders back to the default (1)")) {
            try CastTimeouts.setGate(self.project, gate: gate, reminders: .some(n))
        }
    }

    /// The deputy named at `gate` (nil = each person's own deputy).
    public func setGateDeputy(gate: String, _ person: String?) {
        writeTimeout("gate \(gate): " + (person.map { "\(name($0)) is the deputy" } ?? "each person's own deputy takes over")) {
            try CastTimeouts.setGate(self.project, gate: gate, deputy: .some(person))
        }
    }

    /// A person's own deputy, `escalates_to` in team.yaml (nil = nobody above them: the root reviewer takes over).
    public func setPersonDeputy(_ who: String, _ person: String?) {
        writeTimeout("\(name(who))'s deputy: " + (person.map(name) ?? "nobody (the root reviewer)")) {
            try CastTimeouts.setPersonDeputy(self.project, person: who, deputy: person)
        }
    }

    func writeTimeout(_ what: String, _ write: () throws -> [String]) {
        guard !readOnly else { message = "A reference is read-only: copy it to change who takes over"; return }
        do {
            let files = try write()
            if let p = try? SystemProject.load(project.root, readOnly: project.readOnly) { project = p }
            gates = CastGate.all(project)
            team = TeamRegistry.load(project: project.root)
            message = what + (files.isEmpty ? " (no change)" : " · written to " + files.joined(separator: ", "))
            if let s = selected { offerRerun(s) }
            recompute()
        } catch {
            message = "Not written: " + ((error as? LocalizedError)?.errorDescription ?? "\(error)")
        }
    }

    /// Rules no stored scenario used, for this person (indices).
    public func unused(_ who: String) -> Set<Int> {
        Set(coverage.gaps.filter { $0.kind == .unusedRule && $0.who == who }.compactMap(\.rule))
    }

    /// The validation problems the draft has (an unknown person, a rule that does not read).
    public var problems: [String] { doc.cast(known: Cast.knownPeople(project)).problems }

    /// Team people not yet in the cast.
    public var addable: [TeamPerson] { (team?.people ?? []).filter { doc.person($0.id) == nil } }

    // MARK: Editing

    func edit(_ what: String, rule who: String? = nil, _ f: (inout CastDocument) -> Void) {
        var d = doc
        f(&d)
        guard d != doc else { return }
        undoStack.append(doc); if undoStack.count > 50 { undoStack.removeFirst() }
        doc = d
        message = what + (readOnly ? " · a reference is read-only: copy it to save" : "")
        if let who { offerRerun(who) }
        recompute()
    }

    func withPerson(_ who: String, _ what: String, _ f: @escaping (inout CastPerson) -> Void) {
        edit(what, rule: who) { d in if let i = d.index(who) { f(&d.people[i]) } }
    }

    /// Drag a rule to a new place (first match: order is the meaning).
    public func moveRule(_ who: String, from: Int, to: Int) {
        guard let p = doc.person(who), p.rules.indices.contains(from), from != to else { return }
        let dest = max(0, min(to, p.rules.count - 1))
        withPerson(who, "\(name(who)): rule \(from + 1) moved to \(dest + 1)") { p in
            let r = p.rules.remove(at: from); p.rules.insert(r, at: dest); p.wroteDefault = false
        }
        if selected == who, selectedRule == from { selectedRule = dest }
    }

    public func addRule(_ who: String, _ row: CastRuleRow? = nil) {
        let r = row ?? CastRuleRow(when: nil, answer: answerChoices(who).first ?? "approve")
        withPerson(who, "\(name(who)): rule added") { p in p.rules.append(r); p.wroteDefault = false }
        selected = who; selectedRule = (doc.person(who)?.rules.count ?? 1) - 1
    }

    // MARK: Import from Intake approvals (LAB-2753)

    /// The approval limits Intake and the team declare, per person (CastApprovals).
    public var approvalLimits: [CastApprovalLimit] { CastApprovals.limits(project) }

    /// The fields a limit can be compared with: the person's case fields whose value reads as a number first.
    public func limitFields(_ l: CastApprovalLimit) -> [String] {
        guard let who = l.who else { return [] }
        if doc.person(who) == nil { return [] }
        let f = fieldChoices(who)
        func numeric(_ v: JSONValue) -> Bool { if case .number = v { return true }; return v.string.flatMap { Double($0) } != nil }
        return f.filter { numeric($0.value) }.map(\.key) + f.filter { !numeric($0.value) }.map(\.key)
    }

    /// Imports a limit as two rules on `field` (one undo step); a person not in the cast joins it.
    public func importApproval(_ l: CastApprovalLimit, field: String) {
        do {
            var d = doc
            try CastApprovals.importLimit(l, field: field, into: &d)
            edit("\(l.who.map(name) ?? "nobody"): approval limit imported (\(l.kind) ≤ \(CastApprovals.number(l.max)) on \(field))", rule: l.who) { $0 = d }
            if let who = l.who { selected = who; selectedRule = 0 }
        } catch { message = (error as? LocalizedError)?.errorDescription ?? "\(error)" }
    }

    public func removeRule(_ who: String, _ i: Int) {
        guard let p = doc.person(who), p.rules.indices.contains(i) else { return }
        guard p.rules.count > 1 else { message = "\(name(who)) needs at least one rule: set them to Pause and ask me instead, or remove them from the cast"; return }
        withPerson(who, "\(name(who)): rule \(i + 1) removed") { p in p.rules.remove(at: i); p.wroteDefault = false }
        selectedRule = nil
    }

    public func setAnswer(_ who: String, _ i: Int, _ answer: String) {
        withPerson(who, "\(name(who)): rule \(i + 1) answers \(answer)") { p in if p.rules.indices.contains(i) { p.rules[i].answer = answer; p.wroteDefault = false } }
    }

    /// `field` nil = `always`. `matcher` is what the field must be: a value, a list, `">= 1"`, `{present: true}`.
    public func setWhen(_ who: String, _ i: Int, field: String?, matcher: JSONValue?) {
        let when: JSONValue? = field.map { .object([$0: matcher ?? .object(["present": .bool(true)])]) }
        withPerson(who, "\(name(who)): rule \(i + 1) when \(CastRuleRow(when: when, answer: "").whenText)") { p in
            if p.rules.indices.contains(i) { p.rules[i].when = when; p.wroteDefault = false }
        }
    }

    /// The matcher as typed: a number, true / false, an operator (`>= 1`), a list (`a, b`), else text.
    public static func matcher(_ text: String) -> JSONValue {
        let t = text.trimmingCharacters(in: .whitespaces)
        if t == "present" { return .object(["present": .bool(true)]) }
        if t == "absent" { return .object(["present": .bool(false)]) }
        if [">=", "<=", "!=", "==", ">", "<"].contains(where: { t.hasPrefix($0) }) { return .string(t) }
        if let n = Double(t) { return .number(n) }
        if t == "true" || t == "false" { return .bool(t == "true") }
        if t.contains(",") { return .array(t.split(separator: ",").map { .string($0.trimmingCharacters(in: .whitespaces)) }) }
        return .string(t)
    }

    /// `nil` or "" = at once.
    public func setAnswersAfter(_ who: String, _ text: String?) {
        let t = text?.trimmingCharacters(in: .whitespaces) ?? ""
        if !t.isEmpty && TrialTime.seconds(t) == nil { message = "\(t) is not a time (2h, 30m, 1h30m)"; return }
        withPerson(who, "\(name(who)) answers " + (t.isEmpty ? "at once" : "after \(t)")) { p in p.answersAfter = t.isEmpty ? nil : .string(t) }
    }

    public func setRuleAfter(_ who: String, _ i: Int, _ text: String?) {
        let t = text?.trimmingCharacters(in: .whitespaces) ?? ""
        if !t.isEmpty && TrialTime.seconds(t) == nil { message = "\(t) is not a time (2h, 30m, 1h30m)"; return }
        withPerson(who, "\(name(who)): rule \(i + 1) " + (t.isEmpty ? "takes the person's time" : "answers after \(t)")) { p in
            if p.rules.indices.contains(i) { p.rules[i].answersAfter = t.isEmpty ? nil : .string(t) }
        }
    }

    public func setMode(_ who: String, _ m: CastMode) {
        withPerson(who, "\(name(who)): \(m.label)") { p in p.mode = m }
    }

    public func addPerson(_ id: String) {
        guard doc.person(id) == nil else { return }
        let gate = gates.first?.id
        edit("\(name(id)) joins the cast", rule: id) { d in
            d.people.append(CastPerson(who: id, plays: gate.map { [$0] }, rules: [CastRuleRow(answer: "approve")]))
        }
        selected = id; selectedRule = 0
    }

    public func removePerson(_ id: String) {
        edit("\(name(id)) leaves the cast") { d in d.people.removeAll { $0.who == id } }
        if selected == id { selected = doc.people.first?.who; selectedRule = nil }
    }

    public func undo() {
        guard let d = undoStack.popLast() else { return }
        doc = d; message = "Undone"; recompute()
    }

    public func revert() { undoStack.append(doc); doc = saved; message = "Back to the saved cast"; rerunOffer = nil; recompute() }

    /// Writes `trials/cast.yaml`. Refused for a reference, and while the draft has problems (an unknown person).
    @discardableResult
    public func save() -> Bool {
        guard problem == nil else { message = "Not saved: " + (problem ?? ""); return false }
        let probs = problems
        guard probs.isEmpty else { message = "Not saved: " + probs.joined(separator: "; "); return false }
        do {
            file = try doc.write(project)
            saved = doc
            if let p = try? SystemProject.load(project.root, readOnly: project.readOnly) { project = p }
            message = "Saved \(file)"
            return true
        } catch {
            message = "Not saved: " + ((error as? LocalizedError)?.errorDescription ?? "\(error)")
            return false
        }
    }

    // MARK: Coverage

    func recompute() {
        let t = team
        coverage = CastCoverage.build(doc: doc, gates: gates, run: run, scenarios: scenarios, name: { w in t?.person(w)?.name ?? w })
    }

    /// A new stored run opened (the place calls this).
    public func runChanged(_ r: StoredRun?) {
        run = r
        if let p = try? SystemProject.load(project.root, readOnly: project.readOnly) { project = p; scenarios = ScenarioCodec.load(p).scenarios }
        recompute()
    }

    /// The scenarios a person appears in (latest stored run, plus stories that script them).
    public func affected(_ who: String) -> [ScenarioID] { coverage.scenarios(who) }

    func offerRerun(_ who: String) { rerunOffer = CastRerunOffer(who: who, name: name(who), scenarios: affected(who)) }

    /// People set to Pause and ask me or Record my answers in the draft.
    public var asking: [String] { doc.people.filter { $0.mode != .script }.map(\.who) }

    /// The draft as the runner reads it.
    public var draftCast: Cast { doc.cast(known: nil).cast }

    /// Runs `ids` with the draft rules, here and now (no store): what "try this rule" shows, and what tests read.
    public func tryRun(_ ids: [ScenarioID]) -> SuiteRun {
        var r = ScenarioRunner(project: project)
        r.cast = draftCast
        var s = r.run(scenarios.filter { ids.contains($0.id) })
        Baselines.compare(&s, project: project)
        return s
    }

    /// Re-runs the trials the offer names with the draft rules, stored as a run (the Runs page shows it).
    public func rerun(wait: Bool = false) {
        guard let o = rerunOffer, !o.scenarios.isEmpty, let place else { return }
        place.runAll(only: o.scenarios, trigger: "app · Cast: \(o.name) changed" + (isDirty ? " (not saved)" : ""), wait: wait, cast: draftCast)
        rerunOffer = nil
    }

    // MARK: Pause and ask me · Record my answers

    /// Runs `ids` (default: every scenario someone set to pause or record appears in) with the draft rules. A gate whose
    /// person pauses asks the owner: `answer` (tests) answers at once; without it the page shows the question and the
    /// run waits for `answerPaused`. Answers for people set to Record become rules in the draft.
    public func runPaused(_ ids: [ScenarioID]? = nil, wait: Bool = false, answer: ((CastQuestion) -> String?)? = nil,
                          trigger: String = "app · Cast: paused run", done: (() -> Void)? = nil) {
        guard let place, !isRunning else { return }
        let asking = doc.people.filter { $0.mode != .script }.map(\.who)
        guard !asking.isEmpty else { message = "Nobody is set to Pause and ask me or Record my answers"; return }
        let chosen = ids ?? Array(Set(asking.flatMap(affected))).sorted()
        guard !chosen.isEmpty else { message = "No stored trial reaches " + asking.map(name).joined(separator: ", "); return }
        isRunning = true
        answered = []
        let asker: CastAsker = { [weak self] q in
            guard let self else { return nil }
            let a: String?
            if let answer { a = answer(q) } else { a = self.ask(q) }
            guard let a else { return nil }
            let finish = { self.took(q, a) }
            if Thread.isMainThread { finish() } else { DispatchQueue.main.sync(execute: finish) }
            return ScriptedAnswer(who: q.who, at: q.gate, answer: a, note: "answered by hand in a paused run")
        }
        place.runAll(only: chosen, trigger: trigger, wait: wait, cast: draftCast, asker: asker) { [weak self] in
            guard let self else { return }
            self.isRunning = false
            self.paused = nil
            let recorded = self.answered.filter { a in self.doc.person(a.who)?.mode == .record }.count
            self.message = "Paused run: \(self.answered.count) answer(s) by hand" + (recorded > 0 ? ", \(recorded) recorded as rules (save to keep them)" : "")
            done?()
        }
    }

    /// The owner answers the question on screen (nil stops the run at that gate).
    public func answerPaused(_ a: String?) {
        guard paused != nil else { return }
        reply = .some(a)
        paused = nil
        replyReady.signal()
    }

    /// Off the main thread: show the question and wait for the owner.
    func ask(_ q: CastQuestion) -> String? {
        // LAB-2753: a run started from the Overview (or anywhere) brings the Cast page up, where the question is.
        DispatchQueue.main.sync { self.paused = q; self.selected = q.who; self.place?.tab = .cast }
        replyReady.wait()
        let r = reply ?? nil
        reply = nil
        return r
    }

    func took(_ q: CastQuestion, _ a: String) {
        answered.append((q.scenario, q.who, a))
        if doc.person(q.who)?.mode == .record {
            var d = doc
            if d.record(q, answer: a) {
                undoStack.append(doc)
                doc = d
                recompute()
            }
        }
    }
}

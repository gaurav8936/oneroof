import Foundation

// LAB-2618 · LAB-2619 · LAB-2621 · V2 F5 · Intake Build's replay and Intake Rehearse (design reference V2 § 11.2,
// § 12.1). On every board or strip change the run bar replays the project's sample requests (`data/requests/*.json`:
// Acme 2015's twelve) through the emulator's own intake (input gate, intent scoring, restrictions, controls, decision)
// on the edited files, and says whether the outcomes match what each sample expects. Nothing is invented: the engine is
// a throwaway `EmulatorEngine` with no state folder, so the replay writes nothing.
//
// Intake Rehearse steps one sample across the board, the same way F4's Rehearse steps a recipe: request → input gate
// → recogniser → each intent present takes its own wire. A request with a routable intent and a restricted one splits:
// the routed part goes to its recipe and the restricted part to a person (Acme's r09, the bank-details sample).

public struct IntakeSample: Equatable, Sendable, Identifiable {
    public var id: String
    public var body: JSONValue
    public var text: String { body["text"]?.string ?? "" }
    public var teaches: String { body["teaches"]?.string ?? "" }
    public var expectedDecision: String? { body["expected"]?["decision"]?.string }
    public var expectedIntents: [String] { body["expected"]?["intents_present"]?.strings ?? [] }
    public var expectedRecipe: String? { body["expected"]?["recipe"]?.string }
    /// "01" from "r01".
    public var token: String { String(id.filter(\.isNumber).suffix(2)) }

    public static func all(_ p: SystemProject) -> [IntakeSample] {
        p.folder("data/requests").compactMap { r in
            guard r.value["text"] != nil || r.value["attachments"] != nil else { return nil }
            return IntakeSample(id: r.value["id"]?.string ?? SystemProject.stem(r.path), body: r.value)
        }
    }
}

/// One intent's share of a request: where it goes.
public struct IntakePart: Equatable, Sendable {
    public enum Kind: String, Sendable { case routed, person, refused }
    public var intent: String?
    public var kind: Kind
    public var target: String
    public var why: String
}

public struct IntakeOutcome: Equatable, Sendable, Identifiable {
    public var id: String { sample.id }
    public var sample: IntakeSample
    public var decision: String
    public var recipe: String?
    public var useCase: String?
    public var present: [String]
    public var scores: [(String, Double)]
    public var reason: String
    public var safety: JSONValue
    public var parts: [IntakePart]
    public var estimatedMs: Double

    public static func == (a: IntakeOutcome, b: IntakeOutcome) -> Bool {
        a.sample == b.sample && a.decision == b.decision && a.recipe == b.recipe && a.present == b.present && a.reason == b.reason && a.parts == b.parts
    }

    /// The outcome the sample expects: the decision, the intents present (any order) and, when routed, the recipe.
    public var matches: Bool {
        guard let d = sample.expectedDecision else { return true }
        if d != decision { return false }
        if !sample.expectedIntents.isEmpty && Set(sample.expectedIntents) != Set(present) { return false }
        if d == "route", let r = sample.expectedRecipe, r != recipe { return false }
        return true
    }

    /// The gate's own decision (accept · review · reject).
    public var gate: String { safety["decision"]?.string ?? "accept" }

    /// Several parts with different destinations: the request is split.
    public var splits: Bool { Set(parts.map(\.kind)).count > 1 }
}

public struct IntakeReplayResult: Equatable, Sendable {
    public var outcomes: [IntakeOutcome]
    public var routed: Int { outcomes.filter { $0.decision == "route" }.count }
    public var toPerson: Int { outcomes.filter { $0.decision == "person" }.count }
    public var refused: Int { outcomes.filter { $0.decision == "refuse" }.count }
    public var mismatches: [IntakeOutcome] { outcomes.filter { !$0.matches } }
    public var matchesContract: Bool { mismatches.isEmpty }
    public var estimatedMs: Double { outcomes.isEmpty ? 0 : outcomes.map(\.estimatedMs).reduce(0, +) / Double(outcomes.count) }

    /// "12 Acme 2015 samples against this board: 7 routed · 2 to a person · 3 refused — same as the contract expects".
    public func line(system: String, against: String = "this board") -> String {
        let head = "\(outcomes.count) \(system) samples against \(against): \(routed) routed · \(toPerson) to a person · \(refused) refused"
        if matchesContract { return head + " — same as the contract expects" }
        return head + " — \(mismatches.count) differ from the contract (" + mismatches.prefix(3).map { "\($0.sample.id) \($0.decision), expected \($0.sample.expectedDecision ?? "?")" }.joined(separator: "; ") + ")"
    }

    /// What changed between two replays, sample by sample.
    public func changes(from old: IntakeReplayResult) -> [String] {
        let before = Dictionary(old.outcomes.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return outcomes.compactMap { o in
            guard let b = before[o.id], b.decision != o.decision || b.recipe != o.recipe || b.present != o.present else { return nil }
            return "\(o.sample.id): \(b.decision) → \(o.decision)"
        }
    }

    /// "re-ran 12 samples: same outcomes, 3 ms less per request".
    public func rerunLine(from old: IntakeReplayResult) -> String {
        let ch = changes(from: old)
        let d = old.estimatedMs - estimatedMs
        let ms = abs(d) < 0.05 ? "same time per request" : String(format: "about %.1f ms %@ per request (estimate)", abs(d), d > 0 ? "less" : "more")
        return "re-ran \(outcomes.count) samples: " + (ch.isEmpty ? "same outcomes" : ch.joined(separator: ", ")) + ", " + ms
    }
}

public enum IntakeReplay {
    /// Replay every sample on `project` (its files as edited) through `strip` (nil = the project's own gate file).
    public static func run(_ project: SystemProject, strip: InputGateStrip? = nil, runner: GateCommandRunner = .shared) -> IntakeReplayResult {
        var p = project
        let s = strip ?? InputGateStrip(json: project.inputGate)
        if strip != nil { p.files[InputGateStrip.file] = s.json }
        let engine = EmulatorEngine(project: p, stateDir: nil)
        // The customer's controls (the use-case switches) over the defaults, as the runtime applies them.
        if let cust = p.files[ControlsModel.customerFile]?.object {
            var c = engine.control.object
            for (k, v) in cust {
                if case .object(let inner) = v, case .object(var base)? = c[k] { for (ik, iv) in inner { base[ik] = iv }; c[k] = .object(base) }
                else { c[k] = v }
            }
            engine.control = .object(c)
        }
        let board = IntakeBoard(project: p)
        let cards = Dictionary(board.cards.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        if !s.isNative {
            let scorer = IntentScorer(project: p)
            let thr = board.threshold, rthr = board.restrictedThreshold
            engine.inputGateFilter = { safety, request in
                let sc = scorer.score(text: request["text"]?.string ?? "", attachments: request["attachments"]?.array ?? []).scores
                let present = Set(sc.filter { id, v in v >= (cards[id]?.threshold ?? ((cards[id]?.isLock ?? false) ? rthr : thr)) }.map(\.0))
                return s.apply(safety, request: request, present: present, runner: runner)
            }
        }
        let outcomes = IntakeSample.all(p).map { sample -> IntakeOutcome in
            var body = sample.body
            for k in ["id", "expected", "teaches"] { body = body.removing(k) }
            let r = engine.runIntake(body, actor: "intake-build")
            let present = r["intents_present"]?.strings ?? []
            let scores = (r["intents"]?.array ?? []).compactMap { i in i["id"]?.string.map { ($0, i["score"]?.double ?? 0) } }
            let decision = r["decision"]?.string ?? "route"
            let safety = r["input_safety"] ?? .null
            return IntakeOutcome(sample: sample, decision: decision, recipe: r["recipe"]?.string, useCase: r["use_case"]?.string, present: present,
                                 scores: scores, reason: r["reason"]?.string ?? "", safety: safety,
                                 parts: parts(decision: decision, recipe: r["recipe"]?.string, present: present, safety: safety, cards: cards,
                                              reason: r["reason"]?.string ?? ""),
                                 estimatedMs: s.estimatedMs(safety))
        }
        return IntakeReplayResult(outcomes: outcomes)
    }

    /// Where each part of a request goes (§ 11.2: each intent's wire; a lock to a person; the gate before them all).
    static func parts(decision: String, recipe: String?, present: [String], safety: JSONValue, cards: [String: IntakeCard], reason: String) -> [IntakePart] {
        switch safety["decision"]?.string {
        case "reject": return [IntakePart(intent: nil, kind: .refused, target: "refused at the input gate", why: reason)]
        case "review": return [IntakePart(intent: nil, kind: .person, target: "held at the input gate for a person", why: reason)]
        default: break
        }
        if present.isEmpty {
            return [IntakePart(intent: nil, kind: decision == "refuse" ? .refused : .person, target: decision == "refuse" ? "refused" : "a person reads it", why: reason)]
        }
        var out: [IntakePart] = []
        for i in present {
            guard let c = cards[i] else { continue }
            switch c.target {
            case .recipe(let r):
                // A use case switched off sends its routed part to a person.
                if decision == "person" && reason.contains("use case disabled") {
                    out.append(IntakePart(intent: i, kind: .person, target: "a person (use case switched off)", why: reason))
                } else if decision == "refuse" && !reason.contains("refused:") && !reason.contains("out of scope") {
                    out.append(IntakePart(intent: i, kind: .refused, target: "refused", why: reason))
                } else {
                    out.append(IntakePart(intent: i, kind: .routed, target: recipe ?? r, why: "routed to \(recipe ?? r)"))
                }
            case .person(let w):
                out.append(IntakePart(intent: i, kind: .person, target: w.map { "\($0) decides" } ?? "a person decides",
                                      why: c.lockReason ?? "a lock: always a person"))
            case .refuse:
                out.append(IntakePart(intent: i, kind: .refused, target: "refused with the reason", why: c.lockReason ?? "a lock: always refused"))
            }
        }
        return out
    }
}

// MARK: - Intake Rehearse (LAB-2621)

/// One step of a sample across the board, block by block (the same step / run-all model as F4's Rehearse).
public struct IntakeRehearseStep: Equatable, Sendable {
    public enum Block: Equatable, Sendable, Hashable {
        case request, gate, recogniser, card(String), target(String)
    }
    public var block: Block
    public var says: String
    /// The wire this step lit (from → to), when one.
    public var lit: (from: Block, to: Block)?

    public static func == (a: IntakeRehearseStep, b: IntakeRehearseStep) -> Bool {
        a.block == b.block && a.says == b.says && a.lit?.from == b.lit?.from && a.lit?.to == b.lit?.to
    }
}

public struct IntakeRehearsal: Equatable, Sendable {
    public var outcome: IntakeOutcome
    public var steps: [IntakeRehearseStep]

    public init(_ o: IntakeOutcome) {
        outcome = o
        var s: [IntakeRehearseStep] = [IntakeRehearseStep(block: .request, says: "\(o.sample.id) arrives: “\(o.sample.text.prefix(90))”", lit: nil)]
        let findings = InputGateStrip(json: nil).findings(o.safety)
        let gateSays: String
        switch o.gate {
        case "reject": gateSays = "the input gate blocks it: " + (findings.first { $0.acts == .block }.map { "\($0.check) · \($0.detail)" } ?? o.reason)
        case "review": gateSays = "the input gate holds it for a person: " + (findings.first { $0.acts == .hold }.map { "\($0.check) · \($0.detail)" } ?? o.reason)
        default: gateSays = "the input gate passes it" + (findings.isEmpty ? "" : " (noted: " + findings.map(\.check).joined(separator: ", ") + ")")
        }
        s.append(IntakeRehearseStep(block: .gate, says: gateSays, lit: (.request, .gate)))
        if o.gate == "accept" {
            let top = o.scores.prefix(3).map { "\($0.0) \(String(format: "%.2f", $0.1))" }.joined(separator: " · ")
            s.append(IntakeRehearseStep(block: .recogniser, says: "the recogniser scores it: " + (top.isEmpty ? "no intent" : top), lit: (.gate, .recogniser)))
            for part in o.parts {
                guard let i = part.intent else {
                    s.append(IntakeRehearseStep(block: .target(part.target), says: part.target + ": " + part.why, lit: (.recogniser, .target(part.target))))
                    continue
                }
                s.append(IntakeRehearseStep(block: .card(i), says: "\(i) is present", lit: (.recogniser, .card(i))))
                s.append(IntakeRehearseStep(block: .target(part.target), says: "\(part.kind == .routed ? "the routed part" : part.kind == .person ? "a person" : "refused"): \(part.target)",
                                            lit: (.card(i), .target(part.target))))
            }
        } else if let p = o.parts.first {
            s.append(IntakeRehearseStep(block: .target(p.target), says: p.target, lit: (.gate, .target(p.target))))
        }
        steps = s
    }

    /// "split: the routed part to document-to-record, vendor_bank_change to a person".
    public var verdict: String {
        let o = outcome
        let exp = o.matches ? "matches the contract" : "expected \(o.sample.expectedDecision ?? "?"), got \(o.decision)"
        if o.splits {
            let r = o.parts.filter { $0.kind == .routed }.map { "\($0.intent ?? "?") → \($0.target)" }
            let p = o.parts.filter { $0.kind != .routed }.map { "\($0.intent ?? "?") → \($0.target)" }
            return "splits: the routed part (\(r.joined(separator: ", "))) and \(p.joined(separator: ", ")) · case decision \(o.decision) · \(exp)"
        }
        return "\(o.decision)" + (o.recipe.map { " · \($0)" } ?? "") + " · \(exp)"
    }
}

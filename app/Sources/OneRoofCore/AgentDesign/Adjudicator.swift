import Foundation

// LAB-2972 · Agent design 7 · The adjudicator. It is called when subagents disagree, when a confidence or a rubric score
// is below the floor, when a step breaks its contract after its retries, and before a high-stakes action. It decides in
// a fixed order, code first:
//   1. code checks     any failure → revise the step once (if it has not been revised), else a person
//   2. disagreement    candidates that differ: the one whose evidence passes and leads by the margin wins; else a person
//   3. the floor       a confidence or a rubric criterion below the floor → a person
//   4. high stakes     an action outside the system (a write, a send) → a person signs off
//   5. otherwise       accept
// Every decision is logged with its evidence and the rule that made it (decisions.jsonl in the run's staging).
// Agreement with a person is measured on seeded disagreements (`AdjudicatorAgreement`).

public struct Claim: Codable, Equatable, Sendable {
    public var source: String
    public var value: String
    public var confidence: Double?
    public var evidence: [String]
    /// Did this claim's evidence pass its code check?
    public var evidencePasses: Bool
    public init(source: String, value: String, confidence: Double? = nil, evidence: [String] = [], evidencePasses: Bool = true) {
        self.source = source; self.value = value; self.confidence = confidence; self.evidence = evidence; self.evidencePasses = evidencePasses
    }
    enum K: String, CodingKey { case source, value, confidence, evidence, evidencePasses = "evidence_passes" }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        source = try c.decode(String.self, forKey: .source); value = try c.decode(String.self, forKey: .value)
        confidence = try c.decodeIfPresent(Double.self, forKey: .confidence)
        evidence = try c.decodeIfPresent([String].self, forKey: .evidence) ?? []
        evidencePasses = try c.decodeIfPresent(Bool.self, forKey: .evidencePasses) ?? true
    }
    public func encode(to e: Encoder) throws {
        var c = e.container(keyedBy: K.self)
        try c.encode(source, forKey: .source); try c.encode(value, forKey: .value); try c.encodeIfPresent(confidence, forKey: .confidence)
        try c.encode(evidence, forKey: .evidence); try c.encode(evidencePasses, forKey: .evidencePasses)
    }
}

public struct CodeCheck: Codable, Equatable, Sendable {
    public var name: String
    public var passed: Bool
    public var detail: String
    public init(name: String, passed: Bool, detail: String = "") { self.name = name; self.passed = passed; self.detail = detail }
    enum K: String, CodingKey { case name, passed, detail }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        name = try c.decode(String.self, forKey: .name); passed = try c.decode(Bool.self, forKey: .passed)
        detail = try c.decodeIfPresent(String.self, forKey: .detail) ?? ""
    }
}

public struct AdjudicationCase: Codable, Equatable, Sendable {
    public var id: String
    public var question: String
    /// The step a revise would send back to.
    public var step: String
    public var claims: [Claim]
    public var checks: [CodeCheck]
    /// Rubric criterion → score (1–5).
    public var rubric: [String: Double]
    public var highStakes: Bool
    public var revisedAlready: Bool
    public init(id: String, question: String, step: String, claims: [Claim] = [], checks: [CodeCheck] = [], rubric: [String: Double] = [:],
                highStakes: Bool = false, revisedAlready: Bool = false) {
        self.id = id; self.question = question; self.step = step; self.claims = claims; self.checks = checks; self.rubric = rubric
        self.highStakes = highStakes; self.revisedAlready = revisedAlready
    }
    enum K: String, CodingKey { case id, question, step, claims, checks, rubric, highStakes = "high_stakes", revisedAlready = "revised_already" }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        id = try c.decode(String.self, forKey: .id)
        question = try c.decodeIfPresent(String.self, forKey: .question) ?? ""
        step = try c.decodeIfPresent(String.self, forKey: .step) ?? ""
        claims = try c.decodeIfPresent([Claim].self, forKey: .claims) ?? []
        checks = try c.decodeIfPresent([CodeCheck].self, forKey: .checks) ?? []
        rubric = try c.decodeIfPresent([String: Double].self, forKey: .rubric) ?? [:]
        highStakes = try c.decodeIfPresent(Bool.self, forKey: .highStakes) ?? false
        revisedAlready = try c.decodeIfPresent(Bool.self, forKey: .revisedAlready) ?? false
    }
    public func encode(to e: Encoder) throws {
        var c = e.container(keyedBy: K.self)
        try c.encode(id, forKey: .id); try c.encode(question, forKey: .question); try c.encode(step, forKey: .step)
        try c.encode(claims, forKey: .claims); try c.encode(checks, forKey: .checks); try c.encode(rubric, forKey: .rubric)
        try c.encode(highStakes, forKey: .highStakes); try c.encode(revisedAlready, forKey: .revisedAlready)
    }
}

public enum AdjudicatorVerdict: String, Codable, CaseIterable, Sendable {
    case accept, revise, person
    public var title: String {
        switch self {
        case .accept: return "Accept"
        case .revise: return "Revise once"
        case .person: return "To a person"
        }
    }
}

public struct AdjudicatorDecision: Codable, Equatable, Sendable {
    public var caseId: String
    public var question: String
    public var verdict: AdjudicatorVerdict
    /// The claim accepted (a disagreement), if any.
    public var picked: String?
    /// Which rule decided: code-checks · disagreement · floor · high-stakes · accept
    public var rule: String
    public var reason: String
    public var evidence: [String]
    public var at: String

    public var json: JSONValue {
        .object(["case": .string(caseId), "question": .string(question), "verdict": .string(verdict.rawValue), "picked": picked.map { .string($0) } ?? .null,
                 "rule": .string(rule), "reason": .string(reason), "evidence": .array(evidence.map { .string($0) }), "at": .string(at),
                 "decided_by": "adjudicator (code rules, LAB-2972)"])
    }
}

public struct Adjudicator: Sendable {
    /// Below this confidence (0–1) a claim does not decide on its own.
    public var confidenceFloor: Double
    /// Below this rubric score (1–5) a person looks.
    public var rubricFloor: Double
    /// How far ahead the winning claim's confidence must be.
    public var margin: Double

    public init(confidenceFloor: Double = 0.7, rubricFloor: Double = 3, margin: Double = 0.15) {
        self.confidenceFloor = confidenceFloor; self.rubricFloor = rubricFloor; self.margin = margin
    }

    public func decide(_ c: AdjudicationCase, at: String = "") -> AdjudicatorDecision {
        func d(_ v: AdjudicatorVerdict, _ rule: String, _ reason: String, _ ev: [String], picked: String? = nil) -> AdjudicatorDecision {
            AdjudicatorDecision(caseId: c.id, question: c.question, verdict: v, picked: picked, rule: rule, reason: reason, evidence: ev, at: at)
        }
        // 1. Code checks first.
        let failed = c.checks.filter { !$0.passed }
        if !failed.isEmpty {
            let ev = failed.map { "check \($0.name) failed\($0.detail.isEmpty ? "" : ": " + $0.detail)" }
            return c.revisedAlready ? d(.person, "code-checks", "\(failed.count) code check(s) still fail after a revision", ev)
                                    : d(.revise, "code-checks", "\(failed.count) code check(s) fail: \(c.step) revises once", ev)
        }
        // 2. Disagreement between claims.
        let values = Set(c.claims.map(\.value))
        if values.count > 1 {
            let passing = c.claims.filter(\.evidencePasses)
            let ev = c.claims.map { "\($0.source) says \($0.value)" + ($0.confidence.map { String(format: " (%.2f)", $0) } ?? "") + ($0.evidencePasses ? "" : ", evidence fails") }
            if Set(passing.map(\.value)).count == 1, let w = passing.first {
                return d(.accept, "disagreement", "only \(w.source)'s evidence passes its check", ev, picked: w.value)
            }
            let ranked = passing.sorted { ($0.confidence ?? 0) > ($1.confidence ?? 0) }
            if ranked.count >= 2, let a = ranked[0].confidence, let b = ranked.first(where: { $0.value != ranked[0].value })?.confidence,
               a >= confidenceFloor, a - b >= margin {
                return d(.accept, "disagreement", String(format: "%@ leads by %.2f, above the %.2f margin", ranked[0].source, a - b, margin), ev, picked: ranked[0].value)
            }
            return d(.person, "disagreement", "the claims disagree and none leads by the margin with passing evidence", ev)
        }
        // 3. The floor.
        let low = c.claims.filter { ($0.confidence ?? 1) < confidenceFloor }
        let lowRubric = c.rubric.filter { $0.value < rubricFloor }.sorted { $0.key < $1.key }
        if !low.isEmpty || !lowRubric.isEmpty {
            let ev = low.map { String(format: "%@ confidence %.2f < %.2f", $0.source, $0.confidence ?? 0, confidenceFloor) }
                + lowRubric.map { "rubric \($0.key) \(dagFmt($0.value)) < \(dagFmt(rubricFloor))" }
            return d(.person, "floor", "below the floor", ev)
        }
        let ok = c.checks.map { "check \($0.name) passed" } + c.rubric.sorted { $0.key < $1.key }.map { "rubric \($0.key) \(dagFmt($0.value))" }
        // 4. High stakes: a person signs off even when everything passes.
        if c.highStakes { return d(.person, "high-stakes", "an action outside the system: a person signs off", ok, picked: c.claims.first?.value) }
        return d(.accept, "accept", "every check passes and every score is at or above the floor", ok, picked: c.claims.first?.value)
    }
}

/// Agreement with a person's decisions on seeded cases (the fixture file says who labelled them).
public struct AdjudicatorAgreement: Equatable, Sendable {
    public var total: Int
    public var agreed: Int
    public var misses: [(id: String, expected: AdjudicatorVerdict, got: AdjudicatorVerdict)]
    public var rate: Double { total == 0 ? 0 : Double(agreed) / Double(total) }
    public static func == (a: Self, b: Self) -> Bool { a.total == b.total && a.agreed == b.agreed }

    /// `fixture`: {labelled_by, cases: [{case: AdjudicationCase fields, expected: accept|revise|person}]}
    public static func measure(_ fixture: JSONValue, adjudicator: Adjudicator = Adjudicator()) -> (AdjudicatorAgreement, labelledBy: String) {
        var total = 0, agreed = 0
        var misses: [(String, AdjudicatorVerdict, AdjudicatorVerdict)] = []
        for item in fixture["cases"]?.array ?? [] {
            guard let exp = item["expected"]?.string.flatMap(AdjudicatorVerdict.init(rawValue:)),
                  let data = try? JSONSerialization.data(withJSONObject: (item["case"] ?? .null).any),
                  let c = try? JSONDecoder().decode(AdjudicationCase.self, from: data) else { continue }
            total += 1
            let got = adjudicator.decide(c).verdict
            if got == exp { agreed += 1 } else { misses.append((c.id, exp, got)) }
        }
        return (AdjudicatorAgreement(total: total, agreed: agreed, misses: misses), fixture["labelled_by"]?.string ?? "unknown")
    }
}

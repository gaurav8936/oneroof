import Foundation

// LAB-2584 · LAB-2585 · V2 F0a · Format v3 (design reference V2 § 5.3, § 9; decision D69). What a port carries, which
// types may join, and what each agent type and engine part declares: its typed inputs and outputs and the values an
// output can take (the guard's change labels, a step's result), which the condition picker and check C9 read.
//
// Where a port's type comes from, in order (`Port.origin`):
//   1. **declared** in the recipe file (format v3: `{"name": "changes", "type": "changes", "values": [...]}`);
//   2. **part**: the engine part that plays the stage (`EngineParts`, by the role's agent id) declares it;
//   3. **guessed** from the port's name (`PortType.legacyNames`): only for files written before v3, and shown as a
//      guess; a name the table does not know is `untyped`, which joins anything (nothing declared, nothing refused).

/// What a port carries (§ 5.3). Open, so a project can name its own types; `registry` lists the known ones.
public struct PortType: RawRepresentable, Codable, Hashable, Sendable, CustomStringConvertible {
    public var rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(_ s: String) { rawValue = s }
    public var description: String { rawValue }

    // § 5.3
    public static let request = PortType("request"), document = PortType("document"), pairs = PortType("pairs")
    public static let changes = PortType("changes"), fields = PortType("fields"), citations = PortType("citations")
    public static let verified = PortType("verified"), warrant = PortType("warrant"), verdict = PortType("verdict")
    public static let handoff = PortType("handoff"), scope = PortType("scope"), record = PortType("record")
    public static let label = PortType("label")
    // Added in F0a for what the Acme 2015 parts really pass (§ 5.3 has no word for them).
    /// The obligations register, or rows read from it.
    public static let register = PortType("register")
    /// A customer's floors and controls (they only tighten).
    public static let controls = PortType("controls")
    /// The review queue(s) a case is put in.
    public static let queue = PortType("queue")
    /// A yes / no a part raises (the checker's `escalate`).
    public static let flag = PortType("flag")
    /// The intents a request was recognised as.
    public static let intents = PortType("intents")
    /// How a step ended (`ok`, `escalate`, `skipped` …), written by the engine for every step; transitions read it.
    public static let result = PortType("result")
    // Canvas-only types.
    /// A gate's or finish line's input: takes whatever arrives.
    public static let any = PortType("any")
    /// A gate's answer.
    public static let answer = PortType("answer")
    /// Nothing declares or implies a type (a file written before v3 whose port name the guess table does not know).
    public static let untyped = PortType("untyped")

    public init(from decoder: Decoder) throws { rawValue = try decoder.singleValueContainer().decode(String.self) }
    public func encode(to encoder: Encoder) throws { var c = encoder.singleValueContainer(); try c.encode(rawValue) }

    /// The known types and what each carries.
    public static let registry: [PortType: String] = [
        .request: "a routed request with its intent and data class",
        .document: "pages (or provisions cut from them), fenced",
        .pairs: "(old, new) provision pairs",
        .changes: "labelled changes with scores",
        .fields: "extracted fields, each with a span",
        .citations: "spans with fingerprints",
        .verified: "spans re-fetched and proved",
        .warrant: "a finding phrased for a person, every claim pointing at a citation",
        .verdict: "PASS / FAIL with reasons, as a file",
        .handoff: "the maker's four-part handoff",
        .scope: "scope and done-when",
        .record: "a structured record ready to write",
        .label: "a reviewer's correction",
        .register: "the obligations register, or rows read from it",
        .controls: "a customer's floors and controls",
        .queue: "the review queue(s) a case is put in",
        .flag: "a yes / no a part raises",
        .intents: "the intents a request was recognised as",
        .result: "how a step ended (ok, escalate, skipped …)",
        .any: "whatever arrives (a gate's or the finish line's input)",
        .answer: "a gate's answer",
        .untyped: "nothing declared (a file written before format v3)",
    ]

    /// Is this a type One Roof knows (a declared type outside the registry is a problem in the file)?
    /// A project's own types count only inside that project's scope (`PortTypeScope.current`, LAB-2798): R0 and the
    /// canvas run in the scope of the project they check, never a process-wide union.
    public var isRegistered: Bool { Self.registry[self] != nil || PortTypeScope.current.declares(self) }

    /// Declared widenings: an output of the key type may feed an input of each listed type (§ 5.3: `verified` →
    /// `citations`, proved spans are still spans). Add a row only with a reason.
    public static let widenings: [PortType: Set<PortType>] = [.verified: [.citations]]

    /// May an output of this type feed an input of `input`'s type? Same type, a declared widening, or a canvas
    /// wildcard (`any`, and `untyped` for files written before v3).
    public func feeds(_ input: PortType) -> Bool {
        self == input || [self, input].contains(where: { $0 == .any || $0 == .untyped }) || (Self.widenings[self]?.contains(input) ?? false)
            || PortTypeScope.current.widens(self, to: input)
    }

    /// What it carries: the registry's words, else the current project's.
    public var carries: String? { Self.registry[self] ?? PortTypeScope.current.type(self)?.carries }

    /// The pre-v3 guess: names recipes used for what a port carries (F0's table, unchanged so files written before v3
    /// draw as they did). Never used for a port whose type is declared in the file or by its engine part.
    public static let legacyNames: [String: PortType] = [
        "request": .request, "ticket": .request, "question": .request, "ask": .request, "task": .request, "case": .request,
        "document": .document, "docket": .document, "old": .document, "new": .document, "pages": .document,
        "provisions": .document, "part": .document, "parts": .document,
        "pairs": .pairs, "candidates": .pairs,
        "changes": .changes, "pair_scores": .changes, "labels": .changes, "escalations": .changes,
        "fields": .fields, "proved": .fields, "failing": .fields,
        "citations": .citations, "affected": .citations, "hits": .citations,
        "verified": .verified,
        "warrant": .warrant,
        "verdict": .verdict, "reasons": .verdict,
        "handoff": .handoff,
        "scope": .scope, "done_when": .scope, "plan": .scope,
        "record": .record, "queue": .record, "queues": .record, "routed": .record, "obligations": .record,
        "label": .label, "correction": .label,
    ]

    /// The guessed type of an undeclared port: a known name (the whole name first, then its last part, then its
    /// first part), else `untyped`. Files written before format v3 only.
    public static func guessed(fromName name: String) -> PortType {
        let n = name.lowercased()
        let parts = n.split(separator: ".").map(String.init)
        for key in [n, parts.last ?? n, parts.first ?? n] { if let t = legacyNames[key] { return t } }
        return .untyped
    }

    /// F0's name, kept for callers: the guess for an undeclared port.
    public static func of(_ name: String) -> PortType { guessed(fromName: name) }
}

/// A port's declaration: its type and, for an output, the values it can take (nil = any value).
public struct PortDecl: Codable, Equatable, Hashable, Sendable {
    public var type: PortType
    public var values: [String]?
    public init(_ type: PortType, values: [String]? = nil) { self.type = type; self.values = values }
}

/// A named, declared port (an engine part's or an agent type's list keeps its order).
public struct NamedPortDecl: Equatable, Sendable {
    public var name: String
    public var decl: PortDecl
    public init(_ name: String, _ type: PortType, values: [String]? = nil) { self.name = name; decl = PortDecl(type, values: values) }
}

// MARK: - Agent types (§ 9)

/// A type fixes an agent's ports and a rule the canvas enforces (§ 9.1 inside a system, § 9.2 builder crews), plus
/// the engine parts' own types (cutter, shortlist, mapper, field check, lookup: Appendix A "Engine parts").
public struct AgentType: Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    /// The kinds of thing it takes and gives (`any` = whatever the case carries).
    public var takes: [PortType]
    public var gives: [PortType]
    public var rule: String

    public static let all: [AgentType] = [
        // § 9.1
        AgentType(id: "reader", name: "Reader", takes: [.document], gives: [.fields], rule: "must be followed by a verifier or field check"),
        AgentType(id: "escalation-reader", name: "Escalation reader", takes: [.fields], gives: [.fields],
                  rule: "reads only fields the ladder could not prove; per field, never per document"),
        AgentType(id: "matcher", name: "Matcher", takes: [.pairs], gives: [.changes], rule: "trained in Train; a guard follows it"),
        AgentType(id: "intent-recogniser", name: "Intent recogniser", takes: [.request], gives: [.intents], rule: "never routes a restricted intent"),
        AgentType(id: "interpreter", name: "Interpreter", takes: [.citations], gives: [.warrant],
                  rule: "writes words, never values; every claim points at a verified citation"),
        AgentType(id: "judge", name: "Judge", takes: [.any], gives: [.verdict], rule: "independent of every agent it grades"),
        AgentType(id: "verifier", name: "Verifier", takes: [.citations], gives: [.verified], rule: "drift sends the case to a person"),
        AgentType(id: "guard", name: "Guard", takes: [.changes], gives: [.changes], rule: "can only escalate, never silence"),
        AgentType(id: "router", name: "Router", takes: [.any], gives: [.queue], rule: "every case ends with a person"),
        AgentType(id: "reviewer", name: "Reviewer", takes: [.queue], gives: [.label], rule: "corrections become training labels"),
        // § 9.2
        AgentType(id: "lead", name: "Lead", takes: [.request], gives: [.scope], rule: "asks at a gate when scope is large"),
        AgentType(id: "maker", name: "Maker", takes: [.scope], gives: [.handoff], rule: "writes only the run's worktree; ends with a four-part handoff"),
        AgentType(id: "checker", name: "Checker", takes: [.handoff], gives: [.verdict], rule: "never the maker's agent and model (C1); writes a verdict file"),
        AgentType(id: "splitter", name: "Splitter and merger", takes: [.scope], gives: [.scope], rule: "≤ 12 parts, ≤ 3 lanes at once"),
        // Engine parts (Appendix A)
        AgentType(id: "cutter", name: "Cutter", takes: [.document], gives: [.document], rule: "cuts both versions into provisions and fingerprints them"),
        AgentType(id: "shortlist", name: "Shortlist", takes: [.document], gives: [.pairs], rule: "only provisions whose fingerprint changed"),
        AgentType(id: "mapper", name: "Mapper", takes: [.changes], gives: [.citations], rule: "maps changes onto the register; unmapped changes are kept"),
        AgentType(id: "field-check", name: "Field check", takes: [.fields], gives: [.fields], rule: "floors only tighten"),
        AgentType(id: "lookup", name: "Lookup", takes: [.request], gives: [.register], rule: "answers from the register only"),
    ]

    public static func named(_ id: String) -> AgentType? { all.first { $0.id == id } }
}

// MARK: - Engine parts (the emulator's parts and the reference agents)

/// What an engine part (or a reference agent) declares: its agent type, its typed inputs and outputs, and the values
/// each output can take. A stage played by the part uses a subset of these ports, by name.
///
/// Every part writes `result` (how the step ended). A `failed` result is never declared or wired: a failed step
/// always ends the case (the emulator stops it; `TransitionEngine` finds no transition and ends the run).
public struct EnginePart: Equatable, Sendable, Identifiable {
    /// The agent id (`numbers-guard`), as recipes name it in `roles.<r>.agent`.
    public var id: String
    /// The emulator's part that plays it (`CaseRun`'s `kind`): `guard`, `matcher` …
    public var kind: String
    public var type: String
    public var inputs: [NamedPortDecl]
    public var outputs: [NamedPortDecl]

    public func input(_ name: String) -> PortDecl? { inputs.first { $0.name == name }?.decl }
    public func output(_ name: String) -> PortDecl? { outputs.first { $0.name == name }?.decl }
}

public enum EngineParts {
    static func part(_ id: String, _ kind: String, _ type: String, in ins: [NamedPortDecl], out outs: [NamedPortDecl], results: [String]) -> EnginePart {
        EnginePart(id: id, kind: kind, type: type, inputs: ins, outputs: outs + [NamedPortDecl("result", .result, values: results)])
    }

    /// The change labels the alignment writes (energy-lab-2's aligner): the guard's output values. The matcher calls a
    /// pair equivalent, material or unrelated; the guard escalates an equivalent with a value or duty delta to material.
    /// (§ 6.2's example lists `cosmetic, equivalent`: the lab's word for both is `reworded`.)
    public static let changeLabels = ["material", "inserted", "deleted", "moved", "reworded"]
    public static let pairLabels = ["equivalent", "material", "unrelated"]

    /// Keep in step with `PART_PORTS` in `tools/export-reference.py` (the reference's agent files and recipe stages
    /// are written from it; `FormatV3Tests` compares them).
    public static let all: [EnginePart] = [
        part("provision-cutter", "cutter", "cutter", in: [.init("docket.old", .document), .init("docket.new", .document)],
             out: [.init("provisions", .document)], results: ["ok"]),
        part("bm25-shortlist", "shortlist", "shortlist", in: [.init("provisions", .document)], out: [.init("candidates", .pairs)], results: ["ok"]),
        part("matcher", "matcher", "matcher", in: [.init("candidates", .pairs)], out: [.init("pair_scores", .changes, values: pairLabels)],
             results: ["ok", "escalate"]),
        part("numbers-guard", "guard", "guard", in: [.init("pair_scores", .changes)], out: [.init("changes", .changes, values: changeLabels)],
             results: ["ok", "escalate"]),
        part("obligation-mapper", "mapper", "mapper", in: [.init("changes", .changes), .init("register", .register)],
             out: [.init("affected", .citations), .init("unmapped", .changes)], results: ["ok"]),
        part("citation-checker", "checker", "verifier", in: [.init("affected", .citations)],
             out: [.init("verified", .verified), .init("escalate", .flag, values: ["true", "false"])], results: ["ok", "escalate"]),
        part("warrant-writer", "interpreter", "interpreter", in: [.init("affected", .citations), .init("verified", .verified)],
             out: [.init("warrant", .warrant)], results: ["ok", "escalate"]),
        part("reviewer-router", "router", "router",
             in: [.init("warrant", .warrant), .init("affected", .citations), .init("obligations", .register)],
             out: [.init("queue", .queue)], results: ["ok"]),
        part("register-lookup", "lookup", "lookup", in: [.init("question", .request), .init("register", .register)],
             out: [.init("obligations", .register)], results: ["ok"]),
        part("fast-reader", "fast_reader", "reader", in: [.init("document", .document)], out: [.init("fields", .fields)], results: ["ok", "escalate"]),
        part("citation-prover", "prover", "field-check", in: [.init("fields", .fields), .init("document", .document)],
             out: [.init("proved", .fields)], results: ["ok"]),
        part("customer-floors", "rules", "field-check", in: [.init("proved", .fields), .init("controls", .controls)],
             out: [.init("failing", .fields)], results: ["ok"]),
        part("strong-reader", "strong_reader", "escalation-reader", in: [.init("failing", .fields)], out: [.init("fields", .fields)],
             results: ["ok", "skipped", "escalate"]),
        part("field-review-router", "router", "router", in: [.init("fields", .fields), .init("failing", .fields)],
             out: [.init("queues", .queue)], results: ["ok"]),
        part("intent-refiner", "intent", "intent-recogniser", in: [.init("request", .request)], out: [.init("intents", .intents)], results: ["ok"]),
        part("judge", "judge", "judge", in: [.init("warrant", .warrant), .init("citations", .citations)],
             out: [.init("verdict", .verdict, values: Condition.Verdict.allCases.map(\.rawValue))], results: ["ok", "escalate"]),
    ]

    /// The part an agent id names (nil = no engine part: a builder agent, or a project's own).
    public static func named(_ id: String?) -> EnginePart? {
        guard let id, !id.isEmpty else { return nil }
        return all.first { $0.id == id }
    }
}

// MARK: - Request and write blocks (LAB-2683 · V2 F3+)

/// The ports a request block and a write block declare when their file entry names none (§ 5.3: a request block gives
/// a `request`; a write takes the `record` it writes and says how it ended). A file entry's own `inputs` / `outputs`
/// replace these; an entry whose ports equal them is written without them, so the minimal form round-trips.
public enum EndBlockPorts {
    public static let requestOutputs = [NamedPortDecl("request", .request)]
    /// LAB-2740: what a data store gives the steps that read it, by its kind (a register, a search index).
    public static func storeOutputs(_ kind: String) -> [NamedPortDecl] { kind == "index" ? [NamedPortDecl("index", .any)] : [NamedPortDecl("register", .register)] }
    public static let storeKinds = ["register", "index"]
    public static let writeInputs = [NamedPortDecl("record", .record)]
    /// A write's `result`: `ok` once the outbox holds it (it writes a key once). A `failed` write is the outbox's to
    /// retry, never a wire, as a failed step is never wired (`EngineParts`); a file may declare more values to wire.
    public static let writeOutputs = [NamedPortDecl("result", .result, values: ["ok"])]

    /// Are these ports exactly the defaults (names, types and values)?
    public static func isDefault(_ names: [String], _ decls: [String: PortDecl], _ d: [NamedPortDecl]) -> Bool {
        names == d.map(\.name) && decls == Dictionary(uniqueKeysWithValues: d.map { ($0.name, $0.decl) })
    }

    /// The agent types (§ 9) a write may take a language model's value from only through a verifier: check C5 reads
    /// this list (with gates and people), so one place names what counts as proving a value before it is written.
    public static let verifierTypes: Set<String> = ["verifier", "field-check", "checker", "judge"]
}

import Foundation

// LAB-2526 · V2 F8 · New system (design reference V2 § 11.1, D43): six plain questions draw a first system graph, with
// a reason on every block, and **Create project** writes a complete system folder from it. This file is the pure half:
// the answers, the archetype the studio chooses, and the graph it draws (blocks, wires, ghosts, reason cards). It
// builds on 2.0.16's E8 questionnaire (`NewSystemAnswers`, `NewSystem.draft`, NewSystem.swift): `NewSystem.create`
// (NewSystemCreate.swift) runs that draft first and then lays the V2 files over it.
//
// Every rule here is deterministic (app rule § 6: every engine has a fallback; New system has no model at all). The
// archetypes are the system recipe types that have stand-in recordings (F3's `RecipeTypes`: Rule change → action,
// Documents → record, Lookup, no model from the reference; LAB-3004's Playbook → HTML from `examples/proposal-desk`),
// so a new project rehearses on the emulator at once and never calls a real model.

/// The six questions (§ 11.1), in order. `id` is the key in `new-system.json` and in the CLI's answers file.
public struct NewSystemQuestion: Equatable, Sendable, Identifiable {
    public let n: Int
    public let id: String
    public let prompt: String
    public let placeholder: String

    public static let all: [NewSystemQuestion] = [
        NewSystemQuestion(n: 1, id: "comes_in", prompt: "What comes in?", placeholder: "e.g. Rule changes from regulators, as PDFs and emails"),
        NewSystemQuestion(n: 2, id: "decide", prompt: "What has to be decided?", placeholder: "e.g. Does it matter to us, and which duty does it change"),
        NewSystemQuestion(n: 3, id: "signs_off", prompt: "Who signs off, and when?", placeholder: "e.g. General Counsel, before anything is written"),
        NewSystemQuestion(n: 4, id: "written", prompt: "What gets written, and where?", placeholder: "e.g. A task in the compliance tracker"),
        NewSystemQuestion(n: 5, id: "never", prompt: "What must never happen?", placeholder: "e.g. Legal advice sent without a lawyer · restricted data to a hosted model"),
        NewSystemQuestion(n: 6, id: "knows", prompt: "How will you know it works?", placeholder: "e.g. 40 past cases where we know the right answer"),
    ]
}

/// The person's answers: a name for the system and the six questions (§ 11.1). Plain words; nothing is required except
/// the name, and a missing answer draws a ghost block instead of failing.
public struct SixAnswers: Equatable, Sendable, Codable {
    public var name: String
    public var customer: String
    public var comesIn: String
    public var decide: String
    public var signsOff: String
    public var written: String
    public var never: String
    public var knows: String

    public init(name: String = "", customer: String = "", comesIn: String = "", decide: String = "", signsOff: String = "",
                written: String = "", never: String = "", knows: String = "") {
        self.name = name; self.customer = customer; self.comesIn = comesIn; self.decide = decide; self.signsOff = signsOff
        self.written = written; self.never = never; self.knows = knows
    }

    enum CodingKeys: String, CodingKey {
        case name, customer, comesIn = "comes_in", decide, signsOff = "signs_off", written, never, knows
    }

    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        func s(_ k: CodingKeys) -> String { (try? c.decodeIfPresent(String.self, forKey: k)) ?? "" }
        self.init(name: s(.name), customer: s(.customer), comesIn: s(.comesIn), decide: s(.decide), signsOff: s(.signsOff),
                  written: s(.written), never: s(.never), knows: s(.knows))
    }

    /// Answer `n` (1…6).
    public func answer(_ n: Int) -> String {
        switch n {
        case 1: return comesIn
        case 2: return decide
        case 3: return signsOff
        case 4: return written
        case 5: return never
        case 6: return knows
        default: return ""
        }
    }

    public mutating func set(_ n: Int, _ v: String) {
        switch n {
        case 1: comesIn = v
        case 2: decide = v
        case 3: signsOff = v
        case 4: written = v
        case 5: never = v
        case 6: knows = v
        default: break
        }
    }

    public func answered(_ n: Int) -> Bool { !answer(n).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// The screen's example answers (screen 00-4), used by "Fill with an example" and the tests.
    public static let example = SixAnswers(
        name: "Rule desk", customer: "Northwind Power (fictitious)",
        comesIn: "Rule changes from regulators, as PDFs and emails",
        decide: "Does it matter to us, and which duty does it change",
        signsOff: "General Counsel, before anything is written",
        written: "A task in the compliance tracker",
        never: "Legal advice sent without a lawyer · restricted data to a hosted model",
        knows: "40 past cases where we know the right answer")
}

/// The system shapes New system can start from: the system recipe types (§ 10) that have stand-in recordings, so the
/// first draft rehearses at once. The first three draw theirs from the reference; archetype 4 (LAB-3004, playbook →
/// HTML) from the Proposal desk example (`standInSource`), so the shipped reference is unchanged.
public enum NewSystemArchetype: String, CaseIterable, Sendable, Codable {
    case ruleChange = "rule-change", documents, lookup
    case playbookToHTML = "playbook-to-html"

    /// F3's recipe type the recipe is built from.
    public var recipeType: String {
        switch self {
        case .ruleChange: return "rule-change-to-action"
        case .documents: return "documents-to-record"
        case .lookup: return "lookup-no-model"
        case .playbookToHTML: return "playbook-to-html"
        }
    }
    /// The new project's recipe id (the type's id: the person renames it in the Factory).
    public var recipeId: String { recipeType }
    /// The label above the graph ("ARCHETYPE · RULE CHANGE → ACTION").
    public var title: String { RecipeTypes.named(recipeType)?.title ?? rawValue }
    /// The reference's recipe whose samples and recordings stand in until real ones are added.
    public var referenceRecipe: String {
        switch self {
        case .ruleChange: return "docket-change-to-action"
        case .documents: return "document-to-record"
        case .lookup: return "obligation-lookup"
        case .playbookToHTML: return "playbook-to-html"   // the Proposal desk example's recipe (its stand-in source)
        }
    }
    /// LAB-3004 · Where the stand-ins come from when the reference has none for this archetype: an example system
    /// beside the reference (`<repo>/examples/<id>`, or `Contents/Resources/examples/<id>` in the app). nil = the reference.
    public var standInSource: String? { self == .playbookToHTML ? "proposal-desk" : nil }
    /// The reference's intents that route to it (the stand-in contract).
    public var intents: [String] {
        switch self {
        case .ruleChange: return ["reg_change_assess"]
        case .documents: return ["doc_contract_review", "doc_soc2_review", "doc_invoice_process"]
        case .lookup: return ["reg_obligation_question", "reg_filing_deadline"]
        case .playbookToHTML: return ["proposal_request"]
        }
    }
    /// 2.0.16's archetype whose draft keeps this one's reference recipe.
    var e8: NewSystemAnswers.Archetype { self == .documents ? .documents : .ruleChange }

    /// Words in answer 2 (else answer 1) that point at this archetype. Matching is on whole words or phrases.
    var cues: [String] {
        switch self {
        case .ruleChange:
            return ["rule change", "rule changes", "regulation", "regulator", "regulators", "regulatory", "docket", "tariff", "order",
                    "amendment", "amended", "revised", "new version", "what changed", "does it matter", "matter to us", "matters",
                    "duty", "duties", "obligation change", "policy change", "standard", "compare"]
        case .documents:
            return ["document", "documents", "invoice", "invoices", "contract", "contracts", "form", "forms", "report", "reports",
                    "soc 2", "questionnaire", "extract", "fields", "field", "record", "records", "pull out", "read", "claim", "claims",
                    "application", "statement", "receipt"]
        case .lookup:
            return ["which duty", "which obligation", "which obligations", "look up", "lookup", "who owns", "when is", "deadline",
                    "deadlines", "what applies", "question", "questions", "find", "answer from", "register"]
        case .playbookToHTML:
            return ["playbook", "playbooks", "proposal", "proposals", "sales request", "sales requests", "request for proposal", "rfp",
                    "pitch", "quote", "quotes", "statement of work", "campaign brief", "html", "web page", "brand template", "sections"]
        }
    }
    /// LAB-3004 · Words in answer 4 (what gets written) that make the output a designed document: archetype 4 then
    /// leads, whatever answers 1 and 2 cue, because the output decides the shape.
    static let designedOutputCues = ["html", "proposal", "proposals", "web page", "landing page", "one pager", "one-pager", "playbook"]
}

/// What a "never" answer becomes (§ 11.1, screen 00-4's "From answer 5").
public struct NewSystemLock: Equatable, Sendable, Codable {
    public enum Kind: String, Sendable, Codable {
        /// A restriction card in Intake: a lock intent that always goes to a person.
        case restriction
        /// A data-class rule: hosted models are refused on restricted inputs.
        case dataClass = "data-class"
    }
    public var kind: Kind
    /// The person's words.
    public var says: String
    /// `never-<slug>` (the restriction's id); the lock intent is `lock_<slug>`.
    public var slug: String
}

/// A block of the first graph, with its reason (§ 11.1 "why this block").
public struct NewSystemBlock: Equatable, Sendable, Identifiable {
    public var id: String
    public var kind: BlockKind
    public var label: String
    public var sub: String
    /// Drawn dashed: an answer is missing (§ 11.1 "missing answers show as ghost blocks").
    public var ghost: Bool
    /// The answer that put it there (nil = house style: every system has it).
    public var answer: Int?
    /// Why this block is there, in plain words.
    public var why: String
    /// The agent type (§ 9) of the agent that plays it, when an agent does.
    public var agentType: String?
    /// The engine part (agent file) that plays it in the new project.
    public var agent: String?
    /// Where it sits: column and row on the board (the view multiplies).
    public var col: Double
    public var row: Double
    public var tag: RunTag?
}

public struct NewSystemWire: Equatable, Sendable, Identifiable {
    public var from: String
    public var to: String
    public var ghost: Bool
    public var id: String { "\(from)>\(to)" }
}

/// A card under the graph (§ 11.1: "Cards under the graph explain why each block is there").
public struct NewSystemCard: Equatable, Sendable, Identifiable {
    public var answer: Int?
    public var title: String
    public var text: String
    /// Red: an answer is missing and what that costs.
    public var missing: Bool
    public var id: String { title }
}

/// The first graph and everything Create project writes, from the answers alone (pure, deterministic).
public struct NewSystemPlan: Equatable, Sendable {
    public var answers: SixAnswers
    /// In order of strength; the first is the label above the graph. Never empty.
    public var archetypes: [NewSystemArchetype]
    /// True when no answer pointed anywhere and the studio fell back to Documents → record.
    public var archetypeGuessed: Bool
    public var channels: [String]
    /// The people named in answer 3 (in order) and when they sign off.
    public var people: [String]
    public var signOffWhen: String?
    public var locks: [NewSystemLock]
    /// Answer 4 as a short label ("tracker task") and where it lands ("compliance tracker").
    public var writeLabel: String?
    public var writeWhere: String?
    /// The number in answer 6 ("40 past cases"), when there is one.
    public var wantedCases: Int?
    public var blocks: [NewSystemBlock]
    public var wires: [NewSystemWire]
    public var cards: [NewSystemCard]

    public var primary: NewSystemArchetype { archetypes[0] }
    /// "ARCHETYPE · RULE CHANGE → ACTION" (screen 00-4), plus " + …" for more than one.
    public var archetypeLine: String {
        "ARCHETYPE · " + archetypes.map { $0.title.uppercased() }.joined(separator: " + ")
    }
    public var missing: [Int] { (1...6).filter { !answers.answered($0) } }
    public var ghosts: [NewSystemBlock] { blocks.filter(\.ghost) }
    public func block(_ id: String) -> NewSystemBlock? { blocks.first { $0.id == id } }

    /// What stops Create project, in plain words (only the name; every other gap is a ghost block).
    public var problems: [String] {
        answers.name.trimmingCharacters(in: .whitespaces).isEmpty ? ["the system needs a name"] : []
    }

    // MARK: Building the plan

    public init(_ a: SixAnswers) {
        answers = a
        let a1 = Self.norm(a.comesIn), a2 = Self.norm(a.decide)
        // Archetypes: answer 2 decides; answer 1 only when answer 2 says nothing (§ 11.1: "what has to be decided").
        var picked = Self.archetypes(in: a2)
        if picked.isEmpty { picked = Self.archetypes(in: a1) }
        // LAB-3004: an HTML proposal (answer 4) is archetype 4 alone: a designed document written to a playbook.
        let a4 = Self.norm(a.written)
        if NewSystemArchetype.designedOutputCues.contains(where: { Self.has(a4, $0) }) || picked.first == .playbookToHTML { picked = [.playbookToHTML] }
        archetypeGuessed = picked.isEmpty
        archetypes = picked.isEmpty ? [.documents] : picked
        channels = Self.channels(in: a1)
        (people, signOffWhen) = Self.people(in: a.signsOff)
        locks = Self.locks(in: a.never)
        (writeLabel, writeWhere) = Self.write(in: a.written)
        wantedCases = Self.number(in: a.knows)
        blocks = []; wires = []; cards = []
        draw()
    }

    static func norm(_ s: String) -> String {
        " " + s.lowercased().map { $0.isLetter || $0.isNumber ? $0 : " " }.reduce(into: "") { $0.append($1) }
            .split(separator: " ").joined(separator: " ") + " "
    }

    static func has(_ text: String, _ cue: String) -> Bool { text.contains(" " + norm(cue).trimmingCharacters(in: .whitespaces) + " ") }

    /// The archetypes a text points at, strongest first (most cues; ties in the order rule change, documents, lookup).
    static func archetypes(in text: String) -> [NewSystemArchetype] {
        let scored = NewSystemArchetype.allCases.map { a in (a, a.cues.filter { has(text, $0) }.count) }.filter { $0.1 > 0 }
        return scored.enumerated().sorted { l, r in l.element.1 != r.element.1 ? l.element.1 > r.element.1 : l.offset < r.offset }.map(\.element.0)
    }

    static func channels(in text: String) -> [String] {
        var out: [String] = []
        if ["email", "emails", "mail", "inbox", "mailbox"].contains(where: { has(text, $0) }) { out.append("mailbox") }
        if ["upload", "uploads", "pdf", "pdfs", "file", "files", "scan", "scans", "attachment", "attachments"].contains(where: { has(text, $0) }) { out.append("upload") }
        if ["api", "rest", "form", "portal", "app"].contains(where: { has(text, $0) }) { out.append("rest") }
        if ["webhook", "feed", "rss", "subscription", "subscribe"].contains(where: { has(text, $0) }) { out.append("webhook") }
        return out.isEmpty ? ["rest", "upload"] : IntakeRequest.channels.filter(out.contains)
    }

    static let timing = ["before", "after", "when", "once", "within", "at", "on", "every", "each", "by", "if", "for"]

    /// "General Counsel, before anything is written" → (["General Counsel"], "before anything is written").
    /// Words that join the next person in a chain ("X, then Y", "X and then Y"); never part of a name (LAB-2813).
    static let chainWords = ["and then", "then", "and", "or", "plus", "followed by", "next"]

    static func people(in text: String) -> ([String], String?) {
        var names: [String] = [], when: String?
        // LAB-2813: "X then Y" (no comma) is two people too.
        let spaced = text.replacingOccurrences(of: " and then ", with: ", then ", options: .caseInsensitive)
            .replacingOccurrences(of: " then ", with: ", then ", options: .caseInsensitive)
        let parts = spaced.replacingOccurrences(of: " and ", with: ",").replacingOccurrences(of: "&", with: ",")
            .replacingOccurrences(of: ";", with: ",").replacingOccurrences(of: "/", with: ",")
            .split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        for var p in parts {
            // LAB-2813: "then the controller for …" is the controller (it read as a person called "then the controller").
            for w in chainWords where p.lowercased().hasPrefix(w + " ") { p = String(p.dropFirst(w.count + 1)).trimmingCharacters(in: .whitespaces); break }
            if p.isEmpty { continue }
            let first = p.split(separator: " ").first.map { $0.lowercased() } ?? ""
            if timing.contains(first) { when = when.map { $0 + ", " + p } ?? p; continue }
            // "the CFO before payment" → name "CFO", timing "before payment".
            let words = p.split(separator: " ").map(String.init)
            if let i = words.firstIndex(where: { timing.contains($0.lowercased()) }), i > 0 {
                when = when.map { $0 + ", " + words[i...].joined(separator: " ") } ?? words[i...].joined(separator: " ")
                p = words[..<i].joined(separator: " ")
            }
            for lead in ["the ", "our ", "a ", "an "] where p.lowercased().hasPrefix(lead) { p = String(p.dropFirst(lead.count)) }
            if !p.isEmpty, !names.contains(p) { names.append(p) }
        }
        return (names, when)
    }

    static let dataCues = ["restricted data", "hosted", "cloud", "leave", "leaves", "outside", "personal data", "pii", "data to",
                           "third party", "third-party", "external model", "public model"]

    /// "Legal advice sent without a lawyer · restricted data to a hosted model" → a restriction and a data-class rule.
    static func locks(in text: String) -> [NewSystemLock] {
        let items = text.replacingOccurrences(of: "·", with: "\n").replacingOccurrences(of: ";", with: "\n")
            .split(whereSeparator: { $0 == "\n" }).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        var out: [NewSystemLock] = [], seen = Set<String>()
        for s in items {
            let t = norm(s)
            let kind: NewSystemLock.Kind = dataCues.contains { has(t, $0) } ? .dataClass : .restriction
            var slug = SystemProjectChecks.slug(s)
            if slug.count > 40 { slug = String(slug.prefix(40)).trimmingCharacters(in: CharacterSet(charactersIn: "-")) }
            guard seen.insert(slug).inserted else { continue }
            out.append(NewSystemLock(kind: kind, says: s, slug: slug))
        }
        return out
    }

    /// "A task in the compliance tracker" → ("tracker task", "compliance tracker").
    static func write(in text: String) -> (String?, String?) {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return (nil, nil) }
        for lead in ["a ", "an ", "the "] where t.lowercased().hasPrefix(lead) { t = String(t.dropFirst(lead.count)) }
        for sep in [" in the ", " in ", " into the ", " into ", " to the ", " to "] {
            if let r = t.range(of: sep, options: .caseInsensitive) {
                let what = String(t[..<r.lowerBound]).trimmingCharacters(in: .whitespaces)
                let place = String(t[r.upperBound...]).trimmingCharacters(in: .whitespaces)
                let last = place.split(separator: " ").last.map(String.init) ?? place
                return (short("\(last) \(what)".lowercased(), 22), place)
            }
        }
        return (short(t.lowercased(), 22), nil)
    }

    static func number(in text: String) -> Int? {
        text.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }.first
    }

    static func short(_ s: String, _ n: Int) -> String { s.count > n ? String(s.prefix(n - 1)) + "…" : s }

    /// The request block's label from the archetype and answer 1.
    func requestLabel() -> String {
        let t = Self.norm(answers.comesIn)
        switch primary {
        case .ruleChange: return "rule change"
        case .lookup: return "question"
        case .playbookToHTML: return Self.has(t, "sales") ? "sales request" : "request"
        case .documents:
            for w in ["invoice", "contract", "report", "form", "claim", "statement", "questionnaire", "application"] where Self.has(t, w) || Self.has(t, w + "s") {
                return w
            }
            return "document"
        }
    }

    func requestSub() -> String {
        let t = Self.norm(answers.comesIn)
        var out: [String] = []
        for (w, label) in [("pdf", "PDF"), ("pdfs", "PDF"), ("email", "email"), ("emails", "email"), ("scan", "scan"), ("scans", "scan"),
                           ("upload", "upload"), ("api", "API"), ("form", "form"), ("webhook", "webhook"), ("feed", "feed")]
            where Self.has(t, w) && !out.contains(label) { out.append(label) }
        return out.isEmpty ? channels.joined(separator: " · ") : out.joined(separator: " · ")
    }

    // MARK: Drawing (§ 11.1, screen 00-4)

    mutating func draw() {
        var b: [NewSystemBlock] = [], w: [NewSystemWire] = []
        func add(_ id: String, _ kind: BlockKind, _ label: String, _ sub: String, ghost: Bool = false, answer: Int?, _ why: String,
                 type: String? = nil, agent: String? = nil, col: Double, row: Double, tag: RunTag? = nil) {
            b.append(NewSystemBlock(id: id, kind: kind, label: label, sub: sub, ghost: ghost, answer: answer, why: why, agentType: type,
                                    agent: agent, col: col, row: row, tag: tag))
        }
        func wire(_ f: String, _ t: String) { w.append(NewSystemWire(from: f, to: t, ghost: b.first { $0.id == f }?.ghost == true || b.first { $0.id == t }?.ghost == true)) }

        // Row 0: what comes in → the input gate → the intents.
        if answers.answered(1) {
            add("request", .data, requestLabel(), requestSub(), answer: 1,
                "From answer 1: \(Self.quote(answers.comesIn)) is what arrives, through \(channels.joined(separator: ", ")). Each one is a request in Intake.",
                col: 0, row: 0)
        } else {
            add("request", .data, "request", "needs answer 1", ghost: true, answer: 1, "Answer 1 is empty: the studio does not know what arrives yet.", col: 0, row: 0)
        }
        add("input_gate", .code, "input gate", "defaults", answer: nil,
            "House style: every request passes the input gate first (file type, size, encryption, hidden instructions, personal data). The defaults are kept; tune them in Intake.",
            col: 1, row: 0)
        wire("request", "input_gate")
        let intents = archetypes.flatMap(\.intents)
        // LAB-2737: the sub lists every intent the contract routes (not only the first).
        add("intent", .lm, "intent", intents.isEmpty ? "contract" : intents.map(Self.shortIntent).joined(separator: " · "), answer: answers.answered(2) ? 2 : 1,
            "From answers 1 and 2: the contract's intents decide which recipe takes the case (\(intents.joined(separator: ", "))); anything else is out of scope and refused.",
            type: "intent-recogniser", agent: "intent-refiner", col: 2, row: 0)
        wire("input_gate", "intent")

        // One recipe per answer pattern, each on its own row from column 3.
        var lastOfChain: [String] = []
        var row = 0.0
        // No answer named the decision: a ghost "decide" block stands in front of the guessed recipe.
        let decideGhost = !answers.answered(2) && archetypeGuessed
        var chainStart = 3.0
        if decideGhost {
            add("decide", .lm, "decide", "needs answer 2", ghost: true, answer: 2,
                "Answer 2 is empty: without what has to be decided the studio drew a document reader as a placeholder.", col: 3, row: 0)
            wire("intent", "decide")
            chainStart = 4
        }
        for (k, a) in archetypes.enumerated() {
            let chain = Self.chain(a, answers: answers, guessed: archetypeGuessed)
            for (i, c) in chain.enumerated() {
                // Three blocks: the third drops under the second (screen 00-4's "say why" under "guard"); a longer chain
                // (archetype 4) runs on along that lower row.
                let (col, r) = i < 2 ? (chainStart + Double(i), row) : (chainStart + Double(i - 1), row + 1)
                add(c.id, c.kind, c.label, c.sub, answer: c.answer, c.why, type: c.type, agent: c.agent, col: col, row: r, tag: c.tag)
                wire(i > 0 ? chain[i - 1].id : (decideGhost && k == 0 ? "decide" : "intent"), c.id)
            }
            lastOfChain.append(chain.last!.id)
            row += chain.count > 2 ? 2 : 1
        }

        // Locks under the intents (answer 5); with a second recipe they move one column left so the drop to it stays clear.
        let lockCol: Double = archetypes.count > 1 ? 1 : 2
        let perRow = Int(lockCol) + 1
        for (i, l) in locks.enumerated() {
            let restriction = l.kind == .restriction
            add("lock_" + l.slug.replacingOccurrences(of: "-", with: "_"), .gate, Self.short(l.says, 26), restriction ? "locked" : "data-class rule", answer: 5,
                restriction
                    ? "From answer 5: \(Self.quote(l.says)) becomes a restriction card in Intake: requests that match it always go to a person, never to a recipe."
                    : "From answer 5: \(Self.quote(l.says)) becomes a data-class rule: restricted inputs may only be read by code, and hosted models are refused on them.",
                col: lockCol - Double(i % perRow), row: 1 + Double(i / perRow))
            wire("intent", b.last!.id)
        }
        if locks.isEmpty {
            add("lock", .gate, "never", "needs answer 5", ghost: true, answer: 5,
                "Answer 5 is empty: the contract keeps only the floor (every case ends with a person). Add what must never happen to get locks.",
                col: lockCol, row: 1)
            wire("intent", "lock")
        }

        // The sign-off (answer 3) and the write (answer 4) after the recipes.
        let bottom = max(row, 1 + Double((max(locks.count, 1) + perRow - 1) / perRow))
        if let who = people.first {
            let others = people.dropFirst()
            add("signoff", .gate, who, signOffWhen.map { "signs off · \(Self.short($0, 24))" } ?? "signs off", answer: 3,
                "From answer 3: \(who) reviews every case in a review queue\(signOffWhen.map { " (\($0))" } ?? "") before anything is written. Every case ends with a person."
                    + (others.isEmpty ? "" : " \(others.joined(separator: ", ")) \(others.count == 1 ? "is" : "are") on the team as escalation."),
                col: 3, row: bottom)
        } else {
            add("signoff", .gate, "who signs off", "needs answer 3", ghost: true, answer: 3,
                "Answer 3 is empty: the review queue asks \"the owning reviewer\" until someone is named.", col: 3, row: bottom)
        }
        for l in lastOfChain { wire(l, "signoff") }
        if let label = writeLabel {
            add("write", .write, label, "outbox", answer: 4,
                "From answer 4: an approved case writes \(Self.quote(answers.written)) through the outbox, once (an idempotency key), never before the sign-off.",
                col: 4, row: bottom)
        } else {
            add("write", .write, "write", "needs answer 4", ghost: true, answer: 4, "Answer 4 is empty: nothing is written after the sign-off yet.", col: 4, row: bottom)
        }
        wire("signoff", "write")

        // The exam (answer 6): the first trial set.
        if answers.answered(6) {
            add("exam", .finish, "first trials", "drafts · ghost", answer: 6,
                "From answer 6: \(Self.quote(answers.knows)). Create project drafts the first trial set from the archetype's stand-in samples, marked as drafts (ghost) until you swap in your own cases and accept them.",
                col: 0, row: bottom)
        } else {
            add("exam", .finish, "exam", "needs answer 6", ghost: true, answer: 6,
                "Answer 6 is empty: without known-right cases the studio can't make an exam.", col: 0, row: bottom)
        }
        blocks = b; wires = w
        cards = makeCards()
    }

    struct ChainBlock { var id: String, kind: BlockKind, label: String, sub: String, answer: Int?, why: String, type: String?, agent: String?, tag: RunTag? }

    /// The archetype's blocks as the first draft shows them (the recipe's decisive steps; the full recipe is in the Factory).
    static func chain(_ a: NewSystemArchetype, answers: SixAnswers, guessed: Bool) -> [ChainBlock] {
        let from = guessed ? "House style (no answer named the decision)" : (answers.answered(2) ? "From answer 2" : "From answer 1")
        let said = answers.answered(2) ? quote(answers.decide) : quote(answers.comesIn)
        switch a {
        case .ruleChange:
            return [
                ChainBlock(id: "matter", kind: .small, label: "does it matter", sub: "small model", answer: 2,
                           why: "\(from): \(said) is a yes/no on pairs of text: the studio suggests a small trained model (Matcher) with a guard after it, not a language model.",
                           type: "matcher", agent: "matcher", tag: .mock),
                ChainBlock(id: "guard", kind: .code, label: "guard", sub: "numbers, duties", answer: nil,
                           why: "House style: a guard follows every small model. It checks numbers and duties and can only escalate, never silence.",
                           type: "guard", agent: "numbers-guard", tag: nil),
                ChainBlock(id: "say_why", kind: .lm, label: "say why", sub: "with citations", answer: 2,
                           why: "\(from): the decision is written up as a warrant. An interpreter writes words, never values, and every claim points at a verified citation.",
                           type: "interpreter", agent: "warrant-writer", tag: .mock),
            ]
        case .documents:
            return [
                ChainBlock(id: "read", kind: .lm, label: "read fields", sub: "cheap reader", answer: 2,
                           why: "\(from): \(said) means fields read out of a document: a cheap reader first, because most fields are easy.",
                           type: "reader", agent: "fast-reader", tag: .mock),
                ChainBlock(id: "prove", kind: .code, label: "prove fields", sub: "field check", answer: nil,
                           why: "House style: a reader must be followed by a field check. Each field is proved against its span and the customer's floors.",
                           type: "field-check", agent: "citation-prover", tag: nil),
                ChainBlock(id: "strong", kind: .lm, label: "strong reader", sub: "failed fields only", answer: 2,
                           why: "\(from): only the fields that fail their floor go to a stronger reader (the escalation ladder), per field, never per document.",
                           type: "escalation-reader", agent: "strong-reader", tag: .mock),
            ]
        case .playbookToHTML:
            return [
                ChainBlock(id: "intake_read", kind: .lm, label: "classify + extract", sub: "small model · task types", answer: 1,
                           why: "\(from): \(said) is a request to read: a cheap model labels it (classify) and pulls the facts (extract), each block saying its task type so the router can learn per step.",
                           type: "classifier", agent: "request-classifier", tag: .mock),
                ChainBlock(id: "plan", kind: .lm, label: "plan sections", sub: "from the playbook", answer: 2,
                           why: "\(from): the playbook that fits is picked by code, then a stronger model turns it into a section plan for this customer (task type plan, the hard step).",
                           type: "planner", agent: "section-planner", tag: .mock),
                ChainBlock(id: "questions", kind: .person, label: "ask what is missing", sub: "a person · LAB-2984", answer: 3,
                           why: "House style: missing facts and choices the playbook leaves open are asked of a person, never guessed. A review step stands in until human tools (LAB-2984) exist.",
                           type: nil, agent: nil, tag: nil),
                ChainBlock(id: "write_html", kind: .lm, label: "write → HTML", sub: "write-section · generate-html", answer: 4,
                           why: "From answer 4: \(quote(answers.written)) is written section by section, then assembled into HTML with the brand template.",
                           type: "writer", agent: "section-writer", tag: .mock),
                ChainBlock(id: "html_checks", kind: .code, label: "HTML checks", sub: "code, then critique", answer: nil,
                           why: "House style: code checks come first (valid HTML, required sections, prices only from the list, no placeholders, length); a rubric critique follows.",
                           type: "field-check", agent: "html-checks", tag: nil),
            ]
        case .lookup:
            return [
                ChainBlock(id: "lookup", kind: .code, label: "look it up", sub: "no model", answer: 2,
                           why: "\(from): \(said) can be answered exactly from the register, so it is code with no model at all.",
                           type: "lookup", agent: "register-lookup", tag: nil),
            ]
        }
    }

    func makeCards() -> [NewSystemCard] {
        var out: [NewSystemCard] = []
        let names = archetypes.map(\.title).joined(separator: " and ")
        if archetypeGuessed {
            out.append(NewSystemCard(answer: 2, title: "No decision named", text: "No answer pointed at a shape, so the studio drew \(names). Say what has to be decided to change it.", missing: false))
        } else {
            let n = answers.answered(2) ? 2 : 1
            var t = "The studio chose \(names)."
            if archetypes.contains(.ruleChange) { t += " \"Does it matter\" is a yes/no on pairs of text: a small trained model with a guard after it, not a language model." }
            if archetypes.contains(.documents) { t += " Fields come from a cheap reader; only failing fields climb to a stronger one." }
            if archetypes.contains(.lookup) { t += " A question the register answers needs no model at all." }
            if archetypes.contains(.playbookToHTML) {
                t += " An HTML proposal is written to a playbook: cheap models classify and extract, a stronger one plans and writes, code checks the HTML, and a person answers what is missing and signs off. Every model block says its task type."
            }
            out.append(NewSystemCard(answer: n, title: "FROM ANSWER \(n)", text: t, missing: false))
        }
        if let who = people.first {
            out.append(NewSystemCard(answer: 3, title: "FROM ANSWER 3", text: "\(people.joined(separator: ", ")) \(people.count == 1 ? "goes" : "go") into team.yaml; \(who) answers the review queue every case ends in.", missing: false))
        }
        if !locks.isEmpty {
            let r = locks.filter { $0.kind == .restriction }.count, d = locks.count - r
            var parts: [String] = []
            if r > 0 { parts.append("\(r == 1 ? "a" : "\(r)") restriction card\(r == 1 ? "" : "s") in Intake") }
            if d > 0 { parts.append("a data-class rule that refuses hosted models on restricted inputs") }
            out.append(NewSystemCard(answer: 5, title: "FROM ANSWER 5", text: "\(locks.count == 1 ? "One lock" : "\(Self.word(locks.count).capitalized) locks") added: " + parts.joined(separator: " and ") + ".", missing: false))
        }
        if answers.answered(6) {
            out.append(NewSystemCard(answer: 6, title: "FROM ANSWER 6", text: "The first trial set is drafted from the stand-in samples and marked as drafts"
                                     + (wantedCases.map { "; add your \($0) known-right cases in Trials" } ?? "") + ".", missing: false))
        }
        for n in missing where n != 2 || !archetypeGuessed {
            let text: String
            switch n {
            case 1: text = "Without what arrives, the request block is a placeholder. You can still create the project."
            case 2: text = "Without what has to be decided, the studio guessed the shape from answer 1."
            case 3: text = "Nobody is named: the review queue asks \"the owning reviewer\". You can still create the project and name them in team.yaml."
            case 4: text = "Nothing is written yet: the case ends in the review queue. You can still create the project."
            case 5: text = "No locks beyond the floor (every case ends with a person). You can still create the project and add them in Intake."
            default: text = "Without known-right cases the studio can't make an exam. You can still create the project and add them in Evals."
            }
            out.append(NewSystemCard(answer: n, title: "Answer \(n) is empty", text: text, missing: true))
        }
        return out
    }

    static func word(_ n: Int) -> String { ["zero", "one", "two", "three", "four", "five", "six"].indices.contains(n) ? ["zero", "one", "two", "three", "four", "five", "six"][n] : "\(n)" }
    static func quote(_ s: String) -> String { "\u{201C}" + short(s.trimmingCharacters(in: .whitespacesAndNewlines), 90) + "\u{201D}" }
    static func shortIntent(_ s: String) -> String { s.replacingOccurrences(of: "_assess", with: "").replacingOccurrences(of: "_process", with: "") }
}

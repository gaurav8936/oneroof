import Foundation

// LAB-2453 · Intake › Design a contract: write a system's intake contract in One Roof (its use cases and intents, the
// keywords and examples that recognise each, what is restricted), check it, try every example against the same rules
// the runtime uses, and export the registry files a system reads (`use_cases.json`, `intents.json`).

public struct ContractUseCase: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var description: String
    /// The recipe that handles it; nil for a restricted use case (a person handles it, or it is refused).
    public var recipe: String?
    public var channels: [String]
    public var restricted: Bool

    public init(id: String, title: String, description: String = "", recipe: String? = nil, channels: [String] = ["rest"], restricted: Bool = false) {
        self.id = id; self.title = title; self.description = description; self.recipe = recipe; self.channels = channels; self.restricted = restricted
    }
}

public struct ContractIntent: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var useCase: String
    public var description: String
    /// low · medium · high
    public var risk: String
    /// route · person · refuse
    public var decision: String
    /// Lower-case substrings; a phrase weighs more than a word.
    public var keywords: [String]
    /// Messages that must be recognised as this intent (they become the first golden items).
    public var examples: [String]

    public init(id: String, useCase: String, description: String = "", risk: String = "medium", decision: String = "route",
                keywords: [String] = [], examples: [String] = []) {
        self.id = id; self.useCase = useCase; self.description = description; self.risk = risk; self.decision = decision
        self.keywords = keywords; self.examples = examples
    }

    enum CodingKeys: String, CodingKey { case id, useCase = "use_case", description, risk, decision, keywords, examples }
}

public struct IntakeContract: Codable, Equatable, Sendable {
    public var system: String
    /// An intent counts when its score reaches this.
    public var threshold: Double
    public var useCases: [ContractUseCase]
    public var intents: [ContractIntent]

    public init(system: String, threshold: Double = 0.85, useCases: [ContractUseCase] = [], intents: [ContractIntent] = []) {
        self.system = system; self.threshold = threshold; self.useCases = useCases; self.intents = intents
    }

    enum CodingKeys: String, CodingKey { case system, threshold, useCases = "use_cases", intents }

    /// A starting contract: one routable use case, one restricted, and the out-of-scope intent every system needs.
    public static func starter(system: String) -> IntakeContract {
        IntakeContract(system: system, useCases: [
            ContractUseCase(id: "main", title: "What the system is for", description: "Describe the requests it handles.", recipe: "maker-checker", channels: ["rest", "upload"]),
            ContractUseCase(id: "restricted", title: "Restricted: a person handles it", description: "Requests no agent may act on.", channels: ["rest", "mailbox"], restricted: true),
        ], intents: [
            ContractIntent(id: "main_request", useCase: "main", description: "The main request.", keywords: ["please review", "review", "attached", "document"],
                           examples: ["Please review the attached contract.", "Can you review this document for us?"]),
            ContractIntent(id: "payment_change", useCase: "restricted", description: "Change where money goes.", risk: "high", decision: "person",
                           keywords: ["bank account", "payment details", "remittance"],
                           examples: ["Please change our bank account for payments.", "Update the remittance details to the new account."]),
            ContractIntent(id: "out_of_scope", useCase: "restricted", description: "Anything else.", risk: "low", decision: "refuse",
                           keywords: ["weather", "joke", "recipe for"], examples: ["What's the weather tomorrow?", "Tell me a joke."]),
        ])
    }

    /// What is wrong with it, in plain words; empty = it can be exported.
    public var problems: [String] {
        var out: [String] = []
        func dupes(_ ids: [String]) -> [String] { Dictionary(grouping: ids, by: { $0 }).filter { $0.value.count > 1 }.keys.sorted() }
        let validId: (String) -> Bool = { !$0.isEmpty && $0.allSatisfy { $0.isLowercase || $0.isNumber || $0 == "_" || $0 == "-" } }
        for d in dupes(useCases.map(\.id)) { out.append("two use cases are called \(d)") }
        for d in dupes(intents.map(\.id)) { out.append("two intents are called \(d)") }
        for u in useCases where !validId(u.id) { out.append("use case id \"\(u.id)\": lower-case letters, digits, _ and -") }
        for i in intents where !validId(i.id) { out.append("intent id \"\(i.id)\": lower-case letters, digits, _ and -") }
        let ucIds = Set(useCases.map(\.id))
        for i in intents where !ucIds.contains(i.useCase) { out.append("intent \(i.id) names a use case that does not exist (\(i.useCase))") }
        for i in intents where !["route", "person", "refuse"].contains(i.decision) { out.append("intent \(i.id): decision must be route, person or refuse") }
        for i in intents where !["low", "medium", "high"].contains(i.risk) { out.append("intent \(i.id): risk must be low, medium or high") }
        for u in useCases where !u.restricted && (u.recipe ?? "").isEmpty { out.append("use case \(u.id) is routable but names no recipe") }
        for u in useCases where u.channels.isEmpty || !u.channels.allSatisfy(IntakeRequest.channels.contains) {
            out.append("use case \(u.id): channels must be some of \(IntakeRequest.channels.joined(separator: ", "))")
        }
        for i in intents {
            let restrictedUC = useCases.first { $0.id == i.useCase }?.restricted == true
            if restrictedUC && i.decision == "route" { out.append("intent \(i.id) routes, but its use case is restricted (use person or refuse)") }
            if i.risk == "high" && i.decision == "route" { out.append("intent \(i.id) is high risk and routes to agents; high-risk intents go to a person") }
            if i.keywords.isEmpty { out.append("intent \(i.id) has no keywords") }
            if i.examples.count < 2 { out.append("intent \(i.id) needs at least 2 examples") }
        }
        if !intents.contains(where: { $0.id == "out_of_scope" }) { out.append("no out_of_scope intent: every system needs a real 'none of these'") }
        if !(0.3...0.99).contains(threshold) { out.append("threshold must be between 0.3 and 0.99") }
        return out
    }

    // MARK: The rules classifier (the same scoring the runtime uses for its keyword rules)

    /// Each keyword hit adds evidence: a phrase (or a long word) weighs 0.6, a word 0.45; hits combine as 1 − Π(1 − w).
    public static func weight(_ keyword: String) -> Double {
        let k = keyword.trimmingCharacters(in: .whitespaces)
        return k.contains(" ") || k.count > 9 ? 0.6 : 0.45
    }

    public func scores(_ text: String) -> [(intent: String, score: Double)] {
        let t = " " + text.lowercased() + " "
        return intents.compactMap { i in
            let hits = i.keywords.filter { k in
                let kw = k.lowercased().trimmingCharacters(in: .whitespaces)
                guard !kw.isEmpty, let r = t.range(of: kw) else { return false }
                let before = t[t.index(before: r.lowerBound)]
                return !(before.isLetter || before.isNumber)
            }
            guard !hits.isEmpty else { return nil }
            let p = hits.reduce(1.0) { $0 * (1 - Self.weight($1)) }
            return (i.id, 1 - p)
        }.sorted { $0.score > $1.score }
    }

    /// Present intents (score ≥ threshold), else the best one when nothing reaches it.
    public func classify(_ text: String) -> (present: [String], best: String?) {
        let s = scores(text)
        return (s.filter { $0.score >= threshold - 1e-9 }.map(\.intent), s.first?.intent)
    }

    public struct ExampleResult: Equatable, Sendable {
        public var intent: String
        public var example: String
        public var got: [String]
        public var best: String?
        /// Recognised: the intent is present, or (below the threshold) it is the best match.
        public var ok: Bool
        public var confident: Bool
    }

    /// Every example through the rules: recognised confidently, recognised only as the best guess, or missed.
    public func tryExamples() -> [ExampleResult] {
        intents.flatMap { i in
            i.examples.map { e in
                let c = classify(e)
                let confident = c.present.contains(i.id)
                return ExampleResult(intent: i.id, example: e, got: c.present, best: c.best, ok: confident || (c.present.isEmpty && c.best == i.id), confident: confident)
            }
        }
    }

    // MARK: Import and export

    /// From a running system's `/intake/use-cases` and `/intake/intents`.
    public static func from(system: String, useCases: JSONValue, intents: JSONValue) -> IntakeContract {
        func str(_ v: JSONValue?, _ k: String) -> String { v?[k]?.string ?? "" }
        func list(_ v: JSONValue?, _ k: String) -> [String] { v?[k]?.array.compactMap(\.string) ?? [] }
        var ucs: [ContractUseCase] = []
        for u in useCases["use_cases"]?.array ?? [] {
            let recipe: String? = u["recipe"]?.string
            let restricted: Bool = u["restricted"]?.bool ?? (recipe == nil)
            ucs.append(ContractUseCase(id: str(u, "id"), title: str(u, "title"), description: str(u, "description"),
                                       recipe: recipe, channels: list(u, "channels"), restricted: restricted))
        }
        var ins: [ContractIntent] = []
        for i in intents["intents"]?.array ?? [] {
            let fallback: String = i["restricted"]?.bool == true ? "person" : "route"
            let decision: String = i["decision"]?.string ?? i["restriction"]?.string ?? fallback
            let risk: String = i["risk"]?.string ?? "medium"
            ins.append(ContractIntent(id: str(i, "id"), useCase: str(i, "use_case"), description: str(i, "description"), risk: risk,
                                      decision: decision, keywords: list(i, "keywords"), examples: list(i, "examples")))
        }
        return IntakeContract(system: system, threshold: intents["threshold"]?.double ?? 0.85, useCases: ucs, intents: ins)
    }

    /// The two registry files a system reads, in the runtime's own shape.
    public func registry() -> (useCases: JSONValue, intents: JSONValue) {
        let slug = system.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }.reduce("") { $0 + String($1) }
        let uc: JSONValue = .object([
            "schema": .string("\(slug)-use-cases-v1"),
            "note": .string("Written by One Roof › Intake › Design a contract."),
            "use_cases": .array(useCases.map { u in
                .object(["id": .string(u.id), "title": .string(u.title), "description": .string(u.description),
                         "recipe": u.recipe.map(JSONValue.string) ?? .null, "channels": .array(u.channels.map(JSONValue.string)),
                         "restricted": .bool(u.restricted),
                         "intents": .array(intents.filter { $0.useCase == u.id }.map { .string($0.id) })])
            })])
        let it: JSONValue = .object([
            "schema": .string("\(slug)-intents-v1"),
            "note": .string("Written by One Roof › Intake › Design a contract. Keywords feed the rules classifier; examples seed the golden set."),
            "threshold": .number(threshold),
            "intents": .array(intents.map { i in
                .object(["id": .string(i.id), "use_case": .string(i.useCase), "description": .string(i.description), "risk": .string(i.risk),
                         "decision": .string(i.decision), "restricted": .bool(i.decision != "route"),
                         "keywords": .array(i.keywords.map(JSONValue.string)), "examples": .array(i.examples.map(JSONValue.string))])
            })])
        return (uc, it)
    }

    /// Write `use_cases.json`, `intents.json` and the contract itself into `dir`.
    public func export(to dir: String) throws -> [String] {
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let r = registry()
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]
        let files = [("use_cases.json", r.useCases.pretty), ("intents.json", r.intents.pretty),
                     ("intake-contract.json", String(decoding: try e.encode(self), as: UTF8.self))]
        for (name, text) in files { try text.write(toFile: "\(dir)/\(name)", atomically: true, encoding: .utf8) }
        return files.map { "\(dir)/\($0.0)" }
    }

    public var json: String {
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return (try? e.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    public static func parse(_ text: String) -> Result<IntakeContract, StudioError> {
        do { return .success(try JSONDecoder().decode(IntakeContract.self, from: Data(text.utf8))) }
        catch { return .failure(StudioError(status: 0, message: "not a contract: \(error.localizedDescription)")) }
    }
}

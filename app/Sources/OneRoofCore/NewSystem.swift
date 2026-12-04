import Foundation

// 2.0.16 · E8 · New system (design reference § 8.9): a short questionnaire drafts the first system project. It starts
// from the reference's archetype parts (Documents: extract → prove → apply rules → route; Rule change: compare →
// interpret → decide), keeps only the archetypes chosen, writes the customer's words into system.yaml, the "never"
// answers into restrictions, the data class into the controls, empties the golden sets (they are yours to fill), and
// keeps the reference's synthetic samples as stand-ins until real ones are added. A builder crew can fill the drafts;
// the person reviews them as a diff.

public struct NewSystemAnswers: Equatable, Sendable {
    public enum Archetype: String, CaseIterable, Sendable {
        case documents, ruleChange = "rule-change"
        public var title: String { self == .documents ? "Documents" : "Rule change" }
        /// The reference recipes that make up the archetype.
        public var recipes: [String] { self == .documents ? ["document-to-record"] : ["docket-change-to-action", "obligation-lookup"] }
    }

    public var name: String
    public var customer: String
    public var regulators: [String]
    public var arrives: String
    public var channels: [String]
    public var archetypes: Set<Archetype>
    public var never: [String]
    public var dataClass: String
    public var reviewers: [String]

    public init(name: String, customer: String, regulators: [String] = [], arrives: String = "", channels: [String] = ["rest"],
                archetypes: Set<Archetype> = [.documents], never: [String] = [], dataClass: String = "confidential", reviewers: [String] = []) {
        self.name = name; self.customer = customer; self.regulators = regulators; self.arrives = arrives; self.channels = channels
        self.archetypes = archetypes; self.never = never; self.dataClass = dataClass; self.reviewers = reviewers
    }

    /// What must be answered before a draft can be written, in plain words.
    public var problems: [String] {
        var out: [String] = []
        if name.trimmingCharacters(in: .whitespaces).isEmpty { out.append("the system needs a name") }
        if customer.trimmingCharacters(in: .whitespaces).isEmpty { out.append("who is the customer?") }
        if channels.isEmpty || !channels.allSatisfy(IntakeRequest.channels.contains) { out.append("pick at least one channel: \(IntakeRequest.channels.joined(separator: ", "))") }
        if !["public", "synthetic", "confidential", "restricted"].contains(dataClass) { out.append("data class must be public, synthetic, confidential or restricted") }
        return out
    }
}

public enum NewSystem {
    /// Write the draft project to `dst` from the reference at `reference`; returns the project's path.
    @discardableResult
    public static func draft(_ a: NewSystemAnswers, reference: String, to dst: String) throws -> String {
        guard a.problems.isEmpty else { throw StudioError(status: 0, message: a.problems.joined(separator: "; ")) }
        let p = try SystemProjectChecks.copyProject(from: reference, to: dst, name: a.name)
        let fm = FileManager.default
        func path(_ rel: String) -> String { (p as NSString).appendingPathComponent(rel) }
        func readObj(_ rel: String) -> [String: Any] {
            (try? JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: path(rel))))) as? [String: Any] ?? [:]
        }
        func write(_ rel: String, _ obj: Any) throws {
            let d = try JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys])
            try d.write(to: URL(fileURLWithPath: path(rel)))
        }

        // system.yaml: the customer's own words.
        var sys = readObj("system.yaml")
        sys["customer"] = a.customer
        sys["regulators"] = a.regulators
        sys["archetypes"] = NewSystemAnswers.Archetype.allCases.filter(a.archetypes.contains).map(\.rawValue)
        sys["data_classes"] = Array(Set([a.dataClass, "synthetic"])).sorted()
        sys["purpose"] = a.arrives.isEmpty ? "Drafted by New system: describe what the system is for." : a.arrives
        sys["reviewers"] = a.reviewers
        sys["drafted_by"] = "New system questionnaire"
        sys.removeValue(forKey: "snapshot_of"); sys.removeValue(forKey: "taken_for"); sys.removeValue(forKey: "exported")
        try write("system.yaml", sys)

        // Recipes: keep only the chosen archetypes.
        let keep = Set(a.archetypes.flatMap(\.recipes))
        for f in (try? fm.contentsOfDirectory(atPath: path("recipes"))) ?? [] {
            let id = (f as NSString).deletingPathExtension
            if !keep.contains(id) { try? fm.removeItem(atPath: path("recipes/" + f)) }
        }

        // Use cases: those whose recipe was kept, plus every restricted one (a person handles it); channels answered.
        var uc = readObj("intake/use_cases.json")
        let kept = ((uc["use_cases"] as? [[String: Any]]) ?? []).filter { u in
            let r = u["recipe"] as? String
            return r == nil || keep.contains(r!) || (u["restricted"] as? Bool) == true
        }.map { u -> [String: Any] in var v = u; v["channels"] = a.channels; return v }
        uc["use_cases"] = kept
        try write("intake/use_cases.json", uc)
        let keptIds = Set(kept.compactMap { $0["id"] as? String })

        // Intents of dropped use cases go too (out_of_scope always stays).
        var ints = readObj("intake/intents.json")
        if let list = ints["intents"] as? [[String: Any]] {
            ints["intents"] = list.filter { i in (i["id"] as? String) == "out_of_scope" || keptIds.contains((i["use_case"] as? String) ?? "") }
            try write("intake/intents.json", ints)
        }

        // Restrictions: the reference's floor (every case ends with a person) plus each "never" answer.
        var res = readObj("intake/restrictions.yaml")
        var rules = ((res["restrictions"] as? [[String: Any]]) ?? []).filter { ($0["id"] as? String) == "every-case-ends-with-a-person" }
        for n in a.never where !n.trimmingCharacters(in: .whitespaces).isEmpty {
            rules.append(["id": "never-" + SystemProjectChecks.slug(n), "says": n, "intents": [String](), "decision": "person",
                          "reason": "the owner's answer to \"what must the system never do?\"; map it to intents in The contract"])
        }
        res["restrictions"] = rules
        try write("intake/restrictions.yaml", res)

        // Controls: the answered data class for every kept use case (restricted ones stay restricted).
        var ctl = readObj("intake/controls.defaults.yaml")
        var classes = (ctl["data_classes"] as? [String: String]) ?? [:]
        classes = classes.filter { keptIds.contains($0.key) }
        for u in kept { if let id = u["id"] as? String, classes[id] != "restricted" { classes[id] = a.dataClass } }
        ctl["data_classes"] = classes
        if var on = ctl["use_cases"] as? [String: Bool] { on = on.filter { keptIds.contains($0.key) }; ctl["use_cases"] = on }
        try write("intake/controls.defaults.yaml", ctl)

        // Golden sets: empty, yours to fill (the contract's examples become the first intake items).
        for f in (try? fm.contentsOfDirectory(atPath: path("evals/items"))) ?? [] where f.hasSuffix(".jsonl") {
            try "".write(toFile: path("evals/items/" + f), atomically: true, encoding: .utf8)
        }
        // The reference's conformance fixtures belong to the reference.
        try? fm.removeItem(atPath: path("conformance"))
        try? fm.removeItem(atPath: path("REFERENCE.md"))
        return p
    }
}

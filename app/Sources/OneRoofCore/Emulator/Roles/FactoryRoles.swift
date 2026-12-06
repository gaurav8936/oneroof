import Foundation

// LAB-2495 · E1 · The Factory's code parts beyond alignment (Alignment.swift), run for real in the emulator: the
// register the mapper and routers read, the citation verifier and the document rules (floors only tighten).

/// The customer's register (obligations, reviewers, projects) and the lookups the mapper and routers use.
public struct Register: Sendable {
    public var obligations: [JSONValue]
    public var reviewers: [JSONValue]
    public var rules: [JSONValue]
    public var floors: JSONValue
    /// LAB-2761: the team (`team.yaml`), so a reviewer the register cannot give is never invented: the lookup falls back
    /// to a real person on the team who is still on the register.
    public var team: TeamRegistry?

    public init(project: SystemProject) {
        obligations = project.register("obligations")?.array ?? []
        reviewers = project.register("reviewers")?.array ?? []
        let r = project.register("rules")
        rules = r?["rules"]?.array ?? r?.array ?? []
        // LAB-2816 · The format puts floors beside the rules (`rules.json`: {rules, floors}), but `register("rules")`
        // returns the inner list, so floors there were ignored. Read the whole file; with `floors.json` too, each
        // document type takes the stricter of the two (floors only tighten).
        let whole = project.files["data/register/rules.json"] ?? project.files["data/register/rules.yaml"]
        floors = Self.stricter(whole?["floors"], project.register("floors"))
        team = project.files[TeamRegistry.file].flatMap { try? TeamRegistry.parse($0) }
    }

    /// Two floor maps (`{doc_type: floor}`) as one: every key of either, the higher floor where both name it.
    static func stricter(_ a: JSONValue?, _ b: JSONValue?) -> JSONValue {
        var out = b?.object ?? [:]
        for (k, v) in a?.object ?? [:] {
            if let x = v.double, let y = out[k]?.double { out[k] = .number(max(x, y)) } else { out[k] = v }
        }
        return .object(out)
    }

    /// The confidence floor a key field of this document type must reach: its own, else `default`, else 0.85.
    public func floor(for docType: String?) -> Double {
        floors[docType ?? ""]?.double ?? floors["default"]?.double ?? 0.85
    }

    public func reviewer(_ id: String?) -> JSONValue {
        if let id, let r = reviewers.first(where: { $0["id"]?.string == id || $0["queue_slug"]?.string == id || $0["name"]?.string == id }) { return r }
        return root ?? fallback(wanted: id)
    }

    public func reviewer(forCategory c: String?) -> JSONValue {
        if let c, let r = reviewers.first(where: { $0["covers_categories"]?.strings.contains(c) == true }) { return r }
        return root ?? fallback(wanted: nil)
    }

    /// The register's root reviewer (covers every category, `*`), when it holds one.
    var root: JSONValue? { reviewers.first { $0["covers_categories"]?.strings.contains("*") == true } }

    /// LAB-2761 (T6 F-03) · No root on the register (a fault hid it, or the register lost it): never a made-up reviewer
    /// in a queue nobody holds. A real person stands in, in this order, each one still on the register:
    ///   1. someone else in the root's own role card (team.yaml);
    ///   2. up the root's escalation chain (`escalates_to`, followed until someone is on the register);
    ///   3. the owning-reviewer role card (the card a review gate's `asks: the owning reviewer` names), in card order;
    ///   4. with no team: the register's first escalation reviewer, else its first reviewer.
    /// The row carries `fallback_reason`, which the case's review reason says. A project with no people at all (no team,
    /// no reviewers) still gets the generic `review` queue: there is nobody to name (C8 asks for a Who on every gate).
    func fallback(wanted: String?) -> JSONValue {
        func row(_ id: String) -> JSONValue? { reviewers.first { $0["id"]?.string == id } }
        let gone = wanted.map { "\($0) is not on the register and the root reviewer is missing" } ?? "the root reviewer is missing from the register"
        func standIn(_ r: JSONValue, _ how: String) -> JSONValue {
            r.setting(["fallback_reason": .string("\(gone): \(r["name"]?.string ?? r["id"]?.string ?? "a reviewer") (\(r["id"]?.string ?? "?")) stands in, \(how)")])
        }
        if let team {
            let roots = team.people.filter { p in
                p.covers["categories"]?.contains("*") == true || p.role.flatMap(team.role)?.registerRole == "root_router"
            }
            for r in roots {
                for card in team.roles where card.people.contains(r.id) && (card.registerRole == "root_router" || card.id == r.role) {
                    for pid in card.people where pid != r.id { if let x = row(pid) { return standIn(x, "from the root's role card \(card.id)") } }
                }
            }
            for r in roots {
                var next = r.escalatesTo, seen: Set<String> = [r.id]
                while let n = next, seen.insert(n).inserted {
                    if let x = row(n) { return standIn(x, "up the chain: \(r.id) escalates to \(n)") }
                    next = team.person(n)?.escalatesTo
                }
            }
            if case .role(let card)? = team.resolve("the owning reviewer") {
                for pid in card.people { if let x = row(pid) { return standIn(x, "from the role card \(card.id)") } }
            }
        }
        if let x = reviewers.first(where: { $0["role"]?.string == "escalation" }) ?? reviewers.first { return standIn(x, "the register's first escalation reviewer") }
        return .object(["id": .string(wanted ?? "root"), "name": .string(wanted ?? "the reviewer"), "queue_slug": .string(wanted ?? "review")])
    }

    static func norm(_ s: String) -> String { s.uppercased().replacingOccurrences(of: "_", with: "-").replacingOccurrences(of: " ", with: "") }

    public static func docketMatches(_ source: String, _ ref: String) -> Bool {
        guard !source.isEmpty else { return false }
        let a = norm(source), b = norm(ref)
        return b.hasPrefix(a) || b.contains(a)
    }
}

/// The citation verifier: a citation holds when its span hash is well formed and its quoted text (normalised, first
/// 120 characters) is found in the version it cites.
public enum CitationVerifier {
    static let hex64 = try! NSRegularExpression(pattern: "^[0-9a-f]{64}$")

    public static func verify(_ c: JSONValue, old: String?, new: String?) -> Bool {
        let h = c["span_hash"]?.string ?? ""
        guard hex64.firstMatch(in: h, range: NSRange(h.startIndex..., in: h)) != nil else { return false }
        guard let q = c["quoted_text"]?.string, !q.isEmpty else { return true }
        let src = c["version"]?.string == "old" ? old : new
        guard let src else { return true }
        let nq = q.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        let ns = src.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        return ns.contains(String(nq.prefix(120)))
    }
}

/// Document rules: the customer's floors only tighten the reader's, plus rules per document type.
public enum DocumentRules {
    public static func apply(fields: [JSONValue], docType: String?, register: Register, control: JSONValue, now: Date = Date())
        -> (results: [JSONValue], review: [JSONValue], floor: Double) {
        let floor = register.floor(for: docType)
        var by: [String: JSONValue] = [:]
        for f in fields { if let n = f["name"]?.string { by[n] = f } }
        var review: [JSONValue] = [], results: [JSONValue] = []
        for f in fields {
            let key = f["key"]?.bool == true
            let fl = max(f["floor"]?.double ?? 0, key ? floor : 0)
            var reasons = f["reasons"]?.strings ?? []
            if f["needs_review"]?.bool == true && reasons.isEmpty { reasons = ["the reader flagged the field"] }
            let conf = f["confidence"]?.double ?? 0
            if key, f["value"] != nil, f["value"] != .null, conf < fl { reasons.append(String(format: "confidence %.2f < floor %.2f", conf, fl)) }
            if !reasons.isEmpty {
                review.append(.object(["field": f["name"] ?? .null, "value": f["value"] ?? .null, "reasons": .array(reasons.map { .string($0) }),
                                       "reviewer": f["reviewer"] ?? .null, "citation": f["span"] ?? .null]))
            }
        }
        let limit = control["approval_limits"]?["invoice_usd"]?.double ?? 25000
        for rule in register.rules where rule["doc_type"]?.string == docType {
            let fname = rule["field"]?.string ?? ""
            let val = by[fname]?["value"]
            var ok = true, detail = "ok"
            if let exp = rule["expect"] {
                ok = val == exp
                detail = "\(fname) = \(val?.text ?? "null") (expected \(exp.text))"
            } else if let maxAge = rule["max_age_days"]?.double {
                let d = val?.string.flatMap { s -> Date? in let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.timeZone = TimeZone(identifier: "UTC"); return f.date(from: String(s.prefix(10))) }
                let age = d.map { Int(now.timeIntervalSince($0) / 86_400) }
                ok = age.map { Double($0) <= maxAge } ?? false
                detail = "\(fname) \(val?.string ?? "?") is \(age.map(String.init) ?? "?") days old (max \(Int(maxAge)))"
            } else if let maxV = rule["max_value"]?.double {
                let v = val?.double ?? val?.string.flatMap { Double($0.replacingOccurrences(of: ",", with: "")) }
                let lim = min(maxV, limit)
                ok = v.map { $0 <= lim } ?? false
                detail = "\(fname) \(val?.text ?? "?") vs approval limit \(Int(lim))"
            } else if let fl = rule["floor"]?.double {
                let conf = by[fname]?["confidence"]?.double ?? 0
                ok = conf >= fl
                detail = String(format: "%@ confidence %.2f vs floor %.2f", fname, conf, fl)
            }
            results.append(.object(["rule": rule["id"] ?? .null, "ok": .bool(ok), "detail": .string(detail), "reviewer": rule["reviewer"] ?? .null]))
            if !ok {
                let rv = register.reviewer(rule["reviewer"]?.string)
                review.append(.object(["field": .string(fname), "value": val ?? .null,
                                       "reasons": .array([.string("\(rule["id"]?.string ?? "rule"): \(rule["detail"]?.string ?? "")")]),
                                       "reviewer": rv["queue_slug"] ?? .null, "citation": by[fname]?["span"] ?? .null]))
            }
        }
        return (results, review, floor)
    }
}

import Foundation

// LAB-2605 · V2 F2 · The team registry (`team.yaml` at a project's root): people, the role cards they sit in, and each
// card's approval limits. Gates and person blocks name a role card (or a person) in their Who slot; check C8 resolves
// them here, and C16 keeps every card's approval limit inside the customer's controls.
//
// Acme 2015's reviewers were migrated from `data/register/reviewers.json`, which the engine still reads (H0 scenarios
// and the reviewer router route by it). `reviewersRegister` rebuilds that register from the team exactly, so the team is
// the source and the register a view of it (TeamRegistryTests holds them equal).
//
//     {"team": "acme-2015", "format": 1,
//      "roles": [{"id": "field-owner", "name": "Field owner", "aliases": [], "people": ["rev-acme-ap"],
//                 "register_role": "field_owner", "approval_limits": {"invoice_usd": 25000}}],
//      "people": [{"id": "rev-acme-ap", "name": "AP lead", "role": "field-owner", "queue": "ap", "escalates_to": "…",
//                  "covers": {"categories": [], "doc_types": [], "reasons": []}}]}

public struct TeamPerson: Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    /// The role card this person sits in first (their register role).
    public var role: String?
    public var queue: String?
    public var escalatesTo: String?
    public var covers: [String: [String]]
    public init(id: String, name: String, role: String? = nil, queue: String? = nil, escalatesTo: String? = nil, covers: [String: [String]] = [:]) {
        self.id = id; self.name = name; self.role = role; self.queue = queue; self.escalatesTo = escalatesTo; self.covers = covers
    }
}

public struct RoleCard: Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    /// Other ways a file names it (a gate's `asks: the owning reviewer`).
    public var aliases: [String]
    public var says: String?
    public var people: [String]
    /// The reviewers register's `role` for its people (`field_owner`).
    public var registerRole: String?
    /// The most a person in this card may approve, per kind (`invoice_usd`).
    public var approvalLimits: [String: Double]
    public init(id: String, name: String, aliases: [String] = [], says: String? = nil, people: [String] = [], registerRole: String? = nil,
                approvalLimits: [String: Double] = [:]) {
        self.id = id; self.name = name; self.aliases = aliases; self.says = says; self.people = people; self.registerRole = registerRole
        self.approvalLimits = approvalLimits
    }
}

public struct TeamRegistry: Equatable, Sendable {
    public static let file = "team.yaml"
    public static let formatVersion = 1
    public var team: String
    public var roles: [RoleCard]
    public var people: [TeamPerson]

    public init(team: String, roles: [RoleCard] = [], people: [TeamPerson] = []) { self.team = team; self.roles = roles; self.people = people }

    public struct ParseError: Error, Equatable, LocalizedError {
        public var message: String
        public var errorDescription: String? { message }
    }

    public static func parse(_ v: JSONValue) throws -> TeamRegistry {
        guard case .object = v else { throw ParseError(message: "team.yaml is a map of keys") }
        if let f = v["format"]?.double, Int(f) > formatVersion { throw ParseError(message: "team.yaml format \(Int(f)) is newer than this One Roof reads") }
        let roles = (v["roles"]?.array ?? []).compactMap { r -> RoleCard? in
            guard let id = r["id"]?.string else { return nil }
            var limits: [String: Double] = [:]
            for (k, x) in r["approval_limits"]?.object ?? [:] { if case .number(let n) = x { limits[k] = n } }
            return RoleCard(id: id, name: r["name"]?.string ?? id, aliases: r["aliases"]?.array.compactMap(\.string) ?? [], says: r["says"]?.string,
                            people: r["people"]?.array.compactMap(\.string) ?? [], registerRole: r["register_role"]?.string, approvalLimits: limits)
        }
        let people = (v["people"]?.array ?? []).compactMap { p -> TeamPerson? in
            guard let id = p["id"]?.string else { return nil }
            var covers: [String: [String]] = [:]
            for (k, x) in p["covers"]?.object ?? [:] { covers[k] = x.array.compactMap(\.string) }
            return TeamPerson(id: id, name: p["name"]?.string ?? id, role: p["role"]?.string, queue: p["queue"]?.string,
                              escalatesTo: p["escalates_to"]?.string, covers: covers)
        }
        return TeamRegistry(team: v["team"]?.string ?? "", roles: roles, people: people)
    }

    /// The project's team, or nil when it has none (or it cannot be read; `problems` then says why on the CLI).
    public static func load(project: String) -> TeamRegistry? {
        SystemProjectChecks.read(project, file).flatMap { try? parse($0) }
    }

    public func role(_ id: String) -> RoleCard? { roles.first { $0.id == id } }
    public func person(_ id: String) -> TeamPerson? { people.first { $0.id == id } }

    public enum Who: Equatable, Sendable { case role(RoleCard), person(TeamPerson) }

    /// What a gate's Who names: a role card or person by id, name or alias (case and spacing ignored).
    public func resolve(_ who: String) -> Who? {
        let k = Self.key(who)
        guard !k.isEmpty else { return nil }
        if let r = roles.first(where: { Self.key($0.id) == k || Self.key($0.name) == k || $0.aliases.contains { Self.key($0) == k } }) { return .role(r) }
        if let p = people.first(where: { Self.key($0.id) == k || Self.key($0.name) == k }) { return .person(p) }
        return nil
    }

    static func key(_ s: String) -> String {
        s.lowercased().split { !($0.isLetter || $0.isNumber) }.joined(separator: " ")
    }

    /// What is wrong with the registry itself: cards naming people who do not exist, people in no card, escalations
    /// to nobody.
    public var problems: [String] {
        var out: [String] = []
        let ids = Set(people.map(\.id))
        for d in Set(people.map(\.id)) where people.filter({ $0.id == d }).count > 1 { out.append("two people share the id \(d)") }
        for d in Set(roles.map(\.id)) where roles.filter({ $0.id == d }).count > 1 { out.append("two role cards share the id \(d)") }
        for r in roles {
            for p in r.people where !ids.contains(p) { out.append("role card \(r.id) names \(p), who is not on the team") }
            if r.people.isEmpty { out.append("role card \(r.id) has nobody in it") }
        }
        for p in people {
            if !roles.contains(where: { $0.people.contains(p.id) }) { out.append("\(p.id) sits in no role card") }
            if let e = p.escalatesTo, !ids.contains(e) { out.append("\(p.id) escalates to \(e), who is not on the team") }
            if let r = p.role, role(r) == nil { out.append("\(p.id)'s role \(r) is not a role card") }
        }
        return out.sorted()
    }

    /// The reviewers register (`data/register/reviewers.json`'s `reviewers`) rebuilt from the team: one row per person,
    /// in order, with the register's own field names.
    public var reviewersRegister: [JSONValue] {
        people.map { p in
            let reg = p.role.flatMap(role)?.registerRole ?? p.role ?? ""
            return .object(["id": .string(p.id), "name": .string(p.name), "role": .string(reg), "queue_slug": .string(p.queue ?? ""),
                            "covers_categories": .array((p.covers["categories"] ?? []).map(JSONValue.string)),
                            "covers_doc_types": .array((p.covers["doc_types"] ?? []).map(JSONValue.string)),
                            "covers_reasons": .array((p.covers["reasons"] ?? []).map(JSONValue.string)),
                            "escalation_target_id": p.escalatesTo.map(JSONValue.string) ?? .null])
        }
    }
}

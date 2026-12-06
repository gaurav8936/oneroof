import Foundation

// LAB-2753 · Trials › Cast: "Import from Intake approvals". The approval limits a project declares become cast rules,
// so a scripted person approves what they may approve and escalates the rest, instead of a rule written by hand.
//
// Where limits are declared (nothing is invented):
//   intake/controls.defaults.yaml  `approval_limits: {invoice_usd: 25000}`: the customer's ceiling (controls only
//                                  tighten), for everyone
//   team.yaml role cards           `approval_limits: {invoice_usd: 25000}` on a card: what its people may approve
//
// A person's limit is their card's, lowered to Intake's ceiling when Intake's is lower. A limit Intake declares that
// no card carries is listed with nobody (it says who may approve nothing about). What the limit is compared with on
// the case (for invoice_usd, say `record.fields.total`) is not declared anywhere, so the owner picks the field; the
// two rules then read: `<field> <= max → approve`, `<field> > max → escalate`, marked `imported: approval_limits` and
// placed above the person's own rules (first match wins).

public struct CastApprovalLimit: Equatable, Sendable, Identifiable {
    public var who: String?
    public var kind: String
    public var max: Double
    /// Where it came from: "team.yaml field-owner", "intake/controls.defaults.yaml".
    public var sources: [String]
    public var id: String { (who ?? "nobody") + ":" + kind }
    /// "rev-acme-ap may approve invoice_usd up to 25000 (team.yaml field-owner, intake/controls.defaults.yaml)".
    public var text: String {
        "\(who ?? "nobody") may approve \(kind) up to \(CastApprovals.number(max)) (" + sources.joined(separator: ", ") + ")"
    }
}

public enum CastApprovals {
    public static let controlsFile = "intake/controls.defaults.yaml"
    public static let mark = "approval_limits"

    public static func number(_ d: Double) -> String { d == d.rounded() && abs(d) < 1e15 ? String(Int(d)) : String(d) }

    /// Every declared limit, per person (people in a card with limits), plus Intake limits nobody carries.
    public static func limits(_ p: SystemProject) -> [CastApprovalLimit] {
        var intake: [String: Double] = [:]
        for (k, v) in p.file(controlsFile)?["approval_limits"]?.object ?? [:] { if case .number(let n) = v { intake[k] = n } }
        let team = p.file(TeamRegistry.file).flatMap { try? TeamRegistry.parse($0) }
        var out: [CastApprovalLimit] = []
        var carried = Set<String>()
        for card in team?.roles ?? [] where !card.approvalLimits.isEmpty {
            for (kind, max) in card.approvalLimits.sorted(by: { $0.key < $1.key }) {
                carried.insert(kind)
                var limit = max, sources = ["team.yaml \(card.id)"]
                if let ceiling = intake[kind] { limit = Swift.min(max, ceiling); sources.append(controlsFile) }
                for who in card.people { out.append(CastApprovalLimit(who: who, kind: kind, max: limit, sources: sources)) }
            }
        }
        for (kind, max) in intake.sorted(by: { $0.key < $1.key }) where !carried.contains(kind) {
            out.append(CastApprovalLimit(who: nil, kind: kind, max: max, sources: [controlsFile]))
        }
        return out.sorted { ($0.who ?? "~", $0.kind) < ($1.who ?? "~", $1.kind) }
    }

    /// The two rules a limit becomes on `field`.
    public static func rules(_ l: CastApprovalLimit, field: String) -> [CastRuleRow] {
        let m = number(l.max)
        var within = CastRuleRow(when: .object([field: .string("<= \(m)")]), answer: "approve", note: "within the \(l.kind) limit of \(m) (" + l.sources.joined(separator: ", ") + ")")
        var over = CastRuleRow(when: .object([field: .string("> \(m)")]), answer: "escalate", note: "over the \(l.kind) limit of \(m): not theirs to approve")
        within.extra["imported"] = .string(mark); over.extra["imported"] = .string(mark)
        return [within, over]
    }

    /// Imports a limit into the cast document: the person's earlier imported rules are replaced, the new two go on top.
    /// A person not in the cast yet joins it with only these two rules. A limit with nobody is refused.
    public static func importLimit(_ l: CastApprovalLimit, field: String, into doc: inout CastDocument) throws {
        guard let who = l.who else { throw CastImportError(message: "\(l.kind): no role card carries this limit, so nobody's answers change") }
        let f = field.trimmingCharacters(in: .whitespaces)
        guard !f.isEmpty, !f.contains(" ") else { throw CastImportError(message: "pick the case field the limit is compared with") }
        let rows = rules(l, field: f)
        if let i = doc.index(who) {
            doc.people[i].rules.removeAll { $0.extra["imported"]?.string == mark }
            doc.people[i].rules.insert(contentsOf: rows, at: 0)
            doc.people[i].wroteDefault = false
        } else {
            doc.people.append(CastPerson(who: who, rules: rows))
        }
    }
}

public struct CastImportError: Error, LocalizedError, Equatable {
    public var message: String
    public var errorDescription: String? { message }
}

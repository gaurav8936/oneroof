import Foundation

// LAB-2974 · Agentless 1: the agent and account registry. One row per account on this Mac (AgentAccounts), with what
// the planner needs to choose: signed in or not, the usage windows its plan meters, the models it offers (routing.json
// and what the records saw), the kinds of work the routing rules list it for, its record on our own work (AgentRecords)
// and its cost. Nothing here is a second source: accounts come from AgentAccounts, rules from routing.json, usage from
// the 30 s usage feed (Usage.all), strengths from the work records. The registry is rebuilt from them on demand.

/// A usage window a subscription meters.
public enum QuotaWindow: String, Codable, CaseIterable, Sendable {
    case fiveHour, sevenDay

    public var length: TimeInterval { self == .fiveHour ? 5 * 3600 : 7 * 86_400 }
    public var title: String { self == .fiveHour ? "5 h" : "week" }

    public func used(_ u: SeatUsage) -> Double? { self == .fiveHour ? u.fiveHour : u.sevenDay }
    public func resets(_ u: SeatUsage) -> Date? { self == .fiveHour ? u.fiveHourResets : u.sevenDayResets }
}

/// One kind of work an agent has a record on: how many records, how many ended on the agent's answer.
public struct AgentStrength: Equatable, Codable, Sendable {
    public var kind: String          // a routing kind (code, review, docs …)
    public var records: Int
    public var finished: Int
    public var enough: Bool { records >= AgentMatrix.minRecords }
    public var finishRate: Double { records == 0 ? 0 : Double(finished) / Double(records) }

    /// "finished 25 of 29 review tasks"
    public var phrase: String { "finished \(finished) of \(records) \(kind) task\(records == 1 ? "" : "s")" }
}

/// One account in the registry.
public struct RegistryEntry: Identifiable, Equatable, Sendable {
    public var account: AgentAccount
    /// The name its usage feed uses ("Claude1", "Codex", "Codex2"); nil for agents with no usage feed.
    public var usageName: String?
    public var signedIn: Bool?
    /// The CLI is installed (nil: not checked).
    public var installed: Bool?
    /// The windows its plan meters (5 h and week for Claude, Codex and Antigravity; none known for the others).
    public var windows: [QuotaWindow]
    public var models: [String]
    /// Routing kind → this agent's place in that kind's list (1 = first choice).
    public var ruleRank: [String: Int]
    public var strengths: [AgentStrength]
    public var cost: String
    public var usage: SeatUsage?

    public var id: String { account.id }
    public var agent: AgentKind { account.agent }
    public var label: String { account.label }
    /// The planner may give it work: not known to be signed out or missing, and in at least one routing rule.
    public var allocatable: Bool { signedIn != false && installed != false && !ruleRank.isEmpty }
    /// Why it gets no work, or nil.
    public var unavailableReason: String? {
        if installed == false { return "\(agent.displayName) is not installed" }
        if signedIn == false { return "not signed in" }
        if ruleRank.isEmpty { return "not in the routing rules (agent-routing/routing.json)" }
        return nil
    }

    public func strength(_ kind: String) -> AgentStrength? { strengths.first { $0.kind == kind } }
}

public enum AgentRegistry {
    /// The usage feed's name for an account: "Claude1", "Claude2"; "Codex" for the first Codex, "Codex2" after.
    public static func usageName(_ a: AgentAccount) -> String? {
        switch a.agent {
        case .claude: return "Claude\(a.number)"
        case .codex, .agy, .kimi, .gemini: return a.number == 1 ? a.agent.displayName : a.id
        default: return nil
        }
    }

    /// The windows each agent's subscription meters (what its usage feed reports).
    public static func windows(_ k: AgentKind) -> [QuotaWindow] {
        switch k {
        case .claude, .codex, .agy: return [.fiveHour, .sevenDay]
        default: return []
        }
    }

    /// Cost, as the owner pays it: subscriptions are flat, so a step's cost is the share of a window it uses.
    public static func cost(_ k: AgentKind, hasFeed: Bool) -> String {
        switch k {
        case .claude, .codex, .agy:
            return hasFeed ? "flat subscription: a step costs the share of its 5 h and weekly windows it uses"
                           : "flat subscription: no usage reading yet on this Mac"
        case .kimi, .gemini: return "flat subscription: its usage is not reported to One Roof, so quota is unknown"
        case .opencode, .goose: return "pay per token through a hosted connection"
        case .hermes: return "pay per token through One Roof's capped gateway ($2 a day by default)"
        case .shell: return "free"
        }
    }

    /// The routing kind a record's task kind counts toward.
    public static func routingKind(_ k: TaskKind) -> String {
        switch k {
        case .build, .fix, .data: return "code"
        case .change, .ops: return "chore"
        case .test: return "test"
        case .review: return "review"
        case .research: return "research"
        case .write: return "docs"
        case .design, .plan: return "design"
        }
    }

    /// The agent behind a record ("claude", "codex", "kimi").
    static func agent(of r: WorkRecord) -> AgentKind? { AgentKind(rawValue: r.agent) }

    /// Builds the registry. `signedIn` and `installed` are closures so tests (and roofd) never touch the real home.
    public static func build(accounts: [AgentAccount], policy: RoutingPolicy, usage: [SeatUsage], records: [WorkRecord],
                             signedIn: (AgentAccount) -> Bool? = { AgentAccounts.signedIn($0) },
                             installed: (AgentKind) -> Bool? = { _ in nil }) -> [RegistryEntry] {
        // Records per agent and routing kind (agent, not account: the record's account folder names are older than
        // AgentAccounts and the skill belongs to the agent and model, not the sign-in).
        var byAgent: [AgentKind: [String: (Int, Int)]] = [:]
        var modelsSeen: [AgentKind: [String]] = [:]
        for r in records {
            guard let a = agent(of: r) else { continue }
            let k = routingKind(r.kind)
            let c = byAgent[a, default: [:]][k] ?? (0, 0)
            byAgent[a, default: [:]][k] = (c.0 + 1, c.1 + (r.endedOnAnswer ? 1 : 0))
            if r.model != "no reply", !(modelsSeen[a] ?? []).contains(r.model) { modelsSeen[a, default: []].append(r.model) }
        }
        return accounts.filter(\.agent.isAgent).map { a in
            var rank: [String: Int] = [:]
            var models: [String] = []
            for (kind, choices) in policy.kinds {
                if let i = choices.firstIndex(where: { $0.agent == a.agent }) { rank[kind] = i + 1 }
                for c in choices where c.agent == a.agent { if let m = c.model, !models.contains(m) { models.append(m) } }
            }
            for m in a.agent.suggestedModels where !models.contains(m) { models.append(m) }
            for m in modelsSeen[a.agent] ?? [] where !models.contains(m) { models.append(m) }
            let name = usageName(a)
            let u = name.flatMap { n in usage.first { $0.seat == n } }
            let strengths = (byAgent[a.agent] ?? [:]).map { AgentStrength(kind: $0.key, records: $0.value.0, finished: $0.value.1) }
                .sorted { $0.records != $1.records ? $0.records > $1.records : $0.kind < $1.kind }
            return RegistryEntry(account: a, usageName: name, signedIn: signedIn(a), installed: installed(a.agent),
                                 windows: windows(a.agent), models: models, ruleRank: rank, strengths: strengths,
                                 cost: cost(a.agent, hasFeed: u != nil), usage: u)
        }
    }
}

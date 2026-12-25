import Foundation

// ONR-85 (decision docs/decisions/20261216_01_crew-lead-companions-subagents.md) · one Crew setup per session.
//   lead        the session's own agent
//   companions  agents that stay with the session and check its work; each has a role (reviewer, verifier, …) whose
//               instructions and trigger come from config (agent-routing/companions.json), never from code
//   subagents   helpers the lead may start to share the work: off (the agent's own, unlimited) or managed (ONR-86)
// Any coding agent can fill a companion slot. Sessions saved before convert: one reviewer, a second reviewer when
// "Two reviewers" was on, the old round limit, and the old helper count.

/// When a companion checks the work.
public enum CompanionTrigger: String, Codable, CaseIterable, Sendable {
    /// On the lead's plan, before code (not wired yet: shown, never run, until the plan hook lands).
    case plan
    /// After every change the session makes (the review loop, ONR-83).
    case eachChange
    /// Once, when the session says it is done (not wired yet: shown, never run).
    case end

    public var label: String {
        switch self {
        case .plan: return "on the plan"
        case .eachChange: return "after each change"
        case .end: return "at the end"
        }
    }
    /// The triggers One Roof runs today; the others are recorded but say "not run yet".
    public var isRunNow: Bool { self == .eachChange }
}

/// A companion role, as config defines it.
public struct CompanionRole: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var title: String
    /// What the companion is told it is and checks (its job, in its own words); the verdict rules are One Roof's.
    public var instructions: String
    public var trigger: CompanionTrigger
    public var about: String?

    public init(id: String, title: String, instructions: String, trigger: CompanionTrigger, about: String? = nil) {
        self.id = id; self.title = title; self.instructions = instructions; self.trigger = trigger; self.about = about
    }

    /// The role every session had before ONR-85 (and the default): the adversarial reviewer.
    public static let reviewer = CompanionRole(
        id: "reviewer", title: "Reviewer",
        instructions: "You are an independent, adversarial QA & code reviewer. Assume there is a real bug, missing edge case, broken invariant, missing/removed test, or scope leak until proven otherwise by reading the diff and running relevant checks.",
        trigger: .eachChange, about: "Finds what is wrong with each change before you see it.")
}

public enum CompanionRoles {
    /// `companions.json` (your own copy in ~/.config/oneroof/agent-routing wins, as for routing.json); the reviewer is
    /// always there even if a file leaves it out.
    public static func load(path: String? = AEFolder.routingFile("", "companions.json")) -> [CompanionRole] {
        struct File: Decodable { let roles: [CompanionRole] }
        var roles = path.flatMap { FileManager.default.contents(atPath: $0) }.flatMap { try? JSONDecoder().decode(File.self, from: $0).roles } ?? []
        if !roles.contains(where: { $0.id == CompanionRole.reviewer.id }) { roles.insert(.reviewer, at: 0) }
        return roles
    }

    public static func role(_ id: String, in roles: [CompanionRole]) -> CompanionRole {
        roles.first { $0.id == id } ?? (id == CompanionRole.reviewer.id ? .reviewer
            : CompanionRole(id: id, title: id.capitalized, instructions: CompanionRole.reviewer.instructions, trigger: .eachChange))
    }
}

/// One companion of a session: a role filled by an agent (and optionally a model).
public struct Companion: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var role: String
    public var agent: AgentKind
    public var model: String?
    public init(id: String = UUID().uuidString, role: String, agent: AgentKind, model: String? = nil) {
        self.id = id; self.role = role; self.agent = agent; self.model = model
    }
    /// ONR-131: an OpenCode companion is named by its open-weight model; any other by its agent.
    public var displayName: String { agent == .opencode ? OpenWeightModels.label(model) : agent.displayName }
}

public enum SubagentMode: String, Codable, CaseIterable, Sendable {
    /// Owner 2026-12-16: the names people see (the stored values stay off / managed).
    public var title: String { self == .off ? "Model" : "Manual" }
    /// The agent keeps its own built-in subagents, unlimited; One Roof only shows them.
    case off
    /// One Roof's delegate tool is the only way to start helpers, within `cap` (ONR-86).
    case managed
}

public struct SubagentPolicy: Codable, Equatable, Sendable {
    public var mode: SubagentMode
    public var cap: Int
    /// The agents the lead may hand work to (any coding agent; Claude models included).
    public var allowed: [AgentKind]
    /// Auto (One Roof's routing picks per piece of work) comes later; until then the lead picks.
    public var auto: Bool
    /// ONR-131 · the model a helper on an agent gets when the lead names none (`AgentKind.rawValue` → model); for OpenCode
    /// an open-weight spec ("fireworks-ai/accounts/fireworks/models/glm-5p3-flash"). Nil on crews saved before.
    public var models: [String: String]?
    /// ONR-131 · where OpenCode and the provider keys are (paths only), copied from Settings when the crew was saved, so
    /// the delegate door (roofd, which cannot read the app's settings) can start an open-weight helper.
    public var openCode: OpenCodeSetup?

    public init(mode: SubagentMode = .off, cap: Int = 0, allowed: [AgentKind] = [], auto: Bool = false,
                models: [String: String]? = nil, openCode: OpenCodeSetup? = nil) {
        self.mode = mode; self.cap = max(0, cap); self.allowed = allowed; self.auto = auto
        self.models = models; self.openCode = openCode
    }

    /// The model a helper on `agent` runs when the lead names none (OpenCode: the default open-weight model).
    public func model(for agent: AgentKind) -> String? {
        if let m = models?[agent.rawValue], !m.isEmpty { return m }
        return agent == .opencode ? OpenWeightModels.defaultSpec : nil
    }
}

public struct CrewSetup: Codable, Equatable, Sendable {
    public var companions: [Companion]
    /// Back-and-forths on one change before it comes to the owner ("ask me after N rounds on one change").
    public var roundsPerChange: Int
    public var subagents: SubagentPolicy

    public init(companions: [Companion], roundsPerChange: Int = 3, subagents: SubagentPolicy = SubagentPolicy()) {
        self.companions = companions; self.roundsPerChange = max(1, min(5, roundsPerChange)); self.subagents = subagents
    }

    /// The companions that check each change, in order, one per agent (the review loop's reviewers).
    public var eachChange: [Companion] { eachChange(roles: CompanionRoles.load()) }

    /// Review R7 · the companions that will really check a change for this lead: per-change, switched on, not the lead's
    /// own agent (the review loop and the idle check use this one list).
    public func active(lead: AgentKind, enabled: (AgentKind) -> Bool, roles: [CompanionRole] = CompanionRoles.load()) -> [Companion] {
        eachChange(roles: roles).filter { enabled($0.agent) && $0.agent != lead }
    }

    public func eachChange(roles: [CompanionRole]) -> [Companion] {
        var seen = Set<AgentKind>()
        // ONR-131 (was review R6): a companion is any coding agent One Roof can run as one, subscription or open-weight
        // (OpenCode); never an Operator (Hermes), a terminal, or Goose (no fenced run yet).
        return companions.filter { Self.unavailable($0.agent) == nil
            && CompanionRoles.role($0.role, in: roles).trigger == .eachChange && seen.insert($0.agent).inserted }
    }

    /// ONR-131 · why `agent` can never fill a companion or helper slot (nil: it can).
    public static func unavailable(_ agent: AgentKind) -> String? {
        if agent.isOperator {
            return "\(agent.displayName) is an Operator (it acts in the world), not a coding agent: it cannot be a companion or a helper."
        }
        if !agent.isAgent { return "A plain terminal cannot be a companion or a helper." }
        if agent == .goose {
            return "Goose cannot be a companion or a helper yet: One Roof has no fenced headless run for it. Use OpenCode for an open-weight model."
        }
        return nil
    }

    /// A session saved before ONR-85, as a Crew: its reviewer (and second reviewer), its round limit, its helpers.
    public static func from(_ o: SessionOrchestration) -> CrewSetup {
        var companions: [Companion] = []
        if o.adversarialReviewEnabled {
            if let r = o.reviewerAgent { companions.append(Companion(id: "reviewer-1", role: "reviewer", agent: r, model: o.reviewerModel)) }
            if o.dualReview == true, let s = o.secondReviewerAgent, s != o.reviewerAgent {
                companions.append(Companion(id: "reviewer-2", role: "reviewer", agent: s))
            }
        }
        let helpers = o.delegationRoster.map(\.agent)
        return CrewSetup(companions: companions, roundsPerChange: o.maxReviewRounds,
                         subagents: SubagentPolicy(mode: .off, cap: o.maxSubagents, allowed: helpers))
    }

    /// "Reviewer · Codex + Verifier · Kimi" for headers and lists (an OpenCode companion by its model: "GLM-5.3-Flash · Fireworks").
    public func summary(roles: [CompanionRole]) -> String {
        companions.map { "\(CompanionRoles.role($0.role, in: roles).title) · \($0.displayName)" }.joined(separator: " + ")
    }
}

public extension SessionOrchestration {
    /// The session's Crew: the one saved, else (sessions saved before ONR-85) the one its old fields describe.
    var crewSetup: CrewSetup { crew ?? CrewSetup.from(self) }
}

// MARK: - ONR-87 · the Crew tab's summary

public struct CrewSummary: Equatable, Sendable {
    public struct CompanionLine: Equatable, Sendable {
        public var title: String
        public var agent: AgentKind
        /// What it is doing now: "waiting for a change", "checking change 2", "not run yet (on the plan)".
        public var now: String
        /// Its latest verdict: "PASSED", "FINDINGS", "ERROR", or nil before its first.
        public var verdict: String?
        /// ONR-108: its fence when "No waiting: trust and fences" is on ("read-only · scratch"), else nil.
        public var fence: String? = nil
    }
    public var companions: [CompanionLine]
    /// "Subagents 1 of 3 (managed)" or "Subagents: the agent's own, unlimited".
    public var subagents: String
    /// "Change 2 · round 1 of 3" (nil before the first round).
    public var rounds: String?

    /// `delegated`: helpers this session started through One Roof's door. ONR-108: `stuck` = sessions the stuck-prompt
    /// watchdog reported (a companion among them is "waiting for you"); `fenced` = the setting is on.
    public static func of(_ o: SessionOrchestration, roles: [CompanionRole], delegated: Int,
                          stuck: Set<String> = [], fenced: Bool = false) -> CrewSummary {
        let crew = o.crewSetup
        let last = o.rounds.last
        let running = Set(crew.eachChange(roles: roles).map(\.id))   // review R7: one companion per agent actually runs
        let lines = crew.companions.map { c -> CompanionLine in
            let role = CompanionRoles.role(c.role, in: roles)
            if let why = CrewSetup.unavailable(c.agent) {
                return CompanionLine(title: role.title, agent: c.agent, now: "not run: \(why)", verdict: nil)
            }
            if role.trigger.isRunNow, !running.contains(c.id) {
                return CompanionLine(title: role.title, agent: c.agent, now: "not run (\(c.agent.displayName) already checks each change)", verdict: nil)
            }
            let part = role.trigger.isRunNow ? (last?.reviewers ?? []).first { $0.agent == c.agent } : nil
            let verdict: String? = part.flatMap { p in
                switch p.verdict { case .pass: return "PASSED"; case .findings: return "FINDINGS"; case .error: return "ERROR"; case .pending: return nil }
            }
            let now: String
            if let sid = part?.sessionId, stuck.contains(sid) { now = "waiting for you" }
            else if !role.trigger.isRunNow { now = "not run yet (\(role.trigger.label))" }
            else if o.reviewPhase == .reviewing, part?.verdict == .pending { now = "checking change \(o.changeCount ?? 1)" }
            else if !o.adversarialReviewEnabled || o.reviewPhase == .inactive { now = "off" }
            else { now = "waiting for the next change" }
            let fence: String? = fenced
                ? (RoleProfile.companion(agent: c.agent, leadTree: "", scratch: "", verdictFolder: "").unavailable == nil
                   ? RoleProfile.label(.companion) : "cannot be fenced")
                : nil
            return CompanionLine(title: role.title, agent: c.agent, now: now, verdict: verdict, fence: fence)
        }
        let subs = crew.subagents.mode == .managed
            ? "Subagents \(delegated) of \(crew.subagents.cap) (manual)"
            : "Subagents: the model's own (unlimited)"
        let rounds = o.currentRound > 0 ? "Change \(o.changeCount ?? 1) · round \(o.roundsThisChange) of \(o.roundLimit)" : nil
        return CrewSummary(companions: lines, subagents: subs, rounds: rounds)
    }
}

/// Review R11 · New Session's presets as companions: one list for the line a preset shows and the crew it saves, worked
/// out again whenever the lead, the reviewer or the switched-on agents change.
public enum CrewPresetPlan {
    /// The order a verifier is picked in (a vendor neither leading nor reviewing).
    public static let verifierOrder: [AgentKind] = [.kimi, .agy, .codex, .claude, .gemini]

    /// The reviewer (and a second one when `twoReviewers`), plus a verifier when `verified`, each on its own agent and
    /// never the lead's.
    public static func companions(verified: Bool, lead: AgentKind, reviewer: AgentKind, reviewerModel: String?,
                                  twoReviewers: Bool, enabled: [AgentKind]) -> [Companion] {
        var out: [Companion] = []
        if reviewer != lead { out.append(Companion(id: "reviewer-1", role: CompanionRole.reviewer.id, agent: reviewer, model: reviewerModel)) }
        if twoReviewers, let s = ReviewMerge.secondReviewer(coder: lead, first: reviewer, enabled: enabled), s != reviewer, s != lead {
            out.append(Companion(id: "reviewer-2", role: CompanionRole.reviewer.id, agent: s))
        }
        if verified {
            let used = Set(out.map(\.agent)).union([lead])
            if let v = verifierOrder.first(where: { !used.contains($0) && enabled.contains($0) }) {
                out.append(Companion(id: "verifier-1", role: "verifier", agent: v))
            }
        }
        return out
    }

    /// "Reviewer · Codex + Kimi · Verifier · Antigravity" (what `companions` returned, in words).
    public static func line(_ companions: [Companion], roles: [CompanionRole]) -> String {
        guard !companions.isEmpty else { return "nobody checks the work" }
        var parts: [String] = []
        for c in companions {
            let title = CompanionRoles.role(c.role, in: roles).title
            if let i = parts.indices.last, parts[i].hasPrefix(title + " · ") { parts[i] += " + \(c.displayName)" }
            else { parts.append("\(title) · \(c.displayName)") }
        }
        return parts.joined(separator: " · ")
    }

    /// The helpers Team may use: the allowed ones that are switched on, or every switched-on agent when none are.
    public static func teamHelpers(allowed: Set<AgentKind>, enabled: [AgentKind]) -> Set<AgentKind> {
        let on = allowed.filter { enabled.contains($0) }
        return on.isEmpty ? Set(enabled) : on
    }
}

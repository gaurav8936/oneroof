import Foundation

// ONR-155 · New Session's Crew on the iPhone and iPad (Foundation only; tested by Tests/crew_tests.swift).
// The Mac's model (ONR-85/87): the lead (the session's agent), companions that check its work (reviewer, verifier, …,
// roles from the Mac's companions.json) and subagents (the model's own, or Manual: up to N helpers started through One
// Roof, from the agents picked). The phone sends the preset (or the custom companions) with `session.new`; the Mac works
// out the agents with the same plan its own sheet uses (PhoneRequests.crewPlan, ONR-154) and says what it started.

/// A companion role, as the Mac's helper lists it (GET /api/mac/actions, helper 0.23.2).
struct CrewRole: Codable, Hashable, Identifiable {
    let id: String
    let title: String
    let about: String?
    let trigger: String
    /// "after each change" · "on the plan" · "at the end".
    var when: String {
        switch trigger { case "plan": return "on the plan"; case "end": return "at the end"; default: return "after each change" }
    }
    var eachChange: Bool { trigger == "eachChange" }
    static let reviewer = CrewRole(id: "reviewer", title: "Reviewer", about: "Finds what is wrong with each change before you see it.", trigger: "eachChange")
}

enum CrewPreset: String, CaseIterable, Identifiable {
    case solo, reviewed, verified, team, custom
    var id: String { rawValue }
    var title: String {
        switch self {
        case .solo: return "Solo"
        case .reviewed: return "Reviewed"
        case .verified: return "Reviewed + verified"
        case .team: return "Team"
        case .custom: return "Custom"
        }
    }
    /// What it means, before agent names are known.
    var about: String {
        switch self {
        case .solo: return "The lead works alone; nobody checks the work."
        case .reviewed: return "A reviewer from another family checks each change."
        case .verified: return "A reviewer, then a verifier from a third family, check each change."
        case .team: return "Reviewed, and the lead may hand work to up to 3 helpers."
        case .custom: return "You pick each companion, its role and agent."
        }
    }
}

/// One companion picked on the Edit crew screen.
struct CrewPick: Hashable, Identifiable {
    var id = UUID()
    var role: String
    var agent: String
}

enum CrewAgents {
    /// Coding agents that can lead, check or help (terminals and hosted agents never do), in the Mac's order.
    static let all = ["claude", "codex", "gemini", "agy", "kimi"]
    static func name(_ a: String) -> String {
        switch a { case "claude": return "Claude"; case "codex": return "Codex"; case "gemini": return "Gemini"
        case "agy": return "Antigravity"; case "kimi": return "Kimi"; default: return a.capitalized }
    }
    /// The Mac's companion order (Codex, Antigravity, Kimi, Claude, Gemini) and verifier order (Kimi first).
    static let companionOrder = ["codex", "agy", "kimi", "claude", "gemini"]
    static let verifierOrder = ["kimi", "agy", "codex", "claude", "gemini"]
    /// Review R6 (Codex #1) · the Mac's ReviewMerge.secondReviewer, exactly: candidates Codex, Claude, Antigravity, Kimi
    /// (never Gemini), another vendor than the lead and the first reviewer first, then another vendor than the lead,
    /// then any; nil = no second reviewer (the round runs with one).
    static let secondOrder = ["codex", "claude", "agy", "kimi"]
    static func family(_ a: String) -> String {
        switch a { case "claude": return "anthropic"; case "codex": return "openai"; case "gemini", "agy": return "google"
        case "kimi": return "moonshot"; default: return a }
    }
    static func secondReviewer(lead: String, first: String, on: [String]) -> String? {
        let pool = secondOrder.filter { on.contains($0) && $0 != first && $0 != lead }
        return pool.first { family($0) != family(lead) && family($0) != family(first) }
            ?? pool.first { family($0) != family(lead) } ?? pool.first
    }

    /// Seats the Mac lists, as the agents they belong to (only the coding agents).
    static func on(seats: [String]) -> [String] { all.filter { seats.contains($0) } }
}

struct CrewChoice: Equatable {
    var preset: CrewPreset = .solo
    /// "auto" (the Mac's planner picks another family) or an agent.
    var reviewer = "auto"
    var two = false
    var rounds = 3
    var companions: [CrewPick] = []
    /// Subagents: false = the model's own (unlimited, One Roof only shows them); true = Manual, up to `cap`.
    /// Review R1 (Codex #1): Team IS Manual helpers, so Model on Team becomes Reviewed (never Team saved with helpers
    /// the screen says are off).
    var manual = false { didSet { if !manual, preset == .team { preset = .reviewed } } }
    var cap = 3
    /// Agents the lead may hand work to; nil = every switched-on agent (no list sent), else exactly these.
    var helpers: Set<String>? = nil

    /// Team means Manual helpers, as on the Mac.
    /// Review (Antigravity round 16): as the Mac's applyPreset, every preset resets Subagents: Team is Manual (3),
    /// any other is the model's own (a Team pick never leaves helpers on under Solo or Reviewed).
    /// Review (Antigravity round 26): re-picking the selected row changes nothing; Custom keeps every setting (it is
    /// the Edit crew result, as the Mac's Custom chip); Team always comes back launchable (an emptied helper list goes
    /// back to every agent that is on, as the Mac's CrewPresetPlan.teamHelpers).
    mutating func pick(_ p: CrewPreset) {
        guard p != preset else { return }
        preset = p
        switch p {
        case .custom: break
        case .team:
            manual = true
            if cap == 0 { cap = 3 }
            if helpers?.isEmpty == true { helpers = nil }
        default: manual = false
        }
    }

    /// Anything beyond a bare session needs the Mac's app (its review loop and delegate door); a helper start has neither.
    var viaMac: Bool { preset != .solo || manual }

    /// Custom with nobody, or a companion on the lead's own agent, or one agent checking each change twice: Start is off.
    func problem(lead: String, roles: [CrewRole], on: [String] = CrewAgents.all) -> String? {
        if preset == .custom {
            if companions.isEmpty { return "Add a companion, or pick Solo." }
            var seen = Set<String>()
            for c in companions {
                if c.agent == lead { return "\(CrewAgents.name(c.agent)) leads this session, so it can't also check it." }
                let each = roles.first { $0.id == c.role }?.eachChange ?? true
                if each, !seen.insert(c.agent).inserted { return "\(CrewAgents.name(c.agent)) already checks each change." }
            }
        }
        if preset != .solo, preset != .custom, reviewer != "auto", reviewer == lead { return "The reviewer can't be the lead." }
        if manual, let h = helpers, h.isEmpty { return "Switch on at least one helper agent, or pick Model." }
        if preset != .solo, preset != .custom, slots(lead: lead, on: on).filled.isEmpty {
            return "No other agent is on to check \(CrewAgents.name(lead))'s work. Pick Solo, or turn one on on the Mac."
        }
        return nil
    }

    /// The companions this choice will ask for, as the Mac's CrewPresetPlan works them out (the reviewer may be "auto":
    /// then the Mac's planner picks it, shown as "Auto").
    func companionsFor(lead: String, on: [String]) -> [(role: String, agent: String)] { slots(lead: lead, on: on).filled }

    /// Review R2 (Codex #1) · the preset's slots in the Mac's order (CrewPresetPlan: reviewer, second reviewer, then the
    /// verifier), each taking an agent that is on and not the lead. "auto" = the Mac picks (its planner's reviewer, and
    /// whatever comes after it); a slot no agent is left for is `missing`, never promised.
    func slots(lead: String, on: [String]) -> (filled: [(role: String, agent: String)], missing: [String]) {
        switch preset {
        case .solo: return ([], [])
        case .custom: return (companions.map { ($0.role, $0.agent) }, [])
        case .reviewed, .verified, .team:
            let free = on.filter { $0 != lead }
            var wanted = ["reviewer"]
            if two { wanted.append("second reviewer") }
            if preset == .verified { wanted.append("verifier") }
            guard !free.isEmpty else { return ([], wanted) }
            let first = resolvedReviewer(lead: lead, on: on)
            var out: [(String, String)] = [("reviewer", first)]
            var missing: [String] = []
            // Review R6 (Codex #1): each slot as the Mac fills it (CrewPresetPlan), and taken only when an agent fits.
            if first == "auto" {
                // The Mac's planner picks the first reviewer; a second is certain only when two of its candidates are on.
                let secondOK = two && CrewAgents.secondOrder.filter { free.contains($0) }.count >= 2
                if two { if secondOK { out.append(("reviewer", "auto")) } else { missing.append("second reviewer") } }
                if preset == .verified {
                    // The verifier takes any agent left after the reviewers (its order has every coding agent).
                    if free.count > out.count { out.append(("verifier", "auto")) } else { missing.append("verifier") }
                }
            } else {
                var used: Set<String> = [lead, first]
                if two {
                    if let s2 = CrewAgents.secondReviewer(lead: lead, first: first, on: on) { out.append(("reviewer", s2)); used.insert(s2) }
                    else { missing.append("second reviewer") }
                }
                if preset == .verified {
                    if let v = CrewAgents.verifierOrder.first(where: { !used.contains($0) && free.contains($0) }) { out.append(("verifier", v)) }
                    else { missing.append("verifier") }
                }
            }
            return (out, missing)
        }
    }

    /// "Reviewer · Codex + Kimi · Verifier · Antigravity · up to 3 helpers" (the line under the presets).
    func line(lead: String, on: [String], roles: [CrewRole]) -> String {
        var parts: [String] = []
        for c in companionsFor(lead: lead, on: on) {
            let title = roles.first { $0.id == c.role }?.title ?? (c.role == "reviewer" ? "Reviewer" : c.role.capitalized)
            let who = c.agent == "auto" ? "Auto" : CrewAgents.name(c.agent)
            if let i = parts.indices.last, parts[i].hasPrefix(title + " · ") { parts[i] += " + \(who)" } else { parts.append("\(title) · \(who)") }
        }
        var line = parts.isEmpty ? "Nobody checks the work" : parts.joined(separator: " · ")
        let missing = slots(lead: lead, on: on).missing
        if !missing.isEmpty { line += " · no agent free for " + missing.map { "a \($0)" }.joined(separator: " or ") }
        if preset != .solo { line += " · asks you after \(rounds) round\(rounds == 1 ? "" : "s")" }
        line += manual ? " · up to \(cap) helper\(cap == 1 ? "" : "s")" : " · subagents: the model's own"
        return line
    }

    /// The `session.new` body (ONR-154). The Mac refuses what it can't start, with the reason.
    func body(agent: String, folder: String, name: String, prompt: String, issue: String?, seat: String? = nil, model: String = "",
              on: [String] = CrewAgents.all) -> [String: Any] {
        var b: [String: Any] = ["agent": agent, "folder": folder, "name": name, "prompt": prompt, "crew": preset.rawValue,
                                "reviewer": resolvedReviewer(lead: agent, on: on), "two": two, "rounds": rounds,
                                "subagents": manual ? cap : 0, "review": preset != .solo]
        if preset == .custom { b["companions"] = companions.map { "\($0.role):\($0.agent)" }.joined(separator: ",") }
        if manual, let h = helpers { b["helpers"] = CrewAgents.all.filter { h.contains($0) }.joined(separator: ",") }
        if let issue, !issue.isEmpty { b["issue"] = issue }
        // Review R2 (Codex #2): the seat (account) and model picked above; the Mac launches on them (helper 0.23.2).
        if let seat, !seat.isEmpty { b["seat"] = seat }
        if !model.isEmpty { b["model"] = model }
        return b
    }

    /// Review R3 (Codex #1) · the reviewer this choice really asks for: the one picked when it is on and not the lead,
    /// else Auto. The picker, the preview line and the request all use this one value.
    func resolvedReviewer(lead: String, on: [String]) -> String {
        reviewer == "auto" || reviewer == lead || !on.contains(reviewer) ? "auto" : reviewer
    }

    /// The reviewer picker's rows: Auto, then each agent that is on and is not the lead.
    static func reviewerChoices(lead: String, on: [String]) -> [(String, String)] {
        [("auto", "Auto · different family")] + CrewAgents.all.filter { $0 != lead && on.contains($0) }.map { ($0, CrewAgents.name($0)) }
    }

    /// Keeps the stored pick in step with what is offered (a reviewer turned off, or now the lead, goes back to Auto).
    /// Review (Codex loop 6 #1): run whenever the lead or the agents that are on change, whatever row is showing: the
    /// reviewer pick and the custom companions never name the lead or an agent that is off (preview, request and Edit
    /// crew then agree), and the helper list keeps only agents that are on.
    mutating func reconcile(lead: String, on: [String]) {
        reviewer = resolvedReviewer(lead: lead, on: on)
        companions.removeAll { $0.agent == lead || !on.contains($0.agent) }
        if let h = helpers { helpers = h.filter { on.contains($0) } }
    }

    /// Starts Custom from what the preset shows (as the Mac's "Edit crew…"), with "auto" resolved to the first free agent.
    mutating func beginCustom(lead: String, on: [String]) {
        guard preset != .custom else { return }
        let planned = companionsFor(lead: lead, on: on)
        // Review R1/R2 (Codex #3, #1): named agents are reserved first, then each Auto slot in the Mac's order (reviewers,
        // then the verifier) takes the next free agent in that role's order. `slots` only made as many slots as there are
        // free agents, so none is dropped.
        var used = Set(planned.map(\.agent).filter { $0 != "auto" }).union([lead])
        var firstReviewer: String? = planned.first { $0.role == "reviewer" && $0.agent != "auto" }?.agent
        // Review R7 (Codex #1): a second candidate is needed only when the plan really has two reviewer slots (with Two
        // reviewers on but only one candidate, the plan has one, and that reviewer must stay).
        let needSecond = planned.filter { $0.role == "reviewer" }.count >= 2
        companions = planned.compactMap { c in
            guard c.agent == "auto" else { return CrewPick(role: c.role, agent: c.agent) }
            let a: String?
            if c.role == "reviewer", let f = firstReviewer {
                a = CrewAgents.secondReviewer(lead: lead, first: f, on: on.filter { !used.contains($0) || $0 == f })   // the Mac's rule
            } else if c.role == "reviewer" {
                // The first reviewer: an agent that leaves a second-reviewer candidate when two are asked for.
                a = CrewAgents.companionOrder.first { cand in !used.contains(cand) && on.contains(cand)
                    && (!needSecond || CrewAgents.secondReviewer(lead: lead, first: cand, on: on.filter { !used.contains($0) || $0 == cand }) != nil) }
                firstReviewer = a
            } else {
                a = CrewAgents.verifierOrder.first { !used.contains($0) && on.contains($0) }
            }
            guard let a else { return nil }
            used.insert(a)
            return CrewPick(role: c.role, agent: a)
        }
        preset = .custom
    }

    /// The agent a newly added companion in `role` gets: on, not the lead, not already checking each change.
    func nextAgent(role: CrewRole, lead: String, on: [String], roles: [CrewRole]) -> String? {
        let busy = Set(companions.filter { c in roles.first { $0.id == c.role }?.eachChange ?? true }.map(\.agent))
        return CrewAgents.companionOrder.first { $0 != lead && on.contains($0) && !(role.eachChange && busy.contains($0)) }
    }
}

// ONR-157 · the groups a session's agents fall into in the list (the Mac's ONR-109 tree): Companions (its reviewers and
// other checkers) · Helpers (started through One Roof's delegate door: named "delegate-…") · Subagents (the rest).
enum AgentGroupKind: String, CaseIterable {
    case companions, helpers, subagents
    var title: String { rawValue.capitalized }
    static func of(reviewer: Bool?, name: String) -> AgentGroupKind {
        if reviewer == true { return .companions }
        return name.hasPrefix("delegate-") ? .helpers : .subagents
    }
    /// "1 companion · 2 helpers" from the counts per group, in the Mac's order.
    static func summary(_ counts: [AgentGroupKind: Int]) -> String {
        allCases.compactMap { k in
            guard let n = counts[k], n > 0 else { return nil }
            let one = String(k.rawValue.dropLast())
            return "\(n) \(n == 1 ? one : k.rawValue)"
        }.joined(separator: " · ")
    }
}

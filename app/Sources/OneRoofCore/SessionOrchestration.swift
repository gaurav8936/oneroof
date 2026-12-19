import Foundation
import CryptoKit

/// LAB-3139 · State machine for One Roof's closed-loop adversarial review orchestrator.
/// Mirrors OpenAI Agents SDK bounded review-guardrail loops natively over `roofd` sessions.
public enum ReviewLoopPhase: String, Codable, Equatable, Sendable {
    case inactive
    case awaitingDeliverable
    case reviewing
    case fixing
    case passed
    case needsDecision
    case paused

    public var label: String {
        switch self {
        case .inactive: return "Off"
        case .awaitingDeliverable: return "Awaiting deliverable"
        case .reviewing: return "Adversarial review"
        case .fixing: return "Addressing findings"
        case .passed: return "Verified ✓"
        case .needsDecision: return "Needs decision"
        case .paused: return "Paused"
        }
    }

    /// ONR-83: only "Off" ends the loop. Passed and Needs decision settle one change; the loop keeps watching for the
    /// session's next change, so closing the session still stops it and Pause still applies.
    public var isTerminal: Bool { self == .inactive }

    /// The change under review is settled (passed, or sent to the owner).
    public var isSettled: Bool { self == .passed || self == .needsDecision }
}

public enum ReviewVerdictKind: String, Codable, Equatable, Sendable {
    case pending
    case pass
    case findings
    case error
}

public struct ReviewRoundRecord: Codable, Equatable, Identifiable, Sendable {
    public var id: Int { round }
    public var round: Int
    public var reviewerAgent: AgentKind
    public var reviewerSessionId: String?
    public var verdict: ReviewVerdictKind
    public var summary: String
    public var details: String
    public var diffFingerprint: String
    public var startedAt: Date
    public var finishedAt: Date?
    /// ONR-48: every reviewer's part of this round (two-reviewer rounds have two). Nil on rounds saved before ONR-48,
    /// which had exactly the one reviewer above.
    public var reviewers: [ReviewerVerdict]?
    /// ONR-83: which change this round reviewed and its round number within that change (nil on rounds saved before:
    /// change 1, round = `round`).
    public var change: Int?
    public var roundInChange: Int?
    public var changeRound: Int { roundInChange ?? round }

    public init(
        round: Int,
        reviewerAgent: AgentKind,
        reviewerSessionId: String? = nil,
        verdict: ReviewVerdictKind = .pending,
        summary: String = "",
        details: String = "",
        diffFingerprint: String = "",
        startedAt: Date = Date(),
        finishedAt: Date? = nil,
        reviewers: [ReviewerVerdict]? = nil
    ) {
        self.reviewers = reviewers
        self.round = round
        self.reviewerAgent = reviewerAgent
        self.reviewerSessionId = reviewerSessionId
        self.verdict = verdict
        self.summary = summary
        self.details = details
        self.diffFingerprint = diffFingerprint
        self.startedAt = startedAt
        self.finishedAt = finishedAt
    }
}

/// One authorized helper coding agent/model in a session's Agents-as-Tools delegation pool.
public struct DelegationSlot: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var agent: AgentKind
    public var model: String?
    public var label: String
    public var roleHint: String
    public var meteredAPI: Bool

    public init(
        id: String,
        agent: AgentKind,
        model: String? = nil,
        label: String,
        roleHint: String,
        meteredAPI: Bool
    ) {
        self.id = id
        self.agent = agent
        self.model = model
        self.label = label
        self.roleHint = roleHint
        self.meteredAPI = meteredAPI
    }
}

/// LAB-3139 · Persisted per-session orchestration state (Auto-Routing, Multi-Model Delegation, Closed-Loop Adversarial Review).
public struct SessionOrchestration: Codable, Equatable, Sendable {
    public var autoRouted: Bool
    public var routingReason: String?
    public var maxSubagents: Int
    public var allowMeteredSubagents: Bool
    public var delegationRoster: [DelegationSlot]
    public var adversarialReviewEnabled: Bool
    public var reviewerAgent: AgentKind?
    public var reviewerModel: String?
    public var maxReviewRounds: Int
    public var reviewPhase: ReviewLoopPhase
    public var currentRound: Int
    public var activeReviewerSessionId: String?
    public var activeVerdictPath: String?
    public var initialCommit: String?
    public var lastReviewedFingerprint: String?
    /// ONR-19: the review repo's content fingerprint before the coder worked, so pre-existing dirt never counts as a
    /// deliverable. Recorded at launch (git repo) or at the first tick once the session's work repo is known.
    public var baselineRepo: String?
    public var baselineFingerprint: String?
    /// ONR-19: HEAD when the baseline was taken; commits after it count only when they are this session's own.
    public var baselineHead: String?
    /// ONR-65: per-repo baselines for every repo the session changed (nil on sessions saved before).
    public var reviewBaselines: [String: ReviewTargets.Baseline]?
    /// ONR-67: how long one reviewer may take before the round goes on without it (nil = ReviewHold.defaultMinutes).
    public var reviewerTimeoutMinutes: Int?
    /// ONR-67: the owner's "Go on with the verdicts in hand": the round stops waiting for reviewers still at work.
    public var goOnWithVerdictsInHand: Bool?
    /// ONR-166: a reviewer ran out of usage; no new round starts before this time (its own "try again at").
    public var reviewerOutUntil: Date?
    public var rounds: [ReviewRoundRecord]
    /// ONR-48: two different agents review each round at the same time (nil on sessions saved before: one reviewer).
    public var dualReview: Bool?
    /// ONR-48: the second reviewer, a different vendor from the coder and the first reviewer.
    public var secondReviewerAgent: AgentKind?
    /// ONR-44: the next round opens a fresh reviewer session even if the current one could continue.
    public var freshReviewerNext: Bool?
    /// ONR-115: when One Roof started this session's companions on standby (with the lead, before the first change).
    public var standbyStartedAt: Date?
    /// ONR-149 · the engine this session's review loop decides on, pinned when the session starts (wire value:
    /// native | openai_agents | langgraph). Nil on sessions saved before = native.
    public var engine: String?
    /// ONR-149 · every decision the engine made for this session (newest last; the opt-in engines also keep their own).
    public var engineDecisions: [EngineDecision]?
    /// ONR-149 · why the session is not on the engine chosen in Settings, or why its review paused (runtime missing).
    public var engineNotice: String?

    /// The pinned engine (native when none was pinned, or the saved value is unknown).
    public var pinnedEngine: OrchestrationSDKBackend { engine.flatMap(OrchestrationSDKBackend.init(wire:)) ?? .native }

    /// Records a decision, keeping the newest 200.
    public mutating func record(_ d: EngineDecision) {
        var all = engineDecisions ?? []
        all.append(d)
        engineDecisions = Array(all.suffix(200))
    }
    /// ONR-85 · the session's Crew (companions, rounds per change, subagent policy). Nil on sessions saved before:
    /// `crewSetup` then builds it from the fields above.
    /// Review R6 #2 · the one round limit every check reads: a saved Crew's rounds per change, else the session's own
    /// (a record decoded from JSON never runs `didSet`, so the stored field alone could disagree with its Crew).
    public var roundLimit: Int { max(1, min(5, crew.map(\.roundsPerChange) ?? maxReviewRounds)) }

    public var crew: CrewSetup? {
        // Review R5 #4: a saved Crew's rounds per change is the loop's limit everywhere (launch, prompts, transitions).
        didSet { if let c = crew { maxReviewRounds = c.roundsPerChange } }
    }
    /// ONR-83 · the review loop works per change: `currentRound` when the change under review began (nil = 0 on
    /// sessions saved before), and how many changes have been reviewed. After a pass or a "Needs decision" the loop
    /// waits for the session's next change instead of switching off.
    public var changeStartRound: Int?
    public var changeCount: Int?

    /// Rounds spent on the change under review (the round cap applies to this, not to the whole session).
    public var roundsThisChange: Int { max(0, currentRound - (changeStartRound ?? 0)) }

    /// The next round starts a new change: the last one passed or went to the owner, or nothing was reviewed yet.
    public var nextRoundStartsNewChange: Bool {
        currentRound == 0 || reviewPhase == .passed || reviewPhase == .needsDecision
    }

    /// Records the start of round `currentRound + 1`, beginning a new change when the last one is settled.
    /// `sameChange`: the owner re-runs the review of content already reviewed; it stays the same change (review R2 #4).
    public mutating func beginRound(sameChange: Bool = false) {
        if nextRoundStartsNewChange && !(sameChange && currentRound > 0) {
            changeStartRound = currentRound
            changeCount = (changeCount ?? (currentRound == 0 ? 0 : 1)) + 1
        }
        currentRound += 1
    }

    /// ONR-83 review R2 #3 · the owner sends a capped change's findings to the coder anyway: that decision opens a new
    /// cycle, so the coder's fix is reviewed as round 1 instead of being refused by the exhausted cap.
    public mutating func ownerSendsFindingsOn() {
        if reviewPhase == .needsDecision {
            changeStartRound = currentRound
            changeCount = (changeCount ?? 1) + 1
        }
        reviewPhase = .fixing
    }

    /// ONR-83 · where Resume (after Pause) returns: nothing reviewed yet, a round still out (review R3 #3: it keeps
    /// being polled, so a verdict written while paused is not lost), a settled change, or findings being fixed.
    public var phaseOnResume: ReviewLoopPhase {
        guard currentRound > 0 else { return .awaitingDeliverable }
        switch rounds.last?.verdict {
        case .pending?: return .reviewing
        case .pass?: return .passed
        default: return roundsThisChange >= roundLimit ? .needsDecision : .fixing
        }
    }

    public enum ManualRound: Equatable, Sendable { case newChange, sameChange, refused }

    /// ONR-83 review R2 #4 · "Run review now": new content after a settled change starts a new change; the same content
    /// again is a re-run of that change and counts against its rounds (refused at the cap).
    public func manualRound(fingerprint: String) -> ManualRound {
        guard adversarialReviewEnabled, reviewPhase != .reviewing else { return .refused }
        let same = !fingerprint.isEmpty && fingerprint == lastReviewedFingerprint
        if nextRoundStartsNewChange && !(same && currentRound > 0) { return .newChange }
        return roundsThisChange < roundLimit ? .sameChange : .refused
    }

    /// The phase after a merged verdict: a pass settles the change; findings go back to the coder while this change
    /// has rounds left, else to the owner.
    public func phaseAfter(_ verdict: ReviewVerdictKind) -> ReviewLoopPhase {
        switch verdict {
        case .pass: return .passed
        case .findings: return roundsThisChange < roundLimit ? .fixing : .needsDecision
        case .pending, .error: return .needsDecision
        }
    }

    /// The reviewers of the round in progress (or the last round).
    public var activeReviewers: [ReviewerVerdict] {
        guard let last = rounds.last else { return [] }
        return last.reviewers ?? [ReviewerVerdict(agent: last.reviewerAgent, sessionId: last.reviewerSessionId,
                                                  verdictPath: activeVerdictPath ?? "", verdict: last.verdict,
                                                  summary: last.summary, details: last.details)]
    }

    public init(
        autoRouted: Bool = false,
        routingReason: String? = nil,
        maxSubagents: Int = 0,
        allowMeteredSubagents: Bool = false,
        delegationRoster: [DelegationSlot] = [],
        adversarialReviewEnabled: Bool = false,
        reviewerAgent: AgentKind? = nil,
        reviewerModel: String? = nil,
        maxReviewRounds: Int = 3,
        reviewPhase: ReviewLoopPhase = .inactive,
        currentRound: Int = 0,
        activeReviewerSessionId: String? = nil,
        activeVerdictPath: String? = nil,
        initialCommit: String? = nil,
        lastReviewedFingerprint: String? = nil,
        baselineRepo: String? = nil,
        baselineFingerprint: String? = nil,
        baselineHead: String? = nil,
        rounds: [ReviewRoundRecord] = [],
        dualReview: Bool? = nil,
        secondReviewerAgent: AgentKind? = nil
    ) {
        self.dualReview = dualReview
        self.secondReviewerAgent = secondReviewerAgent
        self.autoRouted = autoRouted
        self.routingReason = routingReason
        self.maxSubagents = maxSubagents
        self.allowMeteredSubagents = allowMeteredSubagents
        self.delegationRoster = delegationRoster
        self.adversarialReviewEnabled = adversarialReviewEnabled
        self.reviewerAgent = reviewerAgent
        self.reviewerModel = reviewerModel
        self.maxReviewRounds = max(1, min(5, maxReviewRounds))
        self.reviewPhase = adversarialReviewEnabled ? (reviewPhase == .inactive ? .awaitingDeliverable : reviewPhase) : .inactive
        self.currentRound = currentRound
        self.activeReviewerSessionId = activeReviewerSessionId
        self.activeVerdictPath = activeVerdictPath
        self.initialCommit = initialCommit
        self.lastReviewedFingerprint = lastReviewedFingerprint
        self.baselineRepo = baselineRepo
        self.baselineFingerprint = baselineFingerprint
        self.baselineHead = baselineHead
        self.rounds = rounds
    }

    /// ONR-19 + ONR-83: one gate for every entry point (automatic and "Run review now"): a change never gets more than
    /// `maxReviewRounds`; a settled change (passed / needs decision) lets the next change start its own rounds.
    public var canStartReviewRound: Bool {
        adversarialReviewEnabled && reviewPhase != .reviewing
            && (nextRoundStartsNewChange || roundsThisChange < roundLimit)
    }

    /// "change 2 · " once more than one change has been reviewed.
    private var changePrefix: String { (changeCount ?? 1) > 1 ? "change \(changeCount ?? 1) · " : "" }

    public var statusLine: String {
        guard adversarialReviewEnabled else {
            return maxSubagents > 0 ? "Delegation up to \(maxSubagents)" : ""
        }
        let who = [reviewerAgent, dualReview == true ? secondReviewerAgent : nil].compactMap { $0?.displayName }
            .joined(separator: " + ").nonEmptyOr("Reviewer")
        switch reviewPhase {
        case .inactive: return ""
        case .awaitingDeliverable: return "Review loop armed · \(who) (0/\(roundLimit))"
        case .reviewing: return "Adversarial review · \(who) (\(changePrefix)round \(roundsThisChange)/\(roundLimit))"
        case .fixing: return "Fixing findings · \(changePrefix)round \(roundsThisChange)/\(roundLimit)"
        case .passed: return "Verified ✓ by \(who) (\(changePrefix)round \(roundsThisChange)/\(roundLimit)) · watching for the next change"
        case .needsDecision: return "Needs decision · \(who) findings after \(roundsThisChange)/\(roundLimit) rounds · watching for the next change"
        case .paused: return "Review loop paused (\(changePrefix)round \(roundsThisChange)/\(roundLimit))"
        }
    }
}

/// Pure, unit-testable planning, roster construction, prompt generation, and verdict parsing for `SessionOrchestration`.
/// ONR-166 (2026-12-17): a reviewer that ran out of usage wrote no verdict, and One Roof only said "finished without
/// writing its verdict", then started a new round for every change, each failing the same way. The reviewer's own
/// screen says why and when it can try again.
public enum ReviewerOutage {
    static let patterns = [
        #"hit your usage limit"#, #"usage limit reached"#, #"you've reached your (usage|rate) limit"#,
        #"(5-hour|weekly|daily) limit reached"#, #"\blimit reached\b.*\bresets?\b"#,
        #"quota (exceeded|exhausted)"#, #"out of (credits|usage)"#, #"limit will reset"#,
    ]

    /// Claude review 2026-12-17 #2: only the reviewer's own last lines count, never the diff it was reading (lines
    /// that start like a diff or a quote), so a change that mentions "usage limit" is not taken for an outage.
    static func tail(_ screen: String) -> String {
        let lines = screen.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return lines.suffix(8).filter { l in
            !(l.hasPrefix("+") || l.hasPrefix("-") || l.hasPrefix("@@") || l.hasPrefix(">") || l.hasPrefix("\"") || l.hasPrefix("//"))
        }.joined(separator: "\n")
    }

    /// The reason line, e.g. "Codex hit its usage limit (try again at 10:28 PM)", or nil when the screen shows none.
    public static func reason(screen: String, agent: AgentKind) -> String? {
        let low = tail(screen).lowercased()
        guard patterns.contains(where: { low.range(of: $0, options: [.regularExpression, .caseInsensitive]) != nil }) else { return nil }
        if let t = retryTime(tail(screen)) { return "\(agent.displayName) hit its usage limit (try again at \(t))" }
        return "\(agent.displayName) hit its usage limit"
    }

    /// "10:28 PM" from "try again at 10:28 PM", "Resets at 22:28" or "resets 3am" (any case).
    public static func retryTime(_ screen: String) -> String? {
        let re = try? NSRegularExpression(pattern: #"(?:try again at|resets?(?:\s+at)?)\s+(\d{1,2}(?::\d{2})?\s?(?:[ap]m)?)\b"#,
                                          options: [.caseInsensitive])
        let ns = screen as NSString
        guard let m = re?.firstMatch(in: screen, range: NSRange(location: 0, length: ns.length)) else { return nil }
        let t = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
        return t.contains(":") || t.lowercased().hasSuffix("m") ? t : nil   // a bare number is no time
    }

    /// When the reviewer can try again: the next occurrence of its retry time, else one hour from now.
    /// Claude review 2026-12-17 #1: a retry time that has just passed (up to 12 h ago) means "now", not tomorrow.
    public static func until(screen: String, now: Date = Date()) -> Date {
        if let t = retryTime(tail(screen)), let at = ScheduleTime.parse(t) {
            var c = Calendar.current.dateComponents([.year, .month, .day], from: now)
            c.hour = at.hour; c.minute = at.minute
            if let d = Calendar.current.date(from: c) {
                if d > now { return d }
                return now.timeIntervalSince(d) <= 12 * 3600 ? now : d.addingTimeInterval(86_400)
            }
        }
        return now.addingTimeInterval(3600)
    }
}

public enum OrchestrationPlanner {

    /// Pick a cross-family adversarial reviewer for `coder`, respecting live quota, routing policy, and Gemini opt-in.
    public static func pickAdversarialReviewer(
        coder: AgentKind,
        policy: RoutingPolicy,
        usage: [SeatUsage],
        settings: AppSettings,
        claudeSeats: [String] = AccountResolver.claudeAccounts()
    ) -> RouteSuggestion {
        let suggestion = Router.suggest(
            kind: "review",
            budget: "normal",
            usage: usage,
            policy: policy,
            avoid: coder,
            claudeSeats: claudeSeats
        )
        // ONR-165 (crew run 3, 2026-12-17): with "No waiting: trust and fences" on, a reviewer must be an agent One
        // Roof can fence read-only. The router picked Kimi (free capacity), which has no fence, so round 1 errored and
        // the crew had one reviewer instead of two.
        let fenceable: (AgentKind) -> Bool = { a in
            !settings.noWaitingTrustAndFences
                || RoleProfile.companion(agent: a, leadTree: "/", scratch: "/", verdictFolder: "/").unavailable == nil
        }
        if settings.isAgentEnabled(suggestion.agent), suggestion.agent.vendorFamily != coder.vendorFamily, fenceable(suggestion.agent) {
            return suggestion
        }
        // Fallback across enabled subscription seats in a different vendor family.
        let fallbacks: [AgentKind] = [.codex, .claude, .agy, .kimi]
            .filter { settings.isAgentEnabled($0) && $0.vendorFamily != coder.vendorFamily && fenceable($0) }
        let pick = fallbacks.first ?? (coder == .claude ? .codex : .claude)
        return RouteSuggestion(agent: pick, account: pick == .claude ? claudeSeats.first : nil, model: nil,
                               reason: "cross-family adversarial reviewer for \(coder.displayName)")
    }

    /// Build the bounded Agents-as-Tools delegation roster for a Lead session.
    /// Subscription seats come first ($0 API); metered open-weight API models are included ONLY when `allowMeteredAPI == true`.
    public static func buildDelegationRoster(
        lead: AgentKind,
        maxSubagents: Int,
        allowMeteredAPI: Bool,
        settings: AppSettings,
        usage: [SeatUsage]
    ) -> [DelegationSlot] {
        guard maxSubagents > 0 else { return [] }
        let bySeat = Dictionary(usage.map { ($0.seat, $0) }, uniquingKeysWith: { a, _ in a })

        func headroomNote(_ agent: AgentKind) -> String {
            let seatKey = agent == .claude ? (settings.defaults(for: .claude).account ?? "Claude1") : agent.displayName
            if let u = bySeat[seatKey], let pct = u.fiveHour ?? u.sevenDay {
                return "\(Int(pct.rounded()))% used"
            }
            return "flat sub"
        }

        var slots: [DelegationSlot] = []
        let subscriptionSpecs: [(AgentKind, String)] = [
            (.claude, "architecture, complex multi-file edits & verification"),
            (.codex, "isolated code slices, tests & diff review"),
            (.agy, "codebase research, UI verification & browser/workspace checks"),
            (.kimi, "parallel file refactors & long-context scanning"),
        ]

        // Prefer non-lead vendors first so the Lead gains true cross-model diversity, then allow Lead's own family for parallel slices.
        let ordered = subscriptionSpecs.filter { $0.0 != lead } + subscriptionSpecs.filter { $0.0 == lead }
        for (agent, hint) in ordered where settings.isAgentEnabled(agent) {
            if slots.count >= maxSubagents { break }
            slots.append(DelegationSlot(
                id: "sub-\(agent.rawValue)",
                agent: agent,
                model: nil,
                label: "\(agent.displayName) (\(headroomNote(agent)))",
                roleHint: hint,
                meteredAPI: false
            ))
        }

        if allowMeteredAPI, slots.count < maxSubagents, !settings.hostedConnections.isEmpty {
            let connByProvider = Dictionary(settings.hostedConnections.map { ($0.provider, $0) }, uniquingKeysWith: { a, _ in a })
            let verifiedCheap = HostedModel.verified
                .filter { connByProvider[$0.provider] != nil }
                .sorted { $0.inputPerMillion < $1.inputPerMillion }
            var addedModels: Set<String> = []
            for hm in verifiedCheap {
                if slots.count >= maxSubagents { break }
                if addedModels.contains(hm.displayName) { continue }
                addedModels.insert(hm.displayName)
                let cap = Int(connByProvider[hm.provider]?.sessionBudgetUSD ?? HostedConnection.defaultSessionBudgetUSD)
                slots.append(DelegationSlot(
                    id: "api-\(hm.provider.rawValue)-\(hm.displayName)",
                    agent: .opencode,
                    model: hm.id,
                    label: "OpenCode · \(hm.displayName) ($\(cap) cap)",
                    roleHint: "low-cost bulk edits & parallel checks via \(hm.provider.displayName)",
                    meteredAPI: true
                ))
            }
        }

        return Array(slots.prefix(maxSubagents))
    }

    /// Generates the concise Agents-as-Tools delegation instructions appended to the Lead session's opening prompt.
    public static func delegationPromptBlock(for orch: SessionOrchestration) -> String {
        var lines: [String] = []
        // ONR-86: a managed Crew replaces the advice below with the one enforced door.
        if let p = orch.crew?.subagents, p.mode == .managed {
            lines += Delegation.brief(p)
        } else if orch.maxSubagents > 0, !orch.delegationRoster.isEmpty {
            let billing = orch.allowMeteredSubagents
                ? "Subscription seats + opted-in metered open-weight API models (respect per-session $ cap)."
                : "Subscription seats ONLY ($0 API; do NOT call metered API endpoints)."
            lines.append("Orchestration & Delegation (Agents-as-Tools, max \(orch.maxSubagents) helper models):")
            lines.append("- You are the Lead Planner accountable for the end-to-end deliverable.")
            lines.append("- When work cleanly splits into parallel slices or specialist checks, delegate via `run-agent` / `roof session` in isolated git worktrees (never edit the same files concurrently).")
            lines.append("- Billing guard: \(billing)")
            lines.append("- Authorized helper roster:")
            for slot in orch.delegationRoster {
                let modelTag = slot.model.map { " [\($0)]" } ?? ""
                lines.append("  * \(slot.label)\(modelTag) — \(slot.roleHint)")
            }
        }
        if orch.adversarialReviewEnabled, let rev = orch.reviewerAgent {
            lines.append("Adversarial Review Loop (automated by One Roof, up to \(orch.roundLimit) rounds):")
            lines.append("- When you finish with a diff, One Roof will automatically trigger a read-only cross-family adversarial review by \(rev.displayName).")
            // ONR-67 (owner 12-15): the parent waits for its review.
            lines.append("- Then STOP and WAIT: end your turn and do not start other work, commit more or push until One Roof sends you the review result.")
            lines.append("- If findings come back, fix them cleanly with evidence and tests; One Roof will re-verify until PASS or round \(orch.roundLimit). Never push or merge automatically.")
        }
        return lines.joined(separator: "\n")
    }

    /// Deterministic read-only adversarial review prompt for Round N.
    public static func reviewerPrompt(
        coderName: String,
        coderAgent: AgentKind,
        repoPath: String,
        objective: String,
        doneWhen: String,
        round: Int,
        maxRounds: Int,
        verdictPath: String,
        diffSummary: String,
        role: CompanionRole = .reviewer
    ) -> String {
        let doneLine = doneWhen.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "(none specified — verify correctness, regressions, edge cases, and tests)"
            : doneWhen
        // ONR-85: the companion's role (from companions.json) says what it is; the rules and verdict format stay One Roof's.
        let header = role.id == CompanionRole.reviewer.id ? "ADVERSARIAL REVIEW" : role.title.uppercased()
        return """
        \(header) — ROUND \(round) OF \(maxRounds) (READ-ONLY)

        \(role.instructions)
        You are checking the work of \(coderAgent.displayName) ("\(coderName)").
        Target repository: \(repoPath)
        Task objective: \(objective)
        Done when: \(doneLine)

        Current diff summary:
        \(diffSummary.isEmpty ? "(inspect `git status` and `git diff` directly in \(repoPath))" : diffSummary)

        Rules:
        1. READ-ONLY: Do NOT modify source files, do NOT commit, and do NOT push.
        2. Assume there is a real bug, missing edge case, broken invariant, missing/removed test, or scope leak until proven otherwise by reading the diff and running relevant checks.
        3. Cite exact `file:line` evidence for every finding. Do NOT nitpick style unless it causes a real bug or violates explicit repo rules.
        4. Write your final structured verdict to the EXACT file path below (create parent folders if needed):
           \(verdictPath)

        Required format of \(verdictPath):
        - Line 1 MUST be either `VERDICT: PASS` or `VERDICT: FINDINGS`
        - Line 2: `SUMMARY: <one concise sentence>`
        - If `VERDICT: FINDINGS`: list numbered actionable items with `file:line`, what is wrong, and the concrete check that proves it fixed.
        - If `VERDICT: PASS`: list the exact checks/files you verified.
        """
    }

    /// Parse a reviewer's `verdict.md` file deterministically (ONR-19: strict). The first non-empty line must be exactly
    /// `VERDICT: PASS` or `VERDICT: FINDINGS` and the next non-empty line must start with `SUMMARY:` (markdown `*`/`#`
    /// decoration is ignored). Anything else (`VERDICT: PASSING`, a PASS quoted in prose, a half-written file) is `.error`,
    /// which never marks a session passed.
    public static func parseVerdict(_ raw: String) -> (kind: ReviewVerdictKind, summary: String, body: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return (.error, "Empty verdict file", "") }
        func clean(_ line: String) -> String {
            line.replacingOccurrences(of: "*", with: "").replacingOccurrences(of: "#", with: "")
                .trimmingCharacters(in: .whitespaces)
        }
        let lines = trimmed.components(separatedBy: .newlines).map(clean).filter { !$0.isEmpty }
        let head = lines.first.map { $0.uppercased().replacingOccurrences(of: "VERDICT: ", with: "VERDICT:") } ?? ""
        let kind: ReviewVerdictKind
        switch head {
        case "VERDICT:PASS": kind = .pass
        case "VERDICT:FINDINGS": kind = .findings
        default: return (.error, "Malformed verdict: the first line must be exactly VERDICT: PASS or VERDICT: FINDINGS", trimmed)
        }
        guard lines.count >= 2, lines[1].uppercased().hasPrefix("SUMMARY:") else {
            return (.error, "Malformed verdict: SUMMARY: must follow the VERDICT line", trimmed)
        }
        var summary = String(lines[1].dropFirst("SUMMARY:".count)).trimmingCharacters(in: .whitespaces)
        if summary.isEmpty { summary = kind == .pass ? "Adversarial review passed" : "Findings reported by adversarial reviewer" }
        return (kind, summary, trimmed)
    }

    /// ONR-19: consume a verdict only once it is complete: the reviewer session has finished its turn, or the file has
    /// not changed for `settle` seconds (a reviewer that stays open after writing it).
    public static func verdictReady(reviewerFinished: Bool, modifiedAt: Date?, now: Date = Date(), settle: TimeInterval = 10) -> Bool {
        if reviewerFinished { return true }
        guard let m = modifiedAt else { return false }
        return now.timeIntervalSince(m) >= settle
    }

    /// ONR-163 (live crew test 2026-12-17): the lead is told to STOP and WAIT for the review result, but a PASS, or
    /// FINDINGS on the last allowed round (the owner decides), sent it nothing, so it waited forever ("static"). Now
    /// every settled round tells the lead its outcome.
    public static func coderSettledMessage(round: Int, maxRounds: Int, passed: Bool, summary: String,
                                           failed: Bool = false) -> String {
        let s = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        // ONR-166: a review that could not finish (a reviewer wrote nothing, ran out of usage) is not "findings".
        if failed {
            return """
            [One Roof Orchestrator · Adversarial Review Round \(round)/\(maxRounds) — REVIEW COULD NOT FINISH]

            \(s.isEmpty ? "A reviewer did not answer." : s)
            Nothing was found or approved. The owner decides whether to run the review again. Change nothing more until
            they answer, and do not push or merge.
            """
        }
        if passed {
            return """
            [One Roof Orchestrator · Adversarial Review Round \(round)/\(maxRounds) — PASS]

            The review passed\(s.isEmpty ? "." : ": " + s)
            You may finish this task. Do not push or merge.
            """
        }
        return """
        [One Roof Orchestrator · Adversarial Review Round \(round)/\(maxRounds) — FINDINGS, round limit reached]

        The review found issues\(s.isEmpty ? "." : ": " + s)
        This was the last round One Roof runs on its own: the owner decides what happens next. Change nothing more until
        they answer, and do not push or merge.
        """
    }

    /// Structured feedback message sent automatically into the live primary coding agent when a review returns FINDINGS.
    public static func coderFixPrompt(
        round: Int,
        maxRounds: Int,
        reviewerAgent: AgentKind,
        verdictBody: String
    ) -> String {
        let clipped = verdictBody.count > 4000 ? String(verdictBody.prefix(4000)) + "\n… (truncated; see review verdict file)" : verdictBody
        return """
        [One Roof Orchestrator · Adversarial Review Round \(round)/\(maxRounds) — FINDINGS from \(reviewerAgent.displayName)]

        The independent cross-family adversarial review found issues to address before sign-off:

        \(clipped)

        Please address each valid finding with concrete fixes and verification tests (if a finding is a false positive, explain briefly with file:line evidence). When you finish, One Roof will automatically run Round \(round + 1)/\(maxRounds) to verify. Do not push or merge.
        """
    }
}

/// ONR-19 · Content fingerprint of a repo's working state, stable across app launches (SHA-256, never `hashValue`).
/// It covers the session's own commits since the baseline, the full tracked patch against HEAD (staged + unstaged)
/// and each untracked file's content hash, so a fix with identical `--stat` counts still reads as new, an unchanged
/// tree reads as the same after a restart, and another session's commit in a shared checkout reads as nothing new.
public enum ReviewDiff {
    /// `head` is the list of this session's own commits since the baseline (see `ownCommits`), one per line.
    public static func fingerprint(head: String, trackedPatch: String, untracked: [String]) -> String {
        var h = SHA256()
        h.update(data: Data("head:\(head)\n".utf8))
        h.update(data: Data("patch:\(trackedPatch.utf8.count)\n".utf8))
        h.update(data: Data(trackedPatch.utf8))
        for line in untracked.sorted() { h.update(data: Data("\nuntracked:\(line)".utf8)) }
        return h.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// The commits (`<sha> <subject>` lines) that belong to this session: their subject names one of its keys (its
    /// ticket key, e.g. `ONR-19`, or its workstream tag, e.g. `[lab-oneroof-bugs]`). Another session's commit on a
    /// shared branch moves HEAD but is not this coder's deliverable. No keys = no commit can be attributed.
    ///
    /// ONR-129 (2026-12-17): several sessions share a project tag, so a tag alone claimed other sessions' commits. A commit
    /// made inside a One Roof session carries `One-Roof-Thread: <thread_id>` (the commit hook adds it from the session's
    /// ONEROOF_THREAD_ID); such a commit belongs to that session only. Logs read with `logFormat` carry the trailer after
    /// a tab; a `thread:<id>` entry in `keys` names this session's thread. Commits without the trailer keep the key rule.
    public static func ownCommits(_ log: [String], keys: [String]) -> [String] {
        let (thread, rest) = splitThread(keys)
        let ks = rest.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }
        return log.compactMap { raw -> String? in
            let (line, trailers) = splitTrailers(raw)
            if !trailers.isEmpty { return thread.map { trailers.contains($0) } == true ? line : nil }
            guard !ks.isEmpty else { return nil }
            let subject = line.split(separator: " ", maxSplits: 1).dropFirst().first.map { String($0).lowercased() } ?? ""
            return ks.contains { containsKey(subject, $0) } ? line : nil
        }
    }

    /// `git log --format` that adds the session trailer after a tab (empty when the commit has none).
    public static let logFormat = "%h %s%x09%(trailers:key=One-Roof-Thread,valueonly,separator=%x2C)"
    public static func threadKey(session: String) -> String { "thread:" + TraceIDs.threadId(session: session) }

    static func splitThread(_ keys: [String]) -> (String?, [String]) {
        let t = keys.first { $0.hasPrefix("thread:") }.map { String($0.dropFirst("thread:".count)).lowercased() }
        return (t, keys.filter { !$0.hasPrefix("thread:") })
    }

    static func splitTrailers(_ raw: String) -> (String, [String]) {
        guard let tab = raw.firstIndex(of: "\t") else { return (raw, []) }
        let t = raw[raw.index(after: tab)...].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }
        return (String(raw[..<tab]), t)
    }

    /// Review R2 #2 · a ticket key ("onr-5") matches only as a whole token, never inside "onr-56"; a bracketed workstream
    /// tag ("[onr-review-sessions]") carries its own edges and matches as written.
    static func containsKey(_ subject: String, _ key: String) -> Bool {
        if key.hasPrefix("[") { return subject.contains(key) }
        var from = subject.startIndex
        while let r = subject.range(of: key, range: from..<subject.endIndex) {
            let before = r.lowerBound == subject.startIndex ? nil : subject[subject.index(before: r.lowerBound)]
            let after = r.upperBound == subject.endIndex ? nil : subject[r.upperBound]
            let edge: (Character?) -> Bool = { c in c.map { !($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") } ?? true }
            if edge(before) && edge(after) { return true }
            from = r.upperBound
        }
        return false
    }

    /// ONR-65 review R1 #3 · the commits since the baseline that are this session's work: those carrying its keys;
    /// with no keys to tell, every one (reviewing other sessions' commits beats reviewing nothing, which is what a
    /// keyless session got: R1's Codex PASS covered an empty scope).
    public static func deliverableCommits(_ log: [String], keys: [String]) -> [String] {
        let (thread, rest) = splitThread(keys)
        let hasKeys = rest.contains { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        if hasKeys { return ownCommits(log, keys: keys) }
        // ONR-129: no keys: every commit, except those another session's trailer names.
        return log.compactMap { raw -> String? in
            let (line, trailers) = splitTrailers(raw)
            guard !line.isEmpty else { return nil }
            if !trailers.isEmpty { return thread.map { trailers.contains($0) } == true ? line : nil }
            return line
        }
    }

    /// Something to review: uncommitted edits, or this session's own commits. A HEAD moved only by other sessions'
    /// commits is not (review R1 #3b: a clean repo another session committed to started a round).
    public static func hasDeliverable(dirty: Bool, own: [String]) -> Bool { dirty || !own.isEmpty }

    /// ONR-83 review R2 #2 · the keys that claim a worktree for a session: its ticket when it has one (two sessions of
    /// one workstream never claim each other's worktrees), else its workstream tag.
    public static func worktreeKeys(ticket: String?, workstream: String?) -> [String] {
        if let t = ticket?.trimmingCharacters(in: .whitespaces), !t.isEmpty { return [t] }
        return commitKeys(ticket: nil, workstream: workstream)
    }

    /// The keys a session's commits carry: its ticket key and its workstream code as a `[tag]`.
    public static func commitKeys(ticket: String?, workstream: String?) -> [String] {
        var keys: [String] = []
        if let t = ticket, !t.isEmpty { keys.append(t) }
        if let w = workstream, !w.isEmpty { keys.append("[\(w.lowercased())]") }
        return keys
    }

    /// The coder produced something new to review: the tree differs from the pre-work baseline and from the last
    /// reviewed state. With no baseline (a session saved before ONR-19) any non-empty fingerprint counts, as before.
    public static func isNewDeliverable(current: String, baseline: String?, lastReviewed: String?) -> Bool {
        guard !current.isEmpty else { return false }
        if let b = baseline, current == b { return false }
        return current != lastReviewed
    }
}

extension String {
    /// `self`, or `fallback` when empty.
    func nonEmptyOr(_ fallback: String) -> String { isEmpty ? fallback : self }
}

import Foundation

/// ONR-202 · "last call and continue": a NEW session that carries on where another one stopped, with the same setup.
///
/// The setup is what the owner chose for the work: the lead (agent, seat, model, open-weight connection, permission mode,
/// extra arguments), where it runs, its issue, and the review and delegation set-up (reviewers, rounds, engine, Crew,
/// helpers). The run is what happened in the old session: its rounds, review phase, baselines, verdicts, engine
/// decisions, written files, conversation. The continuation copies the setup, starts the run fresh, and opens with the
/// handoff the last call wrote. Overrides swap the lead or the reviewer.
public struct ContinueOverrides: Equatable, Sendable {
    /// A different lead. Its seat, model, connection, permission mode and arguments then come from `account`/`model`
    /// here or from the app's defaults for that agent, never from the old lead.
    public var agent: AgentKind?
    public var model: String?
    public var account: String?
    /// A different reviewer (`noReview` turns the review loop off instead).
    public var reviewer: AgentKind?
    public var reviewerModel: String?
    public var noReview: Bool
    public var name: String?
    public var folder: String?

    public init(agent: AgentKind? = nil, model: String? = nil, account: String? = nil, reviewer: AgentKind? = nil,
                reviewerModel: String? = nil, noReview: Bool = false, name: String? = nil, folder: String? = nil) {
        self.agent = agent; self.model = model; self.account = account; self.reviewer = reviewer
        self.reviewerModel = reviewerModel; self.noReview = noReview; self.name = name; self.folder = folder
    }

    /// True when the lead changes, so everything tied to the old lead is left for the app to choose again.
    public func changesLead(from src: AgentKind) -> Bool { agent.map { $0 != src } ?? false }
}

public enum SessionContinuation {
    public struct Refusal: Error, Equatable, Sendable {
        public let message: String
        public init(_ message: String) { self.message = message }
    }

    /// The name a continuation gets when none is given: the old name with " · continued" (once, not stacked).
    public static func continuedName(_ old: String) -> String {
        let base = old.replacingOccurrences(of: " · continued", with: "")
        return base + " · continued"
    }

    /// The review and delegation setup of `src`, with every trace of its run removed, as a new session starts it.
    public static func freshOrchestration(_ src: SessionOrchestration, initialCommit: String?) -> SessionOrchestration {
        var o = src
        o.reviewPhase = o.adversarialReviewEnabled ? .awaitingDeliverable : .inactive
        o.currentRound = 0
        o.changeStartRound = nil
        o.changeCount = nil
        o.rounds = []
        o.activeReviewerSessionId = nil
        o.activeVerdictPath = nil
        o.initialCommit = initialCommit
        o.lastReviewedFingerprint = nil
        o.baselineRepo = nil
        o.baselineFingerprint = nil
        o.baselineHead = nil
        o.reviewBaselines = nil
        o.goOnWithVerdictsInHand = nil
        o.standbyStartedAt = nil
        o.engineDecisions = nil
        o.engineNotice = nil
        return o
    }

    /// The continuation of `src`. `opening` is the handoff (the new session's opening message). Refused when it is
    /// empty, or when an override makes the lead review itself.
    /// The most continuations one chain may ask for: a chain always ends (owner 2026-12-19; raised from 10 to 100,
    /// owner 2026-12-22, for long port chains like RUN-STUDIO-PORT).
    public static let maxChain = 100

    /// `chainLeft`: how many more continuations the NEW session may start after its own work (0 = it ends the chain
    /// with a plain last call). Recorded in its notes so the owner sees where the chain is.
    /// `roles`: the companion roles (which ones check each change); the app's config by default.
    public static func make(from src: Session, opening: String, overrides ov: ContinueOverrides = ContinueOverrides(),
                            chainLeft: Int = 0, initialCommit: String? = nil, now: Date = Date(),
                            roles: [CompanionRole] = CompanionRoles.load()) -> Result<Session, Refusal> {
        guard (0..<maxChain).contains(chainLeft) else {
            return .failure(Refusal("A chain can continue at most \(maxChain) times."))
        }
        let text = opening.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return .failure(Refusal("Give the new session its opening message (the handoff).")) }
        let lead = ov.agent ?? src.agent
        let newLead = ov.changesLead(from: src.agent)
        var s = Session(
            name: (ov.name?.isEmpty == false ? ov.name! : continuedName(src.name)),
            agent: lead,
            account: ov.account ?? (newLead ? nil : src.account),
            repoPath: ov.folder ?? src.repoPath,
            workstream: src.workstream,
            objective: src.objective,
            openingMessage: text,
            tags: src.tags,
            lifecycle: .next,
            createdAt: now,
            startInRepo: src.startInRepo,
            agentArgs: newLead ? [] : src.agentArgs,
            model: ov.model ?? (newLead ? nil : src.model),
            hostedConnectionID: newLead ? nil : src.hostedConnectionID,
            icon: src.icon,
            color: src.color,
            ticket: src.ticket,
            ticketId: src.ticketId,
            ticketTeam: src.ticketTeam
        )
        s.moreTickets = src.moreTickets
        s.workFolder = src.workFolder
        s.fenceRole = src.fenceRole
        if !newLead {
            s.permissionMode = src.permissionMode
            s.permissionFlags = src.permissionFlags
        }
        s.notes = "Continues \(src.name) (\(src.id)). " + (chainLeft > 0
            ? "Chain: it may continue \(chainLeft) more time\(chainLeft == 1 ? "" : "s") after its own work."
            : "Chain: this is the last session; it ends with a plain last call.")
        // Review R2 #2: a session without a review set-up still gets the reviewer the owner names.
        guard var o = src.orchestration.map({ freshOrchestration($0, initialCommit: initialCommit) })
                ?? ov.reviewer.flatMap({ r in ov.noReview ? nil : SessionOrchestration(
                    adversarialReviewEnabled: true, reviewerAgent: r, reviewerModel: ov.reviewerModel,
                    reviewPhase: .awaitingDeliverable, initialCommit: initialCommit) }) else {
            return .success(s)
        }
        applyReviewOverrides(&o, ov, roles: roles)
        if o.adversarialReviewEnabled, o.reviewerAgent == lead, o.crew == nil {
            return .failure(Refusal("\(lead.displayName) would review its own work: choose another reviewer."))
        }
        if o.dualReview == true, o.secondReviewerAgent == lead, o.crew == nil {
            return .failure(Refusal("\(lead.displayName) would be its own second reviewer: choose another one."))
        }
        // Review R2 #1: with a Crew, its per-change companions are the reviewers (the runtime reads only them).
        if o.adversarialReviewEnabled, let crew = o.crew {
            let each = crew.eachChange(roles: roles)
            if ov.reviewer == lead || (!each.isEmpty && each.allSatisfy { $0.agent == lead }) {
                return .failure(Refusal("\(lead.displayName) would review its own work: choose another reviewer."))
            }
        }
        s.orchestration = o
        return .success(s)
    }

    /// The owner's reviewer overrides, applied to the legacy fields AND to the Crew (Review R2 #1: a Crew session's
    /// rounds start only its per-change companions, so changing `reviewerAgent` alone would change nothing).
    static func applyReviewOverrides(_ o: inout SessionOrchestration, _ ov: ContinueOverrides, roles: [CompanionRole]) {
        if ov.noReview {
            o.adversarialReviewEnabled = false
            o.reviewPhase = .inactive
            if o.crew != nil { o.crew!.companions = [] }   // no companion checks anything any more
            return
        }
        if let r = ov.reviewer {
            o.adversarialReviewEnabled = true
            o.reviewPhase = .awaitingDeliverable
            o.reviewerAgent = r
            o.reviewerModel = ov.reviewerModel
            if o.secondReviewerAgent == r { o.secondReviewerAgent = nil; o.dualReview = false }
            if var crew = o.crew {
                let perChange = crew.companions.indices.filter {
                    CompanionRoles.role(crew.companions[$0].role, in: roles).trigger == .eachChange
                }
                if let first = perChange.first {
                    crew.companions[first].agent = r
                    crew.companions[first].model = ov.reviewerModel
                    // one companion per agent: drop a later per-change companion that is now the same agent
                    let dup = Set(perChange.dropFirst().filter { crew.companions[$0].agent == r })
                    crew.companions = crew.companions.enumerated().filter { !dup.contains($0.offset) }.map(\.element)
                } else {
                    crew.companions.append(Companion(role: "reviewer", agent: r, model: ov.reviewerModel))
                }
                o.crew = crew
            }
        } else if let m = ov.reviewerModel {
            o.reviewerModel = m
            if var crew = o.crew, let first = crew.companions.indices.first(where: {
                CompanionRoles.role(crew.companions[$0].role, in: roles).trigger == .eachChange
            }) {
                crew.companions[first].model = m
                o.crew = crew
            }
        }
    }

    /// One line saying what the continuation runs as (the answer to a dry run and to a start).
    public static func summary(_ s: Session, roles: [CompanionRole] = CompanionRoles.load()) -> String {
        var lead = s.agent.displayName
        if let m = s.model, !m.isEmpty { lead += " · \(m)" }
        if let a = s.account, !a.isEmpty { lead += " · \(a)" }
        var parts = ["lead \(lead)"]
        if let o = s.orchestration {
            let rounds = "\(o.maxReviewRounds) round\(o.maxReviewRounds == 1 ? "" : "s") per change"
            if let crew = o.crew {
                // Review R2 #1: what a round really starts (the Crew's per-change companions), not the legacy field.
                let each = crew.eachChange(roles: roles).filter { $0.agent != s.agent }
                if o.adversarialReviewEnabled, !each.isEmpty {
                    let names = each.map { $0.displayName + (($0.model ?? "").isEmpty ? "" : " · \($0.model!)") }
                    parts.append("reviewer\(each.count == 1 ? "" : "s") \(names.joined(separator: " + ")), \(crew.roundsPerChange) round\(crew.roundsPerChange == 1 ? "" : "s") per change")
                } else {
                    parts.append("no review")
                }
                let others = crew.companions.count - crew.eachChange(roles: roles).count
                if others > 0 { parts.append("\(others) other companion\(others == 1 ? "" : "s")") }
            } else if o.adversarialReviewEnabled, let r = o.reviewerAgent {
                var rev = r.displayName + (o.reviewerModel.map { " · \($0)" } ?? "")
                if o.dualReview == true, let r2 = o.secondReviewerAgent { rev += " + \(r2.displayName)" }
                parts.append("reviewer \(rev), \(rounds)")
            } else {
                parts.append("no review")
            }
            if o.maxSubagents > 0 { parts.append("up to \(o.maxSubagents) helper\(o.maxSubagents == 1 ? "" : "s")") }
            if let e = o.engine { parts.append("engine \(e)") }
        }
        if let p = s.permissionMode { parts.append("permissions \(p.rawValue)") }
        parts.append("in \((s.repoPath as NSString).abbreviatingWithTildeInPath)")
        return parts.joined(separator: " · ")
    }
}

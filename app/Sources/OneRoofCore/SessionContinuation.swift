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
    /// The most continuations one chain may ask for: a chain always ends (owner 2026-12-19).
    public static let maxChain = 10

    /// `chainLeft`: how many more continuations the NEW session may start after its own work (0 = it ends the chain
    /// with a plain last call). Recorded in its notes so the owner sees where the chain is.
    public static func make(from src: Session, opening: String, overrides ov: ContinueOverrides = ContinueOverrides(),
                            chainLeft: Int = 0, initialCommit: String? = nil, now: Date = Date()) -> Result<Session, Refusal> {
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
        guard var o = src.orchestration.map({ freshOrchestration($0, initialCommit: initialCommit) }) else {
            return .success(s)
        }
        if ov.noReview {
            o.adversarialReviewEnabled = false
            o.reviewPhase = .inactive
        } else if let r = ov.reviewer {
            o.adversarialReviewEnabled = true
            o.reviewPhase = .awaitingDeliverable
            o.reviewerAgent = r
            o.reviewerModel = ov.reviewerModel
            if o.secondReviewerAgent == r { o.secondReviewerAgent = nil; o.dualReview = false }
        } else if let m = ov.reviewerModel {
            o.reviewerModel = m
        }
        if o.adversarialReviewEnabled, o.reviewerAgent == lead {
            return .failure(Refusal("\(lead.displayName) would review its own work: choose another reviewer."))
        }
        if o.dualReview == true, o.secondReviewerAgent == lead {
            return .failure(Refusal("\(lead.displayName) would be its own second reviewer: choose another one."))
        }
        s.orchestration = o
        return .success(s)
    }

    /// One line saying what the continuation runs as (the answer to a dry run and to a start).
    public static func summary(_ s: Session) -> String {
        var lead = s.agent.displayName
        if let m = s.model, !m.isEmpty { lead += " · \(m)" }
        if let a = s.account, !a.isEmpty { lead += " · \(a)" }
        var parts = ["lead \(lead)"]
        if let o = s.orchestration {
            if o.adversarialReviewEnabled, let r = o.reviewerAgent {
                var rev = r.displayName + (o.reviewerModel.map { " · \($0)" } ?? "")
                if o.dualReview == true, let r2 = o.secondReviewerAgent { rev += " + \(r2.displayName)" }
                parts.append("reviewer \(rev), \(o.maxReviewRounds) round\(o.maxReviewRounds == 1 ? "" : "s") per change")
            } else {
                parts.append("no review")
            }
            if let c = o.crew, !c.companions.isEmpty { parts.append("\(c.companions.count) companion\(c.companions.count == 1 ? "" : "s")") }
            if o.maxSubagents > 0 { parts.append("up to \(o.maxSubagents) helper\(o.maxSubagents == 1 ? "" : "s")") }
            if let e = o.engine { parts.append("engine \(e)") }
        }
        if let p = s.permissionMode { parts.append("permissions \(p.rawValue)") }
        parts.append("in \((s.repoPath as NSString).abbreviatingWithTildeInPath)")
        return parts.joined(separator: " · ")
    }
}

import Foundation

// ONR-REVIEW-SESSIONS (owner 2026-12-14) · pure logic for review sessions you can see, steer and close:
//   SessionTree          every session a parent started (ONR-47: closing the parent closes them all)
//   ReviewSessionPolicy  when a review round reuses its reviewer vs. opens a new session, and why (ONR-44)
//   ReviewMerge          two reviewers at once: one round verdict from both (ONR-48)
//   ReviewFold           the review sessions under a parent fold to one line in the session list (ONR-45)
//   AgentTrace           who started whom and what passed between them, for Agent Analysis (ONR-46)
// Decision record: docs/decisions/20261214_01_review-sessions.md

// MARK: - Session tree (ONR-47)

public enum SessionTree {
    /// Every session under `root` (children, their children, …), nearest first. Cycle-safe; `root` is never included.
    public static func descendants(of root: String, parents: [(id: String, parent: String?)]) -> [String] {
        var children: [String: [String]] = [:]
        for p in parents { if let parent = p.parent, parent != p.id { children[parent, default: []].append(p.id) } }
        var out: [String] = [], seen: Set<String> = [root], queue = [root]
        while !queue.isEmpty {
            let next = queue.removeFirst()
            for c in children[next] ?? [] where !seen.contains(c) {
                seen.insert(c); out.append(c); queue.append(c)
            }
        }
        return out
    }

    /// The top of `id`'s tree (the session nobody started), cycle-safe.
    public static func root(of id: String, parentOf: [String: String]) -> String {
        var cur = id, seen: Set<String> = [id]
        while let p = parentOf[cur], !seen.contains(p) { seen.insert(p); cur = p }
        return cur
    }
}

// MARK: - When a review needs its own session (ONR-44)

/// Why a review round opened a new reviewer session instead of continuing with the reviewer it already has.
public enum ReviewSessionReason: String, Codable, Equatable, Sendable, CaseIterable {
    case firstRound, reviewerGone, differentVendor, newScope, contextFull, deadlock, ownerAsked
    /// Review R6 #3: the Crew asks for a model the live reviewer is not running.
    case differentModel
    /// ONR-171: the reviewer cannot write its verdict (its fence blocks its own verdict folder, or its last round
    /// finished without a verdict file), so reusing it would only lose the next verdict too.
    case cannotWriteVerdict

    public var label: String {
        switch self {
        case .firstRound: return "first review of this task"
        case .reviewerGone: return "the previous reviewer session ended"
        case .differentVendor: return "a different reviewer was chosen"
        case .newScope: return "the work under review changed scope"
        case .contextFull: return "the reviewer already did \(ReviewSessionPolicy.maxRoundsPerReviewerSession) rounds (fresh context)"
        case .deadlock: return "the same findings came back twice (fresh judge)"
        case .ownerAsked: return "you asked for a fresh reviewer"
        case .differentModel: return "a different model was chosen for this reviewer"
        case .cannotWriteVerdict: return "the previous reviewer could not write its verdict (fresh fence)"
        }
    }
}

public enum ReviewSessionDecision: Equatable, Sendable {
    /// Send the next round to this reviewer session (the same agent goes back and forth with the coder).
    case reuse(sessionId: String)
    case newSession(ReviewSessionReason)

    public var note: String {
        switch self {
        case .reuse: return "same reviewer, next round"
        case .newSession(let r): return "new reviewer session: \(r.label)"
        }
    }
}

/// The rules (decision 20261214_01): one reviewer thread per task, continued round after round. A new reviewer
/// session only when one of `ReviewSessionReason` applies; the reason is recorded on the round and shown.
public enum ReviewSessionPolicy {
    /// Rounds one reviewer session may run before its context is treated as full.
    public static let maxRoundsPerReviewerSession = 3

    public struct Input: Equatable, Sendable {
        public var reviewerSessionId: String?
        public var reviewerAlive: Bool
        public var reviewerAgent: AgentKind?
        public var wantedAgent: AgentKind
        public var roundsWithReviewer: Int
        public var deadlocked: Bool
        public var scopeChanged: Bool
        public var ownerAskedFresh: Bool
        /// Review R6 #3: the model the live reviewer runs, and the one the Crew asks for (nil: no particular model).
        public var reviewerModel: String?
        public var wantedModel: String?
        /// ONR-171: the live reviewer cannot write its verdict (see `ReviewSessionReason.cannotWriteVerdict`).
        public var cannotWriteVerdict: Bool

        public init(reviewerSessionId: String?, reviewerAlive: Bool, reviewerAgent: AgentKind?, wantedAgent: AgentKind,
                    roundsWithReviewer: Int, deadlocked: Bool = false, scopeChanged: Bool = false, ownerAskedFresh: Bool = false,
                    reviewerModel: String? = nil, wantedModel: String? = nil, cannotWriteVerdict: Bool = false) {
            self.cannotWriteVerdict = cannotWriteVerdict
            self.reviewerSessionId = reviewerSessionId; self.reviewerAlive = reviewerAlive; self.reviewerAgent = reviewerAgent
            self.wantedAgent = wantedAgent; self.roundsWithReviewer = roundsWithReviewer; self.deadlocked = deadlocked
            self.scopeChanged = scopeChanged; self.ownerAskedFresh = ownerAskedFresh
            self.reviewerModel = reviewerModel; self.wantedModel = wantedModel
        }
    }

    public static func decide(_ i: Input) -> ReviewSessionDecision {
        if i.ownerAskedFresh { return .newSession(.ownerAsked) }
        guard let sid = i.reviewerSessionId else { return .newSession(.firstRound) }
        if !i.reviewerAlive { return .newSession(.reviewerGone) }
        if i.cannotWriteVerdict { return .newSession(.cannotWriteVerdict) }
        if let a = i.reviewerAgent, a != i.wantedAgent { return .newSession(.differentVendor) }
        if let w = i.wantedModel?.trimmingCharacters(in: .whitespaces), !w.isEmpty, (i.reviewerModel ?? "") != w {
            return .newSession(.differentModel)
        }
        if i.scopeChanged { return .newSession(.newScope) }
        // ONR-56 (owner 12-15, supersedes the per-task part of 20261214_01): the reviewer stays with the conversation.
        // Rounds used and repeated findings no longer open a new session; the owner's "fresh reviewer" still does.
        // `.contextFull` and `.deadlock` stay in the enum so older round records still decode.
        return .reuse(sessionId: sid)
    }

    /// ONR-56 · The standing reviewer of `agent` for one primary, across every review run: a live review session of
    /// that agent the primary started (newest round first, then any live child), else the newest one on record (so the
    /// round says "the previous reviewer session ended" rather than "first review").
    public struct Child: Equatable, Sendable {
        public var id: String
        public var agent: AgentKind
        public var isReview: Bool
        public var alive: Bool
        public var startedAt: Date?
        public init(id: String, agent: AgentKind, isReview: Bool, alive: Bool, startedAt: Date? = nil) {
            self.id = id; self.agent = agent; self.isReview = isReview; self.alive = alive; self.startedAt = startedAt
        }
    }

    public static func standingReviewer(for agent: AgentKind, rounds: [ReviewRoundRecord], children: [Child]) -> String? {
        let byId = Dictionary(children.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var onRecord: [String] = []
        for r in rounds.reversed() {
            let parts = r.reviewers ?? [ReviewerVerdict(agent: r.reviewerAgent, sessionId: r.reviewerSessionId, verdictPath: "")]
            for p in parts where p.agent == agent { if let sid = p.sessionId, !onRecord.contains(sid) { onRecord.append(sid) } }
        }
        if let live = onRecord.first(where: { byId[$0]?.alive == true }) { return live }
        let liveKids = children.filter { $0.isReview && $0.agent == agent && $0.alive }
            .sorted { ($0.startedAt ?? .distantPast) > ($1.startedAt ?? .distantPast) }
        if let k = liveKids.first { return k.id }
        return onRecord.first
    }

    /// The last two finished rounds by this reviewer both came back FINDINGS with the same summary.
    public static func isDeadlocked(_ rounds: [ReviewRoundRecord], reviewer: AgentKind) -> Bool {
        let mine = rounds.filter { $0.reviewerAgent == reviewer && $0.verdict == .findings }.suffix(2)
        guard mine.count == 2, let a = mine.first, let b = mine.last else { return false }
        let norm = { (s: String) in s.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) }
        return !norm(a.summary).isEmpty && norm(a.summary) == norm(b.summary)
    }

    /// ONR-171 · the newest round `sessionId` took part in ended without its verdict file (it reviewed, but the write
    /// was refused or never happened). A usage-limit outage is not this: it waits for the reset instead.
    public static func lostLastVerdict(by sessionId: String, in rounds: [ReviewRoundRecord]) -> Bool {
        for r in rounds.reversed() {
            if let part = (r.reviewers ?? []).last(where: { $0.sessionId == sessionId }) { return part.lostVerdict == true }
        }
        return false
    }

    /// How many rounds `sessionId` has reviewed so far (the reviewers listed on each round, or the round's own id).
    public static func roundsReviewed(by sessionId: String, in rounds: [ReviewRoundRecord]) -> Int {
        rounds.filter { r in r.reviewerSessionId == sessionId || (r.reviewers ?? []).contains { $0.sessionId == sessionId } }.count
    }
}

// MARK: - Two reviewers at once (ONR-48)

/// One reviewer's part of a round (two-reviewer rounds have two).
public struct ReviewerVerdict: Codable, Equatable, Identifiable, Sendable {
    public var id: String { verdictPath }
    public var agent: AgentKind
    public var sessionId: String?
    public var verdictPath: String
    public var verdict: ReviewVerdictKind
    public var summary: String
    public var details: String
    /// Why this reviewer's session was reused or opened (ReviewSessionDecision.note).
    public var sessionNote: String?
    /// ONR-171: the reviewer finished without writing its verdict file (nil on rounds recorded before).
    public var lostVerdict: Bool?

    public init(agent: AgentKind, sessionId: String?, verdictPath: String, verdict: ReviewVerdictKind = .pending,
                summary: String = "", details: String = "", sessionNote: String? = nil) {
        self.agent = agent; self.sessionId = sessionId; self.verdictPath = verdictPath; self.verdict = verdict
        self.summary = summary; self.details = details; self.sessionNote = sessionNote
    }
}

public enum ReviewMerge {
    /// The second reviewer for a two-reviewer round: a vendor different from the coder and from the first reviewer,
    /// else any other enabled agent, else none (the round runs with one reviewer).
    /// Claude review 2026-12-17 #4: a second reviewer saved before "No waiting" was turned on is used only while it can
    /// still be fenced; otherwise the fence-aware pick.
    public static func savedOrPicked(_ saved: AgentKind?, coder: AgentKind, first: AgentKind, enabled: [AgentKind], fenced: Bool) -> AgentKind? {
        if let saved, !fenced || RoleProfile.companion(agent: saved, leadTree: "/", scratch: "/", verdictFolder: "/").unavailable == nil {
            return saved
        }
        return secondReviewer(coder: coder, first: first, enabled: enabled, fenced: fenced)
    }

    public static func secondReviewer(coder: AgentKind, first: AgentKind, enabled: [AgentKind], fenced: Bool = false) -> AgentKind? {
        let order: [AgentKind] = [.codex, .claude, .agy, .kimi]
        // ONR-165: under "No waiting: trust and fences" only agents One Roof can fence read-only.
        let pool = order.filter { enabled.contains($0) && $0 != first && $0 != coder
            && (!fenced || RoleProfile.companion(agent: $0, leadTree: "/", scratch: "/", verdictFolder: "/").unavailable == nil) }
        return pool.first { $0.vendorFamily != coder.vendorFamily && $0.vendorFamily != first.vendorFamily }
            ?? pool.first { $0.vendorFamily != coder.vendorFamily }
            ?? pool.first
    }

    /// `file:line` references in a verdict body (how two reviewers' findings are matched).
    public static func locations(_ body: String) -> Set<String> {
        let re = try! NSRegularExpression(pattern: #"[A-Za-z0-9_./+-]+\.[A-Za-z0-9]+:\d+"#)
        let ns = body as NSString
        return Set(re.matches(in: body, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range) })
    }

    /// One verdict for the round. FINDINGS if any reviewer found something; else ERROR if any reviewer failed; else
    /// PASS only when every reviewer passed; PENDING while any reviewer is still out.
    public static func combine(_ parts: [ReviewerVerdict]) -> (kind: ReviewVerdictKind, summary: String, body: String) {
        guard !parts.isEmpty else { return (.error, "No reviewer verdicts", "") }
        if parts.count == 1, let p = parts.first { return (p.verdict, p.summary, p.details) }
        let kinds = parts.map(\.verdict)
        let kind: ReviewVerdictKind = kinds.contains(.pending) ? .pending
            : kinds.contains(.findings) ? .findings : kinds.contains(.error) ? .error : .pass
        let summary: String
        if kind == .pass { summary = "All \(parts.count) reviewers passed (" + parts.map { $0.agent.displayName }.joined(separator: ", ") + ")" }
        else { summary = parts.map { "\($0.agent.displayName): \($0.verdict.rawValue.uppercased())" }.joined(separator: " · ") }
        var lines: [String] = []
        let finders = parts.filter { $0.verdict == .findings }
        if finders.count >= 2 {
            let shared = finders.map { locations($0.details) }.reduce(locations(finders[0].details)) { $0.intersection($1) }
            if !shared.isEmpty { lines.append("Raised by more than one reviewer: " + shared.sorted().joined(separator: ", ")) }
        }
        for p in parts {
            lines.append("### \(p.agent.displayName) — \(p.verdict.rawValue.uppercased())")
            lines.append(p.details.isEmpty ? p.summary : p.details)
        }
        return (kind, summary, lines.joined(separator: "\n\n"))
    }
}

// MARK: - Fold the review sessions in the session list (ONR-45)

public enum RailEntry: Identifiable, Equatable, Sendable {
    case row(BoardItem)
    /// The review sessions under `parent`, folded to one line (or the open header above them when expanded).
    case reviews(parent: String, items: [BoardItem], expanded: Bool)

    public var id: String {
        switch self {
        case .row(let i): return i.id
        case .reviews(let p, _, _): return "reviews:" + p
        }
    }
}

public enum ReviewFold {
    public static func isReview(_ s: Session) -> Bool { s.tags.contains("review") }

    /// Review R3 · the reviewers of `parent` listed in this section's rows (what its tree shows and its pill counts).
    public static func sectionReviewers(of parent: String, in rows: [BoardItem]) -> [BoardItem] {
        rows.filter { isReview($0.session) && $0.session.parentSessionId == parent }
    }

    /// ONR-55 review R1 #4 · a row is drawn indented only when its parent is listed in the SAME section (same window,
    /// group, status, filter); a parent that exists elsewhere (Exited, another window, filtered out) does not count.
    public static func isIndented(parentId: String?, listed: Set<String>) -> Bool {
        guard let p = parentId else { return false }
        return listed.contains(p)
    }

    /// The rows of one list section with each parent's review sessions folded to one entry right under the parent
    /// (expanded: the entry, then the review rows). A review whose parent is not in the section stays a plain row.
    public static func entries(_ rows: [BoardItem], expanded: Set<String>) -> [RailEntry] {
        let ids = Set(rows.map(\.id))
        var reviewsOf: [String: [BoardItem]] = [:]
        for r in rows where isReview(r.session) {
            if let p = r.session.parentSessionId, ids.contains(p) { reviewsOf[p, default: []].append(r) }
        }
        var out: [RailEntry] = []
        for r in rows {
            if isReview(r.session), let p = r.session.parentSessionId, reviewsOf[p] != nil { continue }
            out.append(.row(r))
            if let revs = reviewsOf[r.id] {
                let open = expanded.contains(r.id)
                out.append(.reviews(parent: r.id, items: revs, expanded: open))
                if open { out.append(contentsOf: revs.map { .row($0) }) }
            }
        }
        return out
    }

    /// One line for the folded entry: "Reviews · 2 sessions · round 3/3 · FINDINGS".
    public static func summary(items: [BoardItem], orchestration: SessionOrchestration?) -> String {
        var parts = ["Reviews", "\(items.count) session\(items.count == 1 ? "" : "s")"]
        let working = items.filter { $0.status == .running }.count
        if working > 0 { parts.append("\(working) working") }
        if let o = orchestration, o.currentRound > 0 {
            if (o.changeCount ?? 1) > 1 { parts.append("change \(o.changeCount ?? 1)") }
            parts.append("round \(o.roundsThisChange)/\(o.roundLimit)")
            if let last = o.rounds.last { parts.append(last.verdict.rawValue.uppercased()) }
        }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Agent Analysis (ONR-46)

public enum TraceRole: String, Equatable, Sendable {
    case primary, subagent, reviewer, terminal
    public var label: String {
        switch self {
        case .primary: return "Primary"
        case .subagent: return "Sub-agent"
        case .reviewer: return "Reviewer"
        case .terminal: return "Terminal"
        }
    }
}

public struct TraceNode: Identifiable, Equatable, Sendable {
    public var id: String
    public var parentId: String?
    public var depth: Int
    public var name: String
    public var agent: AgentKind
    public var role: TraceRole
    public var status: SessionStatus
    public var startedAt: Date
    /// Review rounds this session took part in, e.g. "R1 FINDINGS · R2 PASS".
    public var rounds: String
}

public struct TraceEvent: Identifiable, Equatable, Sendable {
    public enum Kind: String, Equatable, Sendable { case started, reviewAsked, verdict, findingsSent }
    public var id: String
    public var at: Date
    public var kind: Kind
    public var from: String
    public var to: String
    public var text: String
}

public struct AgentTraceReport: Equatable, Sendable {
    public var rootId: String
    public var nodes: [TraceNode]
    public var events: [TraceEvent]
    /// Rounds · reviewers · findings raised vs. rounds passed, for the header.
    public var rounds: Int
    public var reviewerSessions: Int
    public var findingsRounds: Int
    public var passed: Bool
}

public enum AgentTrace {
    public static func role(_ s: Session, isRoot: Bool) -> TraceRole {
        if isRoot { return .primary }
        if ReviewFold.isReview(s) { return .reviewer }
        return s.agent.isAgent ? .subagent : .terminal
    }

    /// The whole tree `id` belongs to (from its root), depth-first, plus a timeline built from each session's start
    /// and the root's review rounds (asked → verdict → findings sent back).
    public static func build(around id: String, items: [BoardItem], includeTerminals: Bool = false) -> AgentTraceReport {
        let byId = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var parentOf: [String: String] = [:]
        for i in items { if let p = i.session.parentSessionId, byId[p] != nil { parentOf[i.id] = p } }
        let rootId = SessionTree.root(of: id, parentOf: parentOf)
        var kids: [String: [BoardItem]] = [:]
        for i in items { if let p = parentOf[i.id] { kids[p, default: []].append(i) } }
        let orch = byId[rootId]?.session.orchestration
        func roundsText(_ sid: String) -> String {
            guard let o = orch else { return "" }
            return o.rounds.compactMap { r -> String? in
                if let v = (r.reviewers ?? []).first(where: { $0.sessionId == sid }) { return "R\(r.round) \(v.verdict.rawValue.uppercased())" }
                return r.reviewerSessionId == sid ? "R\(r.round) \(r.verdict.rawValue.uppercased())" : nil
            }.joined(separator: " · ")
        }
        var nodes: [TraceNode] = [], seen: Set<String> = []
        func walk(_ i: BoardItem, depth: Int) {
            guard !seen.contains(i.id) else { return }
            seen.insert(i.id)
            let r = role(i.session, isRoot: i.id == rootId)
            if r != .terminal || includeTerminals {
                nodes.append(TraceNode(id: i.id, parentId: parentOf[i.id], depth: depth, name: i.session.name,
                                       agent: i.session.agent, role: r, status: i.status, startedAt: i.session.createdAt,
                                       rounds: roundsText(i.id)))
            }
            for c in (kids[i.id] ?? []).sorted(by: { $0.session.createdAt < $1.session.createdAt }) { walk(c, depth: depth + 1) }
        }
        if let root = byId[rootId] { walk(root, depth: 0) }

        var events: [TraceEvent] = []
        for n in nodes where n.parentId != nil {
            events.append(TraceEvent(id: "start:\(n.id)", at: n.startedAt, kind: .started, from: n.parentId ?? rootId, to: n.id,
                                     text: "\(n.role.label) started: \(n.name) (\(n.agent.displayName))"))
        }
        if let o = orch {
            for r in o.rounds {
                let reviewers = r.reviewers ?? [ReviewerVerdict(agent: r.reviewerAgent, sessionId: r.reviewerSessionId, verdictPath: "",
                                                                verdict: r.verdict, summary: r.summary)]
                for v in reviewers {
                    events.append(TraceEvent(id: "ask:\(r.round):\(v.agent.rawValue)", at: r.startedAt, kind: .reviewAsked, from: rootId,
                                             to: v.sessionId ?? "", text: "Round \(r.round): review asked of \(v.agent.displayName)"
                                                + (v.sessionNote.map { " (\($0))" } ?? "")))
                }
                if let end = r.finishedAt {
                    events.append(TraceEvent(id: "verdict:\(r.round)", at: end, kind: .verdict, from: reviewers.first?.sessionId ?? "",
                                             to: rootId, text: "Round \(r.round) verdict: \(r.verdict.rawValue.uppercased()) — \(r.summary)"))
                    if r.verdict == .findings, r.changeRound < o.roundLimit {
                        events.append(TraceEvent(id: "fix:\(r.round)", at: end.addingTimeInterval(0.001), kind: .findingsSent,
                                                 from: rootId, to: rootId, text: "Round \(r.round) findings sent back to the coder"))
                    }
                }
            }
        }
        events.sort { $0.at < $1.at }
        let rounds = orch?.rounds ?? []
        return AgentTraceReport(rootId: rootId, nodes: nodes, events: events, rounds: rounds.count,
                                reviewerSessions: nodes.filter { $0.role == .reviewer }.count,
                                findingsRounds: rounds.filter { $0.verdict == .findings }.count,
                                passed: orch?.reviewPhase == .passed)
    }
}

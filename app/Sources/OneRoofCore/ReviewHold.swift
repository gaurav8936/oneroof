import Foundation

/// ONR-67 · The parent waits for its review. While a round runs the parent is on hold (its strip and terminal say so,
/// and its opening message told it to end its turn and wait for the result). A reviewer that takes longer than the
/// limit stops holding the round up: the round goes on with the verdicts in hand (findings from anyone still go to the
/// coder; otherwise the owner decides).
public enum ReviewHold {
    public static let defaultMinutes = 15

    public static func limit(_ o: SessionOrchestration) -> TimeInterval {
        TimeInterval(max(1, o.reviewerTimeoutMinutes ?? defaultMinutes) * 60)
    }

    /// Stop waiting for a reviewer still at work: past the limit, or the owner said go on.
    public static func stopWaiting(age: TimeInterval, limit: TimeInterval, goOn: Bool) -> Bool { goOn || age >= limit }

    /// Review R2 #1 · what to do with one reviewer still pending this tick. A settled, valid verdict is taken first;
    /// otherwise (no file, or a partial/unsettled one) the limit and "Go on" apply, so a reviewer that wrote only
    /// "VERDICT:" and stalled can never hold the round forever.
    public enum PendingAction: Equatable, Sendable { case take, finishedWithoutVerdict, stopWaiting, keepWaiting }

    public static func decide(hasText: Bool, settled: Bool, parsedIsError: Bool, finished: Bool,
                              age: TimeInterval, limit: TimeInterval, goOn: Bool) -> PendingAction {
        if hasText, settled, !parsedIsError || finished { return .take }
        if !hasText, finished { return .finishedWithoutVerdict }
        return stopWaiting(age: age, limit: limit, goOn: goOn) ? .stopWaiting : .keepWaiting
    }

    /// Review R2 (Antigravity #1) · the hold bar shows only over the session itself (where its tabs show), never on
    /// Loops, Projects, Needs you or any other place, and only while that session's review runs.
    public static func showsBar(sessionViewShown: Bool, enabled: Bool, phase: ReviewLoopPhase) -> Bool {
        sessionViewShown && enabled && phase == .reviewing
    }

    /// Review R3 · the parent's "▾ N reviewers" pill counts exactly the reviewers its tree shows in this section (never
    /// ones filtered out or listed elsewhere), and how many of those came back with findings.
    public static func pillLabel(reviewers: [String], in o: SessionOrchestration?, open: Bool, now: Date = Date()) -> String {
        let n = reviewers.count
        let withFindings = reviewers.filter { if case .findings = state(of: $0, in: o, now: now) { return true }; return false }.count
        // ONR-87: a session with a Crew calls them companions (reviewer, verifier, …); older sessions keep "reviewers".
        let noun = o?.crew != nil ? "companion" : "reviewer"
        return "\(n) \(noun)\(n == 1 ? "" : "s")" + (!open && withFindings > 0 ? " · \(withFindings) with findings" : "")
    }

    /// The note a reviewer that was not waited for gets in place of a verdict.
    public static func notWaitedFor(_ agent: AgentKind, age: TimeInterval, goOn: Bool) -> String {
        goOn ? "\(agent.displayName): you went on without its verdict"
             : "\(agent.displayName) did not answer within \(Int(age / 60)) min; the round went on without it"
    }

    /// One reviewer row's state in the session list (option D): what its badge says.
    public enum ReviewerState: Equatable, Sendable {
        case working(seconds: Int)
        case pass
        case findings(Int)
        case notAnswered
        case idle
    }

    public static func state(of sessionId: String, in o: SessionOrchestration?, now: Date = Date()) -> ReviewerState {
        guard let o else { return .idle }
        for r in o.rounds.reversed() {
            let parts = r.reviewers ?? [ReviewerVerdict(agent: r.reviewerAgent, sessionId: r.reviewerSessionId, verdictPath: "",
                                                         verdict: r.verdict, summary: r.summary, details: r.details)]
            guard let p = parts.first(where: { $0.sessionId == sessionId }) else { continue }
            switch p.verdict {
            case .pending:
                // Review R2 (Antigravity #2): a stopped loop has no reviewer at work, whatever its last round says.
                guard o.adversarialReviewEnabled, o.reviewPhase == .reviewing else { return .idle }
                return .working(seconds: max(0, Int(now.timeIntervalSince(r.startedAt))))
            case .pass: return .pass
            case .findings: return .findings(findingCount(p.details))
            case .error: return .notAnswered
            }
        }
        return .idle
    }

    /// Numbered items ("1." … ) in a FINDINGS body; at least 1.
    public static func findingCount(_ body: String) -> Int {
        let n = body.split(separator: "\n").filter { line in
            let t = line.trimmingCharacters(in: .whitespaces)
            guard let dot = t.firstIndex(of: "."), dot > t.startIndex else { return false }
            return t[t.startIndex..<dot].allSatisfy(\.isNumber)
        }.count
        return max(1, n)
    }

    /// "1 of 2 done" for the hold bar.
    public static func progress(_ o: SessionOrchestration) -> (done: Int, total: Int) {
        let parts = o.activeReviewers
        return (parts.filter { $0.verdict != .pending }.count, parts.count)
    }

    public static func elapsedLabel(_ seconds: Int) -> String {
        seconds < 60 ? "\(seconds)s" : "\(seconds / 60)m"
    }
}

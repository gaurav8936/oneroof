import AppKit
import Foundation
import OneRoofCore

/// LAB-3139 · Closed-loop Adversarial Review Orchestrator.
/// Mirrors OpenAI Agents SDK bounded review-guardrail loops natively across One Roof's cross-vendor `roofd` sessions:
/// Primary Coder deliverable → Cross-family read-only Adversarial Review → Structured Verdict (`PASS` | `FINDINGS`) →
/// Automatic feedback into live Coder session → Re-verify up to `maxReviewRounds` (default 3). Never pushes or merges.
extension AppModel {

    private static var reviewDiffChecksInFlight = Set<String>()

    /// Called every 3 s from `AppModel`'s heartbeat timer.
    func tickAdversarialReviewLoops() {
        for item in items {
            guard let orch = item.session.orchestration, orch.adversarialReviewEnabled else { continue }
            switch orch.reviewPhase {
            case .awaitingDeliverable, .fixing:
                maybeTriggerAdversarialReview(item, orch: orch)
            case .reviewing:
                pollActiveAdversarialReview(item, orch: orch)
            case .inactive, .passed, .needsDecision, .paused:
                continue
            }
        }
    }

    // MARK: Manual controls (Session banner)

    func triggerAdversarialReviewNow(_ item: BoardItem) {
        // ONR-19: the same round cap as the automatic path; a round past maxReviewRounds is never created.
        guard let orch = item.session.orchestration, orch.canStartReviewRound else { return }
        let repo = resolvedReviewRepo(for: item)
        let sessionId = item.id
        guard !Self.reviewDiffChecksInFlight.contains(sessionId) else { return }
        Self.reviewDiffChecksInFlight.insert(sessionId)
        let baseCommit = orch.baselineHead ?? orch.initialCommit
        let keys = ReviewDiff.commitKeys(ticket: item.session.ticket, workstream: item.session.workstream)
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let snap = Self.inspectGitDiff(repoPath: repo, base: baseCommit, keys: keys)
            DispatchQueue.main.async {
                Self.reviewDiffChecksInFlight.remove(sessionId)
                guard let self, let fresh = self.item(sessionId),
                      fresh.session.orchestration?.canStartReviewRound == true else { return }
                let fp = snap.fingerprint.isEmpty ? "manual-\(Int(Date().timeIntervalSince1970))" : snap.fingerprint
                self.startAdversarialReviewRound(for: fresh, fingerprint: fp, diffSummary: snap.summary)
            }
        }
    }

    func togglePauseAdversarialReview(_ item: BoardItem) {
        update(item) { s in
            guard var orch = s.orchestration, orch.adversarialReviewEnabled else { return }
            if orch.reviewPhase == .paused {
                orch.reviewPhase = orch.currentRound == 0 ? .awaitingDeliverable : .fixing
            } else if !orch.reviewPhase.isTerminal {
                orch.reviewPhase = .paused
            }
            s.orchestration = orch
        }
    }

    func stopAdversarialReview(_ item: BoardItem) {
        update(item) { s in
            guard var orch = s.orchestration else { return }
            orch.reviewPhase = .inactive
            orch.adversarialReviewEnabled = false
            orch.activeReviewerSessionId = nil
            orch.activeVerdictPath = nil
            s.orchestration = orch
        }
    }

    func sendLatestReviewFindingsToCoder(_ item: BoardItem) {
        guard let orch = item.session.orchestration,
              let last = orch.rounds.last,
              !last.details.isEmpty else { return }
        let msg = OrchestrationPlanner.coderFixPrompt(
            round: last.round,
            maxRounds: orch.maxReviewRounds,
            reviewerAgent: last.reviewerAgent,
            verdictBody: last.details
        )
        deliverOrQueueToCoder(item, text: msg)
        update(item) { s in
            s.orchestration?.reviewPhase = .fixing
        }
    }

    // MARK: Automatic loop transitions

    private func maybeTriggerAdversarialReview(_ item: BoardItem, orch: SessionOrchestration) {
        let sessionId = item.id
        guard !Self.reviewDiffChecksInFlight.contains(sessionId) else { return }
        let repo = resolvedReviewRepo(for: item)
        guard !repo.isEmpty else { return }
        // ONR-19: record what the repo looked like before the coder's work (once per review repo), so files that were
        // already dirty or untracked never count as a deliverable.
        let keys = ReviewDiff.commitKeys(ticket: item.session.ticket, workstream: item.session.workstream)
        if orch.baselineRepo != repo, orch.currentRound == 0 {
            Self.reviewDiffChecksInFlight.insert(sessionId)
            DispatchQueue.global(qos: .utility).async { [weak self] in
                let snap = Self.inspectGitDiff(repoPath: repo, base: orch.initialCommit, keys: keys)
                DispatchQueue.main.async {
                    Self.reviewDiffChecksInFlight.remove(sessionId)
                    guard let self, let fresh = self.item(sessionId) else { return }
                    self.update(fresh) { s in
                        s.orchestration?.baselineRepo = repo
                        s.orchestration?.baselineFingerprint = snap.fingerprint
                        s.orchestration?.baselineHead = snap.head.isEmpty ? nil : snap.head
                    }
                }
            }
            return
        }
        guard item.session.openingSent,
              item.session.pendingMessages.isEmpty,
              item.status == .done,
              orch.canStartReviewRound else { return }

        Self.reviewDiffChecksInFlight.insert(sessionId)
        let baseCommit = orch.baselineHead ?? orch.initialCommit
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let snap = Self.inspectGitDiff(repoPath: repo, base: baseCommit, keys: keys)
            DispatchQueue.main.async {
                Self.reviewDiffChecksInFlight.remove(sessionId)
                guard let self, let fresh = self.item(sessionId),
                      let latestOrch = fresh.session.orchestration,
                      latestOrch.adversarialReviewEnabled,
                      latestOrch.reviewPhase == .awaitingDeliverable || latestOrch.reviewPhase == .fixing else { return }
                guard latestOrch.canStartReviewRound,
                      ReviewDiff.isNewDeliverable(current: snap.fingerprint,
                                                  baseline: latestOrch.baselineRepo == repo ? latestOrch.baselineFingerprint : nil,
                                                  lastReviewed: latestOrch.lastReviewedFingerprint) else { return }
                self.startAdversarialReviewRound(for: fresh, fingerprint: snap.fingerprint, diffSummary: snap.summary)
            }
        }
    }

    /// ONR-44 / ONR-48: one round = one or two reviewers (two different vendors when the session asks for two). Each
    /// reviewer goes back and forth in the same session round after round; a new reviewer session opens only for a
    /// `ReviewSessionReason`, which is recorded on the round and shown in the popover and Agent Analysis.
    private func startAdversarialReviewRound(for item: BoardItem, fingerprint: String, diffSummary: String) {
        guard var orch = item.session.orchestration, orch.canStartReviewRound else { return }
        let nextRound = orch.currentRound + 1
        let first = orch.reviewerAgent
            ?? OrchestrationPlanner.pickAdversarialReviewer(
                coder: item.session.agent,
                policy: routingPolicy(),
                usage: seats,
                settings: settings
            ).agent
        var agents = [first]
        if orch.dualReview == true {
            let enabled = AgentKind.allCases.filter { $0.isAgent && !$0.isHosted && settings.isAgentEnabled($0) }
            if let second = orch.secondReviewerAgent ?? ReviewMerge.secondReviewer(coder: item.session.agent, first: first, enabled: enabled),
               second != first {
                agents.append(second)
                orch.secondReviewerAgent = second
            }
        }
        let repo = resolvedReviewRepo(for: item)
        let reviewDir = (settings.projectsFolder as NSString)
            .appendingPathComponent("labs/oneroof/scratchpad/review-loops/\(item.id)/round-\(nextRound)")
        try? FileManager.default.createDirectory(atPath: reviewDir, withIntermediateDirectories: true)
        let previous = orch.rounds.isEmpty ? [] : orch.activeReviewers

        var parts: [ReviewerVerdict] = []
        for agent in agents {
            let file = agents.count == 1 ? "verdict.md" : "verdict-\(agent.rawValue).md"
            let verdictPath = (reviewDir as NSString).appendingPathComponent(file)
            try? FileManager.default.removeItem(atPath: verdictPath)
            let prompt = OrchestrationPlanner.reviewerPrompt(
                coderName: item.session.name,
                coderAgent: item.session.agent,
                repoPath: repo,
                objective: item.session.objective.isEmpty ? item.session.name : item.session.objective,
                doneWhen: item.session.notes,
                round: nextRound,
                maxRounds: orch.maxReviewRounds,
                verdictPath: verdictPath,
                diffSummary: diffSummary
            )
            // ONR-56: the standing reviewer of this agent for this primary, from any earlier run, not just this one.
            let prevId = ReviewSessionPolicy.standingReviewer(
                for: agent, rounds: orch.rounds,
                children: items.filter { $0.session.parentSessionId == item.id }.map {
                    .init(id: $0.id, agent: $0.session.agent, isReview: ReviewFold.isReview($0.session),
                          alive: $0.liveAgent != nil && $0.status != .exited, startedAt: $0.session.launchedAt)
                }) ?? previous.first(where: { $0.agent == agent })?.sessionId
            let prevItem = prevId.flatMap { self.item($0) }
            let decision = ReviewSessionPolicy.decide(.init(
                reviewerSessionId: prevId,
                reviewerAlive: prevItem.map { $0.liveAgent != nil && $0.status != .exited } ?? false,
                reviewerAgent: prevId == nil ? nil : agent,
                wantedAgent: agent,
                roundsWithReviewer: prevId.map { ReviewSessionPolicy.roundsReviewed(by: $0, in: orch.rounds) } ?? 0,
                deadlocked: ReviewSessionPolicy.isDeadlocked(orch.rounds, reviewer: agent),
                ownerAskedFresh: orch.freshReviewerNext == true))
            switch decision {
            case .reuse(let sid):
                // Same reviewer, next round: the new round's prompt goes into its live conversation.
                if let rev = self.item(sid) {
                    deliverOrQueueToCoder(rev, text: "Round \(nextRound): the coder has worked on your findings. Review the CURRENT state again.\n\n" + prompt)
                }
                parts.append(ReviewerVerdict(agent: agent, sessionId: sid, verdictPath: verdictPath, sessionNote: decision.note))
            case .newSession:
                let revDefaults = settings.defaults(for: agent)
                var revSession = Session(
                    name: agents.count == 1 ? "Review R\(nextRound): \(item.session.name)" : "Review R\(nextRound) · \(agent.displayName): \(item.session.name)",
                    agent: agent,
                    account: revDefaults.account,
                    repoPath: repo,
                    workstream: item.session.workstream,
                    objective: "Adversarial review round \(nextRound)/\(orch.maxReviewRounds) for \(item.session.name)",
                    openingMessage: prompt,
                    tags: ["review", "adversarial"],
                    lifecycle: .next,
                    startInRepo: true,
                    model: agent == orch.reviewerAgent ? (orch.reviewerModel ?? (revDefaults.model.isEmpty ? nil : revDefaults.model))
                        : (revDefaults.model.isEmpty ? nil : revDefaults.model),
                    ticket: item.session.ticket,
                    ticketId: item.session.ticketId,
                    ticketTeam: item.session.ticketTeam
                )
                revSession.parentSessionId = item.id
                // Read-only review runs in Auto/Full so it doesn't stall on every `git diff` command.
                revSession.permissionMode = agent.isHosted ? .manual : .auto
                // ONR-19: the reviewer lives in its coder's window and never takes the selection away.
                placeInWorkspace(revSession.id, of: item)
                createPlanned(revSession, launchNow: true, select: false)
                parts.append(ReviewerVerdict(agent: agent, sessionId: revSession.id, verdictPath: verdictPath, sessionNote: decision.note))
            }
        }

        let record = ReviewRoundRecord(
            round: nextRound,
            reviewerAgent: first,
            reviewerSessionId: parts.first?.sessionId,
            verdict: .pending,
            summary: parts.count > 1 ? "Two reviewers at work…" : "Reviewing diff…",
            details: "",
            diffFingerprint: fingerprint,
            startedAt: Date(),
            finishedAt: nil,
            reviewers: parts
        )
        orch.reviewerAgent = first
        orch.currentRound = nextRound
        orch.reviewPhase = .reviewing
        orch.activeReviewerSessionId = parts.first?.sessionId
        orch.activeVerdictPath = parts.first?.verdictPath
        orch.lastReviewedFingerprint = fingerprint
        orch.freshReviewerNext = nil
        orch.rounds.append(record)
        update(item) { $0.orchestration = orch }
    }

    /// A reused reviewer still shows its last round's "done" for a moment after the new round is sent: wait this long
    /// before a reviewer with no verdict counts as finished without one.
    private static let reviewerGrace: TimeInterval = 90

    private func pollActiveAdversarialReview(_ item: BoardItem, orch: SessionOrchestration) {
        guard let round = orch.rounds.last else { return }
        var parts = orch.activeReviewers
        guard !parts.isEmpty else { return }
        let age = Date().timeIntervalSince(round.startedAt)
        var changed = false
        for k in parts.indices where parts[k].verdict == .pending {
            let path = parts[k].verdictPath
            guard !path.isEmpty else { continue }
            let rev = parts[k].sessionId.flatMap { self.item($0) }
            let finished = (rev == nil || rev?.status == .done || rev?.status == .exited) && age > Self.reviewerGrace
            let raw = FileManager.default.fileExists(atPath: path) ? (try? String(contentsOfFile: path, encoding: .utf8)) : nil
            if let raw, !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                // ONR-19: consume only a completed verdict, and never let a malformed one end the loop while the reviewer runs.
                let modified = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
                guard OrchestrationPlanner.verdictReady(reviewerFinished: finished, modifiedAt: modified) else { continue }
                let parsed = OrchestrationPlanner.parseVerdict(raw)
                if parsed.kind == .error, !finished { continue }
                parts[k].verdict = parsed.kind; parts[k].summary = parsed.summary; parts[k].details = parsed.body
                changed = true
            } else if finished {
                // Reviewer finished without writing its verdict — mark it for owner visibility instead of spinning.
                parts[k].verdict = .error
                parts[k].summary = "\(parts[k].agent.displayName) finished without writing its verdict — inspect the reviewer session"
                changed = true
            }
        }
        guard changed else { return }
        let merged = ReviewMerge.combine(parts)
        if merged.kind == .pending {
            update(item) { s in
                guard let n = s.orchestration?.rounds.indices.last else { return }
                s.orchestration?.rounds[n].reviewers = parts
            }
            return
        }
        let revAgent = parts.first(where: { $0.verdict == .findings })?.agent ?? orch.reviewerAgent ?? .codex
        let roundNum = orch.currentRound

        update(item) { s in
            guard var o = s.orchestration else { return }
            if !o.rounds.isEmpty {
                let n = o.rounds.count - 1
                o.rounds[n].verdict = merged.kind
                o.rounds[n].summary = merged.summary
                o.rounds[n].details = merged.body
                o.rounds[n].reviewers = parts
                o.rounds[n].finishedAt = Date()
            }
            o.activeVerdictPath = nil

            switch merged.kind {
            case .pass:
                o.reviewPhase = .passed
            case .findings:
                o.reviewPhase = o.currentRound < o.maxReviewRounds ? .fixing : .needsDecision
            case .pending, .error:
                o.reviewPhase = .needsDecision
            }
            s.orchestration = o
        }

        if merged.kind == .findings, roundNum < orch.maxReviewRounds {
            let fixText = OrchestrationPlanner.coderFixPrompt(
                round: roundNum,
                maxRounds: orch.maxReviewRounds,
                reviewerAgent: revAgent,
                verdictBody: merged.body
            )
            if let fresh = self.item(item.id) {
                deliverOrQueueToCoder(fresh, text: fixText)
            }
        }
    }

    /// ONR-44 · the owner's "Fresh reviewer next round": the next round opens new reviewer sessions.
    func requestFreshReviewer(_ item: BoardItem, _ on: Bool = true) {
        update(item) { s in s.orchestration?.freshReviewerNext = on ? true : nil }
    }

    private func deliverOrQueueToCoder(_ item: BoardItem, text: String) {
        guard let agent = item.liveAgent, item.session.agent.isAgent else {
            update(item) { $0.pendingMessages.append(text) }
            return
        }
        guard Session.canDeliver(item.status) else {
            update(item) { $0.pendingMessages.append(text) }
            return
        }
        let r = runtime
        DispatchQueue.global().async { try? r.submit(agent, text: text) }
    }

    private func resolvedReviewRepo(for item: BoardItem) -> String {
        let candidate = item.workRepo ?? item.session.repoPath
        return candidate.isEmpty ? Workspace.projectsRoot : candidate
    }

    // MARK: Lightweight Git Diff Fingerprint (runs off main thread)

    private struct GitDiffSnapshot {
        var head: String = ""
        let hasChanges: Bool
        let fingerprint: String
        let summary: String
    }

    private static func inspectGitDiff(repoPath: String, base initialCommit: String? = nil, keys: [String] = []) -> GitDiffSnapshot {
        let fm = FileManager.default
        guard fm.fileExists(atPath: (repoPath as NSString).appendingPathComponent(".git")) else {
            return GitDiffSnapshot(hasChanges: false, fingerprint: "", summary: "")
        }
        func git(_ args: [String]) -> String {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            p.arguments = ["-C", repoPath] + args
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = Pipe()
            do { try p.run(); p.waitUntilExit() } catch { return "" }
            guard p.terminationStatus == 0 else { return "" }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let head = git(["rev-parse", "--short", "HEAD"])
        let status = git(["status", "--porcelain"])
        let stat = git(["diff", "--stat"])
        let cachedStat = git(["diff", "--cached", "--stat"])
        let dirty = !status.isEmpty
        let base = initialCommit ?? ""
        let headMoved = !head.isEmpty && !base.isEmpty && head != base
        let fullLog = headMoved ? git(["log", "--format=%h %s", "\(base)..\(head)"]) : ""
        // ONR-19: only this session's own commits are its deliverable; another session's commit on a shared branch is not.
        let own = ReviewDiff.ownCommits(fullLog.split(separator: "\n").map(String.init), keys: keys)
        let commitLog = own.joined(separator: "\n")
        let hasChanges = dirty || headMoved
        // ONR-19: a content digest (full patch + untracked file hashes), stable across launches; `hashValue` was
        // reseeded every launch and `--stat` missed same-count edits.
        let patch = head.isEmpty ? "" : git(["diff", "HEAD", "--binary"])
        let untrackedPaths = git(["ls-files", "--others", "--exclude-standard"]).split(separator: "\n").map(String.init)
        let untrackedHashes = untrackedPaths.isEmpty ? [] : gitHashObjects(repoPath: repoPath, paths: untrackedPaths)
        let fp = ReviewDiff.fingerprint(head: commitLog, trackedPatch: patch, untracked: untrackedHashes)
        var parts: [String] = []
        if !head.isEmpty { parts.append("HEAD: \(head)" + (headMoved ? " (moved from \(base))" : "")) }
        if !commitLog.isEmpty { parts.append("new commits:\n\(commitLog)") }
        if !status.isEmpty {
            let lines = status.components(separatedBy: .newlines).prefix(25).joined(separator: "\n")
            parts.append("git status:\n\(lines)")
        }
        if !stat.isEmpty { parts.append("unstaged diff --stat:\n\(stat)") }
        if !cachedStat.isEmpty { parts.append("staged diff --stat:\n\(cachedStat)") }
        let others = fullLog.split(separator: "\n").count - own.count
        if others > 0 { parts.append("(\(others) commit(s) by other sessions since the baseline are not part of this review)") }
        return GitDiffSnapshot(head: head, hasChanges: hasChanges, fingerprint: fp, summary: parts.joined(separator: "\n\n"))
    }

    /// `<blob hash> <path>` for each untracked file, in one `git hash-object --stdin-paths` call.
    private static func gitHashObjects(repoPath: String, paths: [String]) -> [String] {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        p.arguments = ["-C", repoPath, "hash-object", "--stdin-paths"]
        let input = Pipe(), output = Pipe()
        p.standardInput = input; p.standardOutput = output; p.standardError = Pipe()
        do { try p.run() } catch { return paths }
        input.fileHandleForWriting.write(Data(paths.joined(separator: "\n").utf8 + [0x0a]))
        try? input.fileHandleForWriting.close()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let hashes = String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
        guard p.terminationStatus == 0, hashes.count == paths.count else { return paths }
        return zip(hashes, paths).map { "\($0) \($1)" }
    }

    static func currentGitHead(repoPath: String) -> String? {
        guard FileManager.default.fileExists(atPath: (repoPath as NSString).appendingPathComponent(".git")) else { return nil }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        p.arguments = ["-C", repoPath, "rev-parse", "--short", "HEAD"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = Pipe()
        do { try p.run(); p.waitUntilExit() } catch { return nil }
        guard p.terminationStatus == 0 else { return nil }
        let s = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? nil : s
    }
}

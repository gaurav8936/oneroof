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

    private func startAdversarialReviewRound(for item: BoardItem, fingerprint: String, diffSummary: String) {
        guard var orch = item.session.orchestration, orch.canStartReviewRound else { return }
        let nextRound = orch.currentRound + 1
        let reviewerAgent = orch.reviewerAgent
            ?? OrchestrationPlanner.pickAdversarialReviewer(
                coder: item.session.agent,
                policy: routingPolicy(),
                usage: seats,
                settings: settings
            ).agent
        let repo = resolvedReviewRepo(for: item)
        let reviewDir = (settings.projectsFolder as NSString)
            .appendingPathComponent("labs/oneroof/scratchpad/review-loops/\(item.id)/round-\(nextRound)")
        let verdictPath = (reviewDir as NSString).appendingPathComponent("verdict.md")
        try? FileManager.default.createDirectory(atPath: reviewDir, withIntermediateDirectories: true)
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

        let revDefaults = settings.defaults(for: reviewerAgent)
        var revSession = Session(
            name: "Review R\(nextRound): \(item.session.name)",
            agent: reviewerAgent,
            account: revDefaults.account,
            repoPath: repo,
            workstream: item.session.workstream,
            objective: "Adversarial review round \(nextRound)/\(orch.maxReviewRounds) for \(item.session.name)",
            openingMessage: prompt,
            tags: ["review", "adversarial"],
            lifecycle: .next,
            startInRepo: true,
            model: orch.reviewerModel ?? (revDefaults.model.isEmpty ? nil : revDefaults.model),
            ticket: item.session.ticket,
            ticketId: item.session.ticketId,
            ticketTeam: item.session.ticketTeam
        )
        revSession.parentSessionId = item.id
        // Read-only review runs in Auto/Full so it doesn't stall on every `git diff` command.
        revSession.permissionMode = reviewerAgent.isHosted ? .manual : .auto

        let record = ReviewRoundRecord(
            round: nextRound,
            reviewerAgent: reviewerAgent,
            reviewerSessionId: revSession.id,
            verdict: .pending,
            summary: "Reviewing diff…",
            details: "",
            diffFingerprint: fingerprint,
            startedAt: Date(),
            finishedAt: nil
        )

        orch.reviewerAgent = reviewerAgent
        orch.currentRound = nextRound
        orch.reviewPhase = .reviewing
        orch.activeReviewerSessionId = revSession.id
        orch.activeVerdictPath = verdictPath
        orch.lastReviewedFingerprint = fingerprint
        orch.rounds.append(record)

        update(item) { $0.orchestration = orch }
        // ONR-19: the reviewer lives in its coder's window (not whichever window is in front) and never takes the
        // selection away from what the owner is looking at.
        placeInWorkspace(revSession.id, of: item)
        createPlanned(revSession, launchNow: true, select: false)
    }

    private func pollActiveAdversarialReview(_ item: BoardItem, orch: SessionOrchestration) {
        guard let verdictPath = orch.activeVerdictPath else { return }
        let fileExists = FileManager.default.fileExists(atPath: verdictPath)
        let reviewerItem = orch.activeReviewerSessionId.flatMap { self.item($0) }
        let reviewerFinished = reviewerItem == nil || reviewerItem?.status == .done || reviewerItem?.status == .exited

        guard fileExists || reviewerFinished else { return }
        guard fileExists,
              let raw = try? String(contentsOfFile: verdictPath, encoding: .utf8),
              !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            // Reviewer finished without writing verdict.md — pause for owner visibility instead of spinning.
            if reviewerFinished {
                update(item) { s in
                    guard var o = s.orchestration else { return }
                    if !o.rounds.isEmpty {
                        o.rounds[o.rounds.count - 1].verdict = .error
                        o.rounds[o.rounds.count - 1].summary = "Reviewer finished without writing verdict.md — inspect reviewer session"
                        o.rounds[o.rounds.count - 1].finishedAt = Date()
                    }
                    o.reviewPhase = .needsDecision
                    o.activeVerdictPath = nil
                    s.orchestration = o
                }
            }
            return
        }

        // ONR-19: consume only a completed verdict, and never let a malformed one end the loop while the reviewer runs.
        let modified = (try? FileManager.default.attributesOfItem(atPath: verdictPath))?[.modificationDate] as? Date
        guard OrchestrationPlanner.verdictReady(reviewerFinished: reviewerFinished, modifiedAt: modified) else { return }
        let parsed = OrchestrationPlanner.parseVerdict(raw)
        if parsed.kind == .error, !reviewerFinished { return }
        let revAgent = orch.reviewerAgent ?? .codex
        let roundNum = orch.currentRound

        update(item) { s in
            guard var o = s.orchestration else { return }
            if !o.rounds.isEmpty {
                o.rounds[o.rounds.count - 1].verdict = parsed.kind
                o.rounds[o.rounds.count - 1].summary = parsed.summary
                o.rounds[o.rounds.count - 1].details = parsed.body
                o.rounds[o.rounds.count - 1].finishedAt = Date()
            }
            o.activeVerdictPath = nil

            switch parsed.kind {
            case .pass:
                o.reviewPhase = .passed
            case .findings:
                if o.currentRound < o.maxReviewRounds {
                    o.reviewPhase = .fixing
                } else {
                    o.reviewPhase = .needsDecision
                }
            case .pending, .error:
                o.reviewPhase = .needsDecision
            }
            s.orchestration = o
        }

        if parsed.kind == .findings, roundNum < orch.maxReviewRounds {
            let fixText = OrchestrationPlanner.coderFixPrompt(
                round: roundNum,
                maxRounds: orch.maxReviewRounds,
                reviewerAgent: revAgent,
                verdictBody: parsed.body
            )
            if let fresh = self.item(item.id) {
                deliverOrQueueToCoder(fresh, text: fixText)
            }
        }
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

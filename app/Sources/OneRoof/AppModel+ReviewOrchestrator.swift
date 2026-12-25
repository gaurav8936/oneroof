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
            // ONR-115: the crew starts with the lead (once), not at its first change.
            if orch.standbyStartedAt == nil, item.liveAgent != nil, !item.adopted,
               [.awaitingDeliverable, .fixing, .passed, .needsDecision].contains(orch.reviewPhase) {
                startStandbyCompanions(item, orch)
            }
            switch orch.reviewPhase {
            // ONR-83: a settled change (passed / needs decision) keeps watching: the session's next change is reviewed too.
            case .awaitingDeliverable, .fixing, .passed, .needsDecision:
                maybeTriggerAdversarialReview(item, orch: orch)
            case .reviewing:
                pollActiveAdversarialReview(item, orch: orch)
            case .inactive, .paused:
                continue
            }
        }
    }

    /// ONR-115 · the companions that check each change, as a round would start them (agent, role, model, id).
    func companionPlan(_ item: BoardItem, _ orch: SessionOrchestration) -> [(agent: AgentKind, role: CompanionRole, model: String?, id: String?)] {
        let roles = CompanionRoles.load()
        if let crew = orch.crew {
            return crew.active(lead: item.session.agent, enabled: { self.settings.isAgentEnabled($0) }, roles: roles).map {
                (agent: $0.agent, role: CompanionRoles.role($0.role, in: roles), model: ($0.model ?? "").isEmpty ? nil : $0.model, id: $0.id)
            }
        }
        let first = orch.reviewerAgent ?? OrchestrationPlanner.pickAdversarialReviewer(
            coder: item.session.agent, policy: routingPolicy(), usage: seats, settings: settings).agent
        var out: [(agent: AgentKind, role: CompanionRole, model: String?, id: String?)] = [(first, .reviewer, orch.reviewerModel, nil)]
        if orch.dualReview == true {
            // ONR-131: the auto-picked second reviewer is a subscription coding agent (never an Operator).
            let enabled = AgentKind.allCases.filter { $0.isCodingAgent && !$0.isHosted && settings.isAgentEnabled($0) }
            if let second = ReviewMerge.savedOrPicked(orch.secondReviewerAgent, coder: item.session.agent, first: first, enabled: enabled, fenced: settings.noWaitingTrustAndFences),
               second != first { out.append((second, .reviewer, nil, nil)) }
        }
        return out
    }

    /// ONR-115 (owner 2026-12-17) · a lead's companions start with it, on standby, as visible sessions under it, so the
    /// crew is there from the first second. The first round's prompt then goes into the same session (ONR-56 reuse).
    /// Once per session; a companion that ends later is started again by the next round as before.
    private func startStandbyCompanions(_ item: BoardItem, _ orch: SessionOrchestration) {
        update(item) { s in s.orchestration?.standbyStartedAt = Date() }
        let liveReviewers = items.filter { $0.session.parentSessionId == item.id && ReviewFold.isReview($0.session) && $0.liveAgent != nil }
            .map(\.session.agent)
        let plan = companionPlan(item, orch)
        let missing = ReviewTargets.standbyMissing(wanted: plan.map(\.agent), liveReviewers: liveReviewers)
        guard !missing.isEmpty else { return }
        // ONR-161: a lead started in a worktree is checked in that worktree, not the main checkout.
        let repo = ReviewTargets.worktreeRoot(of: item.session.repoPath) ?? Workspace.repoRoot(for: item.session.repoPath) ?? (item.session.repoPath.isEmpty ? Workspace.projectsRoot : item.session.repoPath)
        let fenced = settings.noWaitingTrustAndFences
        let sessionData = (settings.projectsFolder as NSString).appendingPathComponent("labs/oneroof/scratchpad/review-loops/\(item.id)")
        for p in plan where missing.contains(p.agent) {
            let scratch = RoleProfile.scratchFolder(sessionData: sessionData, companionId: p.id ?? "reviewer-\(p.agent.rawValue)")
            let fence = RoleProfile.companion(agent: p.agent, leadTree: repo, scratch: scratch, verdictFolder: sessionData)
            if fenced, fence.unavailable != nil { continue }   // the round says why (e.g. Kimi has no fence)
            let brief = CompanionStandby.brief(roleTitle: p.role.title, leadName: item.session.name,
                                               leadAgent: item.session.agent.displayName, repo: repo)
            // ONR-131: an OpenCode companion is always fenced, so it is always told its fence.
            let toldFence = fenced || p.agent == .opencode
            let prompt = toldFence ? RoleProfile.companionBrief(leadTree: repo, scratch: scratch) + "\n\n" + brief : brief
            let s = launchCompanionSession(for: item, agent: p.agent, role: p.role, repo: repo,
                                           objective: "\(p.role.title) for \(item.session.name): waiting for the first change",
                                           prompt: prompt, model: p.model, fence: fenced ? fence : nil, scratch: scratch,
                                           verdictRoot: sessionData)
            NSLog("One Roof: \(s.name) started on standby with its lead (ONR-115)")
        }
    }

    /// One companion session under `item` (a round's reviewer, or ONR-115's standby companion).
    @discardableResult
    /// `verdictRoot`: the session's review folder (every round's verdict folder is inside it).
    func launchCompanionSession(for item: BoardItem, agent: AgentKind, role: CompanionRole, repo: String, objective: String,
                                prompt: String, model: String?, fence: RoleFence?, scratch: String, verdictRoot: String) -> Session {
        let revDefaults = settings.defaults(for: agent)
        var revSession = Session(
            // ONR-87: one row per companion, named by its role (the same session takes every round).
            name: "\(role.title) · \(agent.displayName): \(item.session.name)",
            agent: agent,
            account: revDefaults.account,
            repoPath: repo,
            workstream: item.session.workstream,
            objective: objective,
            openingMessage: prompt,
            tags: ["review", "adversarial"],
            lifecycle: .next,
            startInRepo: true,
            model: model ?? (revDefaults.model.isEmpty ? nil : revDefaults.model),
            ticket: item.session.ticket,
            ticketId: item.session.ticketId,
            ticketTeam: item.session.ticketTeam
        )
        revSession.parentSessionId = item.id
        // Read-only review runs in Auto/Full so it doesn't stall on every `git diff` command.
        revSession.permissionMode = agent.isHosted ? .manual : .auto
        if agent == .opencode {
            // ONR-131: an open-weight companion runs OpenCode directly with its model, always fenced (OpenCode's own
            // permission config + a macOS write fence on the scratch and review folders), starting in its scratch folder.
            let run = RoleProfile.openCodeCompanion(model: model, setup: OpenCodeSetup.from(connections: settings.hostedConnections,
                                                                                           runtime: settings.hostedRuntime),
                                                    leadTree: repo, scratch: scratch, verdictRoot: verdictRoot)
            try? FileManager.default.createDirectory(atPath: scratch, withIntermediateDirectories: true)
            revSession.openCodeRun = run
            revSession.model = run.model
            revSession.agentArgs = []
            revSession.workFolder = scratch
            revSession.fenceRole = .companion
        } else if let fence {
            // ONR-108: the fence's flags set the mode (no prompts); the agent starts in its scratch folder.
            try? FileManager.default.createDirectory(atPath: scratch, withIntermediateDirectories: true)
            revSession.agentArgs = fence.args
            revSession.workFolder = scratch
            revSession.fenceRole = .companion
        }
        // ONR-19: the reviewer lives in its coder's window and never takes the selection away.
        placeInWorkspace(revSession.id, of: item)
        createPlanned(revSession, launchNow: true, select: false)
        return revSession
    }

    // MARK: Manual controls (Session banner)

    func triggerAdversarialReviewNow(_ item: BoardItem) {
        // ONR-19: the same round cap as the automatic path; a round past maxReviewRounds is never created.
        guard let orch = item.session.orchestration, orch.canStartReviewRound else { return }
        let targets = reviewTargets(for: item)
        let sessionId = item.id
        guard !Self.reviewDiffChecksInFlight.contains(sessionId) else { return }
        Self.reviewDiffChecksInFlight.insert(sessionId)
        let known = knownBaselines(orch)
        let fallback = orch.baselineHead ?? orch.initialCommit
        let fallbackRepo = fallbackReviewRepo(item, orch)
        let keys = ReviewDiff.worktreeKeys(ticket: item.session.ticket, workstream: item.session.workstream)   // review R3 #2: ticket first
            + [ReviewDiff.threadKey(session: item.id)]   // ONR-129: its own commits by session trailer
        let start = item.session.repoPath.isEmpty ? Workspace.projectsRoot : item.session.repoPath
        let launchedAt = item.session.launchedAt, initial = orch.initialCommit
        let work = sessionWork(item)   // ONR-210
        DispatchQueue.global(qos: .utility).async { [weak self] in
            // Review R1 #3a: a repo with no baseline yet gets one here too (the commit it was on at launch), so it is
            // never diffed against nothing or against another repo's commit.
            var baselines = known
            for repo in targets where baselines[repo] == nil {
                baselines[repo] = Self.baseline(repo: repo, isStartRepo: false, launchedAt: launchedAt, initialCommit: initial, keys: keys)
            }
            let snaps = Self.inspectTargets(targets, baselines: baselines, fallbackBase: fallback, fallbackRepo: fallbackRepo, keys: keys,
                                            since: launchedAt, work: work)
            let changed = ReviewTargets.changed(snaps, baselines: baselines)
            let c = ReviewTargets.combined(changed.isEmpty ? snaps : changed)
            DispatchQueue.main.async {
                Self.reviewDiffChecksInFlight.remove(sessionId)
                guard let self, let fresh = self.item(sessionId), let o = fresh.session.orchestration else { return }
                let fp = c.fingerprint.isEmpty ? "manual-\(Int(Date().timeIntervalSince1970))" : c.fingerprint
                let kind = o.manualRound(fingerprint: c.fingerprint)   // ONR-83 review R2 #4
                guard kind != .refused else { return }
                self.startAdversarialReviewRound(for: fresh, repo: changed.first?.repo ?? targets.first ?? start,
                                                 fingerprint: fp, diffSummary: c.summary, sameChange: kind == .sameChange)
            }
        }
    }

    /// ONR-67 · "Go on with the verdicts in hand": the round stops waiting for reviewers still at work (next tick).
    func goOnWithVerdictsInHand(_ item: BoardItem) {
        update(item) { s in
            guard var o = s.orchestration, o.reviewPhase == .reviewing else { return }
            o.goOnWithVerdictsInHand = true
            o.reviewerOutUntil = nil   // Claude review #1: the owner's word lifts a usage pause
            s.orchestration = o
        }
    }

    func togglePauseAdversarialReview(_ item: BoardItem) {
        update(item) { s in
            guard var orch = s.orchestration, orch.adversarialReviewEnabled else { return }
            if orch.reviewPhase == .paused {
                orch.reviewPhase = orch.phaseOnResume
            } else if !orch.reviewPhase.isTerminal {
                orch.reviewPhase = .paused
            }
            s.orchestration = orch
        }
    }

    func stopAdversarialReview(_ item: BoardItem) {
        if let before = self.item(item.id)?.session.orchestration {
            tellEngineOwnerDecided(item, before, button: .stop)   // ONR-197: before the phase changes
        }
        update(item) { s in
            guard var orch = s.orchestration else { return }
            orch.reviewPhase = .inactive
            orch.adversarialReviewEnabled = false
            orch.goOnWithVerdictsInHand = nil   // review R2: never carried into a later round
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
            round: orch.roundsThisChange,
            maxRounds: orch.roundLimit,
            reviewerAgent: last.reviewerAgent,
            verdictBody: last.details
        )
        tellEngineOwnerDecided(item, orch, button: .sendFindingsToCoder)   // ONR-197: the owner chose another round
        deliverOrQueueToCoder(item, text: msg)
        // ONR-149 review R3 #5: deliverOrQueueToCoder may have queued the message; save from a fresh copy so it stays.
        guard let fresh = self.item(item.id) else { return }
        update(fresh) { s in
            s.orchestration?.ownerSendsFindingsOn()   // ONR-83 review R2 #3: a capped change opens a new cycle
        }
    }

    // MARK: Automatic loop transitions

    private func maybeTriggerAdversarialReview(_ item: BoardItem, orch: SessionOrchestration) {
        let sessionId = item.id
        // ONR-166: a reviewer is out of usage: no new round (each would fail the same way) until it can try again.
        if let until = orch.reviewerOutUntil, Date() < until { return }
        // Review R6 (Antigravity): a saved Crew with nobody to check each change never inspects git every tick.
        if let crew = orch.crew,
           crew.active(lead: item.session.agent, enabled: { self.settings.isAgentEnabled($0) }).isEmpty { return }   // review R7
        guard !Self.reviewDiffChecksInFlight.contains(sessionId) else { return }
        // ONR-65: every repo this session changed, wherever it started (a session at ~/Projects reviews the repos
        // it worked in, linked worktrees included).
        let targets = reviewTargets(for: item)
        // ONR-116: no known repo yet still looks for this session's own commits across the workspace (below).
        guard !targets.isEmpty || !ReviewDiff.worktreeKeys(ticket: item.session.ticket, workstream: item.session.workstream).isEmpty
        else { return }
        let keys = ReviewDiff.worktreeKeys(ticket: item.session.ticket, workstream: item.session.workstream)   // review R3 #2: ticket first
            + [ReviewDiff.threadKey(session: item.id)]   // ONR-129: its own commits by session trailer
        let known = knownBaselines(orch)
        // ONR-83: a session that commits in a linked worktree (<repo>/.worktrees/<unit>) is reviewed there, not in the
        // main checkout, whose HEAD never moves. Found by this session's own commits since launch, every 30 s at most.
        let claimKeys = ReviewDiff.worktreeKeys(ticket: item.session.ticket, workstream: item.session.workstream)
            + [ReviewDiff.threadKey(session: item.id)]   // ONR-129
        if let since = item.session.launchedAt, !claimKeys.isEmpty,
           Date().timeIntervalSince(Self.worktreeScanAt[sessionId] ?? .distantPast) > 30 {
            Self.worktreeScanAt[sessionId] = Date()
            Self.reviewDiffChecksInFlight.insert(sessionId)
            let skip = Set(targets), root = settings.projectsFolder
            DispatchQueue.global(qos: .utility).async { [weak self] in
                // ONR-116: also every workspace repo with git activity since launch, so this session's commits are
                // found wherever it made them (git -C, absolute paths), not only in the folder it started in.
                let repos = targets + Self.workspaceReposTouched(root: root, since: since).filter { !skip.contains($0) }
                let found = Self.worktreesWithOwnCommits(repos: repos, skip: skip, keys: claimKeys, since: since)
                DispatchQueue.main.async {
                    Self.reviewDiffChecksInFlight.remove(sessionId)
                    guard !found.isEmpty, let self, let fresh = self.item(sessionId) else { return }
                    for wt in found.keys.sorted() { NSLog("One Roof: \(fresh.session.name) works in \(wt); its review covers it (ONR-83)") }
                    self.update(fresh) { s in
                        guard var o = s.orchestration else { return }
                        var all = o.reviewBaselines ?? self.knownBaselines(o)
                        for (k, v) in found where all[k] == nil { all[k] = v }
                        o.reviewBaselines = all
                        s.orchestration = o
                    }
                }
            }
            return
        }
        let missing = targets.filter { known[$0] == nil }
        if !missing.isEmpty {
            // ONR-19 / ONR-65: what each repo looked like before this session's work, so earlier dirt never counts.
            Self.reviewDiffChecksInFlight.insert(sessionId)
            let startRepo = (ReviewTargets.worktreeRoot(of: item.session.repoPath) ?? Workspace.repoRoot(for: item.session.repoPath))
                .map { ($0 as NSString).standardizingPath }   // ONR-161
            let launchedAt = item.session.launchedAt, round0 = orch.currentRound == 0, initial = orch.initialCommit
            let work = sessionWork(item)   // ONR-210: the start repo's baseline counts the same files the rounds do
            DispatchQueue.global(qos: .utility).async { [weak self] in
                var found: [String: ReviewTargets.Baseline] = [:]
                for repo in missing {
                    found[repo] = Self.baseline(repo: repo, isStartRepo: repo == startRepo && round0,
                                                launchedAt: launchedAt, initialCommit: initial, keys: keys, work: work)
                }
                DispatchQueue.main.async {
                    Self.reviewDiffChecksInFlight.remove(sessionId)
                    guard let self, let fresh = self.item(sessionId) else { return }
                    self.update(fresh) { s in
                        guard var o = s.orchestration else { return }
                        var all = o.reviewBaselines ?? self.knownBaselines(o)
                        for (k, v) in found where all[k] == nil { all[k] = v }
                        o.reviewBaselines = all
                        s.orchestration = o
                    }
                }
            }
            return
        }
        guard item.session.openingSent,
              item.session.pendingMessages.isEmpty,
              ReviewGate.atRest(item.status),   // ONR-152: Ready or Idle (looking at a session turns Ready into Idle)
              orch.canStartReviewRound else { return }

        Self.reviewDiffChecksInFlight.insert(sessionId)
        let fallback = orch.baselineHead ?? orch.initialCommit
        let fallbackRepo = fallbackReviewRepo(item, orch)
        let launchedAt = item.session.launchedAt
        let work = sessionWork(item)   // ONR-210
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let snaps = Self.inspectTargets(targets, baselines: known, fallbackBase: fallback, fallbackRepo: fallbackRepo, keys: keys,
                                            since: launchedAt, work: work)
            let changed = ReviewTargets.changed(snaps, baselines: known)
            let c = ReviewTargets.combined(changed)
            DispatchQueue.main.async {
                Self.reviewDiffChecksInFlight.remove(sessionId)
                guard let self, let fresh = self.item(sessionId),
                      let latestOrch = fresh.session.orchestration,
                      latestOrch.adversarialReviewEnabled,
                      [.awaitingDeliverable, .fixing, .passed, .needsDecision].contains(latestOrch.reviewPhase) else { return }
                // ONR-149: a session on an opt-in engine asks it (once per change) whether this change starts a round.
                if latestOrch.pinnedEngine.needsRuntime {
                    guard !changed.isEmpty else { return }
                    // Review R2 #2: start only what the engine approved, if it is still the diff seen now.
                    if self.takeApprovedStart(fresh, latestOrch, fingerprint: c.fingerprint) {
                        self.startAdversarialReviewRound(for: fresh, repo: changed[0].repo, fingerprint: c.fingerprint, diffSummary: c.summary)
                        return
                    }
                    self.askEngineAboutChange(fresh, latestOrch, fingerprint: c.fingerprint)
                    return
                }
                guard !changed.isEmpty, latestOrch.canStartReviewRound,
                      ReviewDiff.isNewDeliverable(current: c.fingerprint, baseline: nil,
                                                  lastReviewed: latestOrch.lastReviewedFingerprint) else { return }
                self.recordEngineDecision(fresh, EngineDecision(engine: "native", event: "change", decision: "start_round",
                                                                reason: "new change: start a review round", round: latestOrch.currentRound + 1))
                guard let now = self.item(sessionId) else { return }   // update() saves from the copy it is given
                self.startAdversarialReviewRound(for: now, repo: changed[0].repo, fingerprint: c.fingerprint, diffSummary: c.summary)
            }
        }
    }

    /// ONR-210 · the session's start folder and the files One Roof saw it write: whose uncommitted files count.
    func sessionWork(_ item: BoardItem) -> ReviewTargets.SessionWork {
        .init(startFolder: item.session.repoPath.isEmpty ? nil : item.session.repoPath, written: item.session.writtenFiles)
    }

    /// ONR-65 · the repos this session's review covers, plus (ONR-83) the worktrees found holding its commits.
    func reviewTargets(for item: BoardItem) -> [String] {
        var t = ReviewTargets.repos(startFolder: item.session.repoPath, workRepo: item.workRepo, lastRepo: item.session.lastRepo,
                                    writtenFiles: item.session.writtenFiles, repoRoot: { Workspace.repoRoot(for: $0) })
        for k in (item.session.orchestration?.reviewBaselines ?? [:]).keys.sorted() where !t.contains(k) { t.append(k) }
        // ONR-116: a session started inside a worktree is reviewed in that worktree (where it commits).
        if let wt = ReviewTargets.worktreeRoot(of: item.session.repoPath) {
            if !t.contains(wt) { t.append(wt) }
            // ONR-161: ...and not in the main checkout the worktree belongs to (other sessions' uncommitted edits there
            // were counted as this session's work), unless it wrote files there itself.
            t = ReviewTargets.dropMainCheckout(t, worktree: wt, writtenFiles: item.session.writtenFiles)
        }
        return t
    }

    /// ONR-83 · when each session last looked for the worktrees it commits in.
    private static var worktreeScanAt: [String: Date] = [:]

    /// ONR-83 · the linked worktrees of `repos` whose branch carries this session's own commits (subject names one of
    /// `keys`) made since `since` and not on the main checkout's HEAD, each with its baseline (its commit at launch).
    private static func worktreesWithOwnCommits(repos: [String], skip: Set<String>, keys: [String],
                                                since: Date) -> [String: ReviewTargets.Baseline] {
        var out: [String: ReviewTargets.Baseline] = [:]
        for repo in repos {
            // ONR-116: a repo outside the known targets whose own checkout carries this session's commits since launch.
            if !skip.contains(repo), out[repo] == nil,
               let log = gitOutput(repo, ["log", "--since=@\(Int(since.timeIntervalSince1970))", "--format=" + ReviewDiff.logFormat, "-n", "50", "HEAD"]),
               !ReviewDiff.ownCommits(log.split(separator: "\n").map(String.init), keys: keys).isEmpty {
                out[repo] = baseline(repo: repo, isStartRepo: false, launchedAt: since, initialCommit: nil, keys: keys)
            }
            guard let list = gitOutput(repo, ["worktree", "list", "--porcelain"]) else { continue }
            let mainHead = gitOutput(repo, ["rev-parse", "HEAD"]) ?? ""
            for wt in ReviewTargets.linkedWorktrees(porcelain: list, main: repo)
            where !skip.contains(wt) && out[wt] == nil && FileManager.default.fileExists(atPath: wt + "/.git") {
                var args = ["log", "--since=@\(Int(since.timeIntervalSince1970))", "--format=" + ReviewDiff.logFormat, "-n", "50", "HEAD"]
                if !mainHead.isEmpty { args.append("^" + mainHead) }
                let log = (gitOutput(wt, args) ?? "").split(separator: "\n").map(String.init)
                guard !ReviewDiff.ownCommits(log, keys: keys).isEmpty else { continue }
                out[wt] = baseline(repo: wt, isStartRepo: false, launchedAt: since, initialCommit: nil, keys: keys)
            }
        }
        return out
    }

    /// ONR-116 · workspace repos touched since `since` (the repo list is read at most every 10 minutes).
    private static var workspaceRepoCache: (at: Date, root: String, repos: [String])?
    private static let workspaceRepoLock = NSLock()
    static func workspaceReposTouched(root: String, since: Date) -> [String] {
        workspaceRepoLock.lock()
        var repos = workspaceRepoCache.flatMap { $0.root == root && Date().timeIntervalSince($0.at) < 600 ? $0.repos : nil }
        if repos == nil {
            repos = ReviewTargets.workspaceRepos(root: root)
            workspaceRepoCache = (Date(), root, repos!)
        }
        workspaceRepoLock.unlock()
        return (repos ?? []).filter { ReviewTargets.touched(repo: $0, since: since) }.map { ($0 as NSString).standardizingPath }
    }

    /// `git -C repo <args>` trimmed, or nil when git fails.
    private static func gitOutput(_ repo: String, _ args: [String]) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        p.arguments = ["-C", repo] + args
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = Pipe()
        do { try p.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { return nil }
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The repo the pre-ONR-65 single baseline (baselineHead / initialCommit) belongs to: the saved baseline repo, else
    /// the start folder's repo. Nil when the session started outside a repo.
    func fallbackReviewRepo(_ item: BoardItem, _ o: SessionOrchestration) -> String? {
        (o.baselineRepo ?? Workspace.repoRoot(for: item.session.repoPath)).map { ($0 as NSString).standardizingPath }
    }

    /// Per-repo baselines, including the single one sessions saved before ONR-65.
    func knownBaselines(_ o: SessionOrchestration) -> [String: ReviewTargets.Baseline] {
        if let b = o.reviewBaselines { return b }
        guard let r = o.baselineRepo else { return [:] }
        return [(r as NSString).standardizingPath: .init(head: o.baselineHead, fingerprint: o.baselineFingerprint)]
    }

    /// `fallbackBase` (the start repo's commit from before ONR-65) applies only to `fallbackRepo`, never to another
    /// repo (review R1 #3a: another repo got the start repo's SHA and read as "moved").
    private static func inspectTargets(_ repos: [String], baselines: [String: ReviewTargets.Baseline], fallbackBase: String?,
                                       fallbackRepo: String?, keys: [String], since: Date?,
                                       work: ReviewTargets.SessionWork) -> [ReviewTargets.Snapshot] {
        repos.map { repo in
            let base = baselines[repo]?.head ?? (repo == fallbackRepo ? fallbackBase : nil)
            let s = inspectGitDiff(repoPath: repo, base: base, keys: keys, since: since,
                                   excluding: Set(baselines[repo]?.deletedBefore ?? []), work: work)
            return ReviewTargets.Snapshot(repo: repo, hasChanges: s.hasChanges, fingerprint: s.fingerprint, summary: s.summary)
        }
    }

    /// The start repo at round 0: its state now (ONR-19). A repo found later: the commit it was on when the session
    /// launched and no fingerprint, so the session's own earlier edits there still count.
    private static func baseline(repo: String, isStartRepo: Bool, launchedAt: Date?, initialCommit: String?,
                                 keys: [String], work: ReviewTargets.SessionWork = .everything) -> ReviewTargets.Baseline {
        let gone = deletedBeforeLaunch(repo: repo, since: launchedAt)   // review R3 #5
        if isStartRepo {
            let snap = inspectGitDiff(repoPath: repo, base: initialCommit, keys: keys, since: launchedAt, excluding: Set(gone), work: work)
            return .init(head: snap.head.isEmpty ? nil : snap.head, fingerprint: snap.fingerprint, deletedBefore: gone)
        }
        return .init(head: gitHead(repoPath: repo, before: launchedAt) ?? currentGitHead(repoPath: repo), fingerprint: nil,
                     deletedBefore: gone)
    }

    /// ONR-83 review R3 #5 · tracked files missing from the work tree whose folder last changed before `since`.
    private static func deletedBeforeLaunch(repo: String, since: Date?) -> [String] {
        guard let since, let out = gitOutput(repo, ["-c", "core.quotePath=false", "diff", "HEAD", "--name-only", "--no-renames",
                                                    "--diff-filter=D"]) else { return [] }
        let paths = out.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
        let dated = paths.map { rel in
            (path: rel, modified: ReviewTargets.evidenceDate(rel, in: repo) { full in
                (try? FileManager.default.attributesOfItem(atPath: full))?[.modificationDate] as? Date
            })
        }
        let session = Set(ReviewTargets.sessionPaths(dated, since: since))
        return paths.filter { !session.contains($0) }
    }

    /// Short id of the commit HEAD was on at `date` (nil when unknown).
    private static func gitHead(repoPath: String, before date: Date?) -> String? {
        guard let date else { return nil }
        func run(_ args: [String]) -> String? {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            p.arguments = ["-C", repoPath] + args
            let pipe = Pipe(); p.standardOutput = pipe; p.standardError = Pipe()
            do { try p.run(); p.waitUntilExit() } catch { return nil }
            guard p.terminationStatus == 0 else { return nil }
            let s = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return s.isEmpty ? nil : s
        }
        guard let full = run(["rev-list", "-1", "--before=@\(Int(date.timeIntervalSince1970))", "HEAD"]) else { return nil }
        return run(["rev-parse", "--short", full])
    }

    /// ONR-44 / ONR-48: one round = one or two reviewers (two different vendors when the session asks for two). Each
    /// reviewer goes back and forth in the same session round after round; a new reviewer session opens only for a
    /// `ReviewSessionReason`, which is recorded on the round and shown in the popover and Agent Analysis.
    private func startAdversarialReviewRound(for item: BoardItem, repo: String, fingerprint: String, diffSummary: String,
                                             sameChange: Bool = false) {
        guard var orch = item.session.orchestration, sameChange || orch.canStartReviewRound else { return }
        let nextRound = orch.currentRound + 1
        var counted = orch; counted.beginRound(sameChange: sameChange)   // ONR-83: the round number within this change
        let roundInChange = counted.roundsThisChange
        let first = orch.reviewerAgent
            ?? OrchestrationPlanner.pickAdversarialReviewer(
                coder: item.session.agent,
                policy: routingPolicy(),
                usage: seats,
                settings: settings
            ).agent
        var agents = [first]
        // ONR-85: every companion that checks each change, with its role; sessions without a saved Crew keep the
        // reviewer / second-reviewer behaviour they had.
        let roles = CompanionRoles.load()
        var roleOf: [AgentKind: CompanionRole] = [:]
        var modelOf: [AgentKind: String] = [:]
        var companionIdOf: [AgentKind: String] = [:]   // ONR-108: each companion's scratch folder is named by its id
        if let crew = orch.crew {
            // Review R5 #3: with a saved Crew only its per-change companions check a change; none (plan-only, empty,
            // all switched off) means no round at all — the old reviewer is only for sessions without a Crew.
            let each = crew.eachChange(roles: roles).filter { settings.isAgentEnabled($0.agent) && $0.agent != item.session.agent }
            guard !each.isEmpty else { return }
            agents = each.map(\.agent)
            for c in each {
                roleOf[c.agent] = CompanionRoles.role(c.role, in: roles)
                if let m = c.model, !m.isEmpty { modelOf[c.agent] = m }   // review R5 #4: the companion's own model
                companionIdOf[c.agent] = c.id
            }
        } else if orch.dualReview == true {
            let enabled = AgentKind.allCases.filter { $0.isCodingAgent && !$0.isHosted && settings.isAgentEnabled($0) }
            if let second = ReviewMerge.savedOrPicked(orch.secondReviewerAgent, coder: item.session.agent, first: first, enabled: enabled, fenced: settings.noWaitingTrustAndFences),
               second != first {
                agents.append(second)
                orch.secondReviewerAgent = second
            }
        }
        let reviewDir = (settings.projectsFolder as NSString)
            .appendingPathComponent("labs/oneroof/scratchpad/review-loops/\(item.id)/round-\(nextRound)")
        try? FileManager.default.createDirectory(atPath: reviewDir, withIntermediateDirectories: true)
        let previous = orch.rounds.isEmpty ? [] : orch.activeReviewers

        var parts: [ReviewerVerdict] = []
        // ONR-108: "No waiting: trust and fences" on: companions start in their own scratch folder, read-only on the lead's
        // tree; a tool that cannot be fenced (Kimi) does not start, and its slot says why.
        let fenced = settings.noWaitingTrustAndFences
        let sessionData = (reviewDir as NSString).deletingLastPathComponent
        for agent in agents {
            let file = agents.count == 1 ? "verdict.md" : "verdict-\(agent.rawValue).md"
            let verdictPath = (reviewDir as NSString).appendingPathComponent(file)
            let scratch = RoleProfile.scratchFolder(sessionData: sessionData, companionId: companionIdOf[agent] ?? "reviewer-\(agent.rawValue)")
            // ONR-171: fenced to the session's whole review folder, not this round's: a reviewer is reused for later
            // rounds (round-N+1/…), and a round-only fence refused its next verdict (as standby companions never were).
            let fence = RoleProfile.companion(agent: agent, leadTree: repo, scratch: scratch, verdictFolder: sessionData)
            if fenced, let why = fence.unavailable {
                parts.append(ReviewerVerdict(agent: agent, sessionId: nil, verdictPath: verdictPath, verdict: .error, summary: why))
                continue
            }
            try? FileManager.default.removeItem(atPath: verdictPath)
            let basePrompt = OrchestrationPlanner.reviewerPrompt(
                coderName: item.session.name,
                coderAgent: item.session.agent,
                repoPath: repo,
                objective: item.session.objective.isEmpty ? item.session.name : item.session.objective,
                doneWhen: item.session.notes,
                round: roundInChange,
                maxRounds: orch.roundLimit,
                verdictPath: verdictPath,
                diffSummary: diffSummary,
                role: roleOf[agent] ?? .reviewer
            )
            let toldFence = fenced || agent == .opencode   // ONR-131: OpenCode companions are always fenced
            let prompt = toldFence ? RoleProfile.companionBrief(leadTree: repo, scratch: scratch) + "\n\n" + basePrompt : basePrompt
            // ONR-56: the standing reviewer of this agent for this primary, from any earlier run, not just this one.
            let prevId = ReviewSessionPolicy.standingReviewer(
                for: agent, rounds: orch.rounds,
                children: items.filter { $0.session.parentSessionId == item.id }.map {
                    .init(id: $0.id, agent: $0.session.agent, isReview: ReviewFold.isReview($0.session),
                          alive: $0.liveAgent != nil && $0.status != .exited, startedAt: $0.session.launchedAt)
                }) ?? previous.first(where: { $0.agent == agent })?.sessionId
            let prevItem = prevId.flatMap { self.item($0) }
            // ONR-171: a reviewer that cannot write its verdict is replaced by a fresh one instead of being reused: its
            // fence blocks its own verdict folder (a single round's folder, or an Antigravity deny over it from before
            // ONR-199), or its last round ended without a verdict file (any other cause, caught the next round).
            let cannotWrite = prevItem.map { RoleProfile.cannotWriteLaterVerdicts(agent: agent, args: $0.session.agentArgs,
                                                                                 writable: $0.session.openCodeRun?.writable ?? []) } ?? false
                || prevId.map { ReviewSessionPolicy.lostLastVerdict(by: $0, in: orch.rounds) } ?? false
            let decision = ReviewSessionPolicy.decide(.init(
                reviewerSessionId: prevId,
                reviewerAlive: prevItem.map { $0.liveAgent != nil && $0.status != .exited } ?? false,
                reviewerAgent: prevId == nil ? nil : agent,
                wantedAgent: agent,
                roundsWithReviewer: prevId.map { ReviewSessionPolicy.roundsReviewed(by: $0, in: orch.rounds) } ?? 0,
                deadlocked: ReviewSessionPolicy.isDeadlocked(orch.rounds, reviewer: agent),
                ownerAskedFresh: orch.freshReviewerNext == true,
                reviewerModel: prevItem?.session.model, wantedModel: modelOf[agent],   // review R6 #3
                cannotWriteVerdict: cannotWrite))
            switch decision {
            case .reuse(let sid):
                // Same reviewer, next round: the new round's prompt goes into its live conversation.
                if let rev = self.item(sid) {
                    deliverOrQueueToCoder(rev, text: (roundInChange == 1
                        ? "A new change by the coder is ready. Review the CURRENT state.\n\n"
                        : "Round \(roundInChange): the coder has worked on your findings. Review the CURRENT state again.\n\n") + prompt)
                }
                parts.append(ReviewerVerdict(agent: agent, sessionId: sid, verdictPath: verdictPath, sessionNote: decision.note))
            case .newSession:
                let revSession = launchCompanionSession(for: item, agent: agent, role: roleOf[agent] ?? .reviewer, repo: repo,
                    objective: "Adversarial review round \(roundInChange)/\(orch.roundLimit) for \(item.session.name)", prompt: prompt,
                    model: modelOf[agent] ?? (agent == orch.reviewerAgent ? orch.reviewerModel : nil),
                    fence: fenced ? fence : nil, scratch: scratch, verdictRoot: sessionData)
                parts.append(ReviewerVerdict(agent: agent, sessionId: revSession.id, verdictPath: verdictPath, sessionNote: decision.note))
            }
        }

        let record = ReviewRoundRecord(
            round: nextRound,
            reviewerAgent: agents.first ?? first,
            reviewerSessionId: parts.first?.sessionId,
            verdict: .pending,
            summary: parts.count > 1 ? "Two reviewers at work…" : "Reviewing diff…",
            details: "",
            diffFingerprint: fingerprint,
            startedAt: Date(),
            finishedAt: nil,
            reviewers: parts
        )
        var rec = record
        rec.change = counted.changeCount; rec.roundInChange = roundInChange
        orch.reviewerAgent = agents.first ?? first
        orch.beginRound(sameChange: sameChange)
        orch.goOnWithVerdictsInHand = nil   // review R2: a new round starts waiting again
        orch.reviewPhase = .reviewing
        orch.activeReviewerSessionId = parts.first?.sessionId
        orch.activeVerdictPath = parts.first?.verdictPath
        orch.lastReviewedFingerprint = fingerprint
        orch.freshReviewerNext = nil
        orch.rounds.append(rec)
        update(item) { $0.orchestration = orch }
    }

    /// A reused reviewer still shows its last round's "done" for a moment after the new round is sent: wait this long
    /// before a reviewer with no verdict counts as finished without one.
    private static let reviewerGrace: TimeInterval = 90

    private func pollActiveAdversarialReview(_ item: BoardItem, orch: SessionOrchestration) {
        guard !Self.engineVerdictInFlight.contains(item.id) else { return }   // ONR-149: its engine is deciding
        guard let round = orch.rounds.last else { return }
        var parts = orch.activeReviewers
        guard !parts.isEmpty else { return }
        let age = Date().timeIntervalSince(round.startedAt)
        var changed = false
        let goOn = orch.goOnWithVerdictsInHand == true, limit = ReviewHold.limit(orch)
        for k in parts.indices where parts[k].verdict == .pending {
            let path = parts[k].verdictPath
            guard !path.isEmpty else { continue }
            let rev = parts[k].sessionId.flatMap { self.item($0) }
            let finished = (rev == nil || rev.map { ReviewGate.atRest($0.status) || $0.status == .exited } == true) && age > Self.reviewerGrace
            let raw = FileManager.default.fileExists(atPath: path) ? (try? String(contentsOfFile: path, encoding: .utf8)) : nil
            let hasText = !(raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let modified = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
            let settled = hasText && OrchestrationPlanner.verdictReady(reviewerFinished: finished, modifiedAt: modified)
            let parsed = settled ? OrchestrationPlanner.parseVerdict(raw ?? "") : nil
            switch ReviewHold.decide(hasText: hasText, settled: settled, parsedIsError: parsed?.kind == .error, finished: finished,
                                     age: age, limit: limit, goOn: goOn) {
            case .take:
                if let parsed { parts[k].verdict = parsed.kind; parts[k].summary = parsed.summary; parts[k].details = parsed.body; changed = true }
            case .finishedWithoutVerdict:
                parts[k].verdict = .error
                // ONR-166: its screen says why (a usage limit and when it resets), and no new round starts before then.
                let screen = (rev?.liveAgent).flatMap { try? runtime.read(pane: $0, lines: 40) } ?? ""
                if let why = ReviewerOutage.reason(screen: screen, agent: parts[k].agent) {
                    parts[k].summary = why
                    let until = ReviewerOutage.until(screen: screen)
                    update(item) { s in s.orchestration?.reviewerOutUntil = until }
                } else {
                    parts[k].summary = "\(parts[k].agent.displayName) finished without writing its verdict — inspect the reviewer session"
                    parts[k].lostVerdict = true   // ONR-171: the next round starts a fresh reviewer for this agent
                }
                changed = true
            case .stopWaiting:   // ONR-67 + review R2 #1: also when a partial file sits there
                parts[k].verdict = .error
                parts[k].summary = ReviewHold.notWaitedFor(parts[k].agent, age: age, goOn: goOn)
                changed = true
            case .keepWaiting:
                break
            }
        }
        // Review R1 #1: an opt-in engine's round with every answer in but nothing settled is decided again.
        guard changed || ReviewEngine.needsVerdictDecision(orch) else { return }
        let merged = ReviewMerge.combine(parts)
        if merged.kind == .pending {
            update(item) { s in
                guard let n = s.orchestration?.rounds.indices.last else { return }
                s.orchestration?.rounds[n].reviewers = parts
            }
            return
        }
        let revAgent = parts.first(where: { $0.verdict == .findings })?.agent ?? orch.reviewerAgent ?? .codex
        let roundNum = orch.roundsThisChange

        // ONR-149: a session on an opt-in engine keeps the verdicts now, then lets the engine decide what they lead to.
        if orch.pinnedEngine.needsRuntime {
            update(item) { s in
                guard let n = s.orchestration?.rounds.indices.last else { return }
                s.orchestration?.rounds[n].reviewers = parts
            }
            askEngineAboutVerdicts(item, orch, merged: merged.kind, parts: parts) { [weak self] phase, sendFix in
                guard let self, let fresh = self.item(item.id) else { return }
                self.settleRound(fresh, parts: parts, merged: merged, phase: phase)
                if sendFix {
                    let fixText = OrchestrationPlanner.coderFixPrompt(round: roundNum, maxRounds: orch.roundLimit,
                                                                      reviewerAgent: revAgent, verdictBody: merged.body)
                    if let now = self.item(item.id) { self.deliverOrQueueToCoder(now, text: fixText) }
                } else if phase.isSettled, let now = self.item(item.id) {   // ONR-163: tell the lead how it ended
                    self.deliverOrQueueToCoder(now, text: OrchestrationPlanner.coderSettledMessage(
                        round: roundNum, maxRounds: orch.roundLimit, passed: phase == .passed, summary: merged.summary,
                        failed: merged.kind == .error))   // ONR-166
                }
            }
            return
        }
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
            o.goOnWithVerdictsInHand = nil   // ONR-67: one round's "go on" only

            o.reviewPhase = o.phaseAfter(merged.kind)   // ONR-83: the cap counts this change's rounds
            // ONR-149: native's decision is logged like the opt-in engines' (no change to what it decides).
            o.record(EngineDecision(engine: "native", event: "verdicts",
                                    decision: o.reviewPhase == .passed ? "pass" : o.reviewPhase == .fixing ? "fix" : "ask_owner",
                                    reason: "native rules (\(ReviewEngine.wire(merged.kind)), round \(roundNum) of \(orch.roundLimit))",
                                    round: o.currentRound))
            s.orchestration = o
        }

        if merged.kind == .findings, roundNum < orch.roundLimit {
            let fixText = OrchestrationPlanner.coderFixPrompt(
                round: roundNum,
                maxRounds: orch.roundLimit,
                reviewerAgent: revAgent,
                verdictBody: merged.body
            )
            if let fresh = self.item(item.id) {
                deliverOrQueueToCoder(fresh, text: fixText)
            }
        } else if let fresh = self.item(item.id), fresh.session.orchestration?.reviewPhase.isSettled == true {
            // ONR-163: a PASS, or findings on the last round, still tells the lead how it ended.
            deliverOrQueueToCoder(fresh, text: OrchestrationPlanner.coderSettledMessage(
                round: roundNum, maxRounds: orch.roundLimit, passed: merged.kind == .pass, summary: merged.summary,
                failed: merged.kind == .error))   // ONR-166
        }
    }

    /// ONR-149 · records a finished round exactly as native does, with the phase the session's engine chose.
    func settleRound(_ item: BoardItem, parts: [ReviewerVerdict], merged: (kind: ReviewVerdictKind, summary: String, body: String),
                     phase: ReviewLoopPhase) {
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
            o.goOnWithVerdictsInHand = nil
            o.reviewPhase = phase
            s.orchestration = o
        }
    }

    /// ONR-44 · the owner's "Fresh reviewer next round": the next round opens new reviewer sessions.
    func requestFreshReviewer(_ item: BoardItem, _ on: Bool = true) {
        update(item) { s in
            s.orchestration?.freshReviewerNext = on ? true : nil
            s.orchestration?.reviewerOutUntil = nil   // Claude review #1: a new reviewer is not out of usage
        }
    }

    func deliverOrQueueToCoder(_ item: BoardItem, text: String) {
        guard let agent = item.liveAgent, item.session.agent.isAgent else {
            update(item) { $0.pendingMessages.append(text) }
            return
        }
        let snap = lastSnapshotSessions[agent]
        let quietAgy = item.session.agent == .agy && item.status == .running
            && Date().timeIntervalSince(snap?.activeAt ?? Date()) >= Session.quietSeconds
        let screen = quietAgy ? (try? runtime.read(pane: agent, lines: 12)) : nil   // Claude review #5
        guard Session.canDeliver(item.status, agent: item.session.agent, ready: snap?.ready ?? false,
                                 lastOutput: snap?.activeAt, screen: screen) else {   // ONR-161: Antigravity at its prompt too
            update(item) { $0.pendingMessages.append(text) }
            return
        }
        let r = runtime, id = item.id
        DispatchQueue.global().async { [weak self] in
            do { try submitOnce(r, agent, text: text) } catch is SubmitEnterNotSent {
                NSLog("One Roof: the fix prompt was typed in but Enter failed twice; not retyped (ONR-149 review R3 #4)")
            } catch {
                // Review R1 #7 (ONR-149): a failed delivery is queued for the next chance, not lost.
                NSLog("One Roof: could not type into the lead (\(error)); queued for its next turn")
                DispatchQueue.main.async {
                    guard let self, let fresh = self.item(id) else { return }
                    self.update(fresh) { $0.pendingMessages.append(text) }
                }
            }
        }
    }

    // MARK: Lightweight Git Diff Fingerprint (runs off main thread)

    private struct GitDiffSnapshot {
        var head: String = ""
        let hasChanges: Bool
        let fingerprint: String
        let summary: String
    }

    private static func inspectGitDiff(repoPath: String, base initialCommit: String? = nil, keys: [String] = [],
                                       since: Date? = nil, excluding: Set<String> = [],
                                       work: ReviewTargets.SessionWork = .everything) -> GitDiffSnapshot {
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
            do { try p.run() } catch { return "" }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            guard p.terminationStatus == 0 else { return "" }
            return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        func lines(_ out: String) -> [String] { out.split(separator: "\n").map(String.init).filter { !$0.isEmpty } }
        func dated(_ paths: [String]) -> [(path: String, modified: Date?)] {
            paths.map { rel in
                // ONR-83 review R2 #5: a deleted file has no date of its own; its folder's is the evidence of when.
                (rel, ReviewTargets.evidenceDate(rel, in: repoPath) { full in
                    (try? fm.attributesOfItem(atPath: full))?[.modificationDate] as? Date
                })
            }
        }
        let head = git(["rev-parse", "--short", "HEAD"])
        // ONR-83: only the edits made since the session started are its work; older dirt in the repo is not.
        let trackedSince = ReviewTargets.sessionPaths(dated(lines(git(["-c", "core.quotePath=false", "diff", "HEAD", "--name-only", "--no-renames"]))), since: since)
            .filter { !excluding.contains($0) }
        let untrackedSince = ReviewTargets.sessionPaths(
            dated(lines(git(["-c", "core.quotePath=false", "ls-files", "--others", "--exclude-standard"]))), since: since)
        // ONR-210: of those, only the files that are this session's own (not a scan's reports, not another session's).
        let tracked = work.paths(trackedSince, in: repoPath)
        let untrackedPaths = work.paths(untrackedSince, in: repoPath)
        let scope = tracked + untrackedPaths
        let status = scope.isEmpty ? "" : git(["status", "--porcelain", "--"] + scope)
        let stat = tracked.isEmpty ? "" : git(["diff", "--stat", "--"] + tracked)
        let cachedStat = tracked.isEmpty ? "" : git(["diff", "--cached", "--stat", "--"] + tracked)
        let dirty = !scope.isEmpty
        let base = initialCommit ?? ""
        let headMoved = !head.isEmpty && !base.isEmpty && head != base
        let fullLog = headMoved ? git(["log", "--format=" + ReviewDiff.logFormat, "\(base)..\(head)"]) : ""
        // ONR-19: only this session's own commits are its deliverable; another session's commit on a shared branch is not.
        let own = ReviewDiff.deliverableCommits(fullLog.split(separator: "\n").map(String.init), keys: keys)
        let commitLog = own.joined(separator: "\n")
        let hasChanges = ReviewDiff.hasDeliverable(dirty: dirty, own: own)   // ONR-65 review R1 #3b
        // ONR-19: a content digest (full patch + untracked file hashes), stable across launches; `hashValue` was
        // reseeded every launch and `--stat` missed same-count edits.
        let patch = head.isEmpty || tracked.isEmpty ? "" : git(["diff", "HEAD", "--binary", "--"] + tracked)
        let untrackedHashes = untrackedPaths.isEmpty ? [] : gitHashObjects(repoPath: repoPath, paths: untrackedPaths)
        let fp = ReviewDiff.fingerprint(head: commitLog, trackedPatch: patch, untracked: untrackedHashes)
        var parts: [String] = []
        if !head.isEmpty { parts.append("HEAD: \(head)" + (headMoved ? " (moved from \(base))" : "")) }
        if !commitLog.isEmpty { parts.append("new commits:\n\(commitLog)") }
        if !status.isEmpty {
            let lines = status.components(separatedBy: .newlines).prefix(25).joined(separator: "\n")
            parts.append("git status (changed since the session started):\n\(lines)")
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

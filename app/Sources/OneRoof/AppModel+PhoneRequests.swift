import Foundation
import OneRoofCore

// ONR-98 · The iPad's Mac-only actions, taken by the app (see OneRoofCore/PhoneRequests.swift). Every action calls the
// same function the Mac's own button calls; nothing here types into a terminal or answers an agent's prompt.
extension AppModel {
    /// Once a second from the app's timer: says the app is reading the folder, then takes every waiting request.
    func tickPhoneRequests(now: Date = Date()) {
        guard !SelfTest.isActive || ProcessInfo.processInfo.environment["ONEROOF_PHONE_REQUESTS_DIR"] != nil else { return }
        let folder = Self.phoneRequestsFolder
        let t = now.timeIntervalSince1970
        if Int(t) % 5 == 0 || !FileManager.default.fileExists(atPath: (folder as NSString).appendingPathComponent("app.json")) {
            let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
            PhoneRequests.heartbeat(folder: folder, version: version, now: t)
        }
        if Int(t) % 60 == 0 { PhoneRequests.sweep(folder: folder, now: t) }
        for r in PhoneRequests.pending(folder: folder) {
            if PhoneRequests.expired(r, now: t) {
                PhoneRequests.finish(folder: folder, .init(id: r.id, ok: false, message: "Expired: One Roof was not reading requests when it was sent.", done: t))
                continue
            }
            handlePhoneRequest(r) { result in PhoneRequests.finish(folder: folder, result) }
        }
    }

    static var phoneRequestsFolder: String {
        ProcessInfo.processInfo.environment["ONEROOF_PHONE_REQUESTS_DIR"] ?? PhoneRequests.folder()
    }

    /// The row the iPad means: a saved session's id, or an adopted one's "adopted-<runtime id>"; also its runtime id.
    func phoneItem(_ id: String?) -> BoardItem? {
        guard let id, !id.isEmpty else { return nil }
        return item(id) ?? items.first { $0.liveAgent == id || $0.session.runtimeId == id }
    }

    func handlePhoneRequest(_ r: PhoneRequest, done: @escaping (PhoneRequestResult) -> Void) {
        func answer(_ ok: Bool, _ msg: String, session: String? = nil, steps: [PhoneRequestStep]? = nil) {
            done(.init(id: r.id, ok: ok, message: msg, session: session, steps: steps, done: Date().timeIntervalSince1970))
        }
        let sessionActions: Set<String> = ["review.goOn", "review.stop", "session.rename", "session.sticker", "session.issue"]
        var target: BoardItem?
        if sessionActions.contains(r.action) {
            guard let it = phoneItem(r.session) else { return answer(false, "That session is not in One Roof on the Mac.") }
            target = it
        }
        switch r.action {
        case "review.goOn":
            let it = target!
            guard let o = it.session.orchestration, o.reviewPhase == .reviewing else {
                return answer(false, "No review is running on \(it.session.name).")
            }
            goOnWithVerdictsInHand(it)
            answer(true, "Going on with the verdicts in hand.")
        case "review.stop":
            let it = target!
            guard let o = it.session.orchestration, o.adversarialReviewEnabled else {
                return answer(false, "Reviews are already off for \(it.session.name).")
            }
            stopAdversarialReview(it)
            answer(true, "Reviews stopped for \(it.session.name).")
        case "session.rename":
            let it = target!, n = r.arg("name")
            guard !n.isEmpty, n.count <= 120, !n.contains(where: \.isNewline) else { return answer(false, "Give a name (one line, up to 120 characters).") }
            rename(it, n)
            answer(true, "Renamed to \(n).")
        case "session.sticker":
            let it = target!, tag = r.arg("sticker")
            guard PhoneRequests.stickerAllowed(tag) else { return answer(false, "That sticker can't be set from the iPad.") }
            let on = it.session.tags.contains { Sticker.resolve($0).id == Sticker.resolve(tag).id }
            toggleSticker(it, tag)
            answer(true, (on ? "Removed " : "Added ") + Sticker.resolve(tag).label + ".")
        case "session.issue":
            let it = target!
            guard let key = PhoneRequests.issueKey(r.arg("issue")) else { return answer(false, "Give an issue key like ONR-98.") }
            guard linear.hasKey else { return answer(false, "One Roof has no Linear key (Settings › Linear).") }
            let lin = linear
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let found = try? lin.issue(key: key)
                DispatchQueue.main.async {
                    guard let self, let f = found ?? nil else { return answer(false, "\(key) was not found in Linear.") }
                    guard let fresh = self.item(it.id) else { return answer(false, "The session is gone.") }
                    if fresh.session.ticket == f.issue.identifier || fresh.session.moreTickets.contains(where: { $0.key == f.issue.identifier }) {
                        return answer(false, "\(key) is already on \(fresh.session.name).")
                    }
                    self.attachIssue(f.issue, team: f.team, project: f.project, to: fresh, tellAgent: true)
                    answer(true, "\(key) attached to \(fresh.session.name).")
                }
            }
        case "session.new":
            newSessionFromPhone(r, answer: answer)
        case "work.plan", "work.start":
            let objective = r.arg("objective")
            guard !objective.isEmpty else { return answer(false, "Say what the work is.") }
            let repo = r.arg("repo").isEmpty ? Workspace.projectsRoot : Workspace.expand(r.arg("repo"))
            guard Workspace.folderExists(repo) else { return answer(false, "That folder is not on this Mac.") }
            let p = WorkCenter.shared.planFor(self, objective: objective, doneWhen: r.arg("doneWhen"), repo: repo, budget: r.arg("budget"))
            let steps = p.steps.map { s -> PhoneRequestStep in
                let a = p.allocation(s.id)
                return PhoneRequestStep(id: s.id, title: s.title, kind: s.kind, seat: a?.seat?.label, model: a?.seat?.model,
                                        reason: a?.reason, mode: a?.seat.map { settings.permissionMode(for: $0.agent).label(for: $0.agent) },
                                        after: s.depends)
            }
            if r.action == "work.plan" {
                return answer(true, "\(steps.count) steps planned (a dry run: nothing started, no quota spent).", steps: steps)
            }
            guard WorkCenter.shared.startNow(self, plan: p) else {
                return answer(false, "A step has no seat that can take it, so nothing started.", steps: steps)
            }
            answer(true, "Started \(steps.count) steps as agentless work; each starts in your permission mode for its agent.", steps: steps)
        default:
            answer(false, "This version of One Roof can't do \(r.action).")
        }
    }

    /// G-09 · a session started from the iPad with the New Session sheet's review strip and delegation, so the review
    /// orchestrator exists for it (a session the helper starts by itself has none).
    private func newSessionFromPhone(_ r: PhoneRequest, answer: (Bool, String, String?, [PhoneRequestStep]?) -> Void) {
        guard let agent = AgentKind(rawValue: r.arg("agent")), agent.isAgent, !agent.isHosted else {
            return answer(false, "Choose a coding agent (Claude, Codex, Gemini …).", nil, nil)
        }
        guard settings.isAgentEnabled(agent) else { return answer(false, "\(agent.displayName) is turned off in Settings.", nil, nil) }
        let repo = r.arg("folder").isEmpty ? Workspace.projectsRoot : Workspace.expand(r.arg("folder"))
        guard Workspace.folderExists(repo) else { return answer(false, "That folder is not on this Mac.", nil, nil) }
        let review = r.arg("review") == "on"
        let rounds = PhoneRequests.rounds(r.arg("rounds"))
        let cap = PhoneRequests.subagents(r.arg("subagents"))
        let two = r.arg("two") == "on"
        let reviewer: (agent: AgentKind, model: String?) = {
            if let ov = AgentKind(rawValue: r.arg("reviewer")), ov.isAgent, !ov.isHosted, settings.isAgentEnabled(ov) { return (ov, nil) }
            let s = OrchestrationPlanner.pickAdversarialReviewer(coder: agent, policy: routingPolicy(), usage: seats, settings: settings)
            return (s.agent, s.model)
        }()
        var o = SessionOrchestration(
            maxSubagents: cap, allowMeteredSubagents: false,
            delegationRoster: OrchestrationPlanner.buildDelegationRoster(lead: agent, maxSubagents: cap, allowMeteredAPI: false,
                                                                         settings: settings, usage: seats),
            adversarialReviewEnabled: review,
            reviewerAgent: review ? reviewer.agent : nil, reviewerModel: review ? reviewer.model : nil,
            maxReviewRounds: rounds, reviewPhase: review ? .awaitingDeliverable : .inactive,
            initialCommit: review ? AppModel.currentGitHead(repoPath: repo) : nil, dualReview: review ? two : nil)
        var companions: [Companion] = []
        if review {
            companions.append(Companion(id: "reviewer-1", role: "reviewer", agent: reviewer.agent, model: reviewer.model))
            if two {
                let enabled = AgentKind.allCases.filter { $0.isAgent && !$0.isHosted && settings.isAgentEnabled($0) }
                if let second = ReviewMerge.secondReviewer(coder: agent, first: reviewer.agent, enabled: enabled), second != reviewer.agent {
                    companions.append(Companion(id: "reviewer-2", role: "reviewer", agent: second))
                }
            }
        }
        o.crew = CrewSetup(companions: companions, roundsPerChange: rounds,
                           subagents: SubagentPolicy(mode: cap > 0 ? .managed : .off, cap: cap, allowed: o.delegationRoster.map(\.agent)))
        var opening = r.arg("prompt")
        let block = OrchestrationPlanner.delegationPromptBlock(for: o)
        if !block.isEmpty { opening = opening.isEmpty ? block : opening + "\n\n" + block }
        let title = r.arg("name").isEmpty ? String(r.arg("prompt").prefix(48)) : r.arg("name")
        var s = Session(name: title.isEmpty ? agent.displayName + " (iPad)" : title, agent: agent,
                        account: settings.defaults(for: agent).account ?? AccountResolver.choices(for: agent).first,
                        repoPath: repo, workstream: Workspace.workstream(in: title), objective: r.arg("doneWhen"),
                        openingMessage: opening, lifecycle: .next, startInRepo: repo != Workspace.projectsRoot)
        s.orchestration = o
        let mode = settings.permissionMode(for: agent)
        s.permissionMode = mode
        s.permissionFlags = settings.permissionFlags(for: agent, mode: mode)
        createPlanned(s, launchNow: true, select: false)
        let what = review ? "with \(reviewer.agent.displayName) reviewing, up to \(rounds) round\(rounds == 1 ? "" : "s")" : "with no review"
        answer(true, "Started \(s.name) on \(agent.displayName) \(what).", s.id, nil)
    }
}

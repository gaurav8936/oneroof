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
        let queue = Self.phoneQueue
        for r in queue.take(folder: folder) {   // review R1 (Antigravity #1): a request still being handled is skipped
            if PhoneRequests.expired(r, now: t) {
                queue.finish(folder: folder, .init(id: r.id, ok: false, message: "Expired: One Roof was not reading requests when it was sent.", done: t))
                continue
            }
            handlePhoneRequest(r) { result in
                if Thread.isMainThread { queue.finish(folder: folder, result) }
                else { DispatchQueue.main.async { queue.finish(folder: folder, result) } }
            }
        }
    }

    static let phoneQueue = PhoneRequestQueue()

    static var phoneRequestsFolder: String {
        ProcessInfo.processInfo.environment["ONEROOF_PHONE_REQUESTS_DIR"] ?? PhoneRequests.folder()
    }

    /// The row the iPad means: a saved session's id, or an adopted one's "adopted-<runtime id>"; also its runtime id.
    func phoneItem(_ id: String?) -> BoardItem? {
        guard let id, !id.isEmpty else { return nil }
        return item(id) ?? items.first { $0.liveAgent == id || $0.session.runtimeId == id }
    }

    func handlePhoneRequest(_ r: PhoneRequest, done: @escaping (PhoneRequestResult) -> Void) {
        func answer(_ ok: Bool, _ msg: String, session: String? = nil, steps: [PhoneRequestStep]? = nil, fingerprint: String? = nil) {
            done(.init(id: r.id, ok: ok, message: msg, session: session, steps: steps, fingerprint: fingerprint,
                       done: Date().timeIntervalSince1970))
        }
        let sessionActions: Set<String> = ["review.goOn", "review.stop", "session.rename", "session.sticker", "session.issue",
                                           "session.continue"]   // ONR-202: the session to continue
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
        case "session.schedule":
            scheduleSessionFromRequest(r, answer: answer)
        case "session.continue":
            continueSessionFromRequest(r, from: target!, answer: answer)
        case "work.plan", "work.start":
            let objective = r.arg("objective")
            guard !objective.isEmpty else { return answer(false, "Say what the work is.") }
            let repo = r.arg("repo").isEmpty ? Workspace.projectsRoot : Workspace.expand(r.arg("repo"))
            guard Workspace.folderExists(repo) else { return answer(false, "That folder is not on this Mac.") }
            let p = WorkCenter.shared.planFor(self, objective: objective, doneWhen: r.arg("doneWhen"), repo: repo, budget: r.arg("budget"))
            let steps = p.steps.map { s -> PhoneRequestStep in
                let a = p.allocation(s.id)
                return PhoneRequestStep(id: s.id, title: s.title, kind: s.kind, seat: a?.seat?.label, model: a?.seat?.model,
                                        reason: a?.reason, mode: a?.seat.map { settings.launchPermissionMode(for: $0.agent).label(for: $0.agent) },   // ONR-112 R1 #2
                                        after: s.depends)
            }
            let fp = PhoneRequests.fingerprint(steps, repo: repo, objective: objective, doneWhen: r.arg("doneWhen"), budget: r.arg("budget"))
            if r.action == "work.plan" {
                return answer(true, "\(steps.count) steps planned (a dry run: nothing started, no quota spent).", steps: steps, fingerprint: fp)
            }
            // Review R1 (Codex #1): only the plan the owner previewed starts; a changed seat, step or model needs a new preview.
            guard !r.arg("fingerprint").isEmpty, r.arg("fingerprint") == fp else {
                return answer(false, "The plan changed since you previewed it (a step, seat, model, permission mode or the work itself). Plan again, then Start.",
                              steps: steps, fingerprint: fp)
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
    private func newSessionFromPhone(_ r: PhoneRequest, launch: Bool = true,
                                     answer: (Bool, String, String?, [PhoneRequestStep]?, String?) -> Void) {
        guard let agent = AgentKind(rawValue: r.arg("agent")), agent.isCodingAgent else {   // ONR-131: no Operators
            return answer(false, "Choose a coding agent (Claude, Codex, Gemini, OpenCode …).", nil, nil, nil)
        }
        // ONR-147: an open-weight lead (OpenCode / Goose) names its model; the saved connection that runs it, Fireworks first.
        var hosted: HostedConnection? = nil
        if agent.isHosted {
            guard let c = settings.hostedConnections.picking(model: r.arg("model")) else {
                return answer(false, "Name an open-weight model a saved connection can run (model: glm, deepseek, kimi …).", nil, nil, nil)
            }
            hosted = c
        }
        guard settings.isAgentEnabled(agent) else { return answer(false, "\(agent.displayName) is turned off in Settings.", nil, nil, nil) }
        let repo = r.arg("folder").isEmpty ? Workspace.projectsRoot : Workspace.expand(r.arg("folder"))
        guard Workspace.folderExists(repo) else { return answer(false, "That folder is not on this Mac.", nil, nil, nil) }
        let review = r.arg("review") == "on"
        let rounds = PhoneRequests.rounds(r.arg("rounds"))
        let cap = PhoneRequests.subagents(r.arg("subagents"))
        let two = r.arg("two") == "on"
        let reviewer: (agent: AgentKind, model: String?) = {
            // Review R1 (Antigravity #2): never the lead itself; Auto (another family) instead.
            if let raw = PhoneRequests.reviewerOverride(r.arg("reviewer"), lead: agent.rawValue), let ov = AgentKind(rawValue: raw),
               ov.isCodingAgent, !ov.isHosted, settings.isAgentEnabled(ov) { return (ov, nil) }
            let s = OrchestrationPlanner.pickAdversarialReviewer(coder: agent, policy: routingPolicy(), usage: seats, settings: settings)
            return (s.agent, s.model)
        }()
        // ONR-154 · the phone's Crew (preset or custom companions, helpers): worked out as the Mac's sheet does.
        if !r.arg("crew").isEmpty {
            return newCrewSessionFromPhone(r, agent: agent, repo: repo, reviewer: reviewer, hosted: hosted, launch: launch, answer: answer)
        }
        // Review R2 (Codex #7): the reviewer must be another agent that is turned on; never fall back to a disabled one.
        if review, reviewer.agent == agent || !settings.isAgentEnabled(reviewer.agent) || reviewer.agent.isHosted {
            return answer(false, "No other agent is turned on to review \(agent.displayName). Turn one on in Settings, or start without a review.", nil, nil, nil)
        }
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
                let enabled = AgentKind.allCases.filter { $0.isCodingAgent && !$0.isHosted && settings.isAgentEnabled($0) }
                if let second = ReviewMerge.secondReviewer(coder: agent, first: reviewer.agent, enabled: enabled, fenced: settings.noWaitingTrustAndFences), second != reviewer.agent {
                    companions.append(Companion(id: "reviewer-2", role: "reviewer", agent: second))
                }
            }
        }
        o.crew = CrewSetup(companions: companions, roundsPerChange: rounds,
                           subagents: SubagentPolicy(mode: cap > 0 ? .managed : .off, cap: cap, allowed: o.delegationRoster.map(\.agent)))
        pinEngine(&o)   // ONR-149
        var opening = r.arg("prompt")
        let block = OrchestrationPlanner.delegationPromptBlock(for: o)
        if !block.isEmpty { opening = opening.isEmpty ? block : opening + "\n\n" + block }
        let title = r.arg("name").isEmpty ? String(r.arg("prompt").prefix(48)) : r.arg("name")
        var s = Session(name: title.isEmpty ? agent.displayName + (launch ? " (iPad)" : " (scheduled)") : title, agent: agent,
                        account: settings.defaults(for: agent).account ?? AccountResolver.choices(for: agent).first,
                        repoPath: repo, workstream: Workspace.workstream(in: title), objective: r.arg("doneWhen"),
                        openingMessage: opening, lifecycle: .next, startInRepo: repo != Workspace.projectsRoot)
        s.orchestration = o
        if let hosted { s.hostedConnectionID = hosted.id; s.model = hosted.model }   // ONR-147
        let perm = settings.launchPermission(for: agent)   // ONR-112
        s.permissionMode = perm.mode
        s.permissionFlags = perm.flags
        if !r.arg("issue").isEmpty { s.ticket = r.arg("issue") }   // ONR-111: the Linear issue the work belongs to
        if !r.arg("workstream").isEmpty { s.workstream = r.arg("workstream") }
        unattendedLaunches.insert(s.id)   // ONR-122: never a blocking question for a launch nobody at the Mac asked for
        createPlanned(s, launchNow: launch, select: false)
        let what = review ? "with \(reviewer.agent.displayName) reviewing, up to \(rounds) round\(rounds == 1 ? "" : "s")" : "with no review"
        answer(true, "\(launch ? "Started" : "Saved") \(s.name) on \(agent.displayName) \(what).", s.id, nil, nil)
    }

    /// ONR-154 · `session.new` with a `crew`: the companions and subagent policy from `PhoneRequests.crewPlan`, saved
    /// exactly as New Session saves them (orchestration + Crew), so the review loop and the delegate door exist.
    private func newCrewSessionFromPhone(_ r: PhoneRequest, agent: AgentKind, repo: String,
                                         reviewer: (agent: AgentKind, model: String?), hosted: HostedConnection? = nil, launch: Bool,
                                         answer: (Bool, String, String?, [PhoneRequestStep]?, String?) -> Void) {
        let roles = CompanionRoles.load()
        let enabled = AgentKind.allCases.filter { $0.isCodingAgent && !$0.isHosted && settings.isAgentEnabled($0) }   // ONR-131
        let plan: PhoneCrewPlan
        switch PhoneRequests.crewPlan(crew: r.arg("crew"), companions: r.arg("companions"), helpers: r.arg("helpers"),
                                      subagents: r.arg("subagents"), two: r.arg("two") == "on", lead: agent,
                                      reviewer: reviewer.agent, reviewerModel: reviewer.model, enabled: enabled, roles: roles) {
        case .failure(let e): return answer(false, e.message, nil, nil, nil)
        case .success(let p): plan = p
        }
        // Review R2 (Codex #2): the seat and model picked on the phone, or the agent's defaults when none was sent.
        let pick: (account: String?, model: String?)
        // ONR-147 merge: an open-weight lead's `model` picked its connection above, so it is not a CLI model here.
        switch PhoneRequests.seatAndModel(seat: r.arg("seat"), model: hosted == nil ? r.arg("model") : "", agent: agent,
                                          accounts: AgentAccounts.accounts(for: agent).map(\.id)) {
        case .failure(let e): return answer(false, e.message, nil, nil, nil)
        case .success(let p): pick = p
        }
        let rounds = PhoneRequests.rounds(r.arg("rounds"))
        // Review R8 (Codex #1): built in OneRoofCore with the engine pinned from Settings, as every new session.
        let chosen = settings.orchestrationSDK
        let o = PhoneRequests.crewOrchestration(
            plan: plan, roles: roles, rounds: rounds,
            roster: OrchestrationPlanner.buildDelegationRoster(lead: agent, maxSubagents: plan.cap, allowMeteredAPI: false,
                                                               settings: settings, usage: seats)
                .filter { plan.allowed.isEmpty || plan.allowed.contains($0.agent) },
            initialCommit: { AppModel.currentGitHead(repoPath: repo) },
            chosen: chosen, runtime: engineRuntimeForPin(chosen))
        var opening = r.arg("prompt")
        let block = OrchestrationPlanner.delegationPromptBlock(for: o)
        if !block.isEmpty { opening = opening.isEmpty ? block : opening + "\n\n" + block }
        let title = r.arg("name").isEmpty ? String(r.arg("prompt").prefix(48)) : r.arg("name")
        var s = Session(name: title.isEmpty ? agent.displayName + (launch ? " (iPhone)" : " (scheduled)") : title, agent: agent,
                        account: pick.account ?? settings.defaults(for: agent).account ?? AccountResolver.choices(for: agent).first,
                        repoPath: repo, workstream: Workspace.workstream(in: title), objective: r.arg("doneWhen"),
                        openingMessage: opening, lifecycle: .next, startInRepo: repo != Workspace.projectsRoot)
        s.orchestration = o
        if let m = pick.model { s.model = m }   // launched with --model, as the Mac's own sheet does
        if let hosted { s.hostedConnectionID = hosted.id; s.model = hosted.model }   // ONR-147: an open-weight lead
        let perm = settings.launchPermission(for: agent)   // ONR-112
        s.permissionMode = perm.mode
        s.permissionFlags = perm.flags
        if let key = PhoneRequests.issueKey(r.arg("issue")) { s.ticket = key }
        if !r.arg("workstream").isEmpty { s.workstream = r.arg("workstream") }
        unattendedLaunches.insert(s.id)   // ONR-122
        createPlanned(s, launchNow: launch, select: false)
        let crewLine = plan.companions.isEmpty ? "no companions" : CrewPresetPlan.line(plan.companions, roles: roles)
        let helpers = plan.cap > 0 ? ", up to \(plan.cap) helper\(plan.cap == 1 ? "" : "s") (\(plan.allowed.map(\.displayName).joined(separator: ", ")))" : ""
        let on = [s.account, s.model].compactMap { $0 }.joined(separator: " · ")
        answer(true, "\(launch ? "Started" : "Saved") \(s.name) on \(on.isEmpty ? agent.displayName : on): \(crewLine)\(helpers).", s.id, nil, nil)
    }

    /// ONR-202 · "last call and continue": a NEW session with `from`'s setup (lead, seat, model, permission mode, review
    /// and delegation set-up, Crew, engine, folder, issue), its run state fresh, opening with the handoff in `prompt`.
    /// Overrides: `agent`/`model`/`seat` (another lead), `reviewer`/`reviewerModel` or `review` "off", `name`, `folder`.
    /// `chain` = continuations the new session may still start (0 = it ends with a plain last call). `dryRun` "on"
    /// answers with what it would start, and starts nothing.
    private func continueSessionFromRequest(_ r: PhoneRequest, from it: BoardItem,
                                            answer: (Bool, String, String?, [PhoneRequestStep]?, String?) -> Void) {
        let src = it.session
        var ov = ContinueOverrides(name: r.arg("name").isEmpty ? nil : r.arg("name"),
                                   folder: r.arg("folder").isEmpty ? nil : Workspace.expand(r.arg("folder")))
        if let f = ov.folder, !Workspace.folderExists(f) { return answer(false, "That folder is not on this Mac.", nil, nil, nil) }
        var hosted: HostedConnection? = nil
        if !r.arg("agent").isEmpty {
            guard let a = AgentKind(rawValue: r.arg("agent")), a.isCodingAgent else {
                return answer(false, "Choose a coding agent as the lead (Claude, Codex, Gemini, OpenCode …).", nil, nil, nil)
            }
            guard settings.isAgentEnabled(a) else { return answer(false, "\(a.displayName) is turned off in Settings.", nil, nil, nil) }
            ov.agent = a
        }
        let lead = ov.agent ?? src.agent
        if ov.changesLead(from: src.agent) || !r.arg("model").isEmpty || !r.arg("seat").isEmpty {
            if lead.isHosted {
                guard let c = settings.hostedConnections.picking(model: r.arg("model").isEmpty ? (src.model ?? "") : r.arg("model")) else {
                    return answer(false, "Name an open-weight model a saved connection can run (model: glm, deepseek, kimi …).", nil, nil, nil)
                }
                hosted = c
            } else {
                switch PhoneRequests.seatAndModel(seat: r.arg("seat"), model: r.arg("model"), agent: lead,
                                                  accounts: AgentAccounts.accounts(for: lead).map(\.id)) {
                case .failure(let e): return answer(false, e.message, nil, nil, nil)
                case .success(let p): ov.account = p.account; ov.model = p.model
                }
            }
        }
        if r.arg("review") == "off" { ov.noReview = true }
        if !r.arg("reviewer").isEmpty {
            guard let rv = AgentKind(rawValue: r.arg("reviewer")), rv.isCodingAgent, !rv.isHosted else {
                return answer(false, "Choose a coding agent as the reviewer (Codex, Antigravity, Claude …).", nil, nil, nil)
            }
            guard settings.isAgentEnabled(rv) else { return answer(false, "\(rv.displayName) is turned off in Settings.", nil, nil, nil) }
            ov.reviewer = rv
        }
        if !r.arg("reviewerModel").isEmpty { ov.reviewerModel = r.arg("reviewerModel") }
        let chain = Int(r.arg("chain")) ?? 0
        let repo = ov.folder ?? src.repoPath
        var s: Session
        switch SessionContinuation.make(from: src, opening: r.arg("prompt"), overrides: ov, chainLeft: chain,
                                        initialCommit: AppModel.currentGitHead(repoPath: repo)) {
        case .failure(let e): return answer(false, e.message, nil, nil, nil)
        case .success(let made): s = made
        }
        if let hosted { s.hostedConnectionID = hosted.id; s.model = hosted.model }
        if ov.changesLead(from: src.agent) {
            if s.account == nil { s.account = settings.defaults(for: lead).account ?? AccountResolver.choices(for: lead).first }
            let perm = settings.launchPermission(for: lead)   // ONR-112: the new lead's own permission mode
            s.permissionMode = perm.mode
            s.permissionFlags = perm.flags
        }
        if var o = s.orchestration {
            if ov.changesLead(from: src.agent), o.maxSubagents > 0 {   // the helpers are chosen for the lead
                o.delegationRoster = OrchestrationPlanner.buildDelegationRoster(lead: lead, maxSubagents: o.maxSubagents,
                                                                               allowMeteredAPI: o.allowMeteredSubagents,
                                                                               settings: settings, usage: seats)
            }
            if o.adversarialReviewEnabled, let rv = o.reviewerAgent, !settings.isAgentEnabled(rv) {
                return answer(false, "The reviewer, \(rv.displayName), is turned off in Settings: turn it on or choose another.", nil, nil, nil)
            }
            // The source's engine, if its runtime is here; else native with a notice (as every new session is pinned).
            let chosen = o.engine.flatMap(OrchestrationSDKBackend.init(wire:)) ?? settings.orchestrationSDK
            let pinned = ReviewEngine.pin(chosen: chosen, runtime: engineRuntimeForPin(chosen))
            o.engine = pinned.engine.rawValue
            o.engineNotice = pinned.notice
            let block = OrchestrationPlanner.delegationPromptBlock(for: o)
            if !block.isEmpty { s.openingMessage += "\n\n" + block }
            s.orchestration = o
        }
        let what = SessionContinuation.summary(s)
        if r.arg("dryRun") == "on" {
            return answer(true, "Would start \(s.name): \(what).", nil, nil, nil)
        }
        unattendedLaunches.insert(s.id)   // ONR-122
        createPlanned(s, launchNow: true, select: false)
        answer(true, "Started \(s.name), continuing \(src.name): \(what).", s.id, nil, nil)
    }

    /// ONR-111 (owner 2026-12-17) · "schedule this for 11 pm": a NEW session for one task, saved now and started by the
    /// schedule at `at` (next occurrence of that clock time). Defaults: Claude as lead on its first seat, a reviewer
    /// from another family (`review` "off" for none). The brief is the opening message. Shown as "Scheduled · 11:00 PM".
    private func scheduleSessionFromRequest(_ r: PhoneRequest, answer: (Bool, String, String?, [PhoneRequestStep]?, String?) -> Void) {
        guard let at = ScheduleTime.parse(r.arg("at")) else {
            return answer(false, "Say when, as a time: 23:00, 11pm or 11:30 PM.", nil, nil, nil)
        }
        guard !r.arg("prompt").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return answer(false, "Say what the scheduled session should do (its brief).", nil, nil, nil)
        }
        var args = r.args
        if (args["agent"] ?? "").isEmpty { args["agent"] = AgentKind.claude.rawValue }
        if (args["review"] ?? "").isEmpty { args["review"] = "on" }
        var req = r; req.args = args
        var made: String? = nil
        var failed: String? = nil
        newSessionFromPhone(req, launch: false) { ok, text, id, _, _ in
            if ok { made = id } else { failed = text }
        }
        guard let id = made, let item = item(id) else { return answer(false, failed ?? "The session could not be saved.", nil, nil, nil) }
        schedule(item, hour: at.hour, minute: at.minute, nightly: false)
        if let why = lastError, scheduleRecords[id] == nil { return answer(false, why, id, nil, nil) }
        let when = ScheduleTime.when(hour: at.hour, minute: at.minute)
        let clock = Schedule.clock(at.hour, at.minute)
        NSLog("One Roof: \(item.session.name) scheduled for \(clock) \(when) (ONR-111)")
        answer(true, "Scheduled \(item.session.name) for \(clock) \(when) on \(item.session.agent.displayName). It shows as Scheduled · \(clock) and starts by itself.",
               id, nil, nil)
    }
}

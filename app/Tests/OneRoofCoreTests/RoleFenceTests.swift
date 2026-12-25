import XCTest
@testable import OneRoofCore

/// ONR-108 · role fences, the stuck-prompt watchdog and the fence labels.
final class RoleFenceTests: XCTestCase {
    let lead = "/P/repo/.worktrees/w", scratch = "/P/data/review-loops/S/companions/c1", verdict = "/P/data/review-loops/S/round-1"

    // MARK: Companions

    func test_companion_codex_workspaceIsScratch_neverAsks() {
        let f = RoleProfile.companion(agent: .codex, leadTree: lead, scratch: scratch, verdictFolder: verdict)
        XCTAssertNil(f.unavailable)
        XCTAssertEqual(f.args, ["--cd", scratch, "--sandbox", "workspace-write", "--ask-for-approval", "never", "--add-dir", verdict])
        XCTAssertEqual(f.workFolder, scratch)
        XCTAssertFalse(f.args.contains(lead), "the lead's tree is never writable")
        XCTAssertTrue(PermissionMode.hasExplicit(f.args, agent: .codex), "the fence sets the mode: no Auto flags added")
    }

    func test_companion_claude_dontAsk_writesOnlyScratchAndVerdict_noWeb() {
        let f = RoleProfile.companion(agent: .claude, leadTree: lead, scratch: scratch, verdictFolder: verdict)
        XCTAssertEqual(Array(f.args.prefix(2)), ["--permission-mode", "dontAsk"])
        XCTAssertTrue(f.args.contains("Edit(/\(scratch)/**)"))
        XCTAssertTrue(f.args.contains("Edit(/\(verdict)/**)"))
        XCTAssertFalse(f.args.contains { ($0.hasPrefix("Write(") || $0.hasPrefix("Edit(")) && $0.contains(lead) })
        XCTAssertFalse(f.args.contains("Edit") || f.args.contains("Write"), "no unscoped edit tools")
        let deny = f.args[(f.args.firstIndex(of: "--disallowedTools")! + 1)...]
        XCTAssertEqual(Array(deny), ["NotebookEdit", "WebFetch", "WebSearch"])
        XCTAssertTrue(PermissionMode.hasExplicit(f.args, agent: .claude))
    }

    func test_companion_geminiAndAntigravity_sandboxed() {
        let g = RoleProfile.companion(agent: .gemini, leadTree: lead, scratch: scratch, verdictFolder: verdict)
        XCTAssertEqual(g.args, ["--approval-mode", "yolo", "--sandbox", "--include-directories", verdict])
        let a = RoleProfile.companion(agent: .agy, leadTree: lead, scratch: scratch, verdictFolder: verdict)
        XCTAssertTrue(a.args.contains("--sandbox"))
        XCTAssertTrue(a.args.contains("--dangerously-skip-permissions"))
        let settings = a.args[a.args.firstIndex(of: "--settings")! + 1]
        XCTAssertTrue(settings.contains("write_file(\(lead))"))
        XCTAssertNotNil(try? JSONSerialization.jsonObject(with: Data(settings.utf8)))
    }

    // ONR-199: a lead session started in ~/Projects has the review folder INSIDE its tree; Antigravity's deny beats
    // --add-dir, so denying the whole tree refused every verdict (reproduced with agy 12-18). Deny the siblings instead.
    func test_agyDenies_leadTreeContainsReviewFolder_keepsVerdictAndScratchWritable() {
        let tree: [String: [String]] = [
            "/P": ["labs", "veylan", "notes.md"],
            "/P/labs": ["oneroof", "shared-data"],
            "/P/labs/oneroof": ["app", "scratchpad"],
            "/P/labs/oneroof/scratchpad": ["review-loops", "other"],
            "/P/labs/oneroof/scratchpad/review-loops": ["S1", "S2"],
        ]
        let verdict = "/P/labs/oneroof/scratchpad/review-loops/S1"
        let scratch = verdict + "/companions/reviewer-1"
        let d = RoleProfile.agyWriteDenies(leadTree: "/P", writable: [scratch, verdict], list: { tree[$0] ?? [] })
        XCTAssertEqual(Set(d), ["/P/veylan", "/P/notes.md", "/P/labs/shared-data", "/P/labs/oneroof/app",
                                "/P/labs/oneroof/scratchpad/other", "/P/labs/oneroof/scratchpad/review-loops/S2"])
        for w in [verdict, scratch, verdict + "/round-1/verdict.md"] {
            XCTAssertFalse(d.contains { w == $0 || w.hasPrefix($0 + "/") }, "\(w) must stay writable")
        }
        XCTAssertFalse(d.contains("/P"), "never the whole lead tree when it holds the verdict folder")
    }

    func test_agyDenies_reviewFolderOutsideLeadTree_deniesTheTree() {
        XCTAssertEqual(RoleProfile.agyWriteDenies(leadTree: "/r/repo/", writable: ["/s/scratch", "/s/verdict"], list: { _ in ["x"] }),
                       ["/r/repo"])
        XCTAssertEqual(RoleProfile.agyWriteDenies(leadTree: "/r/repo", writable: ["/r/repository/v"], list: { _ in [] }),
                       ["/r/repo"], "a sibling that only shares a prefix is not inside")
    }

    func test_agyCompanion_settingsJSON_listsEveryDeny() {
        let a = RoleProfile.companion(agent: .agy, leadTree: lead, scratch: scratch, verdictFolder: verdict)
        let settings = a.args[a.args.firstIndex(of: "--settings")! + 1]
        let obj = try? JSONSerialization.jsonObject(with: Data(settings.utf8)) as? [String: [String: [String]]]
        let deny = obj?["permissions"]?["deny"] ?? []
        XCTAssertEqual(deny, RoleProfile.agyWriteDenies(leadTree: lead, writable: [scratch, verdict]).map { "write_file(\($0))" })
        XCTAssertFalse(deny.isEmpty)
    }

    func test_companion_kimi_blockedWithReason() {
        let f = RoleProfile.companion(agent: .kimi, leadTree: lead, scratch: scratch, verdictFolder: verdict)
        XCTAssertEqual(f.unavailable, RoleProfile.kimiCompanionReason)
        XCTAssertTrue(f.args.isEmpty)
        XCTAssertNotNil(RoleProfile.companion(agent: .goose, leadTree: lead, scratch: scratch, verdictFolder: verdict).unavailable)
    }

    func test_scratchFolder_perCompanion() {
        XCTAssertEqual(RoleProfile.scratchFolder(sessionData: "/d/S", companionId: "reviewer-1"), "/d/S/companions/reviewer-1")
        XCTAssertEqual(RoleProfile.scratchFolder(sessionData: "/d/S", companionId: "a/../b"), "/d/S/companions/a-..-b")
    }

    func test_companionBrief_namesTheFence() {
        let b = RoleProfile.companionBrief(leadTree: lead, scratch: scratch)
        XCTAssertTrue(b.contains(lead) && b.contains(scratch) && b.contains("read-only"))
    }

    // MARK: Helpers (delegation)

    func test_helper_kimiRefusedOnlyWhenFenced() {
        // Review R7: an empty allowed list allows nobody, so the agents are named.
        let p = SubagentPolicy(mode: .managed, cap: 3, allowed: [.kimi, .codex, .claude])
        XCTAssertNil(Delegation.refusal(policy: p, agent: .kimi, started: 0))
        XCTAssertEqual(Delegation.refusal(policy: p, agent: .kimi, started: 0, fenced: true), RoleProfile.kimiHelperReason)
        XCTAssertNil(Delegation.refusal(policy: p, agent: .codex, started: 0, fenced: true))
        XCTAssertNil(Delegation.refusal(policy: p, agent: .claude, started: 0, fenced: true))
        XCTAssertEqual(Delegation.command(agent: .codex, model: nil, task: "t"), ["codex", "exec", "--sandbox", "workspace-write", "t"], "unchanged")
    }

    // MARK: Session launch folder and labels

    func test_session_workFolder_launchesThere_andRoundTrips() throws {
        var s = Session(name: "Reviewer · Codex: x", agent: .codex, repoPath: lead, startInRepo: true)
        XCTAssertEqual(s.launchDirectory, lead, "off: as before")
        s.workFolder = scratch; s.fenceRole = .companion
        XCTAssertEqual(s.launchDirectory, scratch)
        let back = try JSONDecoder().decode(Session.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(back.workFolder, scratch)
        XCTAssertEqual(back.fenceRole, .companion)
        let old = try JSONDecoder().decode(Session.self, from: Data(#"{"id":"1","name":"n","agent":"claude","repoPath":"/r"}"#.utf8))
        XCTAssertNil(old.workFolder); XCTAssertNil(old.fenceRole)
    }

    func test_rowLabel_onlyWhenOn() {
        var lead = Session(name: "Lead", agent: .claude, repoPath: "/r")
        XCTAssertNil(RoleProfile.rowLabel(for: lead, on: false))
        XCTAssertEqual(RoleProfile.rowLabel(for: lead, on: true), "session folder")
        var rev = Session(name: "Reviewer", agent: .codex, repoPath: "/r", tags: ["review"]); rev.parentSessionId = lead.id
        XCTAssertEqual(RoleProfile.rowLabel(for: rev, on: true), "read-only · scratch")
        let helper = Session(name: Delegation.label(agent: .codex, n: 1), agent: .codex, repoPath: "/r")
        XCTAssertEqual(RoleProfile.rowLabel(for: helper, on: true), "own worktree")
        lead.agent = .shell
        XCTAssertNil(RoleProfile.rowLabel(for: lead, on: true))
    }

    // MARK: Crew tab

    func test_crewSummary_waitingForYou_andFences() {
        var o = SessionOrchestration()
        o.adversarialReviewEnabled = true
        o.crew = CrewSetup(companions: [Companion(id: "c1", role: "reviewer", agent: .codex), Companion(id: "c2", role: "reviewer", agent: .kimi)])
        o.reviewPhase = .reviewing
        var rec = ReviewRoundRecord(round: 1, reviewerAgent: .codex, reviewerSessionId: "rev-1", verdict: .pending, summary: "",
                                    details: "", diffFingerprint: "f", startedAt: Date(), finishedAt: nil,
                                    reviewers: [ReviewerVerdict(agent: .codex, sessionId: "rev-1", verdictPath: "/v")])
        rec.change = 1
        o.rounds = [rec]
        let plain = CrewSummary.of(o, roles: [.reviewer], delegated: 0)
        XCTAssertEqual(plain.companions.first?.now, "checking change 1")
        XCTAssertNil(plain.companions.first?.fence)
        let s = CrewSummary.of(o, roles: [.reviewer], delegated: 0, stuck: ["rev-1"], fenced: true)
        XCTAssertEqual(s.companions[0].now, "waiting for you")
        XCTAssertEqual(s.companions[0].fence, "read-only · scratch")
        XCTAssertEqual(s.companions[1].fence, "cannot be fenced")
    }

    // MARK: Watchdog

    let claudeTrust = """
    ╭──────────────────────────────────────────╮
    │ Do you trust the files in this folder?    │
    │ /Volumes/disk/space/wt                    │
    │ ❯ 1. Yes, I trust this folder             │
    │   2. No, exit                             │
    ╰──────────────────────────────────────────╯
    """

    func test_trustQuestion_eachTool() {
        XCTAssertNotNil(StuckPrompt.trustQuestion(claudeTrust))
        XCTAssertNotNil(StuckPrompt.trustQuestion("Quick safety check: Is this a project you created or one you trust? (Like your own code)\n❯ 1. Yes, I trust this folder\n2. No, exit"))
        XCTAssertEqual(StuckPrompt.trustQuestion("You are in /x\n\nDo you trust the contents of this directory? Working with untrusted contents comes with higher risk.\n› 1. Yes, continue\n  2. No, quit"),
                       "Do you trust the contents of this directory? Working with untrusted contents comes with higher risk.")
        XCTAssertNotNil(StuckPrompt.trustQuestion("Do you trust this folder?\n● 1. Trust folder (wt)\n  2. Trust parent folder\n  3. Don't trust"))
        XCTAssertNotNil(StuckPrompt.trustQuestion("Trust this folder?\n> Yes, I trust this folder\n  No"))
        XCTAssertNotNil(StuckPrompt.trustQuestion(" Trust this project?\n  Trust project   Reject"))
        XCTAssertNil(StuckPrompt.trustQuestion("I trust the tests now.\n❯ "))
        // A trust prompt long scrolled away does not count.
        XCTAssertNil(StuckPrompt.trustQuestion(claudeTrust + "\n" + (1...40).map { "line \($0)" }.joined(separator: "\n")))
    }

    func test_read_trustFirst_thenPermission() {
        XCTAssertEqual(StuckPrompt.read(claudeTrust, agent: .claude)?.kind, .trust)
        let perm = "Bash command\n\n  rm -rf build\n  Remove build\n\nDo you want to proceed?\n❯ 1. Yes\n  2. No, and tell Claude what to do differently (esc)"
        XCTAssertEqual(StuckPrompt.read(perm, agent: .claude)?.kind, .permission)
        XCTAssertNil(StuckPrompt.read("all done\n❯ ", agent: .claude))
    }

    func test_watch_reportsOnceAfter20s_thenClears() {
        var w = StuckPromptWatch()
        let t0 = Date(timeIntervalSince1970: 1000)
        let seen = StuckPrompt.Seen(kind: .trust, question: "Trust this folder?")
        XCTAssertNil(w.observe(sessionId: "a", seen: seen, now: t0))
        XCTAssertNil(w.observe(sessionId: "a", seen: seen, now: t0.addingTimeInterval(20)), "20 s is not more than 20 s")
        XCTAssertEqual(w.observe(sessionId: "a", seen: seen, now: t0.addingTimeInterval(21)),
                       .report(.init(sessionId: "a", kind: .trust, question: "Trust this folder?", since: t0)))
        XCTAssertNil(w.observe(sessionId: "a", seen: seen, now: t0.addingTimeInterval(60)), "one card per wait")
        XCTAssertTrue(w.isReported("a"))
        XCTAssertEqual(w.observe(sessionId: "a", seen: nil, now: t0.addingTimeInterval(61)), .cleared("a"))
        XCTAssertNil(w.observe(sessionId: "a", seen: nil, now: t0.addingTimeInterval(62)))
    }

    func test_watch_promptThatGoesAwayEarly_isNeverReported() {
        var w = StuckPromptWatch()
        let t0 = Date(timeIntervalSince1970: 0)
        let seen = StuckPrompt.Seen(kind: .permission, question: "Do you want to proceed?")
        _ = w.observe(sessionId: "a", seen: seen, now: t0)
        XCTAssertNil(w.observe(sessionId: "a", seen: nil, now: t0.addingTimeInterval(10)))
        XCTAssertNil(w.observe(sessionId: "a", seen: seen, now: t0.addingTimeInterval(25)), "the timer starts again")
        XCTAssertNotNil(w.observe(sessionId: "a", seen: seen, now: t0.addingTimeInterval(46)))
        XCTAssertEqual(w.forget("a"), .cleared("a"))
    }

    func test_stuckCard_isInert_andShowsWhileSessionLives() {
        let r = StuckPrompt.Report(sessionId: "s1", kind: .trust, question: "Trust this folder?", since: Date(timeIntervalSince1970: 0))
        let d = StuckPrompt.decision(r, name: "Reviewer · Antigravity", agent: .agy, repo: "/r", now: Date(timeIntervalSince1970: 30))
        XCTAssertTrue(d.isStuck)
        XCTAssertEqual(d.headline, "Reviewer · Antigravity asks whether to trust its folder: Trust this folder?")
        XCTAssertEqual(InboxKind.of(d), .waiting)
        XCTAssertTrue(Inbox.buttons(d).isEmpty, "nothing in the Inbox answers the prompt")
        XCTAssertEqual(Inbox.send(d, text: "y"), .nothing)
        XCTAssertTrue(d.why.contains("30 s"))
    }

    func test_stuckCard_inOpenDecisions_whileLive_notAfterExit() {
        let s = Session(id: "s1", name: "Reviewer", agent: .agy, repoPath: "/r")
        let r = StuckPrompt.Report(sessionId: "s1", kind: .trust, question: "Trust this folder?", since: Date())
        let d = StuckPrompt.decision(r, name: s.name, agent: .agy, repo: "/r", now: Date())
        for (status, shown) in [(SessionStatus.idle, true), (.running, true), (.needsYou, true), (.exited, false)] {
            let item = BoardItem(id: s.id, session: s, status: status, adopted: false)
            XCTAssertEqual(SessionScope.openDecisions([d]) { $0 == "s1" ? item : nil }.count, shown ? 1 : 0, "\(status)")
        }
    }
}

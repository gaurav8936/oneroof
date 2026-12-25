import XCTest
@testable import OneRoofCore

/// ONR-109 · the four agent groups of a session (Companions · Subagents · Helpers · Background) and the
/// helper-vs-background rule.
final class SessionAgentGroupsTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func item(_ id: String, name: String? = nil, agent: AgentKind = .claude, parent: String? = nil,
                      status: SessionStatus = .running, adopted: Bool = false, tags: [String] = [], title: String? = nil,
                      objective: String = "") -> BoardItem {
        var s = Session(id: id, name: name ?? id, agent: agent, repoPath: "/tmp/repo", objective: objective, tags: tags)
        s.parentSessionId = parent
        return BoardItem(id: id, session: s, status: status, adopted: adopted, title: title)
    }

    private func sub(_ id: String, parent: String? = nil, running: Bool, tokens: Int = 0, depth: Int = 1, at: TimeInterval = 0) -> Subagent {
        Subagent(id: id, parentId: parent, sessionId: "lead", name: "sub-\(id)", asked: "look at \(id)", tokens: tokens,
                 started: t0.addingTimeInterval(at), ended: running ? nil : t0.addingTimeInterval(at + 60),
                 status: running ? .running : .done, depth: depth)
    }

    // MARK: helper-vs-background rule

    func test_ONR109_isAgentProgram() {
        XCTAssertTrue(SessionAgentGroups.isAgentProgram("claude -p 'fix it'"))
        XCTAssertTrue(SessionAgentGroups.isAgentProgram("/opt/homebrew/bin/codex exec --sandbox workspace-write x"))
        XCTAssertTrue(SessionAgentGroups.isAgentProgram("FOO=1 env kimi --yolo -p x"))
        XCTAssertTrue(SessionAgentGroups.isAgentProgram("npx gemini -p x"))
        for p in ["agy", "opencode", "goose"] { XCTAssertTrue(SessionAgentGroups.isAgentProgram(p)) }
        XCTAssertFalse(SessionAgentGroups.isAgentProgram("npm run dev"))
        XCTAssertFalse(SessionAgentGroups.isAgentProgram("swift test --filter claude"))
        XCTAssertFalse(SessionAgentGroups.isAgentProgram("devserver"))
        XCTAssertFalse(SessionAgentGroups.isAgentProgram("claude-notes"))
        XCTAssertFalse(SessionAgentGroups.isAgentProgram(nil))
        XCTAssertFalse(SessionAgentGroups.isAgentProgram(""))
    }

    func test_ONR109_childKindRule() {
        XCTAssertEqual(SessionAgentGroups.kind(ofChild: item("r", agent: .codex, parent: "lead", tags: ["review"])), .companions)
        XCTAssertEqual(SessionAgentGroups.kind(ofChild: item("d", name: "delegate-codex-1", agent: .codex, parent: "lead")), .subagents)
        XCTAssertEqual(SessionAgentGroups.kind(ofChild: item("h", agent: .kimi, parent: "lead", adopted: true)), .helpers)
        // A shell whose program is an agent is a Helper too.
        XCTAssertEqual(SessionAgentGroups.kind(ofChild: item("hs", name: "claude -p review", agent: .shell, parent: "lead", adopted: true)), .helpers)
        XCTAssertEqual(SessionAgentGroups.kind(ofChild: item("ht", name: "worker", agent: .shell, parent: "lead", adopted: true, title: "codex exec x")), .helpers)
        // Anything else an agent started is Background…
        XCTAssertEqual(SessionAgentGroups.kind(ofChild: item("b", name: "devserver", agent: .shell, parent: "lead", adopted: true, title: "npm run dev")), .background)
        // …and a terminal the owner opened from the session is none of them (it is a tab).
        XCTAssertNil(SessionAgentGroups.kind(ofChild: item("tab", name: "Shell 1", agent: .shell, parent: "lead", adopted: false)))
    }

    // MARK: groups

    func test_ONR109_companionsGroup() {
        let lead = item("lead")
        let comps = [
            SessionAgentGroups.CompanionInput(id: "1", title: "Reviewer · Codex", agent: .codex, status: .findings(3), sessionId: "r1"),
            SessionAgentGroups.CompanionInput(id: "2", title: "Verifier · Kimi", agent: .kimi, status: .pass, sessionId: "r2"),
            SessionAgentGroups.CompanionInput(id: "3", title: "Security · Gemini", agent: .gemini, status: .noAnswer, sessionId: nil),
        ]
        let g = SessionAgentGroups.build(lead: lead, companions: comps, items: [lead], subagents: [])
        XCTAssertEqual(g.map(\.kind), [.companions])
        XCTAssertEqual(g[0].count, 3)
        XCTAssertEqual(g[0].summary, "1 findings · 1 pass · 1 no answer")
        XCTAssertEqual(g[0].word, "findings")
        XCTAssertEqual(g[0].members[0].state, "FINDINGS · 3")
        XCTAssertEqual(g[0].members[0].target, .session("r1"))
        XCTAssertEqual(g[0].members[2].target, .lead("lead"))   // not started: opens the lead
    }

    func test_ONR109_companionStatusMapping() {
        XCTAssertEqual(CompanionStatus.from(.findings(2)), .findings(2))
        XCTAssertEqual(CompanionStatus.from(.working(seconds: 5)), .working)
        XCTAssertEqual(CompanionStatus.from(.notAnswered), .noAnswer)
        XCTAssertEqual(CompanionStatus.from(verdict: "PASSED", now: "waiting for the next change"), .pass)
        XCTAssertEqual(CompanionStatus.from(verdict: nil, now: "checking change 2"), .working)
        XCTAssertEqual(CompanionStatus.from(verdict: nil, now: "not run yet (on the plan)"), .notRun)
        XCTAssertEqual(CompanionStatus.from(verdict: nil, now: "waiting for the next change"), .waiting)
    }

    func test_ONR109_subagentsAutoGroup_nestedAndTokens() {
        let lead = item("lead")
        let subs = [sub("a", running: false, tokens: 2_000_000, at: 0),
                    sub("b", running: false, tokens: 200_000, at: 10),
                    sub("a1", parent: "a", running: false, depth: 2, at: 5)]
        let g = SessionAgentGroups.build(lead: lead, companions: [], items: [lead], subagents: subs)
        XCTAssertEqual(g.map(\.kind), [.subagents])
        XCTAssertEqual(g[0].count, 3)
        XCTAssertEqual(g[0].summary, "auto · all done · 2.2M tokens")
        XCTAssertEqual(g[0].word, "done")
        XCTAssertEqual(g[0].members.map(\.id), ["auto:a", "auto:a1", "auto:b"])   // a subagent's own sits under it
        XCTAssertEqual(g[0].members[1].depth, 2)
        XCTAssertEqual(g[0].members[0].tag, "Auto")
        XCTAssertEqual(g[0].members[0].target, .subagent(sessionId: "lead", id: "a"))
    }

    func test_ONR109_subagentsManagedGroup_nOfCap() {
        var lead = item("lead")
        var o = SessionOrchestration()
        o.crew = CrewSetup(companions: [], subagents: SubagentPolicy(mode: .managed, cap: 3, allowed: [.codex]))
        lead.session.orchestration = o
        let d1 = item("d1", name: "delegate-codex-1", agent: .codex, parent: "lead", status: .running)
        let d2 = item("d2", name: "delegate-codex-2", agent: .codex, parent: "lead", status: .exited)
        let dd = item("dd", name: "delegate-kimi-1", agent: .kimi, parent: "d1", status: .running)
        let g = SessionAgentGroups.build(lead: lead, companions: [], items: [lead, d1, d2, dd], subagents: [])
        XCTAssertEqual(g.map(\.kind), [.subagents])
        XCTAssertEqual(g[0].summary, "managed · 2 of 3 · 1 working")
        XCTAssertEqual(g[0].members.map(\.id), ["managed:d1", "managed:dd", "managed:d2"])
        XCTAssertEqual(g[0].members[1].depth, 2)
        XCTAssertEqual(g[0].members[0].tag, "Managed")
        XCTAssertEqual(g[0].members[0].target, .session("d1"))
    }

    func test_ONR109_helpersGroup() {
        let lead = item("lead")
        let h = item("h", name: "fix the flaky test", agent: .codex, parent: "lead", status: .running, adopted: true)
        let g = SessionAgentGroups.build(lead: lead, companions: [], items: [lead, h], subagents: [],
                                         captions: ["h": "Running swift test"])
        XCTAssertEqual(g.map(\.kind), [.helpers])
        XCTAssertEqual(g[0].summary, "independent · 1 working")
        XCTAssertEqual(g[0].members[0].detail, "Running swift test")
        XCTAssertEqual(g[0].members[0].state, "working")
        XCTAssertEqual(g[0].members[0].target, .session("h"))
    }

    func test_ONR109_backgroundGroup_shellsAndMonitor() {
        let lead = item("lead")
        let dev = item("dev", name: "devserver", agent: .shell, parent: "lead", status: .idle, adopted: true, title: "npm run dev")
        let tab = item("tab", name: "Shell 1", agent: .shell, parent: "lead", status: .idle, adopted: false)
        let g = SessionAgentGroups.build(lead: lead, companions: [], items: [lead, dev, tab], subagents: [],
                                         leadScreen: "Idle · 1 monitor still running")
        XCTAssertEqual(g.map(\.kind), [.background])
        XCTAssertEqual(g[0].count, 2)
        XCTAssertEqual(g[0].summary, "1 monitor · 1 shell")
        XCTAssertEqual(g[0].word, "running")
        XCTAssertEqual(g[0].members.map(\.id), ["monitor:lead", "shell:dev"])
        XCTAssertEqual(g[0].members[0].target, .lead("lead"))
    }

    func test_ONR109_screenBackgroundParse() {
        XCTAssertEqual(SessionAgentGroups.screenBackground("1 monitor still running").monitors, 1)
        XCTAssertEqual(SessionAgentGroups.screenBackground("2 background shells · esc to interrupt").shells, 2)
        XCTAssertEqual(SessionAgentGroups.screenBackground("3 background tasks").shells, 3)
        XCTAssertEqual(SessionAgentGroups.screenBackground("Updated 3 tasks").shells, 0)   // a todo list is not a shell
        XCTAssertEqual(SessionAgentGroups.screenBackground(nil).monitors, 0)
    }

    func test_ONR109_emptyGroupsHidden_andOrder() {
        let lead = item("lead")
        XCTAssertTrue(SessionAgentGroups.build(lead: lead, companions: [], items: [lead], subagents: []).isEmpty)
        let h = item("h", agent: .codex, parent: "lead", adopted: true)
        let b = item("b", name: "watch", agent: .shell, parent: "lead", adopted: true)
        let d = item("d", name: "delegate-codex-1", agent: .codex, parent: "lead")
        let comp = SessionAgentGroups.CompanionInput(id: "1", title: "Reviewer", agent: .codex, status: .pass, sessionId: nil)
        let g = SessionAgentGroups.build(lead: lead, companions: [comp], items: [b, h, d, lead], subagents: [])
        XCTAssertEqual(g.map(\.kind), [.companions, .subagents, .helpers, .background])
        XCTAssertEqual(g[0].word, "passed")
    }

    func test_ONR109_exitedLeadReportsNoMonitors() {
        let lead = item("lead", status: .exited)
        XCTAssertTrue(SessionAgentGroups.build(lead: lead, companions: [], items: [lead], subagents: [],
                                               leadScreen: "1 monitor still running").isEmpty)
    }

    func test_ONR109_openKeyRemembered() {
        let k = SessionAgentGroups.openKey(place: "card", session: "s,1", group: .helpers)
        XCTAssertEqual(k, "card|s,1|helpers")
        var raw = ""
        XCTAssertTrue(SessionAgentGroups.decodeOpen(raw).isEmpty)   // closed by default
        raw = SessionAgentGroups.toggled(raw, key: k)
        XCTAssertEqual(SessionAgentGroups.decodeOpen(raw), [k])
        raw = SessionAgentGroups.toggled(raw, key: k)
        XCTAssertTrue(SessionAgentGroups.decodeOpen(raw).isEmpty)
    }

    func test_ONR109_tokenLabel() {
        XCTAssertEqual(SessionAgentGroups.tokenLabel(2_200_000), "2.2M")
        XCTAssertEqual(SessionAgentGroups.tokenLabel(12_300), "12.3k")
        XCTAssertEqual(SessionAgentGroups.tokenLabel(800), "800")
    }

    /// ONR-114 (owner mockup 2026-12-17): tree rows show their age.
    func test_ONR114_ageLabel() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertNil(SessionAgentGroups.age(since: nil, now: now))
        XCTAssertEqual(SessionAgentGroups.age(since: now.addingTimeInterval(-20), now: now), "<1m")
        XCTAssertEqual(SessionAgentGroups.age(since: now.addingTimeInterval(-11 * 60), now: now), "11m")
        XCTAssertEqual(SessionAgentGroups.age(since: now.addingTimeInterval(-3 * 3600 - 5), now: now), "3h")
        XCTAssertEqual(SessionAgentGroups.age(since: now.addingTimeInterval(-2 * 86_400), now: now), "2d")
        XCTAssertEqual(SessionAgentGroups.age(since: now.addingTimeInterval(60), now: now), "<1m")   // clock skew
    }

    func test_ONR114_companionCarriesItsStart() {
        let t = Date(timeIntervalSince1970: 5)
        let c = SessionAgentGroups.CompanionInput(id: "r", title: "Reviewer · Codex", agent: .codex, status: .working,
                                                  sessionId: "r", startedAt: t)
        let lead = BoardItem(id: "L", session: Session(name: "lead", agent: .claude, repoPath: "/tmp"), status: .running, adopted: false, title: nil)
        let g = SessionAgentGroups.build(lead: lead, companions: [c], items: [lead], subagents: [])
        XCTAssertEqual(g.first?.members.first?.startedAt, t)
    }
}

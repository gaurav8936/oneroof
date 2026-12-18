import XCTest
@testable import OneRoofCore

/// ONR-98 · the request folder the helper writes and the app reads.
final class PhoneRequestsTests: XCTestCase {
    var dir: String!

    override func setUp() {
        dir = NSTemporaryDirectory() + "phone-requests-" + UUID().uuidString
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(atPath: dir) }

    private func write(_ name: String, _ obj: Any) {
        let d = try! JSONSerialization.data(withJSONObject: obj)
        FileManager.default.createFile(atPath: dir + "/" + name, contents: d)
    }

    func test_pending_readsValidRequestsOldestFirst() {
        write("bbbbbbbb-2.json", ["id": "bbbbbbbb-2", "action": "review.stop", "session": "s1", "args": [:], "created": 20.0])
        write("aaaaaaaa-1.json", ["id": "aaaaaaaa-1", "action": "session.rename", "session": "s1", "args": ["name": "x"], "created": 10.0])
        let p = PhoneRequests.pending(folder: dir)
        XCTAssertEqual(p.map(\.id), ["aaaaaaaa-1", "bbbbbbbb-2"])
        XCTAssertEqual(p[0].arg("name"), "x")
    }

    func test_pending_skipsMismatchedIdBadNamesResultsAndAppFile() {
        write("cccccccc-3.json", ["id": "dddddddd-4", "action": "review.stop", "args": [:], "created": 1.0])   // id ≠ name
        write("../escape.json", ["id": "x", "action": "a", "args": [:], "created": 1.0])
        write("short.json", ["id": "short", "action": "a", "args": [:], "created": 1.0])                       // too short
        write("eeeeeeee-5.json", ["id": "eeeeeeee-5", "action": "review.stop", "args": [:], "created": 1.0])
        write("eeeeeeee-5.result.json", ["id": "eeeeeeee-5", "ok": true, "message": "", "done": 1.0])          // already done
        write("app.json", ["version": "x"])
        write("ffffffff-6.json", ["not": "a request"])
        XCTAssertEqual(PhoneRequests.pending(folder: dir).count, 0)
        try? FileManager.default.removeItem(atPath: NSTemporaryDirectory() + "escape.json")
    }

    func test_finish_writesResultAndRemovesRequest_actsOnce() {
        write("aaaaaaaa-1.json", ["id": "aaaaaaaa-1", "action": "review.goOn", "session": "s1", "args": [:], "created": 10.0])
        PhoneRequests.finish(folder: dir, .init(id: "aaaaaaaa-1", ok: true, message: "done", done: 11))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir + "/aaaaaaaa-1.json"))
        let d = FileManager.default.contents(atPath: PhoneRequests.resultPath(dir, "aaaaaaaa-1"))!
        let r = try! JSONDecoder().decode(PhoneRequestResult.self, from: d)
        XCTAssertTrue(r.ok); XCTAssertEqual(r.message, "done")
        XCTAssertTrue(PhoneRequests.pending(folder: dir).isEmpty)
    }

    func test_validId_rejectsPathCharacters() {
        XCTAssertTrue(PhoneRequests.validId("0123456789abcdef0123456789abcdef"))
        XCTAssertFalse(PhoneRequests.validId("../../etc/passwd"))
        XCTAssertFalse(PhoneRequests.validId("abc/defgh"))
        XCTAssertFalse(PhoneRequests.validId("abc"))
    }

    func test_expired_afterTwoMinutes() {
        let r = PhoneRequest(id: "aaaaaaaa-1", action: "review.stop", created: 1000)
        XCTAssertFalse(PhoneRequests.expired(r, now: 1000 + 119))
        XCTAssertTrue(PhoneRequests.expired(r, now: 1000 + 121))
    }

    func test_heartbeat_listsActions() {
        PhoneRequests.heartbeat(folder: dir, version: "2.2.6", now: 5)
        let d = FileManager.default.contents(atPath: dir + "/app.json")!
        let o = try! JSONSerialization.jsonObject(with: d) as! [String: Any]
        XCTAssertEqual(o["version"] as? String, "2.2.6")
        XCTAssertEqual(o["actions"] as? [String], PhoneRequests.actions)
    }

    func test_stickers_issueKeys_roundsAndSubagents() {
        XCTAssertTrue(PhoneRequests.stickerAllowed("wip"))
        XCTAssertTrue(PhoneRequests.stickerAllowed("my label"))
        XCTAssertFalse(PhoneRequests.stickerAllowed("dnu"))
        XCTAssertFalse(PhoneRequests.stickerAllowed(""))
        XCTAssertFalse(PhoneRequests.stickerAllowed("a\nb"))
        XCTAssertEqual(PhoneRequests.issueKey(" onr-98 "), "ONR-98")
        XCTAssertNil(PhoneRequests.issueKey("ONR-"))
        XCTAssertNil(PhoneRequests.issueKey("98-ONR"))
        XCTAssertEqual(PhoneRequests.rounds("9"), 5)
        XCTAssertEqual(PhoneRequests.rounds("x"), 3)
        XCTAssertEqual(PhoneRequests.subagents("3"), 3)
        XCTAssertEqual(PhoneRequests.subagents("1"), 1)   // offered on the Mac (Up to 1)
        XCTAssertEqual(PhoneRequests.subagents("4"), 0)
    }

    // MARK: Review R1/R2

    private func step(_ seat: String = "Claude1", mode: String = "Auto") -> PhoneRequestStep {
        PhoneRequestStep(id: "s1", title: "Build it", kind: "code", seat: seat, model: nil, reason: "fits", mode: mode, after: [])
    }
    private func fp(_ steps: [PhoneRequestStep], repo: String = "/p/a", objective: String = "x", doneWhen: String = "", budget: String = "") -> String {
        PhoneRequests.fingerprint(steps, repo: repo, objective: objective, doneWhen: doneWhen, budget: budget)
    }

    func test_fingerprint_sameInputsSameValue() {
        XCTAssertEqual(fp([step()]), fp([step()]))
    }

    func test_fingerprint_changesWithSeatModeFolderAndWork() {
        let base = fp([step()])
        XCTAssertNotEqual(base, fp([step("Codex1")]), "seat")
        XCTAssertNotEqual(base, fp([step(mode: "Full")]), "permission mode")
        XCTAssertNotEqual(base, fp([step()], repo: "/p/b"), "folder")
        XCTAssertNotEqual(base, fp([step()], objective: "y"), "objective")
        XCTAssertNotEqual(base, fp([step()], doneWhen: "tests pass"), "done when")
        XCTAssertNotEqual(base, fp([step()], budget: "1h"), "budget")
        XCTAssertNotEqual(base, fp([step(), PhoneRequestStep(id: "s2", title: "Test", kind: "test", seat: "Claude1", model: nil, reason: nil, mode: "Auto", after: ["s1"])]), "a step added")
    }

    func test_reviewerOverride_neverTheLead() {
        XCTAssertNil(PhoneRequests.reviewerOverride("claude", lead: "claude"))
        XCTAssertNil(PhoneRequests.reviewerOverride("Claude", lead: "claude"))
        XCTAssertNil(PhoneRequests.reviewerOverride("auto", lead: "claude"))
        XCTAssertNil(PhoneRequests.reviewerOverride("", lead: "claude"))
        XCTAssertEqual(PhoneRequests.reviewerOverride("codex", lead: "claude"), "codex")
    }

    func test_queue_skipsARequestInFlightUntilFinished() {
        write("aaaaaaaa-1.json", ["id": "aaaaaaaa-1", "action": "session.issue", "session": "s1", "args": ["issue": "ONR-1"], "created": 10.0])
        let q = PhoneRequestQueue()
        XCTAssertEqual(q.take(folder: dir).map(\.id), ["aaaaaaaa-1"])
        XCTAssertTrue(q.take(folder: dir).isEmpty, "the next read while the lookup runs takes nothing")
        q.finish(folder: dir, .init(id: "aaaaaaaa-1", ok: true, message: "attached", done: 11))
        XCTAssertTrue(q.inFlight.isEmpty)
        XCTAssertTrue(q.take(folder: dir).isEmpty, "answered once: the result file keeps it from being taken again")
    }

    func test_resultsAreKeptLongEnoughForARetryToReplay() {
        XCTAssertGreaterThanOrEqual(PhoneRequests.resultAge, 3600)
    }

    // MARK: ONR-154 · the phone's Crew

    private let roles: [CompanionRole] = [.reviewer,
        CompanionRole(id: "verifier", title: "Verifier", instructions: "v", trigger: .eachChange),
        CompanionRole(id: "plan-reviewer", title: "Plan reviewer", instructions: "p", trigger: .plan)]
    private let on: [AgentKind] = [.claude, .codex, .kimi, .agy, .gemini]

    private func plan(_ crew: String, companions: String = "", helpers: String = "", subagents: String = "", two: Bool = false,
                      lead: AgentKind = .claude, reviewer: AgentKind = .codex, enabled: [AgentKind]? = nil) -> Result<PhoneCrewPlan, PhoneCrewError> {
        PhoneRequests.crewPlan(crew: crew, companions: companions, helpers: helpers, subagents: subagents, two: two, lead: lead,
                               reviewer: reviewer, reviewerModel: nil, enabled: enabled ?? on, roles: roles)
    }

    func test_crew_solo_hasNoCompanionsAndNoHelpers() throws {
        let p = try plan("solo").get()
        XCTAssertTrue(p.companions.isEmpty); XCTAssertEqual(p.cap, 0); XCTAssertEqual(p.mode, .off)
    }

    func test_crew_reviewed_isTheReviewerOnly() throws {
        let p = try plan("reviewed").get()
        XCTAssertEqual(p.companions.map(\.agent), [.codex]); XCTAssertEqual(p.companions.map(\.role), ["reviewer"])
    }

    func test_crew_verified_addsAVerifierFromAThirdVendor_sameAsTheMacSheet() throws {
        let p = try plan("verified").get()
        let mac = CrewPresetPlan.companions(verified: true, lead: .claude, reviewer: .codex, reviewerModel: nil, twoReviewers: false, enabled: on)
        XCTAssertEqual(p.companions, mac)
        XCTAssertEqual(p.companions.last?.role, "verifier"); XCTAssertEqual(p.companions.last?.agent, .kimi)
    }

    func test_crew_team_isReviewedPlusThreeManagedHelpers() throws {
        let p = try plan("team", helpers: "codex,kimi").get()
        XCTAssertEqual(p.companions.map(\.agent), [.codex])
        XCTAssertEqual(p.cap, 3); XCTAssertEqual(p.mode, .managed); XCTAssertEqual(Set(p.allowed), [.codex, .kimi])
        let none = try plan("team").get()
        XCTAssertEqual(Set(none.allowed), Set(on), "no helper list sent: every switched-on agent, as on the Mac")
    }

    func test_crew_custom_keepsOrderAndRoles() throws {
        let p = try plan("custom", companions: "reviewer:codex, verifier:kimi, plan-reviewer:codex").get()
        XCTAssertEqual(p.companions.map(\.role), ["reviewer", "verifier", "plan-reviewer"])
        XCTAssertEqual(p.eachChange(roles: roles).map(\.agent), [.codex, .kimi], "the plan role is saved but not in the loop")
    }

    func test_crew_custom_refusesTheLeadADisabledAgentAnUnknownRoleAndADoubleCheck() {
        XCTAssertNotNil(plan("custom", companions: "reviewer:claude").failureMessage)
        XCTAssertNotNil(plan("custom", companions: "reviewer:gemini", enabled: [.claude, .codex]).failureMessage)
        XCTAssertNotNil(plan("custom", companions: "chef:codex").failureMessage)
        XCTAssertNotNil(plan("custom", companions: "reviewer:codex,verifier:codex").failureMessage)
        XCTAssertNotNil(plan("custom", companions: "reviewer:goose").failureMessage)
    }

    func test_crew_refusesAReviewWithNobodyToReview_andAnUnknownPreset() {
        XCTAssertNotNil(plan("reviewed", reviewer: .claude).failureMessage)
        XCTAssertNotNil(plan("reviewed", enabled: [.claude]).failureMessage)
        XCTAssertNotNil(plan("everyone").failureMessage)
    }

    func test_crew_helpersOnlyWithACap_andOnlyEnabledOnes() throws {
        XCTAssertEqual(try plan("solo", helpers: "codex").get().allowed, [], "no cap: no helpers")
        XCTAssertEqual(try plan("solo", helpers: "codex,gemini", subagents: "2", enabled: [.claude, .codex]).get().allowed, [.codex])
        XCTAssertNotNil(plan("solo", helpers: "gemini", subagents: "2", enabled: [.claude, .codex]).failureMessage)
    }

    /// Review R1 (Codex #2): an explicit helper list is never widened to every agent; an omitted one still is.
    func test_crew_team_explicitHelpersNoneEnabled_failsBeforeLaunch_omittedMeansAll() throws {
        XCTAssertNotNil(plan("team", helpers: "kimi", enabled: [.claude, .codex]).failureMessage)
        XCTAssertEqual(Set(try plan("team", enabled: [.claude, .codex]).get().allowed), [.claude, .codex])
        XCTAssertNotNil(plan("team", helpers: "kimi,bogus").failureMessage, "an unknown name is refused, not dropped")
        XCTAssertNotNil(plan("solo", helpers: "goose", subagents: "2").failureMessage, "a hosted agent is no helper")
        XCTAssertEqual(try plan("team", helpers: "kimi,codex", enabled: [.claude, .codex]).get().allowed, [.codex],
                       "the asked-for agents that are on")
    }

    /// Review R2 (Codex #2): the phone's seat and model reach the launch, or are refused with the reason.
    func test_seatAndModel_nondefaultSeatAndModelKept_unknownRefused_emptyIsDefault() throws {
        let accts = ["Claude1", "Claude2"]
        let p = try PhoneRequests.seatAndModel(seat: "Claude2", model: "claude-sonnet-5-5", agent: .claude, accounts: accts).get()
        XCTAssertEqual(p.account, "Claude2"); XCTAssertEqual(p.model, "claude-sonnet-5-5")
        let d = try PhoneRequests.seatAndModel(seat: "", model: "", agent: .claude, accounts: accts).get()
        XCTAssertNil(d.account); XCTAssertNil(d.model)
        XCTAssertNotNil(PhoneRequests.seatAndModel(seat: "Claude3", model: "", agent: .claude, accounts: accts).failureMessage)
        XCTAssertNotNil(PhoneRequests.seatAndModel(seat: "", model: "x; rm -rf ~", agent: .claude, accounts: accts).failureMessage)
        XCTAssertNotNil(PhoneRequests.seatAndModel(seat: "", model: "m", agent: .agy, accounts: []).failureMessage,
                        "Antigravity takes no CLI model, as the helper's rule")
    }

    /// Review R8 (Codex #1): a Reviewed phone launch pins the engine like every new session: LangGraph with a runtime
    /// that passed its check; native plus the fallback notice when it did not; native when Settings says native.
    func test_crewOrchestration_pinsTheEngineFromSettings() throws {
        let p = try plan("reviewed").get()
        func make(_ chosen: OrchestrationSDKBackend, _ rt: ReviewEngineRuntimeStatus?) -> SessionOrchestration {
            PhoneRequests.crewOrchestration(plan: p, roles: roles, rounds: 2, roster: [], initialCommit: { "abc123" },
                                            chosen: chosen, runtime: rt)
        }
        let ok = ReviewEngineRuntimeStatus(available: true, path: "/x/python3", detail: "langgraph 1.3.4")
        let lg = make(.langGraph, ok)
        XCTAssertEqual(lg.engine, OrchestrationSDKBackend.langGraph.rawValue); XCTAssertNil(lg.engineNotice)
        let bad = ReviewEngineRuntimeStatus(available: false, path: "/x/python3", detail: "langgraph missing")
        let fb = make(.langGraph, bad)
        XCTAssertEqual(fb.engine, OrchestrationSDKBackend.native.rawValue)
        XCTAssertEqual(fb.engineNotice, ReviewEngine.pin(chosen: .langGraph, runtime: bad).notice, "the same notice as the legacy path")
        XCTAssertNotNil(fb.engineNotice)
        let nat = make(.native, nil)
        XCTAssertEqual(nat.engine, OrchestrationSDKBackend.native.rawValue); XCTAssertNil(nat.engineNotice)
        // The rest of the orchestration is the plan's.
        XCTAssertTrue(lg.adversarialReviewEnabled); XCTAssertEqual(lg.reviewerAgent, .codex)
        XCTAssertEqual(lg.initialCommit, "abc123"); XCTAssertEqual(lg.crew?.companions.map(\.agent), [.codex])
        XCTAssertEqual(lg.maxReviewRounds, 2)
    }

    /// Review (Antigravity round 16): an Operator (Hermes) never fills a companion or helper slot (ONR-131).
    func test_crew_operatorNeverACompanionOrHelper() throws {
        let withHermes = on + [.hermes]
        XCTAssertFalse(try plan("team", enabled: withHermes).get().allowed.contains(.hermes), "Team's helpers leave Hermes out")
        XCTAssertNotNil(plan("custom", companions: "reviewer:hermes", enabled: withHermes).failureMessage)
        XCTAssertNotNil(plan("team", helpers: "hermes", enabled: withHermes).failureMessage)
        XCTAssertNotNil(plan("solo", helpers: "hermes", subagents: "2", enabled: withHermes).failureMessage)
    }

    /// Review (Codex loop 6 #2): the iPhone's fixed agent list (ios/OneRoofPhone/CrewLogic.swift, CrewAgents.all) is
    /// exactly the Mac's coding agents that can check or help: never an Operator, a hosted agent or a terminal. A new
    /// AgentKind (or a new Operator) fails here until the phone's list follows.
    func test_phoneCrewAgentList_matchesTheMacsCodingAgents() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../ios/OneRoofPhone/CrewLogic.swift").standardizedFileURL
        let src = try String(contentsOf: file, encoding: .utf8)
        guard let r = src.range(of: #"static let all = \[([^\]]*)\]"#, options: .regularExpression) else {
            return XCTFail("CrewAgents.all not found in \(file.path)")
        }
        let phone = src[r].split(separator: "[")[1].split(separator: "]")[0]
            .split(separator: ",").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \"")) }
        let mac = AgentKind.allCases.filter { $0.isCodingAgent && !$0.isHosted }.map(\.rawValue)
        XCTAssertEqual(Set(phone), Set(mac))
        for raw in phone {
            let k = try XCTUnwrap(AgentKind(rawValue: raw), raw)
            XCTAssertFalse(k.isOperator || k.isHosted || !k.isAgent, "\(raw) can't be on the phone's crew list")
        }
    }

    func test_crew_isAnnouncedInTheHeartbeat() {
        XCTAssertTrue(PhoneRequests.actions.contains(PhoneRequests.crewAction))
    }
}

private extension Result where Failure == PhoneCrewError {
    var failureMessage: String? { if case .failure(let e) = self { return e.message } else { return nil } }
}

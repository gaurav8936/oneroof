import XCTest
@testable import OneRoofCore

/// LAB-2258 · Evals v3 core: job kind, loop placement (D1), loop runs from the ledger, evidence counts (EV-13), routes.
final class EvalsV3Tests: XCTestCase {
    private func plain<T: Decodable>(_ t: T.Type, _ json: String) throws -> T { try JSONDecoder().decode(T.self, from: Data(json.utf8)) }

    // LAB-2299: a loop is placed by what its runs show, never by its name or its outer shape.
    func test_LAB2299_loop_place_needs_run_evidence() {
        XCTAssertFalse(EvalLoopPlace.usesModel(isKitLoop: true, hasPrompt: false))                    // security-audit, docs-drift
        XCTAssertTrue(EvalLoopPlace.usesModel(isKitLoop: true, hasPrompt: true))                      // morning-brief, week-in-review
        XCTAssertTrue(EvalLoopPlace.usesModel(isKitLoop: false, hasPrompt: false))                    // a One Roof loop starts agent rounds
        XCTAssertEqual(EvalLoopPlace.classify(usesModel: false, evidence: EvalLoopEvidence(agentRuns: 3)), .noModel)
        XCTAssertEqual(EvalLoopPlace.classify(usesModel: true, evidence: nil), .unverified)            // weekly-review: dry runs only
        XCTAssertEqual(EvalLoopPlace.classify(usesModel: true, evidence: EvalLoopEvidence(liveRuns: 7)), .unverified)   // morning-brief: never reached the model
        XCTAssertEqual(EvalLoopPlace.classify(usesModel: true, evidence: EvalLoopEvidence(liveRuns: 4, agentRuns: 4)), .agent)        // nightly-reflection
        XCTAssertEqual(EvalLoopPlace.classify(usesModel: true, evidence: EvalLoopEvidence(liveRuns: 2, modelOnlyRuns: 2)), .oneShot)
        XCTAssertNil(EvalLoopPlace.unverified.jobKind)
    }

    func test_LAB2299_loop_place_from_a_Loop() {
        var kit = Loop(id: "docs-drift", name: "docs-drift", check: "python3 -m ae.loops run docs-drift --no-agent", repoPath: "/r")
        kit.act = "pr"; kit.kind = "auditor"
        XCTAssertEqual(EvalLoopPlace.classify(kit), .noModel)
        kit.roundPrompt = "Write the brief."
        XCTAssertEqual(EvalLoopPlace.classify(kit), .unverified, "a prompt alone proves nothing")
        XCTAssertEqual(EvalLoopPlace.classify(kit, evidence: EvalLoopEvidence(liveRuns: 1, agentRuns: 1)), .agent)
        let bugs = Loop(id: "oneroof-nightly-bugs", name: "oneroof-nightly-bugs", check: "bash tools/loop-checks/x.sh", repoPath: "/r",
                        roundPrompt: "Fix the oldest bug.")
        XCTAssertEqual(EvalLoopPlace.classify(bugs), .unverified)
    }

    func test_LAB2299_kit_prompt_read_from_spec_file() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("evalsv3-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let f = dir.appendingPathComponent("x.loop.yaml").path
        try "name: x\nkind: judge\nprompt: x.prompt.md\nact:\n  by: issue\n".write(toFile: f, atomically: true, encoding: .utf8)
        var l = Loop(id: "x", name: "x", check: "python3 -m ae.loops run x --no-agent", repoPath: "/r"); l.specFile = f
        XCTAssertTrue(EvalLoopPlace.usesModel(l))
    }

    /// The kit's real timeline shapes (2026-11-06 nightly-reflection and morning-brief).
    func test_LAB2299_kit_timeline_evidence() {
        let agent = #"{"loop":"nightly-reflection","dry":false,"steps":[{"step":"inputs read","text":"3 source(s)"},{"step":"agent","text":"claude: exit None in 240.1s · timeout after 240s","code":"claude -p '<prompt 995 chars>' --output-format json --no-session-persistence --max-budget-usd 0.50 --permission-mode default"}]}"#
        let none = #"{"loop":"morning-brief","dry":false,"steps":[{"step":"inputs read","text":"5 source(s)"},{"step":"findings","text":"4 finding(s)"}]}"#
        let dry = #"{"loop":"weekly-review","dry":true,"steps":[{"step":"agent","text":"would call claude headless (profile strict, cap $0.50)","code":"claude -p"}]}"#
        let model = #"{"loop":"x","dry":false,"steps":[{"step":"model","text":"one call","code":"anthropic/claude-haiku-4-5"}]}"#
        XCTAssertEqual(EvalLoopEvidence.kitRunUse(timeline: Data(agent.utf8))?.use, "agent")
        XCTAssertNil(EvalLoopEvidence.kitRunUse(timeline: Data(none.utf8)))
        XCTAssertNil(EvalLoopEvidence.kitRunUse(timeline: Data(dry.utf8)), "a dry run proves nothing")
        XCTAssertEqual(EvalLoopEvidence.kitRunUse(timeline: Data(model.utf8))?.use, "model")
        XCTAssertEqual(EvalLoopEvidence.timelineRef("runs/2026/11/2026-11-06_x_r-1.md"), "runs/2026/11/2026-11-06_x_r-1.timeline.json")
        XCTAssertNil(EvalLoopEvidence.timelineRef("morning-health/rounds.jsonl"))
        func run(_ id: String, _ mode: String = "live") -> LoopLedger.Run {
            var r = LoopLedger.Run(id: id, loop: "x", engine: "ae", mode: mode, started: "", ended: "", result: "pass", cost: nil, summary: "")
            r.journalRef = "runs/2026/11/\(id).md"; return r
        }
        let files = ["runs/2026/11/a.timeline.json": agent, "runs/2026/11/b.timeline.json": none, "runs/2026/11/c.timeline.json": dry]
        let e = EvalLoopEvidence.fromKitRuns([run("a"), run("b"), run("c", "dry")]) { files[$0].map { Data($0.utf8) } }
        XCTAssertEqual(e.liveRuns, 2); XCTAssertEqual(e.agentRuns, 1); XCTAssertEqual(e.modelOnlyRuns, 0)
        XCTAssertEqual(e.proof, "claude -p (permission mode default)")
        XCTAssertEqual(EvalLoopEvidence.shortCommand("codex exec --ephemeral --sandbox read-only x"), "codex (sandbox read-only)")
        XCTAssertTrue(EvalLoopEvidence.note(.agent, e).contains("with tools"))
        XCTAssertEqual(EvalLoopEvidence.note(.unverified, EvalLoopEvidence(liveRuns: 7)), "Unverified: 7 live runs, none reached the model.")
        XCTAssertEqual(EvalLoopEvidence.note(.unverified, nil), "Unverified: no live run yet, so nothing shows how it uses the model.")
    }

    /// One Roof loops: a run counts as agent-directed only when an agent round ran (my-morning-brief's check always passed first).
    func test_LAB2299_rounds_evidence() {
        let t = Date()
        func line(_ k: LoopRound.Kind, _ run: String) -> LoopRound {
            LoopRound(kind: k, runId: run, n: k == .round ? 1 : 0, started: t, ended: t, sessionId: nil, agent: k == .round ? .claude : nil,
                      checkPassed: k == .check ? true : nil, exitCode: nil, checkOutput: "")
        }
        let brief = EvalLoopEvidence.fromRounds([line(.check, "1"), line(.stop, "1"), line(.check, "2"), line(.stop, "2")])
        XCTAssertEqual(brief, EvalLoopEvidence(liveRuns: 2))
        let bugs = EvalLoopEvidence.fromRounds([line(.check, "1"), line(.round, "1"), line(.stop, "1"), line(.check, "2"), line(.stop, "2")])
        XCTAssertEqual(bugs.liveRuns, 2); XCTAssertEqual(bugs.agentRuns, 1)
        XCTAssertEqual((brief + bugs).liveRuns, 4)
    }

    func test_LAB2258_good_run_rule_by_kind() {
        XCTAssertEqual(EvalLoopPlace.goodRun(kind: "reporter", place: .oneShot), "it was right and you read it")
        XCTAssertEqual(EvalLoopPlace.goodRun(kind: "judge", place: .oneShot), "its verdicts matched yours")
        XCTAssertEqual(EvalLoopPlace.goodRun(kind: nil, place: .agent), "the fix passed its check and stayed in")
    }

    func test_LAB2258_loop_runs_from_ledger_never_invent_good() {
        let l = Loop(id: "morning-brief", name: "morning-brief", title: "Morning brief", check: "python3 -m ae.loops run morning-brief --no-agent",
                     repoPath: "/r", roundPrompt: "brief")
        let idle = Loop(id: "triage-inbox", name: "triage-inbox", check: "python3 -m ae.loops run triage-inbox --no-agent", repoPath: "/r", roundPrompt: "t")
        func run(_ r: String, _ m: String = "live") -> LoopLedger.Run {
            LoopLedger.Run(id: UUID().uuidString, loop: "morning-brief", engine: "ae", mode: m, started: "2026-11-0\(Int.random(in: 1...5))T04:30:00-08:00",
                           ended: "", result: r, cost: nil, summary: "")
        }
        let rows = EvalLoopRuns.summarize(loops: [l, idle], runs: [run("pass"), run("pass"), run("fail"), run("dry", "dry")],
                                          evidence: ["morning-brief": EvalLoopEvidence(liveRuns: 3, modelOnlyRuns: 3)])
        XCTAssertEqual(rows[0].place, .oneShot); XCTAssertEqual(rows[1].place, .unverified)
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows[0].runs, 3); XCTAssertEqual(rows[0].finished, 2); XCTAssertEqual(rows[0].failed, 1); XCTAssertEqual(rows[0].dry, 1)
        XCTAssertNil(rows[0].good)
        XCTAssertEqual(rows[0].countLine, "3 runs · 1 failed · 1 dry")
        XCTAssertEqual(rows[1].runs, 0); XCTAssertEqual(rows[1].countLine, "no live runs")
        let a = EvalLoopRuns.answer(rows, kind: .oneShot)
        XCTAssertTrue(a.contains("not recorded yet")); XCTAssertTrue(a.contains("Morning brief is the one to look at: 1 of its 3 runs failed"))
        XCTAssertTrue(EvalLoopRuns.answer([], kind: .agent).hasPrefix("None of our agent-directed loops"))
    }

    func test_LAB2258_evidence_counts_by_kind() throws {
        let results = try plain([EvalResult].self, #"""
        [{"id": "a", "task": "own_oneroof_v2", "model": "anthropic/claude-opus-5-5", "status": "done", "metrics": [], "set_name": "oneroof"},
         {"id": "b", "task": "own_oneroof_v2", "model": "mockllm/model", "status": "done", "metrics": [], "set_name": "oneroof"},
         {"id": "c", "task": "gsm8k", "model": "anthropic/claude-haiku-5-5", "status": "done", "metrics": []},
         {"id": "d", "task": "swe_bench", "model": "anthropic/claude-haiku-5-5", "status": "done", "metrics": [], "agent": "claude_code"},
         {"id": "e", "task": "judge_oneroof_triage", "model": "anthropic/claude-sonnet-5-5", "status": "done", "metrics": []},
         {"id": "f", "task": "own_oneroof_v2", "model": "x", "status": "done", "metrics": [], "set_name": "oneroof", "agent": "codex"}]
        """#)
        let runs = try plain([EvalRunRow].self, #"[{"id": "w", "task": "own_oneroof_v2", "status": "waiting", "progress": "0/10", "agent": "claude_code", "set_name": "oneroof"}]"#)
        let loops = [EvalLoopRuns(loop: "mb", title: "Morning brief", kind: "reporter", place: .oneShot, runs: 7, finished: 6, failed: 1, dry: 0),
                     EvalLoopRuns(loop: "nb", title: "nightly-bugs", kind: nil, place: .agent, runs: 6, finished: 0, failed: 6, dry: 0),
                     EvalLoopRuns(loop: "cw", title: "cost-watch", kind: "sentinel", place: .noModel, runs: 68, finished: 60, failed: 0, dry: 8)]
        let one = EvalEvidence.count(results: results, runs: runs, loops: loops, kind: .oneShot)
        XCTAssertEqual(one, EvalEvidence(publicTests: 1, ours: 1, loopRuns: 7, waiting: 0, standIn: 1))
        let ag = EvalEvidence.count(results: results, runs: runs, loops: loops, kind: .agent)
        XCTAssertEqual(ag.publicTests, 0, "the agent bar never has a public segment")
        XCTAssertEqual(ag.ours, 1); XCTAssertEqual(ag.loopRuns, 6); XCTAssertEqual(ag.waiting, 1)
        XCTAssertEqual(EvalEvidence.publicAgentRuns(results), 1)
        XCTAssertEqual(EvalEvidence.graderRuns(results), 1)
        XCTAssertEqual(EvalEvidenceSource.sources(.agent), [.ours, .loopRuns])
    }

    func test_LAB2258_segment_widths_keep_a_minimum_and_fill() {
        let w = EvalEvidence.widths(shares: [0.9, 0.05, 0.05], total: 400, gap: 4, minimum: 60)
        XCTAssertEqual(w.reduce(0, +), 392, accuracy: 0.01)
        XCTAssertTrue(w.allSatisfy { $0 >= 59.99 })
        let empty = EvalEvidence().shares(.agent)
        XCTAssertEqual(empty[.ours]!, 0.5, accuracy: 0.001)
    }

    func test_LAB2258_selftest_names_old_and_new() {
        XCTAssertEqual(EvalsV3Screen.selfTest("launch")?.screen, .launch)
        XCTAssertEqual(EvalsV3Screen.selfTest("overview")?.screen, .launch)
        XCTAssertEqual(EvalsV3Screen.selfTest("compare")?.screen, .oneShotOurs)
        XCTAssertEqual(EvalsV3Screen.selfTest("agent-ours")?.screen, .agentOurs)
        XCTAssertEqual(EvalsV3Screen.selfTest("x-ray")?.screen, .realHistory)
        XCTAssertEqual(EvalsV3Screen.selfTest("questions")?.part, "questions")
        XCTAssertEqual(EvalsV3Screen.selfTest("how-to")?.part, "how-to")
        // Every 2.0.3 / 2.0.4 name still opens something.
        for n in EvalsCoverage.oldSelfTestNames { XCTAssertNotNil(EvalsV3Screen.selfTest(n), n) }
        for s in EvalsScreen.allCases { XCTAssertNotNil(EvalsV3Screen.selfTest(s.selfTestName), s.selfTestName) }
        XCTAssertEqual(Set(EvalsV3Screen.allCases.compactMap(\.keyDigit)).count, 9)
    }
}

final class EvalsV3QAFixTests: XCTestCase {
    private func plain<T: Decodable>(_ t: T.Type, _ json: String) throws -> T { try JSONDecoder().decode(T.self, from: Data(json.utf8)) }

    /// QA #4: a public run on an agent-harness benchmark (SWE-bench, even run model-only) leaves the one-shot Public bar and
    /// counts as a public agent benchmark run instead.
    func test_QA4_agent_harness_runs_leave_the_one_shot_public_bar() throws {
        let catalog = try plain(EvalCatalog.self, """
        {"benchmarks": [
          {"category": "Math", "description": "m", "folder": "gsm8k", "group": "Mathematics", "internet": false, "sandbox": false,
           "starter": [], "supports_k8s": false, "tags": [], "tasks": [{"name": "gsm8k", "samples": 1319}], "title": "GSM8K"},
          {"category": "Software engineering", "description": "s", "folder": "swe_bench", "group": "Coding", "internet": true, "sandbox": true,
           "starter": [], "supports_k8s": true, "tags": ["Agent"],
           "tasks": [{"name": "swe_bench", "samples": 500}, {"name": "swe_bench_verified_mini", "samples": 50}], "title": "SWE-bench Verified"}
        ], "categories": [], "count": 2, "tasks": 3}
        """)
        let agentSet = EvalEvidence.agentBenchmarks(catalog.benchmarks)
        XCTAssertEqual(agentSet, ["swe_bench", "swe_bench_verified_mini"])
        let results = try plain([EvalResult].self, #"""
        [{"id": "g1", "task": "gsm8k", "model": "anthropic/claude-haiku-5-5", "status": "done", "metrics": []},
         {"id": "g2", "task": "gsm8k", "model": "openai/gpt-5-nano", "status": "done", "metrics": []},
         {"id": "s1", "task": "swe_bench_verified_mini", "model": "anthropic/claude-haiku-5-5", "status": "done", "metrics": []},
         {"id": "s2", "task": "swe_bench_verified_mini", "model": "anthropic/claude-haiku-5-5", "status": "done", "metrics": [], "agent": "claude_code"},
         {"id": "s3", "task": "swe_bench_verified_mini", "model": "mockllm/model", "status": "done", "metrics": []}]
        """#)
        let one = EvalEvidence.count(results: results, runs: [], loops: [], kind: .oneShot, agentBenchmarks: agentSet)
        XCTAssertEqual(one.publicTests, 2, "only the model benchmarks the page lists")
        XCTAssertEqual(EvalEvidence.publicAgentRuns(results, agentBenchmarks: agentSet), 2, "the model-only and the agent SWE-bench run")
        // Without the catalog (still loading) nothing is moved.
        XCTAssertEqual(EvalEvidence.count(results: results, runs: [], loops: [], kind: .oneShot).publicTests, 3)
        XCTAssertEqual(EvalEvidence.publicAgentRuns(results), 1)
    }

    /// QA #1: the layer bands and the launch sheets are neutrals: never a source colour, never `accent`, labels ≥ 3:1.
    func test_QA1_layer_bands_and_sheets_never_use_a_source_colour() {
        for name in ThemeName.panelChoices {
            let t = name.tokens
            let sourceFills = Set(EvalEvidenceSource.allCases.map { t.evidence($0).fill.hex } + [t.accent.hex, t.selection.hex])
            for k in EvalJobKind.allCases {
                let n = k.stack.count
                for i in 0..<n {
                    let b = t.layerBand(i, of: n, loop: i == n - 1)
                    XCTAssertFalse(sourceFills.contains(b.fill.hex), "\(name) \(k) band \(i)")
                    XCTAssertEqual(b.fill.alpha, 1, "\(name) \(k) band \(i): opaque, no tint")
                    XCTAssertGreaterThanOrEqual(RGB.contrast(b.fill, b.ink), 3, "\(name) \(k) band \(i) label")
                }
                let sheet = t.evalsSheet(k)
                XCTAssertFalse(sourceFills.contains(sheet.hex), "\(name) \(k) sheet")
                // every segment of the bar stays a different colour from the sheet it sits on, and its label reads
                for s in EvalEvidenceSource.allCases {
                    XCTAssertNotEqual(t.evidence(s).fill.hex, sheet.hex, "\(name) \(k) \(s)")
                }
            }
        }
    }

    /// QA #12: one question, not "1 questions".
    func test_QA12_counts_are_singular_or_plural() {
        XCTAssertEqual(EvalsAWords.count(1, "question"), "1 question")
        XCTAssertEqual(EvalsAWords.count(3, "question"), "3 questions")
        let one = EvalBenchmarkSummaryRow(id: "swe", name: "SWE", tests: "t", layer: .agentModel, bestRun: "x", bestN: 1, bestScore: 1, runs: 1)
        XCTAssertEqual(EvalBenchmarkSummaryRow.smallNote([one]),
                       "Your runs used 1 question: too few to mean much. A score on 1 question could be anything from 21 to 100 %.")
        XCTAssertEqual(EvalBenchmarkSummaryRow.onceEach("Claude Code · claude-haiku-5-5 · claude-haiku-5-5"), "Claude Code · claude-haiku-5-5")
        XCTAssertEqual(EvalBenchmarkSummaryRow.onceEach("Codex · gpt-5 · rules on"), "Codex · gpt-5 · rules on")
    }
}

final class EvalsV3ColourTests: XCTestCase {
    /// Rule 2: the three evidence colours read in every look (label ≥ 3:1 on its fill), and stay three different colours.
    func test_LAB2258_evidence_colours_read_in_every_look() {
        for name in ThemeName.panelChoices {
            let t = name.tokens
            var fills: [RGB] = []
            for s in EvalEvidenceSource.allCases {
                let e = t.evidence(s)
                XCTAssertGreaterThanOrEqual(RGB.contrast(e.fill, e.ink), 3, "\(name) \(s)")
                fills.append(e.fill)
            }
            XCTAssertEqual(Set(fills.map(\.hex)).count, 3, "\(name): three different colours")
            for k in EvalJobKind.allCases { XCTAssertGreaterThanOrEqual(RGB.contrast(t.jobTag(k).fill, t.jobTag(k).ink), 3, "\(name) \(k)") }
        }
    }
}

final class EvalsV3AnswerTests: XCTestCase {
    func test_LAB2258_ours_answer_by_kind_never_invents() throws {
        let d = JSONDecoder(); d.keyDecodingStrategy = .convertFromSnakeCase
        let lb = try d.decode(EvalSetupLeaderboard.self, from: Data(#"""
        {"task": "own_oneroof_v2", "title": "Find the files a bug fix needs", "n": 10, "cases": [],
         "floor": {"right": 5, "of": 10},
         "rows": [{"setup_id": "model:anthropic/claude-opus-5-5", "label": "Opus, on its own", "status": "done", "right": 8, "n": 10},
                  {"setup_id": "claude_code:", "label": "Claude Code on its CLI default model", "status": "waiting"}]}
        """#.utf8))
        let one = EvalsV3Answers.ours([lb], kind: .oneShot)
        XCTAssertTrue(one.hasPrefix("Opus, on its own got 8 of 10 on \u{201C}Find the files a bug fix needs\u{201D} (a blind guess gets 5)"), one)
        let ag = EvalsV3Answers.ours([lb], kind: .agent)
        XCTAssertEqual(ag, "No agent has finished one of our tasks yet. 1 test waiting: open the queue to see why.")
        XCTAssertEqual(EvalsV3Answers.ours([], kind: .oneShot), "No model has finished one of our tasks yet.")
    }

    func test_LAB2258_crumbs() {
        let s = EvalsCrumbs.steps(page: .changes, trail: [.agentOurs], drill: nil)
        XCTAssertEqual(s.map(\.title), ["Evals", "Agent-directed jobs", "Our tests", "Changes"])
        XCTAssertEqual(s.last?.target, nil); XCTAssertEqual(s[2].target, .agentOurs)
        let d = EvalsCrumbs.steps(page: .oneShotOurs, trail: [], drill: "One test")
        XCTAssertEqual(d.map(\.title), ["Evals", "Model-only workflows", "Our tests", "One test"])
        XCTAssertEqual(d[2].target, .oneShotOurs)
    }
}

final class EvalsHFTokenScopeTests: XCTestCase {
    /// LAB-2246 (reopened): only commands that read gated data get the token (and so read the Keychain).
    func test_LAB2246_token_only_for_gated_commands() {
        // Only a gated dataset, never our tasks or open benchmarks (2.0.5 review P1).
        XCTAssertTrue(EvalEngine.needsHFToken(["run", "inspect_evals/hle", "--model", "x"], gated: ["hle", "xstest"]))
        XCTAssertTrue(EvalEngine.needsHFToken(["items", "hle"], gated: ["hle"]))
        XCTAssertTrue(EvalEngine.needsHFToken(["item", "xstest_v1", "3"], gated: ["xstest"]))
        XCTAssertFalse(EvalEngine.needsHFToken(["items", "gsm8k"], gated: ["hle"]))
        XCTAssertFalse(EvalEngine.needsHFToken(["run", "/x/own_oneroof_v2.py", "--agent", "claude_code"], gated: ["hle"]))
        XCTAssertTrue(EvalEngine.needsHFToken(["resume", "r1"], gated: ["hle"], taskOfRun: { $0 == "r1" ? "hle" : nil }))
        XCTAssertFalse(EvalEngine.needsHFToken(["run-anyway", "r2"], gated: ["hle"], taskOfRun: { _ in "own_oneroof_v2" }))
        for c in ["doctor", "catalog", "results", "overview", "leaderboard", "samples", "estimate", "power", "xray", "changes"] {
            XCTAssertFalse(EvalEngine.needsHFToken([c, "hle"], gated: ["hle"]), c)
        }
        XCTAssertFalse(EvalEngine.needsHFToken([]))
        XCTAssertFalse(EvalSources.gatedFolders.isEmpty)
    }

    /// 2.0.5 review P2: an older own_<set> run with no set name is ours, not public.
    func test_review_legacy_own_run_is_not_public_evidence() throws {
        let rs = try JSONDecoder().decode([EvalResult].self, from: Data(#"[{"id": "o", "task": "own_oneroof_v1", "model": "a/b", "status": "done", "metrics": []}]"#.utf8))
        let e = EvalEvidence.count(results: rs, runs: [], loops: [], kind: .oneShot)
        XCTAssertEqual(e.publicTests, 0); XCTAssertEqual(e.ours, 1)
    }
}

final class EvalsV3ReReviewTests: XCTestCase {
    /// Re-review P1: a gated name on a path or in an option never counts; our own task files never do.
    func test_rereview_token_from_the_task_operand_only() {
        XCTAssertFalse(EvalEngine.needsHFToken(["run", "/e/sets/gaia/v1/own_gaia_v1.py", "--model", "x"], gated: ["gaia"]))
        XCTAssertFalse(EvalEngine.needsHFToken(["run", "gsm8k", "--out", "/tmp/hle"], gated: ["hle"]))
        XCTAssertTrue(EvalEngine.needsHFToken(["run", "gsm8k", "inspect_evals/gaia_level1", "--limit", "5"], gated: ["gaia"]))
        XCTAssertFalse(EvalEngine.needsHFToken(["items", "own_hle_v1"], gated: ["hle"]))
    }

    /// Re-review P2: counted in SQLite over the whole window; a busy code loop cannot hide another loop's runs.
    func test_rereview_ledger_window_counts() throws {
        let p = FileManager.default.temporaryDirectory.appendingPathComponent("ledger-\(UUID().uuidString).sqlite").path
        let led = try LoopLedger(path: p)
        let now = Date()
        for i in 0..<30 { try led.recordRun(loop: "cost-watch", runId: "c\(i)", started: now.addingTimeInterval(-Double(i) * 60), ended: now, result: "pass", summary: "") }
        try led.recordRun(loop: "morning-brief", runId: "m1", started: now.addingTimeInterval(-20 * 86_400), ended: now, result: "pass", summary: "")
        try led.recordRun(loop: "morning-brief", runId: "m2", started: now.addingTimeInterval(-40 * 86_400), ended: now, result: "pass", summary: "")
        let counts = led.counts(since: now.addingTimeInterval(-30 * 86_400))
        let mb = Loop(id: "morning-brief", name: "morning-brief", check: "python3 -m ae.loops run morning-brief --no-agent", repoPath: "/r", roundPrompt: "b")
        let rows = EvalLoopRuns.summarize(loops: [mb], counts: counts)
        XCTAssertEqual(rows[0].runs, 1, "the 20-day-old run is in, the 40-day-old one is out")
        XCTAssertEqual(counts.filter { $0.loop == "cost-watch" }.reduce(0) { $0 + $1.n }, 30)
    }

    /// Re-review P2: one unread task means no overall "none finished".
    func test_rereview_partial_answer() {
        XCTAssertEqual(EvalsV3Answers.oursPartial([], kind: .agent, unread: 1), "1 task could not be read, so this is not the whole answer; see below.")
    }
}

final class EvalsLedgerReadOnlyTests: XCTestCase {
    /// Gate 2.0.5 (LAB-2001 loops guard): Evals reads the live ledger without changing a byte of it.
    func test_gate_evals_reads_the_ledger_without_changing_it() throws {
        let p = FileManager.default.temporaryDirectory.appendingPathComponent("ro-\(UUID().uuidString).sqlite").path
        do {
            let w = try LoopLedger(path: p)
            try w.recordRun(loop: "morning-brief", runId: "a", started: Date(), ended: Date(), result: "pass", summary: "")
        }
        let before = try Data(contentsOf: URL(fileURLWithPath: p))
        let r = try LoopLedger(readingOnly: p)
        XCTAssertEqual(r.counts(since: Date().addingTimeInterval(-86_400)).first?.n, 1)
        let after = try Data(contentsOf: URL(fileURLWithPath: p))
        XCTAssertEqual(before, after)
        XCTAssertThrowsError(try LoopLedger(readingOnly: p + ".missing"))
    }
}

import XCTest
@testable import OneRoofCore

/// LAB-2563 · LAB-2564 · Trials T5c/T5d · Coverage of the system on Acme's stored run, against a hand count of the run's
/// JSON; the gaps' risk order; drafting a gap through the F4 draft path (a ghost that loads, is skipped by the suite,
/// and once accepted closes its gap); coverage is evidence, never a bar.
final class CoverageTests: XCTestCase {
    static var reference: String { AcmeFacts.t5Reference }
    var tmp = ""
    var runs = ""

    override func setUpWithError() throws {
        tmp = NSTemporaryDirectory() + "coverage-\(UUID().uuidString)"
        runs = tmp + "/trial-runs"
        try FileManager.default.createDirectory(atPath: runs, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(atPath: tmp) }

    func writableCopy() throws -> String {
        let p = tmp + "/acme"
        try FileManager.default.copyItem(atPath: Self.reference, toPath: p)
        let f = p + "/system.yaml"
        let text = try String(contentsOfFile: f, encoding: .utf8)
        XCTAssertTrue(text.contains("\"read_only\": true"))
        try text.replacingOccurrences(of: "\"read_only\": true", with: "\"read_only\": false").write(toFile: f, atomically: true, encoding: .utf8)
        return p
    }

    func coverage(_ root: String) throws -> (CoverageReport, StoredRun, SystemProject, SystemMap) {
        let p = try SystemProject.load(root)
        let loaded = ScenarioCodec.load(p)
        var suite = ScenarioRunner(project: p).run(loaded.scenarios)
        suite.problems = loaded.problems
        Baselines.compare(&suite, project: p)
        let store = RunStore(project: p, base: runs)
        let run = try store.store(suite, project: p, scenarios: loaded.scenarios, trigger: "test")
        let map = try SystemMap.load(project: p)
        return (Coverage.build(project: p, map: map, runs: Coverage.latestPerSet(store), scenarios: loaded.scenarios), run, p, map)
    }

    func covered(_ c: CoverageReport, _ k: CoverageKind) -> Set<String> { Set(c.counter(k).items.filter(\.covered).map(\.id)) }
    func uncovered(_ c: CoverageReport, _ k: CoverageKind) -> Set<String> { Set(c.counter(k).gaps.map(\.id)) }

    // MARK: Counters

    func testCountersMatchAHandCountOfAcmesRun() throws {
        let (c, run, _, map) = try coverage(try writableCopy())
        XCTAssertEqual(c.scenarios.count, 16)
        XCTAssertEqual(c.runs, [run.number])

        // By hand from run #1's JSON (each scenario's intake trace, decision, recipe, hops and answers; see the notes):
        // Gate answers given, per recipe gate: docket-change-to-action approve (r01, r02, deputy story);
        // document-to-record approve (r04, r06), correct (r05), escalate (r04); obligation-lookup approve (r03, r12).
        XCTAssertEqual(covered(c, .gateAnswers), ["docket-change-to-action/review:approve", "document-to-record/review:approve",
                                                  "document-to-record/review:correct", "document-to-record/review:escalate",
                                                  "obligation-lookup/review:approve"])
        XCTAssertEqual(c.counter(.gateAnswers).text, "5/12", "3 recipes × 4 answers (approve, correct, reject, escalate)")
        // Cast rules the cast's own rule answered (`by: cast`): vp-asset (r02), dir-compliance (r03, r12), ciso and regaff
        // (r04), ap (r05), procurement (r06), and since Trials T0m gc-reg's first rule (r01 resubmitted, unscripted).
        // gc-reg and regaff in r01 and the deputy story are scripted, so they do not count.
        XCTAssertEqual(Set(covered(c, .castRules)), ["rev-acme-vp-asset#0", "rev-acme-dir-compliance#0", "rev-acme-ciso#0", "rev-acme-regaff#0",
                                                     "rev-acme-ap#0", "rev-acme-procurement#0", "rev-acme-gc-reg#0"])
        XCTAssertEqual(c.counter(.castRules).text, "7/13", "13 rules in trials/cast.yaml (gc-reg has two)")
        // Intents: routed and near-missed. r03 near-misses reg_change_assess (0.82); r01 scores reg_obligation_question
        // 0.5 and reg_filing_deadline 0.4 without them; doc_invoice_process is present in r05 and near in r04/r06.
        XCTAssertEqual(covered(c, .intents), ["reg_change_assess", "reg_obligation_question", "reg_filing_deadline", "doc_invoice_process"])
        XCTAssertEqual(c.counter(.intents).text, "4/9")
        // Fault kinds: only F-01's timeout is injected.
        XCTAssertEqual(covered(c, .faultKinds), ["timeout"]); XCTAssertEqual(c.counter(.faultKinds).text, "1/11", "11 kinds since Trials T6a")
        // Blocks: every map block but the refinement (switched off) and the three recipes' `end` (only reject reaches it).
        // Since T0i the two write blocks are on the map too, and both are exercised: the docket's tracker_task after
        // review approves (r01, r02, the deputy story), document-to-record's record_write (r04, r06).
        XCTAssertEqual(uncovered(c, .blocks), ["intake.refinement", "docket-change-to-action/end", "document-to-record/end", "obligation-lookup/end"])
        XCTAssertEqual(c.counter(.blocks).total, map.graph().blocks.count)
        XCTAssertEqual(c.counter(.blocks).text, "30/34")
        XCTAssertEqual(c.heat["docket-change-to-action/tracker_task"]?.scenarios, ["r01-go166-rule-change", "r02-go174-webhook-rule-change", "thread-r01-resubmitted-duplicate", "wait-r01-gc-away-to-deputy"])
        XCTAssertEqual(c.heat["document-to-record/record_write"]?.scenarios, ["r04-soc2-stale-review", "r06-contract-review"])
        XCTAssertEqual(map.graph().blocks.filter { $0.kind == .write }.map(\.id).sorted(), ["docket-change-to-action/tracker_task", "document-to-record/record_write"])
        // Wires: the 12 never crossed are the refinement's two, each recipe's escalate-to-review branches out of a model
        // block, and the gate answers no one gives. The two write → finish wires (T0i) are crossed by the same stories.
        XCTAssertEqual(uncovered(c, .wires), [
            "intake.intent_scoring>intake.refinement", "intake.refinement>intake.allowed",
            "docket-change-to-action/interpreter>review", "docket-change-to-action/review.on_correct", "docket-change-to-action/review.on_reject",
            "docket-change-to-action/review.on_escalate", "document-to-record/fast_reader>review", "document-to-record/strong_reader>review",
            "document-to-record/review.on_reject", "obligation-lookup/review.on_correct", "obligation-lookup/review.on_reject",
            "obligation-lookup/review.on_escalate"])
        XCTAssertEqual(c.counter(.wires).text, "33/45")
        XCTAssertTrue(covered(c, .wires).isSuperset(of: ["docket-change-to-action/tracker_task>finish", "document-to-record/record_write>finish"]))

        // Heat: the docket matcher is crossed by r01, F-01, r02, r01 resubmitted and the deputy story; the request by all 16.
        XCTAssertEqual(c.heat["docket-change-to-action/matcher"]?.scenarios, ["r01-go166-rule-change", "r01-matcher-times-out",
                                                                             "r02-go174-webhook-rule-change", "thread-r01-resubmitted-duplicate", "wait-r01-gc-away-to-deputy"])
        XCTAssertEqual(c.heat["intake.schema"]?.count, 16)
        XCTAssertEqual(c.heat["intake.schema"]?.level, 3)
        XCTAssertEqual(c.heat["intake.refinement"]?.level, 0)
        XCTAssertEqual(c.wiresLine, "73% of wires")
    }

    // MARK: Ranking

    func testGapsAreRankedWritesAndPeopleFirstThenFailureOnlyThenTheRest() throws {
        let (c, _, _, _) = try coverage(try writableCopy())
        XCTAssertEqual(c.gaps.map(\.tier), c.gaps.map(\.tier).sorted(), "tiers never go back up")
        XCTAssertEqual(c.gaps.first?.id, "gate_answers:docket-change-to-action/review:correct")
        let tier1 = c.gaps.filter { $0.tier == 1 }, tier2 = c.gaps.filter { $0.tier == 2 }, tier3 = c.gaps.filter { $0.tier == 3 }
        XCTAssertEqual(tier1.map(\.item.kind), Array(repeating: .gateAnswers, count: 7) + Array(repeating: .castRules, count: 6) + Array(repeating: .wires, count: 3))
        XCTAssertEqual(Set(tier1.filter { $0.item.kind == .wires }.map(\.item.id)),
                       ["docket-change-to-action/interpreter>review", "document-to-record/fast_reader>review", "document-to-record/strong_reader>review"],
                       "escalate branches into a person's gate")
        XCTAssertEqual(Set(tier2.filter { $0.item.kind == .blocks }.map(\.item.id)),
                       ["docket-change-to-action/end", "document-to-record/end", "obligation-lookup/end"], "only a reject reaches `end`")
        XCTAssertEqual(tier2.filter { $0.item.kind == .faultKinds }.count, 10, "the 10 kinds F-01 does not inject (T6a's three included)")
        XCTAssertTrue(tier3.contains { $0.item.id == "intake.refinement" })
        XCTAssertEqual(c.gaps.last?.item.kind, .intents)
        XCTAssertFalse(c.gaps.contains { $0.item.id.hasSuffix("review.on_reject") }, "a gate answer's wire is not listed twice")
        XCTAssertEqual(c.gaps.count, 37)
        // Each gap carries its drafted scenario in one line.
        let gc = try XCTUnwrap(c.gaps.first { $0.item.id == "docket-change-to-action/review:reject" })
        XCTAssertEqual(gc.draftLine, "Draft: S-01 with rev-acme-gc-reg answering reject at review")
        XCTAssertEqual(c.gaps.first { $0.item.id == "timeout" }, nil, "timeout is covered")
        XCTAssertEqual(c.gaps.first { $0.item.id == "slow" }?.draftLine, "Draft: S-01 with a slow fault at cutter")
    }

    // MARK: Drafting

    func testDraftingTheGeneralCounselRejectGapWritesAGhostThatClosesIt() throws {
        let root = try writableCopy()
        let (c, _, p, map) = try coverage(root)
        let gap = try XCTUnwrap(c.gaps.first { $0.item.id == "docket-change-to-action/review:reject" })
        let (path, r) = try CoverageDraft.write(gap, project: p, map: map)
        XCTAssertTrue(path.hasSuffix("trials/scenarios/gap-docket-change-to-action-review-reject.yaml"), path)
        XCTAssertTrue(r.reachesGap, "the drafted run gave reject at review")
        let text = try String(contentsOfFile: path, encoding: .utf8)
        XCTAssertTrue(text.hasPrefix("# Drafted by Trials › Coverage"), text)
        XCTAssertTrue(text.contains("ghost: true"))

        // It loads as a ghost: tagged, sourced to the gap, skipped by the suite.
        let p2 = try SystemProject.load(root)
        let loaded = ScenarioCodec.load(p2)
        XCTAssertEqual(loaded.problems, [:])
        let ghost = try XCTUnwrap(loaded.scenarios.first { $0.id == "gap-docket-change-to-action-review-reject" })
        XCTAssertEqual(ghost.extra["ghost"]?.bool, true)
        XCTAssertEqual(ghost.tags, ["draft", "coverage"])
        XCTAssertEqual(ghost.traces?.source?.kind, "coverage")
        XCTAssertEqual(ghost.traces?.source?.ref, "gate_answers:docket-change-to-action/review:reject")
        XCTAssertEqual(ghost.expect.outcome?.decision, "route")
        XCTAssertEqual(ghost.expect.outcome?.extra["after_people"]?["state"]?.string, "rejected")
        let skipped = ScenarioRunner(project: p2).run(ghost)
        guard case .skipped(let why) = skipped.result else { return XCTFail("a ghost is skipped, got \(skipped.result)") }
        XCTAssertTrue(why.contains("ghost"), why)

        // Accepted (the `ghost: true` line deleted), it passes and the gap closes; Efficacy reports it apart.
        try text.replacingOccurrences(of: "ghost: true\n", with: "").write(toFile: path, atomically: true, encoding: .utf8)
        let (c2, run2, p3, _) = try coverage(root)
        XCTAssertEqual(run2.scenario("gap-docket-change-to-action-review-reject")?.result, "pass")
        XCTAssertEqual(c2.counter(.gateAnswers).text, "6/12")
        XCTAssertFalse(c2.gaps.contains { $0.item.id == "docket-change-to-action/review:reject" })
        XCTAssertTrue(c2.counter(.blocks).items.first { $0.id == "docket-change-to-action/end" }!.covered, "reject reaches `end`")
        let e = Efficacy.build(run: run2, scenarios: ScenarioCodec.load(p3).scenarios)
        XCTAssertEqual(e.synthetic?.scenarios, ["gap-docket-change-to-action-review-reject"])
        XCTAssertEqual(e.main.measure(.rightOutcome).n, 15)
    }

    func testDraftingACastRuleGapLetsTheCastAnswerAndMovesRuleCoverageByOne() throws {
        let root = try writableCopy()
        // Since Trials T0m the resubmitted-r01 story uses General Counsel's first rule; without it the rule is a gap again.
        try FileManager.default.removeItem(atPath: root + "/trials/scenarios/thread-r01-resubmitted-duplicate.yaml")
        let (c, _, p, map) = try coverage(root)
        let gap = try XCTUnwrap(c.gaps.first { $0.item.id == "rev-acme-gc-reg#0" })
        let plan = try XCTUnwrap(gap.plan)
        XCTAssertTrue(plan.useCast, "r01's case waits with General Counsel and the cast's first rule matches it")
        XCTAssertTrue(plan.reaches)
        let (path, r) = try CoverageDraft.write(gap, project: p, map: map)
        XCTAssertTrue(r.reachesGap)
        let text = try String(contentsOfFile: path, encoding: .utf8)
        XCTAssertNil(r.draft.scenario.extra["people"], "no scripted answer: the cast answers")
        XCTAssertFalse(text.contains("\npeople:"), "no top-level people: in the file")
        try text.replacingOccurrences(of: "ghost: true\n", with: "").write(toFile: path, atomically: true, encoding: .utf8)
        let (c2, _, _, _) = try coverage(root)
        XCTAssertEqual(c2.counter(.castRules).covered, c.counter(.castRules).covered + 1)
        XCTAssertTrue(c2.counter(.castRules).items.first { $0.id == "rev-acme-gc-reg#0" }!.covered)

        // The reject rule (citations = 0) does not match r01's case: its draft scripts the answer and says so.
        let reject = try XCTUnwrap(c.gaps.first { $0.item.id == "rev-acme-gc-reg#1" }?.plan)
        XCTAssertFalse(reject.useCast); XCTAssertFalse(reject.reaches)
        XCTAssertTrue(reject.line.contains("needs a case that meets it"), reject.line)
    }

    func testAFaultKindGapDraftsAStoryThatInjectsIt() throws {
        let root = try writableCopy()
        let (c, _, p, map) = try coverage(root)
        let gap = try XCTUnwrap(c.gaps.first { $0.item.id == "error" })
        let r = try CoverageDraft.draft(gap, project: p, map: map)
        XCTAssertTrue(r.reachesGap)
        XCTAssertEqual(r.draft.scenario.extra["faults"]?.array.first?["kind"]?.string, "error")
        XCTAssertEqual(r.draft.scenario.extra["ghost"]?.bool, true)
    }

    func testTheReferenceRefusesADraft() throws {
        let p = try SystemProject.load(Self.reference)
        let store = RunStore(project: p, base: runs)
        let loaded = ScenarioCodec.load(p)
        var suite = ScenarioRunner(project: p).run(loaded.scenarios)
        Baselines.compare(&suite, project: p)
        try store.store(suite, project: p, scenarios: loaded.scenarios, trigger: "test")
        let map = try SystemMap.load(project: p)
        let c = Coverage.build(project: p, map: map, runs: Coverage.latestPerSet(store), scenarios: loaded.scenarios)
        let gap = try XCTUnwrap(c.gaps.first)
        XCTAssertThrowsError(try CoverageDraft.write(gap, project: p, map: map)) { e in
            XCTAssertTrue((e as? RehearseError)?.message.contains("read-only") ?? false, "\(e)")
        }
    }

    /// D83: coverage changes nothing about a run's result; the report has no verdict, only counts and gaps.
    func testCoverageIsNeverABar() throws {
        let (c, run, _, _) = try coverage(try writableCopy())
        XCTAssertTrue(run.ok, "37 gaps and the run still passes 16/16")
        XCTAssertFalse(c.gaps.isEmpty)
        XCTAssertTrue(c.footLine.hasPrefix("37 gaps · the riskiest: review → correct (docket-change-to-action)"), c.footLine)
    }
}

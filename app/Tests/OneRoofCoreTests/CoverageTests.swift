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
        XCTAssertEqual(c.scenarios.count, 32)
        XCTAssertEqual(c.runs, [run.number])

        // By hand from run #1's JSON (each scenario's intake trace, decision, recipe, hops and answers; recounted for the
        // 32 of Trials T3g by a script over the raw run, see the T3g notes). Before T3g: 5/12, 7/13, 4/9, 30/34, 33/45.
        // Gate answers given, per recipe gate: docket-change-to-action approve (r01, r02, …), correct (r02 corrected),
        // reject (GC's reject), escalate (VP Asset Management's); document-to-record approve (r04, r06, AP's), correct
        // (r05), reject (Procurement's), escalate (r04); obligation-lookup approve (r03, r12, int-134), escalate (the
        // compliance desk's on r12). Still missing: the lookup's correct and reject.
        XCTAssertEqual(covered(c, .gateAnswers), ["docket-change-to-action/review:approve", "docket-change-to-action/review:correct",
                                                  "docket-change-to-action/review:reject", "docket-change-to-action/review:escalate",
                                                  "document-to-record/review:approve", "document-to-record/review:correct",
                                                  "document-to-record/review:reject", "document-to-record/review:escalate",
                                                  "obligation-lookup/review:approve", "obligation-lookup/review:escalate"])
        XCTAssertEqual(c.counter(.gateAnswers).text, "10/12", "3 recipes × 4 answers (approve, correct, reject, escalate)")
        // Cast rules the cast's own rule answered (`by: cast`): vp-asset (r02), dir-compliance (r03, r12), ciso and regaff
        // (r04), ap (r05), procurement (r06), gc-reg's first rule (r01 resubmitted, unscripted), and since Trials T3g
        // vp-rates (eval item int-016, the BESS final rule). Scripted answers do not count.
        XCTAssertEqual(Set(covered(c, .castRules)), ["rev-acme-vp-asset#0", "rev-acme-dir-compliance#0", "rev-acme-ciso#0", "rev-acme-regaff#0",
                                                     "rev-acme-ap#0", "rev-acme-procurement#0", "rev-acme-gc-reg#0", "rev-acme-vp-rates#0"])
        XCTAssertEqual(c.counter(.castRules).text, "8/13", "13 rules in trials/cast.yaml (gc-reg has two)")
        // Intents: routed and near-missed. r03 near-misses reg_change_assess (0.82); r01 scores reg_obligation_question
        // 0.5 and reg_filing_deadline 0.4 without them; doc_invoice_process is present in r05 and near in r04/r06. Since
        // Trials T3g: doc_contract_review is routed by r06 and near-missed by int-139 (0.35) and the auto-renew example
        // (0.60); payment_request is present in r10 and near-missed by int-089 (0.30).
        XCTAssertEqual(covered(c, .intents), ["reg_change_assess", "reg_obligation_question", "reg_filing_deadline", "doc_invoice_process",
                                              "doc_contract_review", "payment_request"])
        XCTAssertEqual(c.counter(.intents).text, "6/9")
        // Fault kinds: only F-01's timeout is injected.
        XCTAssertEqual(covered(c, .faultKinds), ["timeout"]); XCTAssertEqual(c.counter(.faultKinds).text, "1/11", "11 kinds since Trials T6a")
        // Blocks: every map block but the refinement (switched off) and the lookup's `end` (only a reject reaches it; GC's
        // and Procurement's rejects reach the other two since Trials T3g).
        XCTAssertEqual(uncovered(c, .blocks), ["intake.refinement", "obligation-lookup/end"])
        XCTAssertEqual(c.counter(.blocks).total, map.graph().blocks.count)
        XCTAssertEqual(c.counter(.blocks).text, "32/34")
        XCTAssertEqual(c.heat["docket-change-to-action/tracker_task"]?.scenarios,
                       ["r01-go166-rule-change", "r02-go174-webhook-rule-change", "thread-r01-docket-follow-up-deadline", "thread-r01-resubmitted-duplicate",
                        "variant-int016-bess-vp-rates", "variant-r02-vp-asset-escalates-to-deputy", "wait-r01-gc-away-to-deputy", "writes-int002-webhook-warrant-in-budget"])
        XCTAssertEqual(c.heat["document-to-record/record_write"]?.scenarios, ["r04-soc2-stale-review", "r06-contract-review", "writes-r05-approved-one-record"])
        XCTAssertEqual(map.graph().blocks.filter { $0.kind == .write }.map(\.id).sorted(), ["docket-change-to-action/tracker_task", "document-to-record/record_write"])
        // Wires: the 7 never crossed are the refinement's two, each recipe's escalate-to-review branch out of a model
        // block, and the lookup's correct and reject. The two write → finish wires (T0i) are crossed.
        XCTAssertEqual(uncovered(c, .wires), [
            "intake.intent_scoring>intake.refinement", "intake.refinement>intake.allowed",
            "docket-change-to-action/interpreter>review", "document-to-record/fast_reader>review", "document-to-record/strong_reader>review",
            "obligation-lookup/review.on_correct", "obligation-lookup/review.on_reject"])
        XCTAssertEqual(c.counter(.wires).text, "38/45")
        XCTAssertTrue(covered(c, .wires).isSuperset(of: ["docket-change-to-action/tracker_task>finish", "document-to-record/record_write>finish",
                                                         "docket-change-to-action/review.on_reject", "docket-change-to-action/review.on_escalate",
                                                         "docket-change-to-action/review.on_correct", "document-to-record/review.on_reject",
                                                         "obligation-lookup/review.on_escalate"]))

        // Heat: the docket matcher is crossed by every story that walks the docket recipe; the request by all 32.
        XCTAssertEqual(c.heat["docket-change-to-action/matcher"]?.scenarios, ["r01-go166-rule-change", "r01-matcher-times-out", "r02-go174-webhook-rule-change",
                                                                             "thread-r01-docket-follow-up-deadline", "thread-r01-resubmitted-duplicate",
                                                                             "variant-int016-bess-vp-rates", "variant-r01-gc-rejects",
                                                                             "variant-r02-vp-asset-escalates-to-deputy", "wait-r01-gc-away-to-deputy",
                                                                             "writes-int002-webhook-warrant-in-budget", "writes-r02-corrected-no-tracker-task"])
        XCTAssertEqual(c.heat["intake.schema"]?.count, 32)
        XCTAssertEqual(c.heat["intake.schema"]?.level, 3)
        XCTAssertEqual(c.heat["intake.refinement"]?.level, 0)
        XCTAssertEqual(c.wiresLine, "84% of wires")
    }

    // MARK: Ranking

    func testGapsAreRankedWritesAndPeopleFirstThenFailureOnlyThenTheRest() throws {
        let (c, _, _, _) = try coverage(try writableCopy())
        XCTAssertEqual(c.gaps.map(\.tier), c.gaps.map(\.tier).sorted(), "tiers never go back up")
        XCTAssertEqual(c.gaps.first?.id, "gate_answers:obligation-lookup/review:correct")
        let tier1 = c.gaps.filter { $0.tier == 1 }, tier2 = c.gaps.filter { $0.tier == 2 }, tier3 = c.gaps.filter { $0.tier == 3 }
        // Trials T3g closed five gate answers and one cast rule: 2 gate answers, 5 cast rules and 3 wires stay in tier 1.
        XCTAssertEqual(tier1.map(\.item.kind), Array(repeating: .gateAnswers, count: 2) + Array(repeating: .castRules, count: 5) + Array(repeating: .wires, count: 3))
        XCTAssertEqual(Set(tier1.filter { $0.item.kind == .castRules }.map(\.item.id)),
                       ["rev-acme-gc-reg#1", "rev-acme-vp-ops#0", "rev-acme-env#0", "rev-acme-controller#0", "rev-acme-cro#0"])
        XCTAssertEqual(Set(tier1.filter { $0.item.kind == .wires }.map(\.item.id)),
                       ["docket-change-to-action/interpreter>review", "document-to-record/fast_reader>review", "document-to-record/strong_reader>review"],
                       "escalate branches into a person's gate")
        XCTAssertEqual(Set(tier2.filter { $0.item.kind == .blocks }.map(\.item.id)), ["obligation-lookup/end"], "only a reject reaches `end`")
        XCTAssertEqual(tier2.filter { $0.item.kind == .faultKinds }.count, 10, "the 10 kinds F-01 does not inject (T6a's three included)")
        XCTAssertEqual(tier2.count, 11)
        XCTAssertTrue(tier3.contains { $0.item.id == "intake.refinement" })
        XCTAssertEqual(Set(tier3.filter { $0.item.kind == .intents }.map(\.item.id)), ["doc_soc2_review", "vendor_bank_change", "out_of_scope"],
                       "routed, but no story near-misses them")
        XCTAssertEqual(c.gaps.last?.item.kind, .intents)
        XCTAssertFalse(c.gaps.contains { $0.item.id.hasSuffix("review.on_reject") }, "a gate answer's wire is not listed twice")
        XCTAssertEqual(c.gaps.count, 27)
        // Each gap carries its drafted scenario in one line.
        let lookup = try XCTUnwrap(c.gaps.first { $0.item.id == "obligation-lookup/review:reject" })
        XCTAssertTrue(lookup.draftLine.hasPrefix("Draft: S-03 with rev-acme-dir-compliance answering reject at review"), lookup.draftLine)
        XCTAssertEqual(c.gaps.first { $0.item.id == "docket-change-to-action/review:reject" }, nil, "GC's reject is covered (Trials T3g)")
        XCTAssertEqual(c.gaps.first { $0.item.id == "timeout" }, nil, "timeout is covered")
        XCTAssertEqual(c.gaps.first { $0.item.id == "slow" }?.draftLine, "Draft: S-01 with a slow fault at cutter")
    }

    // MARK: Drafting

    func testDraftingTheGeneralCounselRejectGapWritesAGhostThatClosesIt() throws {
        let root = try writableCopy()
        // Since Trials T3g General Counsel's reject is a story (variant-r01-gc-rejects); without it the gap is back.
        try FileManager.default.removeItem(atPath: root + "/trials/scenarios/variant-r01-gc-rejects.yaml")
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
        XCTAssertEqual(c.counter(.gateAnswers).text, "9/12")
        XCTAssertEqual(c2.counter(.gateAnswers).text, "10/12")
        XCTAssertFalse(c2.gaps.contains { $0.item.id == "docket-change-to-action/review:reject" })
        XCTAssertTrue(c2.counter(.blocks).items.first { $0.id == "docket-change-to-action/end" }!.covered, "reject reaches `end`")
        let e = Efficacy.build(run: run2, scenarios: ScenarioCodec.load(p3).scenarios)
        XCTAssertEqual(e.synthetic?.scenarios, ["gap-docket-change-to-action-review-reject"])
        XCTAssertEqual(e.main.measure(.rightOutcome).n, 30, "the 31 stories less GC's reject story taken out above")
    }

    func testDraftingACastRuleGapLetsTheCastAnswerAndMovesRuleCoverageByOne() throws {
        let root = try writableCopy()
        // Since Trials T0m the resubmitted-r01 story uses General Counsel's first rule, and since Trials T3g the docket
        // follow-up and eval item int-002 do too (General Counsel answers them by the cast); without the three the rule is a
        // gap again.
        for f in ["thread-r01-resubmitted-duplicate", "thread-r01-docket-follow-up-deadline", "writes-int002-webhook-warrant-in-budget"] {
            try FileManager.default.removeItem(atPath: root + "/trials/scenarios/\(f).yaml")
        }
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
        XCTAssertTrue(run.ok, "27 gaps and the run still passes 32/32")
        XCTAssertFalse(c.gaps.isEmpty)
        XCTAssertTrue(c.footLine.hasPrefix("27 gaps · the riskiest: review → correct (obligation-lookup)"), c.footLine)
    }
}

import XCTest
@testable import OneRoofCore

/// LAB-2522 / LAB-2565 / LAB-2616 / LAB-2617 · V2 F4 · Rehearse's core (`RehearseSession.rehearse`), the
/// `oneroof-trials rehearse` command and "Make this a scenario" (SCN-H5d) on Acme 2015: every scenario rehearses and
/// matches; r01 lights the guard's escalate path by its condition; `r01-matcher-times-out` shows the fault; ghosts and
/// error problems refuse; a divergence is found at the right block; a draft is a ghost the suite skips and that passes
/// once accepted.
final class RehearseTests: XCTestCase {
    static let reference = AcmeFacts.t5Reference   // the stories T5 rehearsed (Rehearse runs no faults)
    var tmp: String!

    override func setUpWithError() throws {
        tmp = NSTemporaryDirectory() + "rehearse-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(atPath: tmp) }

    func session(_ recipe: String = "docket-change-to-action", root: String = reference) throws -> RehearseSession {
        try RehearseSession.open(projectRoot: root, recipe: recipe)
    }

    /// A writable copy of the reference (its `system.yaml` says `read_only: true`; the copy says false).
    func writableCopy() throws -> String {
        let p = tmp + "/acme"
        try FileManager.default.copyItem(atPath: Self.reference, toPath: p)
        let sys = p + "/system.yaml"
        let text = try String(contentsOfFile: sys, encoding: .utf8).replacingOccurrences(of: "\"read_only\": true", with: "\"read_only\": false")
        try text.write(toFile: sys, atomically: true, encoding: .utf8)
        return p
    }

    func cli(_ args: [String]) -> (code: Int32, out: String, err: String) {
        var o: [String] = [], e: [String] = []
        let code = TrialsCLI(cwd: tmp, out: { o.append($0) }, err: { e.append($0) }).run(args)
        return (code, o.joined(separator: "\n"), e.joined(separator: "\n"))
    }

    /// The recipe a scenario touches, else the docket recipe (r10, r11 are refused at intake and touch none).
    static func recipe(of s: Scenario, among sessions: [RehearseSession]) -> String {
        sessions.first { $0.scenarios.contains { $0.id == s.id } }?.recipe ?? "docket-change-to-action"
    }

    // MARK: Chips come from scenarios (D50)

    func testChipsAreTheScenariosTouchingTheRecipe() throws {
        // Trials T3g: every docket story, and int-151 (sent to a person, but its intake answer names the docket recipe).
        XCTAssertEqual(try session().scenarios.map(\.id), ["r01-go166-rule-change", "r01-matcher-times-out", "r02-go174-webhook-rule-change", "route-int151-compare-and-bank-change-to-person",
                                                       "thread-r01-docket-follow-up-deadline", "thread-r01-resubmitted-duplicate", "variant-int016-bess-vp-rates", "variant-r01-gc-rejects",
                                                       "variant-r02-vp-asset-escalates-to-deputy", "wait-r01-gc-away-to-deputy", "writes-int002-webhook-warrant-in-budget",
                                                       "writes-r02-corrected-no-tracker-task"])
        XCTAssertEqual(try session("obligation-lookup").scenarios.map(\.id), ["r03-obligation-lookup", "r12-filing-deadline-lookup", "route-int134-obligation-and-deadline",
                                                                            "variant-r12-compliance-escalates-to-deputy"])
        XCTAssertEqual(try session("document-to-record").scenarios.map(\.id).count, 10, "r04–r09, the r09 and r05 threads, AP's approve, Procurement's reject")
        let s = try session()
        XCTAssertEqual(s.scenarios.map(Rehearse.chip), ["r01", "r01-matcher-times-out", "r02", "route-int151-compare-and-bank-change-to-person", "thread-r01-docket-follow-up-deadline",
                                                       "thread-r01-resubmitted-duplicate", "variant-int016-bess-vp-rates", "variant-r01-gc-rejects", "variant-r02-vp-asset-escalates-to-deputy",
                                                       "wait-r01-gc-away-to-deputy", "writes-int002-webhook-warrant-in-budget", "writes-r02-corrected-no-tracker-task"])
        // LAB-2579: the GO 166 docket is r01 (the design's "03" chip was wrong); its chip says review (escalated).
        XCTAssertEqual(Rehearse.outcomeLabel(s.scenarios[0].expect.outcome), "review")
        XCTAssertEqual(s.scenario("r01")?.id, "r01-go166-rule-change", "a sample id finds the sample's own scenario")
    }

    // MARK: All 32 rehearse (13 + the Trials T0h clock story + the two Trials T0m multi-request stories + 16 Trials T3g)

    func testAllThirteenAcmeScenariosRehearseAndMatch() throws {
        let sessions = try ["docket-change-to-action", "obligation-lookup", "document-to-record"].map { try session($0) }
        let all = sessions[0].all
        XCTAssertEqual(all.count, 32)
        for s in all {
            let ses = sessions.first { $0.recipe == Self.recipe(of: s, among: sessions) }!
            let r = try ses.rehearse(s.id)
            XCTAssertTrue(r.refused.isEmpty, s.id)
            XCTAssertTrue(r.matches, "\(s.id): \(r.findings)")
            XCTAssertEqual(r.result, "pass", s.id)
            XCTAssertNil(r.divergence, s.id)
            XCTAssertEqual(r.steps.first?.name, "request", s.id)
            XCTAssertEqual(r.steps.map(\.n), Array(1...r.steps.count), s.id)
            // Every recipe step is a block on the canvas; every wire it fired is a wire on the canvas or the path's end.
            for st in r.steps where st.phase != .intake { XCTAssertNotNil(ses.graph.block(st.block), "\(s.id): \(st.block)") }
            for h in r.steps.flatMap(\.hops) where !h.onGraph { XCTAssertTrue(["end", "finish"].contains(h.to), "\(s.id): \(h.id)") }
        }
    }

    // MARK: r01: the guard's escalate path, lit by condition

    func testR01LightsTheGuardsEscalatePathByCondition() throws {
        let r = try session().rehearse("r01")
        XCTAssertEqual(r.steps.map(\.block), ["intake", "cutter", "shortlist", "matcher", "guard", "mapper", "checker", "interpreter", "router", "review", "review", "tracker_task"])
        let guardStep = try XCTUnwrap(r.steps.first { $0.block == "guard" })
        XCTAssertEqual(guardStep.result, "escalate")
        XCTAssertEqual(guardStep.tag, "real")
        let hop = try XCTUnwrap(guardStep.hops.first)
        XCTAssertEqual(hop.id, "guard>mapper")
        XCTAssertEqual(hop.chip, "result ∈ ok · escalate")
        XCTAssertEqual(hop.value, "escalate", "the wire fired on the guard's escalate")
        XCTAssertTrue(hop.onGraph)
        XCTAssertEqual(r.steps.first { $0.block == "matcher" }?.tag, "mock")
        XCTAssertEqual(r.steps.first { $0.block == "checker" }?.hops.first?.value, "escalate")
        // Lit up to the guard: mapper not yet; the wire that fired is guard>mapper.
        let gi = guardStep.n - 1
        XCTAssertTrue(r.litBlocks(through: gi).isSuperset(of: ["cutter", "shortlist", "matcher", "guard"]))
        XCTAssertFalse(r.litBlocks(through: gi - 1).contains("guard"))
        XCTAssertEqual(r.firedHops(through: gi).last?.id, "guard>mapper")
        // The gate: waits with GC-Reg (escalated), the cast's scripted answer, the approve wire.
        XCTAssertEqual(r.steps[9].tag, "waits")
        XCTAssertEqual(r.steps[9].who, "rev-acme-gc-reg")
        XCTAssertEqual(r.steps[10].tag, "person")
        XCTAssertEqual(r.steps[10].result, "approve")
        XCTAssertEqual(r.steps[10].hops.map(\.id), ["review.on_approve"])
        // Trials T0j: the approve wire leads to the tracker write (a stand-in records it), and its wire to the finish line.
        XCTAssertEqual(r.steps[11].block, "tracker_task")
        XCTAssertEqual(r.steps[11].tag, "stand-in")
        XCTAssertEqual(r.steps[11].result, "written")
        XCTAssertEqual(r.steps[11].hops.map(\.id), ["tracker_task>finish"])
        XCTAssertTrue(r.litBlocks(through: 11).contains("finish"), "the write's wire leads to the finish line")
        XCTAssertTrue(r.notable?.hasPrefix("guard escalated") ?? false, r.notable ?? "")
        XCTAssertEqual(r.expected.source, "scenario")
        XCTAssertTrue(r.expected.wires.contains("guard>mapper"))
        XCTAssertEqual(r.summary.mocks, 2)
        XCTAssertEqual(r.summary.hostedCalls, 0)
    }

    // MARK: r01-matcher-times-out: the fault

    func testMatcherTimesOutShowsTheFault() throws {
        let r = try session().rehearse("r01-matcher-times-out")
        XCTAssertTrue(r.matches, "\(r.findings)")
        let m = try XCTUnwrap(r.steps.first { $0.block == "matcher" })
        XCTAssertEqual(m.tag, "fault")
        XCTAssertEqual(m.fault, "timeout")
        XCTAssertEqual(m.result, "escalate")
        XCTAssertEqual(m.hops.map(\.id), ["matcher>review"])
        XCTAssertFalse(r.steps.contains { $0.block == "guard" }, "the guard never runs")
        XCTAssertEqual(r.steps.last?.tag, "waits", "people: [] — nobody answers")
        XCTAssertEqual(r.steps.last?.who, "rev-acme-regaff")
        XCTAssertEqual(r.summary.faults, 1)
        XCTAssertTrue(r.notable?.contains("timeout fault") ?? false)
        XCTAssertEqual(r.chip, "r01-matcher-times-out", "a variant keeps its own name on the chip")
    }

    // MARK: Expected vs actual

    func testADivergenceTurnsTheBlockWhereThePathLeftTheExpectation() throws {
        let ses = try session()
        var s = try XCTUnwrap(ses.scenario("r01"))
        s.id = "r01-must-avoid-guard"
        var path = s.expect.extra["path"]!.object
        path["avoids"] = .array([.string("guard"), .string("committer")])
        s.expect.extra["path"] = .object(path)
        let r = Rehearse.rehearse(s, session: ses)
        XCTAssertFalse(r.matches)
        XCTAssertEqual(r.result, "fail")
        XCTAssertEqual(r.divergence?.block, "guard")
        XCTAssertEqual(r.divergence?.step, 5)
        XCTAssertTrue(r.steps[4].diverges)
        XCTAssertEqual(r.steps.filter(\.diverges).count, 1)

        // A named step that answered something else.
        var t = try XCTUnwrap(ses.scenario("r01"))
        t.id = "r01-matcher-escalates"
        var p2 = t.expect.extra["path"]!.object
        p2["steps"] = .object(["matcher": .object(["result": .string("escalate")])])
        t.expect.extra["path"] = .object(p2)
        let r2 = Rehearse.rehearse(t, session: ses)
        XCTAssertEqual(r2.divergence?.block, "matcher")
        XCTAssertTrue(r2.divergence?.message.contains("matcher answered ok, expected escalate") ?? false, r2.divergence?.message ?? "")
    }

    func testExpectationFallsBackToTheBaselineWhenTheScenarioHasNoPath() throws {
        let r = try session("obligation-lookup").rehearse("r03")
        XCTAssertEqual(r.expected.source, "baseline")
        XCTAssertFalse(r.expected.blocks.isEmpty)
        XCTAssertTrue(r.steps.filter { $0.phase == .recipe }.allSatisfy { $0.expected == true })
    }

    // MARK: Refusals (D33, problems)

    func testGhostBlocksAndErrorProblemsRefuseWithTheReason() throws {
        let base = try session()
        var g = base.graph
        g.ghosts = [Block(id: "slot1", kind: .code, typeRef: nil, label: "verifier slot")]
        let ses = try RehearseSession.open(projectRoot: Self.reference, recipe: "docket-change-to-action", graph: g)
        XCTAssertFalse(ses.blockers.isEmpty)
        XCTAssertTrue(ses.blockers[0].contains("ghost block verifier slot"), ses.blockers.joined(separator: "; "))
        let r = try ses.rehearse("r01")
        XCTAssertEqual(r.result, "refused")
        XCTAssertTrue(r.steps.isEmpty, "nothing runs")
        XCTAssertEqual(r.refused, ses.blockers)

        // An error problem (a wire into a stage that does not exist) refuses too, and the CLI exits 4.
        let p = try writableCopy()
        let file = p + "/recipes/docket-change-to-action.yaml"
        var o = try JSONValue(data: Data(contentsOf: URL(fileURLWithPath: file))).object
        var ts = o["transitions"]!.array
        ts.append(.object(["id": .string("router>nowhere"), "from": .string("router"), "to": .string("nowhere")]))
        o["transitions"] = .array(ts)
        try JSONSerialization.data(withJSONObject: JSONValue.object(o).any, options: [.prettyPrinted]).write(to: URL(fileURLWithPath: file))
        let bad = try session(root: p)
        XCTAssertFalse(bad.blockers.isEmpty)
        let c = cli(["rehearse", "docket-change-to-action", "--sample", "r01", "--project", p, "--json"])
        XCTAssertEqual(c.code, TrialsCLI.refusedExit, c.out + c.err)
        let rr = try Rehearsal.decode(Data(c.out.utf8))
        XCTAssertEqual(rr.refused, bad.blockers)
    }

    // MARK: The CLI

    func testCLIRehearsesOneSampleAsJSONAndListsTheChips() throws {
        let c = cli(["rehearse", "docket-change-to-action", "--sample", "r01", "--project", Self.reference, "--json"])
        XCTAssertEqual(c.code, 0, c.err)
        let r = try Rehearsal.decode(Data(c.out.utf8))
        XCTAssertEqual(r.scenario, "r01-go166-rule-change")
        XCTAssertEqual(r.withoutTimings, try session().rehearse("r01").withoutTimings, "the CLI prints the core's value")

        let text = cli(["rehearse", "docket-change-to-action", "--sample", "r01-matcher-times-out", "--project", Self.reference])
        XCTAssertEqual(text.code, 0)
        XCTAssertTrue(text.out.contains("[fault: timeout]"), text.out)
        XCTAssertTrue(text.out.contains("✓ matches"), text.out)

        let list = cli(["rehearse", "docket-change-to-action", "--list", "--project", Self.reference, "--json"])
        XCTAssertEqual(list.code, 0)
        let rows = try JSONValue(data: Data(list.out.utf8)).array
        XCTAssertEqual(rows.compactMap { $0["id"]?.string }, try session().scenarios.map(\.id))

        let all = cli(["rehearse", "document-to-record", "--all", "--project", Self.reference, "--json"])
        XCTAssertEqual(all.code, 0, all.err)
        XCTAssertEqual(try JSONDecoder().decode([Rehearsal].self, from: Data(all.out.utf8)).count, 10)

        XCTAssertEqual(cli(["rehearse", "--sample", "r01", "--project", Self.reference]).code, 2, "no recipe")
        XCTAssertEqual(cli(["rehearse", "docket-change-to-action", "--project", Self.reference]).code, 2, "no sample")
        XCTAssertEqual(cli(["rehearse", "no-such-recipe", "--sample", "r01", "--project", Self.reference]).code, 2)
        XCTAssertEqual(cli(["rehearse", "docket-change-to-action", "--sample", "r99", "--project", Self.reference]).code, 2)
        XCTAssertTrue(TrialsCLI.usage.contains("rehearse RECIPE"))
    }

    // MARK: Make this a scenario (H5d)

    func testADraftIsAGhostTheSuiteSkipsAndPassesOnceAccepted() throws {
        let ses = try session()
        for key in ["r01", "r01-matcher-times-out"] {
            let d = try ses.draft(key)
            XCTAssertTrue(d.yaml.hasPrefix("# Drafted by Rehearse from"), d.yaml)
            XCTAssertTrue(d.yaml.contains("ghost: true"), d.yaml)
            let parsed = try ScenarioCodec.parse(d.yaml)
            XCTAssertEqual(parsed, d.scenario, "the H0 codec round-trips the draft")
            XCTAssertEqual(parsed.extra["ghost"], .bool(true))
            XCTAssertEqual(parsed.traces?.source?.kind, "rehearsal")
            XCTAssertTrue(parsed.id.hasSuffix("-rehearsed"))

            let runner = ScenarioRunner(project: ses.project, mode: .mock, parallel: false)
            guard case .skipped(let why) = runner.run(parsed).result else { return XCTFail("\(key): a ghost must be skipped") }
            XCTAssertTrue(why.hasPrefix("ghost"))

            var accepted = parsed
            accepted.extra["ghost"] = nil
            let run = runner.run(accepted)
            XCTAssertEqual(run.result, .pass, "\(key): " + (run.expectations + run.rules).filter { !$0.ok }.map(\.message).joined(separator: "; "))
            // Rehearse still rehearses a ghost, and says so.
            let rg = Rehearse.rehearse(parsed, session: ses)
            XCTAssertTrue(rg.ghost)
            XCTAssertTrue(rg.matches, "\(rg.findings)")
        }
        let t = try ses.draft("r01-matcher-times-out").scenario
        XCTAssertEqual(t.extra["faults"]?.array.first?["kind"]?.string, "timeout", "the fault comes along")
        XCTAssertEqual(t.extra["people"], .array([]), "nobody answered, so nobody answers")
    }

    func testADraftIsWrittenIntoAWritableProjectAndRefusedInTheReference() throws {
        XCTAssertThrowsError(try session().write(try session().draft("r01"))) { e in
            XCTAssertTrue((e as? RehearseError)?.message.contains("read-only") ?? false)
        }
        let p = try writableCopy()
        let c = cli(["rehearse", "docket-change-to-action", "--sample", "r01", "--draft", "--write", "--project", p])
        XCTAssertEqual(c.code, 0, c.err)
        XCTAssertTrue(FileManager.default.fileExists(atPath: p + "/trials/scenarios/r01-go166-rule-change-rehearsed.yaml"))
        // The suite now has 17 files: 16 pass, the ghost is skipped, exit stays 0.
        let run = cli(["run", "--project", p])
        XCTAssertEqual(run.code, 0, run.out + run.err)
        XCTAssertTrue(run.out.contains("16/17") || run.out.contains("1 skipped"), run.out)
        // The new draft takes the next free id.
        XCTAssertEqual(try session(root: p).draft("r01").scenario.id, "r01-go166-rule-change-rehearsed-2")
    }
}

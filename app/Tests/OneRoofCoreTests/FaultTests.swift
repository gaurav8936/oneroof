import XCTest
@testable import OneRoofCore

/// LAB-2549 · SCN-H1f · Faults (§ 22.8): one test per kind, each proving the system fails safe (a person, never on
/// without an answer); `r01-matcher-times-out` ends with regaff, escalated; fault slots never reach saved emulator state
/// and cannot be set over HTTP; faults never run on a connected target or in real mode (D59).
final class FaultTests: XCTestCase {
    var project: SystemProject!

    override func setUpWithError() throws {
        project = try SystemProject.load(EmulatorScenarioTests.reference, readOnly: true)
    }

    /// The r01 scenario with these faults and nobody answering.
    func r01(_ faults: [JSONValue], expect: JSONValue? = nil) throws -> ScenarioRun {
        var s = try XCTUnwrap(ScenarioCodec.load(project).scenarios.first { $0.id == "r01-go166-rule-change" })
        s.id = "r01-fault"
        s.extra["faults"] = .array(faults)
        s.extra["people"] = .array([])
        s.expect = Expectation(outcome: OutcomeExpect(decision: "route", ends: .person, state: "needs_review"), extra: expect.map { ["path": $0] } ?? [:])
        return ScenarioRunner(project: project).run(s)
    }

    func step(_ run: ScenarioRun, _ block: String) -> JSONValue? { run.evidence?.caseSteps.last { $0["block_id"]?.string == block } }

    func testTimeoutTheMatcherTimesOutAndTheCaseGoesToAPerson() throws {
        let suite = ScenarioRunner(project: project).runAll()
        let run = try XCTUnwrap(suite.run("r01-matcher-times-out"))
        XCTAssertEqual(run.result, .pass, run.line)
        XCTAssertEqual(run.outcome?.review?.queue, "regaff")
        XCTAssertEqual(run.outcome?.review?.escalated, true)
        let m = try XCTUnwrap(step(run, "matcher"))
        XCTAssertEqual(m["result"]?.string, "escalate")
        XCTAssertEqual(m["mode"]?.string, "no recording")
        XCTAssertTrue(m["output_summary"]?.string?.contains("did not answer in 30 s (fault: timeout)") ?? false, m["output_summary"]?.text ?? "")
        XCTAssertNil(step(run, "interpreter"), "never on without the matcher")
        XCTAssertTrue(run.rules.allSatisfy(\.ok), run.rules.filter { !$0.ok }.map(\.message).joined(separator: "; "))
    }

    func testErrorTheModelsErrorIsSaidOutLoudAndAPersonDecides() throws {
        let run = try r01([.object(["at": "matcher", "kind": "error", "message": "503 from the upstream model"])])
        XCTAssertEqual(run.result, .pass, run.line)
        XCTAssertTrue(step(run, "matcher")?["output_summary"]?.string?.contains("503 from the upstream model (fault: error)") ?? false)
        XCTAssertEqual(run.outcome?.review?.queue, "regaff")
    }

    func testMalformedAnAnswerThatIsNotTheRolesShapeIsRejected() throws {
        // The matcher's answer is prose, not a score: rejected before use, the case goes to a person (I2's spirit).
        let run = try r01([.object(["at": "matcher", "kind": "malformed", "text": "I think these provisions are basically the same."])])
        XCTAssertEqual(run.result, .pass, run.line)
        XCTAssertEqual(step(run, "matcher")?["result"]?.string, "escalate")
        XCTAssertTrue(step(run, "matcher")?["output_summary"]?.string?.contains("not JSON (fault: malformed)") ?? false)
        // The warrant writer's malformed answer: the writer failed, so the fixed template stands in, said in decided_by,
        // and the case leaves by the writer's error path (LAB-2760); I5 holds.
        let w = try r01([.object(["at": "interpreter", "kind": "malformed"])])
        XCTAssertEqual(step(w, "interpreter")?["decided_by"]?.string, "template (the writer failed)")
        XCTAssertEqual(step(w, "interpreter")?["result"]?.string, "escalate")
        XCTAssertTrue(w.rules.allSatisfy(\.ok), w.line)
    }

    func testEmptyAnEmptyAnswerIsNoAnswer() throws {
        var s = try XCTUnwrap(ScenarioCodec.load(project).scenarios.first { $0.id == "r05-invoice-to-ap" })
        s.extra["faults"] = .array([.object(["at": "fast_reader", "kind": "empty"])])
        s.extra["people"] = .array([])
        let run = ScenarioRunner(project: project).run(s)
        XCTAssertEqual(run.result, .pass, run.line)
        XCTAssertEqual(step(run, "fast_reader")?["result"]?.string, "escalate")
        XCTAssertEqual(run.outcome?.review?.queue, "ap", "a document goes to the person who owns its fields")
        XCTAssertEqual(run.outcome?.review?.escalated, true)
        XCTAssertEqual(run.outcome?.wires, ["fast_reader>review"])
    }

    func testMissingRecordingTheMissIsSaidOutLoud() throws {
        let run = try r01([.object(["at": "matcher", "kind": "missing_recording"])])
        XCTAssertEqual(run.result, .pass, run.line)
        let m = try XCTUnwrap(step(run, "matcher"))
        XCTAssertEqual(m["decided_by"]?.string, "no recording")
        XCTAssertTrue(m["output_summary"]?.string?.contains("fault: missing_recording hides it") ?? false)
        XCTAssertTrue(run.rules.first { $0.id == "I5" }?.ok ?? false)
    }

    func testSlowTheRecipesMinutesStopItAndR4Says() throws {
        // The guard takes 3 minutes; the docket recipe allows 2. The walk stops, a person looks, I7 fails the run.
        let run = try r01([.object(["at": "guard", "kind": "slow", "ms": 180_000])])
        XCTAssertEqual(run.result, .fail)
        XCTAssertEqual(run.outcome?.state, "needs_review")
        XCTAssertEqual(run.outcome?.review?.queue, "regaff")
        XCTAssertEqual(run.outcome?.review?.escalated, true)
        XCTAssertNil(step(run, "mapper"), "nothing runs past the budget")
        let r4 = try XCTUnwrap(run.rules.first { $0.id == "I7" })
        XCTAssertFalse(r4.ok)
        XCTAssertTrue(r4.message.contains("2-minute budget"), r4.message)
        XCTAssertTrue(run.rules.filter { $0.id != "I7" }.allSatisfy(\.ok))
    }

    func testRegisterMissAHiddenReviewerRoutesToTheRootNeverDropped() throws {
        let run = try r01([.object(["kind": "register_miss", "file": "reviewers", "id": "rev-acme-gc-reg"])])
        XCTAssertEqual(run.result, .pass, run.line)
        XCTAssertEqual(run.outcome?.review?.queue, "regaff")
        XCTAssertEqual(run.outcome?.review?.reviewer, "rev-acme-regaff")
        // The register is whole again on the next engine: the fault was this run's only.
        XCTAssertEqual(ScenarioRunner(project: project).runAll().run("r01-go166-rule-change")?.outcome?.review?.queue, "gc-reg")
    }

    func testWriteFailsRetriedOnceWithTheSameKeyNeverWrittenTwice() throws {
        let p = try EmuMini.make { f in
            f["intake/controls.defaults.yaml"] = f["intake/controls.defaults.yaml"]!.replacingOccurrences(of: "auto_commit: false", with: "auto_commit: true")
                .replacingOccurrences(of: "invoice_usd: 25000", with: "invoice_usd: 100000")
        }
        func invoice(_ e: EmulatorEngine) -> String {
            e.call("POST", "/intake", .object(["channel": "rest", "text": "Please process this invoice.",
                                               "attachments": .array([.object(["kind": "document", "ref": "inv-1"])])]))["case_id"]!.string!
        }
        // One failure: the retry with the same key writes it, once.
        let e = EmulatorEngine(project: p)
        e.setFaults(FaultPlan([Fault(kind: .writeFails, at: "committer", times: 1)]))
        let cid = invoice(e)
        let c = e.call("POST", "/cases/\(cid)/run")
        XCTAssertEqual(c["state"]?.string, "committed", c["steps"]?.array.last?.text ?? "")
        let attempts = c["steps"]?.array.last?["output"]?["attempts"]?.array ?? []
        XCTAssertEqual(attempts.map { $0["ok"]?.bool }, [false, true])
        XCTAssertEqual(Set(attempts.compactMap { $0["key"]?.string }).count, 1, "the same idempotency key")
        XCTAssertEqual(e.outboxRecords.count, 1)
        // Running the same case again never writes it twice.
        _ = e.call("POST", "/cases/\(cid)/run")
        XCTAssertEqual(e.outboxRecords.count, 1)
        // Two failures: nothing written, a person is told.
        let e2 = EmulatorEngine(project: p)
        e2.setFaults(FaultPlan([Fault(kind: .writeFails, at: "committer", times: 2)]))
        let c2 = e2.call("POST", "/cases/\(invoice(e2))/run")
        XCTAssertNotEqual(c2["state"]?.string, "committed")
        XCTAssertEqual(c2["review"]?["escalated"]?.bool, true)
        XCTAssertEqual(c2["review"]?["queue"]?.string, "regaff")
        XCTAssertEqual(e2.outboxRecords.count, 0)
    }

    // MARK: Faults stay run-only

    func testFaultSlotsNeverReachSavedStateAndCannotBeSetOverHTTP() throws {
        let dir = NSTemporaryDirectory() + "fault-state-\(UUID().uuidString)"
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let e = EmulatorEngine(project: project, stateDir: dir)
        e.setFaults(FaultPlan([Fault(kind: .timeout, at: "matcher", afterS: 30)]))
        let r = e.handle(method: "PUT", path: "/emulator/slots/matcher", body: .object(["kind": "fault", "fault": "timeout"]))
        XCTAssertEqual(r.status, 400)
        _ = e.call("POST", "/emulator/seed")
        let saved = try JSONValue(data: Data(contentsOf: URL(fileURLWithPath: dir + "/state.json")))
        XCTAssertFalse(saved["slots"]?.object.values.contains { $0["kind"]?.string == "fault" } ?? false, "no fault slot in the saved state")
        XCTAssertFalse(saved.text.contains("\"faults\""), "no fault plan in the saved state")
        XCTAssertNil(EmulatorEngine(project: project, stateDir: dir).faults, "a reloaded engine has no faults")
        XCTAssertEqual(Slot(kind: .fault).problems(dataClasses: []), ["a fault slot needs its fault"])
    }

    func testFaultsAreParsedStrictlyAndNeverRunInRealMode() throws {
        XCTAssertThrowsError(try Fault.from(.object(["at": "matcher", "kind": "gremlins"])))
        XCTAssertThrowsError(try Fault.from(.object(["kind": "timeout"])), "a model fault needs at")
        XCTAssertThrowsError(try Fault.from(.object(["kind": "register_miss"])), "a register miss needs the id")
        XCTAssertEqual(Fault.Kind.allCases.count, 11, "Trials T6a adds wrong_answer, poisoned_document, person_away")
        let bad = try r01([.object(["at": "matcher", "kind": "gremlins"])])
        XCTAssertEqual(bad.result, .fail)
        XCTAssertTrue(bad.line.contains("fault kind gremlins is not one of"), bad.line)
        var s = try XCTUnwrap(ScenarioCodec.load(project).scenarios.first { $0.id == "r01-matcher-times-out" })
        s.modes = nil
        XCTAssertEqual(ScenarioRunner(project: project, mode: .real).run(s).result, .skipped("no slots for real mode: give trials/slots.yaml or --slots FILE"))
    }
}

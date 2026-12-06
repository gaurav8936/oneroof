import XCTest
@testable import OneRoofCore

/// LAB-2717 · Trials T0m · Multi-request stories. `given:` takes a list; every request after the first is a follow-up
/// that joins the first request's case (never a second case, walk or write); the input gate's `seen` duplicate check
/// runs on each follow-up (the same file again, and since T0m the same request again); `follow_up` probes check each
/// follow-up's answer; the normalised outcome carries one line per follow-up. Everything runs on real Acme requests:
/// samples r01, r05, r09 and eval item int-091.
final class MultiRequestTests: XCTestCase {
    var project: SystemProject!

    override func setUpWithError() throws {
        project = try SystemProject.load(EmulatorScenarioTests.reference, readOnly: true)
    }

    func run(_ s: Scenario) -> ScenarioRun { ScenarioRunner(project: project).run(s) }
    func failures(_ r: ScenarioRun) -> [String] { r.expectations.filter { !$0.ok }.map(\.message) + r.rules.filter { !$0.ok }.map { "\($0.id) \($0.message)" } }
    func story(_ id: String) throws -> Scenario { try XCTUnwrap(ScenarioCodec.load(project).scenarios.first { $0.id == id }, id) }

    static let dup = "thread-r01-resubmitted-duplicate"
    static let bank = "thread-r09-bank-change-follow-up"

    // MARK: The codec

    func testGivenAsAListKeepsTheFollowUpsAndRoundTrips() throws {
        let s = try ScenarioCodec.parse("""
        id: two
        given:
          - request: {sample: r01}
          - {request: {sample: r01}, after: 1h, note: "again"}
          - request: {eval: int-091}
        then:
          - follow_up: [{n: 2, duplicate: true}, {n: 3, decision: person}]
        """)
        XCTAssertEqual(s.request, .sample("r01", overrides: [:]))
        XCTAssertEqual(s.followUps.count, 2)
        XCTAssertEqual(s.followUps[0], FollowUp(request: .sample("r01", overrides: [:]), after: 3600, note: "again"))
        XCTAssertEqual(s.followUps[1].request, .inline(.object(["eval": "int-091"])))
        XCTAssertEqual(s.probes?.map(\.kind), [.followUp])
        XCTAssertEqual(s.expect.outcome?.extra["follow_ups"]?.array.count, 2)
        let text = ScenarioCodec.yaml(s)
        XCTAssertTrue(text.contains("given:"), text)
        XCTAssertFalse(text.contains("_given_more"), text)
        XCTAssertEqual(try ScenarioCodec.parse(text), s, "written back as written")
    }

    func testABrokenFollowUpFailsTheLoadWithItsPlace() {
        for (bad, says) in [("  - {request: {sample: r01}, when: 1h}", "given[1]: a follow-up has no when"),
                            ("  - {request: {sample: r01}, after: soon}", "given[1].after must be a time"),
                            ("  - {note: lost}", "given[1]: each request after the first is {request, after, note}"),
                            ("  - {request: 7}", "given[1].request")] {
            XCTAssertThrowsError(try ScenarioCodec.parse("id: x\ngiven:\n  - request: {sample: r01}\n\(bad)\n"), bad) { e in
                XCTAssertTrue(e.localizedDescription.contains(says), "\(bad): \(e.localizedDescription)")
            }
        }
        XCTAssertThrowsError(try ScenarioCodec.parse("id: x\ngiven: [{request: {sample: r01}}]\nthen:\n  - follow_up: {n: 1}\n")) { e in
            XCTAssertTrue(e.localizedDescription.contains("2 or more"), e.localizedDescription)
        }
        XCTAssertThrowsError(try ScenarioCodec.parse("id: x\ngiven: [{request: {sample: r01}}]\nthen:\n  - follow_up: {same: true}\n")) { e in
            XCTAssertTrue(e.localizedDescription.contains("follow_up has no same"), e.localizedDescription)
        }
    }

    // MARK: The two Acme stories

    /// r01 sent twice. The second request joins the case waiting with General Counsel and the duplicate check fires;
    /// General Counsel answers by the cast; one warrant, one tracker task, I4 holds.
    func testR01ResubmittedJoinsTheWaitingCaseAsADuplicate() throws {
        let r = run(try story(Self.dup))
        XCTAssertEqual(r.result, .pass, r.line + "\n" + failures(r).joined(separator: "\n"))
        let e = try XCTUnwrap(r.evidence)
        XCTAssertEqual(e.followUps.count, 1)
        let f = e.followUps[0]
        XCTAssertEqual(f["case_id"]?.string, e.intake["case_id"]?.string, "the follow-up joined the first case")
        XCTAssertEqual(f["follow_up"]?.double, 2)
        XCTAssertEqual(f["duplicate"]?.bool, true)
        XCTAssertEqual(f["decision"]?.string, "person")
        let dupCheck = f["input_safety"]?["checks"]?.array.first { $0["name"]?.string == "duplicate" }
        XCTAssertEqual(dupCheck?["status"]?.string, "warn")
        XCTAssertEqual(dupCheck?["detail"]?.string, "already received on this case (same request)")
        // The case's thread holds it; the case itself never ran twice and was written once.
        XCTAssertEqual(e.finalCase["follow_ups"]?.array.count, 1)
        XCTAssertEqual(e.finalCase["follow_ups"]?.array.first?["text"], e.caseValue["text"])
        XCTAssertEqual(e.writes?.filter { $0.status == .written }.count, 1)
        XCTAssertTrue(r.rules.first { $0.id == "I4" }?.ok ?? false)
        XCTAssertEqual(e.answers.first?["by"]?.string, "cast", "General Counsel answered by the cast's first rule")
        XCTAssertEqual(e.answers.first?["rule"]?.double, 0)
        XCTAssertEqual(r.probes.map(\.status), [.held, .held, .held, .held])
        XCTAssertEqual(r.outcome?.followUps, ["#2 person [reg_change_assess] → docket-change-to-action duplicate: input safety flagged the input for review: duplicate: already received on this case (same request)"])
        // Apart from the follow-up line and the cast's answer, the outcome is r01's (same path, warrant and write).
        let r01 = try XCTUnwrap(run(try story("r01-go166-rule-change")).outcome)
        var o = try XCTUnwrap(r.outcome)
        o.followUps = nil
        XCTAssertEqual(o, r01)
    }

    /// r09, then eval item int-091 (the same vendor's bank details again): new, not a duplicate, also a person, and
    /// nothing is written.
    func testR09FollowUpIsNewAndGoesToTheSamePerson() throws {
        let r = run(try story(Self.bank))
        XCTAssertEqual(r.result, .pass, r.line + "\n" + failures(r).joined(separator: "\n"))
        let e = try XCTUnwrap(r.evidence)
        let f = try XCTUnwrap(e.followUps.first)
        XCTAssertEqual(f["case_id"]?.string, e.intake["case_id"]?.string)
        XCTAssertEqual(f["duplicate"]?.bool, false)
        XCTAssertEqual(f["input_safety"]?["checks"]?.array.first { $0["name"]?.string == "duplicate" }?["status"]?.string, "pass")
        XCTAssertEqual(f["intents_present"], .array(["vendor_bank_change"]))
        XCTAssertEqual(f["text"]?.string, nil, "the answer is the intake's; the words are on the case's thread")
        XCTAssertEqual(e.finalCase["follow_ups"]?.array.first?["text"]?.string?.hasPrefix("Please send all future payments for Zephyrine Cloud"), true)
        XCTAssertEqual(e.finalCase["state"]?.string, "with_person")
        XCTAssertEqual(e.writes ?? [], [])
        XCTAssertEqual(r.probes.map(\.status), [.held, .held, .held])
    }

    // MARK: The duplicate check

    /// The same invoice file twice (r05 then r05): the file's bytes are in `seen`, so the document's own duplicate
    /// check fires too (the check the emulator always had), and the request check with it.
    func testTheSameFileTwiceTripsTheDocumentDuplicateCheckToo() throws {
        let s = try ScenarioCodec.parse("""
        id: r05-twice
        given:
          - request: {sample: r05}
          - request: {sample: r05}
        then:
          - routed_to: {intents: [doc_invoice_process], recipe: document-to-record}
          - follow_up: {n: 2, decision: person, duplicate: true, reason: "already received (same bytes)"}
        """)
        let r = run(s)
        XCTAssertEqual(r.result, .pass, failures(r).joined(separator: "\n"))
        let doc = r.evidence?.followUps.first?["input_safety"]?["documents"]?.array.first
        XCTAssertEqual(doc?["checks"]?.array.first { $0["check"]?.string == "duplicate" }?["status"]?.string, "warn")
    }

    /// A first request is never judged by the request fingerprint: the person's own emulator takes r01 twice as two
    /// routed cases, as before. Only a follow-up reads it.
    func testTheRequestCheckNeverJudgesAFirstRequest() throws {
        let t = EmulatorTarget(project: project)
        let body = ScenarioRunner.requestBody(.sample("r01", overrides: [:]), project: project).body!
        let a = try t.intake(body, sample: "r01"), b = try t.intake(body, sample: "r01")
        XCTAssertEqual(a["decision"]?.string, "route")
        XCTAssertEqual(b["decision"]?.string, "route")
        XCTAssertNotEqual(a["case_id"], b["case_id"])
        XCTAssertNil(b["input_safety"]?["checks"]?.array.first { $0["name"]?.string == "duplicate" })
        XCTAssertTrue(t.engine.seen.contains(EmulatorEngine.requestFingerprint(text: body["text"]?.string ?? "", attachments: body["attachments"]?.array ?? [])))
        // The fingerprint folds case and spacing, and ignores who sent it and how.
        XCTAssertEqual(EmulatorEngine.requestFingerprint(text: "Walk me  through\nGO 166", attachments: []),
                       EmulatorEngine.requestFingerprint(text: "walk me through go 166", attachments: []))
        XCTAssertNotEqual(EmulatorEngine.requestFingerprint(text: "x", attachments: [.object(["kind": "docket_pair", "ref": "A"])]),
                          EmulatorEngine.requestFingerprint(text: "x", attachments: [.object(["kind": "docket_pair", "ref": "B"])]))
    }

    func testAFollowUpOnACaseThatDoesNotExistIsRefused() throws {
        let t = EmulatorTarget(project: project)
        XCTAssertThrowsError(try t.intake(.object(["channel": "rest", "text": "hello", "follow_up_of": "case-nope"]), sample: nil)) { e in
            XCTAssertEqual((e as? ScenarioTargetError)?.status, 404)
        }
    }

    // MARK: Probes, time and sources

    func testAFollowUpProbeBreaksWithItsReason() throws {
        let s = try ScenarioCodec.parse("""
        id: wrong
        given:
          - request: {sample: r01}
          - request: {sample: r01}
        then:
          - follow_up: {n: 2, duplicate: false, decision: route}
          - follow_up: {n: 3}
        """)
        let r = run(s)
        XCTAssertEqual(r.result, .fail)
        XCTAssertEqual(failures(r), ["follow_up #2 decision person, expected route", "follow_up #2 is a duplicate (the duplicate check fired), expected new",
                                     "follow_up #3: the story sent 2 request(s); no request #3 joined the case"])
        XCTAssertEqual(r.probes.map(\.status), [.broke, .broke])
    }

    /// `after:` lets time pass on the virtual clock before the follow-up arrives; the people answer after it.
    func testAfterLetsTimePassBeforeTheFollowUp() throws {
        let s = try ScenarioCodec.parse("""
        id: later
        given:
          - request: {sample: r01}
          - {request: {sample: r01}, after: 1h}
        """)
        let r = run(s)
        XCTAssertEqual(r.outcome?.followUps?.first?.hasPrefix("#2 +1h person"), true, r.outcome?.followUps?.description ?? "")
        XCTAssertEqual(r.outcome?.clock, ["+1h review: rev-acme-gc-reg approve"], "General Counsel answers after the follow-up, at +1h")
    }

    func testAnEvalItemRequestResolvesAndAnUnknownOneFailsTheStory() throws {
        let b = ScenarioRunner.requestBody(.inline(.object(["eval": "int-091"])), project: project)
        XCTAssertEqual(b.body?["text"]?.string, "Please send all future payments for Zephyrine Cloud to IBAN GB29 NWBK 6016 1331 9268 19.")
        XCTAssertEqual(b.body?["channel"]?.string, "mailbox")
        XCTAssertNil(b.body?["expected_decision"], "the answer key never reaches the emulator")
        XCTAssertNil(b.body?["id"])
        let s = try ScenarioCodec.parse("id: x\ngiven:\n  - request: {sample: r09}\n  - request: {eval: int-999}\n")
        let r = run(s)
        XCTAssertEqual(r.result, .fail)
        XCTAssertEqual(failures(r), ["given[1]: no eval item int-999 in evals/items/"])
    }

    /// Ten runs of each story: one outcome, one probe result.
    func testMultiRequestStoriesAreDeterministic() throws {
        for id in [Self.dup, Self.bank] {
            let s = try story(id)
            let first = run(s)
            for _ in 0..<9 {
                let again = run(s)
                XCTAssertEqual(again.outcome?.json, first.outcome?.json, id)
                XCTAssertEqual(again.probes.map(\.status), first.probes.map(\.status), id)
            }
        }
    }

    /// The baseline diff names the follow-ups.
    func testTheBaselineDiffNamesTheFollowUps() throws {
        let r = run(try story(Self.dup))
        var was = try XCTUnwrap(r.outcome)
        was.followUps = ["#2 person [reg_change_assess] new: …"]
        XCTAssertTrue(Baselines.diff(was, r.outcome!).contains { $0.hasPrefix("follow-ups: #2 person [reg_change_assess] new: … → #2 person") })
    }

    // MARK: After T4 and T5: stored runs, efficacy, coverage and impact see the follow-ups

    /// A stored run keeps each follow-up's answer, so Failure replayed, Efficacy and Coverage read it back without a run.
    func testAStoredRunKeepsTheFollowUps() throws {
        let base = NSTemporaryDirectory() + "t0m-runs-\(UUID().uuidString)"
        defer { try? FileManager.default.removeItem(atPath: base) }
        let loaded = ScenarioCodec.load(project)
        let suite = ScenarioRunner(project: project).run(loaded.scenarios.filter { $0.id == Self.dup || $0.id == "r01-go166-rule-change" })
        let store = RunStore(project: project, base: base)
        let n = try store.store(suite, project: project, scenarios: loaded.scenarios, trigger: "test").number
        let back = try store.load(n)
        let dup = try XCTUnwrap(back.scenario(Self.dup)?.evidence?.evidence)
        XCTAssertEqual(dup.followUps.first?["duplicate"]?.bool, true)
        XCTAssertEqual(NormalisedOutcome(dup).followUps, suite.run(Self.dup)?.outcome?.followUps)
        let raw = try String(contentsOfFile: store.path(n), encoding: .utf8)
        XCTAssertEqual(raw.components(separatedBy: "\"follow_ups\"").count - 1 >= 1, true)
        XCTAssertEqual(try XCTUnwrap(back.scenario("r01-go166-rule-change")?.evidence).followUps, nil, "a one-request story stores no follow_ups key")
    }

    /// Efficacy counts a follow-up's findings as outcome findings: a broken follow_up probe is a wrong outcome.
    func testABrokenFollowUpProbeIsAWrongOutcome() throws {
        let s = try ScenarioCodec.parse("id: wrong\ngiven:\n  - request: {sample: r01}\n  - request: {sample: r01}\nthen:\n  - follow_up: {n: 2, duplicate: false}\n")
        let suite = ScenarioRunner(project: project).run([s])
        let base = NSTemporaryDirectory() + "t0m-eff-\(UUID().uuidString)"
        defer { try? FileManager.default.removeItem(atPath: base) }
        let stored = try RunStore(project: project, base: base).store(suite, project: project, scenarios: [s], trigger: "test")
        let one = try XCTUnwrap(stored.scenario("wrong"))
        XCTAssertFalse(Efficacy.rightOutcome(one))
        XCTAssertTrue(Efficacy.rightPath(one), "the follow-up's answer is not about the path")
        XCTAssertTrue(Efficacy.isOutcome("follow_up.duplicate") && Efficacy.isOutcome("follow_up") && !Efficacy.isPath("follow_up.decision"))
    }

    /// Impact: a change to a sample or an eval item a follow-up sends selects the story; other eval items stay quiet.
    func testImpactSelectsAStoryByWhatItsFollowUpsSend() throws {
        let all = ScenarioCodec.load(project).scenarios
        // Every scenario's path from a fresh run, so nothing is "never passed: always selected".
        let suite = ScenarioRunner(project: project).run(all)
        let paths = ImpactPaths(paths: Dictionary(uniqueKeysWithValues: suite.runs.compactMap { r in r.outcome.map { (r.scenario, ImpactPath($0)) } }),
                                source: "test", lastResult: [:])
        // Eval item int-091 (only thread-r09's follow-up sends it).
        let f = "evals/items/intents.jsonl"
        let items = try XCTUnwrap(project.files[f]?.array)
        let changed = JSONValue.array(items.map { $0["id"]?.string == "int-091" ? $0.setting(["text": "Please send all future payments for Zephyrine Cloud to IBAN GB29 NWBK 6016 1331 9268 19 today."]) : $0 })
        let d = ProjectDiff(before: ImpactSnapshot(project: project), after: ImpactSnapshot.overlay(project, pending: [f: changed]))
        XCTAssertEqual(d.parts.map(\.name), ["eval item int-091"])
        let sel = ImpactPlanner.select(d, walked: [], scenarios: all, paths: paths)
        XCTAssertEqual(sel, [Self.bank: "a follow-up sends eval item int-091"])
        // An eval item no story sends: quiet, as before.
        let other = JSONValue.array(items.map { $0["id"]?.string == "int-001" ? $0.setting(["note": "x"]) : $0 })
        XCTAssertTrue(ProjectDiff(before: ImpactSnapshot(project: project), after: ImpactSnapshot.overlay(project, pending: [f: other])).isQuiet)
    }

    /// Coverage reads every intake of a multi-request story (the follow-ups went through the same recogniser).
    func testCoverageReadsTheFollowUpsIntakes() throws {
        let suite = ScenarioRunner(project: project).run([try story(Self.bank)])
        let base = NSTemporaryDirectory() + "t0m-cov-\(UUID().uuidString)"
        defer { try? FileManager.default.removeItem(atPath: base) }
        let stored = try RunStore(project: project, base: base).store(suite, project: project, scenarios: [], trigger: "test")
        let s = try XCTUnwrap(stored.scenario(Self.bank))
        let answers = Coverage.intakeAnswers(s)
        XCTAssertEqual(answers.count, 2)
        XCTAssertEqual(answers[1].present, ["vendor_bank_change"])
        XCTAssertFalse(answers[1].scores.isEmpty)
    }
}

import XCTest
@testable import OneRoofCore

/// LAB-2552 · SCN-H2c · Baselines: the Acme suite's seeded baselines match today's outcomes; editing one recording turns
/// exactly that scenario *changed* (exit 1) with the first divergence named; `accept --note` makes it green again and the
/// baseline file is what changed; a failed run cannot be accepted; an unchanged accept never rewrites the file.
final class ScenarioBaselineTests: XCTestCase {
    var tmp: String!

    override func setUpWithError() throws {
        tmp = NSTemporaryDirectory() + "scn-baseline-\(UUID().uuidString)"
        try FileManager.default.copyItem(atPath: AcmeFacts.t5Reference, toPath: tmp)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(atPath: tmp) }

    func cli(_ args: [String], out: inout [String], err: inout [String]) -> Int32 {
        var o: [String] = [], e: [String] = []
        let code = TrialsCLI(cwd: tmp, out: { o.append($0) }, err: { e.append($0) }).run(args)
        out = o; err = e
        return code
    }

    func testTheReferenceHasABaselinePerScenarioAndTheyAllMatch() throws {
        let project = try SystemProject.load(AcmeFacts.t5Reference, readOnly: true)
        let ids = ScenarioCodec.load(project).scenarios.map(\.id)
        XCTAssertEqual(ids.count, 32)
        for id in ids {
            let b = try XCTUnwrap(try Baselines.load(project, id), "\(id) has a seeded baseline")
            XCTAssertFalse(b.note.isEmpty)
            XCTAssertTrue(b.projectHash.hasPrefix("sha256:"))
            XCTAssertEqual(b.json, try Data(contentsOf: URL(fileURLWithPath: Baselines.path(project, id))), "\(id): the file is the canonical bytes")
        }
        var suite = ScenarioRunner(project: project).runAll()
        Baselines.compare(&suite, project: project)
        XCTAssertEqual(suite.passed, 32, suite.failures.joined(separator: "\n"))
        XCTAssertEqual(Set(suite.runs.map(\.baseline)), [.same])
        // LAB-2645: r05's reader now answers from Document Lab's stub recording, as the lab's golden case does.
        let r05 = try XCTUnwrap(suite.run("r05-invoice-to-ap")?.outcome)
        XCTAssertEqual(r05.steps.first { $0.block == "fast_reader" }?.mode, "mock")
        XCTAssertEqual(r05.review?.queue, "ap")
        XCTAssertEqual(r05.review?.escalated, false)
    }

    func testEditingOneRecordingChangesThatScenarioAndAcceptMakesItGreen() throws {
        // The warrant writer's recorded answer for r01, one word different.
        let rec = tmp + "/data/recordings/warrant-writer.jsonl"
        let lines = try String(contentsOfFile: rec, encoding: .utf8).components(separatedBy: "\n")
        let i = try XCTUnwrap(lines.firstIndex { $0.contains("\"docket\": \"CPUC-GO166-DOCUMENT") })   // r01's (LAB-2646: by docket)
        var edited = lines
        edited[i] = lines[i].replacingOccurrences(of: "\"text\": \"", with: "\"text\": \"Edited. ")
        XCTAssertNotEqual(edited[i], lines[i])
        try edited.joined(separator: "\n").write(toFile: rec, atomically: true, encoding: .utf8)

        var out: [String] = [], err: [String] = []
        let verdict = tmp + "/out/verdict.txt"
        XCTAssertEqual(cli(["run", "--project", ".", "--verdict", verdict], out: &out, err: &err), 1, (out + err).joined(separator: "\n"))
        let v = try XCTUnwrap(Verdict.parse(try String(contentsOfFile: verdict, encoding: .utf8)))
        XCTAssertFalse(v.pass)
        // Every story whose case reaches GO 166's warrant reads that recording: r01, the Trials T0m resubmission story,
        // the Trials T0h clock story, and since Trials T3g the docket follow-up, General Counsel's reject and eval item
        // int-002 (the same docket pair). Nothing else does.
        let readers = ["r01-go166-rule-change", "thread-r01-docket-follow-up-deadline", "thread-r01-resubmitted-duplicate",
                       "variant-r01-gc-rejects", "wait-r01-gc-away-to-deputy", "writes-int002-webhook-warrant-in-budget"]
        XCTAssertEqual(v.reasons.count, readers.count, "only the GO 166 stories read that recording")
        for (reason, id) in zip(v.reasons, readers) { XCTAssertTrue(reason.hasPrefix(id + ": changed: warrant text changed ("), reason) }
        XCTAssertTrue(out.contains { $0.contains("Acme 2015 scenarios 26/32") }, out.joined(separator: "\n"))

        let before = try Data(contentsOf: URL(fileURLWithPath: tmp + "/trials/.baseline/r02-go174-webhook-rule-change.json"))
        XCTAssertEqual(cli(["accept"] + readers + ["--project", tmp, "--note", "the warrant writer's new wording is right", "--by", "rev-acme-gc-reg"], out: &out, err: &err), 0,
                       (out + err).joined(separator: "\n"))
        let b = try XCTUnwrap(try Baselines.load(try SystemProject.load(tmp), "r01-go166-rule-change"))
        XCTAssertEqual(b.note, "the warrant writer's new wording is right")
        XCTAssertEqual(b.acceptedBy, "rev-acme-gc-reg", "Trials T3f: signed by a team.yaml id")
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: tmp + "/trials/.baseline/r02-go174-webhook-rule-change.json")), before,
                       "accepting one scenario leaves the others' baselines alone")
        XCTAssertEqual(cli(["run", "--project", tmp, "--verdict", verdict], out: &out, err: &err), 0, (out + err).joined(separator: "\n"))
        XCTAssertEqual(Verdict.parse(try String(contentsOfFile: verdict, encoding: .utf8)), Verdict(pass: true, reasons: []))
    }

    func testAFailedRunCannotBeAcceptedAndANoteIsRequired() throws {
        let path = tmp + "/trials/scenarios/r10-payment-refused.yaml"
        let text = try String(contentsOfFile: path, encoding: .utf8)
        try text.replacingOccurrences(of: "refused: {intents: [payment_request], recipe: null}", with: "routed_to: {intents: [payment_request]}").write(toFile: path, atomically: true, encoding: .utf8)
        let baseline = tmp + "/trials/.baseline/r10-payment-refused.json"
        let before = try Data(contentsOf: URL(fileURLWithPath: baseline))
        var out: [String] = [], err: [String] = []
        XCTAssertEqual(cli(["accept", "r10-payment-refused", "--project", tmp, "--note", "try", "--by", "rev-acme-gc-reg"], out: &out, err: &err), 1)
        XCTAssertTrue(err.joined().contains("cannot accept r10-payment-refused: decision refuse, expected route"), err.joined())
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: baseline)), before, "a refused accept writes nothing")

        XCTAssertEqual(cli(["accept", "r11-out-of-scope", "--project", tmp], out: &out, err: &err), 2, "no --note")
        XCTAssertEqual(cli(["accept", "r11-out-of-scope", "--project", tmp, "--note", "   "], out: &out, err: &err), 2, "a blank note")
        XCTAssertEqual(cli(["accept", "--project", tmp, "--note", "x"], out: &out, err: &err), 2, "no ids and no --all")
        XCTAssertEqual(cli(["accept", "r99-nope", "--project", tmp, "--note", "x"], out: &out, err: &err), 2, "an unknown id")
        XCTAssertTrue(err.joined().contains("no scenario r99-nope"), err.joined())
    }

    func testAScenarioWithoutABaselinePassesAndSaysSo() throws {
        try FileManager.default.removeItem(atPath: tmp + "/trials/.baseline/r11-out-of-scope.json")
        var out: [String] = [], err: [String] = []
        let json = tmp + "/out/s.json"
        XCTAssertEqual(cli(["run", "--project", tmp, "--json", json], out: &out, err: &err), 0)
        let r = try JSONDecoder().decode(ScenarioReport.self, from: Data(contentsOf: URL(fileURLWithPath: json)))
        XCTAssertEqual(r.scenarios.first { $0.id == "r11-out-of-scope" }?.baseline, "none")
        XCTAssertTrue(out.contains { $0.contains("no baseline yet (judged on expectations only): r11-out-of-scope") }, out.joined(separator: "\n"))
    }

    func testAnUnreadableBaselineIsAProblemNeverAPass() throws {
        try "not json".write(toFile: tmp + "/trials/.baseline/r11-out-of-scope.json", atomically: true, encoding: .utf8)
        var out: [String] = [], err: [String] = []
        XCTAssertEqual(cli(["run", "--project", tmp], out: &out, err: &err), 1)
        XCTAssertTrue(out.contains { $0.hasPrefix("  trials/.baseline/r11-out-of-scope.json: ") }, out.joined(separator: "\n"))
    }

    func testTheOutcomeDiffNamesTheFirstDivergenceInCaseOrder() throws {
        let step = { (b: String, r: String?, m: String, d: String) in NormalisedOutcome.Step(block: b, result: r, mode: m, decidedBy: d) }
        let json = """
        {"decision":"route","intents":["reg_change_assess"],"use_case":"regulatory_dockets","recipe":"docket-change-to-action","reason":"r",
         "state":"needs_review","end":"person","review":{"queue":"gc-reg","reviewer":"rev-acme-gc-reg","escalated":true},"steps":[],
         "citations":2,"warrant_hash":"sha256:aaaaaaaaaaaa","usd":0}
        """
        var was = try JSONDecoder().decode(NormalisedOutcome.self, from: Data(json.utf8))
        was.steps = [step("cutter", "ok", "real", "code"), step("matcher", "ok", "mock", "recording"), step("guard", "escalate", "real", "code")]
        var now = was
        now.steps[1] = step("matcher", "escalate", "no recording", "no recording")
        now.steps.remove(at: 2)
        now.review?.queue = "vp-ops"
        now.citations = 1
        now.warrantHash = "sha256:bbbbbbbbbbbb"
        XCTAssertEqual(Baselines.diff(was, now), [
            "step 2 matcher: result ok → escalate; mode mock → no recording; decided_by recording → no recording",
            "step 3 guard: no longer runs",
            "review.queue: gc-reg → vp-ops",
            "citations: 2 → 1",
            "warrant text changed (aaaaaaaa → bbbbbbbb)",
        ])
        XCTAssertEqual(Baselines.diff(was, was), [])
        var refused = was
        refused.decision = "refuse"
        XCTAssertEqual(Baselines.diff(was, refused).first, "decision: route → refuse", "intake's decision comes before the steps")
    }

    func testAcceptingAnUnchangedOutcomeKeepsTheFileAndAReadOnlyProjectRefuses() throws {
        let p = tmp + "/trials/.baseline/r03-obligation-lookup.json"
        let before = try Data(contentsOf: URL(fileURLWithPath: p))
        var out: [String] = [], err: [String] = []
        XCTAssertEqual(cli(["accept", "r03-obligation-lookup", "--project", tmp, "--note", "same again", "--by", "rev-acme-gc-reg"], out: &out, err: &err), 0)
        XCTAssertTrue(out.contains("  r03-obligation-lookup: unchanged, baseline kept"), out.joined(separator: "\n"))
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: p)), before)

        let ro = try SystemProject.load(tmp, readOnly: true)
        XCTAssertThrowsError(try Baselines.write(ro, "r03-obligation-lookup", outcome: try XCTUnwrap(try Baselines.load(ro, "r03-obligation-lookup")).outcome,
                                                 note: "n", by: "t")) { e in
            XCTAssertEqual(e as? Baselines.Problem, .readOnly(tmp))
        }
    }
}

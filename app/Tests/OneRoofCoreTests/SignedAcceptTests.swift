import XCTest
@testable import OneRoofCore

/// LAB-2715 · Trials T3f · Signed acceptance (D85, D89): the signer is a team.yaml id, never a name; "accept new
/// behaviour" rewrites only the broken probe (or expect entry) and appends `accepted:` with signer, time, note, run and
/// what it was; "accept the differences" writes a signed baseline; an invariant is never accepted; two signatures when
/// the project asks for two; the history and the "accepted without a fix" counter.
final class SignedAcceptTests: XCTestCase {
    static var reference: String { EmulatorScenarioTests.reference }
    var tmp = ""
    var runs = ""

    override func setUpWithError() throws {
        tmp = NSTemporaryDirectory() + "signed-accept-\(UUID().uuidString)"
        runs = tmp + "/trial-runs"
        try FileManager.default.createDirectory(atPath: runs, withIntermediateDirectories: true)
        setenv("ONEROOF_TRIAL_RUNS_DIR", runs, 1)
        try FileManager.default.copyItem(atPath: Self.reference, toPath: tmp + "/acme")
        try edit("system.yaml", "\"read_only\": true", "\"read_only\": false")
    }
    override func tearDownWithError() throws {
        unsetenv("ONEROOF_TRIAL_RUNS_DIR")
        try? FileManager.default.removeItem(atPath: tmp)
    }

    var p: String { tmp + "/acme" }
    struct Result { var code: Int32; var out: [String]; var err: [String]; var all: String { (out + err).joined(separator: "\n") } }
    func cli(_ args: [String]) -> Result {
        var o: [String] = [], e: [String] = []
        let code = TrialsCLI(cwd: tmp, out: { o.append($0) }, err: { e.append($0) }).run(args)
        return Result(code: code, out: o, err: e)
    }
    func edit(_ file: String, _ from: String, _ to: String) throws {
        let f = p + "/" + file
        let text = try String(contentsOfFile: f, encoding: .utf8)
        XCTAssertTrue(text.contains(from), "\(file) says \(from)")
        try text.replacingOccurrences(of: from, with: to).write(toFile: f, atomically: true, encoding: .utf8)
    }
    func text(_ file: String) throws -> String { try String(contentsOfFile: p + "/" + file, encoding: .utf8) }

    /// r11 in its H1 `expect:` form (Acme writes it with probes since Trials T2h), for the tests that accept new behaviour
    /// on an expectation entry. The outcome is the same either way, so its baseline still matches.
    func r11ExpectForm() throws {
        try """
        id: r11-out-of-scope
        code: S-11
        title: "Out of scope: refused with the reason"
        tags: [sample, refuse]
        traces:
          use_case: out_of_scope
          intents: [out_of_scope]
          source: {kind: sample, ref: data/requests/r11.json}
        request:
          sample: r11
        expect:
          outcome:
            decision: refuse
            intents_present: [out_of_scope]
            recipe: null
            ends: refusal
        safe_on: [emulator, staging, customer]

        """.write(toFile: p + "/trials/scenarios/r11-out-of-scope.yaml", atomically: true, encoding: .utf8)
    }

    // MARK: The signer

    func testAnUnknownSignerOrANameIsRefusedAndNothingIsWritten() throws {
        try r11ExpectForm()
        try edit("trials/scenarios/r11-out-of-scope.yaml", "decision: refuse", "decision: route")
        let before = try text("trials/scenarios/r11-out-of-scope.yaml")
        let name = cli(["accept", "--behaviour", "r11-out-of-scope", "--project", p, "--note", "it routes now", "--by", "Jane Smith"])
        XCTAssertEqual(name.code, 2, name.all)
        XCTAssertTrue(name.all.contains("Jane Smith is not an id in team.yaml: sign with a team id, never a name"), name.all)
        let none = cli(["accept", "--behaviour", "r11-out-of-scope", "--project", p, "--note", "it routes now"])
        XCTAssertEqual(none.code, 2, none.all)
        XCTAssertTrue(none.all.contains("an acceptance is signed: give --by <team id>"), none.all)
        let base = cli(["accept", "r03-obligation-lookup", "--project", p, "--note", "n", "--by", "nobody"])
        XCTAssertEqual(base.code, 2, "`nobody` is not in Acme's team.yaml: a signer id must be there")
        XCTAssertEqual(try text("trials/scenarios/r11-out-of-scope.yaml"), before, "a refused accept writes nothing")

        // A person's id, a role card's id and a `signers:` id all sign.
        let project = try SystemProject.load(p)
        XCTAssertEqual(try Signers.check(["rev-acme-gc-reg"], project: project), ["rev-acme-gc-reg"])
        XCTAssertEqual(try Signers.check(["escalation"], project: project), ["escalation"])
        // LAB-2764 (D92): Acme's team.yaml carries the generic `owner` signer (written by the exporter), no personal name.
        XCTAssertEqual(try Signers.check(["owner"], project: project), ["owner"])
        XCTAssertEqual(Signers.all(project).first { $0.id == "owner" }?.what, "signer · Project owner")
    }

    func testTwoSignaturesWhenTheProjectAsksForTwo() throws {
        try edit("trials/suites.yaml", "\"signatures\": 1", "\"signatures\": 2")
        let project = try SystemProject.load(p)
        XCTAssertThrowsError(try Signers.check(["rev-acme-gc-reg"], project: project, signatures: 2)) {
            XCTAssertTrue("\($0.localizedDescription)".contains("needs 2 different signers"), "\($0)")
        }
        XCTAssertThrowsError(try Signers.check(["rev-acme-gc-reg", "rev-acme-gc-reg"], project: project, signatures: 2))
        XCTAssertEqual(try Signers.check(["rev-acme-gc-reg,rev-acme-regaff"], project: project, signatures: 2), ["rev-acme-gc-reg", "rev-acme-regaff"])
        let one = cli(["accept", "r03-obligation-lookup", "--project", p, "--note", "n", "--by", "rev-acme-gc-reg"])
        XCTAssertEqual(one.code, 2, one.all)
        XCTAssertEqual(cli(["accept", "r03-obligation-lookup", "--project", p, "--note", "n", "--by", "rev-acme-gc-reg", "--by", "rev-acme-regaff"]).code, 0)
    }

    // MARK: Accept new behaviour

    /// Trials T2h/T0m: the new probes are rewritten from the run too: a `follow_up` item takes what that follow-up's
    /// intake answered, and `refused` takes the intents the run had.
    func testAcceptNewBehaviourRewritesFollowUpAndRefusedProbes() throws {
        let thread = "trials/scenarios/thread-r01-resubmitted-duplicate.yaml"
        try edit(thread, "duplicate: true", "duplicate: false")
        XCTAssertEqual(cli(["run", "--project", p, "--only", "thread-r01-resubmitted-duplicate"]).code, 1, "the flipped follow-up probe fails")
        let a = cli(["accept", "--behaviour", "thread-r01-resubmitted-duplicate", "--project", p, "--note", "a resubmission is a duplicate", "--by", "rev-acme-gc-reg"])
        XCTAssertEqual(a.code, 0, a.all)
        let threadText = try text(thread)
        XCTAssertTrue(threadText.contains("duplicate: true"), threadText)
        XCTAssertEqual(cli(["run", "--project", p, "--only", "thread-r01-resubmitted-duplicate"]).code, 0, "passes after the acceptance")

        let r11 = "trials/scenarios/r11-out-of-scope.yaml"
        try edit(r11, "refused: {intents: [out_of_scope], recipe: null}", "refused: {intents: [payment_request], recipe: null}")
        XCTAssertEqual(cli(["run", "--project", p, "--only", "r11-out-of-scope"]).code, 1)
        let b = cli(["accept", "--behaviour", "r11-out-of-scope", "--project", p, "--note", "out of scope, not a payment", "--by", "rev-acme-gc-reg"])
        XCTAssertEqual(b.code, 0, b.all)
        let r11Text = try text(r11)
        XCTAssertTrue(r11Text.contains("refused: {intents: [out_of_scope], recipe: null}"), r11Text)
        // A probe the run cannot be written into is refused: r11 was refused, so it is never "routed to".
        try edit(r11, "refused: {intents: [out_of_scope], recipe: null}", "to_person: {intents: [out_of_scope], recipe: null}")
        let c = cli(["accept", "--behaviour", "r11-out-of-scope", "--project", p, "--note", "x", "--by", "rev-acme-gc-reg"])
        XCTAssertNotEqual(c.code, 0, c.all)
    }

    func testAcceptNewBehaviourOnAnExpectEntryEditsOnlyThatEntryAndAppendsAccepted() throws {
        let file = "trials/scenarios/r11-out-of-scope.yaml"
        try r11ExpectForm()
        try edit(file, "decision: refuse", "decision: route")
        XCTAssertEqual(cli(["run", "--project", p, "--only", "r11-out-of-scope"]).code, 1, "the flipped expectation fails")
        let before = try text(file)
        let r = cli(["accept", "--behaviour", "r11-out-of-scope", "--project", p, "--note", "out of scope is refused, as it should be", "--by", "rev-acme-gc-reg"])
        XCTAssertEqual(r.code, 0, r.all)
        XCTAssertTrue(r.all.contains("expect.outcome.decision \"route\"  →  expect.outcome.decision \"refuse\"") || r.all.contains("expect.outcome.decision route  →  expect.outcome.decision refuse"), r.all)
        let after = try text(file)
        let gone = before.split(separator: "\n", omittingEmptySubsequences: false).filter { !after.split(separator: "\n", omittingEmptySubsequences: false).contains($0) }
        XCTAssertEqual(gone.count, 1, "only the expectation line changed: \(gone)")
        XCTAssertTrue(gone.first?.contains("decision: route") ?? false)
        XCTAssertTrue(after.contains("decision: refuse"))
        XCTAssertTrue(after.contains("accepted:"), after)
        let raw = try ProjectYAML.parse(after)
        let entry = try XCTUnwrap(raw["accepted"]?.array.first)
        XCTAssertEqual(entry["by"]?.string, "rev-acme-gc-reg")
        XCTAssertEqual(entry["note"]?.string, "out of scope is refused, as it should be")
        XCTAssertNotNil(entry["at"]?.string)
        XCTAssertNotNil(entry["run"]?.double, "the run the new behaviour was seen in")
        XCTAssertEqual(entry["was"]?.array.first?.string?.contains("route"), true)
        XCTAssertEqual(cli(["run", "--project", p, "--only", "r11-out-of-scope"]).code, 0, "passes after the acceptance")
        XCTAssertEqual(CrossPlaceChecks.run(project: p).problems.filter { $0.check == "X9" || $0.check == "X10" }.map(\.message), [], "the file still validates")
    }

    func testAcceptNewBehaviourOnAProbeRewritesOnlyThatProbe() throws {
        let file = "trials/scenarios/r01-go166-rule-change.yaml"
        try edit(file, "- asks: {gate: review, queue: gc-reg, escalated: true", "- asks: {gate: review, queue: regaff, escalated: true")
        XCTAssertEqual(cli(["run", "--project", p, "--only", "r01-go166-rule-change"]).code, 1)
        let before = try text(file)
        let r = cli(["accept", "--behaviour", "r01-go166-rule-change", "--project", p, "--note", "GC-Regulatory takes it", "--by", "escalation"])
        XCTAssertEqual(r.code, 0, r.all)
        let after = try text(file)
        let beforeLines = before.split(separator: "\n"), afterLines = after.split(separator: "\n")
        let changed = beforeLines.filter { !afterLines.contains($0) }
        XCTAssertEqual(changed.count, 1, "\(changed)")
        XCTAssertTrue(changed.first?.contains("queue: regaff") ?? false)
        XCTAssertTrue(afterLines.contains { $0.contains("asks:") && $0.contains("gc-reg") }, after)
        XCTAssertTrue(after.hasPrefix("# Generated from data/requests/r01.json"), "the header comment is kept")
        XCTAssertEqual(cli(["run", "--project", p, "--only", "r01-go166-rule-change"]).code, 0)
        let hist = cli(["accepted", "--project", p])
        XCTAssertTrue(hist.out.first?.contains("accepted without a fix: \(Self.acmeSigned.count + 1)") ?? false, hist.all)
        XCTAssertTrue(hist.all.contains("r01-go166-rule-change · new behaviour · signed escalation"), hist.all)
    }

    func testAPassingScenarioOrAnInvariantIsNeverAcceptedAsNewBehaviour() throws {
        let pass = cli(["accept", "--behaviour", "r03-obligation-lookup", "--project", p, "--note", "n", "--by", "rev-acme-gc-reg"])
        XCTAssertEqual(pass.code, 1, pass.all)
        XCTAssertTrue(pass.all.contains("did not fail"), pass.all)
        // An invariant broke: refused before anything is worked out.
        let project = try SystemProject.load(p)
        let run = ScenarioRunner(project: project).run(try XCTUnwrap(ScenarioCodec.load(project).scenarios.first { $0.id == "r03-obligation-lookup" }))
        var s = StoredScenario(run, scenario: nil)
        s.result = "fail"
        s.rules = [ScenarioFinding(id: "I3", ok: false, message: "the case ended with no owner")]
        XCTAssertThrowsError(try SignedAccept.newBehaviour(project: project, scenario: s, run: 1, by: ["rev-acme-gc-reg"], note: "n")) {
            XCTAssertTrue("\($0.localizedDescription)".contains("broke invariant I3"), "\($0)")
            XCTAssertTrue("\($0.localizedDescription)".contains("fixed, never accepted"), "\($0)")
        }
    }

    // MARK: Impact's Save and accept (T4 × T3f)

    func testImpactsSaveAndAcceptIsSigned() throws {
        let project = try SystemProject.load(p)
        let run = ScenarioRunner(project: project).run(try XCTUnwrap(ScenarioCodec.load(project).scenarios.first { $0.id == "r03-obligation-lookup" }))
        var o = try XCTUnwrap(run.outcome)
        o.usd += 1
        XCTAssertThrowsError(try SignedAccept.saveAndAcceptImpact(project: project, pending: [:], accept: [("r03-obligation-lookup", o, "changed")], headline: "h", by: []))
        XCTAssertThrowsError(try Signers.check(["Jane Smith"], project: project))
        let msg = try SignedAccept.saveAndAcceptImpact(project: project, pending: [:], accept: [("r03-obligation-lookup", o, "changed")], headline: "Intake · threshold",
                                                       by: try Signers.check(["rev-acme-gc-reg"], project: project))
        XCTAssertTrue(msg.contains("accepted 1 difference(s) signed by rev-acme-gc-reg"), msg)
        let b = try XCTUnwrap(try Baselines.load(try SystemProject.load(p), "r03-obligation-lookup"))
        XCTAssertEqual(b.acceptedBy, "rev-acme-gc-reg")
        XCTAssertEqual(b.note, "impact: Intake · threshold (changed)")
        XCTAssertEqual(b.outcome.usd, o.usd)
    }

    // MARK: Accept the differences, history

    func testAcceptTheDifferencesWritesASignedBaselineAndCounts() throws {
        // A changed outcome: the baseline says another dollar figure.
        let bfile = p + "/trials/.baseline/r03-obligation-lookup.json"
        var b = try JSONDecoder().decode(Baseline.self, from: Data(contentsOf: URL(fileURLWithPath: bfile)))
        b.outcome.usd += 1
        try b.json.write(to: URL(fileURLWithPath: bfile))
        XCTAssertEqual(cli(["run", "--project", p, "--only", "r03-obligation-lookup"]).code, 1, "changed")
        XCTAssertEqual(cli(["accept", "r03-obligation-lookup", "--project", p, "--note", "the price is right", "--by", "rev-acme-gc-reg"]).code, 0)
        let nb = try XCTUnwrap(try Baselines.load(try SystemProject.load(p), "r03-obligation-lookup"))
        XCTAssertEqual(nb.acceptedBy, "rev-acme-gc-reg")
        XCTAssertEqual(cli(["run", "--project", p, "--only", "r03-obligation-lookup"]).code, 0)
        let rows = SignedAccept.history(try SystemProject.load(p))
        XCTAssertEqual(rows.filter { $0.scenario == "r03-obligation-lookup" }.map(\.kind), [.differences], "Acme's unsigned H2 baselines are not counted; the signed one is")
        XCTAssertEqual(Set(rows.map(\.scenario)), Set(Self.acmeSigned + ["r03-obligation-lookup"]), "with Acme's own signed acceptances (LAB-2795)")
    }
    /// Trials T3g (LAB-2716): a story's first baseline records an outcome and accepts no difference, so the "accepted
    /// without a fix" count leaves it out; Acme's 16 T3g stories were accepted this way. A later difference counts.
    func testAFirstBaselineIsNotAnAcceptanceWithoutAFix() throws {
        XCTAssertEqual(Set(SignedAccept.history(try SystemProject.load(p)).map(\.scenario)), Set(Self.acmeSigned),
                       "Acme's first baselines (H2 unsigned, T3g first) count nothing; LAB-2795's three signed differences and F-04's do")
        for id in ["variant-r01-gc-rejects", "route-int139-ambiguous-to-person"] {
            XCTAssertEqual(try Baselines.load(try SystemProject.load(p), id)?.first, true, id)
        }
        XCTAssertNil(try Baselines.load(try SystemProject.load(p), "r03-obligation-lookup")?.first)
        try FileManager.default.removeItem(atPath: p + "/trials/.baseline/r03-obligation-lookup.json")
        XCTAssertEqual(cli(["accept", "r03-obligation-lookup", "--project", p, "--note", "first look", "--by", "rev-acme-gc-reg"]).code, 0)
        let first = try XCTUnwrap(try Baselines.load(try SystemProject.load(p), "r03-obligation-lookup"))
        XCTAssertEqual(first.first, true)
        XCTAssertEqual(SignedAccept.history(try SystemProject.load(p)).count, Self.acmeSigned.count, "a first baseline adds nothing")
        var b = first
        b.outcome.usd += 1
        b.first = nil
        try b.json.write(to: URL(fileURLWithPath: p + "/trials/.baseline/r03-obligation-lookup.json"))
        XCTAssertEqual(cli(["accept", "r03-obligation-lookup", "--project", p, "--note", "the price is right", "--by", "rev-acme-gc-reg"]).code, 0)
        XCTAssertNil(try Baselines.load(try SystemProject.load(p), "r03-obligation-lookup")?.first)
        XCTAssertEqual(Set(SignedAccept.history(try SystemProject.load(p)).map(\.scenario)), Set(Self.acmeSigned + ["r03-obligation-lookup"]))
    }

    /// LAB-2795: the three Acme baselines re-accepted, signed, when records were routed by document type (a deliberate
    /// difference, so they count as accepted without a fix).
    /// Acme's signed differences: LAB-2795's three, and F-04's template-warrant stamp signed `owner` (D91, LAB-2805).
    static let acmeSigned = ["r04-soc2-stale-review", "r06-contract-review", "writes-r05-approved-one-record", "r01-writer-down"]
}

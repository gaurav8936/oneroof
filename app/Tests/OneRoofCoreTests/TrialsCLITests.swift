import XCTest
@testable import OneRoofCore

/// LAB-2550 / LAB-2551 · SCN-H2a, SCN-H2b · `oneroof-trials` (`roof trials`, and the old `roof scenarios`): the Acme suite runs green from the
/// command line; exit codes 0 / 1 / 2 / 3 each happen when they should; commands a later phase brings say "not yet" and
/// exit 2; `--json`, `--junit` and `--verdict` are written and read back (the verdict by the Factory's own parser).
final class TrialsCLITests: XCTestCase {
    var tmp: String!

    override func setUpWithError() throws {
        tmp = NSTemporaryDirectory() + "scn-cli-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: tmp, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(atPath: tmp) }

    struct Result { var code: Int32; var out: [String]; var err: [String]; var all: String { (out + err).joined(separator: "\n") } }

    func cli(_ args: [String], cwd: String? = nil, now: (() -> Date)? = nil) -> Result {
        var o: [String] = [], e: [String] = []
        let c = TrialsCLI(cwd: cwd ?? tmp, out: { o.append($0) }, err: { e.append($0) }, now: now ?? Date.init)
        let code = c.run(args)
        return Result(code: code, out: o, err: e)
    }

    /// A writable copy of the reference.
    func writableReference() throws -> String {
        let p = tmp + "/acme"
        try FileManager.default.copyItem(atPath: AcmeFacts.t5Reference, toPath: p)
        return p
    }

    // MARK: Exit 0, and the three outputs

    func testTheAcmeSuiteRunsGreenAndWritesJsonJunitAndVerdict() throws {
        let r = cli(["run", "--project", AcmeFacts.t5Reference, "--mode", "mock",
                     "--json", "out/s.json", "--junit", "out/s.xml", "--verdict", "out/s.verdict"])
        XCTAssertEqual(r.code, 0, r.all)
        XCTAssertTrue(r.out.last?.hasPrefix("Acme 2015 scenarios 32/32 · 0 failed · 0 changed · 0 skipped") ?? false, r.all)

        let report = try JSONDecoder().decode(ScenarioReport.self, from: Data(contentsOf: URL(fileURLWithPath: tmp + "/out/s.json")))
        XCTAssertEqual(report.summary, "Acme 2015 scenarios 32/32")
        XCTAssertEqual([report.passed, report.failed, report.changed, report.skipped, report.total], [32, 0, 0, 0, 32])
        XCTAssertTrue(report.ok)
        XCTAssertEqual(report.exitCode, 0)
        XCTAssertEqual(report.projectId, "acme-2015")
        XCTAssertEqual(report.mode, "mock")
        XCTAssertEqual(report.scenarios.count, 32, "31 stories (Trials T3g) and 1 fault story")
        XCTAssertTrue(report.scenarios.allSatisfy { $0.result == "pass" && $0.baseline == "same" && $0.outcome != nil && !$0.expectations.isEmpty })
        XCTAssertEqual(report.scenarios.first { $0.id == "r11-out-of-scope" }?.tags, ["sample", "refuse"])

        let v = try String(contentsOfFile: tmp + "/out/s.verdict", encoding: .utf8)
        XCTAssertEqual(Verdict.parse(v), Verdict(pass: true, reasons: []))

        let xml = try XMLDocument(contentsOf: URL(fileURLWithPath: tmp + "/out/s.xml"))
        let suite = try XCTUnwrap(try xml.nodes(forXPath: "/testsuites/testsuite").first as? XMLElement)
        XCTAssertEqual(suite.attribute(forName: "tests")?.stringValue, "32")
        XCTAssertEqual(suite.attribute(forName: "failures")?.stringValue, "0")
        XCTAssertEqual(try xml.nodes(forXPath: "//testcase").count, 32)
        XCTAssertEqual(try xml.nodes(forXPath: "//failure").count, 0)
    }

    func testOnlyPicksScenariosByIdOrTag() throws {
        let r = cli(["run", "--project", AcmeFacts.t5Reference, "--only", "refuse,r01-go166-rule-change", "--json", "o.json", "--verbose"])
        XCTAssertEqual(r.code, 0, r.all)
        let report = try JSONDecoder().decode(ScenarioReport.self, from: Data(contentsOf: URL(fileURLWithPath: tmp + "/o.json")))
        XCTAssertEqual(Set(report.scenarios.map(\.id)), ["r01-go166-rule-change", "r08-encrypted-file-refused", "r10-payment-refused", "r11-out-of-scope"])
        XCTAssertTrue(r.out.contains("  r11-out-of-scope: pass"), "--verbose lists passes too")
        XCTAssertEqual(cli(["run", "--project", AcmeFacts.t5Reference, "--only", "nothing-like-this"]).code, 2)
    }

    func testChangedRunsOnlyTheCrossingStoriesAndSaysSo() throws {
        // Trials T3c (LAB-2567): --changed runs only the stories the change crosses (it used to run everything).
        let files = ["recipes/document-to-record.yaml", "agents/matcher.yaml"]
        let p = try SystemProject.load(AcmeFacts.t5Reference)
        let all = ScenarioCodec.load(p).scenarios
        let expected = Crossing.select(TrialChange(files: files), project: p, scenarios: all, paths: Crossing.paths(RunStore(project: p)))
        let r = cli(["run", "--project", AcmeFacts.t5Reference, "--changed"] + files + ["--json", "o.json"])
        XCTAssertEqual(r.code, 0, r.all)
        let report = try JSONDecoder().decode(ScenarioReport.self, from: Data(contentsOf: URL(fileURLWithPath: tmp + "/o.json")))
        XCTAssertEqual(Set(report.scenarios.map(\.id)), Set(expected.keys))
        XCTAssertLessThan(report.total, all.count, "fewer than every story")
        XCTAssertGreaterThan(report.total, 0)
        XCTAssertEqual(report.notes.count, 1)
        XCTAssertTrue(report.notes[0].contains("\(expected.count) of \(all.count) scenario(s) cross the change"), report.notes[0])
    }

    // MARK: Exit 1

    func testAFailingScenarioExitsOneWithItsLineInEveryOutput() throws {
        let p = try writableReference()
        let f = p + "/trials/scenarios/r10-payment-refused.yaml"
        try String(contentsOfFile: f, encoding: .utf8).replacingOccurrences(of: "refused: {intents: [payment_request], recipe: null}", with: "routed_to: {intents: [payment_request]}")
            .write(toFile: f, atomically: true, encoding: .utf8)
        let r = cli(["run", "--project", p, "--json", "s.json", "--junit", "s.xml", "--verdict", "s.verdict"])
        XCTAssertEqual(r.code, 1, r.all)
        XCTAssertTrue(r.out.contains("  r10-payment-refused: decision refuse, expected route"), r.all)
        let v = try XCTUnwrap(Verdict.parse(try String(contentsOfFile: tmp + "/s.verdict", encoding: .utf8)))
        XCTAssertEqual(v, Verdict(pass: false, reasons: ["r10-payment-refused: decision refuse, expected route"]))
        let report = try JSONDecoder().decode(ScenarioReport.self, from: Data(contentsOf: URL(fileURLWithPath: tmp + "/s.json")))
        XCTAssertEqual([report.passed, report.failed, report.changed], [31, 1, 0])
        XCTAssertEqual(report.summary, "Acme 2015 scenarios 31/32")
        XCTAssertEqual(report.exitCode, 1)
        let xml = try XMLDocument(contentsOf: URL(fileURLWithPath: tmp + "/s.xml"))
        let failure = try XCTUnwrap(try xml.nodes(forXPath: "//testcase[@name='r10-payment-refused']/failure").first as? XMLElement)
        XCTAssertEqual(failure.attribute(forName: "type")?.stringValue, "fail")
        XCTAssertEqual(failure.attribute(forName: "message")?.stringValue, "r10-payment-refused: decision refuse, expected route")
    }

    func testAChangedScenarioIsAJunitFailureOfTypeChangedWithTheDiff() throws {
        let p = try writableReference()
        // r05's reader loses its recording for one field: the outcome moves, the outcome-level expectations still hold.
        let rec = p + "/data/recordings/fast-reader.jsonl"
        let kept = try String(contentsOfFile: rec, encoding: .utf8).components(separatedBy: "\n")
            .filter { !($0.contains("inv-copperleaf-0001") && $0.contains("\"field\": \"po_number\"")) }
        try kept.joined(separator: "\n").write(toFile: rec, atomically: true, encoding: .utf8)
        // Trials T0k (I5 strict): the gap is declared on both readers (the field falls through to the strong reader,
        // which has no recording for it either), so the scenario is changed, not failed.
        for reader in ["fast-reader", "strong-reader"] {
            let agent = p + "/agents/\(reader).yaml"
            var a = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: agent))) as? [String: Any])
            var em = a["emulator"] as? [String: Any] ?? [:]
            em["no_recordings"] = "po_number on inv-copperleaf-0001 is not recorded (test)"
            a["emulator"] = em
            try JSONSerialization.data(withJSONObject: a, options: [.prettyPrinted, .sortedKeys]).write(to: URL(fileURLWithPath: agent))
        }
        let r = cli(["run", "--project", p, "--junit", "s.xml", "--json", "s.json"])
        XCTAssertEqual(r.code, 1, r.all)
        let report = try JSONDecoder().decode(ScenarioReport.self, from: Data(contentsOf: URL(fileURLWithPath: tmp + "/s.json")))
        // Trials T3g: two more stories send r05's invoice (the r05 → r09 thread and AP's approve), so they move too.
        XCTAssertEqual(report.scenarios.filter { $0.result != "pass" }.map(\.id), ["r05-invoice-to-ap", "thread-r05-invoice-then-bank-change", "writes-r05-approved-one-record"])
        let r05 = try XCTUnwrap(report.scenarios.first { $0.id == "r05-invoice-to-ap" })
        XCTAssertEqual(r05.result, "changed")
        XCTAssertEqual(r05.baseline, "changed")
        XCTAssertFalse(r05.diff.isEmpty)
        XCTAssertEqual(r05.line, "r05-invoice-to-ap: changed: " + r05.diff[0])
        let xml = try XMLDocument(contentsOf: URL(fileURLWithPath: tmp + "/s.xml"))
        let failure = try XCTUnwrap(try xml.nodes(forXPath: "//testcase[@name='r05-invoice-to-ap']/failure").first as? XMLElement)
        XCTAssertEqual(failure.attribute(forName: "type")?.stringValue, "changed")
        XCTAssertTrue(failure.stringValue?.contains(r05.diff[0]) ?? false)
    }

    func testAScenarioFileThatWillNotLoadFails() throws {
        let p = try writableReference()
        try "id: broken\nrequest: [not, a, map]\n".write(toFile: p + "/trials/scenarios/broken.yaml", atomically: true, encoding: .utf8)
        let r = cli(["run", "--project", p, "--verdict", "v.txt", "--junit", "j.xml"])
        XCTAssertEqual(r.code, 1, r.all)
        XCTAssertEqual(Verdict.parse(try String(contentsOfFile: tmp + "/v.txt", encoding: .utf8))?.pass, false)
        let xml = try XMLDocument(contentsOf: URL(fileURLWithPath: tmp + "/j.xml"))
        XCTAssertEqual(try xml.nodes(forXPath: "//error").count, 1)
    }

    // MARK: Exit 2

    func testUsageAndEnvironmentErrorsExitTwo() throws {
        let ref = AcmeFacts.t5Reference
        for args in [[String](), ["frobnicate"], ["run", "--project", tmp + "/nowhere"], ["run", "--project", ref, "--bogus"],
                     ["run", "--project", ref, "--mode", "sideways"], ["run", "--project", ref, "--json"],
                     ["run", "--project", ref, "--target", "ftp-ish"], ["run", "--project", ref, "--runs", "0"],
                     ["run", "--project", ref, "--budget-usd", "lots"], ["run", "--project", ref, "r01-go166-rule-change"]] {
            let r = cli(args)
            XCTAssertEqual(r.code, 2, "\(args): \(r.all)")
            XCTAssertFalse(r.err.isEmpty, "\(args) says why on stderr")
        }
        XCTAssertEqual(cli(["help"]).code, 0)
    }

    func testCommandsAndModesALaterPhaseBringsSayNotYetAndExitTwo() throws {
        let ref = AcmeFacts.t5Reference
        let cases: [([String], String)] = [
            (["draft", "--hole", "guard"], "Trials T5"),
            (["run", "--project", ref, "--target", "https://staging.example"], "Trials M3"),
        ]
        for (args, phase) in cases {
            let r = cli(args)
            XCTAssertEqual(r.code, 2, "\(args)")
            XCTAssertTrue(r.err.joined().contains("not yet"), "\(args): \(r.all)")
            XCTAssertTrue(r.err.joined().contains(phase), "\(args) names \(phase): \(r.all)")
            XCTAssertTrue(r.out.isEmpty, "\(args) ran nothing in its place")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: tmp + "/slots.yaml"))
    }

    /// Trials T7: mixed and real mode, N runs and the estimate exist now; without a slot plan they say what is missing.
    func testRealAndMixedModeWithoutASlotPlanSayWhatIsMissingAndExitTwo() throws {
        let ref = EmulatorScenarioTests.reference
        let cases: [([String], String)] = [
            (["run", "--project", ref, "--mode", "real"], "no slot plan"), (["run", "--project", ref, "--mode", "mixed"], "no slot plan"),
            (["estimate", "--project", ref, "--mode", "real"], "no slot plan"), (["run", "--project", ref, "--slots", "slots.yaml"], "--mode mixed or --mode real"),
            (["run", "--project", ref, "--runs", "3"], "N runs apply to real mode"),
        ]
        for (args, says) in cases {
            let r = cli(args)
            XCTAssertEqual(r.code, 2, "\(args): \(r.all)")
            XCTAssertTrue(r.err.joined().contains(says), "\(args) says \(says): \(r.all)")
            XCTAssertTrue(r.out.isEmpty, "\(args) ran nothing: \(r.all)")
        }
    }

    // MARK: Exit 3

    func testOverBudgetStopsTheSuiteSkipsTheRestAndExitsThree() throws {
        // A clock that moves one second per reading: the first scenario already spends more than half a second.
        var t = Date(timeIntervalSince1970: 0)
        let clock = { () -> Date in t = t.addingTimeInterval(1); return t }
        let r = cli(["run", "--project", AcmeFacts.t5Reference, "--budget-seconds", "0.5", "--json", "s.json", "--verdict", "v.txt"], now: clock)
        XCTAssertEqual(r.code, 3, r.all)
        let report = try JSONDecoder().decode(ScenarioReport.self, from: Data(contentsOf: URL(fileURLWithPath: tmp + "/s.json")))
        XCTAssertEqual(report.exitCode, 3)
        XCTAssertEqual(report.budget?.over, true)
        XCTAssertEqual(report.budget?.seconds, 0.5)
        XCTAssertEqual(report.passed, 1, "the scenario that crossed the line ran")
        XCTAssertEqual(report.skipped, 31)
        XCTAssertTrue(report.scenarios.dropFirst().allSatisfy { $0.skippedReason == TrialsCLI.overBudget })
        let v = try XCTUnwrap(Verdict.parse(try String(contentsOfFile: tmp + "/v.txt", encoding: .utf8)))
        XCTAssertFalse(v.pass)
        XCTAssertTrue(v.reasons.last?.hasPrefix("over budget: stopped after") ?? false, "\(v.reasons)")
        XCTAssertTrue(v.reasons.last?.hasSuffix("31 scenario(s) not run") ?? false, "\(v.reasons)")

        // A budget the suite stays under runs everything, one after another, and passes.
        let ok = cli(["run", "--project", AcmeFacts.t5Reference, "--budget-seconds", "600", "--budget-usd", "0"])
        XCTAssertEqual(ok.code, 0, ok.all)
    }

    func testTheSuiteFileBudgetAppliesUnlessTheCommandLineSaysOtherwise() throws {
        let p = try writableReference()
        try "budget:\n  mock: {seconds: 0.5}\n".write(toFile: p + "/trials/suites.yaml", atomically: true, encoding: .utf8)
        var t = Date(timeIntervalSince1970: 0)
        let clock = { () -> Date in t = t.addingTimeInterval(1); return t }
        XCTAssertEqual(cli(["run", "--project", p], now: clock).code, 3, "suite.yaml budget.mock.seconds")
        XCTAssertEqual(cli(["run", "--project", p, "--budget-seconds", "1000"], now: clock).code, 0, "the command line wins")
    }

    // MARK: Trials T0c (LAB-2692): the new name, the old name, the invariant ids

    func test_T0c_theOldNameForwardsToTheSameRunnerAndSpeaksAsItself() {
        var e: [String] = []
        var old = TrialsCLI(cwd: tmp, out: { _ in }, err: { e.append($0) })
        old.program = "oneroof-scenarios"
        XCTAssertEqual(old.run(["sideways"]), 2)
        XCTAssertTrue(e.joined().hasPrefix("oneroof-scenarios: unknown command sideways"), e.joined())
        let r = cli(["sideways"])
        XCTAssertTrue(r.err.joined().hasPrefix("oneroof-trials: unknown command sideways"), r.all)
        XCTAssertTrue(TrialsCLI.usage.contains("usage: oneroof-trials <command>"))
    }

    func test_T0c_theReportNamesTheToolAndCarriesInvariantIdsWithTheirLegacyIds() throws {
        let r = cli(["run", "--project", AcmeFacts.t5Reference, "--json", "o.json", "--junit", "o.xml"])
        let j = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: tmp + "/o.json"))) as? [String: Any])
        // LAB-2804: exit 1 is accepted only when every failing story broke its wall-clock time budget alone, judged by
        // PerfBudget (exact on a quiet Mac, recorded up to 3× under load). Any other failure still fails.
        if r.code == 1 {
            for s in (j["scenarios"] as? [[String: Any]]) ?? [] { XCTAssertTrue(ScenarioTimeBudget.holds(json: s), "\(s["id"] ?? "?"): \(r.all)") }
        } else {
            XCTAssertEqual(r.code, 0, r.all)
        }
        XCTAssertEqual(j["tool"] as? String, "oneroof-trials")
        let first = try XCTUnwrap((j["scenarios"] as? [[String: Any]])?.first)
        let rules = try XCTUnwrap(first["rules"] as? [[String: Any]])
        XCTAssertEqual(rules.map { $0["id"] as? String }, ["I1", "I2", "I3", "I4", "I5", "I6", "I7"])
        XCTAssertEqual(rules.map { $0["legacy_id"] as? String }, ["R1", "R2", "R3", nil, "R5", "R6", "R4"], "I4 is new in Trials T0i: no old id")
        let expectations = try XCTUnwrap(first["expectations"] as? [[String: Any]])
        XCTAssertTrue(expectations.allSatisfy { $0["legacy_id"] == nil }, "expectations have no old id")
        let xml = try String(contentsOfFile: tmp + "/o.xml", encoding: .utf8)
        XCTAssertTrue(xml.contains("<testsuites name=\"oneroof-trials\""))
    }
}

import XCTest
@testable import OneRoofCore

/// LAB-2700 · Trials T0k · I5 strict (D76; design 08_trials § 9.1): in all-mock an undeclared missing recording fails
/// the scenario with one line; declared misses pass: the agent's `emulator.no_recordings`, a fault at that block, or a
/// step the scenario expects as `no recording`. Acme stays 14/14 because its one real gap (r04's strong reader) is declared.
final class I5StrictTests: XCTestCase {
    static let reference = EmulatorScenarioTests.reference

    /// A writable copy of the reference (removed after the test).
    func writableAcme() throws -> String {
        let tmp = NSTemporaryDirectory() + "t0k-\(UUID().uuidString)"
        try FileManager.default.copyItem(atPath: Self.reference, toPath: tmp)
        addTeardownBlock { try? FileManager.default.removeItem(atPath: tmp) }
        return tmp
    }

    func run(_ root: String, _ id: String) throws -> ScenarioRun {
        let project = try SystemProject.load(root)
        let s = try XCTUnwrap(ScenarioCodec.load(project).scenarios.first { $0.id == id })
        return ScenarioRunner(project: project, parallel: false).run(s)
    }

    func i5(_ r: ScenarioRun) -> ScenarioFinding? { r.rules.first { $0.id == "I5" } }

    /// Hide every matcher recording: the matcher misses its pairs and escalates (its on_missing), said out loud.
    func hideMatcher(_ root: String) throws {
        try "".write(toFile: root + "/data/recordings/matcher.jsonl", atomically: true, encoding: .utf8)
    }

    func testAcmeIsCleanUnderStrictI5() throws {
        let suite = ScenarioRunner(project: try SystemProject.load(Self.reference)).runAll()
        // Trials T6d: every story but an open filed finding (none since LAB-2760/2761/2762 were fixed); I5 holds on all.
        XCTAssertEqual(suite.passed, AcmeFacts.passing, suite.failures.joined(separator: "\n"))
        for r in suite.runs { XCTAssertEqual(i5(r)?.ok, true, "\(r.scenario): \(i5(r)?.message ?? "")") }
    }

    func testAnUndeclaredMissingRecordingFailsWithOneLine() throws {
        let root = try writableAcme()
        try hideMatcher(root)
        let r = try run(root, "r02-go174-webhook-rule-change")
        XCTAssertEqual(r.result, .fail)
        let f = try XCTUnwrap(i5(r))
        XCTAssertFalse(f.ok)
        XCTAssertFalse(f.message.contains("\n"), "one line")
        XCTAssertEqual(f.message, "matcher had no recording, and the miss is not declared (all-mock): declare it with matcher's emulator.no_recordings, a fault at matcher, or path.steps.matcher.mode: no recording")
    }

    func testAMissDeclaredByAnExpectedStepPasses() throws {
        let root = try writableAcme()
        try hideMatcher(root)
        let path = root + "/trials/scenarios/r02-go174-webhook-rule-change.yaml"
        var text = try String(contentsOfFile: path, encoding: .utf8)
        text = text.replacingOccurrences(of: "safe_on:", with: "  - expect_path: {steps: {matcher: {mode: no recording}}}\nsafe_on:")
        try text.write(toFile: path, atomically: true, encoding: .utf8)
        XCTAssertEqual(i5(try run(root, "r02-go174-webhook-rule-change"))?.ok, true)
    }

    func testAMissDeclaredByTheAgentOrAFaultPasses() throws {
        let root = try writableAcme()
        try hideMatcher(root)
        // The agent declares it has no recordings.
        let agent = root + "/agents/matcher.yaml"
        var a = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: agent))) as? [String: Any])
        var e = a["emulator"] as? [String: Any] ?? [:]
        e["no_recordings"] = "not recorded yet"
        a["emulator"] = e
        try JSONSerialization.data(withJSONObject: a, options: [.prettyPrinted, .sortedKeys]).write(to: URL(fileURLWithPath: agent))
        XCTAssertEqual(i5(try run(root, "r02-go174-webhook-rule-change"))?.ok, true)
        // r01-matcher-times-out declares its miss by its fault, on the unchanged reference.
        XCTAssertEqual(i5(try run(Self.reference, "r01-matcher-times-out"))?.ok, true)
    }

    func testRemovingR04sDeclarationFailsI5() throws {
        // The one declared gap in Acme is real: take the declaration away and I5 names the strong reader.
        let root = try writableAcme()
        let path = root + "/trials/scenarios/r04-soc2-stale-review.yaml"
        let text = try String(contentsOfFile: path, encoding: .utf8)
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        let kept = lines.filter { !$0.hasPrefix("  path:") && !$0.hasPrefix("    steps:") && !$0.hasPrefix("    #") && !$0.contains("strong_reader: {mode: no recording}") }
        try kept.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
        let f = try XCTUnwrap(i5(try run(root, "r04-soc2-stale-review")))
        XCTAssertFalse(f.ok)
        XCTAssertTrue(f.message.hasPrefix("strong_reader had no recording, and the miss is not declared"), f.message)
    }

    func testDeclaredMissesAreReadFromAgentsFaultsAndSteps() throws {
        let project = try SystemProject.load(Self.reference)
        let d = RuleContext.declaredMisses(project: project, faults: [Fault(kind: .timeout, at: "matcher")],
                                           expectedSteps: ["strong_reader": .object(["mode": "no recording"]), "guard": .object(["result": "ok"])])
        XCTAssertNotNil(d["intent-refiner"], "intent-refiner declares emulator.no_recordings (LAB-2580)")
        XCTAssertEqual(d["matcher"], "declared by the scenario: a timeout fault at matcher")
        XCTAssertEqual(d["strong_reader"], "declared by the scenario: path.steps.strong_reader.mode is no recording")
        XCTAssertNil(d["guard"])
        XCTAssertNil(d["warrant-writer"])
    }
}

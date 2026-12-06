import XCTest
@testable import OneRoofCore

/// LAB-2753 · Trials › Cast: Import from Intake approvals. Acme declares `approval_limits.invoice_usd: 25000` in
/// Intake's controls and on the field-owner role card (AP, Procurement, CISO); importing it on the invoice total gives
/// two rules (≤ approve, > escalate) above the person's own, and the runner answers by them.
final class CastApprovalsTests: XCTestCase {
    static let reference = EmulatorScenarioTests.reference

    func testAcmesLimitsComeFromIntakeAndTheTeamNeverInvented() throws {
        let p = try SystemProject.load(Self.reference, readOnly: true)
        let limits = CastApprovals.limits(p)
        XCTAssertEqual(limits.map(\.who), ["rev-acme-ap", "rev-acme-ciso", "rev-acme-procurement"])
        XCTAssertTrue(limits.allSatisfy { $0.kind == "invoice_usd" && $0.max == 25000 })
        XCTAssertEqual(limits[0].sources, ["team.yaml field-owner", "intake/controls.defaults.yaml"])
        XCTAssertEqual(limits[0].text, "rev-acme-ap may approve invoice_usd up to 25000 (team.yaml field-owner, intake/controls.defaults.yaml)")
    }

    func testIntakeTightensACardAndALimitNobodyCarriesIsRefused() throws {
        let tmp = NSTemporaryDirectory() + "cast-approvals-\(UUID().uuidString)"
        try FileManager.default.copyItem(atPath: Self.reference, toPath: tmp)
        defer { try? FileManager.default.removeItem(atPath: tmp) }
        let ctl = tmp + "/" + CastApprovals.controlsFile
        let text = try String(contentsOfFile: ctl, encoding: .utf8)
        try text.replacingOccurrences(of: "\"invoice_usd\": 25000", with: "\"invoice_usd\": 10000,\n    \"wire_usd\": 500")
            .write(toFile: ctl, atomically: true, encoding: .utf8)
        let p = try SystemProject.load(tmp)
        let limits = CastApprovals.limits(p)
        XCTAssertEqual(limits.filter { $0.who != nil }.map(\.max), [10000, 10000, 10000], "controls only tighten")
        let nobody = try XCTUnwrap(limits.first { $0.who == nil })
        XCTAssertEqual(nobody.kind, "wire_usd")
        var doc = CastDocument.load(p).doc
        XCTAssertThrowsError(try CastApprovals.importLimit(nobody, field: "record.fields.total", into: &doc))
    }

    func testImportedRulesGoOnTopReplaceEarlierImportsAndTheRunnerAnswersByThem() throws {
        let p = try SystemProject.load(Self.reference, readOnly: true)
        let ap = try XCTUnwrap(CastApprovals.limits(p).first { $0.who == "rev-acme-ap" })
        var doc = CastDocument.load(p).doc
        let own = try XCTUnwrap(doc.person("rev-acme-ap")).rules
        XCTAssertThrowsError(try CastApprovals.importLimit(ap, field: "", into: &doc))
        try CastApprovals.importLimit(ap, field: "record.fields.total", into: &doc)
        try CastApprovals.importLimit(ap, field: "record.fields.total", into: &doc)   // again: replaced, not doubled
        let rules = try XCTUnwrap(doc.person("rev-acme-ap")).rules
        XCTAssertEqual(rules.count, own.count + 2)
        XCTAssertEqual(rules.prefix(2).map(\.whenText), ["record.fields.total <= 25000", "record.fields.total > 25000"])
        XCTAssertEqual(rules.prefix(2).map(\.answer), ["approve", "escalate"])
        XCTAssertEqual(Array(rules.dropFirst(2)), own)
        // r05's invoice totals 17,710.75: within the limit, so AP now approves (the stored story scripts a correction).
        var runner = ScenarioRunner(project: p, parallel: false)
        runner.cast = doc.cast(known: Cast.knownPeople(p)).cast
        let r05 = try XCTUnwrap(ScenarioCodec.load(p).scenarios.first { $0.id == "r05-invoice-to-ap" })
        let run = runner.run(r05)
        let answer = run.evidence?.answers.first
        XCTAssertEqual(answer?["who"]?.string ?? answer?["reviewer"]?.string, "rev-acme-ap", "\(answer ?? .null)")
        XCTAssertEqual(answer?["answer"]?.string ?? answer?["decision"]?.string, "approve", "\(answer ?? .null)")
    }
}

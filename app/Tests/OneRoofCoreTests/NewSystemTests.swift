import XCTest
@testable import OneRoofCore

/// 2.0.16 · E8 · New system drafts a project from the reference's archetypes and the owner's answers.
final class NewSystemTests: XCTestCase {
    private var reference: String {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("references/acme-2015").path
    }

    func testAnswersNeedANameACustomerAndAChannel() {
        XCTAssertFalse(NewSystemAnswers(name: "", customer: "").problems.isEmpty)
        XCTAssertTrue(NewSystemAnswers(name: "Covenant desk", customer: "A bank").problems.isEmpty)
        XCTAssertFalse(NewSystemAnswers(name: "x", customer: "y", channels: ["fax"]).problems.isEmpty)
    }

    func testDocumentsDraftKeepsOnlyItsRecipeAndWritesTheAnswers() throws {
        let dst = NSTemporaryDirectory() + "newsys-\(UUID().uuidString)"
        defer { try? FileManager.default.removeItem(atPath: dst) }
        let a = NewSystemAnswers(name: "Vendor security desk", customer: "Northwind Bank", regulators: ["OCC"], arrives: "SOC 2 reports and questionnaires",
                                 channels: ["upload", "mailbox"], archetypes: [.documents], never: ["approve a vendor"], dataClass: "confidential", reviewers: ["security lead"])
        try NewSystem.draft(a, reference: reference, to: dst)
        let recipes = try FileManager.default.contentsOfDirectory(atPath: dst + "/recipes")
        XCTAssertEqual(recipes, ["document-to-record.yaml"])
        let sys = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: dst + "/system.yaml"))) as! [String: Any]
        XCTAssertEqual(sys["customer"] as? String, "Northwind Bank")
        XCTAssertEqual(sys["read_only"] as? Bool, false)
        XCTAssertEqual(sys["reference"] as? String, "acme-2015")
        let res = try String(contentsOfFile: dst + "/intake/restrictions.yaml", encoding: .utf8)
        XCTAssertTrue(res.contains("approve a vendor"))
        XCTAssertTrue(res.contains("every-case-ends-with-a-person"), "the floor stays")
        let items = try String(contentsOfFile: dst + "/evals/items/intents.jsonl", encoding: .utf8)
        XCTAssertTrue(items.isEmpty, "golden sets start empty")
        let ints = try String(contentsOfFile: dst + "/intake/intents.json", encoding: .utf8)
        XCTAssertTrue(ints.contains("out_of_scope"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dst + "/conformance"))
    }

    func testRefusesAnExistingFolder() {
        let dst = NSTemporaryDirectory()
        XCTAssertThrowsError(try NewSystem.draft(NewSystemAnswers(name: "a", customer: "b"), reference: reference, to: dst))
    }
}

/// D18: exams on the emulator rehearse the promotion gate but never open it.
final class PromotionEmulatorTests: XCTestCase {
    func testEmulatorResultsNeverOpenTheGate() {
        let set: JSONValue = .object(["id": .string("intents"), "must_pass": .object(["recall": .number(0.5)]),
                                      "last_run": .object(["id": .string("r1"), "metrics": .object(["recall": .object(["k": .number(9), "n": .number(10)])]), "passed": .bool(true)])])
        let exams = [ExamRun.from(set: set)!]
        let clean = [PackageChecks.Finding(ok: true, check: "Pinned images", detail: "")]
        XCTAssertTrue(PromotionGate.decide(exams: exams, package: clean).ok)
        let e = PromotionGate.decide(exams: exams, package: clean, emulator: true)
        XCTAssertFalse(e.ok)
        XCTAssertEqual(e.reasons.first, PromotionGate.emulatorReason)
    }
}

/// A bar named `…_max` is a ceiling: key_field_hallucination_max passes when the rate stays under it.
final class ExamCeilingTests: XCTestCase {
    func testMaxBarIsACeiling() {
        func set(_ k: Int, _ n: Int) -> JSONValue {
            .object(["id": .string("documents"), "must_pass": .object(["key_field_hallucination_max": .number(0.01)]),
                     "last_run": .object(["id": .string("r"), "metrics": .object(["key_field_hallucination_max": .object(["k": .number(Double(k)), "n": .number(Double(n))])])])])
        }
        XCTAssertTrue(ExamRun.from(set: set(0, 200))!.gatePasses)
        XCTAssertFalse(ExamRun.from(set: set(8, 200))!.gatePasses)
        XCTAssertTrue(ExamRun.from(set: set(8, 200))!.gateLine.contains(">"))
    }

    func testMaxBarAppliesToTheMetricWithoutTheSuffix() {
        // The emulator measures `key_field_hallucination`; the manifest's bar is `key_field_hallucination_max`.
        func set(_ k: Int) -> JSONValue {
            .object(["id": .string("documents"), "must_pass": .object(["key_field_hallucination_max": .number(0.01)]),
                     "last_run": .object(["id": .string("r"), "metrics": .object(["key_field_hallucination": .object(["k": .number(Double(k)), "n": .number(200)])])])])
        }
        let ok = ExamRun.from(set: set(1))!
        XCTAssertEqual(ok.metrics.map(\.name), ["key_field_hallucination"])
        XCTAssertTrue(ok.gatePasses)
        XCTAssertFalse(ExamRun.from(set: set(9))!.gatePasses)
    }
}

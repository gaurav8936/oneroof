import XCTest
@testable import OneRoofCore

/// LAB-2453 · Intake › Design a contract.
final class IntakeContractTests: XCTestCase {
    func testStarterIsValidAndItsExamplesAreRecognised() {
        let c = IntakeContract.starter(system: "Demo Co")
        XCTAssertEqual(c.problems, [])
        let r = c.tryExamples()
        XCTAssertEqual(r.count, 6)
        XCTAssertTrue(r.allSatisfy(\.ok), "\(r.filter { !$0.ok })")
    }

    func testProblemsInPlainWords() {
        var c = IntakeContract.starter(system: "x")
        c.intents[0].decision = "maybe"
        c.intents[1].useCase = "nowhere"
        c.intents.append(ContractIntent(id: "Bad Id", useCase: "main", risk: "high", decision: "route"))
        c.intents.removeAll { $0.id == "out_of_scope" }
        c.useCases[0].recipe = nil
        c.useCases.append(ContractUseCase(id: "main", title: "dup", channels: ["fax"]))
        let p = c.problems
        for want in ["two use cases are called main", "decision must be route, person or refuse", "names a use case that does not exist (nowhere)",
                     "lower-case letters", "high risk and routes", "has no keywords", "needs at least 2 examples", "no out_of_scope intent",
                     "routable but names no recipe", "channels must be some of"] {
            XCTAssertTrue(p.contains { $0.contains(want) }, "missing: \(want)\n\(p)")
        }
        var r = IntakeContract.starter(system: "x"); r.intents[1].decision = "route"; r.intents[1].risk = "low"
        XCTAssertTrue(r.problems.contains { $0.contains("its use case is restricted") })
    }

    func testRulesScoreLikeTheRuntime() {
        XCTAssertEqual(IntakeContract.weight("bank account"), 0.6)
        XCTAssertEqual(IntakeContract.weight("invoice"), 0.45)
        XCTAssertEqual(IntakeContract.weight("remittance"), 0.6, "a long word weighs like a phrase")
        let c = IntakeContract.starter(system: "x")
        let s = c.scores("Please change our bank account and the remittance details")
        XCTAssertEqual(s.first?.intent, "payment_change")
        XCTAssertEqual(s.first!.score, 1 - 0.4 * 0.4, accuracy: 1e-9)
        XCTAssertEqual(c.classify("Please change our bank account and the remittance details").present, [], "0.84 is under the 0.85 bar")
        XCTAssertEqual(c.classify("Please change our bank account and the remittance details").best, "payment_change")
        XCTAssertEqual(c.classify("New payment details: bank account and remittance changed").present, ["payment_change"], "three hits: 0.94")
        XCTAssertTrue(c.scores("breview").isEmpty, "a keyword inside another word does not count")
        XCTAssertNil(c.classify("hello there").best)
    }

    func testRoundTripFromASystemAndExport() throws {
        let uc = try JSONValue(data: Data(#"{"use_cases":[{"id":"docs","title":"Docs","recipe":"document-to-record","channels":["rest","upload"]},{"id":"restricted_finance","title":"Money","recipe":null,"channels":["mailbox"]}]}"#.utf8))
        let it = try JSONValue(data: Data(#"{"threshold":0.85,"intents":[{"id":"doc_invoice_process","use_case":"docs","risk":"medium","restricted":false,"examples":["Attached is invoice 42."],"keywords":["invoice"]},{"id":"vendor_bank_change","use_case":"restricted_finance","risk":"high","restricted":true,"restriction":"person","examples":["a","b"]}]}"#.utf8))
        let c = IntakeContract.from(system: "Acme Lab", useCases: uc, intents: it)
        XCTAssertEqual(c.useCases.map(\.restricted), [false, true])
        XCTAssertEqual(c.intents.map(\.decision), ["route", "person"])
        XCTAssertTrue(c.problems.contains { $0.contains("doc_invoice_process needs at least 2 examples") }, "the check tells you what a system's contract lacks")
        let dir = NSTemporaryDirectory() + "contract-\(UUID().uuidString.prefix(6))"
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let files = try IntakeContract.starter(system: "Demo Co").export(to: dir)
        XCTAssertEqual(files.map { ($0 as NSString).lastPathComponent }, ["use_cases.json", "intents.json", "intake-contract.json"])
        let reg = try JSONValue(data: Data(contentsOf: URL(fileURLWithPath: dir + "/intents.json")))
        XCTAssertEqual(reg["schema"]?.string, "demo-co-intents-v1")
        XCTAssertEqual(reg["intents"]?[1]?["restricted"]?.bool, true)
        let ucs = try JSONValue(data: Data(contentsOf: URL(fileURLWithPath: dir + "/use_cases.json")))
        XCTAssertEqual(ucs["use_cases"]?[0]?["intents"]?.array.compactMap(\.string), ["main_request"])
        let back = try String(contentsOfFile: dir + "/intake-contract.json", encoding: .utf8)
        XCTAssertEqual(try IntakeContract.parse(back).get(), IntakeContract.starter(system: "Demo Co"))
    }
}

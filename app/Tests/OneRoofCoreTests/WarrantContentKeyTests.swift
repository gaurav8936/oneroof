import XCTest
@testable import OneRoofCore

/// LAB-2646 · The warrant writer's recordings answer by content: keyed by the docket pair each warrant was written for
/// (`Recordings.docketKey`), so a sample and a scenario's own words about the same reference docket get the lab's
/// recorded warrant, with no request-id tagging. A docket the lab never wrote a warrant for gets the fixed template,
/// which I5 strict (Trials T0k) holds as an undeclared miss in all-mock.
final class WarrantContentKeyTests: XCTestCase {
    static let reference = EmulatorScenarioTests.reference
    static let go166 = "CPUC-GO166-DOCUMENT__2021-07-28-166__2022-04-27-166"

    func interpreter(_ body: JSONValue, project: SystemProject) throws -> (step: JSONValue, warrant: JSONValue) {
        let t = EmulatorTarget(project: project)
        let a = try t.intake(body, sample: nil)
        let cid = try XCTUnwrap(a["case_id"]?.string, "\(a)")
        _ = try? t.run(case: cid)
        let c = try t.caseValue(cid)
        let step = try XCTUnwrap(c["steps"]?.array.first { $0["role"]?.string == "interpreter" }, "\(c["steps"] ?? .null)")
        return (step, c["warrant"] ?? .null)
    }

    func recordedText(_ project: SystemProject, docket: String) throws -> String {
        let r = try XCTUnwrap(Recordings(project: project).byRole["warrant-writer"]?.first { $0.inputRefValue?["docket"]?.string == docket })
        return try XCTUnwrap(r.output["text"]?.string)
    }

    func testTheRecordingsAreKeyedByTheirDocketPair() throws {
        let project = try SystemProject.load(Self.reference)
        let rows = try XCTUnwrap(Recordings(project: project).byRole["warrant-writer"])
        XCTAssertEqual(rows.count, 7)
        XCTAssertTrue(rows.allSatisfy { $0.inputRefValue?["request"] == nil }, "no row is keyed by request id")
        let dockets = rows.compactMap { $0.inputRefValue?["docket"]?.string }
        XCTAssertEqual(dockets.count, 2, "r01 and r02 are the docket cases; the other five keep the lab's own facts as key")
        for d in dockets {
            let old = try XCTUnwrap(project.text("data/dockets/\(d)/v1.txt")), new = try XCTUnwrap(project.text("data/dockets/\(d)/v2.txt"))
            let row = try XCTUnwrap(rows.first { $0.inputRefValue?["docket"]?.string == d })
            XCTAssertEqual(row.key, Recordings.docketKey(old: old, new: new), d)
        }
    }

    func testAnInlineRequestAboutTheReferenceDocketGetsTheRecordedWarrant() throws {
        let project = try SystemProject.load(Self.reference)
        // A scenario's own words, not a sample: it names GO 166 and attaches nothing.
        let body: JSONValue = .object(["channel": "rest", "sender": "counsel@acme.example",
                                       "text": "General Order 166 has a 2022 revision. What changed versus 2021, and who on our side owns the obligations it touches?",
                                       "attachments": .array([])])
        let (step, warrant) = try interpreter(body, project: project)
        XCTAssertEqual(step["mode"]?.string, "mock", "\(step)")
        XCTAssertEqual(step["decided_by"]?.string, "recording")
        XCTAssertNotEqual(step["recorded_from"], .null)
        XCTAssertEqual(warrant["text"]?.string, try recordedText(project, docket: Self.go166))
    }

    func testTheSampleAnswersTheSameWithoutRequestTagging() throws {
        let project = try SystemProject.load(Self.reference)
        var body = try XCTUnwrap(project.requests.first { $0["id"]?.string == "r01" }).object
        body["expected"] = nil; body["teaches"] = nil; body["id"] = nil
        let (step, warrant) = try interpreter(.object(body), project: project)
        XCTAssertEqual(step["decided_by"]?.string, "recording")
        XCTAssertEqual(warrant["text"]?.string, try recordedText(project, docket: Self.go166))
    }

    func testADocketWithNoWarrantGetsTheTemplateAndStrictI5FailsIt() throws {
        // GO 167 is a reference docket the lab wrote no warrant for: the fixed template answers, said in decided_by.
        let project = try SystemProject.load(Self.reference)
        let s = try ScenarioCodec.decode(try ProjectYAML.parse("""
        id: inline-go167
        request: {channel: rest, text: "Compare GO 167", attachments: [{kind: docket_pair, ref: CPUC-GO167-DOCUMENT__2021-07-28-167-B__2025-06-07-167-C}]}
        expect:
          outcome: {decision: route, recipe: docket-change-to-action}
        """))
        let r = ScenarioRunner(project: project, parallel: false).run(s)
        let step = try XCTUnwrap(r.evidence?.caseSteps.first { $0["role"]?.string == "interpreter" })
        XCTAssertTrue(step["decided_by"]?.string?.hasPrefix("template") == true, "\(step)")
        let i5 = try XCTUnwrap(r.rules.first { $0.id == "I5" })
        XCTAssertFalse(i5.ok)
        XCTAssertTrue(i5.message.hasPrefix("interpreter had no recording (the fixed template answered), and the miss is not declared"), i5.message)
    }
}

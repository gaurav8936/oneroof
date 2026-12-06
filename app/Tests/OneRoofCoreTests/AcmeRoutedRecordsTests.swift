import XCTest
@testable import OneRoofCore

/// LAB-2795 · Acme's records routed by document type to the lab's three targets (acme-lab
/// data/acme/document_tenant.json: tgt-contract-register writes contracts, tgt-erp invoices, tgt-vendor-risk SOC 2
/// reports), through the generator (`tools/export-reference.py`'s write block, `tools/reference_scenarios.py`'s stories
/// and rig pull). The one `records` stand-in is gone; the three baselines whose writes moved are re-accepted, signed.
final class AcmeRoutedRecordsTests: XCTestCase {
    static var reference: String { ReferenceManifestTests.reference }
    static let targets = ["contract": "contract-register", "invoice": "erp", "soc2": "vendor-risk"]

    func testTheDocumentWriteIsRoutedByTypeAndTheRigHasAStandInPerTarget() throws {
        let p = try SystemProject.load(Self.reference)
        let recipe = try XCTUnwrap(p.recipes.first { $0["id"]?.string == "document-to-record" || $0["recipe"]?.string == "document-to-record" })
        let w = try XCTUnwrap(recipe["writes"]?.array.first)
        XCTAssertNil(w["system"], "a routed write with no fallback leaves `system` out: an unlisted type writes nowhere")
        XCTAssertEqual(w["route"]?["by"]?.string, "attachments.0.doc_type")
        XCTAssertEqual(w["route"]?["systems"]?.object.mapValues { $0.string ?? "" }, Self.targets)
        XCTAssertEqual(w["key"]?.string, "{case.id}:{attachments.0.doc_type}")
        XCTAssertEqual(StandIns.written(p.recipes), ["compliance-tracker", "contract-register", "erp", "vendor-risk"])
        XCTAssertEqual(StandIns.systems(p), StandInSystems(systems: ["compliance-tracker", "contract-register", "erp", "vendor-risk"], source: .rig))
        XCTAssertFalse(StandIns.systems(p).systems.contains("records"), "the one records stand-in is gone")
        // X12 (every write and probe has a stand-in) and X9 (the recipe matches its schema, `route` included) are clean.
        let cross = CrossPlaceChecks.run(project: Self.reference).problems
        XCTAssertEqual(cross.filter { ["X9", "X12"].contains($0.check) }.map(\.message), [])
        // The parsed recipe and the canvas agree.
        let r = try RecipeV2.parse(String(contentsOfFile: Self.reference + "/recipes/document-to-record.yaml", encoding: .utf8))
        XCTAssertEqual(r.writes.first?.system, "")
        XCTAssertEqual(r.writes.first?.route?.system(for: "invoice"), "erp")
        XCTAssertNil(r.writes.first?.route?.system(for: "w9"))
        XCTAssertEqual(r.problems.filter { $0.contains("record_write") }, [])
        let data = try Data(contentsOf: URL(fileURLWithPath: Self.reference + "/recipes/document-to-record.yaml"))
        let g = try RecipeCodec().graph(from: data)
        XCTAssertEqual(g.block("record_write")?.sub, "routed: contract-register · erp · vendor-risk")
        XCTAssertFalse(g.unmodelled.contains { $0.hasPrefix("writes.") }, "the canvas models `route`")
        XCTAssertEqual(try RecipeCodec().file(from: g, preserving: data), data, "One Roof saves the generator's bytes back")
    }

    /// Runs a sample to its review gate on a fresh engine and has the owning reviewer approve.
    func approve(_ sample: String, by reviewer: String) throws -> (EmulatorEngine, [StandInWrite]) {
        let sp = try SystemProject.load(Self.reference)
        let e = EmulatorEngine(project: sp, stateDir: nil)
        var body = try XCTUnwrap(sp.requests.first { $0["id"]?.string == sample })
        if case .object(var o) = body { o["expected"] = nil; o["teaches"] = nil; body = .object(o) }
        let cid = try XCTUnwrap(e.call("POST", "/intake", body)["case_id"]?.string)
        _ = e.call("POST", "/cases/\(cid)/run")
        let res = e.call("POST", "/cases/\(cid)/decision", .object(["decision": "approve", "reviewer": .string(reviewer)]))
        XCTAssertEqual(res["state"]?.string, "approved", res.text)
        return (e, e.standInRecords.filter { $0.caseId == cid })
    }

    func testEachDocumentTypeIsWrittenToItsOwnTargetOnce() throws {
        for (sample, reviewer, type) in [("r04", "rev-acme-regaff", "soc2"), ("r05", "rev-acme-ap", "invoice"), ("r06", "rev-acme-procurement", "contract")] {
            let (_, writes) = try approve(sample, by: reviewer)
            XCTAssertEqual(writes.count, 1, "\(sample): one record")
            let w = try XCTUnwrap(writes.first)
            XCTAssertEqual(w.system, Self.targets[type], sample)
            XCTAssertEqual(w.status, .written, sample)
            XCTAssertTrue(w.key.hasSuffix(":\(type)"), "\(sample): \(w.key)")
            XCTAssertEqual(w.fields["doc_type"]?.string, type)
            XCTAssertTrue(w.fields["reviewer"]?.string?.hasPrefix("rev-acme-") == true, "\(sample): signed off by a reviewer")
        }
    }

    func testTheThreeMovedBaselinesAreSignedByATeamIdAndSayWhy() throws {
        let p = try SystemProject.load(Self.reference)
        let signers = Set(Signers.all(p).map(\.id))
        for (id, system, type) in [("r04-soc2-stale-review", "vendor-risk", "soc2"), ("r06-contract-review", "contract-register", "contract"),
                                   ("writes-r05-approved-one-record", "erp", "invoice")] {
            let b = try XCTUnwrap(SystemProjectChecks.read(Self.reference, "trials/.baseline/\(id).json"), id)
            let by = try XCTUnwrap(b["accepted_by"]?.string)
            XCTAssertTrue(signers.contains(by), "\(id) is signed by a team.yaml id, not \(by)")
            XCTAssertTrue(b["note"]?.string?.contains("LAB-2795") == true, "\(id) says why")
            let line = try XCTUnwrap(b["outcome"]?["writes"]?.array.first?.string)
            XCTAssertTrue(line.hasPrefix("\(system) · record_write · after review.approve · key {case.id}:\(type) · written"), line)
        }
        // No other baseline names the old stand-in.
        let dir = Self.reference + "/trials/.baseline"
        for f in try FileManager.default.contentsOfDirectory(atPath: dir) where f.hasSuffix(".json") {
            let text = try String(contentsOfFile: dir + "/" + f, encoding: .utf8)
            XCTAssertFalse(text.contains("\"records · record_write"), f)
        }
    }

    func testTheStoriesNeverProbesNameTheRoutedTargets() throws {
        let p = try SystemProject.load(Self.reference)
        let stories = p.files.filter { $0.key.hasPrefix("trials/scenarios/") || $0.key.hasPrefix("trials/faults/") }
        XCTAssertFalse(stories.values.contains { $0.text.contains("\"system\":\"records\"") || $0.text.contains("\"system\": \"records\"") })
        let r05 = try XCTUnwrap(stories["trials/scenarios/writes-r05-approved-one-record.yaml"])
        XCTAssertEqual(Rig.writeSystems(r05), ["erp"])
    }
}

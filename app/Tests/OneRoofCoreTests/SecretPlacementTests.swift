import XCTest
@testable import OneRoofCore

/// LAB-2643 · V2 F9 batch 2 · Secret and connector blocks. A secret block is a name and a reference, never a value; it may
/// sit in an environment's zone or a connector's Key slot, never in a pinned part (C14). A connector maps a write block's
/// record fields onto an outside system's fields; on the emulator the write goes to its stand-in, and the connector shows
/// what it would send. Nothing outside is called.
final class SecretPlacementTests: XCTestCase {
    static var reference: String { ReferenceManifestTests.reference }
    var tmp = ""

    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("f9b2s-\(UUID().uuidString.prefix(8))").path
        try FileManager.default.createDirectory(atPath: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(atPath: tmp) }

    func acmeCopy() throws -> String {
        let p = tmp + "/acme-\(UUID().uuidString.prefix(6))"
        try FileManager.default.copyItem(atPath: Self.reference, toPath: p)
        try? FileManager.default.removeItem(atPath: p + "/emulator-state")
        return p
    }

    let key = SecretRef(name: "ANTHROPIC_API_KEY", ref: "cluster-secret:acme/anthropic")

    // MARK: C14 · a secret in a pinned part is refused

    func testASecretInAPinnedPartIsRefused() throws {
        XCTAssertNil(SecretPlacement.check(key, into: .environment("staging")))
        XCTAssertNil(SecretPlacement.check(key, into: .connector("compliance-tracker")))
        let places = SecretPlacement.pinnedPlaces(project: Self.reference)
        XCTAssertTrue(places.contains(.pinned(.recipe, "recipes/docket-change-to-action")))
        XCTAssertTrue(places.contains(.pinned(.image, "acme-lab")))
        XCTAssertTrue(places.contains(.packageConfig))
        for place in places {
            let why = try XCTUnwrap(SecretPlacement.check(key, into: place), "\(place)")
            XCTAssertTrue(why.hasPrefix("C14 refuses: ANTHROPIC_API_KEY can't sit in"), why)
            XCTAssertThrowsError(try SecretPlacement.place(key, into: place))
        }
        XCTAssertEqual(SecretPlacement.check(key, into: .pinned(.recipe, "recipes/docket-change-to-action")),
                       "C14 refuses: ANTHROPIC_API_KEY can't sit in recipes/docket-change-to-action, a pinned recipe part. Pinned parts are copied into the package image; a secret sits in an environment's zone, by reference, and the package names it in env.")
        // A value is refused wherever it goes, even an environment.
        let value = SecretRef(name: "ANTHROPIC_API_KEY", ref: "sk-" + "ant0123456789abcdefghij")
        XCTAssertTrue(SecretPlacement.check(value, into: .environment("staging"))?.hasPrefix("C14 refuses") == true)
        XCTAssertNotNil(SecretPlacement.check(SecretRef(name: "sk-" + "ant0123456789abcdefghij", ref: "keychain:x/y"), into: .environment("local")))
        XCTAssertNotNil(SecretPlacement.check(SecretRef(name: "anthropic key", ref: "keychain:x/y"), into: .environment("local")))
        // The reference itself holds none; the check on the files agrees.
        XCTAssertEqual(SecretPlacement.pinnedFindings(project: Self.reference), [])
    }

    func testTheC14CheckRefusesASecretThatReachesAPinnedPartOnDisk() throws {
        let p = try acmeCopy()
        // A reference moved into the package's config (pinned into the image).
        var m = try XCTUnwrap(SystemProjectChecks.read(p, "package/manifest.yaml"))
        m = m.setting(["config": .object(["anthropic": .object(["secret": "ANTHROPIC_API_KEY"])])])
        try BuildPlaceFiles.write(m, project: p, rel: "package/manifest.yaml")
        XCTAssertTrue(SecretPlacement.pinnedFindings(project: p).contains { $0.contains("a secret is referenced from a pinned part (config.anthropic)") },
                      SecretPlacement.pinnedFindings(project: p).joined(separator: "\n"))
        XCTAssertTrue(PackageComposer.load(project: p).packageGate.reasons.contains { $0.hasPrefix("C14:") }, "the package check refuses it too")
        // A value typed into a recipe block.
        let rel = "recipes/obligation-lookup.yaml"
        var r = try XCTUnwrap(SystemProjectChecks.read(p, rel))
        var settings = r.object
        settings["api_key"] = .string("sk-" + "abcdefghijklmnopqrstuvwxyz123456")   // ae:allow-secret (a fake token: the refusal is the test)
        r = .object(settings)
        try BuildPlaceFiles.write(r, project: p, rel: rel)
        XCTAssertTrue(SecretPlacement.pinnedFindings(project: p).contains { $0.contains("holds a key or token value (api_key)") }, SecretPlacement.pinnedFindings(project: p).joined(separator: "\n"))
    }

    // MARK: A write block mapped to a connector

    func testAWriteBlockMapsToAConnectorAndTheStandInWriteShowsWhatItWouldSend() throws {
        let p = try acmeCopy()
        // The environments hold the secret by reference (the Key slot names it).
        var path = PromotionPath.load(project: p, readOnly: false)
        try path.addSecret(SecretRef(name: "TRACKER_TOKEN", ref: "cluster-secret:acme/tracker"), to: "staging")
        try path.save(project: p)

        var d = ConnectorDesign.load(project: p, readOnly: false)
        XCTAssertEqual(d.writes.map(\.id), ["docket-change-to-action/tracker_task", "document-to-record/record_write"])
        XCTAssertEqual(d.writes.first?.fields, ["obligations", "owners", "queue", "recommended_action", "reviewer", "what_changed"])
        XCTAssertEqual(d.connectors.map(\.system), ["compliance-tracker", "contract-register", "erp", "vendor-risk"])
        XCTAssertTrue(d.connectors.allSatisfy(\.implied), "a written system with no connector is a stand-in only")
        XCTAssertEqual(d.secrets, ["TRACKER_TOKEN": ["staging"]])
        XCTAssertTrue(d.problems.contains("docket-change-to-action/tracker_task writes to compliance-tracker: no connector maps it yet (on the emulator it goes to the stand-in)"))
        XCTAssertThrowsError(try d.map(write: "docket-change-to-action/tracker_task", field: "owners", to: "assignees", on: "compliance-tracker")) {
            XCTAssertTrue($0.localizedDescription.hasPrefix("add a connector for compliance-tracker first"))
        }

        let id = try d.addConnector(system: "compliance-tracker", kind: "tracker", title: "Acme compliance tracker")
        XCTAssertEqual(d.connector(id)?.fields, ["title", "description", "assignees", "labels", "external_id"])
        let w = "docket-change-to-action/tracker_task"
        try d.map(write: w, field: "what_changed", to: "title", on: id)
        try d.map(write: w, field: "recommended_action", to: "description", on: id)
        try d.map(write: w, field: "owners", to: "assignees", on: id)
        XCTAssertThrowsError(try d.map(write: w, field: "colour", to: "labels", on: id)) { XCTAssertTrue($0.localizedDescription.contains("has no record field colour")) }
        XCTAssertThrowsError(try d.map(write: w, field: "owners", to: "priority", on: id)) { XCTAssertTrue($0.localizedDescription.contains("has no field priority")) }
        XCTAssertThrowsError(try d.map(write: "document-to-record/record_write", field: "queue", to: "labels", on: id)) {
            XCTAssertEqual($0.localizedDescription, "document-to-record/record_write writes to contract-register · erp · vendor-risk; Acme compliance tracker serves compliance-tracker")
        }
        // The Key slot takes a secret by name, never a value, and only one an environment holds.
        XCTAssertThrowsError(try d.setKey(id, secret: "sk-" + "abcdefghijklmnopqrstuvwxyz123456")) { XCTAssertTrue($0.localizedDescription.hasPrefix("C14 refuses")) }   // ae:allow-secret (a fake token: the refusal is the test)
        XCTAssertThrowsError(try d.setKey(id, secret: "LINEAR_TOKEN")) { XCTAssertTrue($0.localizedDescription.contains("no environment holds")) }
        try d.setKey(id, secret: "TRACKER_TOKEN")
        XCTAssertFalse(d.problems.contains { $0.hasPrefix(w) || $0.contains("Acme compliance tracker") }, d.problems.joined(separator: "\n"))
        XCTAssertEqual(try d.save(project: p), [ConnectorDesign.file])
        let text = try String(contentsOfFile: p + "/" + ConnectorDesign.file, encoding: .utf8)
        XCTAssertTrue(text.contains("\"key\": \"TRACKER_TOKEN\""))
        XCTAssertFalse(text.contains("cluster-secret"), "the connector names the secret; where it is kept stays with the environment")
        let back = ConnectorDesign.load(project: p, readOnly: false)
        XCTAssertEqual(back.connector(id), d.connector(id))
        XCTAssertEqual(back.connector(id)?.mapping(for: w).map(\.0).sorted(), ["assignees", "description", "title"])
        let g = back.graph()
        XCTAssertEqual(g.wire("maps:\(w)")?.properties["chip"]?.string, "3 of 6 fields")
        XCTAssertEqual(g.wire("key:\(id)")?.from.block, "secret:TRACKER_TOKEN")
        // LAB-2803 (polish): a routed write has a wire per system it names, each with its own chip.
        XCTAssertEqual(g.wire("maps:document-to-record/record_write@contract-register")?.properties["chip"]?.string, "contract-register: stand-in")
        XCTAssertTrue(SystemProjectChecks.checkManifest(p).ok)
        XCTAssertEqual(CrossPlaceChecks.run(project: p).problems.filter { $0.check == "X9" }.map(\.message), [], "ship/connectors.yaml matches its schema")

        // r01 runs on the emulator to its review gate, the owner approves, and the stand-in records the write. The
        // connector shows what it would send; nothing is sent.
        let sp = try SystemProject.load(p, readOnly: false)
        let e = EmulatorEngine(project: sp, stateDir: nil)
        var body = try XCTUnwrap(sp.requests.first { $0["id"]?.string == "r01" })
        if case .object(var o) = body { o["expected"] = nil; o["teaches"] = nil; body = .object(o) }
        let cid = try XCTUnwrap(e.call("POST", "/intake", body)["case_id"]?.string)
        _ = e.call("POST", "/cases/\(cid)/run")
        let res = e.call("POST", "/cases/\(cid)/decision", .object(["decision": "approve", "reviewer": "rev-acme-gc-reg"]))
        XCTAssertNotEqual(res["state"]?.string, nil, res.text)
        let rec = try XCTUnwrap(e.standInWrites(case: cid).first, "the stand-in recorded the write")
        XCTAssertEqual(rec.system, "compliance-tracker")
        XCTAssertEqual(rec.status, .written)
        let payload = try XCTUnwrap(back.payload(for: rec, recipe: "docket-change-to-action"))
        XCTAssertEqual(Set(payload.keys), ["title", "description", "assignees", "external_id"])
        XCTAssertEqual(payload["assignees"], rec.fields["owners"])
        XCTAssertEqual(payload["title"], rec.fields["what_changed"])
        XCTAssertEqual(payload["external_id"]?.string, rec.key, "the idempotency key goes out as the external id")
        XCTAssertNil(back.payload(for: StandInWrite(system: "records", key: "k", fields: [:], after: nil, block: "record_write", caseId: nil, status: .written,
                                                    attempts: 1, missing: [], unresolvedKey: []), recipe: "document-to-record"), "no connector, no payload")
    }

    func testTheReferenceRefusesConnectorChanges() throws {
        var d = ConnectorDesign.load(project: Self.reference)
        XCTAssertTrue(d.readOnly)
        XCTAssertThrowsError(try d.addConnector(system: "records", kind: "records")) { XCTAssertTrue($0.localizedDescription.contains("read-only")) }
        XCTAssertEqual(try? d.save(project: Self.reference), nil)
        XCTAssertFalse(FileManager.default.fileExists(atPath: Self.reference + "/" + ConnectorDesign.file))
    }
}

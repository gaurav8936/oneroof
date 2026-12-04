import XCTest
@testable import OneRoofCore

/// LAB-2494 · the Acme 2015 reference: every file listed with its hash, public or synthetic only, under 10 MB, and
/// the parts the emulator needs are there.
final class ReferenceManifestTests: XCTestCase {
    static var reference: String {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("references/acme-2015").path
    }
    var ref: String { Self.reference }

    func testManifestListsEveryFileWithItsHashAndAllowedClass() {
        let r = SystemProjectChecks.checkManifest(ref)
        XCTAssertTrue(r.ok, r.problems.map { "\($0.file): \($0.message)" }.joined(separator: "\n"))
        XCTAssertGreaterThan(r.files, 100)
        XCTAssertLessThan(r.bytes, SystemProjectChecks.sizeBudget)
    }

    func testAChangedOrUnlistedOrConfidentialFileIsRefused() throws {
        let tmp = NSTemporaryDirectory() + "ref-\(UUID().uuidString)"
        try FileManager.default.copyItem(atPath: ref, toPath: tmp)
        defer { try? FileManager.default.removeItem(atPath: tmp) }
        try "changed".write(toFile: tmp + "/data/requests/r01.json", atomically: true, encoding: .utf8)
        try "stray".write(toFile: tmp + "/stray.txt", atomically: true, encoding: .utf8)
        var m = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: tmp + "/data/MANIFEST.yaml"))) as? [String: Any])
        var files = m["files"] as! [[String: Any]]
        files[0]["class"] = "confidential"
        m["files"] = files
        try JSONSerialization.data(withJSONObject: m).write(to: URL(fileURLWithPath: tmp + "/data/MANIFEST.yaml"))
        let msgs = SystemProjectChecks.checkManifest(tmp).problems.map(\.message)
        XCTAssertTrue(msgs.contains { $0.contains("hash differs") })
        XCTAssertTrue(msgs.contains { $0.contains("not in the manifest") })
        XCTAssertTrue(msgs.contains { $0.contains("confidential") })
    }

    func testTheTeachingCutIsThere() {
        XCTAssertEqual(SystemProjectChecks.read(ref, "system.yaml")?["id"]?.string, "acme-2015")
        XCTAssertEqual(SystemProjectChecks.read(ref, "system.yaml")?["read_only"]?.bool, true)
        let requests = (try? FileManager.default.contentsOfDirectory(atPath: ref + "/data/requests")) ?? []
        XCTAssertEqual(requests.count, 12)
        let decisions = requests.compactMap { SystemProjectChecks.read(ref, "data/requests/" + $0)?["expected"]?["decision"]?.string }
        XCTAssertEqual(Set(decisions), ["route", "person", "refuse"], "the samples show all three decisions")
        XCTAssertEqual(SystemProjectChecks.read(ref, "intake/intents.json")?["intents"]?.array.count, 9)
        for r in ["docket-change-to-action", "document-to-record", "obligation-lookup"] {
            XCTAssertNotNil(SystemProjectChecks.read(ref, "recipes/\(r).yaml"), r)
        }
        XCTAssertGreaterThan(SystemProjectChecks.readLines(ref, "data/recordings/matcher.jsonl").count, 100)
        XCTAssertGreaterThanOrEqual(SystemProjectChecks.readLines(ref, "evals/items/intents.jsonl").count, 35)
    }

    func testRecordingsSayWhereTheyCameFrom() {
        for role in ["matcher", "fast-reader", "strong-reader", "warrant-writer"] {
            let rows = SystemProjectChecks.readLines(ref, "data/recordings/\(role).jsonl")
            XCTAssertFalse(rows.isEmpty, role)
            for r in rows {
                XCTAssertTrue(r["key"]?.string?.hasPrefix("sha256:") ?? false, role)
                XCTAssertNotNil(r["recorded_from"]?["model"]?.string, role)
                XCTAssertNotNil(r["recorded_from"]?["date"]?.string, role)
            }
        }
    }

    func testNoProductOrWorkspaceNamesShip() throws {
        for rel in SystemProjectChecks.allFiles(ref) where !rel.hasSuffix(".pdf") {
            let t = (try? String(contentsOfFile: ref + "/" + rel, encoding: .utf8))?.lowercased() ?? ""
            // Built at run time so this file itself never carries the words (tools/release-check.sh scans the tree).
            for w in [["hypo", "thesys"], ["ziba", "joon"], ["gabble", "grid"], ["gan", "arasi"], ["labs", "-data"], ["access", "_admin"]].map({ $0.joined() }) {
                XCTAssertFalse(t.contains(w), "\(rel) mentions \(w)")
            }
        }
    }

    func testConformanceFixturesArePresent() {
        for f in ["intent_scoring", "routing", "input_gate", "injection_pii", "fingerprints", "citations", "guard", "cases"] {
            XCTAssertNotNil(SystemProjectChecks.read(ref, "conformance/\(f).json"), f)
        }
        XCTAssertNotNil(SystemProjectChecks.read(ref, "conformance/dockets/CPUC-GO166-DOCUMENT__2021-07-28-166__2022-04-27-166.json"))
    }
}

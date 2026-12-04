import XCTest
@testable import OneRoofCore

/// LAB-2498 · validators per place over a project's files, and copying the reference to a project you can edit.
final class SystemProjectChecksTests: XCTestCase {
    var ref: String { ReferenceManifestTests.reference }

    func testTheReferencePassesEveryPlace() {
        for (place, findings) in SystemProjectChecks.checkAll(ref) {
            let bad = findings.filter { !$0.ok }
            XCTAssertTrue(bad.isEmpty, "\(place): " + bad.map { "\($0.file): \($0.message)" }.joined(separator: "; "))
            XCTAssertFalse(findings.isEmpty, place)
        }
    }

    func testCopyMakesAWritableProjectThatRemembersItsOrigin() throws {
        let to = NSTemporaryDirectory() + "proj-\(UUID().uuidString)/grid-desk"
        defer { try? FileManager.default.removeItem(atPath: (to as NSString).deletingLastPathComponent) }
        try SystemProjectChecks.copyProject(from: ref, to: to, name: "Grid Desk")
        let sys = try XCTUnwrap(SystemProjectChecks.read(to, "system.yaml"))
        XCTAssertEqual(sys["reference"]?.string, "acme-2015")
        XCTAssertEqual(sys["read_only"]?.bool, false)
        XCTAssertEqual(sys["id"]?.string, "grid-desk")
        XCTAssertTrue(FileManager.default.isWritableFile(atPath: to + "/intake/contract.json"))
        XCTAssertThrowsError(try SystemProjectChecks.copyProject(from: ref, to: to), "never over an existing folder")
    }

    func testValidatorsCatchBrokenFiles() throws {
        let to = NSTemporaryDirectory() + "proj-\(UUID().uuidString)/p"
        defer { try? FileManager.default.removeItem(atPath: (to as NSString).deletingLastPathComponent) }
        try SystemProjectChecks.copyProject(from: ref, to: to)
        // a recipe stage with an undeclared role and a transition with no condition
        var r = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: to + "/recipes/obligation-lookup.yaml"))) as? [String: Any])
        var stages = r["stages"] as! [[String: Any]]; stages[0]["role"] = "ghost"; r["stages"] = stages
        var tr = r["transitions"] as! [[String: Any]]; tr[0]["when"] = nil; r["transitions"] = tr
        try JSONSerialization.data(withJSONObject: r).write(to: URL(fileURLWithPath: to + "/recipes/obligation-lookup.yaml"))
        let f = SystemProjectChecks.checkRecipes(to).filter { !$0.ok }.map(\.message)
        XCTAssertTrue(f.contains { $0.contains("ghost") })
        XCTAssertTrue(f.contains { $0.contains("no condition") })
        // a restriction naming an intent that does not exist
        try #"{"restrictions": [{"id": "x", "intents": ["nope"], "decision": "route"}]}"#.write(toFile: to + "/intake/restrictions.yaml", atomically: true, encoding: .utf8)
        let i = SystemProjectChecks.checkIntake(to).filter { !$0.ok }.map(\.message)
        XCTAssertTrue(i.contains { $0.contains("nope") })
        XCTAssertTrue(i.contains { $0.contains("person or refuse") })
        // a package with a floating image
        try #"{"images": {"api": "acme/api:latest"}}"#.write(toFile: to + "/package/manifest.yaml", atomically: true, encoding: .utf8)
        XCTAssertTrue(SystemProjectChecks.checkPackage(to).contains { !$0.ok && $0.message.contains("floating") })
        // a missing required file
        try FileManager.default.removeItem(atPath: to + "/intake/intents.json")
        XCTAssertTrue(SystemProjectChecks.checkLayout(to).contains { !$0.ok && $0.file == "intake/intents.json" })
    }
}

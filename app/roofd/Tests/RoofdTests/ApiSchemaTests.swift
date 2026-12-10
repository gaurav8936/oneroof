import XCTest
@testable import roofd

/// LAB-2925 · every roofd.sock method has a schema and an example, and every schema names a real method or command.
final class ApiSchemaTests: XCTestCase {
    func testEveryDaemonMethodIsDescribedAndNothingElse() {
        let described = Set(ApiSchemas.all.filter { $0.kind == "method" }.map(\.name))
        XCTAssertEqual(described, Set(Daemon.methods), "add a schema in ApiSchemas.swift for every Daemon.handle method")
    }

    func testEverySessionCommandIsDescribed() {
        let commands = Set(ApiSchemas.all.filter { $0.kind == "command" }.map(\.name))
        XCTAssertEqual(commands, ["session.ls", "session.info", "session.capture", "session.send", "session.run",
                                  "session.kill", "session.wait"])
    }

    func testSchemasAreValidJSONWithExamples() throws {
        for e in ApiSchemas.all {
            XCTAssertFalse(e.example.isEmpty, e.name)
            XCTAssertEqual(e.params["type"] as? String, "object", e.name)
            XCTAssertNoThrow(try JSONSerialization.data(withJSONObject: ApiSchemas.json(e)), e.name)
            if e.kind == "method" {
                let ex = try JSONSerialization.jsonObject(with: Data(e.example.utf8)) as? [String: Any]
                XCTAssertEqual(ex?["method"] as? String, e.name, "the example calls its own method")
            }
        }
    }

    func testUnknownMethodIsRefused() {
        XCTAssertThrowsError(try Daemon.handle("frobnicate", [:]))
    }
}

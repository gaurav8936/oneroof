import XCTest
@testable import OneRoofCore

/// LAB-2495 · the system project loader and its YAML subset.
final class SystemProjectTests: XCTestCase {
    func testYAMLMapsListsAndScalars() throws {
        let v = try ProjectYAML.parse("""
        # a comment
        name: Acme 2015      # trailing comment
        version: "2.0.15"
        count: 3
        ratio: 0.85
        on: true
        none: null
        tags: [a, "b c", 3]
        inline: {x: 1, y: two}
        nested:
          deep:
            k: v
        list:
          - one
          - id: two
            weight: 0.6
          - [x, y]
        block: |
          line one
          line two
        keys:
        - same column list
        """)
        XCTAssertEqual(v["name"], "Acme 2015")
        XCTAssertEqual(v["version"], "2.0.15", "a quoted number stays a string")
        XCTAssertEqual(v["count"], 3)
        XCTAssertEqual(v["ratio"], 0.85)
        XCTAssertEqual(v["on"], true)
        XCTAssertEqual(v["none"], .null)
        XCTAssertEqual(v["tags"], .array(["a", "b c", 3]))
        XCTAssertEqual(v["inline"]?["y"], "two")
        XCTAssertEqual(v["nested"]?["deep"]?["k"], "v")
        XCTAssertEqual(v["list"]?[0], "one")
        XCTAssertEqual(v["list"]?[1]?["id"], "two")
        XCTAssertEqual(v["list"]?[1]?["weight"], 0.6)
        XCTAssertEqual(v["list"]?[2], .array(["x", "y"]))
        XCTAssertEqual(v["block"], "line one\nline two")
        XCTAssertEqual(v["keys"]?[0], "same column list")
    }

    func testYAMLReadsJSONAndKeepsHashesInWords() throws {
        XCTAssertEqual(try ProjectYAML.parse(#"{"a": [1, 2]}"#)["a"]?[1], 2)
        XCTAssertEqual(try ProjectYAML.parse("url: http://x.example/a#b")["url"], "http://x.example/a#b")
        XCTAssertEqual(try ProjectYAML.parse("pattern: '\\b(pay|wire)\\b'")["pattern"], "\\b(pay|wire)\\b")
    }

    func testYAMLRoundTrip() throws {
        let v: JSONValue = .object(["name": "Acme 2015", "n": 2, "on": false, "list": .array(["a: b", "plain", .object(["k": "v", "m": 1])]),
                                    "nested": .object(["x": .array([1, 2])]), "empty": .array([]), "yes": "yes", "num": "12"])
        XCTAssertEqual(try ProjectYAML.parse(ProjectYAML.dump(v)), v)
    }

    func testYAMLBadIndentIsAnError() {
        XCTAssertThrowsError(try ProjectYAML.parse("a: 1\n    b: 2\n"))
    }

    func testLoadsTheMiniProject() throws {
        let p = try EmuMini.make()
        XCTAssertEqual(p.id, "emu-mini")
        XCTAssertEqual(p.name, "Emu Mini")
        XCTAssertEqual(p.useCases.count, 4)
        XCTAssertEqual(p.intents.count, 6)
        XCTAssertEqual(Set(p.recipes.compactMap { $0["id"]?.string }), ["docket-flow", "lookup-flow", "document-flow"])
        XCTAssertEqual(p.recipes.first { $0["id"] == "docket-flow" }?["roles"]?.array.count, 9)
        XCTAssertEqual(p.agents.count, 3)
        XCTAssertEqual(p.models.count, 2)
        XCTAssertEqual(p.requests.count, 3)
        XCTAssertEqual(p.evalSets.count, 2)
        XCTAssertEqual(p.evalSets.first { $0.definition["id"] == "intents" }?.items.count, 4)
        XCTAssertEqual(p.manifest["name"], "emu-mini")
        XCTAssertEqual(p.register("obligations")?.array.count, 1)
        XCTAssertEqual(p.text("data/dockets/mini/v1.txt"), EmuMini.v1)
        XCTAssertTrue(p.problems.isEmpty, "\(p.problems)")
    }

    func testAFolderWithoutSystemYamlIsNotAProject() {
        XCTAssertThrowsError(try SystemProject.load(NSTemporaryDirectory())) { e in
            XCTAssertEqual(e as? SystemProject.LoadError, .notAProject(NSTemporaryDirectory()))
        }
    }

    func testABrokenFileIsAProblemNotACrash() throws {
        let p = try EmuMini.make { $0["recipes/broken.yaml"] = "a: 1\n    b: 2\n" }
        XCTAssertNotNil(p.problems["recipes/broken.yaml"])
        XCTAssertEqual(p.recipes.count, 3)
    }

    func testStudioSystemKindDecodesOldFiles() throws {
        let old = #"[{"id":"acme-local","name":"Acme Lab","baseURL":"http://localhost:8113","placement":"this Mac"}]"#
        let s = try JSONDecoder().decode([StudioSystem].self, from: Data(old.utf8))
        XCTAssertEqual(s.first?.kind, .connected)
        let e = StudioSystem.emulator(port: 4321)
        XCTAssertTrue(e.isEmulator)
        XCTAssertEqual(e.baseURL, "http://127.0.0.1:4321")
        let back = try JSONDecoder().decode(StudioSystem.self, from: JSONEncoder().encode(e))
        XCTAssertEqual(back, e)
    }
}

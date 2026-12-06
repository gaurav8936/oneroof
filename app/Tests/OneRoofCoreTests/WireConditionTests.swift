import XCTest
@testable import OneRoofCore

/// LAB-2478 · V2 F0 · A wire's condition ⇄ a transition's `when` (design reference V2 § 6.2, § 13.2): every case reads
/// and writes back, today's file forms keep their meaning for the runtime, and keys the canvas does not model stay.
final class WireConditionTests: XCTestCase {
    /// The `when` map of a one-line YAML `when: {…}`.
    private func when(_ flow: String) throws -> DocNode {
        try XCTUnwrap(try DocFile.parse("when: \(flow)\n").root["when"])
    }

    private func decode(_ flow: String) throws -> (Condition?, [String]) {
        let (c, rest) = Condition.decode(try when(flow))
        return (c, rest.map(\.key))
    }

    func testTodaysFileFormsRead() throws {
        XCTAssertEqual(try decode("{output: scope, equals: large}").0, .outputIn("scope", ["large"]))
        XCTAssertEqual(try decode("{output: done_when, present: true}").0, .present("done_when"))
        XCTAssertEqual(try decode("{output: failing, present: false}").0, .absent("failing"))
        XCTAssertEqual(try decode("{verdict: PASS}").0, .verdict(.pass))
        XCTAssertEqual(try decode("{verdict: fail}").0, .verdict(.fail), "a verdict reads case-blind, as the runner compares it")
        XCTAssertEqual(try decode("{verdict: FAIL, rounds_left: true}").0, .all([.verdict(.fail), .roundsLeft]))
        XCTAssertEqual(try decode("{verdict: FAIL, rounds_left: false}").0, .all([.verdict(.fail), .noRoundsLeft]))
        XCTAssertEqual(try decode("{output: escalate, equals: true}").0, .outputIn("escalate", ["true"]))
    }

    func testTheSection13ExampleReads() throws {
        // § 13.2: `when: {output: kind, in: [material, inserted, deleted]}`.
        XCTAssertEqual(try decode("{output: kind, in: [material, inserted, deleted]}").0, .outputIn("kind", ["material", "inserted", "deleted"]))
        XCTAssertEqual(try decode("{output: kind, not_in: [cosmetic, equivalent]}").0, .outputNot("kind", ["cosmetic", "equivalent"]))
        XCTAssertEqual(try decode("{output: score, at_least: 0.8}").0, .compare("score", .atLeast, 0.8))
        XCTAssertEqual(try decode("{output: score, at_most: 3}").0, .compare("score", .atMost, 3))
        XCTAssertEqual(try decode("{budget_left: true}").0, .budgetLeft)
        XCTAssertEqual(try decode("{gate_answer: approve}").0, .gateAnswer("approve"))
    }

    func testStepDoneIsAForwardWireKeptAsWritten() throws {
        let (c, rest) = try decode("{step: done}")
        XCTAssertNil(c, "`step: done` is no condition: work moves on when the step finishes")
        XCTAssertEqual(rest, ["step"])
        let (c2, rest2) = try decode("{output: scope, equals: large, step: done}")
        XCTAssertEqual(c2, .outputIn("scope", ["large"]))
        XCTAssertEqual(rest2, ["step"])
        let (c3, rest3) = try decode("{output: scope}")
        XCTAssertNil(c3, "an output with no test is no condition")
        XCTAssertEqual(rest3, ["output"], "and is kept as written")
    }

    func testEveryCaseWritesBackToItself() throws {
        let cases: [Condition] = [
            .outputIn("kind", ["material"]), .outputIn("kind", ["material", "inserted", "deleted"]), .outputNot("kind", ["cosmetic"]),
            .compare("score", .atLeast, 0.8), .compare("rounds", .atMost, 2), .present("parts"), .absent("parts"),
            .verdict(.pass), .verdict(.fail), .roundsLeft, .noRoundsLeft, .budgetLeft, .gateAnswer("change"),
            .all([.verdict(.fail), .roundsLeft]), .all([.present("done_when"), .outputIn("done_when", ["yes"])]),
            .all([.outputIn("a", ["1"]), .outputIn("b", ["2"])]), .any([.verdict(.pass), .budgetLeft]),
            .all([.any([.present("x"), .present("y")]), .roundsLeft]), .outputIn("escalate", ["true"]), .outputIn("n", ["3"]),
        ]
        for c in cases {
            let node = c.fileForm
            XCTAssertEqual(Condition.decode(node).condition, c, "\(c) via \(DocYAML.flow(node))")
            XCTAssertTrue(Condition.decode(node).rest.isEmpty, "\(c)")
            // And through text: the YAML the inspector shows reads back the same.
            XCTAssertEqual(try decode(DocYAML.flow(node)).0, c, DocYAML.flow(node))
        }
    }

    func testTheWrittenFormIsTheShortOneWhenItCanBe() {
        XCTAssertEqual(DocYAML.flow(Condition.outputIn("kind", ["material"]).fileForm), "{output: kind, equals: material}")
        XCTAssertEqual(DocYAML.flow(Condition.outputIn("kind", ["material", "deleted"]).fileForm), "{output: kind, in: [material, deleted]}")
        XCTAssertEqual(DocYAML.flow(Condition.all([.verdict(.fail), .roundsLeft]).fileForm), "{verdict: FAIL, rounds_left: true}")
        XCTAssertEqual(DocYAML.flow(Condition.outputIn("escalate", ["true"]).fileForm), "{output: escalate, equals: true}",
                       "a value that was a boolean is written as one")
        XCTAssertEqual(DocYAML.flow(Condition.all([.outputIn("a", ["1"]), .outputIn("b", ["2"])]).fileForm),
                       "{all: [{output: a, equals: 1}, {output: b, equals: 2}]}", "two outputs need the long form")
        XCTAssertEqual(DocJSON.write(Condition.any([.verdict(.pass), .budgetLeft]).fileForm, indent: nil),
                       "{\"any\": [{\"verdict\": \"PASS\"}, {\"budget_left\": true}]}")
    }

    func testTheRuntimeReadsWhatTheCanvasWrites() throws {
        // A wire's condition written by the codec is the transition condition the runner decides with.
        let text = RecipeV2Tests.yaml
        var g = try RecipeCodec().graph(from: Data(text.utf8))
        let i = try XCTUnwrap(g.wires.firstIndex { $0.id == "triage>spec_gate" })
        XCTAssertEqual(g.wires[i].when, .outputIn("scope", ["large"]))
        g.wires[i].when = .outputIn("scope", ["huge"])
        let j = try XCTUnwrap(g.wires.firstIndex { $0.id == "check>build" })
        XCTAssertEqual(g.wires[j].when, .all([.verdict(.fail), .roundsLeft]))
        XCTAssertTrue(g.wires[j].isSendBack)
        let r = try RecipeCodec.recipe(from: g)
        XCTAssertEqual(r.transitions.first { $0.to == "spec_gate" }?.when, TransitionCondition(output: "scope", equals: "huge"))
        XCTAssertEqual(r.transitions.first { $0.from == "check" && $0.to == "build" }?.when, TransitionCondition(verdict: "FAIL", roundsLeft: true))
        XCTAssertTrue(r.problems.isEmpty, r.problems.joined(separator: "; "))
    }

    func testGateAnswersAreWires() throws {
        let g = try RecipeCodec().graph(from: Data(RecipeV2Tests.yaml.utf8))
        XCTAssertEqual(g.wire("spec_gate.next")?.when, .gateAnswer("approve"))
        XCTAssertEqual(g.wire("spec_gate.next")?.source, .gateNext)
        XCTAssertEqual(g.wire("spec_gate.next")?.to.block, "build")
        XCTAssertEqual(g.wire("spec_gate.on_change")?.from, PortRef("spec_gate", "change"))
        XCTAssertTrue(g.wire("spec_gate.on_change")?.isSendBack ?? false, "change goes back to triage")
        XCTAssertEqual(g.wire("spec_gate.on_cancel")?.to.block, "end")
        XCTAssertEqual(g.block("spec_gate")?.properties["timeout"], .object(["after": .string("24h"), "then": .string("remind")]))
    }
}

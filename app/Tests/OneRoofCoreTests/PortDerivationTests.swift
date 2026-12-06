import XCTest
@testable import OneRoofCore

/// LAB-2478 · V2 F0 · Ports come from a block's type, never from the user (design reference V2 § 5.3): a stage's
/// declared inputs and outputs, typed by name (files declare no types yet: unknown names get the `untyped`
/// placeholder); a gate's answers; the finish line's single input. Joins need the same type or a declared widening.
final class PortDerivationTests: XCTestCase {
    func testAStagesPortsAreItsDeclaredInputsAndOutputs() {
        let t = TypeRef(.role, "matcher", inputs: ["candidates", "docket.old"], outputs: ["pair_scores", "verdict", "mystery"])
        let p = Ports.derive(t)
        XCTAssertEqual(p.inputs.map(\.name), ["candidates", "docket.old"])
        XCTAssertEqual(p.inputs.map(\.type), [.pairs, .document])
        XCTAssertTrue(p.inputs.allSatisfy { $0.direction == .input })
        XCTAssertEqual(p.outputs.map(\.type), [.changes, .verdict, .untyped])
        XCTAssertEqual(p.output("verdict")?.values, ["PASS", "FAIL"], "a verdict declares its values")
        XCTAssertNil(p.output("pair_scores")?.values, "files declare no value lists yet")
    }

    func testTypesFromNames() {
        XCTAssertEqual(PortType.of("verified"), .verified)
        XCTAssertEqual(PortType.of("ticket.title"), .request, "the first part names the source")
        XCTAssertEqual(PortType.of("triage.done_when"), .scope, "the last part names the output")
        XCTAssertEqual(PortType.of("Fields"), .fields)
        XCTAssertEqual(PortType.of("register"), .untyped)
    }

    func testGatesAndTheFinishLine() {
        let gate = Ports.derive(TypeRef(.gate, "review", inputs: ["warrant"], outputs: ["approve", "reject"]))
        XCTAssertEqual(gate.inputs, [Port(name: "in", type: .any, direction: .input)])
        XCTAssertEqual(gate.outputs.map(\.name), ["approve", "reject"])
        XCTAssertEqual(gate.output("reject")?.values, ["reject"])
        XCTAssertEqual(Ports.derive(TypeRef(.gate, "g")).outputs.map(\.name), ["approve"], "a gate with no answers is approved")
        XCTAssertEqual(Ports.derive(TypeRef(.finish, "finish")).inputs.map(\.name), ["in"])
        XCTAssertTrue(Ports.derive(TypeRef(.end, "end")).outputs.isEmpty)
        XCTAssertEqual(Ports.derive(nil), Ports())
    }

    func testPortsFollowTheType() {
        var b = Block(id: "guard", kind: .code, typeRef: TypeRef(.role, "guard", inputs: ["pair_scores"], outputs: ["changes"]), label: "guard")
        XCTAssertEqual(b.ports.outputs.map(\.name), ["changes"])
        b.typeRef = TypeRef(.role, "guard", inputs: ["pair_scores"], outputs: ["changes", "escalations"])
        XCTAssertEqual(b.ports.outputs.map(\.name), ["changes", "escalations"], "changing the type re-derives the ports")
    }

    func testWhatMayJoin() {
        XCTAssertTrue(PortType.changes.feeds(.changes))
        XCTAssertTrue(PortType.verified.feeds(.citations), "the declared widening")
        XCTAssertFalse(PortType.citations.feeds(.verified), "widening goes one way")
        XCTAssertFalse(PortType.changes.feeds(.fields))
        XCTAssertTrue(PortType.warrant.feeds(.any))
        XCTAssertTrue(PortType.untyped.feeds(.fields), "nothing declared, nothing refused")
        XCTAssertTrue(PortType.fields.feeds(.untyped))
    }

    func testShapesFromWhoPlaysTheRole() {
        XCTAssertEqual(BlockKind.of(by: "code", builder: false), .code)
        XCTAssertEqual(BlockKind.of(by: "small-model", builder: false), .small)
        XCTAssertEqual(BlockKind.of(by: "model", builder: false), .lm)
        XCTAssertEqual(BlockKind.of(by: "model", builder: true), .agent)
        XCTAssertEqual(BlockKind.of(by: nil, builder: true), .agent, "a role with no `by` is a model, as the reader says")
        XCTAssertEqual(BlockKind.of(by: "person", builder: false), .person)
    }

    func testTheAcmeDocketRecipeWiresTypedPorts() throws {
        let url = GraphRoundTripTests.recipesDir.appendingPathComponent("docket-change-to-action.yaml")
        let g = try RecipeCodec().graph(from: Data(contentsOf: url))
        XCTAssertEqual(g.wire("shortlist>matcher")?.from, PortRef("shortlist", "candidates"))
        XCTAssertEqual(g.wire("shortlist>matcher")?.to, PortRef("matcher", "candidates"))
        XCTAssertEqual(g.wire("guard>mapper")?.to, PortRef("mapper", "changes"))
        XCTAssertEqual(g.wire("review.on_reject")?.from, PortRef("review", "reject"))
        XCTAssertEqual(g.wire("review.on_reject")?.to, PortRef("end", "in"))
        for w in g.wires where w.source == .transition {
            XCTAssertTrue(g.canWire(w.from, w.to), "\(w.id): \(w.from.port) → \(w.to.port)")
        }
        XCTAssertFalse(g.canWire(PortRef("guard", "changes"), PortRef("router", "nope")), "no such port")
        XCTAssertEqual(g.block("checker")?.ports.output("verified")?.type, .verified)
        XCTAssertEqual(g.block("interpreter")?.ports.input("verified")?.type, .verified)
    }
}

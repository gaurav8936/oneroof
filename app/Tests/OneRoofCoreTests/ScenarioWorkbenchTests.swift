import XCTest
@testable import OneRoofCore

/// LAB-2562 · Trials T2e · The scenario workbench. Done when: a scenario built only by dragging saves YAML equal to the
/// hand-written r01, and every gesture has a keyboard path (D44).
final class ScenarioWorkbenchTests: XCTestCase {
    static let reference = EmulatorScenarioTests.reference
    static let r01 = "trials/scenarios/r01-go166-rule-change.yaml"
    var tmp = ""

    override func setUpWithError() throws {
        tmp = NSTemporaryDirectory() + "scn-wb-\(UUID().uuidString)"
        try FileManager.default.copyItem(atPath: Self.reference, toPath: tmp)
    }
    override func tearDown() { try? FileManager.default.removeItem(atPath: tmp) }

    func handWritten() throws -> JSONValue {
        try ProjectYAML.parse(String(contentsOfFile: Self.reference + "/" + Self.r01, encoding: .utf8))
    }

    /// The gestures, as drops and inspector edits only (no YAML typed).
    func buildR01(_ wb: ScenarioWorkbench) throws {
        try wb.drop(.sample("r01"), on: .given)
        try wb.setHeader("id", "r01-go166-rule-change")
        try wb.setHeader("code", "S-01")
        try wb.setHeader("title", "A rule change, end to end: cutter, shortlist, matcher, guard, mapper, checker, warrant")
        // Cast: General Counsel dropped on the review gate (the cast's first rule says approve); the note in the inspector.
        try wb.drop(.person("rev-acme-gc-reg"), on: .stop("review"))
        try wb.setPerson(0, "note", "warrant reads right; both citations proved")
        // routed to, hung from Intake: intents from the sample's expected answer, the recipe at its version.
        let routed = try XCTUnwrap(try wb.drop(.probe(.routedTo), on: .stop("intake")))
        XCTAssertEqual(wb.probes[routed].value["recipe"]?.string, "docket-change-to-action@1")
        // asks, hung from the gate.
        let asks = try XCTUnwrap(try wb.drop(.probe(.asks), on: .stop("review")))
        try wb.setField(asks, "queue", "gc-reg")
        try wb.setField(asks, "escalated", "true")
        try wb.setField(asks, "after_people.state", "approved")
        // expect path: dropped on the band it pins every block in order; dropped on wires it pins them with the recipe's
        // own conditions; the inspector says what each step did.
        let path = try XCTUnwrap(try wb.drop(.probe(.expectPath), on: .probes))
        for w in ["guard>mapper", "checker>interpreter", "router>review", "review.on_approve"] {
            XCTAssertEqual(try wb.drop(.probe(.expectPath), on: .wire(w)), path)
        }
        try wb.setField(path, "steps.matcher.mode", "mock")
        try wb.setField(path, "steps.matcher.result", "ok")
        try wb.setField(path, "steps.guard.result", "escalate")
        try wb.setField(path, "steps.checker.result", "escalate")
        try wb.setField(path, "steps.interpreter.mode", "mock")
        try wb.setField(path, "rounds_max", "1")
        // never, on the band: a block the story must not reach, and nothing restricted to a hosted model.
        let never = try XCTUnwrap(try wb.drop(.probe(.never), on: .probes))
        try wb.setField(never, "blocks", "[committer]")
        try wb.setField(never, "restricted_to_hosted", "true")
        let within = try XCTUnwrap(try wb.drop(.probe(.within), on: .probes))
        for (k, v) in [("seconds", "2"), ("dollars", "0.05"), ("model_calls", "2"), ("hosted_calls", "0")] { try wb.setField(within, k, v) }
        // writes, hung from the tracker stand-in: system, one write, after the approval (read from the recipe), matchers.
        let writes = try XCTUnwrap(try wb.drop(.probe(.writes), on: .stop("system:compliance-tracker")))
        XCTAssertEqual(wb.probes[writes].value["after"]?.string, "review.on_approve")
        try wb.setMatcher(writes, field: "reviewer", .equals, "rev-acme-gc-reg")
        try wb.setMatcher(writes, field: "owners", .mentions, "rev-acme-vp-ops")
    }

    func testAStoryBuiltOnlyByDraggingSavesTheHandWrittenR01() throws {
        let p = try SystemProject.load(tmp)
        let wb = ScenarioWorkbench.new(project: p, id: "draft")
        try buildR01(wb)
        XCTAssertEqual(try ProjectYAML.parse(wb.yaml), try handWritten(), wb.yaml)
        // Saved, it reads back as r01; with r01 moved out of the way, the file holds the same story.
        try FileManager.default.removeItem(atPath: tmp + "/" + Self.r01)
        let rel = try wb.save()
        XCTAssertEqual(rel, Self.r01)
        XCTAssertEqual(try ProjectYAML.parse(String(contentsOfFile: tmp + "/" + rel, encoding: .utf8)), try handWritten())
        XCTAssertFalse(wb.isDirty)
        // And it runs green, every probe held, as the hand-written one does.
        let run = try wb.run()
        XCTAssertEqual(run.result, .pass, run.expectations.filter { !$0.ok }.map(\.message).joined(separator: "; "))
        XCTAssertEqual(run.probes.filter { $0.status == .held }.count, 6)
    }

    func testEveryGestureHasAKeyboardPath() throws {
        let p = try SystemProject.load(tmp)
        let byDrop = ScenarioWorkbench.new(project: p, id: "draft")
        try buildR01(byDrop)
        // The same story with the keyboard: pick a palette item, pick a target, place (D44). Inspector fields are text
        // fields already (keyboard-reachable), so the drops are what needs the keyboard path.
        let wb = ScenarioWorkbench.new(project: p, id: "draft")
        func place(_ item: ScenarioPaletteItem, _ t: ScenarioDropTarget) throws -> Int? {
            try wb.perform(.palette(XCTUnwrap(wb.paletteIndex(item), "\(item)")))
            try wb.perform(.target(XCTUnwrap(wb.targetIndex(t), "\(t)")))
            return try wb.perform(.place)
        }
        _ = try place(.sample("r01"), .given)
        try wb.setHeader("id", "r01-go166-rule-change"); try wb.setHeader("code", "S-01")
        try wb.setHeader("title", "A rule change, end to end: cutter, shortlist, matcher, guard, mapper, checker, warrant")
        _ = try place(.person("rev-acme-gc-reg"), .stop("review"))
        try wb.setPerson(0, "note", "warrant reads right; both citations proved")
        _ = try place(.probe(.routedTo), .stop("intake"))
        let asks = try XCTUnwrap(try place(.probe(.asks), .stop("review")))
        try wb.setField(asks, "queue", "gc-reg"); try wb.setField(asks, "escalated", "true"); try wb.setField(asks, "after_people.state", "approved")
        // Placed out of order on purpose: writes before the path, then moved down with the keyboard.
        let writes = try XCTUnwrap(try place(.probe(.writes), .stop("system:compliance-tracker")))
        try wb.setMatcher(writes, field: "reviewer", .equals, "rev-acme-gc-reg"); try wb.setMatcher(writes, field: "owners", .mentions, "rev-acme-vp-ops")
        let path = try XCTUnwrap(try place(.probe(.expectPath), .probes))
        for w in ["guard>mapper", "checker>interpreter", "router>review", "review.on_approve"] { _ = try place(.probe(.expectPath), .wire(w)) }
        for (k, v) in [("steps.matcher.mode", "mock"), ("steps.matcher.result", "ok"), ("steps.guard.result", "escalate"),
                       ("steps.checker.result", "escalate"), ("steps.interpreter.mode", "mock"), ("rounds_max", "1")] { try wb.setField(path, k, v) }
        let never = try XCTUnwrap(try place(.probe(.never), .probes))
        try wb.setField(never, "blocks", "[committer]"); try wb.setField(never, "restricted_to_hosted", "true")
        let within = try XCTUnwrap(try place(.probe(.within), .probes))
        for (k, v) in [("seconds", "2"), ("dollars", "0.05"), ("model_calls", "2"), ("hosted_calls", "0")] { try wb.setField(within, k, v) }
        // A stray probe placed and deleted by key.
        let stray = try XCTUnwrap(try place(.probe(.within), .probes))
        try wb.perform(.selectProbe(stray)); try wb.perform(.delete)
        // writes (index 2) to the end: three ⌥↓.
        try wb.perform(.selectProbe(writes))
        for _ in 0..<3 { try wb.perform(.moveDown) }
        XCTAssertEqual(wb.probes.map(\.kind), [.routedTo, .asks, .expectPath, .never, .within, .writes])
        XCTAssertEqual(try ProjectYAML.parse(wb.yaml), try ProjectYAML.parse(byDrop.yaml))
        XCTAssertEqual(try ProjectYAML.parse(wb.yaml), try handWritten())
        // ⌘Z / ⇧⌘Z by key.
        let before = wb.scenario
        try wb.perform(.undo); XCTAssertNotEqual(wb.scenario, before)
        try wb.perform(.redo); XCTAssertEqual(wb.scenario, before)
        // Next / previous target walk the list without a pointer.
        try wb.perform(.target(0)); try wb.perform(.nextTarget); try wb.perform(.previousTarget)
        XCTAssertEqual(wb.targetSelection, 0)
    }

    func testBandsStripAndInspectorReadTheStory() throws {
        let p = try SystemProject.load(tmp)
        let wb = try ScenarioWorkbench.open(project: p, file: Self.r01, store: RunStore(base: tmp + "/runs", key: "t"))
        XCTAssertFalse(wb.isDirty)
        // Expected path: request, Intake, the eight stages, the gate (who answers), the tracker stand-in.
        XCTAssertEqual(wb.stops.map(\.id), ["request", "intake", "cutter", "shortlist", "matcher", "guard", "mapper", "checker", "interpreter",
                                            "router", "review", "system:compliance-tracker"])
        XCTAssertEqual(wb.stops.first { $0.id == "review" }?.sub, "General Counsel — Regulatory: approve")
        // Probes hang where the proof is.
        let anchors = Dictionary(uniqueKeysWithValues: wb.probeChips.map { ($0.kind, $0.anchor) })
        XCTAssertEqual(anchors[.routedTo], "intake"); XCTAssertEqual(anchors[.asks], "review")
        XCTAssertEqual(anchors[.writes], "system:compliance-tracker")
        XCTAssertEqual(anchors[.within], .some(nil)); XCTAssertEqual(anchors[.expectPath], .some(nil))
        XCTAssertEqual(anchors[.never], .some(nil), "committer is not on this path, so never hangs from the band")
        XCTAssertEqual(wb.answerChips.map(\.gate), ["review"])
        // Plain words.
        let s = wb.strip
        XCTAssertTrue(s.given.hasPrefix("Sample r01: "), s.given)
        XCTAssertEqual(s.when, "It runs on the rig; General Counsel — Regulatory answers approve at review.")
        XCTAssertTrue(s.then.contains("one write to compliance-tracker after review.on_approve with 2 field(s) checked"), s.then)
        XCTAssertTrue(s.then.contains("within 2 s, $0.05, 2 model calls, 0 hosted"), s.then)
        // The inspector: fields as rows, the probe's YAML, the systems and events a write can name.
        let w = try XCTUnwrap(wb.inspector(5))
        XCTAssertEqual(w.kind, .writes)
        XCTAssertEqual(w.rows.map(\.key), ["after", "count", "fields.owners", "fields.reviewer", "system"])
        XCTAssertTrue(w.yaml.contains("compliance-tracker"))
        XCTAssertEqual(w.systems, ["compliance-tracker"])
        XCTAssertTrue(w.afterEvents.contains("review.on_approve"))
        XCTAssertEqual(w.lastSix, [], "no stored run yet")
        // Last six results: from stored runs, newest first.
        let store = try XCTUnwrap(wb.store)
        let runner = ScenarioRunner(project: p)
        let scen = ScenarioCodec.load(p).scenarios.filter { $0.id == "r01-go166-rule-change" }
        for _ in 0..<7 { _ = try store.store(runner.run(scen), project: p, scenarios: scen, trigger: "test") }
        XCTAssertEqual(wb.inspector(5)?.lastSix, Array(repeating: ProbeResult.Status.held, count: 6))
        XCTAssertEqual(wb.probeChips.map(\.status), Array(repeating: ProbeResult.Status.held, count: 6))
    }

    func testDropsThatDoNotFitAreRefusedAndChangeNothing() throws {
        let p = try SystemProject.load(tmp)
        let wb = ScenarioWorkbench.new(project: p, id: "draft")
        XCTAssertThrowsError(try wb.drop(.followUp("r01"), on: .given))
        try wb.drop(.sample("r01"), on: .given)
        let before = wb.scenario
        XCTAssertThrowsError(try wb.drop(.probe(.asks), on: .stop("matcher")))
        XCTAssertThrowsError(try wb.drop(.probe(.within), on: .stop("review")))
        XCTAssertThrowsError(try wb.drop(.person("rev-acme-gc-reg"), on: .stop("matcher")))
        XCTAssertThrowsError(try wb.drop(.person("nobody"), on: .stop("review")))
        XCTAssertThrowsError(try wb.drop(.sample("r99"), on: .given))
        XCTAssertThrowsError(try wb.setPerson(0, "answer", "approve"))
        XCTAssertEqual(wb.scenario, before)
        // Graph | YAML: one stack. A YAML edit is one step; text that does not read changes nothing.
        try wb.applyYAML(wb.yaml.replacingOccurrences(of: "id: draft", with: "id: draft-2"))
        XCTAssertEqual(wb.scenario.id, "draft-2"); XCTAssertEqual(wb.undo.undoName, "Edit YAML")
        XCTAssertThrowsError(try wb.applyYAML("id: [broken"))
        wb.undo.undo(); XCTAssertEqual(wb.scenario.id, "draft")
        // Wait on an answer, a fault on a block.
        try wb.drop(.person("rev-acme-gc-reg"), on: .stop("review"))
        try wb.drop(.wait, on: .answer(0))
        XCTAssertEqual(wb.answerChips.first?.after, "2h")
        try wb.drop(.fault(.timeout), on: .stop("matcher"))
        XCTAssertTrue(wb.strip.when.contains("a timeout fault at matcher"), wb.strip.when)
        // The reference refuses to save.
        let ref = ScenarioWorkbench.new(project: try SystemProject.load(Self.reference, readOnly: true), id: "x")
        XCTAssertThrowsError(try ref.save()) { XCTAssertEqual(($0 as? ScenarioWorkbenchError)?.message, "read-only reference: make your own copy") }
    }
}

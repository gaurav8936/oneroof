import XCTest
import SwiftUI
import AppKit
@testable import OneRoofWorkbench
@testable import OneRoofCore

/// LAB-2714 · LAB-2715 · Trials T3e/T3f · The hard Save-as-live hold, in the Factory, on a writable copy of Acme with one
/// stored run of everything (the last passing paths):
///   - a breaking edit to docket-change-to-action (the interpreter's wire to the router sent straight to review) makes
///     r01, a must-pass story crossing it, fail: Save as live is held and the recipe file is untouched;
///   - Save draft goes through (to `.oneroof/drafts/`), never held;
///   - undoing the break and re-running releases the hold, and the save is written;
///   - a signed "accept new behaviour" releases it too, rewriting r01's probes and appending `accepted:`;
///   - a changed outcome is not held: "Save and accept n differences" writes the signed baseline and saves.
@MainActor
final class HoldTests: XCTestCase {
    var tmp = ""
    var runs = ""
    var root: String { tmp + "/acme" }
    let recipe = "recipes/docket-change-to-action.yaml"

    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("hold-\(UUID().uuidString)").path
        runs = tmp + "/trial-runs"
        try FileManager.default.createDirectory(atPath: runs, withIntermediateDirectories: true)
        try FileManager.default.copyItem(atPath: AcmeFacts.t5Reference, toPath: root)   // T3's hand counts
        try setFile("system.yaml", "\"read_only\": true", "\"read_only\": false")
        // One stored run of everything: the paths "crossing the change" is worked out from.
        let p = try SystemProject.load(root)
        let scen = ScenarioCodec.load(p).scenarios
        var suite = ScenarioRunner(project: p).run(scen)
        Baselines.compare(&suite, project: p)
        XCTAssertEqual(suite.passed, scen.count, "Acme passes before the edit")
        try RunStore(project: p, base: runs).store(suite, project: p, scenarios: scen, trigger: "test · all")
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(atPath: tmp) }

    func setFile(_ file: String, _ from: String, _ to: String) throws {
        let f = root + "/" + file
        let text = try String(contentsOfFile: f, encoding: .utf8)
        XCTAssertTrue(text.contains(from), "\(file) says \(from)")
        try text.replacingOccurrences(of: from, with: to).write(toFile: f, atomically: true, encoding: .utf8)
    }

    func designer(_ rel: String) throws -> (WorkbenchModel, SaveAsLiveModel) {
        let m = try WorkbenchModel.designer(recipe: URL(fileURLWithPath: root + "/" + rel))
        let h = try XCTUnwrap(m.attachSaveAsLive(base: runs), "a recipe of a system project gets Save as live")
        h.synchronous = true
        return (m, h)
    }

    /// The break: the interpreter's wire to the router goes straight to the review gate.
    func breakIt(_ m: WorkbenchModel) {
        m.retarget("interpreter>router", to: "review")
        XCTAssertTrue(m.isDirty, m.message ?? "the edit took")
    }

    func bytes(_ rel: String) -> Data? { FileManager.default.contents(atPath: root + "/" + rel) }

    func testAFailingMustPassSetHoldsSaveAsLiveInTheFactoryAndSaveDraftGoesThrough() throws {
        let (m, h) = try designer(recipe)
        let before = bytes(recipe)
        breakIt(m)
        h.saveAsLive()
        let v = try XCTUnwrap(h.verdict)
        XCTAssertEqual(v.state, .held, v.message)
        XCTAssertTrue(h.isHeld)
        XCTAssertTrue(v.failing.map(\.id).contains("r01-go166-rule-change"), v.failing.map(\.line).joined(separator: "\n"))
        XCTAssertTrue(v.sets.contains("Smoke") && v.sets.contains("Regression"), "\(v.sets)")
        XCTAssertFalse(v.crossing.keys.contains("r03-obligation-lookup"), "a story that never runs this recipe is not crossed")
        XCTAssertTrue(v.message.hasPrefix("Save as live is held"), v.message)
        XCTAssertEqual(bytes(recipe), before, "a held save writes nothing live")
        XCTAssertTrue(m.isDirty, "the edit is kept")
        // The check is a stored run like any other, named for the place.
        let stored = try RunStore(project: try SystemProject.load(root), base: runs).load(try XCTUnwrap(v.run))
        XCTAssertTrue(stored.trigger.hasPrefix("Save as live · Factory · \(recipe)"), stored.trigger)
        XCTAssertTrue(stored.set.hasPrefix("hold · "), stored.set)
        XCTAssertGreaterThan(stored.failed, 0)

        // Save draft is never held.
        h.saveDraft()
        XCTAssertEqual(h.draftSaved, [".oneroof/drafts/\(recipe)"])
        XCTAssertNotNil(SaveDrafts.read(recipe, project: root))
        XCTAssertEqual(bytes(recipe), before, "a draft never touches the live file")
        // A Designer opened again offers the draft back as an unsaved edit.
        let again = try WorkbenchModel.designer(recipe: URL(fileURLWithPath: root + "/" + recipe))
        again.projectPath = root
        XCTAssertTrue(again.openSavedDraft())
        XCTAssertTrue(again.isDirty)
        let ends = { (g: Graph) in Set(g.wires.map { "\($0.from.block)>\($0.to.block)" }) }
        XCTAssertEqual(ends(again.graph), ends(m.graph), "the draft holds the break")
        XCTAssertTrue(ends(again.graph).contains("interpreter>review"))
    }

    func testAPassingReRunReleasesTheHold() throws {
        let (m, h) = try designer(recipe)
        let before = bytes(recipe)
        breakIt(m)
        h.saveAsLive()
        XCTAssertTrue(h.isHeld, h.message ?? "")
        // The fix: undo the break, then make a harmless edit so there is something to save.
        m.undo()
        m.setRetries("matcher", 2)
        XCTAssertTrue(m.isDirty)
        h.recheck()
        XCTAssertFalse(h.isHeld, h.message ?? "")
        XCTAssertNil(h.verdict, "released and saved")
        XCTAssertTrue(h.message?.hasPrefix("Saved as live") ?? false, h.message ?? "")
        XCTAssertNotEqual(bytes(recipe), before, "the fixed change is live")
        XCTAssertFalse(m.isDirty)
    }

    func testASignedAcceptanceReleasesTheHoldAndWritesAccepted() throws {
        let (m, h) = try designer(recipe)
        // The new behaviour: the router's wire to review now also takes an escalation. r01's wire probe
        // (`{from: router, to: review, when: {output: result, equals: ok}}`) breaks; who answers does not change.
        m.setCondition("router>review", .outputIn("result", ["ok", "escalate"]))
        XCTAssertTrue(m.isDirty, m.message ?? "the edit took")
        h.saveAsLive()
        XCTAssertTrue(h.isHeld, h.message ?? "")
        let story = "trials/scenarios/r01-go166-rule-change.yaml"
        let storyBefore = try XCTUnwrap(bytes(story))
        // Unsigned or with a name: refused, still held.
        h.signer = "Jane Smith"; h.note = "the router hands escalations to review too"
        h.acceptNewBehaviourAndSave()
        XCTAssertTrue(h.isHeld)
        XCTAssertTrue(h.message?.contains("is not an id in team.yaml") ?? false, h.message ?? "")
        XCTAssertEqual(bytes(story), storyBefore)
        // Signed with a team id: the probes say what the system now does, and the save goes through.
        h.signer = "rev-acme-gc-reg"
        h.acceptNewBehaviourAndSave()
        XCTAssertFalse(h.isHeld, (h.message ?? "") + "\n" + h.lines.joined(separator: "\n"))
        XCTAssertTrue(h.message?.hasPrefix("Saved as live") ?? false, h.message ?? "")
        XCTAssertEqual(bytes(recipe).map { String(decoding: $0, as: UTF8.self).contains("\"escalate\"") }, true)
        let after = String(decoding: try XCTUnwrap(bytes(story)), as: UTF8.self)
        XCTAssertTrue(after.contains("accepted:"), after)
        let entry = try XCTUnwrap(try ProjectYAML.parse(after)["accepted"]?.array.last)
        XCTAssertEqual(entry["by"]?.string, "rev-acme-gc-reg")
        XCTAssertEqual(entry["note"]?.string, "the router hands escalations to review too")
        XCTAssertFalse(entry["was"]?.array.isEmpty ?? true)
        XCTAssertTrue(h.lines.contains { $0.hasPrefix("accepted new behaviour of r01-go166-rule-change, signed rev-acme-gc-reg") }, h.lines.joined(separator: "\n"))
    }

    func testAChangedResultOffersSaveAndAcceptDifferencesInsteadOfHolding() throws {
        // r03's baseline says another dollar figure, so its next run is *changed* (every probe holds).
        let bfile = root + "/trials/.baseline/r03-obligation-lookup.json"
        var b = try JSONDecoder().decode(Baseline.self, from: Data(contentsOf: URL(fileURLWithPath: bfile)))
        b.outcome.usd += 1
        try b.json.write(to: URL(fileURLWithPath: bfile))
        let rel = "recipes/obligation-lookup.yaml"
        let (m, h) = try designer(rel)
        let before = bytes(rel)
        m.setRetries("lookup", 2)
        h.saveAsLive()
        let v = try XCTUnwrap(h.verdict)
        XCTAssertEqual(v.state, .changed, v.message)
        XCTAssertFalse(h.isHeld, "changed never holds (Q6)")
        XCTAssertTrue(h.offersAccept)
        XCTAssertEqual(v.changed.map(\.id), ["r03-obligation-lookup"])
        XCTAssertEqual(v.acceptLabel, "Save and accept 1 difference")
        XCTAssertEqual(bytes(rel), before, "nothing written until the person picks")
        h.signer = "rev-acme-gc-reg"; h.note = "the new price is right"
        h.saveAndAcceptDifferences()
        XCTAssertNil(h.verdict)
        XCTAssertNotEqual(bytes(rel), before, "saved")
        let nb = try XCTUnwrap(try Baselines.load(try SystemProject.load(root), "r03-obligation-lookup"))
        XCTAssertEqual(nb.acceptedBy, "rev-acme-gc-reg")
        XCTAssertEqual(nb.note, "the new price is right")
        XCTAssertNotEqual(nb.outcome.usd, b.outcome.usd, "the accepted baseline is the new outcome")
    }

    func testAChangeNoMustPassSetCrossesGoesStraightThrough() throws {
        let (m, h) = try designer("recipes/obligation-lookup.yaml")
        // A project with no suites.yaml has no must-pass set: nothing holds, and the save says so.
        try FileManager.default.removeItem(atPath: root + "/trials/suites.yaml")
        m.setRetries("lookup", 3)
        h.saveAsLive()
        XCTAssertNil(h.verdict)
        XCTAssertTrue(h.message?.hasPrefix("Saved as live") ?? false, h.message ?? "")
    }

    func testTheReadOnlyReferenceGetsNoSaveAsLive() throws {
        let m = try WorkbenchModel.designer(recipe: URL(fileURLWithPath: WorkbenchSnapshotTests.reference + "/" + recipe), readOnly: true)
        XCTAssertNil(m.attachSaveAsLive(base: runs))
    }

    // MARK: Snapshots of the hold bar

    func testHoldBarSnapshotsHeldAndChanged() throws {
        let (m, h) = try designer(recipe)
        breakIt(m)
        h.saveAsLive()
        h.signer = "rev-acme-gc-reg"; h.note = "the router step is gone on purpose"
        for theme in [ThemeName.daylight, .midnight] {
            let t = theme.tokens
            try T3Snapshots.render(SaveAsLiveBar(model: h, interactive: false).environment(\.wbTheme, t).background(t.window.color),
                                   "t3-hold-bar-held-\(theme == .daylight ? "light" : "dark")", size: CGSize(width: 1100, height: 300))
        }
    }
}

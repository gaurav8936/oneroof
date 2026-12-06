import XCTest
@testable import OneRoofWorkbench
@testable import OneRoofCore

/// LAB-2567 · LAB-2763 · Trials T3c in the places, on a writable copy of Acme with one stored run of everything:
///   - a Save as live in the Factory tells the project's on-save runner, which stores one `on_save` run of only the
///     crossing stories, and the header badge model shows it (green, not grey);
///   - an edit made outside every place (another editor) is handed to the runner by the badge's poll, once;
///   - Intake and Agents offer a saved draft back when the place opens again, the way the Factory does.
@MainActor
final class OnSavePlacesTests: XCTestCase {
    var tmp = ""
    var runs = ""
    var root: String { tmp + "/acme" }

    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("onsave-places-\(UUID().uuidString)").path
        runs = tmp + "/trial-runs"
        try FileManager.default.createDirectory(atPath: runs, withIntermediateDirectories: true)
        try FileManager.default.copyItem(atPath: WorkbenchSnapshotTests.reference, toPath: root)
        try setFile("system.yaml", "\"read_only\": true", "\"read_only\": false")
        let p = try SystemProject.load(root)
        let scen = ScenarioCodec.load(p).scenarios
        // The save-triggered sets (Smoke, Regression): the fault stories run nightly, and three of them are filed
        // findings that fail on purpose (T6), so they stay out of the base run the badge starts from.
        let suites = try XCTUnwrap(try TrialSuites.load(p))
        let onSave = Set(suites.onSaveSets.flatMap { suites.members($0.id, scenarios: scen, folders: TrialSuites.storyFolders(p)) })
        var suite = ScenarioRunner(project: p).run(scen.filter { onSave.contains($0.id) })
        Baselines.compare(&suite, project: p)
        XCTAssertEqual(suite.runs.filter(ImpactPlanner.passing).count, onSave.count, "the save-triggered sets pass before any edit")
        try RunStore(project: p, base: runs).store(suite, project: p, scenarios: scen, trigger: "test · all")
    }
    override func tearDownWithError() throws {
        OnSaveRunners.shared.remove(root)
        try? FileManager.default.removeItem(atPath: tmp)
    }

    func setFile(_ file: String, _ from: String, _ to: String) throws {
        let f = root + "/" + file
        let text = try String(contentsOfFile: f, encoding: .utf8)
        XCTAssertTrue(text.contains(from), "\(file) says \(from)")
        try text.replacingOccurrences(of: from, with: to).write(toFile: f, atomically: true, encoding: .utf8)
    }

    /// Spins the main run loop until `done` or the timeout (the runner's finish hops to the main thread).
    func spin(_ timeout: TimeInterval = 60, until done: () -> Bool) {
        let end = Date().addingTimeInterval(timeout)
        while !done() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }

    func testASaveAsLiveInTheFactoryRunsTheCrossingStoriesOnSaveAndTheBadgeStaysFresh() throws {
        let runner = OnSaveRunner(root: root, base: runs, debounce: 0.2, prime: false)
        runner.primeNow()
        OnSaveRunners.shared.register(runner)
        let badge = TrialsBadgeModel(root: root, base: runs, onSave: runner)
        badge.refresh()
        XCTAssertEqual(badge.badge.tone, .green)

        let recipe = "recipes/obligation-lookup.yaml"
        let m = try WorkbenchModel.designer(recipe: URL(fileURLWithPath: root + "/" + recipe))
        let h = try XCTUnwrap(m.attachSaveAsLive(base: runs))
        h.synchronous = true
        m.setRetries("lookup", 2)
        XCTAssertTrue(m.isDirty, m.message ?? "")
        h.saveAsLive()
        XCTAssertFalse(m.isDirty, h.message ?? "saved")
        // Right after the save the badge is not grey: it says checking until the on-save run lands.
        badge.refresh()
        XCTAssertNotEqual(badge.badge.tone, .grey, badge.badge.text)
        XCTAssertTrue(runner.waitUntilIdle(timeout: 60))
        spin { badge.badge.run == runner.results.last?.run }
        let res = try XCTUnwrap(runner.results.last)
        XCTAssertEqual(res.state, .stored, res.message)
        XCTAssertEqual(Set(res.ran), ["r03-obligation-lookup", "r12-filing-deadline-lookup", "route-int134-obligation-and-deadline", "variant-r12-compliance-escalates-to-deputy"], "only the stories that pass the lookup step (four since Trials T3g)")
        XCTAssertEqual(res.facts?.places.first, "Factory", "the place's own save comes first: \(res.facts?.files ?? [])")
        XCTAssertEqual(badge.badge.tone, .green, badge.badge.help)
        XCTAssertFalse(badge.badge.text.contains("checking"), badge.badge.text)
        XCTAssertEqual(runner.results.filter { $0.state == .stored }.count, 1, "one stored run for the save (a poll may at most cancel and replace a just-started job under load)")
    }

    func testAnEditMadeOutsideThePlacesIsHandedToTheRunnerOnce() throws {
        let runner = OnSaveRunner(root: root, base: runs, debounce: 0.2, prime: false)
        runner.primeNow()
        let badge = TrialsBadgeModel(root: root, base: runs, onSave: runner)
        badge.refresh()
        try setFile("recipes/obligation-lookup.yaml", "\"after\": \"72h\"", "\"after\": \"48h\"")
        badge.refresh()
        badge.refresh()   // the same change seen twice is handed once
        XCTAssertTrue(runner.waitUntilIdle(timeout: 60))
        spin { badge.badge.run == runner.results.last?.run }
        XCTAssertEqual(runner.results.filter { $0.state == .stored }.count, 1)
        XCTAssertEqual(runner.results.last?.facts?.places, ["files changed"])
        XCTAssertEqual(badge.badge.tone, .green, badge.badge.help)
    }

    // MARK: Drafts offered back

    func testIntakeOffersItsSavedDraftBackWhenItOpensAgain() throws {
        let m = try IntakeBuildModel(project: root)
        let h = try XCTUnwrap(m.attachSaveAsLive(base: runs))
        h.synchronous = true
        XCTAssertTrue(m.setThreshold("reg_change_assess", 0.9), m.message ?? "")
        let pending = try m.pendingChanges()
        XCTAssertFalse(pending.isEmpty)
        let liveBefore = FileManager.default.contents(atPath: root + "/intake/intents.json")
        h.saveDraft()
        XCTAssertFalse(h.draftSaved.isEmpty)
        XCTAssertEqual(FileManager.default.contents(atPath: root + "/intake/intents.json"), liveBefore, "a draft never touches the live file")

        let again = try IntakeBuildModel(project: root)
        again.attachSaveAsLive(base: runs)
        XCTAssertFalse(again.isDirty)
        let took = again.openSavedDrafts()
        XCTAssertEqual(Set(took), Set(pending.keys))
        XCTAssertTrue(again.isDirty)
        XCTAssertEqual(try again.pendingChanges(), pending, "the draft comes back byte for byte")
        XCTAssertEqual(again.board.cards.first { $0.id == "reg_change_assess" }?.threshold, 0.9)
        XCTAssertTrue(again.message?.hasPrefix("Opened the saved draft") ?? false, again.message ?? "")
        again.undo()
        XCTAssertFalse(again.isDirty, "one undo step")
        // No draft: nothing changes.
        let fresh = try IntakeBuildModel(project: try { () throws -> String in
            let c = tmp + "/clean"; try FileManager.default.copyItem(atPath: WorkbenchSnapshotTests.reference, toPath: c); return c }())
        XCTAssertEqual(fresh.openSavedDrafts(), [])
    }

    func testIntakeOffersAGateDraftBackToo() throws {
        let m = try IntakeBuildModel(project: root)
        let h = try XCTUnwrap(m.attachSaveAsLive(base: runs))
        let check = try XCTUnwrap(m.strip.checks.first { !$0.isBuiltIn } ?? m.strip.checks.first)
        XCTAssertTrue(m.setMode(check.id, check.mode == .note ? .hold : .note), m.message ?? "")
        XCTAssertTrue(m.gateChanged)
        let pending = try m.pendingChanges()
        h.saveDraft()
        let again = try IntakeBuildModel(project: root)
        XCTAssertEqual(again.openSavedDrafts(), [InputGateStrip.file])
        XCTAssertTrue(again.gateChanged)
        XCTAssertEqual(try again.pendingChanges(), pending)
    }

    func testAgentsOfferTheirSavedDraftBackWhenTheyOpenAgain() throws {
        let m = try AgentBuilderModel(project: root, agent: "warrant-writer")
        let h = try XCTUnwrap(m.attachSaveAsLive(base: runs))
        h.synchronous = true
        XCTAssertTrue(m.pick("moonshot/kimi-k3"), m.message ?? "")   // the agent file and the recipe it plays in
        XCTAssertTrue(m.drop("harness:Claude Code CLI"))
        let pending = try m.builder.pendingChanges()
        XCTAssertGreaterThanOrEqual(pending.count, 1)
        h.saveDraft()

        let again = try AgentBuilderModel(project: root, agent: "warrant-writer")
        again.attachSaveAsLive(base: runs)
        let took = again.openSavedDraft()
        XCTAssertEqual(Set(took), Set(pending.keys), "\(took)")
        XCTAssertTrue(again.builder.dirty)
        XCTAssertEqual(again.slots[.model]?.value, "moonshot/kimi-k3")
        XCTAssertEqual(again.slots[.harness]?.value, "Claude Code CLI")
        XCTAssertEqual(try again.builder.pendingChanges(), pending, "the draft comes back byte for byte")
        again.undo()
        XCTAssertFalse(again.builder.dirty, "one undo step")

        // Another agent opened in the same place gets no draft of this one; switching back offers it again.
        again.open("numbers-guard")
        XCTAssertFalse(again.builder.dirty)
        again.open("warrant-writer")
        XCTAssertTrue(again.builder.dirty, "switching back to the agent offers its draft again")
    }
}

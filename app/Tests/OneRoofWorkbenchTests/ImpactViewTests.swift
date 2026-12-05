import XCTest
import SwiftUI
import AppKit
@testable import OneRoofWorkbench
@testable import OneRoofCore

/// LAB-2718 · LAB-2719 · LAB-2720 · LAB-2567 · Trials T4b–T4d in the workbench, on real Acme files:
/// - the Impact page for the intake threshold 0.85 → 0.80 handed over by Intake (r03 worse, the honest reading, the
///   travel graph, the sweep), light and dark;
/// - the run-bar panel in the Factory while a recipe edit is unsaved (≤ 2 s from the edit to the line), light and dark;
/// - the panel waits for the last edit and the next edit cancels the one before; a save clears it.
/// Snapshots go to `app/build/test-artifacts/trials/` (gitignored).
@MainActor
final class ImpactViewTests: XCTestCase {
    static var reference: String { AcmeFacts.t5Reference }   // T4's hand counts
    let views = TrialsPlaceViewTests()
    let factory = FactoryBuildViewTests()

    var tmp = ""
    var runs = ""
    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("impact-view-\(UUID().uuidString)").path
        runs = tmp + "/trial-runs"
        try FileManager.default.createDirectory(atPath: runs, withIntermediateDirectories: true)
        ImpactHandOffs.latest = [:]
    }
    override func tearDownWithError() throws {
        ImpactHandOffs.latest = [:]
        try? FileManager.default.removeItem(atPath: tmp)
    }

    /// A writable Acme copy with one clean stored run (so paths come from a stored run, as in the app).
    func acme() throws -> String {
        let root = tmp + "/acme"
        try FileManager.default.copyItem(atPath: Self.reference, toPath: root)
        try views.setFile(root, "system.yaml", "\"read_only\": true", "\"read_only\": false")
        let p = try SystemProject.load(root)
        var s = ScenarioRunner(project: p).run(ScenarioCodec.load(p).scenarios)
        Baselines.compare(&s, project: p)
        _ = try RunStore(project: p, base: runs).store(s, project: p, scenarios: ScenarioCodec.load(p).scenarios, trigger: "test")
        return root
    }

    func thresholdPending(_ root: String, _ t: Double = 0.80) throws -> [String: JSONValue] {
        let p = try SystemProject.load(root)
        let f = ImpactPlanner.controlsFile(p)
        return [f: p.files[f]!.setting(["intent_threshold": .number(t)])]
    }

    // MARK: The page

    func testTheImpactPageForTheThresholdChangeLightAndDark() throws {
        let root = try acme()
        ImpactHandOffs.set(ImpactHandOff(projectRoot: root, place: "Intake", pending: try thresholdPending(root),
                                         at: ISO8601DateFormatter().date(from: "2026-12-05T12:41:00Z")!, revert: {}))
        let m = TrialsPlaceModel(projectRoot: root, base: runs)
        m.load()
        XCTAssertNil(TrialsTab.impact.comes, "Impact is built (T4)")
        m.tab = .impact
        m.openImpact(sync: true)
        let page = try XCTUnwrap(m.impactPageModel)
        let r = try XCTUnwrap(page.preview)
        XCTAssertEqual(page.source, .handed(place: "Intake", at: ISO8601DateFormatter().date(from: "2026-12-05T12:41:00Z")!, who: nil))
        XCTAssertEqual(page.title, "You changed one thing in Intake. Here is what it did to the whole system.")
        XCTAssertEqual(r.row("r03-obligation-lookup")?.verdict, .worse)
        XCTAssertTrue(r.pathsSource.hasPrefix("stored run #1"), r.pathsSource)
        XCTAssertFalse(r.net.canTell)
        XCTAssertNotNil(page.saveRefusal, "a worse scenario holds Save")
        XCTAssertTrue(page.canRevert)
        XCTAssertEqual(page.suggestion, 0.83, "halfway back until the sweep has a better value")
        XCTAssertEqual(page.sweepKey, "intent_threshold")

        page.runSweep(sync: true)
        let s = try XCTUnwrap(page.sweep)
        XCTAssertEqual(s.columns.map(\.value), [0.68, 0.72, 0.76, 0.8, 0.84, 0.88])
        XCTAssertEqual(s.columns.first { $0.value == 0.84 }?.passed, s.columns.first?.total, "0.84 keeps r03 right")
        XCTAssertEqual(page.suggestion, 0.84, "the sweep's best value nearest the change")
        XCTAssertEqual(RunStore(project: try SystemProject.load(root), base: runs).numbers().count, 1 + 6, "a stored run per value")

        for theme in [ThemeName.daylight, .midnight] {
            try views.render(TrialsPlaceView(model: m, theme: theme, snapshot: true), "trials-11-impact-\(theme.isDark ? "dark" : "light")",
                             size: CGSize(width: 1440, height: 1240))
        }

        // Try another value: 0.84 instead, not saved; r03 is the same again.
        page.tryValue(0.84, sync: true)
        XCTAssertEqual(page.tried, 0.84)
        XCTAssertEqual(page.preview?.row("r03-obligation-lookup")?.verdict, .same)
        XCTAssertNil(page.saveRefusal)
        XCTAssertEqual(try SystemProject.load(root).controlDefaults["intent_threshold"]?.double, 0.85, "nothing written yet")
        // Save and accept writes the tried value; nothing was changed, so nothing is accepted.
        page.signer = "rev-acme-dir-compliance"
        page.saveAndAccept()
        XCTAssertEqual(try SystemProject.load(root).controlDefaults["intent_threshold"]?.double, 0.84, page.message ?? "")
        XCTAssertTrue(page.message?.contains("signed by rev-acme-dir-compliance") ?? false, page.message ?? "")
        XCTAssertNil(ImpactHandOffs.get(root), "the hand-off is used up")
    }

    func testWithNoChangeThePageSaysWhereAChangeWouldShow() throws {
        let root = try acme()
        let page = ImpactPageModel(projectRoot: root, storeBase: runs)
        page.load(sync: true)
        XCTAssertEqual(page.source, .none)
        XCTAssertEqual(page.preview?.line, "no change pending")
        XCTAssertTrue(page.title.hasPrefix("Nothing has changed"))
        XCTAssertNotNil(page.saveRefusal)
        XCTAssertFalse(page.canRevert)
    }

    // MARK: The run-bar panel

    func testTheFactoryRunBarPanelLightAndDark() throws {
        let root = try acme()
        let url = URL(fileURLWithPath: root + "/recipes/docket-change-to-action.yaml")
        let size = CGSize(width: 1440, height: 960)
        let w = try factory.designer(url, size: size)
        XCTAssertTrue(w.impactPending.isEmpty || !w.isDirty)
        // An approval no longer creates the tracker task: the write after the gate is gone.
        w.setAnswerTarget("review", answer: "approve", to: "finish")
        XCTAssertTrue(w.isDirty)
        let pending = w.impactPending
        XCTAssertEqual(Array(pending.keys), ["recipes/docket-change-to-action.yaml"])
        XCTAssertEqual(w.impactProjectRoot.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path }, URL(fileURLWithPath: root).resolvingSymlinksInPath().path)

        let panel = ImpactPanelModel(projectRoot: root, place: "Factory", storeBase: runs)
        // LAB-2768: the median of 3 previews (the first one is the state checked below).
        var times: [Double] = []
        for _ in 0..<3 { let t0 = Date(); panel.previewNow(pending); times.append(Date().timeIntervalSince(t0)) }
        let secs = times.sorted()[1]
        XCTAssertEqual(panel.state, .ready)
        let p = try XCTUnwrap(panel.preview)
        XCTAssertLessThanOrEqual(p.rows.count, 11, "Trials T3g: the docket change crosses 11 stories, one over the budget's 10, held to the same 2 s")
        PerfBudget.check(secs, le: 2.0, "the panel's line after the edit, debounce aside (median of 3, s)")
        XCTAssertTrue(Set(p.selected.keys).isSubset(of: ["r01-go166-rule-change", "r02-go174-webhook-rule-change", "wait-r01-gc-away-to-deputy", "r01-matcher-times-out",
                                                         "thread-r01-resubmitted-duplicate", "thread-r01-docket-follow-up-deadline", "variant-int016-bess-vp-rates",
                                                         "variant-r01-gc-rejects", "variant-r02-vp-asset-escalates-to-deputy",
                                                         "writes-int002-webhook-warrant-in-budget", "writes-r02-corrected-no-tracker-task"]))
        XCTAssertGreaterThan(p.count(.worse) + p.count(.changed), 0, panel.line)
        XCTAssertTrue(panel.line.contains("scenario"), panel.line)
        XCTAssertNotNil(ImpactHandOffs.get(root), "the panel hands its change to the Impact page")
        let text = "Trials T4c panel, Factory, docket approve → finish: \(p.rows.count) re-run · \(String(format: "%.3f", secs)) s (debounce excluded) · \(panel.line)\n"
        try text.write(to: TrialsPlaceViewTests.out.appendingPathComponent("t4-panel-factory.txt"), atomically: true, encoding: .utf8)

        // The palette does not scroll in a snapshot, so the whole Designer is drawn tall enough for the run bar to show;
        // the close-up is the panel over the run bar alone.
        let tall = CGSize(width: 1440, height: 1500)
        for theme in [ThemeName.daylight, .midnight] {
            let suffix = theme.isDark ? "dark" : "light"
            try factory.render(factory.page(theme, tab: .designer) { WorkbenchView(model: w, theme: theme, snapshot: true) }
                .environment(\.impactPanelPreset, panel), tall, "../trials/trials-t4-factory-panel-\(suffix)")
            let t = theme.tokens
            try factory.render(VStack(spacing: 0) {
                ImpactPanelHost(projectRoot: root, place: "Factory", revision: 1, dirty: true, pending: { pending })
                DesignerRunBar(model: w)
            }
            .environment(\.impactPanelPreset, panel).environment(\.wbTheme, t).environment(\.colorScheme, t.isDark ? .dark : .light)
            .background(t.window.color), CGSize(width: 1440, height: 76), "../trials/trials-t4-factory-runbar-\(suffix)", minColours: 4)
        }
    }

    func testThePanelWaitsForTheLastEditAndTheNextEditCancels() throws {
        let root = try acme()
        let panel = ImpactPanelModel(projectRoot: root, place: "Intake", storeBase: runs)
        panel.debounce = 0.05
        panel.edited(try thresholdPending(root, 0.80))
        XCTAssertEqual(panel.state, .waiting)
        panel.edited(try thresholdPending(root, 0.84))   // the next edit, before the first ran
        let until = Date().addingTimeInterval(20)
        while panel.state != .ready && Date() < until { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        XCTAssertEqual(panel.state, .ready)
        XCTAssertEqual(panel.preview?.diff.parts.first?.after, "0.84", "only the newest edit is worked out")
        XCTAssertEqual(panel.preview?.count(.worse), 0)
        // Saving (or reverting) clears it.
        panel.clear()
        XCTAssertFalse(panel.visible)
        XCTAssertNil(ImpactHandOffs.get(root))
        // An empty pending set on a saved base is nothing pending.
        panel.edited([:])
        XCTAssertEqual(panel.state, .idle)
    }

    func testEachPlaceHandsOverWhatItHasPending() throws {
        let root = try acme()
        let intake = try IntakeBuildModel(project: root)
        XCTAssertTrue(intake.impactPending.isEmpty, "nothing pending in a fresh Intake")
        let agents = try AgentBuilderModel(project: root, agent: "numbers-guard")
        XCTAssertTrue(agents.impactPending.isEmpty, "nothing pending in a fresh agent")
        // The headless planner reads the Agents place's file the same way: a ports change walks upstream.
        let p = try SystemProject.load(root)
        let f = p.files.keys.first { $0.hasPrefix("agents/numbers-guard.") }!
        let edited = p.files[f]!.setting(["ports": .object(["inputs": .object(["pair_scores": "scores"])])])
        let d = ProjectDiff(before: ImpactSnapshot(project: p), after: ImpactSnapshot.overlay(p, pending: [f: edited]))
        XCTAssertEqual(d.reaching.first?.kind, .agentSlot)
        XCTAssertEqual(d.reaching.first?.seeds, ["docket-change-to-action/guard"])
        XCTAssertEqual(d.reaching.first?.upstream, ["docket-change-to-action/guard"])
    }
}

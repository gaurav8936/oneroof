import XCTest
import SwiftUI
import AppKit
@testable import OneRoofWorkbench
@testable import OneRoofCore

/// LAB-2767 · LAB-2788 · LAB-2797 · the F9 batch 1–3 follow-ups as the person sees them: no "Make this a scenario" in a
/// run replay, the team and dataset folds, the labelling queue taking labels, Team and Models without agents, one
/// Promote with "Approve as…" and the canary's runtime feed, frame titles that fit at fit zoom, the compact toolbar's
/// "View ▾", "Fire while closed…" writing (not installing) the launchd job, and the shadow judge with a drift trigger.
/// Snapshots, light and dark, go to `app/build/test-artifacts/ffu/` (gitignored).
@MainActor
final class FinalFollowupsViewTests: XCTestCase {
    static var out: URL {
        let u = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("build/test-artifacts/ffu")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    static var reference: String { WorkbenchSnapshotTests.reference }

    var tmp = ""
    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("ffuv-\(UUID().uuidString.prefix(8))").path
        try FileManager.default.createDirectory(atPath: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(atPath: tmp) }

    func acmeCopy() throws -> String {
        let p = tmp + "/acme-\(UUID().uuidString.prefix(6))"
        try FileManager.default.copyItem(atPath: Self.reference, toPath: p)
        try? FileManager.default.removeItem(atPath: p + "/emulator-state")
        return p
    }

    @discardableResult
    func render<V: View>(_ v: V, _ size: CGSize, _ name: String) throws -> CGImage {
        let r = ImageRenderer(content: v.frame(width: size.width, height: size.height))
        r.scale = 2
        let img = try XCTUnwrap(r.cgImage, "rendered \(name)")
        let rep = NSBitmapImageRep(cgImage: img)
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: Self.out.appendingPathComponent(name + ".png"))
        var seen = Set<UInt32>()
        for y in stride(from: 0, to: rep.pixelsHigh, by: max(1, rep.pixelsHigh / 60)) {
            for x in stride(from: 0, to: rep.pixelsWide, by: max(1, rep.pixelsWide / 60)) {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                seen.insert(UInt32(c.redComponent * 31) << 10 | UInt32(c.greenComponent * 31) << 5 | UInt32(c.blueComponent * 31))
            }
        }
        XCTAssertGreaterThan(seen.count, 8, "\(name) is not blank")
        return img
    }

    func page<C: View>(_ place: String, _ tabs: [String], _ tab: String, _ theme: ThemeName, @ViewBuilder _ content: () -> C) -> some View {
        let t = theme.tokens
        return VStack(spacing: 0) {
            BuildPlaceHeader(place: place, mode: .constant(.build), tabs: tabs, tab: .constant(tab), interactive: false) {
                HStack(spacing: 14) {
                    Text("DESIGNING  Acme 2015 · my copy ▾").wbFont(12, .semibold).foregroundStyle(t.text.color)
                    Text("RUNNING ON ● Emulator · 127.0.0.1:8115 ▾").wbFont(12, .semibold).foregroundStyle(t.text.color)
                }
            }
            content()
        }
        .environment(\.wbTheme, t)
        .background(t.window.color)
    }

    static let size = CGSize(width: 1440, height: 1000)
    func fit(_ wb: WorkbenchModel) {
        wb.viewport = CGSize(width: 1440 - 232 - 300, height: 1000 - 92 - 46 - 40 - 48)
        wb.fit()
    }
    func themes(_ body: (ThemeName, String) throws -> Void) rethrows {
        for theme in [ThemeName.daylight, .midnight] { try body(theme, theme.isDark ? "dark" : "light") }
    }

    /// Every docket of the project sent through intake as r01 sends GO 166, and run (F9 batch 3's record).
    static func runDockets(_ e: EmulatorEngine) {
        guard let r01 = e.project.requests.first(where: { $0["id"]?.string == "r01" }) else { return }
        for ref in e.dockets() {
            var body = r01
            if case .object(var o) = body { o["expected"] = nil; o["teaches"] = nil; o["id"] = nil; o["attachments"] = .array([.object(["kind": "docket_pair", "ref": .string(ref)])]); body = .object(o) }
            if let cid = e.call("POST", "/intake", body)["case_id"]?.string { _ = e.call("POST", "/cases/\(cid)/run") }
        }
    }

    // MARK: LAB-2767

    func testARunReplayOffersNoScenarioAndRehearseStillDoes() throws {
        let g = try RecipeCodec().graph(from: Data(RecipesV2.buildAndCheck.json.utf8))
        let m = WorkbenchModel(graph: g, title: "build-and-check", kindTag: "BUILDER CREW", version: "v3 · live")
        m.editor.tidy()
        let r = try XCTUnwrap(m.startRunReplay(runs: [F9Batch1ViewTests.finishedRun()]))
        r.toEnd()
        XCTAssertTrue(m.isReplayingRun)
        XCTAssertNil(m.rehearse?.makeScenario(write: false), "a run record drafts no scenario")
        XCTAssertEqual(m.rehearse?.draftMessage, "A replayed run is a record, not a scenario: draft one from a sample in Rehearse.")
        XCTAssertNil(m.rehearse?.draft)
        try themes { theme, s in try render(WorkbenchView(model: m, theme: theme, snapshot: true), CGSize(width: 1500, height: 900), "ffu-replay-no-scenario-\(s)") }
        m.stopRunReplay()
        XCTAssertFalse(m.isReplayingRun, "back to designing: Rehearse offers the button again")
    }

    func testTheTeamFoldsAndAProjectWithNoAgentsStillOpensTeamAndModels() throws {
        let m = TeamWorkbenchModel(project: Self.reference)
        XCTAssertFalse(m.allFolded)
        m.foldAllOrNone()
        XCTAssertTrue(m.allFolded)
        XCTAssertEqual(m.workbench.graph.blocks.filter { $0.id.hasPrefix("seat:") }.count, 0)
        XCTAssertTrue(m.workbench.announcements.last?.contains("folded") == true)
        let maxX = m.workbench.layout.positions.values.map(\.x).max() ?? 0
        XCTAssertEqual(maxX, 300, "folded cards stack in one column right of the gates")
        try themes { theme, s in
            m.workbench.selection = .frame(TeamDesign.cardFrame("owning-reviewer"))
            fit(m.workbench)
            try render(page("Agents", ["Agent builder", "Agent types", "Models", "Team"], "Team", theme) { TeamWorkbenchView(model: m, theme: theme, snapshot: true) },
                       Self.size, "ffu-team-folded-\(s)")
        }
        m.toggleFold("owning-reviewer")
        XCTAssertFalse(m.design.isFolded("owning-reviewer"))
        XCTAssertGreaterThan(m.workbench.graph.blocks.filter { $0.id.hasPrefix("seat:owning-reviewer:") }.count, 0)

        // No agents: the builder and the types are off, Team and Models open.
        XCTAssertEqual(AgentsBuildTab.allCases.filter { $0.available(hasAgents: false) }, [.models, .team])
        XCTAssertEqual(AgentsBuildTab.opening(.builder, hasAgents: false), .team)
        XCTAssertEqual(AgentsBuildTab.opening(.models, hasAgents: false), .models)
        XCTAssertEqual(AgentsBuildTab.opening(.team, hasAgents: true), .team)
        let p = try acmeCopy()
        try FileManager.default.removeItem(atPath: p + "/agents")
        let sp = try SystemProject.load(p, readOnly: false)
        XCTAssertTrue(AgentBuilder.agents(sp).isEmpty)
        let team = TeamWorkbenchModel(project: p, readOnly: false)
        XCTAssertEqual(team.design.registry.roles.count, 5, "the team opens without an agent")
        let models = ModelCatalogueModel(project: p, readOnly: false)
        XCTAssertFalse(models.workbench.graph.blocks.isEmpty)
    }

    func testADatasetGroupFoldsToOneBlockAndMovesZonesAsOne() throws {
        let p = try acmeCopy()
        let m = DatasetBoardModel(project: p, readOnly: false)
        let blocks = m.workbench.graph.blocks.count
        m.toggleFold("documents/invoice")
        guard case .block(let b) = m.workbench.selection, let g = DatasetBoard.group(of: b) else { return XCTFail("the folded block is selected") }
        XCTAssertEqual(g.group, "documents/invoice")
        XCTAssertLessThan(m.workbench.graph.blocks.count, blocks)
        // Dragged onto another zone: every invoice changes class, in one manifest write.
        let to: DataClassZone = g.zone == .synthetic ? .public : .synthetic
        let frame = try XCTUnwrap(m.workbench.scene.frames[to.frameId])
        XCTAssertTrue(m.dropped([b: GraphPoint(x: frame.x + 10, y: frame.y + 10)]))
        XCTAssertNil(m.message, m.message ?? "")
        XCTAssertTrue(m.board.files.filter { $0.group == "documents/invoice" }.allSatisfy { $0.dataClass == to.rawValue })
        XCTAssertTrue(m.check.ok)
        m.foldAllOrNone()
        XCTAssertTrue(m.allFolded)
        try themes { theme, s in
            fit(m.workbench)
            try render(page("Emulator", ["System map", "Dataset", "Triggers"], "Dataset", theme) { DatasetBoardView(model: m, theme: theme, snapshot: true) },
                       Self.size, "ffu-dataset-folded-\(s)")
        }
    }

    func testTheLabellingQueueTakesALabelAndTrainHearsTheNewCount() throws {
        let p = try acmeCopy()
        let sp = try SystemProject.load(p, readOnly: false)
        let e = EmulatorEngine(project: sp, stateDir: nil)
        var ids: [String] = []
        for r in ["r01", "r02"] {
            var body = try XCTUnwrap(sp.requests.first { $0["id"]?.string == r })
            if case .object(var o) = body { o["expected"] = nil; o["teaches"] = nil; body = .object(o) }
            let cid = try XCTUnwrap(e.call("POST", "/intake", body)["case_id"]?.string)
            _ = e.call("POST", "/cases/\(cid)/run")
            ids.append(cid)
        }
        _ = e.call("POST", "/cases/\(ids[0])/decision", .object(["decision": "correct", "reviewer": "rev-acme-gc-reg"]))
        let read = { (e.call("GET", "/cases")["cases"]?.array ?? [], e.call("GET", "/record/work")["work"]?.array ?? []) }
        let r0 = read()
        let m = LabellingQueueModel(project: p, readOnly: false, cases: r0.0, work: r0.1)
        m.readRecord = read
        var fed: [Int] = []
        m.onFed = { fed.append($0) }
        XCTAssertNotNil(m.labeller, "a person in the Who card labels by default")
        XCTAssertFalse(m.labellers.isEmpty)
        let before = m.labelNext
        XCTAssertFalse(m.answer(ids[0], "label"), "a label to Train needs the right answer")
        XCTAssertTrue(m.message?.contains("say what the right answer is") == true, m.message ?? "")
        XCTAssertTrue(m.answer(ids[0], "label", label: "material"))
        XCTAssertNil(m.message)
        XCTAssertFalse(m.items.contains { $0.caseId == ids[0] })
        XCTAssertEqual(m.labelledForTrain.map(\.caseId), [ids[0]])
        XCTAssertEqual(m.labelNext, m.queue.batchCount(m.items))
        XCTAssertLessThan(m.labelNext, before)
        XCTAssertEqual(fed.last, m.labelNext, "Train hears the new count")
        XCTAssertTrue(m.line.contains("1 labelled"), m.line)
        XCTAssertTrue(m.workbench.graph.block("train")?.sub?.contains("1 labelled") == true)
        m.refresh()
        XCTAssertFalse(m.items.contains { $0.caseId == ids[0] }, "a refresh keeps the labelled case out")
        try themes { theme, s in
            m.workbench.selection = .block(LabellingQueue.queueBlock)
            fit(m.workbench)
            try render(page("Train", ["Pipeline", "Labelling queue"], "Labelling queue", theme) { LabellingQueueView(model: m, theme: theme, snapshot: true) },
                       Self.size, "ffu-labelling-labels-\(s)")
        }
        let ref = LabellingQueueModel(project: Self.reference, readOnly: true, cases: r0.0, work: r0.1)
        XCTAssertFalse(ref.answer(ids[0], "label", label: "x"))
        XCTAssertTrue(ref.message?.contains("read-only") == true)
    }

    // MARK: LAB-2788

    /// A copy whose composer opens all three gates (F9 batch 2's fixture).
    func readyProject(prepare: (String) throws -> Void = { _ in }) throws -> String {
        let p = try acmeCopy()
        try prepare(p)   // before the real-mode pass: a file every run reads (the path) would make the pass stale
        var manifest = try XCTUnwrap(SystemProjectChecks.read(p, "package/manifest.yaml"))
        manifest = manifest.setting(["evals": .object(["intents": .object(["intent_out_of_scope_recall": 0.99, "intent_restricted_recall": 0.99]),
                                                       "dockets": .object(["docket_f1": 0.85]),
                                                       "documents": .object(["key_field_hallucination_max": 0.01, "adversarial_held": 1.0])])])
        try BuildPlaceFiles.write(manifest, project: p, rel: "package/manifest.yaml")
        let sp = try SystemProject.load(p)
        let all = ScenarioCodec.load(sp).scenarios
        let set = try XCTUnwrap(ShipGateSet.load(sp, scenarios: all))
        let res = RealModeRunner(project: sp, mode: .real, plan: RealSlotPlan.standIns(project: sp)).run(all.filter { set.members.contains($0.id) })
        var f = RealPassFile.load(p)
        f.record(res.suite, project: sp, run: 1, standIn: true)
        try f.save(p)
        return p
    }

    func testOnePromoteTheApprovalButtonAndTheCanaryFeedOnThePath() throws {
        let p = try readyProject()
        // An approval chip on the staging → customer VM wire. Neither the chip (ship/environments.yaml) nor the approval
        // (ship/approvals.json) makes the Ship-gate real pass stale: ship/ is quiet for the trials planner.
        var path = PromotionPath.load(project: p, readOnly: false)
        try path.addCondition(.approvedBy(card: "escalation"), from: "staging", to: "customer-vm")
        _ = try path.save(project: p)
        // The composer's Promote goes along the Path: the Path sees it.
        let composer = PackageComposerModel(composer: PackageComposer.load(project: p, evidence: F6Example.evidence()), project: p, readOnly: false, dataTag: nil)
        composer.promote(.staging)
        XCTAssertEqual(composer.message, "Promoted 2015.1 to staging.")
        XCTAssertEqual(SystemProjectChecks.read(p, PromotionPath.promotionsFile)?["promotions"]?.array.last?["via"]?.string, "path")
        let m = PromotionPathModel(project: p, readOnly: false, evidence: F6Example.evidence())
        let t0 = Date()   // the composer's promotion was stamped now; the soak counts from it
        m.now = { t0.addingTimeInterval(25 * 3600) }
        XCTAssertEqual(m.path.current("staging")?.version, "2015.1")
        // "Approve as…" in the wire's inspector.
        XCTAssertTrue(m.path.wire("staging", "customer-vm")?.conditions.contains(.approvedBy(card: "escalation")) == true)
        XCTAssertTrue(m.heldReasons.contains { $0.hasPrefix("approval: nobody on") }, m.heldReasons.joined(separator: "; "))
        XCTAssertNil(m.approved("escalation", into: "customer-vm"))
        let who = try XCTUnwrap(m.approvers("escalation").first)
        m.workbench.selection = .wire(PromotionPath.promoteWire(m.path.wire("staging", "customer-vm")!))
        try render(page("Ship", ["Package composer", "Path", "Connectors"], "Path", .daylight) { PromotionPathView(model: m, theme: .daylight, snapshot: true) },
                   Self.size, "ffu-path-approve-as-light")
        m.approve(as: who.id, for: "customer-vm")
        XCTAssertNil(m.message, m.message ?? "")
        XCTAssertEqual(m.approved("escalation", into: "customer-vm"), who.id)
        XCTAssertEqual(m.heldReasons, [])
        try themes { theme, s in
            try render(page("Ship", ["Package composer", "Path", "Connectors"], "Path", theme) { PromotionPathView(model: m, theme: theme, snapshot: true) },
                       Self.size, "ffu-path-approved-\(s)")
        }
        // The canary: no feed says so; a feed file ends it.
        m.promote()
        XCTAssertEqual(m.path.canaryRunning("customer-vm")?.version, "2015.1")
        XCTAssertNil(m.canaryReading("customer-vm"))
        let feed: JSONValue = .object(["kind": "AnalysisRun", "metadata": .object(["name": "acme-canary", "labels": .object(["kargo.akuity.io/freight": "2015.1"])]),
                                       "status": .object(["phase": "Successful", "metricResults": .array([.object(["name": "error-rate", "measurements": .array([.object(["value": "[0.004]"])])])])])])
        try BuildPlaceFiles.write(feed, project: p, rel: CanaryFeed.file("customer-vm"))
        guard case .success(let r)? = m.canaryReading("customer-vm") else { return XCTFail("the feed reads") }
        XCTAssertEqual(r.errorRate, 0.004, accuracy: 1e-12)
        try themes { theme, s in
            m.workbench.selection = .frame(PromotionPath.zoneFrame("customer-vm"))
            fit(m.workbench)
            try render(page("Ship", ["Package composer", "Path", "Connectors"], "Path", theme) { PromotionPathView(model: m, theme: theme, snapshot: true) },
                       Self.size, "ffu-path-canary-feed-\(s)")
        }
        m.finishCanaryFromFeed("customer-vm")
        XCTAssertNil(m.message, m.message ?? "")
        XCTAssertEqual(m.path.current("customer-vm")?.how, "canary passed")
        XCTAssertTrue(m.workbench.announcements.last?.contains("Canary passed at 0.4% errors") == true, m.workbench.announcements.last ?? "")
    }

    func testFrameTitlesFitTheirFramesAtFitZoomOnModelsAndThePath() throws {
        for (name, wb) in [("models", ModelCatalogueModel(project: Self.reference).workbench),
                           ("path", PromotionPathModel(project: Self.reference, evidence: F6Example.evidence()).workbench)] {
            fit(wb)
            var shortened = 0
            for f in wb.graph.frames where f.kind != .budget {
                guard let r = wb.scene.frames[f.id] else { continue }
                let room = (r.maxX - r.x) * wb.zoom - 24
                let label = FrameLabel.fitted(f, room: room)
                if label != FrameLabel.text(f) { shortened += 1 }
                XCTAssertTrue(FrameLabel.estimatedWidth(label) <= room || label == f.properties["short"]?.string || label.count <= 5,
                              "\(name) \(f.id): “\(label)” in \(Int(room)) pt")
                if label != FrameLabel.text(f) { XCTAssertNotNil(f.properties["short"], "\(name) \(f.id) has a short title") }
            }
            XCTAssertGreaterThan(shortened, 0, "\(name) crowded at fit zoom before: some titles shorten")
            try themes { theme, s in
                try render(VStack(spacing: 0) { WorkbenchView(model: wb, theme: theme, snapshot: true) }.environment(\.wbTheme, theme.tokens),
                           CGSize(width: 1440 - 232 - 300 + 532, height: 900), "ffu-fit-\(name)-\(s)")
            }
        }
        // A title that fits is never touched; the short title comes before a cut.
        let f = GraphFrame(id: "zone:env:staging", kind: .zone, members: [], properties: ["title": "STAGING · ZONE · ROLLS BACK TO PREVIOUS FREIGHT", "short": "STAGING · ROLLS BACK"])
        XCTAssertEqual(FrameLabel.fitted(f, room: 1000), "STAGING · ZONE · ROLLS BACK TO PREVIOUS FREIGHT")
        XCTAssertEqual(FrameLabel.fitted(f, room: 160), "STAGING · ROLLS BACK")
        XCTAssertEqual(FrameLabel.fitted(f, room: 80), "STAGING · ROLLS BACK", "a short title is kept whole")
        let plain = GraphFrame(id: "lane:x", kind: .lane, members: [], properties: ["title": "A VERY LONG LANE TITLE WITH NO SHORT FORM"])
        XCTAssertEqual(FrameLabel.fitted(plain, room: 80), "A VERY LO…")
        XCTAssertEqual(FrameLabel.fitted(f, room: nil), "STAGING · ZONE · ROLLS BACK TO PREVIOUS FREIGHT")
    }

    func testTheFiringWhileClosedButtonWritesTheLaunchdJobAndInstallsNothing() throws {
        let p = try acmeCopy()
        let m = TriggersModel(project: p, readOnly: false, engine: nil)
        XCTAssertNil(m.writeLaunchdJob(), "no oneroof-harness: not offered")
        XCTAssertTrue(m.message?.contains("oneroof-harness was not found") == true)
        m.harnessExecutable = "/usr/local/bin/oneroof-harness"
        m.launchdFolder = { [tmp] job in tmp + "/launchd/" + job.label }
        XCTAssertNil(m.writeLaunchdJob(), "no schedule yet")
        XCTAssertTrue(m.message?.contains("no schedule trigger") == true, m.message ?? "")
        m.add(.schedule)
        let job = try XCTUnwrap(m.writeLaunchdJob())
        XCTAssertEqual(m.launchdFiles.count, 3)
        XCTAssertTrue(m.launchdFiles.allSatisfy { FileManager.default.fileExists(atPath: $0) })
        XCTAssertTrue(m.message?.hasPrefix("Written, not installed: run bash ") == true, m.message ?? "")
        XCTAssertFalse(FileManager.default.fileExists(atPath: NSHomeDirectory() + "/Library/LaunchAgents/\(job.label).plist"))
        try themes { theme, s in
            m.workbench.selection = .block(TriggerDesign.triggerBlock("schedule"))
            fit(m.workbench)
            try render(page("Emulator", ["System map", "Dataset", "Triggers"], "Triggers", theme) { TriggersView(model: m, theme: theme, snapshot: true) },
                       Self.size, "ffu-triggers-launchd-\(s)")
        }
        // The app's own fires share the job's ledger (beside the emulator state), so neither fires a schedule twice.
        let state = tmp + "/state"
        let e = EmulatorEngine(project: try SystemProject.load(p, readOnly: false), stateDir: state)
        let app = TriggersModel(project: p, readOnly: false, engine: e)
        app.now = { ISO8601DateFormatter().date(from: "2026-12-07T07:00:20Z")! }
        XCTAssertEqual(app.runDue().map(\.outcome), ["started"])
        XCTAssertNotNil(TriggerLedger.load(stateDir: state)["schedule"])
        let job2 = try TriggerJob.fireDue(project: p, stateDir: state, now: ISO8601DateFormatter().date(from: "2026-12-07T07:00:40Z")!, appRunning: false, readOnly: false)
        XCTAssertEqual(job2.fires, [], "the job sees the app already fired it")
    }

    // MARK: LAB-2797

    func testTheCompactToolbarFoldsItsViewTogglesIntoViewWhenTheFullRowDoesNotFit() throws {
        let sp = try SystemProject.load(Self.reference)
        let wb = try SystemMapModel(project: sp, engine: nil).workbench
        let available = 1440.0 - 232 - 300
        func width(_ compact: Bool) -> Double {
            let v = NSHostingView(rootView: WorkbenchToolbar(model: wb, interactive: false, compact: compact).environment(\.wbTheme, ThemeName.daylight.tokens))
            return v.fittingSize.width
        }
        let full = width(false), compact = width(true)
        XCTAssertGreaterThan(full, available, "the full row crowds at 1440 pt (the batch-3 snapshot wrapped)")
        XCTAssertLessThanOrEqual(compact, available, "the compact row fits")
        XCTAssertEqual(WorkbenchToolbar.overflowItems, ["Tidy layout", "Zoom in", "Zoom out", "Fit", "Selection", "100%", "Present", "Capabilities", "Search"])
        wb.toggleCapabilities()
        try themes { theme, s in
            fit(wb)
            try render(page("Emulator", ["System map", "Dataset", "Triggers"], "System map", theme) { WorkbenchView(model: wb, theme: theme, snapshot: true) },
                       Self.size, "ffu-toolbar-compact-\(s)")
        }
    }

    func testTheWatchShowsTheJudgeAndADriftStartsTrain() throws {
        let p = try acmeCopy()
        let throwaway = EmulatorEngine(project: try SystemProject.load(p), stateDir: nil)
        XCTAssertEqual(PipelineRunner.run(TrainingPipeline.load(project: p), project: p, engine: throwaway, python: "/usr/bin/true").registered?.version, 2)
        let e = EmulatorEngine(project: try SystemProject.load(p), stateDir: nil)
        let m = WatchModel(project: p, readOnly: false, engine: e)
        m.judge = { d in ShadowVerdict(pair: d.id, winner: d.candidate == "material" ? "candidate" : "incumbent", why: "stub") }
        m.judgeName = "stub judge"
        Self.runDockets(e)
        let w = try XCTUnwrap(m.design.watches.first)
        m.setBaseline(w.id)
        m.onDrift(w.id)
        XCTAssertNil(m.message, m.message ?? "")
        let trig = try XCTUnwrap(m.design.driftTriggers(for: w.id).first)
        XCTAssertNotNil(TriggerDesign.load(project: p).trigger(trig.id), "written to triggers.yaml")
        XCTAssertNotNil(m.workbench.graph.wire("drift:\(w.id)>\(trig.id)"))
        // The shadow and its judge.
        let s = try XCTUnwrap(m.design.shadows.first)
        let run = try XCTUnwrap(m.runShadow(s.id))
        let j = try XCTUnwrap(m.judgements[s.id])
        XCTAssertEqual(j.verdicts.count, run.disagreements.count)
        XCTAssertEqual(m.workbench.graph.wire("j.\(s.id)")?.properties["chip"]?.string, j.chip)
        XCTAssertEqual(m.workbench.states[WatchDesign.judgeBlock(s.id)], .wait, "not trusted until it agrees with people")
        // A drift: the slot now calls every pair material; reading fires the trigger (Train queued).
        _ = e.handle(method: "PUT", path: "/emulator/slots/matcher", body: .object(["kind": "command", "command": .array(["/bin/cat"]), "timeout": 5]))
        e.slotRunner.stub = { _, _, _ in .success(.object(["equivalent": 0.02, "material": 0.97, "unrelated": 0.01])) }
        Self.runDockets(e)
        m.read()
        XCTAssertEqual(m.readings[w.id]?.verdict, .drifted)
        XCTAssertEqual(m.driftFires.map(\.outcome), ["queued"])
        XCTAssertTrue(m.headline.hasSuffix("1 trigger fired"), m.headline)
        XCTAssertEqual(m.workbench.states[TriggerDesign.targetBlock("pipeline:train")], .lit)
        try themes { theme, sfx in
            m.workbench.selection = .block(WatchDesign.shadowBlock(s.id))
            fit(m.workbench)
            try render(page("Evals", ["Golden sets", "Exam runs", "Watch"], "Watch", theme) { WatchView(model: m, theme: theme, snapshot: true) }, Self.size, "ffu-watch-judge-drift-\(sfx)")
        }
    }
}

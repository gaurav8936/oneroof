import XCTest
import SwiftUI
import AppKit
@testable import OneRoofWorkbench
@testable import OneRoofCore

/// LAB-2633 · LAB-2634 · LAB-2649 · LAB-2650 · V2 F9 batch 1 · the four workbenches as the person sees them: the team
/// workbench (a person dragged into another role card's frame is moved there and team.yaml written; the dials refuse
/// above the customer's cap), the labelling queue designer (a reviewer's correction lights the queue and Train's
/// label-next block), the run replay overlay on the Designer (a finished run stepped from its record, the failed run's
/// check ringed red), and the dataset board (Finder files dropped onto a zone; the manifest check green). Snapshots, light
/// and dark, go to `app/build/test-artifacts/f9b1/` (gitignored).
@MainActor
final class F9Batch1ViewTests: XCTestCase {
    static var out: URL {
        let u = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("build/test-artifacts/f9b1")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    static var reference: String { WorkbenchSnapshotTests.reference }

    var tmp = ""
    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("f9b1v-\(UUID().uuidString.prefix(8))").path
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

    // MARK: Team workbench (LAB-2633)

    func testTheTeamWorkbenchDrawsCardsPeopleDialsAndGatesAndSnapshots() throws {
        let m = TeamWorkbenchModel(project: Self.reference)
        XCTAssertTrue(m.readOnly)
        XCTAssertEqual(m.headline, "Every gate names a role card")
        XCTAssertTrue(m.line.contains("C8 passes"), m.line)
        XCTAssertTrue(m.workbench.states.values.allSatisfy { $0 == .lit }, "every gate is lit: it names a card")
        XCTAssertEqual(m.palette[0].1.map(\.enabled), [false, false], "the reference adds nothing")
        m.addCard()
        XCTAssertTrue(m.message?.contains("read-only") == true)
        try themes { theme, s in
            m.workbench.selection = .frame(TeamDesign.cardFrame("field-owner"))
            fit(m.workbench)
            try render(page("Agents", ["Agent builder", "Agent types", "Team"], "Team", theme) { TeamWorkbenchView(model: m, theme: theme, snapshot: true) },
                       Self.size, "f9b1-team-field-owner-\(s)")
        }
        let gate = try XCTUnwrap(m.design.gates.first)
        m.workbench.selection = .block(gate.blockId)
        try render(page("Agents", ["Agent builder", "Agent types", "Team"], "Team", .daylight) { TeamWorkbenchView(model: m, theme: .daylight, snapshot: true) },
                   Self.size, "f9b1-team-gate-light")
    }

    func testDraggingAPersonIntoAnotherCardMovesThemAndWritesTheTeam() throws {
        let p = try acmeCopy()
        let m = TeamWorkbenchModel(project: p, readOnly: false)
        fit(m.workbench)
        let seat = TeamDesign.seatBlock("field-owner", "rev-acme-ciso")
        let target = try XCTUnwrap(m.workbench.scene.frames[TeamDesign.cardFrame("escalation")])
        // The drag ends with the block's top-left inside the escalation card's frame.
        let handled = m.dropped([seat: GraphPoint(x: target.x + 20, y: target.y + target.height - 70)])
        XCTAssertTrue(handled)
        XCTAssertNil(m.message)
        XCTAssertEqual(m.workbench.selection, .block(TeamDesign.seatBlock("escalation", "rev-acme-ciso")))
        let back = try XCTUnwrap(TeamRegistry.load(project: p))
        XCTAssertTrue(back.role("escalation")?.people.contains("rev-acme-ciso") == true)
        XCTAssertFalse(back.role("field-owner")?.people.contains("rev-acme-ciso") == true)
        XCTAssertEqual(m.savedFiles, ["team.yaml", "data/register/reviewers.json"])
        XCTAssertTrue(SystemProjectChecks.checkManifest(p).ok)
        // A drop on empty canvas is only a move.
        XCTAssertFalse(m.dropped([TeamDesign.seatBlock("escalation", "rev-acme-ciso"): GraphPoint(x: -2000, y: -2000)]))

        // The dial refuses above the customer's cap, in the help line; within it, the file changes.
        m.setLimit("field-owner", kind: "invoice_usd", to: 40_000)
        XCTAssertTrue(m.message?.hasPrefix("C16 refuses") == true, m.message ?? "")
        m.setLimit("field-owner", kind: "invoice_usd", to: 10_000)
        XCTAssertNil(m.message)
        XCTAssertEqual(TeamRegistry.load(project: p)?.role("field-owner")?.approvalLimits["invoice_usd"], 10_000)
        m.addPerson("Treasury analyst", to: "field-owner")
        XCTAssertEqual(TeamRegistry.load(project: p)?.role("field-owner")?.people.count, 3)
        try themes { theme, s in
            fit(m.workbench)
            try render(page("Agents", ["Agent builder", "Agent types", "Team"], "Team", theme) { TeamWorkbenchView(model: m, theme: theme, snapshot: true) },
                       Self.size, "f9b1-team-after-drag-\(s)")
        }
    }

    // MARK: Labelling queue designer (LAB-2634)

    func testAReviewCorrectionLightsTheQueueAndTrainsLabelNextAndSnapshots() throws {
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
        let read = { (e.call("GET", "/cases")["cases"]?.array ?? [], e.call("GET", "/record/work")["work"]?.array ?? []) }
        let r0 = read()
        let m = LabellingQueueModel(project: p, readOnly: false, cases: r0.0, work: r0.1)
        m.readRecord = read
        var fed: [Int] = []
        m.onFed = { fed.append($0) }
        XCTAssertNil(m.workbench.states["signal.corrected"].flatMap { $0 == .lit ? $0 : nil })

        _ = e.call("POST", "/cases/\(ids[0])/decision", .object(["decision": "correct", "reviewer": "rev-acme-gc-reg"]))
        m.refresh()
        XCTAssertEqual(m.items.first?.caseId, ids[0])
        XCTAssertEqual(m.workbench.states["signal.corrected"], .lit)
        XCTAssertEqual(m.workbench.states["train"], .lit)
        XCTAssertEqual(m.workbench.tokens["train"], "\(m.labelNext)")
        XCTAssertEqual(fed.last, m.labelNext, "Train hears the new count")
        XCTAssertEqual(m.headline, "Feeding Train")
        XCTAssertTrue(m.line.contains("1 corrections"), m.line)
        // Train's pipeline view with that count: its label-next block shows it.
        let pipe = TrainingPipelineModel(pipeline: TrainingPipeline.load(project: p, labelNext: m.labelNext), project: p, readOnly: false, dataTag: nil)
        XCTAssertEqual(pipe.pipeline.datasets.first { $0.kind == .labelNext }?.items, m.labelNext)
        XCTAssertTrue(FileManager.default.fileExists(atPath: p + "/train/labelling/label-next.jsonl"))

        // The inspector's slots act like a review queue's.
        m.toggle(.needsReview)
        XCTAssertFalse(m.queue.order.contains(.needsReview))
        m.setAnswer("label", to: "drop")
        XCTAssertTrue(m.message?.contains("labels would go nowhere") == true)
        XCTAssertEqual(m.workbench.states[LabellingQueue.queueBlock], .error)
        m.setAnswer("label", to: "train"); m.toggle(.needsReview)
        XCTAssertNil(m.message)

        try themes { theme, s in
            m.workbench.selection = .block(LabellingQueue.queueBlock)
            fit(m.workbench)
            try render(page("Train", ["Pipeline", "Labelling queue"], "Labelling queue", theme) { LabellingQueueView(model: m, theme: theme, snapshot: true) },
                       Self.size, "f9b1-labelling-queue-\(s)")
        }
        m.workbench.selection = .block("signal.corrected")
        try render(page("Train", ["Pipeline", "Labelling queue"], "Labelling queue", .daylight) { LabellingQueueView(model: m, theme: .daylight, snapshot: true) },
                   Self.size, "f9b1-labelling-signal-light")
    }

    // MARK: Run replay (LAB-2649)

    /// A build-and-check run that finished: triage said large, the spec gate approved, the checker failed round 1 with
    /// a reason, round 2 passed, the finish line exited 0.
    static func finishedRun(passed: Bool = true) -> FactoryRun {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        func at(_ m: Double) -> Date { t0.addingTimeInterval(m * 60) }
        var run = FactoryRun(id: passed ? "run-passed" : "run-failed", recipe: RecipesV2.buildAndCheck,
                             task: FactoryTask(ticket: passed ? "LAB-2424" : "LAB-2453", title: "Rev and up wire directions", doneWhen: "a test per direction", repoPath: "/r"),
                             objectiveId: "o", worktree: "/w", branch: "wt/factory/x", startedAt: t0)
        run.v2!.state.outputs["triage.scope"] = "large"
        run.v2!.state.sendBacks = 1
        run.v2!.state.reasons["check"] = ["no test covers the empty-input case"]
        run.v2!.spans = [StageSpan(stage: "triage", step: "triage", start: at(0), end: at(3)),
                         StageSpan(stage: "build", step: "build", start: at(74), end: at(92)),
                         StageSpan(stage: "check", step: "check", start: at(92), end: at(98), result: "FAIL"),
                         StageSpan(stage: "build", step: "build-2", start: at(98), end: at(109)),
                         StageSpan(stage: "check", step: "check-2", start: at(109), end: at(113), result: passed ? "PASS" : "FAIL")]
        run.v2!.gateSpans = [StageSpan(stage: "spec_gate", step: "spec_gate", start: at(3), end: at(73), result: "approve")]
        run.verdicts["check"] = Verdict(pass: false, reasons: ["no test covers the empty-input case", "the README still names the old flag"])
        run.verdicts["check-2"] = Verdict(pass: passed, reasons: passed ? ["both reasons from round 1 are fixed"] : ["still no empty-input test"])
        run.round = 2
        run.status = passed ? .passed : .failed
        run.finishedAt = at(passed ? 115 : 113)
        run.dollars = 6.10
        if passed { run.finish = FinishResult(command: "swift test", exitCode: 0, outputTail: "… all checks passed", seconds: 120) }
        else { run.outcome = "the checker still says FAIL and no rounds are left" }
        return run
    }

    func builderCanvas() throws -> WorkbenchModel {
        let g = try RecipeCodec().graph(from: Data(RecipesV2.buildAndCheck.json.utf8))
        let m = WorkbenchModel(graph: g, title: "build-and-check", kindTag: "BUILDER CREW", version: "v3 · live")
        m.editor.tidy()
        return m
    }

    func testAFinishedRunIsReplayedOnTheDesignerStepByStepAndSnapshots() throws {
        let m = try builderCanvas()
        let passed = Self.finishedRun(), failed = Self.finishedRun(passed: false)
        var running = Self.finishedRun(); running.status = .running; running.finishedAt = nil
        let r = try XCTUnwrap(m.startRunReplay(runs: [running, failed, passed]))
        XCTAssertTrue(m.isReplayingRun)
        XCTAssertTrue(m.isRehearsing, "the replay is F4's overlay")
        XCTAssertEqual(r.runs.map(\.id), ["run-passed", "run-failed"])
        XCTAssertEqual(r.selected, "run-passed")
        XCTAssertEqual(r.cursor, 0)
        XCTAssertEqual(m.tokens["triage"], "2424", "at the task step the token waits on the first block, as in Rehearse")
        // Step by step: at step 5 the checker has just failed round 1; triage, the gate and build are lit.
        for _ in 0..<4 { r.stepForward() }
        XCTAssertEqual(m.rehearse?.current?.block, "check")
        XCTAssertEqual(m.rehearse?.current?.result, "FAIL")
        XCTAssertEqual(m.states["check"], .lit)
        XCTAssertEqual(m.states["triage"], .lit)
        XCTAssertEqual(m.states["spec_gate"], .lit)
        XCTAssertEqual(m.states["finish"], .dim)
        XCTAssertNotNil(m.tokens["check"])
        XCTAssertEqual(m.rehearse?.firedHops.last?.value, "FAIL")
        try themes { theme, s in try render(WorkbenchView(model: m, theme: theme, snapshot: true), CGSize(width: 1500, height: 900), "f9b1-replay-1-check-fails-\(s)") }
        r.toEnd()
        XCTAssertEqual(m.states["finish"], .lit)
        XCTAssertTrue(m.announcements.contains { $0.contains("finish") || $0.contains("Finish") || $0.contains("Step 8") })
        try themes { theme, s in try render(WorkbenchView(model: m, theme: theme, snapshot: true), CGSize(width: 1500, height: 900), "f9b1-replay-2-passed-end-\(s)") }

        // The failed run: its last check is where it went wrong.
        r.pick("run-failed")
        r.toEnd()
        XCTAssertEqual(m.states["check"], .error)
        try themes { theme, s in try render(WorkbenchView(model: m, theme: theme, snapshot: true), CGSize(width: 1500, height: 900), "f9b1-replay-3-failed-\(s)") }

        m.stopRunReplay()
        XCTAssertFalse(m.isReplayingRun)
        XCTAssertNil(m.rehearse)
        XCTAssertEqual(m.states, [:])
    }

    func testARecipeWithNoFinishedRunSaysSoAndTheFactoryHasAReplayTab() throws {
        let m = try builderCanvas()
        XCTAssertNil(m.startRunReplay(runs: []))
        XCTAssertTrue(m.message?.contains("no finished run to replay") == true)
        XCTAssertFalse(m.isReplayingRun)
        XCTAssertTrue(FactoryBuildTab.allCases.contains(.replay))
        XCTAssertEqual(FactoryBuildTab.replay.title, "Run replay")
        XCTAssertTrue(FactoryBuildTab.replay.available)
        XCTAssertTrue(AgentsBuildTab.team.available)
        // Rehearse after a replay: the replay gives way.
        _ = m.startRunReplay(runs: [Self.finishedRun()])
        m.stopRehearse()
        XCTAssertFalse(m.isReplayingRun)
    }

    // MARK: Dataset board (LAB-2650)

    func testTheDatasetBoardTakesFinderFilesAndKeepsTheManifestGreenAndSnapshots() throws {
        let ref = DatasetBoardModel(project: Self.reference)
        XCTAssertTrue(ref.check.ok)
        XCTAssertEqual(ref.headline, "Manifest check green")
        XCTAssertTrue(ref.palette[0].1.allSatisfy { !$0.enabled }, "the reference takes no file")
        let f = tmp + "/r13.json"
        try #"{"id": "r13", "channel": "rest", "text": "Does GO 174 change our inspection cycle?"}"#.write(toFile: f, atomically: true, encoding: .utf8)
        XCTAssertEqual(ref.add([URL(fileURLWithPath: f)]), [])
        XCTAssertTrue(ref.message?.contains("read-only") == true)
        try themes { theme, s in
            fit(ref.workbench)
            try render(page("Emulator", ["System map", "Dataset"], "Dataset", theme) { DatasetBoardView(model: ref, theme: theme, snapshot: true) },
                       Self.size, "f9b1-dataset-reference-\(s)")
        }

        let p = try acmeCopy()
        let m = DatasetBoardModel(project: p, readOnly: false)
        fit(m.workbench)
        // Dropped onto the public zone (a point inside its frame), else into the palette's zone.
        let publicZone = try XCTUnwrap(m.workbench.scene.frames[DataClassZone.public.frameId])
        let zone = m.zone(at: CanvasPoint(publicZone.x + 30, publicZone.y + 40))
        XCTAssertEqual(zone, .public)
        let added = m.add([URL(fileURLWithPath: f)], zone: zone)
        XCTAssertEqual(added.map(\.path), ["data/requests/r13.json"])
        XCTAssertEqual(added.first?.dataClass, "public")
        XCTAssertTrue(m.check.ok, m.line)
        XCTAssertEqual(m.workbench.selection, .block("file:data/requests/r13.json"))
        XCTAssertNotNil(m.workbench.graph.block("file:data/requests/r13.json"))
        // Dragged into the synthetic zone: its class changes in the manifest.
        let syn = try XCTUnwrap(m.workbench.scene.frames[DataClassZone.synthetic.frameId])
        XCTAssertTrue(m.dropped(["file:data/requests/r13.json": GraphPoint(x: syn.x + 20, y: syn.y + 40)]))
        XCTAssertEqual(m.board.files.first { $0.path == "data/requests/r13.json" }?.dataClass, "synthetic")
        XCTAssertTrue(SystemProjectChecks.checkManifest(p).ok)
        // Confidential is refused on a reference copy, with the reason.
        m.add([URL(fileURLWithPath: f)], zone: .confidential)
        XCTAssertTrue(m.message?.contains("§ 5.7") == true, m.message ?? "")
        XCTAssertEqual(m.workbench.states["empty:confidential"], .dim)
        m.message = nil
        try themes { theme, s in
            m.workbench.selection = .block("file:data/requests/r13.json")
            fit(m.workbench)
            try render(page("Emulator", ["System map", "Dataset"], "Dataset", theme) { DatasetBoardView(model: m, theme: theme, snapshot: true) },
                       Self.size, "f9b1-dataset-added-\(s)")
        }
    }
}

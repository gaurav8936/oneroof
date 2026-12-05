import XCTest
import SwiftUI
import AppKit
@testable import OneRoofWorkbench
@testable import OneRoofCore

/// LAB-ONEROOF-TRIALS follow-ups (lane B, 2026-12-05), the pages: the Overview's Run all honours Pause and ask me
/// (LAB-2753); the Cast page edits reminders and deputies (recipe gate and team.yaml) and has a per-person answers-after
/// picker (LAB-2753, LAB-2738); the rig zooms and scrolls, selects any wire by a click on its curve, and takes palette
/// drops (LAB-2758); Coverage's heat is a gradient and drafts from Intake examples (LAB-2756, LAB-2755). Snapshots, light
/// and dark, go to `app/build/test-artifacts/trials/` (gitignored).
@MainActor
final class TrialsFollowupsViewTests: XCTestCase {
    static var reference: String { AcmeFacts.t5Reference }
    static var out: URL { TrialsPlaceViewTests.out }

    var tmp = ""
    var runs = ""
    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("followups-view-\(UUID().uuidString)").path
        runs = tmp + "/trial-runs"
        try FileManager.default.createDirectory(atPath: runs, withIntermediateDirectories: true)
        setenv("ONEROOF_TRIAL_RUNS_DIR", runs, 1)
    }
    override func tearDownWithError() throws {
        unsetenv("ONEROOF_TRIAL_RUNS_DIR")
        try? FileManager.default.removeItem(atPath: tmp)
    }

    func acme() throws -> (root: String, place: TrialsPlaceModel) {
        let root = tmp + "/acme"
        try FileManager.default.copyItem(atPath: Self.reference, toPath: root)
        let sys = root + "/system.yaml"
        try (try String(contentsOfFile: sys, encoding: .utf8)).replacingOccurrences(of: "\"read_only\": true", with: "\"read_only\": false")
            .write(toFile: sys, atomically: true, encoding: .utf8)
        let m = TrialsPlaceModel(projectRoot: root, base: runs)
        m.load()
        m.runAll(trigger: "roof trials run", wait: true)
        XCTAssertEqual(m.run?.number, 1)
        return (root, m)
    }

    @discardableResult
    func render<V: View>(_ v: V, _ name: String, size: CGSize = CGSize(width: 1440, height: 1000)) throws -> CGImage {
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

    func page(_ m: TrialsPlaceModel, _ theme: ThemeName) -> some View {
        TrialsPlaceView(model: m, theme: theme, snapshot: true, trailing: AnyView(Text("RUNNING ON ● Emulator · in-process ▾").wbFont(12, .semibold)))
    }

    // MARK: LAB-2753 · Run all honours Pause and ask me

    func testTheOverviewsRunAllPausesForAPersonSetToPause() throws {
        let (_, m) = try acme()
        // Nobody pausing: the plain Run all.
        m.runAllFromOverview(wait: true)
        XCTAssertEqual(m.run?.number, 2)
        XCTAssertEqual(m.latest?.trigger, "app · Run all")
        // General Counsel set to Pause and ask me on the Cast page (the draft, not saved).
        m.tab = .cast
        let c = try XCTUnwrap(m.castPageModel)
        c.setMode("rev-acme-gc-reg", .pause)
        m.tab = .overview
        var asked: [CastQuestion] = []
        m.runAllFromOverview(wait: true) { q in asked.append(q); return "approve" }
        XCTAssertEqual(m.run?.number, 3)
        XCTAssertTrue(m.latest?.trigger.hasPrefix("app · Run all (pauses for General Counsel") == true, m.latest?.trigger ?? "")
        XCTAssertFalse(asked.isEmpty, "the run stopped at General Counsel's gate and asked")
        XCTAssertTrue(asked.allSatisfy { $0.who == "rev-acme-gc-reg" })
        XCTAssertEqual(c.answered.count, asked.count)
        let all = ScenarioCodec.load(try XCTUnwrap(m.project)).scenarios.count
        XCTAssertEqual(m.latest?.total, all, "Run all ran every scenario, pausing where GC answers")
        // The CLI (no asker) fails the same person instead; the Overview did not.
        XCTAssertEqual(m.latest?.failed, 0, "every pause was answered")
    }

    // MARK: LAB-2753 / LAB-2738 · reminders, deputies and the answers-after picker

    func testTheCastPageEditsRemindersAndDeputies() throws {
        let (root, m) = try acme()
        m.tab = .cast
        let c = try XCTUnwrap(m.castPageModel)
        c.selected = "rev-acme-gc-reg"
        let g = try XCTUnwrap(c.remindingGate("rev-acme-gc-reg"))
        XCTAssertEqual(g.id, "review")
        XCTAssertEqual(c.timing("rev-acme-gc-reg").deputyAt, 2 * 72 * 3600)
        c.setReminders(gate: "review", 2)
        XCTAssertTrue(c.message?.contains("recipes/docket-change-to-action.yaml") == true, c.message ?? "")
        let t = c.timing("rev-acme-gc-reg")
        XCTAssertEqual(t.reminders, 2)
        XCTAssertEqual(t.deputyAt, 3 * 72 * 3600, "two reminders, then the deputy")
        XCTAssertTrue(t.waitLine?.contains("reminds 2× from +72h") == true, t.waitLine ?? "")
        c.setGateDeputy(gate: "review", "rev-acme-cro")
        XCTAssertEqual(c.timing("rev-acme-gc-reg").deputy, c.name("rev-acme-cro"))
        XCTAssertEqual(c.timing("rev-acme-gc-reg").deputySource, "named at gate review")
        XCTAssertEqual(CastTimeouts.read(try SystemProject.load(root), gate: "review").deputy, "rev-acme-cro")
        c.setGateDeputy(gate: "review", nil)
        c.setPersonDeputy("rev-acme-gc-reg", "rev-acme-controller")
        XCTAssertEqual(TeamRegistry.load(project: root)?.person("rev-acme-gc-reg")?.escalatesTo, "rev-acme-controller")
        XCTAssertEqual(c.timing("rev-acme-gc-reg").deputy, c.name("rev-acme-controller"))
        XCTAssertTrue(c.timing("rev-acme-gc-reg").deputySource?.contains("own deputy") == true)
        // The re-run offer follows a change (the trials GC appears in).
        XCTAssertEqual(c.rerunOffer?.who, "rev-acme-gc-reg")
        // Per-person answers after: set without a rule selected, and saved in the cast.
        c.selectedRule = nil
        c.setAnswersAfter("rev-acme-gc-reg", "4h")
        XCTAssertEqual(c.doc.person("rev-acme-gc-reg")?.answersAfter, .string("4h"))
        XCTAssertTrue(c.save())
        XCTAssertTrue(try String(contentsOfFile: root + "/trials/cast.yaml", encoding: .utf8).contains("answers_after: 4h"))
        c.setReminders(gate: "review", 2)
        for (theme, suffix) in [(ThemeName.daylight, "light"), (.midnight, "dark")] {
            try render(page(m, theme), "trials-followups-cast-wait-\(suffix)")
        }
        // A reference cannot be changed from here.
        let ref = TrialsPlaceModel(projectRoot: Self.reference, base: runs)
        ref.load()
        ref.tab = .cast
        let rc = try XCTUnwrap(ref.castPageModel)
        rc.setReminders(gate: "review", 3)
        XCTAssertTrue(rc.message?.contains("read-only") == true, rc.message ?? "")
    }

    // MARK: LAB-2758 · zoom, scroll, wires by click, drops

    func testTheRigZoomsSelectsAnyWireAndTakesDrops() throws {
        let (root, m) = try acme()
        m.tab = .rig
        let rig = try XCTUnwrap(m.rig)
        XCTAssertNil(rig.zoom)
        XCTAssertEqual(rig.zoomLabel(fit: 0.7), "Fit · 70 %")
        rig.zoomIn(from: 0.7)
        XCTAssertEqual(rig.zoom, 0.8)
        rig.zoomIn(from: 0.7); rig.zoomIn(from: 0.7)
        XCTAssertEqual(rig.zoom, 1.25)
        rig.zoomOut(from: 0.7)
        XCTAssertEqual(rig.zoomLabel(fit: 0.7), "100 %")
        for _ in 0..<10 { rig.zoomIn(from: 0.7) }
        XCTAssertEqual(rig.zoom, 2.0, "capped")
        try render(page(m, .daylight), "trials-followups-rig-zoomed-light")
        try render(page(m, .midnight), "trials-followups-rig-zoomed-dark")
        rig.zoomToFit()
        XCTAssertNil(rig.zoom)

        // Any wire by a click on its curve, label or not: a point a quarter of the way along each wire selects it.
        let b = try XCTUnwrap(rig.board)
        let o = rig.origin
        var hit = 0
        for w in b.wires {
            let (p, q, v) = RigWorkbenchModel.ends(rig.rect(w.from, origin: o), rig.rect(w.to, origin: o))
            let pt = RigWorkbenchModel.samples(p, q, vertical: v, n: 4)[1]
            if rig.block(at: pt, origin: o) != nil { continue }   // under a block: the block takes the click
            rig.selection = .none
            rig.click(at: CGPoint(x: pt.x + 2, y: pt.y + 2), origin: o)
            if rig.selection == .wire(w.id) { hit += 1 } else if case .wire(let other) = rig.selection { XCTAssertNotEqual(other, w.id) }
        }
        XCTAssertGreaterThan(hit, b.wires.count / 2, "most wires are hit by a click on their curve")
        rig.click(at: CGPoint(x: -500, y: -500), origin: o)
        XCTAssertEqual(rig.selection, .none, "a click on nothing clears")

        // Drops: a stand-in onto the canvas, a probe onto the tracker's stand-in.
        XCTAssertTrue(rig.drop("Stand-in system", at: nil))
        XCTAssertTrue(rig.board?.rig.standIns.contains { $0.system == "new-system" } == true, rig.message ?? "")
        XCTAssertTrue(rig.drop("Expect outcome", at: nil, onto: RigBoard.standInId("compliance-tracker")), rig.message ?? "")
        XCTAssertTrue(rig.message?.contains("writes {system: compliance-tracker}") == true, rig.message ?? "")
        XCTAssertFalse(rig.drop("Recipe", at: nil))
        XCTAssertTrue(rig.message?.contains("Pull in from the project") == true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: root + "/trials/rig.yaml"))
    }

    // MARK: LAB-2756 · LAB-2755 · coverage

    func testCoverageHeatIsAGradientAndDraftsFromAnIntakeExample() throws {
        let (root, m) = try acme()
        m.tab = .coverage
        let wb = try XCTUnwrap(m.t5.coverageMap)
        let levels = Set(wb.heat.values)
        XCTAssertTrue(levels.contains(0), "never-exercised blocks are red")
        XCTAssertGreaterThanOrEqual(levels.subtracting([0]).count, 2, "exercised blocks span the gradient: \(levels.sorted())")
        for (id, lvl) in wb.heat where lvl == 0 { XCTAssertEqual(wb.states[id], .error) }
        for theme in [ThemeName.daylight, .midnight] {
            try render(page(m, theme), "trials-followups-coverage-heat-\(theme == .daylight ? "light" : "dark")", size: CGSize(width: 1440, height: 1400))
        }
        XCTAssertFalse(m.t5.intakeExamples.isEmpty)
        XCTAssertNil(m.t5.answer6, "Acme was not made by New system")
        let e = try XCTUnwrap(m.t5.intakeExamples.first { $0.intent == "out_of_scope" } ?? m.t5.intakeExamples.first)
        m.draftExample(e)
        XCTAssertTrue(m.message?.hasPrefix("Drafted intake-") == true, m.message ?? "")
        XCTAssertNotNil(m.t5.drafted[e.id])
        XCTAssertTrue(FileManager.default.fileExists(atPath: root + "/" + (m.t5.drafted[e.id] ?? "-")))
        m.draftAnswer6()
        XCTAssertTrue(m.message?.contains("not made by New system") == true, m.message ?? "")
    }
}

import XCTest
import SwiftUI
import AppKit
@testable import OneRoofWorkbench
@testable import OneRoofCore

/// LAB-2558 · LAB-2703 · LAB-2559 · LAB-2561 · LAB-2704 · Trials T1 · the Trials place as the person sees it, on real
/// Acme files: run #1 is a clean copy of Acme (13/13); run #2 is the same copy with the intake threshold lowered from 0.85
/// to 0.80 (`intake/controls.defaults.yaml`), so r03's near-miss intent counts and r03 breaks. The Overview opens from
/// the stored run, the Runs page shows run #2 against #1, and r03's replay stands on its divergence at the intent
/// recogniser. Snapshots, light and dark, go to `app/build/test-artifacts/trials/` (gitignored).
@MainActor
final class TrialsPlaceViewTests: XCTestCase {
    static var out: URL {
        let u = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("build/test-artifacts/trials")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    static var reference: String { AcmeFacts.t5Reference }   // T1/T5's hand counts
    static let size = CGSize(width: 1440, height: 1000)

    var tmp = ""
    var runs = ""
    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("trials-view-\(UUID().uuidString)").path
        runs = tmp + "/trial-runs"
        try FileManager.default.createDirectory(atPath: runs, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(atPath: tmp) }

    func setFile(_ root: String, _ file: String, _ from: String, _ to: String) throws {
        let f = root + "/" + file
        let text = try String(contentsOfFile: f, encoding: .utf8)
        XCTAssertTrue(text.contains(from), "\(file) says \(from)")
        try text.replacingOccurrences(of: from, with: to).write(toFile: f, atomically: true, encoding: .utf8)
    }

    /// A writable Acme copy with two stored runs: clean, then the threshold lowered.
    func twoRuns() throws -> (root: String, model: TrialsPlaceModel) {
        let root = tmp + "/acme"
        try FileManager.default.copyItem(atPath: Self.reference, toPath: root)
        try setFile(root, "system.yaml", "\"read_only\": true", "\"read_only\": false")
        let m = TrialsPlaceModel(projectRoot: root, base: runs)
        m.load()
        XCTAssertNil(m.run, "no stored runs yet")
        m.runAll(trigger: "roof trials run", wait: true)
        XCTAssertEqual(m.run?.number, 1)
        try setFile(root, "intake/controls.defaults.yaml", "\"intent_threshold\": 0.85", "\"intent_threshold\": 0.80")
        m.load()
        m.runAll(trigger: "save · intake/controls.defaults.yaml", wait: true)
        XCTAssertEqual(m.run?.number, 2)
        return (root, m)
    }

    @discardableResult
    func render<V: View>(_ v: V, _ name: String, size: CGSize = TrialsPlaceViewTests.size) throws -> CGImage {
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
        let t = theme.tokens
        return TrialsPlaceView(model: m, theme: theme, snapshot: true, trailing: AnyView(HStack(spacing: 14) {
            Text("DESIGNING  Acme 2015 · my copy ▾").wbFont(12, .semibold).foregroundStyle(t.text.color)
            Text("RUNNING ON ● Emulator · in-process ▾").wbFont(12, .semibold).foregroundStyle(t.text.color)
        }))
    }

    // MARK: T1a · the shell

    func testTheShellHasTenTabsCheckBuildAndTheSentence() throws {
        // ONR-89: Check and Build keep their ten tabs; Run adds Plans and Results.
        XCTAssertEqual(TrialsTab.allCases.filter { $0.mode != .run }.map(\.title), ["Overview", "Rig", "Scenarios", "Cast", "Suites", "Runs", "Efficacy", "Coverage", "Faults", "Impact"])
        XCTAssertEqual(TrialsTab.allCases.filter { $0.mode == .run }, [.plans, .results])
        XCTAssertEqual(TrialsTab.first(.run), .plans)
        XCTAssertEqual(TrialsTab.allCases.filter { $0.comes == nil }, TrialsTab.allCases,
                       "Overview and Runs are built in T1, the Rig in T2b, Scenarios in T2e, Cast in T2g, Suites in T3b, Efficacy and Coverage in T5, Impact in T4, Faults in T6")
        XCTAssertEqual(TrialsTab.allCases.compactMap(\.comes), [])
        XCTAssertEqual(TrialsTab.allCases.filter { $0.mode == .build }, [.rig, .scenarios, .cast, .suites, .faults])
        XCTAssertEqual(TrialsSentence.text, "Exams test parts · QA tests the whole · Rehearse runs one recipe")
        let m = TrialsPlaceModel(projectRoot: Self.reference, base: runs)
        var opened: [String] = []
        m.onPlace = { opened.append($0) }
        m.mode = .build
        XCTAssertEqual(m.tab, .rig, "Build opens its first built tab: the Rig since T2b")
        m.tab = .faults
        XCTAssertEqual(m.mode, .build)
        m.mode = .check
        XCTAssertEqual(m.tab, .overview)
        m.onPlace?("evals")
        XCTAssertEqual(opened, ["evals"])
        m.tab = .scenarios
        try render(page(m, .daylight), "trials-0-scenarios-light")
    }

    // MARK: T1b · the Overview, T1c · Runs, Failure replayed

    func testTheOverviewRunsAndFailureReplayedOnRealAcmeFiles() throws {
        let (root, m) = try twoRuns()
        // Opening from the stored run: ≤ 300 ms (project, map, run, overview, coloured map).
        let fresh = TrialsPlaceModel(projectRoot: root, base: runs)
        var times: [Double] = []
        for _ in 0..<5 { fresh.load(); times.append(fresh.openMs ?? 1e9) }
        let median = times.sorted()[2]
        let line = String(format: "Trials place open from stored run #2 (TrialsPlaceModel.load: project + map + run + overview + coloured map), 5 tries: median %.1f ms, max %.1f ms", median, times.max()!)
        try (line + "\n").write(to: Self.out.appendingPathComponent("t1-place-open.txt"), atomically: true, encoding: .utf8)
        print(line)
        PerfBudget.check(median, le: 300, line)

        // The Overview: the banner names the change and what broke; the map is red at the recogniser.
        let o = try XCTUnwrap(m.overview)
        let b = try XCTUnwrap(o.banner)
        XCTAssertTrue(b.text.contains("intake/controls.defaults.yaml"), b.text)
        // Trials T3g: at 0.80 int-134 near-misses reg_change_assess (0.82) like r03, and the two person stories with no
        // intent change their stored reason (it names the threshold), so four stories broke; r03 is still replayed first.
        XCTAssertEqual(b.broke, ["r03-obligation-lookup", "route-ex-license-auto-renew-near-miss", "route-int134-obligation-and-deadline", "route-int139-ambiguous-to-person"])
        XCTAssertEqual(b.replay, "r03-obligation-lookup")
        // Trials T5: the tile is right outcome over the 13 stories (the fault story is counted under safe under faults);
        // r03 broke its path (intents_present), not its outcome, so right outcome stays whole.
        XCTAssertEqual(o.tiles.first?.value, "\(m.run!.total - 1) / \(m.run!.total - 1)")
        let heat = try XCTUnwrap(m.heatMap)
        XCTAssertEqual(heat.states["intake.intent_scoring"], .error)
        XCTAssertEqual(heat.states["recipe:docket-change-to-action"], .lit)
        XCTAssertEqual(heat.tokens["intake.schema"], "\(m.run!.total)", "every scenario crosses the request")
        XCTAssertNotNil(heat.editor.structureLock, "the map is read-only")
        // T1d: every scenario named on the page is a real Acme scenario file, by its code and id.
        let files = Set((try FileManager.default.contentsOfDirectory(atPath: root + "/trials/scenarios")) + (try FileManager.default.contentsOfDirectory(atPath: root + "/trials/faults")))
        for s in m.run!.scenarios { XCTAssertTrue(files.contains(s.id + ".yaml"), s.id); XCTAssertNotNil(s.code, s.id) }
        XCTAssertFalse(o.next.contains { $0.text.contains("S-07") || $0.text.contains("newsletter") }, "no handoff example names")

        heat.viewport = CGSize(width: 1440 - 48 - 380 - 16 - 28, height: 470); heat.fit()
        try render(page(m, .daylight), "trials-1-overview-light", size: CGSize(width: 1440, height: 1400))
        try render(page(m, .midnight), "trials-1-overview-dark", size: CGSize(width: 1440, height: 1400))

        // Runs: run #2 against #1, the failed table, the run facts, the outcome diff.
        m.tab = .runs
        m.comparing = true
        XCTAssertEqual(m.failing.map(\.id), ["r03-obligation-lookup", "route-ex-license-auto-renew-near-miss", "route-int134-obligation-and-deadline", "route-int139-ambiguous-to-person"])
        XCTAssertEqual(m.previous?.number, 1)
        let ge = TrialsPlaceModel.gotExpected(m.failing[0].broken.first)
        XCTAssertTrue(ge.got.hasPrefix("intents_present [reg_change_assess, reg_obligation_question]"), ge.got)
        XCTAssertEqual(ge.expected, "intents_present [reg_obligation_question]")
        XCTAssertEqual(RunStore.changedFiles(from: m.previous!.stamps, to: m.run!.stamps), ["intake/controls.defaults.yaml"])
        heat.viewport = CGSize(width: 1440 - 48 - 320 - 28, height: 400); heat.fit()
        try render(page(m, .daylight), "trials-2-runs-light", size: CGSize(width: 1440, height: 1200))
        try render(page(m, .midnight), "trials-2-runs-dark", size: CGSize(width: 1440, height: 1200))

        // Failure replayed: r03, standing on the divergence at the intent recogniser.
        m.openReplay("r03-obligation-lookup")
        let r = try XCTUnwrap(m.replay)
        XCTAssertEqual(r.divergence?.block, "intake.intent_scoring")
        XCTAssertEqual(r.divergence?.step, 3)
        XCTAssertEqual(m.run?.total, files.filter { $0.hasSuffix(".yaml") }.count, "every scenario file ran")
        XCTAssertFalse(r.steps.contains { $0.expected == false }, "every step after the recogniser is on r03's accepted path: \(r.steps.filter { $0.expected == false }.map(\.block))")
        let wb = try XCTUnwrap(m.replayCanvas)
        let overlay = try XCTUnwrap(wb.rehearse, "F4's overlay model drives the replay canvas")
        XCTAssertEqual(overlay.cursor, 2, "the replay opens on the divergence step")
        XCTAssertEqual(overlay.divergentBlock, "intake.intent_scoring")
        XCTAssertEqual(wb.states["intake.intent_scoring"], .error)
        XCTAssertEqual(wb.states["intake.schema"], .lit)
        XCTAssertNotNil(wb.graph.block("intake.intent_scoring"))
        XCTAssertTrue(wb.graph.blocks.contains { $0.id.hasPrefix("obligation-lookup/") }, "the recipe follows on the map")
        m.stepForward(); XCTAssertEqual(m.replayCursor, 3)
        m.stepBack(); m.stepBack(); XCTAssertEqual(m.replayCursor, 1)
        m.moveReplay(to: 2)
        XCTAssertEqual(m.openTarget, TrialsOpenRequest(target: .intake, recipe: nil, block: "intake.intent_scoring", definition: nil,
                                                       intent: "reg_change_assess", useCase: "regulatory_dockets"), "LAB-2739: the near-miss intent and the lane")
        XCTAssertEqual(m.openLabel, "Open the intent recogniser in Intake")
        var asked: [TrialsOpenRequest] = []
        m.onOpen = { asked.append($0) }
        m.openInPlace()
        XCTAssertEqual(asked.map(\.target), [.intake])
        XCTAssertTrue(FailureReplayPage.bugText(r).contains("Diverged at step 3"))

        wb.viewport = CGSize(width: 1440 - 340 - 2, height: 1000 - 92 - 30 - 48 - 36 - 230 - 46); wb.fit()
        try render(page(m, .daylight), "trials-3-failure-replayed-light")
        try render(page(m, .midnight), "trials-3-failure-replayed-dark")

        // Show expected / actual / both, path only or the whole map: the overlay is rebuilt each time.
        m.showReplay(.expected)
        XCTAssertNil(m.replayCanvas?.rehearse?.rehearsal?.divergence)
        XCTAssertEqual(m.replayCanvas?.rehearse?.rehearsal?.steps.map(\.block), r.expectedBlocks)
        m.showReplay(.actual)
        XCTAssertEqual(m.replayCanvas?.rehearse?.expectedBlocks, [])
        m.showReplay(.both)
        m.setReplayWholeMap(true)
        XCTAssertGreaterThan(m.replayCanvas?.graph.blocks.count ?? 0, wb.graph.blocks.count, "the whole map has more blocks than the path")
        m.setReplayWholeMap(false)

        // Accept new behaviour goes through `roof trials accept --behaviour`, signed with a team.yaml id (Trials T3f): a
        // note is required; the broken expectation is rewritten to what the run did and `accepted:` is appended.
        m.accept()
        XCTAssertTrue(m.acceptOutput.first?.contains("Write why") ?? false, "\(m.acceptOutput)")
        m.acceptNote = "two intents are right for this request"
        m.accept()
        // D92: Acme's `signers:` comes first in the signer list, so the default signer is the generic `owner`.
        XCTAssertTrue(m.acceptOutput.contains { $0.hasPrefix("accepted new behaviour of r03-obligation-lookup, signed owner") }, "\(m.acceptOutput)")
        XCTAssertTrue(m.acceptOutput.contains { $0.contains("1 new behaviour(s) accepted, 0 refused") }, "\(m.acceptOutput)")
        XCTAssertEqual(m.history("r03-obligation-lookup").first?.by, "owner")

        // Re-run failed stores run #3 with only the four that failed.
        m.closeReplay()
        m.rerunFailed(wait: true)
        XCTAssertEqual(m.run?.number, 3)
        XCTAssertEqual(m.run?.set, "only " + ["r03-obligation-lookup", "route-ex-license-auto-renew-near-miss", "route-int134-obligation-and-deadline", "route-int139-ambiguous-to-person"].joined(separator: ","))
        XCTAssertEqual(m.runs.map(\.number), [3, 2, 1])
    }

    /// Open in its place for a recipe block goes to the Factory at that block, with the recipe's file.
    func testARecipeDivergenceOpensInTheFactory() throws {
        let root = tmp + "/guard"
        try FileManager.default.copyItem(atPath: Self.reference, toPath: root)
        try setFile(root, "trials/scenarios/r01-go166-rule-change.yaml", "guard: {result: escalate}", "guard: {result: ok}")
        let m = TrialsPlaceModel(projectRoot: root, base: runs)
        m.load()
        m.runAll(only: ["r01-go166-rule-change"], wait: true)
        m.openReplay("r01-go166-rule-change")
        XCTAssertEqual(m.replay?.divergence?.block, "docket-change-to-action/guard")
        let t = try XCTUnwrap(m.openTarget)
        XCTAssertEqual(t.target, .factory)
        XCTAssertEqual(t.recipe, "docket-change-to-action")
        XCTAssertEqual(t.block, "guard")
        XCTAssertEqual(t.definition?.lastPathComponent, "docket-change-to-action.yaml")
        XCTAssertEqual(m.openLabel, "Open guard in the Factory")
        XCTAssertEqual(m.replayCanvas?.states["docket-change-to-action/guard"], .error)
    }
}

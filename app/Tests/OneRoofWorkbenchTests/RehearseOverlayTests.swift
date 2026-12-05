import XCTest
import SwiftUI
import AppKit
@testable import OneRoofWorkbench
@testable import OneRoofCore

/// LAB-2522 / LAB-2616 / LAB-2617 · V2 F4 · The Rehearse overlay on the workbench: its chips are the scenarios touching
/// the recipe; stepping lights the actual path block by block and the fired wire with its condition; the divergent
/// block turns red; ghosts refuse; the overlay's step model equals `oneroof-trials rehearse --json` for all 13 Acme
/// scenarios; snapshots at three moments in light and dark go to `app/build/test-artifacts/workbench/` (gitignored).
@MainActor
final class RehearseOverlayTests: XCTestCase {
    static var reference: String { AcmeFacts.t5Reference }
    static let recipes = ["docket-change-to-action", "obligation-lookup", "document-to-record"]

    func workbench(_ recipe: String = "docket-change-to-action") throws -> WorkbenchModel {
        let m = try WorkbenchModel.open(recipe: URL(fileURLWithPath: Self.reference).appendingPathComponent("recipes/\(recipe).yaml"))
        m.editor.tidy()
        return m
    }

    func cliJSON(_ args: [String]) -> (code: Int32, out: String) {
        var o: [String] = []
        let code = TrialsCLI(out: { o.append($0) }, err: { _ in }).run(args)
        return (code, o.joined(separator: "\n"))
    }

    // MARK: The hook

    func testStartPicksTheFirstChipAndStopClearsTheCanvas() throws {
        let m = try workbench()
        XCTAssertEqual(m.rehearseProjectRoot, Self.reference, "the project comes from the definition's folder")
        let r = try XCTUnwrap(m.startRehearse())
        XCTAssertTrue(m.isRehearsing)
        XCTAssertEqual(r.chips.map(\.id), ["r01-go166-rule-change", "r01-matcher-times-out", "r02-go174-webhook-rule-change", "route-int151-compare-and-bank-change-to-person",
                                                       "thread-r01-docket-follow-up-deadline", "thread-r01-resubmitted-duplicate", "variant-int016-bess-vp-rates", "variant-r01-gc-rejects",
                                                       "variant-r02-vp-asset-escalates-to-deputy", "wait-r01-gc-away-to-deputy", "writes-int002-webhook-warrant-in-budget",
                                                       "writes-r02-corrected-no-tracker-task"])
        XCTAssertEqual(r.chips.map(\.label), ["r01", "r01-matcher-times-out", "r02", "route-int151-compare-and-bank-change-to-person", "thread-r01-docket-follow-up-deadline",
                                                       "thread-r01-resubmitted-duplicate", "variant-int016-bess-vp-rates", "variant-r01-gc-rejects", "variant-r02-vp-asset-escalates-to-deputy",
                                                       "wait-r01-gc-away-to-deputy", "writes-int002-webhook-warrant-in-budget", "writes-r02-corrected-no-tracker-task"])
        XCTAssertEqual(r.selected, "r01-go166-rule-change")
        XCTAssertEqual(r.cursor, 0)
        // Step 1 is the request: every block dim, the token waits on the first block.
        XCTAssertTrue(m.graph.blocks.allSatisfy { m.states[$0.id] == .dim })
        XCTAssertEqual(m.tokens, ["cutter": "01"])
        m.stopRehearse()
        XCTAssertFalse(m.isRehearsing)
        XCTAssertTrue(m.states.isEmpty)
        XCTAssertTrue(m.tokens.isEmpty)
    }

    // MARK: Stepping lights the actual path

    func testSteppingR01LightsTheGuardsEscalateWireAndTheGate() throws {
        let m = try workbench()
        let r = try XCTUnwrap(m.startRehearse(pick: "r01"))
        let reh = try XCTUnwrap(r.rehearsal)
        let gi = try XCTUnwrap(reh.steps.firstIndex { $0.block == "guard" })
        r.move(to: gi)
        XCTAssertEqual(m.states["guard"], .lit)
        XCTAssertEqual(m.states["matcher"], .lit)
        XCTAssertEqual(m.states["mapper"], .dim)
        XCTAssertEqual(m.tokens, ["guard": "01"])
        XCTAssertEqual(r.firedHops.last?.id, "guard>mapper")
        XCTAssertEqual(r.firedHops.last?.value, "escalate")
        XCTAssertEqual(RehearseChipsLayer.chipText(r.firedHops.last!), "result ∈ ok · escalate → escalate")
        // The inspector shows the selected block's step: its input, output and how it was played.
        m.selection = .block("matcher")
        XCTAssertEqual(r.step(for: "matcher")?.tag, "mock")
        XCTAssertFalse(r.step(for: "matcher")?.output.isEmpty ?? true)

        r.stepForward()
        XCTAssertEqual(m.states["mapper"], .lit)
        r.stepBack(); r.stepBack()
        XCTAssertEqual(m.states["guard"], .dim)
        XCTAssertEqual(r.current?.block, "matcher")

        r.toEnd()
        XCTAssertTrue(r.atEnd)
        // Trials T0j: the last step is the tracker write a stand-in recorded, after the person's approval.
        XCTAssertEqual(r.current?.tag, "stand-in")
        XCTAssertEqual(r.current?.block, "tracker_task")
        XCTAssertEqual(m.states["review"], .lit)
        XCTAssertEqual(m.states["finish"], .lit, "the write's wire leads to the finish line")
        r.move(to: reh.steps.count - 2)
        XCTAssertEqual(r.current?.tag, "person")
        r.move(to: reh.steps.count - 3)
        XCTAssertEqual(m.states["review"], .wait, "the case waits at the gate")
        XCTAssertTrue(m.announcements.last?.hasPrefix("Step 10") ?? false, m.announcements.last ?? "")
    }

    func testRunAllMarksEveryChipAndTheFaultShows() throws {
        let m = try workbench()
        let r = try XCTUnwrap(m.startRehearse())
        r.runAll()
        XCTAssertEqual(r.chips.map(\.matched), Array(repeating: true, count: 12))
        r.pick("r01-matcher-times-out")
        r.toEnd()
        XCTAssertEqual(m.states["matcher"], .lit)
        XCTAssertEqual(m.states["guard"], .dim, "the guard never ran")
        XCTAssertEqual(m.states["review"], .wait)
        XCTAssertEqual(r.firedHops.map(\.id), ["cutter>shortlist", "shortlist>matcher", "matcher>review"])
        XCTAssertEqual(r.rehearsal?.steps.first { $0.block == "matcher" }.map(RehearseChipsLayer.mark), "FAULT · TIMEOUT")
    }

    func testADivergentBlockTurnsRedOnceTheCursorReachesIt() throws {
        let m = try workbench()
        let r = try XCTUnwrap(m.startRehearse(pick: "r01"))
        let reh = try divergentR01(r.session)
        // Feed the overlay a failing rehearsal the way a Replay would (§ 22.12: ReplayOverlay = RehearseOverlay fed a run).
        r.load(reh)
        r.move(to: 3)
        XCTAssertNotEqual(m.states["guard"], .error)
        r.move(to: 4)
        XCTAssertEqual(m.states["guard"], .error)
        XCTAssertEqual(r.divergentBlock, "guard")
    }

    func divergentR01(_ ses: RehearseSession) throws -> Rehearsal {
        var s = try XCTUnwrap(ses.scenario("r01"))
        s.id = "r01-must-avoid-guard"
        var path = s.expect.extra["path"]!.object
        path["avoids"] = .array([.string("guard")])
        s.expect.extra["path"] = .object(path)
        return Rehearse.rehearse(s, session: ses)
    }

    // MARK: Refusals

    func testGhostBlocksRefuseToRehearseWithTheReason() throws {
        let base = try workbench()
        var g = base.graph
        g.ghosts = [Block(id: "slot1", kind: .code, typeRef: nil, label: "verifier slot")]
        let m = WorkbenchModel(graph: g, layout: base.layout, title: "docket-change-to-action")
        let r = try XCTUnwrap(m.startRehearse(project: Self.reference))
        XCTAssertTrue(r.isRefused)
        XCTAssertTrue(r.blockers.first?.contains("ghost block verifier slot") ?? false, r.blockers.joined(separator: "; "))
        r.pick("r01")
        XCTAssertNil(r.rehearsal, "nothing runs")
        XCTAssertTrue(m.states.isEmpty)
        XCTAssertTrue(m.announcements.last?.hasPrefix("Rehearse is off") ?? false)
    }

    // MARK: The CLI equals the overlay, for all 13

    func testCLIJSONEqualsTheOverlaysStepModelForAllThirteen() throws {
        let sessions = try Self.recipes.map { try RehearseSession.open(projectRoot: Self.reference, recipe: $0) }
        let all = sessions[0].all
        XCTAssertEqual(all.count, 32)
        var compared = 0
        for s in all {
            let recipe = sessions.first { $0.scenarios.contains { $0.id == s.id } }?.recipe ?? "docket-change-to-action"
            let m = try workbench(recipe)
            let r = try XCTUnwrap(m.startRehearse(pick: s.id))
            let overlay = try XCTUnwrap(r.rehearsal, s.id)
            let c = cliJSON(["rehearse", recipe, "--sample", s.id, "--project", Self.reference, "--json"])
            XCTAssertEqual(c.code, 0, s.id)
            let cli = try Rehearsal.decode(Data(c.out.utf8))
            XCTAssertEqual(cli.withoutTimings, overlay.withoutTimings, s.id)
            XCTAssertEqual(cli.withoutTimings.json, overlay.withoutTimings.json, "\(s.id): byte-equal JSON")
            compared += 1
        }
        XCTAssertEqual(compared, 32)
    }

    // MARK: Make this a scenario

    func testMakeThisAScenarioOnTheReadOnlyReferenceKeepsTheDraftToCopy() throws {
        let m = try workbench()
        let r = try XCTUnwrap(m.startRehearse(pick: "r01"))
        let d = try XCTUnwrap(r.makeScenario())
        XCTAssertEqual(d.file, "trials/scenarios/r01-go166-rule-change-rehearsed.yaml")
        XCTAssertTrue(r.draftMessage?.contains("read-only") ?? false, r.draftMessage ?? "")
        XCTAssertFalse(FileManager.default.fileExists(atPath: Self.reference + "/" + d.file), "the reference is never written")
    }

    // MARK: Snapshots: three moments, light and dark

    func testSnapshotsAtThreeMomentsLightAndDark() throws {
        let size = CGSize(width: 1500, height: 1000)
        let moments: [(name: String, setup: (WorkbenchModel) throws -> Void)] = [
            ("1-r01-start", { m in _ = try XCTUnwrap(m.startRehearse(pick: "r01")) }),
            ("2-r01-guard-escalates", { m in
                let r = try XCTUnwrap(m.startRehearse(pick: "r01"))
                r.move(to: (r.rehearsal?.steps.firstIndex { $0.block == "mapper" })!)
                m.selection = .block("guard")
            }),
            ("3-matcher-times-out-end", { m in
                let r = try XCTUnwrap(m.startRehearse(pick: "r01-matcher-times-out"))
                r.runAll(); r.pick("r01-matcher-times-out"); r.toEnd()
                m.selection = .block("matcher")
            }),
            ("4-divergence", { m in
                let r = try XCTUnwrap(m.startRehearse(pick: "r01"))
                r.load(try self.divergentR01(r.session)); r.toEnd()
            }),
        ]
        for theme in [ThemeName.daylight, .midnight] {
            for (name, setup) in moments {
                let m = try workbench()
                m.viewport = CGSize(width: size.width - 232 - 300 - 2, height: 560)
                m.fit()
                try setup(m)
                let r = ImageRenderer(content: WorkbenchView(model: m, theme: theme, snapshot: true).frame(width: size.width, height: size.height))
                r.scale = 2
                let img = try XCTUnwrap(r.cgImage, name)
                let rep = NSBitmapImageRep(cgImage: img)
                let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
                try png.write(to: WorkbenchSnapshotTests.out.appendingPathComponent("rehearse-\(name)-\(theme.isDark ? "dark" : "light").png"))
                XCTAssertEqual(img.width, Int(size.width * 2))
            }
        }
    }
}

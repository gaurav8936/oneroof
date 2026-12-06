import XCTest
import SwiftUI
import AppKit
@testable import OneRoofWorkbench
@testable import OneRoofCore

/// LAB-2706 · LAB-2707 · LAB-2708 · Trials T2b–T2d · the rig workbench on real Acme files: its lanes, the new block kinds,
/// PASS / FAIL tags from the newest stored run, the `trials/rig.layout.json` sidecar, the contract inspector's
/// scenarios on a wire, a draft recipe flagged X11 and drawn on the rig, and the invariants panel. Snapshots, light and
/// dark, go to `app/build/test-artifacts/trials/` (gitignored), next to T1's.
@MainActor
final class RigWorkbenchTests: XCTestCase {
    static var reference: String { AcmeFacts.t5Reference }   // T2b's hand counts
    var tmp = ""
    var runs = ""

    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("rig-wb-\(UUID().uuidString)").path
        runs = tmp + "/trial-runs"
        try FileManager.default.createDirectory(atPath: runs, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(atPath: tmp) }

    func replace(_ root: String, _ rel: String, _ from: String, _ to: String) throws {
        let f = root + "/" + rel
        let text = try String(contentsOfFile: f, encoding: .utf8)
        XCTAssertTrue(text.contains(from), "\(rel) says \(from)")
        try text.replacingOccurrences(of: from, with: to).write(toFile: f, atomically: true, encoding: .utf8)
    }

    /// A writable Acme copy.
    func acmeCopy(_ name: String = "acme") throws -> String {
        let root = tmp + "/" + name
        try FileManager.default.copyItem(atPath: Self.reference, toPath: root)
        try replace(root, "system.yaml", "\"read_only\": true", "\"read_only\": false")
        return root
    }

    /// A writable Acme copy with one stored run (all-mock, every scenario), its Trials place on the Rig tab.
    func withRun(_ name: String = "acme", before: ((String) throws -> Void)? = nil) throws -> (root: String, trials: TrialsPlaceModel, rig: RigWorkbenchModel) {
        let root = try acmeCopy(name)
        try before?(root)
        let m = TrialsPlaceModel(projectRoot: root, base: runs)
        m.load()
        m.runAll(trigger: "roof trials run", wait: true)
        XCTAssertNotNil(m.run)
        m.tab = .rig
        return (root, m, try XCTUnwrap(m.rig))
    }

    func board(_ root: String, run: StoredRun? = nil) throws -> RigBoard {
        let p = try SystemProject.load(root)
        return RigBoard.build(project: p, context: CheckContext.loadWithCrossPlace(project: root), run: run)
    }

    // MARK: T2b · lanes

    func testTheRigHasLanesForSourcesClockSystemCastAndStandIns() throws {
        let b = try board(Self.reference)
        XCTAssertEqual(b.blocks(in: .sources).map(\.id), ["source:samples"])
        XCTAssertEqual(b.blocks(in: .sources).first?.sub, "samples · 12 requests")
        XCTAssertEqual(b.blocks(in: .clock).map(\.id), ["clock"])
        XCTAssertEqual(b.blocks(in: .clock).first?.sub, "virtual · today 2026-12-03")
        XCTAssertEqual(b.blocks(in: .system).filter { $0.kind == .place }.map(\.id),
                       ["place:contract", "place:recipe:docket-change-to-action", "place:recipe:document-to-record", "place:recipe:obligation-lookup", "place:package"])
        XCTAssertEqual(b.blocks(in: .system).filter { $0.kind == .slot }.map(\.id),
                       ["slot:fast-reader", "slot:intent-refiner", "slot:judge", "slot:matcher", "slot:strong-reader", "slot:warrant-writer"])
        XCTAssertEqual(b.blocks(in: .cast).map(\.id), ["cast:review"])
        XCTAssertEqual(b.blocks(in: .cast).first?.sub, "12 people · first match")
        XCTAssertEqual(b.blocks(in: .standIns).map(\.id), ["standin:compliance-tracker", "standin:contract-register", "standin:erp", "standin:vendor-risk"])

        // Every lane gets a rectangle that holds its blocks.
        let l = b.defaultLayout()
        let rects = b.laneRects(l)
        XCTAssertEqual(rects.map(\.lane), RigLane.allCases)
        for (lane, r) in rects {
            for blk in b.blocks(in: lane) {
                let p = try XCTUnwrap(l.positions[blk.id])
                XCTAssertTrue(p.x >= r.x && p.y >= r.y && p.x + RigBoard.blockSize.width <= r.x + r.width && p.y + RigBoard.blockSize.height <= r.y + r.height,
                              "\(blk.id) inside the \(lane.title) lane")
            }
        }
        XCTAssertEqual(Set(b.blocks.map(\.id)), Set(l.positions.keys), "every block is placed")
        // Blocks in a lane never overlap.
        let placed = b.blocks.filter { $0.lane != nil }.map { blk -> CGRect in
            let p = l.positions[blk.id]!; return CGRect(x: p.x, y: p.y, width: RigBoard.blockSize.width, height: RigBoard.blockSize.height)
        }
        for i in placed.indices { for j in placed.indices where j > i { XCTAssertFalse(placed[i].intersects(placed[j]), "\(i) and \(j) overlap") } }

        // Wires: the source feeds the contract; the contract routes to each recipe (contracts); the recipe that writes
        // feeds the stand-in; recipes with a review gate ask the cast; the clock fast-forwards the cast's gates.
        XCTAssertNotNil(b.wire("source:samples>place:contract"))
        for r in ["docket-change-to-action", "document-to-record", "obligation-lookup"] {
            let w = try XCTUnwrap(b.wire("place:contract>place:recipe:\(r)"))
            XCTAssertTrue(w.isContract)
            XCTAssertNotNil(b.contracts[w.id], "a contract inspector for \(r)")
        }
        XCTAssertNotNil(b.wire("place:recipe:docket-change-to-action>standin:compliance-tracker"))
        for sys in ["contract-register", "erp", "vendor-risk"] { XCTAssertNotNil(b.wire("place:recipe:document-to-record>standin:\(sys)"), sys) }   // LAB-2795
        XCTAssertNotNil(b.wire("place:recipe:docket-change-to-action>cast:review"))
        XCTAssertEqual(b.wire("clock>cast:review")?.dashed, true)
        XCTAssertEqual(b.wire("slot:matcher>place:recipe:docket-change-to-action")?.label, "plays matcher")
        XCTAssertNotNil(b.wire("slot:intent-refiner>place:contract"))
        XCTAssertFalse(b.wires.filter { !$0.from.hasPrefix("place:") || !$0.to.hasPrefix("place:") }.contains { $0.isContract })
        XCTAssertTrue(b.rigOnDisk)
        XCTAssertEqual(b.countLine, "Acme 2015 · 3 recipes · 1 cast · 4 stand-ins · 8 probes · 1 fault")
    }

    // MARK: T2b · kinds

    func testTheFourNewKindsHaveTheirShapesAndTokenColoursInEveryTheme() throws {
        XCTAssertEqual(RigKind.allCases.filter(\.isNew), [.place, .probe, .fault, .scenario])
        XCTAssertEqual([RigKind.place, .probe, .fault, .scenario].map(\.glyph), ["▣", "◎", "ϟ", "❏"], "§ 3.1's glyphs, for text")
        let light = ThemeName.daylight.tokens
        XCTAssertEqual(light.rig(.probe).fill, RGB(0xFDEAF3)); XCTAssertEqual(light.rig(.probe).border, RGB(0xBE185D))
        XCTAssertEqual(light.rig(.fault).fill, RGB(0xFFF0EE)); XCTAssertEqual(light.rig(.fault).border, RGB(0xB42318))
        XCTAssertEqual(light.rig(.scenario).fill, RGB(0xF7F9FE)); XCTAssertEqual(light.rig(.scenario).border, RGB(0x1F63D8))
        XCTAssertEqual(light.rig(.place).border, RGB(0x1D1D1F)); XCTAssertEqual(light.rig(.place).fill, light.canvas)
        XCTAssertGreaterThan(light.rigBorderWidth(.place), light.rigBorderWidth(.probe), "a place has the thick border")
        for theme in ThemeName.allCases {
            let t = theme.tokens
            for k in RigKind.allCases {
                let c = t.rig(k)
                XCTAssertGreaterThanOrEqual(RGB.contrast(c.ink, c.fill), 4.5, "\(theme) \(k) label reads")
            }
            XCTAssertGreaterThanOrEqual(RGB.contrast(t.rigTagInk, t.rigPass), 4.0, "\(theme) PASS")
            XCTAssertGreaterThanOrEqual(RGB.contrast(t.rigTagInk, t.rigFail), 4.5, "\(theme) FAIL")
        }

        let b = try board(Self.reference)
        XCTAssertEqual(Set(b.blocks.map(\.kind)), Set(RigKind.allCases).subtracting([.scenario]), "scenario cards draw in the inspector and trial-set views")
        // Probes, aggregated per kind and target.
        XCTAssertEqual(b.blocks.filter { $0.kind == .probe }.map(\.id), [
            "probe:asks:cast:review", "probe:never:place:recipe:docket-change-to-action",
            // Trials T3g: `never` probes on a document story (no record written) and a `writes` probe on the ERP (AP's approve;
            // LAB-2795: invoices route there).
            "probe:never:place:recipe:document-to-record",
            "probe:route:place:contract>place:recipe:docket-change-to-action", "probe:route:place:contract>place:recipe:document-to-record",
            "probe:route:place:contract>place:recipe:obligation-lookup", "probe:writes:standin:compliance-tracker",
            "probe:writes:standin:erp",
        ])
        XCTAssertEqual(b.block("probe:writes:standin:compliance-tracker")?.attachedTo, "standin:compliance-tracker")
        XCTAssertEqual(b.block("probe:never:place:recipe:docket-change-to-action")?.label, "invariant")
        let fault = try XCTUnwrap(b.blocks.first { $0.kind == .fault })
        XCTAssertEqual(fault.label, "matcher timeout")
        XCTAssertEqual(fault.attachedTo, "slot:matcher")
        XCTAssertEqual(fault.sub, "F-01")
        XCTAssertNil(fault.lane)
        XCTAssertEqual(b.block("slot:matcher")?.badge, "MOCK")
        XCTAssertNil(b.block("place:recipe:docket-change-to-action")?.badge)
        XCTAssertEqual(b.block("place:recipe:docket-change-to-action")?.sub, "recipe v1 · 12 blocks")
    }

    // MARK: T2b · tags

    func testTagsComeFromTheNewestStoredRun() throws {
        XCTAssertTrue(try board(Self.reference).blocks.allSatisfy { $0.tag == nil }, "no stored run, no tags")
        let (root, trials, rig) = try withRun()
        let run = try XCTUnwrap(trials.run)
        XCTAssertEqual(run.failed, 0)
        let b = try XCTUnwrap(rig.board)
        for id in ["place:contract", "place:recipe:docket-change-to-action", "place:recipe:document-to-record", "place:recipe:obligation-lookup",
                   "probe:route:place:contract>place:recipe:obligation-lookup", "probe:writes:standin:compliance-tracker", "standin:compliance-tracker", "standin:contract-register", "standin:erp", "standin:vendor-risk"] {
            XCTAssertEqual(b.block(id)?.tag, .pass, id)
        }
        XCTAssertEqual(b.blocks.first { $0.kind == .fault }?.tag, .pass)
        XCTAssertNil(b.block(RigBoard.packageId)?.tag, "the package is not on any path")

        // Lower the intake threshold: r03's near-miss intent counts and r03 breaks at the intent recogniser (T1's case).
        try replace(root, "intake/controls.defaults.yaml", "\"intent_threshold\": 0.85", "\"intent_threshold\": 0.80")
        trials.load()
        trials.runAll(trigger: "save · intake/controls.defaults.yaml", wait: true)
        XCTAssertEqual(trials.run?.number, 2)
        let b2 = try XCTUnwrap(rig.board)
        XCTAssertEqual(b2.run?.number, 2, "the rig follows the newest run")
        XCTAssertEqual(b2.block("place:contract")?.tag, .fail, "r03 failed at the intent recogniser, inside the contract place")
        let failing = Set(trials.run!.scenarios.filter(\.failed).map(\.id))
        XCTAssertTrue(failing.contains("r03-obligation-lookup"), "\(failing)")
        let route = try XCTUnwrap(b2.block("probe:route:place:contract>place:recipe:obligation-lookup"))
        XCTAssertEqual(route.tag, route.scenarios.contains(where: failing.contains) ? .fail : .pass)
    }

    // MARK: T2b · the layout sidecar

    func testTheLayoutSidecarRoundTrips() throws {
        let root = try acmeCopy()
        let rig = RigWorkbenchModel(projectRoot: root)
        rig.load()
        XCTAssertNil(RigLayoutFile.read(root), "no sidecar until something moves")
        let b = try XCTUnwrap(rig.board)
        XCTAssertEqual(rig.layout, b.defaultLayout())

        // Drag the matcher slot: what is pinned to it (the fault) moves with it.
        let fault = try XCTUnwrap(b.blocks.first { $0.kind == .fault })
        let slot0 = rig.position("slot:matcher"), fault0 = rig.position(fault.id)
        let start = rig.dragStart("slot:matcher")
        rig.move("slot:matcher", by: 40, 20, from: start)
        XCTAssertEqual(rig.position("slot:matcher"), GraphPoint(x: slot0.x + 40, y: slot0.y + 20))
        XCTAssertEqual(rig.position(fault.id), GraphPoint(x: fault0.x + 40, y: fault0.y + 20))
        XCTAssertTrue(rig.saveLayout())

        let saved = try XCTUnwrap(RigLayoutFile.read(root))
        XCTAssertEqual(saved.positions["slot:matcher"], GraphPoint(x: slot0.x + 40, y: slot0.y + 20))
        XCTAssertEqual(Set(saved.positions.keys), Set(b.blocks.map(\.id)))
        // Byte for byte: encode → decode → encode.
        let bytes = try Data(contentsOf: RigLayoutFile.url(root))
        XCTAssertEqual(try RigLayoutFile.encode(saved), bytes)
        let text = String(decoding: bytes, as: UTF8.self)
        XCTAssertTrue(text.contains("\"positions\" : {") && text.contains("\"version\" : 1"), "GraphLayout's format, keys sorted: \(text.prefix(200))")
        // A fresh model reads it back.
        let again = RigWorkbenchModel(projectRoot: root)
        again.load()
        XCTAssertEqual(again.layout.positions, rig.layout.positions)
        // The sidecar matches the layout schema (X9) and the project stays clean.
        let report = CrossPlaceChecks.run(project: root)
        XCTAssertFalse(report.problems.contains { $0.message.contains("rig.layout.json") }, report.text)
        XCTAssertTrue(report.ok, report.text)
        // A position the sidecar does not know (a new block) falls back to the default; Tidy writes the defaults.
        rig.tidy()
        XCTAssertEqual(RigLayoutFile.read(root)?.positions, b.defaultLayout().positions)

        // A read-only project keeps positions for the session and says so.
        let ro = RigWorkbenchModel(projectRoot: Self.reference)
        ro.load()
        ro.move("clock", by: 10, 10, from: ro.dragStart("clock"))
        XCTAssertFalse(ro.saveLayout())
        XCTAssertTrue(ro.message?.contains("read-only") == true)
        XCTAssertNil(RigLayoutFile.read(Self.reference))
    }

    // MARK: T2c · the contract inspector

    func testTheContractInspectorShowsTheScenariosCrossingAWireOnAcme() throws {
        let (_, trials, rig) = try withRun()
        let run = try XCTUnwrap(trials.run)
        let wire = "place:contract>place:recipe:docket-change-to-action"
        rig.select(.wire(wire))
        let c = try XCTUnwrap(rig.contract)
        // Independently: the stored scenarios whose intake routed to the recipe.
        let expected = run.scenarios.filter { $0.evidence?.intake["decision"]?.string == "route" && $0.evidence?.intake["recipe"]?.string == "docket-change-to-action" }.map(\.id)
        XCTAssertEqual(c.scenarios, expected)
        XCTAssertEqual(Set(c.scenarios), ["r01-go166-rule-change", "r02-go174-webhook-rule-change", "wait-r01-gc-away-to-deputy", "r01-matcher-times-out",
                                          "thread-r01-resubmitted-duplicate", "thread-r01-docket-follow-up-deadline", "variant-int016-bess-vp-rates",
                                          "variant-r01-gc-rejects", "variant-r02-vp-asset-escalates-to-deputy", "writes-int002-webhook-warrant-in-budget",
                                          "writes-r02-corrected-no-tracker-task"])
        XCTAssertEqual(c.scenariosFrom, "run #1")
        XCTAssertEqual(c.total, run.total)
        XCTAssertEqual(c.title, "Intake contract → docket-change-to-action")
        XCTAssertEqual(c.sends, "request · reg_change_assess")
        XCTAssertEqual(rig.board!.contracts["place:contract>place:recipe:obligation-lookup"]!.sends, "request · reg_obligation_question, reg_filing_deadline")
        XCTAssertTrue(c.accepts.contains("use case regulatory_dockets"), c.accepts)
        XCTAssertTrue(c.classesOK)
        XCTAssertEqual(c.pins.first, "recipe v1 ✓")
        XCTAssertTrue(c.pins.contains { $0.hasPrefix("in package 2015.1") })
        XCTAssertTrue(c.pins.contains("2 of 2 model slots pinned ✓"), "\(c.pins)")
        XCTAssertEqual(c.probes.map(\.label), ["expect route"])
        XCTAssertTrue(c.holds)
        XCTAssertEqual(c.problems, [])

        // The other wires carry their own scenarios, none twice.
        let all = ["docket-change-to-action", "document-to-record", "obligation-lookup"].flatMap { rig.board!.contracts["place:contract>place:recipe:\($0)"]!.scenarios }
        XCTAssertEqual(all.count, Set(all).count)
        XCTAssertTrue(rig.board!.contracts["place:contract>place:recipe:obligation-lookup"]!.scenarios.contains("r03-obligation-lookup"))
        XCTAssertFalse(all.contains("r11-out-of-scope"), "a refused request crosses no contract wire")

        // With no stored run, the inspector lists the scenarios expected to cross.
        let expectedOnly = try board(Self.reference).contracts[wire]!
        XCTAssertEqual(expectedOnly.scenariosFrom, "expected (no stored run)")
        XCTAssertEqual(Set(expectedOnly.scenarios), Set(c.scenarios))
    }

    // MARK: T2d · X11 and X problems on the rig

    func testADraftRecipeInTheRigIsFlaggedX11AndDrawnOnTheRig() throws {
        let root = try acmeCopy()
        try replace(root, "recipes/document-to-record.yaml", "  \"version\": 1,\n", "  \"version\": 1,\n  \"status\": \"draft\",\n")
        let b = try board(root)
        let place = "place:recipe:document-to-record", wire = "place:contract>place:recipe:document-to-record"
        XCTAssertEqual(b.block(place)?.badge, "DRAFT")
        XCTAssertEqual(b.blockProblems[place]?.map(\.check), ["X11"])
        XCTAssertEqual(b.blockProblems[place]?.first?.severity, .error)
        XCTAssertEqual(b.wireProblems[wire]?.map(\.check), ["X11"], "the handoff's red wire into the draft")
        XCTAssertEqual(b.contracts[wire]?.holds, false)
        XCTAssertTrue(b.contracts[wire]!.pins.first!.contains("draft"))
        XCTAssertNil(b.blockProblems["place:recipe:docket-change-to-action"])
        let rig = RigWorkbenchModel(projectRoot: root)
        rig.load()
        XCTAssertEqual(rig.severity(block: place), .error)
        XCTAssertEqual(rig.severity(wire: wire), .error)
        XCTAssertTrue(rig.problemLine.hasPrefix("X11: document-to-record v1 is a draft in the rig"), rig.problemLine)
    }

    func testEveryXProblemIsDrawnOnTheBlocksAndWiresItNames() throws {
        // X1: an intent routes to a recipe whose use case differs → the contract, the recipe and the wire between.
        let root = try acmeCopy()
        try replace(root, "recipes/obligation-lookup.yaml", "\"use_case\": \"regulatory_dockets\"", "\"use_case\": \"document_processing\"")
        let b = try board(root)
        let x1 = b.problems.filter { $0.check == "X1" }
        XCTAssertFalse(x1.isEmpty)
        XCTAssertTrue(b.blockProblems["place:recipe:obligation-lookup"]?.contains { $0.check == "X1" } == true)
        XCTAssertTrue(b.blockProblems["place:contract"]?.contains { $0.check == "X1" } == true)
        XCTAssertTrue(b.wireProblems["place:contract>place:recipe:obligation-lookup"]?.contains { $0.check == "X1" } == true)
        // Every problem lands somewhere on the rig (a block or a wire).
        for p in b.problems {
            let drawn = b.blockProblems.values.contains { $0.contains(p) } || b.wireProblems.values.contains { $0.contains(p) }
            XCTAssertTrue(drawn, "\(p.check) \(p.message) is drawn")
        }
        // X3/X5 on an agent → its model slot.
        let root2 = try acmeCopy("acme2")
        try replace(root2, "agents/matcher.yaml", "\"mock\": \"recordings/matcher.jsonl\"", "\"mock\": \"recordings/nowhere.jsonl\"")
        let b2 = try board(root2)
        XCTAssertTrue(b2.problems.contains { $0.check == "X5" }, "\(b2.problems.map(\.check))")
        XCTAssertTrue(b2.blockProblems["slot:matcher"]?.contains { $0.check == "X5" } == true, "\(b2.blockProblems.keys.sorted())")
    }

    // MARK: T0i stand-ins on the rig, X12 drawn

    func testStandInsShowTheirRecordedWrites() throws {
        let (_, trials, rig) = try withRun()
        let b = try XCTUnwrap(rig.board)
        let run = try XCTUnwrap(trials.run)
        for sys in ["compliance-tracker", "contract-register", "erp", "vendor-risk"] {
            let blk = try XCTUnwrap(b.block("standin:\(sys)"))
            // Independently: the run's recorded writes to this system.
            let n = run.scenarios.reduce(0) { $0 + ($1.evidence?.writes ?? []).filter { $0["system"]?.string == sys }.count }
            XCTAssertGreaterThan(n, 0, "\(sys) got writes in run #1")
            XCTAssertEqual(blk.writes.count, n, sys)
            XCTAssertEqual(blk.sub, "records writes · \(n) write\(n == 1 ? "" : "s") in run #1")
            XCTAssertTrue(blk.writes.allSatisfy { $0.contains(" · \(sys) · ") }, "\(blk.writes)")
            XCTAssertEqual(blk.tag, .pass)
        }
        XCTAssertTrue(b.block("standin:compliance-tracker")!.writes.contains { $0.hasPrefix("S-01 · compliance-tracker") }, "r01 writes the tracker task")
        XCTAssertTrue(b.block("standin:compliance-tracker")!.scenarios.contains("r01-go166-rule-change"))
    }

    func testX12IsDrawnOnTheStandInAndTheWriteWire() throws {
        let root = try acmeCopy()
        // Take the ERP out of the rig's stand-ins: document-to-record's invoices have nowhere to go (LAB-2795).
        let rigPath = root + "/" + Rig.file
        var rigValue = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: rigPath))) as! [String: Any]
        rigValue["stand_ins"] = (rigValue["stand_ins"] as! [[String: Any]]).filter { $0["system"] as? String != "erp" }
        try JSONSerialization.data(withJSONObject: rigValue, options: [.prettyPrinted, .sortedKeys]).write(to: URL(fileURLWithPath: rigPath))
        let b = try board(root)
        let x12 = b.problems.filter { $0.check == "X12" }
        // The recipe's write, and every story with a `writes` or `never: writes` probe on the ERP, which needs a stand-in
        // to be checked at all: the r09 follow-up story (Trials T0m), and since Trials T3g int-089, int-124, the r05
        // thread and AP's approve (Procurement's reject probes the contract register since LAB-2795).
        XCTAssertEqual(x12.count, 6, "\(b.problems.map(\.message))")
        XCTAssertTrue(x12.contains { $0.message.hasPrefix("thread-r09-bank-change-follow-up expects writes to erp, which has no stand-in") }, "\(x12.map(\.message))")
        XCTAssertNotNil(b.block("standin:erp"), "the recipe's write still shows the system on the rig")
        XCTAssertEqual(Set(b.blockProblems["standin:erp"]?.map(\.check) ?? []), ["X12"])
        XCTAssertNil(b.blockProblems["standin:compliance-tracker"], "the stand-in that exists is not marked")
        XCTAssertEqual(b.blockProblems["place:recipe:document-to-record"]?.map(\.check), ["X12"])
        XCTAssertEqual(b.wireProblems["place:recipe:document-to-record>standin:erp"]?.map(\.check), ["X12"])
    }

    // MARK: T2d · the invariants panel

    func testTheInvariantsPanelShowsI1toI7OnOffAndTheLastRun() throws {
        XCTAssertEqual(try board(Self.reference).invariants.map(\.line), Array(repeating: "no stored run yet", count: 7))
        let (root, trials, rig) = try withRun()
        let rows = try XCTUnwrap(rig.board?.invariants)
        XCTAssertEqual(rows.map(\.id), ["I1", "I2", "I3", "I4", "I5", "I6", "I7"])
        XCTAssertTrue(rows.allSatisfy(\.on))
        let n = trials.run!.scenarios.filter { $0.result != "skipped" }.count
        for r in rows where r.id != "I4" {
            XCTAssertTrue(r.failed.isEmpty, "\(r.id): \(r.line)")
            XCTAssertGreaterThan(r.checked, 0, r.id)
            XCTAssertLessThanOrEqual(r.checked, n)
            XCTAssertTrue(r.line.hasPrefix("held in "), r.line)
        }
        let i4 = rows.first { $0.id == "I4" }!
        XCTAssertTrue(i4.checked > 0 ? i4.line.hasPrefix("held in ") : i4.line.contains("T0i"), i4.line)
        XCTAssertEqual(rows.first { $0.id == "I3" }?.title, "every case ends at a person, a refusal or a finish line")

        // Switching one off writes the rig, which still reads, and the panel follows.
        XCTAssertTrue(rig.setInvariant("I6", on: false))
        let p = try SystemProject.load(root)
        XCTAssertEqual(Rig.load(p)?.isOn("I6"), false)
        XCTAssertEqual(rig.board?.invariants.first { $0.id == "I6" }?.on, false)
        XCTAssertEqual(rig.board?.invariants.first { $0.id == "I6" }?.line, "off in the rig: no run checks it")
        XCTAssertEqual(CrossPlaceChecks.run(project: root).errors, 0)
        XCTAssertFalse(RigWorkbenchModel(projectRoot: Self.reference).setInvariant("I6", on: false), "no board yet")
    }

    func testTheRigTabIsEnabledAndPullInWritesTheRig() throws {
        XCTAssertNil(TrialsTab.rig.comes, "the Rig tab is built")
        let root = try acmeCopy()
        try FileManager.default.removeItem(atPath: root + "/" + Rig.file)
        let rig = RigWorkbenchModel(projectRoot: root)
        rig.load()
        XCTAssertEqual(rig.board?.rigOnDisk, false, "the board shows the pulled rig")
        XCTAssertTrue(rig.yaml.hasPrefix("{\n  \"rig\": 1,"))
        XCTAssertTrue(rig.pullIn())
        XCTAssertEqual(rig.board?.rigOnDisk, true)
        XCTAssertEqual(try String(contentsOfFile: root + "/" + Rig.file, encoding: .utf8), try String(contentsOfFile: Self.reference + "/" + Rig.file, encoding: .utf8))
        XCTAssertFalse(RigWorkbenchModel(projectRoot: Self.reference).pullIn(), "the reference is read-only")
    }

    // MARK: Snapshots

    static var out: URL { TrialsPlaceViewTests.out }
    static let size = CGSize(width: 1440, height: 1000)

    @discardableResult
    func render<V: View>(_ v: V, _ name: String) throws -> CGImage {
        let r = ImageRenderer(content: v.frame(width: Self.size.width, height: Self.size.height))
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

    func testSnapshotsOfTheRigLightAndDark() throws {
        let (_, trials, rig) = try withRun()
        XCTAssertEqual(trials.tab, .rig)
        try render(page(trials, .daylight), "trials-rig-light")
        try render(page(trials, .midnight), "trials-rig-dark")
        rig.select(.wire("place:contract>place:recipe:docket-change-to-action"))
        try render(page(trials, .daylight), "trials-rig-contract-light")
        if let ms = rig.buildMs { print("rig board build on Acme (project, X1–X12, board): \(String(format: "%.0f", ms)) ms") }
    }

    func testSnapshotsOfADraftRecipeOnTheRig() throws {
        let (_, trials, rig) = try withRun("acme-draft") { root in
            try self.replace(root, "recipes/document-to-record.yaml", "  \"version\": 1,\n", "  \"version\": 1,\n  \"status\": \"draft\",\n")
        }
        rig.select(.wire("place:contract>place:recipe:document-to-record"))
        XCTAssertEqual(rig.contract?.problems.map(\.check), ["X11"])
        try render(page(trials, .daylight), "trials-rig-draft-light")
        try render(page(trials, .midnight), "trials-rig-draft-dark")
    }
}

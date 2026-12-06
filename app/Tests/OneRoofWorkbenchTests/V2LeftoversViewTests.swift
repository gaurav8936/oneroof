import XCTest
import SwiftUI
import AppKit
@testable import OneRoofWorkbench
@testable import OneRoofCore

/// LAB-2671 · LAB-2687 · LAB-2735 · LAB-2737 · LAB-2740 · V2 per-phase leftovers (lane C), the workbench half: the amber
/// port glyph; the intake's steps as blocks while rehearsing and the draft level; contract board drags, new cards and
/// the controls in place; the Model slot's ladder and Compare with vN; New system's Rehearse; the store inspector and
/// the retrieval index slot. Snapshots, light and dark, go to `app/build/test-artifacts/v2-leftovers/` (gitignored).
@MainActor
final class V2LeftoversViewTests: XCTestCase {
    static var out: URL {
        let u = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("build/test-artifacts/v2-leftovers")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    static var reference: String { WorkbenchSnapshotTests.reference }
    let f5 = IntakeAgentsBuildViewTests()
    let factory = FactoryBuildViewTests()
    let themes: [(ThemeName, String)] = [(.daylight, "light"), (.midnight, "dark")]

    func projectCopy() throws -> String {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("v2l-view-\(UUID().uuidString)")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: Self.reference), to: u)
        let sys = u.appendingPathComponent("system.yaml")
        try String(contentsOf: sys, encoding: .utf8).replacingOccurrences(of: "\"read_only\": true", with: "\"read_only\": false").write(to: sys, atomically: true, encoding: .utf8)
        addTeardownBlock { try? FileManager.default.removeItem(at: u) }
        return u.path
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
        XCTAssertEqual(img.width, Int(size.width * 2))
        return img
    }

    func workbenchPage(_ m: WorkbenchModel, _ theme: ThemeName) -> some View {
        WorkbenchView(model: m, theme: theme, snapshot: true)
    }

    // MARK: LAB-2671 · the amber port glyph

    /// Acme's docket with one output no longer marked recorded only: C7 warns on that port.
    func docketWithAnUnreadOutput() throws -> WorkbenchModel {
        let url = URL(fileURLWithPath: Self.reference).appendingPathComponent("recipes/docket-change-to-action.yaml")
        let m = try factory.designer(url)
        var g = m.graph
        let i = try XCTUnwrap(g.blocks.firstIndex { $0.properties[C7EveryOutputIsRead.recordedKey] != nil })
        g.blocks[i].properties[C7EveryOutputIsRead.recordedKey] = nil
        let w = WorkbenchModel(graph: g, layout: m.layout, title: m.title)
        w.useChecks(CheckContext.load(project: Self.reference))
        w.viewport = m.viewport
        w.fit()
        return w
    }

    func testAPortWithAWarningGetsAnAmberGlyph() throws {
        let m = try docketWithAnUnreadOutput()
        let warn = try XCTUnwrap(m.problems.first { $0.check == "C7" && $0.severity == .warning })
        guard case .port(let b, let p)? = warn.at.first else { return XCTFail("C7 points at a port") }
        XCTAssertEqual(m.portWarning(b, p)?.id, warn.id)
        XCTAssertNil(m.portWarning(b, "no-such-port"))
        XCTAssertNil(m.portWarning("finish", "in"))
        // Amber reads on the canvas in both themes (3:1, the status bar).
        for (theme, _) in themes {
            let t = theme.tokens
            XCTAssertGreaterThanOrEqual(RGB.contrast(t.portWarning, t.canvas), 3, "\(theme)")
        }
        for (theme, suffix) in themes {
            let w = try docketWithAnUnreadOutput()
            w.selection = .block(b)
            try render(workbenchPage(w, theme), CGSize(width: 1500, height: 960), "v2l-port-warning-\(suffix)")
        }
    }

    // MARK: LAB-2687 · intake blocks while rehearsing; the draft level

    func rehearsing(_ key: String) throws -> (WorkbenchModel, RehearseOverlayModel) {
        let m = try WorkbenchModel.open(recipe: URL(fileURLWithPath: AcmeFacts.t5Reference).appendingPathComponent("recipes/docket-change-to-action.yaml"))
        m.editor.tidy()
        m.viewport = CGSize(width: 1500 - 232 - 300 - 2, height: 560)
        let r = try XCTUnwrap(m.startRehearse(pick: key))
        m.fit()
        return (m, r)
    }

    func testTheIntakesStepsShowAsBlocksLeftOfTheRecipeWhileRehearsing() throws {
        let (m, r) = try rehearsing("r01")
        let lane = try XCTUnwrap(r.intakeLane)
        let reh = try XCTUnwrap(r.rehearsal)
        XCTAssertEqual(lane.items.map(\.id), reh.intake.map(\.block))
        XCTAssertTrue(lane.items.allSatisfy { $0.id.hasPrefix("intake.") }, "\(lane.items.map(\.id))")
        XCTAssertGreaterThanOrEqual(lane.items.count, 3)
        XCTAssertTrue(lane.items.allSatisfy { $0.rect.maxX < m.scene.bounds.minX }, "never over the recipe")
        XCTAssertTrue(lane.items.allSatisfy { $0.tone == .current }, "step 1 is the intake")
        let entry = try XCTUnwrap(lane.entry)
        XCTAssertEqual(lane.wire?.to.x, m.scene.placed(entry)?.rect.minX)
        // Fit takes the lane in.
        XCTAssertLessThanOrEqual(m.toScreen(CanvasPoint(lane.items[0].rect.minX, lane.items[0].rect.minY)).x, m.viewport.width)
        XCTAssertGreaterThanOrEqual(m.toScreen(CanvasPoint(lane.items[0].rect.minX, 0)).x, 0)
        r.stepForward()
        XCTAssertTrue(try XCTUnwrap(r.intakeLane).items.allSatisfy { $0.tone == .lit })
        // Not part of the graph, and gone when Rehearse stops.
        XCTAssertFalse(m.graph.blocks.contains { $0.id.hasPrefix("intake.") })
        m.stopRehearse()
        XCTAssertNil(m.rehearse?.intakeLane)
        // A request the intake refuses: the last step stops it and no wire goes on.
        let (held, refused) = try rehearsing("r10")   // the overlay holds its workbench weakly: keep it
        defer { _ = held }
        let stop = try XCTUnwrap(refused.intakeLane)
        XCTAssertEqual(stop.items.last?.tone, .stopped)
        XCTAssertNil(stop.wire)
        for (theme, suffix) in themes {
            let (w, _) = try rehearsing("r01")
            try render(workbenchPage(w, theme), CGSize(width: 1500, height: 1000), "v2l-intake-lane-r01-\(suffix)")
            let (x, _) = try rehearsing("r10")
            try render(workbenchPage(x, theme), CGSize(width: 1500, height: 1000), "v2l-intake-lane-r10-refused-\(suffix)")
        }
    }

    func testMakeThisAScenarioIsLooseUnlessThePathIsPinned() throws {
        let (_, r) = try rehearsing("r01")
        XCTAssertEqual(r.draftLevel, .outcome)
        let loose = try XCTUnwrap(r.makeScenario(write: false))
        XCTAssertNil(loose.scenario.expect.extra["path"])
        r.draftLevel = .full
        let full = try XCTUnwrap(r.makeScenario(write: false))
        XCTAssertNotNil(full.scenario.expect.extra["path"])
        for (theme, suffix) in themes {
            let (w, o) = try rehearsing("r01")
            o.toEnd()
            o.makeScenario(write: false)
            w.selection = .block("router")
            try render(workbenchPage(w, theme), CGSize(width: 1500, height: 1100), "v2l-draft-level-\(suffix)")
        }
    }

    // MARK: LAB-2735 · the contract board

    func testACardDraggedOntoAnotherLaneMovesAndNewCardsAreMadeOnTheBoard() throws {
        let p = try projectCopy()
        let m = try IntakeBuildModel(project: p)
        XCTAssertTrue(m.drop("card:doc_invoice_process", on: "lane:regulatory_dockets"))
        XCTAssertEqual(m.board.card("doc_invoice_process")?.useCase, "regulatory_dockets")
        XCTAssertEqual(m.selectedCard, "doc_invoice_process")
        // Onto a card of another lane: its lane.
        XCTAssertTrue(m.drop("card:reg_filing_deadline", on: "card:doc_soc2_review"))
        XCTAssertEqual(m.board.card("reg_filing_deadline")?.useCase, "document_processing")
        XCTAssertFalse(m.drop("card:reg_filing_deadline", on: "card:doc_contract_review"), "same lane: nothing to move")
        m.undo()
        XCTAssertEqual(m.board.card("reg_filing_deadline")?.useCase, "regulatory_dockets")
        XCTAssertTrue(m.addUseCase("rate cases", title: "Rate cases", recipe: "obligation-lookup", restricted: false))
        XCTAssertEqual(m.selectedLane, "rate_cases")
        XCTAssertTrue(m.addIntent("rate_case_question", title: "Rate case question", lane: "rate_cases", keywords: ["rate case"]))
        XCTAssertEqual(m.selectedCard, "rate_case_question")
        XCTAssertFalse(m.addIntent("rate_case_question", lane: "rate_cases"))
        XCTAssertTrue(m.messageIsRefusal)
        XCTAssertTrue(m.save())
        // Snapshots: the new-intent form; the board after the moves.
        for (theme, suffix) in themes {
            let v = try IntakeBuildModel(project: p)
            v.creating = .intent(lane: "rate_cases")
            try render(f5.page(theme, place: "Intake", tabs: f5.intakeTabs, tab: "board") { IntakeBuildView(model: v, interactive: false) }, f5.size, "v2l-intake-new-intent-\(suffix)")
            v.creating = .useCase
            try render(f5.page(theme, place: "Intake", tabs: f5.intakeTabs, tab: "board") { IntakeBuildView(model: v, interactive: false) }, f5.size, "v2l-intake-new-use-case-\(suffix)")
            v.select(card: "doc_invoice_process")
            try render(f5.page(theme, place: "Intake", tabs: f5.intakeTabs, tab: "board") { IntakeBuildView(model: v, interactive: false) }, f5.size, "v2l-intake-moved-card-\(suffix)")
        }
    }

    func testAControlPaletteItemOpensItsLaneAndIsEditedInPlace() throws {
        let p = try projectCopy()
        let m = try IntakeBuildModel(project: p)
        m.select(card: "doc_invoice_process")
        XCTAssertTrue(m.drop("control.budget", on: "card:doc_invoice_process"))
        XCTAssertEqual(m.selectedLane, "document_processing")
        XCTAssertEqual(m.editingControl, .budget)
        XCTAssertTrue(m.setBudget("per_case_usd", 0.25))
        XCTAssertFalse(m.setBudget("per_case_usd", 2))
        XCTAssertTrue(m.message?.hasPrefix("C16 refuses") ?? false, m.message ?? "")
        XCTAssertFalse(m.setApprovalLimit("invoice_usd", 10000), "the field owners' role card approves up to 25,000")
        XCTAssertTrue(m.message?.contains("role card field-owner") ?? false, m.message ?? "")
        // LAB-2799: checked against the recipes the lane routes to (C2): document-to-record's readers run on hosted models.
        XCTAssertFalse(m.setDataClass("document_processing", "restricted"))
        XCTAssertTrue(m.message?.contains("document-to-record") ?? false, m.message ?? "")
        XCTAssertTrue(m.save())
        XCTAssertEqual(SystemProjectChecks.read(p, "intake/controls.yaml")?["budgets"]?["per_case_usd"]?.double, 0.25)
        for (theme, suffix) in themes {
            let v = try IntakeBuildModel(project: p)
            v.drop("control.approval", on: "lane:document_processing")
            try render(f5.page(theme, place: "Intake", tabs: f5.intakeTabs, tab: "board") { IntakeBuildView(model: v, interactive: false) }, f5.size, "v2l-intake-controls-\(suffix)")
        }
    }

    // MARK: LAB-2735 · the agent builder

    func testTheModelSlotShowsItsFallbackLadderAndCompareWithVNShowsTheDiff() throws {
        let p = try projectCopy()
        let m = try AgentBuilderModel(project: p, agent: "warrant-writer")
        XCTAssertNil(m.previousVersion, "one version, nothing edited: nothing to compare")
        XCTAssertTrue(m.addFallback("claude-sonnet-4-5"))
        XCTAssertFalse(m.addFallback("moonshot/kimi-k3"))
        XCTAssertTrue(m.messageIsRefusal)
        XCTAssertEqual(m.builder.fallbackLadder, ["claude-sonnet-4-5"])
        m.editSection(try XCTUnwrap(m.builder.promptStrip.first).id, "Two sentences only: what changed and the recommended action")
        XCTAssertEqual(m.previousVersion, 1)
        XCTAssertTrue(m.save())
        XCTAssertEqual(m.previousVersion, 1)
        m.compareWithVersion(1)
        XCTAssertEqual(m.selectedSlot, .instructions)
        XCTAssertTrue(m.versionDiff?.summary.hasPrefix("v1 → v2") ?? false)
        for (theme, suffix) in themes {
            let v = try AgentBuilderModel(project: p, agent: "warrant-writer")
            v.selectedSlot = .model
            try render(f5.page(theme, place: "Agents", tabs: f5.agentTabs, tab: "builder") { AgentsBuildView(model: v, interactive: false) }, f5.size, "v2l-agent-ladder-\(suffix)")
            v.compareWithVersion(1)
            try render(f5.page(theme, place: "Agents", tabs: f5.agentTabs, tab: "builder") { AgentsBuildView(model: v, interactive: false) }, f5.size, "v2l-agent-compare-v1-\(suffix)")
        }
    }

    // MARK: LAB-2737 · New system's Rehearse

    func testNewSystemRehearsesASampleInTheWindow() throws {
        let m = NewSystemModel(answers: .example)
        m.rehearse()
        XCTAssertNil(m.rehearsal, "no reference: nothing runs")
        XCTAssertEqual(m.message, "This build has no reference to rehearse from.")
        m.referencePath = Self.reference
        m.rehearse()
        let r = try XCTUnwrap(m.rehearsal, m.message ?? "")
        addTeardownBlock { if let d = m.rehearsedIn { try? FileManager.default.removeItem(atPath: d) } }
        XCTAssertEqual(r.recipe, "rule-change-to-action")
        XCTAssertTrue(m.message?.contains("a scratch copy") ?? false, m.message ?? "")
        // Typing again clears the stale rehearsal.
        m.answers.decide += " today"
        XCTAssertNil(m.rehearsal)
        for (theme, suffix) in themes {
            let v = NewSystemModel(answers: .example)
            v.referencePath = Self.reference
            v.rehearse()
            if let d = v.rehearsedIn { addTeardownBlock { try? FileManager.default.removeItem(atPath: d) } }
            let page = NewSystemPage(model: v, interactive: false).environment(\.wbTheme, theme.tokens).environment(\.colorScheme, theme.tokens.isDark ? .dark : .light)
            try render(page, CGSize(width: 1500, height: 1200), "v2l-new-system-rehearse-\(suffix)")
        }
    }

    // MARK: LAB-2740 · the store inspector and the retrieval index slot

    func testAStoreOpensItsInspectorAndTheIndexSlotTakesAStore() throws {
        let p = try projectCopy()
        let url = URL(fileURLWithPath: p).appendingPathComponent("recipes/docket-change-to-action.yaml")
        let m = try factory.designer(url)
        let tpl = try XCTUnwrap(m.palette.flatMap(\.items).first { $0.id == "index" })
        let id = try XCTUnwrap(m.dropIndex(tpl, on: "shortlist"))
        XCTAssertEqual(RetrievalSettings.of(try XCTUnwrap(m.graph.block("shortlist"))).index, id)
        XCTAssertTrue(m.graph.wires.contains { $0.from.block == id && $0.source == .reads })
        XCTAssertNil(m.dropIndex(try XCTUnwrap(m.palette.flatMap(\.items).first { $0.id == "write" }), on: "shortlist"), "only a store fits the slot")
        m.setStorePath(id, "data/dockets")
        XCTAssertEqual(m.graph.block(id)?.sub, "data/dockets")
        try m.save()
        let r = try RecipeV2.parse(try String(contentsOf: url, encoding: .utf8))
        XCTAssertEqual(r.stores.first?.id, id)
        XCTAssertEqual(r.stores.first?.readBy, ["shortlist"])
        for (theme, suffix) in themes {
            let v = try factory.designer(url)
            v.selection = .block(id)
            try render(factory.page(theme, tab: .designer) { WorkbenchView(model: v, theme: theme, snapshot: true) }, CGSize(width: 1440, height: 960), "v2l-store-inspector-\(suffix)")
            v.selection = .block("shortlist")
            try render(factory.page(theme, tab: .designer) { WorkbenchView(model: v, theme: theme, snapshot: true) }, CGSize(width: 1440, height: 1100), "v2l-index-slot-\(suffix)")
        }
    }
}

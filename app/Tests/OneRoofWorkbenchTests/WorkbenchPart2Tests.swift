import XCTest
import SwiftUI
import AppKit
@testable import OneRoofWorkbench
@testable import OneRoofCore

/// LAB-2519 / LAB-2596 / LAB-2597 / LAB-2600 / LAB-2601 / LAB-2590 / LAB-2652 · V2 F1 part 2 · The workbench model's
/// part 2 interactions (what the views call), the Edit-menu undo bridge, problems and announcements, sidecars through
/// the model, the accessibility tree's reading order (hosted offscreen, no app launch), and snapshots in light and
/// dark (`app/build/test-artifacts/workbench/`).
@MainActor
final class WorkbenchPart2Tests: XCTestCase {
    private func docket() throws -> WorkbenchModel {
        let m = try WorkbenchPreview.acmeDocket(reference: WorkbenchSnapshotTests.reference)
        m.editor.tidy()
        m.viewport = CGSize(width: 1200, height: 720)
        m.actualSize()
        return m
    }
    private func template(_ id: String) -> BlockTemplate { BlockTemplate.recipePalette.flatMap(\.items).first { $0.id == id }! }

    // MARK: Selection (LAB-2519 remainder)

    func testShiftClickMarqueeMultiDragAndZoomToSelection() throws {
        let m = try docket()
        m.click(block: "matcher", extend: false)
        m.click(block: "guard", extend: true)
        XCTAssertEqual(m.selection, .blocks(["matcher", "guard"]))
        m.click(block: "guard", extend: true)
        XCTAssertEqual(m.selection, .block("matcher"))
        // Marquee round matcher and guard (their rectangles' union).
        let r = CanvasNavigation.bounds(of: ["matcher", "guard"], in: m.scene)!
        m.select(in: r, extend: false)
        XCTAssertTrue(m.selection.blockIds.isSuperset(of: ["matcher", "guard"]))
        m.selection = .blocks(["matcher", "guard"])
        // Dragging one of them moves both, as one undo step.
        let pm = m.layout.positions["matcher"]!, pg = m.layout.positions["guard"]!
        m.dragOffset = ["matcher": CGSize(width: 40, height: 400), "guard": CGSize(width: 40, height: 400)]
        let depth = m.undoSteps
        m.commitMove("matcher")
        XCTAssertEqual(m.layout.positions["matcher"], GraphPoint(x: pm.x + 40, y: pm.y + 400))
        XCTAssertEqual(m.layout.positions["guard"], GraphPoint(x: pg.x + 40, y: pg.y + 400))
        XCTAssertEqual(m.undoSteps, depth + 1)
        XCTAssertEqual(m.editor.undoManager.undoActionName, "Move 2 blocks")
        m.nudgeSelection(dx: 8, dy: 0)
        XCTAssertEqual(m.layout.positions["guard"]!.x, pg.x + 48)
        // Zoom to selection puts both inside the view.
        m.zoom = 0.25; m.pan = .zero
        m.zoomToSelection()
        let box = m.selectionRect!
        XCTAssertTrue(m.visibleRect.contains(box), "\(m.visibleRect) ⊇ \(box)")
        XCTAssertLessThanOrEqual(m.zoom, 1.5)
        m.deleteSelection()
        XCTAssertNil(m.graph.block("matcher")); XCTAssertNil(m.graph.block("guard"))
        m.undo()
        XCTAssertNotNil(m.graph.block("matcher"))
    }

    // MARK: Keyboard: ⌘K, ⌥→ / ⌥↓, release on empty canvas

    func testCommandKAddsAfterTheSelectedBlockWiredInOneStep() throws {
        let m = try docket()
        m.selection = .block("guard")
        m.openSearch()
        XCTAssertEqual(m.search?.place, .after("guard"))
        m.search?.query = "mapp"
        XCTAssertEqual(m.searchResults.first?.id, "mapper")
        let depth = m.undoSteps
        let id = try XCTUnwrap(m.commitSearch())
        XCTAssertNil(m.search)
        XCTAssertEqual(m.selection, .block(id))
        XCTAssertTrue(m.graph.wires.contains { $0.from.block == "guard" && $0.to.block == id })
        XCTAssertEqual(m.undoSteps, depth + 1, "add and wire are one undo step")
        XCTAssertTrue(m.announcements.last?.hasPrefix("Added Mapper, wired from guard") ?? false, "\(m.announcements)")
    }

    func testCommandKOnAWireInsertsAndOnASlotFills() throws {
        let m = try docket()
        m.selection = .wire("guard>mapper")
        m.openSearch()
        XCTAssertEqual(m.search?.filter, .fits(from: .changes, to: .changes))
        XCTAssertTrue(m.searchResults.allSatisfy { BlockSearch.accepts($0, .fits(from: .changes, to: .changes)) })
        m.search?.query = "guard"
        let id = try XCTUnwrap(m.commitSearch())
        XCTAssertNil(m.graph.wire("guard>mapper"))
        XCTAssertTrue(m.graph.wires.contains { $0.to.block == id } && m.graph.wires.contains { $0.from.block == id })

        let g = Graph(blocks: [], ghosts: [Block(id: "slot", kind: .lm, typeRef: nil, label: "Choose a reader", sub: "or ⌘K")])
        let s = WorkbenchModel(graph: g, layout: GraphLayout(positions: ["slot": GraphPoint(x: 100, y: 100)]))
        s.selection = .block("slot")
        s.openSearch()
        XCTAssertEqual(s.search?.place, .slot("slot"))
        let filled = try XCTUnwrap(s.commitSearch(template("lm")))
        XCTAssertTrue(s.graph.ghosts.isEmpty)
        XCTAssertEqual(s.layout.positions[filled], GraphPoint(x: 100, y: 100))
    }

    func testReleasingAWireOnEmptyCanvasOpensAFilteredSearchThatWiresTheChoice() throws {
        let m = try docket()
        m.openSearch(releasing: PortRef("guard", "changes"), type: .changes, at: CanvasPoint(400, 1200))
        XCTAssertEqual(m.search?.filter, .takes(.changes))
        XCTAssertFalse(m.searchResults.contains { $0.id == "data" })
        XCTAssertTrue(m.searchResults.contains { $0.id == "mapper" })
        XCTAssertTrue(m.announcements.last?.contains("takes changes") ?? false)
        let id = try XCTUnwrap(m.commitSearch(template("mapper")))
        XCTAssertNotNil(m.graph.wires.first { $0.from == PortRef("guard", "changes") && $0.to.block == id })
        XCTAssertEqual(m.layout.positions[id]?.x, 400)
        m.cancelSearch()
    }

    func testOptionArrowWiresToTheNextBlockAndCarriesOn() throws {
        let a = Block(id: "a", kind: .code, typeRef: TypeRef(.role, "a", outputs: ["changes"]), label: "A")
        let b = Block(id: "b", kind: .code, typeRef: TypeRef(.role, "b", inputs: ["changes"], outputs: ["changes"]), label: "B")
        let c = Block(id: "c", kind: .code, typeRef: TypeRef(.role, "c", inputs: ["changes"]), label: "C")
        let m = WorkbenchModel(graph: Graph(blocks: [a, b, c]), layout: GraphLayout(positions: ["a": GraphPoint(x: 0, y: 0), "b": GraphPoint(x: 240, y: 0), "c": GraphPoint(x: 240, y: 160)]))
        m.selection = .block("a")
        m.wireToNeighbour(.right)
        XCTAssertNotNil(m.graph.wire("a>b")); XCTAssertEqual(m.selection, .block("b"))
        m.wireToNeighbour(.down)
        XCTAssertNotNil(m.graph.wire("b>c")); XCTAssertEqual(m.selection, .block("c"))
        m.wireToNeighbour(.right)
        XCTAssertEqual(m.message, "No block to the right of C.")
        XCTAssertEqual(m.announcements.filter { $0.hasPrefix("Wire from") }.count, 2)
    }

    // MARK: Drops (LAB-2596)

    func testDropsOnASlotAndFinderModelFiles() throws {
        let src = Block(id: "src", kind: .code, typeRef: TypeRef(.role, "src", outputs: ["changes"]), label: "src")
        let ghost = Block(id: "slot", kind: .small, typeRef: TypeRef(.role, "slot", inputs: ["pairs"]), label: "Choose a matcher")
        let m = WorkbenchModel(graph: Graph(blocks: [src], ghosts: [ghost]), layout: GraphLayout(positions: ["src": GraphPoint(x: 0, y: 0), "slot": GraphPoint(x: 300, y: 0)]))
        m.viewport = CGSize(width: 900, height: 500); m.zoom = 1; m.pan = .zero
        let onSlot = m.toScreen(CanvasPoint(370, 29))
        // A slot with no wires takes any block: Data fills it. Undo, then fill it with a small model instead.
        XCTAssertTrue(m.drop(template("data"), atScreen: onSlot))
        XCTAssertTrue(m.graph.ghosts.isEmpty)
        m.undo()
        XCTAssertEqual(m.graph.ghosts.count, 1)
        XCTAssertTrue(m.drop(template("small"), atScreen: onSlot))
        XCTAssertTrue(m.graph.ghosts.isEmpty)
        let id = m.selection.blockIds.first!
        XCTAssertEqual(m.graph.block(id)?.kind, .small)

        XCTAssertTrue(m.dropFiles([URL(fileURLWithPath: "/tmp/m/matcher-v5.onnx")], atScreen: m.toScreen(CanvasPoint(370, 29))))
        XCTAssertEqual(m.graph.block(id)?.tag, .plugIn)
        XCTAssertFalse(m.dropFiles([URL(fileURLWithPath: "/tmp/readme.md")], atScreen: CGPoint(x: 600, y: 400)))
        XCTAssertNotNil(m.message)
        XCTAssertTrue(m.dropFiles([URL(fileURLWithPath: "/tmp/m/qwen.gguf")], atScreen: CGPoint(x: 600, y: 400)))
        XCTAssertEqual(m.graph.block(m.selection.blockIds.first!)?.kind, .lm)
    }

    // MARK: Frames (LAB-2597)

    func testLeavingThePatternFrameWarnsAndIsAnnounced() throws {
        let m = try docket()
        let pattern = try XCTUnwrap(m.graph.frames.first { $0.kind == .pattern })
        m.selection = .block("matcher")
        m.dragOffset = ["matcher": CGSize(width: 0, height: 2400)]
        m.commitMove("matcher")
        XCTAssertTrue(m.messageIsWarning)
        XCTAssertTrue(m.message?.contains("left pattern") ?? false, m.message ?? "")
        XCTAssertEqual(m.announcements.last, m.message)
        XCTAssertFalse(m.graph.frame(pattern.id)!.members.contains("matcher"))
        m.undo()
        XCTAssertTrue(m.graph.frame(pattern.id)!.members.contains("matcher"))
        m.selection = .blocks(["router", "interpreter"])
        m.frameSelection(.zone, dataClass: .restricted)
        XCTAssertEqual(m.selection, .frame("zone:restricted"))
        XCTAssertEqual(FrameLabel.text(m.graph.frame("zone:restricted")!), "ZONE · RESTRICTED")
    }

    // MARK: Graph | YAML with one undo stack (LAB-2601)

    func testYAMLEditAppliesAsOneUndoStepAndUndoWorksAcrossBothViews() throws {
        let m = try docket()
        m.toggleViewMode()
        XCTAssertEqual(m.viewMode, .yaml)
        XCTAssertFalse(m.yamlDraft.isEmpty)
        XCTAssertFalse(m.yamlEdited)
        let routerAt = m.layout.positions["router"]
        m.yamlDraft = m.yamlDraft.replacingOccurrences(of: "\"stages\": [", with: "\"stages\": [\n    {\"id\": \"triage\", \"role\": \"router\", \"inputs\": [\"warrant\"], \"outputs\": [\"queue\"]},")
        XCTAssertTrue(m.yamlEdited)
        let depth = m.undoSteps
        XCTAssertTrue(m.applyYAML())
        XCTAssertNotNil(m.graph.block("triage"))
        XCTAssertEqual(m.undoSteps, depth + 1)
        XCTAssertEqual(m.layout.positions["router"], routerAt, "existing blocks keep their places")
        XCTAssertNotNil(m.layout.positions["triage"])
        XCTAssertFalse(m.yamlEdited)
        XCTAssertTrue(m.yamlDraft.contains("\"triage\""))
        // ⌘Z in the YAML view undoes the YAML edit; the text follows the graph.
        m.undo()
        XCTAssertNil(m.graph.block("triage"))
        XCTAssertFalse(m.yamlDraft.contains("\"triage\""))
        // An unapplied edit is dropped by ⌘Z first, then the stack.
        m.yamlDraft += " "
        XCTAssertTrue(m.canUndo)
        m.undo()
        XCTAssertFalse(m.yamlEdited)
        // A canvas edit, then back in the graph: ⌘Z undoes it (one stack across both views).
        m.toggleViewMode()
        XCTAssertEqual(m.viewMode, .graph)
        m.selection = .block("guard"); m.nudgeSelection(dx: 8, dy: 0)
        m.toggleViewMode(); m.undo()
        XCTAssertEqual(m.editor.undoManager.redoActionName, "Move guard")
        m.redo()
        // A file that does not read changes nothing and keeps the YAML view open.
        let before = m.editor.snapshot
        m.yamlDraft = "{ not a recipe"
        XCTAssertFalse(m.applyYAML())
        m.toggleViewMode()
        XCTAssertEqual(m.viewMode, .yaml)
        XCTAssertNotNil(m.yamlError)
        XCTAssertEqual(m.editor.snapshot, before)
        XCTAssertNotNil(m.unmodelledBanner, "use_case and can_only are kept, not drawn (§ 13.3 rule 4)")
    }

    func testTheEditMenuUsesTheWorkbenchStackThroughTheWindowDelegate() throws {
        let m = try docket()
        let bridge = WorkbenchUndoBridge(model: m)
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10), styleMask: [.titled], backing: .buffered, defer: true)
        w.delegate = bridge
        XCTAssertTrue(w.undoManager === m.editor.undoManager, "Edit › Undo reaches the canvas's stack")
        m.selection = .block("guard"); m.nudgeSelection(dx: 8, dy: 0)
        XCTAssertEqual(w.undoManager?.undoMenuItemTitle, "Undo Move guard")
        w.undoManager?.undo()   // what Edit › Undo does
        XCTAssertEqual(m.undoSteps, 0)
        XCTAssertEqual(w.undoManager?.redoMenuItemTitle, "Redo Move guard")
    }

    // MARK: Problems and announcements (LAB-2600)

    func testProblemsFromTheProtocolRingBlocksAreAnnouncedAndCycle() throws {
        let m = try docket()
        let p1 = CanvasProblem(id: "C1:checker", check: "C1", message: "The checker is the maker.", blocks: ["checker"])
        let p2 = CanvasProblem(id: "C5:w", check: "C5", message: "A model's value reaches a write unverified.", wires: ["guard>mapper"])
        m.checks = [FixedProblems([p1, p2])]
        XCTAssertEqual(m.problems.count, 2)
        XCTAssertEqual(m.state(of: "checker"), .error)
        XCTAssertTrue(m.problemWires.contains("guard>mapper"))
        m.selectNextProblem()
        XCTAssertEqual(m.selection, .block("checker"))
        m.selectNextProblem()
        XCTAssertEqual(m.selection, .wire("guard>mapper"))
        XCTAssertEqual(m.announcements.last, "Problem C5: A model's value reaches a write unverified.")
        XCTAssertEqual(WorkbenchA11y.problemRotor(m).map(\.target), ["checker", "guard>mapper"])
        XCTAssertEqual(WorkbenchA11y.wireRotor(m).map(\.id), m.graph.wires.map(\.id))
        // A new problem appearing after an edit is announced.
        m.checks = [FixedProblems([p1, p2, CanvasProblem(id: "C10:x", check: "C10", message: "guard-2 reaches no finish.", blocks: ["guard-2"])])]
        m.selection = .wire("guard>mapper")
        m.openSearch(); m.search?.query = "guard"; m.commitSearch()
        m.checkNow()   // F2: after an edit checks run on a 30 ms debounce off the main actor; check now, as the debounce would
        XCTAssertTrue(m.announcements.contains("New problem: guard-2 reaches no finish."), "\(m.announcements)")
    }

    // MARK: Sidecars through the model (LAB-2590)

    func testOpenSaveAndReopenRestoresLayoutZonesNotesAndView() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("wb-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("recipes"), withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("recipes/docket-change-to-action.yaml")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: WorkbenchSnapshotTests.reference).appendingPathComponent(WorkbenchPreview.recipe), to: url)
        let m = try WorkbenchModel.open(recipe: url)
        m.viewport = CGSize(width: 1000, height: 700)
        m.selection = .blocks(["router", "interpreter"]); m.frameSelection(.zone, dataClass: .confidential)
        m.selection = .block("matcher"); m.nudgeSelection(dx: 16, dy: 0)
        m.notes["matcher"] = "v4 after the retrain"
        m.zoom = 0.75; m.pan = CGSize(width: -120, height: 40)
        try m.saveSidecars()
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("recipes/docket-change-to-action.layout.json").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent(".oneroof/view.json").path))
        let r = try WorkbenchModel.open(recipe: url)
        XCTAssertEqual(r.layout.positions["matcher"], m.layout.positions["matcher"])
        XCTAssertEqual(r.graph.frame("zone:confidential")?.dataClass, .confidential)
        XCTAssertEqual(r.notes, ["matcher": "v4 after the retrain"])
        XCTAssertEqual(r.zoom, 0.75, accuracy: 1e-9)
        XCTAssertEqual(r.pan.width, -120, accuracy: 1e-6)
        XCTAssertEqual(r.selection, .block("matcher"))
        XCTAssertEqual(r.undoSteps, 0, "opening is not an undo step")
    }

    // MARK: Minimap and level of detail (LAB-2652)

    func testMinimapShowsOverThirtyBlocksAndClickPans() throws {
        let small = try docket()
        XCTAssertFalse(small.showsMinimap)
        let g = WorkbenchSnapshotTests.synthetic()
        let m = WorkbenchModel(graph: g, layout: TidyLayout().layout(g))
        m.viewport = CGSize(width: 1200, height: 720)
        XCTAssertTrue(m.showsMinimap)
        m.actualSize()
        let target = m.scene.placed("b150")!.rect.mid
        m.minimapPan(to: m.minimap.toMap(target).cg)
        let centre = m.toScreen(target)
        XCTAssertEqual(centre.x, 600, accuracy: 1); XCTAssertEqual(centre.y, 360, accuracy: 1)
        m.zoom = 0.25
        XCTAssertEqual(m.detail, .bars)
        m.zoom = 0.4
        XCTAssertEqual(m.detail, .labels)
    }

    // MARK: Accessibility tree, hosted offscreen (no app launch)

    /// § 14 reading order: hosting the canvas in an offscreen window and walking its accessibility tree gives the
    /// blocks in topological order, then the wires, then the frames — the order `WorkbenchA11y.expectedOrder` names.
    func testAccessibilityTreeReadingOrderIsTopological() throws {
        let m = try docket()
        let host = NSHostingView(rootView: WorkbenchCanvas(model: m, interactive: false).environment(\.wbTheme, ThemeName.daylight.tokens))
        host.frame = NSRect(x: 0, y: 0, width: 1200, height: 720)
        let app = NSApplication.shared
        // SwiftUI builds its accessibility tree only once an assistive client shows up; this attribute is what such a
        // client sets (Chrome and screen readers use the same switch).
        app.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        app.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXManualAccessibility"))
        let w = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 1200, height: 720), styleMask: [.borderless], backing: .buffered, defer: false)
        w.contentView = host
        w.orderFrontRegardless()
        defer { w.orderOut(nil) }
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        var ids: [String] = []
        var nodes = 0
        func walk(_ e: Any, depth: Int) {
            guard depth < 14 else { return }
            nodes += 1
            // SwiftUI's elements are private NSObject subclasses: ask through the selectors every element answers.
            guard let o = e as? NSObject else { return }
            let idSel = #selector(NSView.accessibilityIdentifier), kidsSel = #selector(NSView.accessibilityChildren)
            if o.responds(to: idSel), let id = o.perform(idSel)?.takeUnretainedValue() as? String, !id.isEmpty, !ids.contains(id) { ids.append(id) }
            if o.responds(to: kidsSel), let kids = o.perform(kidsSel)?.takeUnretainedValue() as? [Any] { for c in kids { walk(c, depth: depth + 1) } }
        }
        _ = host.accessibilityHitTest(NSPoint(x: 600, y: 360))
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        walk(host, depth: 0)
        let expected = WorkbenchA11y.expectedOrder(m)
        let found = ids.filter { Set(expected).contains($0) }
        print("A11yTree walked \(nodes) nodes; found \(found.count) of \(expected.count): \(found); all ids \(ids.prefix(40))")
        try XCTSkipIf(found.isEmpty, "this macOS exposes no SwiftUI accessibility tree offscreen")
        XCTAssertEqual(found, expected.filter { Set(found).contains($0) }, "reading order")
        let blocks = m.speech.order
        XCTAssertEqual(found.filter { blocks.contains($0) }, blocks, "every block, in topological order")
    }

    // MARK: Snapshots, light and dark

    func testPartTwoSnapshotsLightAndDark() throws {
        let snap = WorkbenchSnapshotTests()
        for theme in [ThemeName.daylight, .midnight] {
            let tag = theme.isDark ? "dark" : "light"
            // Multi-select, a marquee, a restricted zone, a problem, a note and a plug-in.
            let m = try docket()
            m.selection = .blocks(["router", "interpreter"]); m.frameSelection(.zone, dataClass: .restricted)
            _ = m.dropFiles([URL(fileURLWithPath: "/tmp/m/matcher-v5.onnx")], atScreen: m.toScreen(m.scene.placed("matcher")!.rect.mid))
            m.notes["guard"] = "numbers only"
            m.checks = [FixedProblems([CanvasProblem(id: "C1", check: "C1", message: "The checker is the maker.", blocks: ["checker"]),
                                             CanvasProblem(id: "C5", check: "C5", message: "Unverified to a write.", wires: ["guard>mapper"])])]
            m.selection = .blocks(["matcher", "guard"])
            m.marquee = CanvasNavigation.bounds(of: ["matcher", "guard"], in: m.scene)!.insetBy(-12)
            m.viewport = CGSize(width: 1440 - 232 - 300 - 2, height: 900 - 46 - 30 - 44 - 1)
            m.fit()
            try snap.render(WorkbenchView(model: m, theme: theme, snapshot: true), CGSize(width: 1440, height: 900), "part2-workbench-\(tag)")

            // ⌘K after a block.
            m.marquee = nil
            m.viewport = CGSize(width: 1200, height: 720); m.fit()
            m.selection = .block("guard"); m.openSearch(); m.search?.query = "ma"
            try snap.render(WorkbenchCanvas(model: m, interactive: false).environment(\.wbTheme, theme.tokens), CGSize(width: 1200, height: 720), "part2-search-\(tag)")
            m.cancelSearch()

            // The YAML view with the unmodelled banner.
            m.toggleViewMode()
            try snap.render(WorkbenchView(model: m, theme: theme, snapshot: true), CGSize(width: 1440, height: 900), "part2-yaml-\(tag)")
            m.toggleViewMode()

            // 200 blocks: minimap, bars below 30 %, labels at 40 %.
            let g = WorkbenchSnapshotTests.synthetic()
            let big = WorkbenchModel(graph: g, layout: TidyLayout().layout(g))
            big.viewport = CGSize(width: 1200, height: 720)
            big.checks = [FixedProblems([CanvasProblem(id: "x", check: "C10", message: "orphan", blocks: ["b120"])])]
            big.actualSize(); big.zoom = 0.25
            try snap.render(WorkbenchCanvas(model: big, interactive: false).environment(\.wbTheme, theme.tokens), CGSize(width: 1200, height: 720), "part2-lod-bars-25-\(tag)")
            big.zoom = 0.4
            try snap.render(WorkbenchCanvas(model: big, interactive: false).environment(\.wbTheme, theme.tokens), CGSize(width: 1200, height: 720), "part2-lod-labels-40-\(tag)")
        }
        // Graphite for the whole workbench too (app rule § 5: three themes).
        let m = try docket()
        m.viewport = CGSize(width: 1440 - 232 - 300 - 2, height: 900 - 46 - 30 - 44 - 1)
        m.fit()
        try snap.render(WorkbenchView(model: m, theme: .graphite, snapshot: true), CGSize(width: 1440, height: 900), "part2-workbench-graphite")
    }
}

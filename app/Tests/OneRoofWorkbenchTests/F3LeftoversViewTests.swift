import XCTest
import SwiftUI
import AppKit
@testable import OneRoofWorkbench
@testable import OneRoofCore

/// LAB-2683 · V2 F3+ · The F3 leftovers in the workbench: a recipe with a request and a write block opens in the
/// Designer, draws the write black and the request with its tab, edits through the write inspector and saves the same
/// bytes back; the Designer's palette (Patterns, Models, Data and ends); retrieval settings; builder recipes from the
/// recipes folder open in the Designer; collapsed frames drag; the window's undo manager reaches the Designer.
/// Snapshots, light and dark, go to `app/build/test-artifacts/factory/f3plus-*.png`.
@MainActor
final class F3LeftoversViewTests: XCTestCase {
    static var reference: String { WorkbenchSnapshotTests.reference }

    static let fixture = """
    {
      "recipe": "tracker-fixture",
      "format": 3,
      "name": "Fixture: request to tracker write",
      "version": 1,
      "kind": "system",
      "sources": ["intake"],
      "requests": [{"id": "request", "from": "intake"}],
      "roles": {"reader": {"by": "model", "model": "claude-haiku-4-5"}, "verifier": {"by": "code"}},
      "stages": [
        {"id": "reader", "role": "reader", "inputs": [{"name": "request", "type": "request"}], "outputs": [{"name": "warrant", "type": "warrant"}]},
        {"id": "verifier", "role": "verifier", "inputs": [{"name": "warrant", "type": "warrant"}], "outputs": [{"name": "warrant", "type": "warrant"}]}
      ],
      "transitions": [
        {"id": "request>reader", "from": "request", "to": "reader"},
        {"id": "reader>verifier", "from": "reader", "to": "verifier"},
        {"id": "verifier>review", "from": "verifier", "to": "review"},
        {"id": "tracker_task>finish", "from": "tracker_task", "to": "finish"}
      ],
      "gates": [{"id": "review", "asks": "the owning reviewer", "answers": ["approve", "reject"], "on_approve": "tracker_task", "on_reject": "end"}],
      "writes": [
        {"id": "tracker_task", "system": "compliance-tracker", "inputs": [{"name": "warrant", "type": "warrant"}],
         "fields": {"owner": "queue.owner", "title": "warrant.title"}, "key": "{case.id}:tracker", "after": "review.approve"}
      ],
      "finish_line": {"check": "the tracker holds one task per approved case", "result": "record"},
      "budget": {"minutes": 2, "dollars": 0.05, "rounds": 1}
    }

    """

    func project() throws -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("f3plus-\(UUID().uuidString)")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: Self.reference), to: u)
        try canonical().write(to: u.appendingPathComponent("recipes/tracker-fixture.yaml"))
        addTeardownBlock { try? FileManager.default.removeItem(at: u) }
        return u
    }
    /// The fixture as the canvas writes a new file (JSON, two-space indent).
    func canonical() throws -> Data { try RecipeCodec().file(from: try RecipeCodec().graph(from: Data(Self.fixture.utf8)), preserving: nil) }
    func fixtureURL(_ p: URL) -> URL { p.appendingPathComponent("recipes/tracker-fixture.yaml") }

    let views = FactoryBuildViewTests()

    // MARK: Request and write blocks in the Designer

    func testARecipeWithARequestAndAWriteOpensDrawsAndSavesTheSameBytes() throws {
        let p = try project()
        let m = try views.designer(fixtureURL(p))
        XCTAssertEqual(m.scene.placed("tracker_task")?.block.kind, .write)
        XCTAssertEqual(m.scene.placed("request")?.block.kind, .data)
        XCTAssertNotNil(m.scene.curves["review.on_approve"], "the approval is wired into the write")
        XCTAssertEqual(m.problems.filter { $0.severity == .error }.map { "\($0.check) \($0.message)" }, [])
        // A move is layout only: the recipe keeps every byte.
        let original = String(decoding: try canonical(), as: UTF8.self)
        m.selection = .block("reader")
        m.nudgeSelection(dx: 40, dy: 0)
        try m.save()
        XCTAssertEqual(try String(contentsOf: fixtureURL(p), encoding: .utf8), original)
        // An inspector edit changes only its line.
        m.setWriteSystem("tracker_task", "records")
        try m.save()
        let text = try String(contentsOf: fixtureURL(p), encoding: .utf8)
        XCTAssertTrue(text.contains("\"system\": \"records\""), text)
        XCTAssertEqual(text.replacingOccurrences(of: "\"system\": \"records\"", with: "\"system\": \"compliance-tracker\""), original)
        // Reopened: the block is still a write.
        XCTAssertEqual(try WorkbenchModel.designer(recipe: fixtureURL(p)).graph.block("tracker_task")?.sub, "records")
    }

    func testTheWriteBlockDrawsBlackAndTheRequestKeepsItsTab() throws {
        for theme in [ThemeName.daylight, .midnight] {
            let t = theme.tokens
            XCTAssertLessThan(t.block(.write).fill.luminance, 0.02, "\(theme) write fill is black")
            XCTAssertGreaterThan(t.block(.write).ink.luminance, 0.9, "\(theme) write ink is white")
            let b = try XCTUnwrap(try RecipeCodec().graph(from: Data(Self.fixture.utf8)).block("tracker_task"))
            let r = ImageRenderer(content: BlockFace(block: b, ghost: false, state: .normal, zoom: 1).frame(width: 150, height: 58).environment(\.wbTheme, t))
            r.scale = 1
            let rep = NSBitmapImageRep(cgImage: try XCTUnwrap(r.cgImage))
            let darkest = [(12, 12), (20, 46), (138, 12), (138, 46)].compactMap { rep.colorAt(x: $0.0, y: $0.1)?.usingColorSpace(.sRGB) }
                .map { $0.redComponent + $0.greenComponent + $0.blueComponent }
            XCTAssertEqual(darkest.count, 4)
            XCTAssertGreaterThanOrEqual(darkest.filter { $0 < 0.6 }.count, 3, "\(theme): the write block is drawn black (\(darkest))")
        }
        // Shapes: the request's outline has the tab (not a rectangle), the write's is a rounded block.
        let tab = BlockShape(kind: .data).path(in: CGRect(x: 0, y: 0, width: 150, height: 58))
        XCTAssertFalse(tab.contains(CGPoint(x: 140, y: 2)), "the right of the top edge sits below the tab")
        XCTAssertTrue(tab.contains(CGPoint(x: 20, y: 2)))
    }

    func testFillingTheEmptyRecipesWriteSlotGivesTheBlackWriteBlockAndSaves() throws {
        let p = try project()
        let m = try WorkbenchModel.newRecipe(nil, project: p.path)
        XCTAssertEqual(m.graph.blocks.first?.id, "request", "the empty recipe starts from a request block")
        m.fillSlot("write", as: .write)
        XCTAssertEqual(m.selection, .block("write"))
        XCTAssertEqual(m.scene.placed("write")?.block.kind, .write)
        m.fillSlot("reader", as: .lm, model: "claude-haiku-4-5")
        m.fillSlot("field_check", as: .code)
        try m.save()
        let r = try RecipeV2.parse(String(contentsOf: try XCTUnwrap(m.definitionURL), encoding: .utf8))
        XCTAssertEqual(r.writes.map(\.id), ["write"])
        XCTAssertEqual(r.requests.map(\.from), ["intake"])
    }

    // MARK: Palette and patterns

    func testTheDesignerPaletteAndPatternDrop() throws {
        let p = try project()
        let m = try views.designer(p.appendingPathComponent("recipes/docket-change-to-action.yaml"))
        XCTAssertEqual(m.palette.map(\.section), ["Patterns", "Who plays a role", "Engine parts", "Models", "Data and ends"])
        XCTAssertTrue(m.palette[3].items.contains { $0.model == "claude-haiku-4-5" }, "the project's registry pins")
        let steps = m.undoSteps
        m.addFromPalette(try XCTUnwrap(m.palette[0].items.first { $0.pattern == "escalation-ladder" }))
        XCTAssertEqual(m.undoSteps, steps + 1, "one undo step")
        guard case .frame(let f) = m.selection else { return XCTFail("the pattern frame is selected") }
        XCTAssertEqual(m.graph.frame(f)?.members.count, 3)
        m.openSearch()
        XCTAssertFalse(m.searchResults.contains { $0.pattern != nil }, "patterns drop from the palette, not the one-block search")
        m.search = nil
        m.undo()
        XCTAssertNil(m.graph.frame(f))
    }

    // MARK: Builder recipes in the Designer

    func testBuilderRecipesFromTheRecipesFolderOpenInTheDesigner() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("f3plus-recipes-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        var r = RecipesV2.buildAndCheck
        r.id = "my-build"; r.builtIn = false
        let url = try RecipesV2.save(r, in: dir)
        let before = try Data(contentsOf: url)
        let m = try WorkbenchModel.designer(builder: "my-build", folder: dir)
        XCTAssertFalse(m.readOnly)
        XCTAssertEqual(m.kindTag, "BUILDER CREW")
        XCTAssertNotNil(m.graph.block("build"))
        try m.save()
        XCTAssertEqual(try Data(contentsOf: url), before, "an unedited save keeps every byte")
        m.setRetries("build", 2)
        try m.save()
        let back = try RecipeV2.parse(String(contentsOf: url, encoding: .utf8))
        XCTAssertEqual(back.id, "my-build")
        XCTAssertEqual(RecipesV2.load(from: dir).recipes.filter { $0.id == "my-build" }.count, 1, "the loader still reads it")
        // A built-in opens read-only with its reason.
        let b = try WorkbenchModel.designer(builder: "build-and-check", folder: dir)
        XCTAssertTrue(b.readOnly)
        XCTAssertEqual(b.saveRefusal, "build-and-check is built into One Roof: save a copy in Check › Recipes to change it.")
        XCTAssertThrowsError(try b.save())
    }

    // MARK: Collapsed frames drag

    func testACollapsedFrameDragsAsOneUndoStep() throws {
        let p = try project()
        let m = try WorkbenchModel.newRecipe(RecipeTypes.named("fan-out-merge"), project: p.path)
        m.toggleCollapsed("group:lanes")
        let members = try XCTUnwrap(m.graph.frame("group:lanes")).members
        let before = Dictionary(uniqueKeysWithValues: members.compactMap { id in m.layout.positions[id].map { (id, $0) } })
        let proxy = FrameCollapse.proxyId("group:lanes")
        let at = try XCTUnwrap(m.scene.placed(proxy)).rect
        let steps = m.undoSteps
        m.dragOffset = [proxy: CGSize(width: 80, height: 120)]
        m.commitMove(proxy)
        XCTAssertEqual(m.undoSteps, steps + 1)
        for (id, q) in before {
            XCTAssertEqual(m.layout.positions[id]?.x, CanvasMetrics.snap(q.x + 80), id)
            XCTAssertEqual(m.layout.positions[id]?.y, CanvasMetrics.snap(q.y + 120), id)
        }
        XCTAssertEqual(m.graph.frame("group:lanes")?.members, members, "the frame keeps its members")
        XCTAssertGreaterThan(try XCTUnwrap(m.scene.placed(proxy)).rect.y, at.y, "the collapsed block moved")
        m.undo()
        XCTAssertEqual(m.layout.positions[members[0]], before[members[0]])
    }

    // MARK: Edit › Undo through the window's undo manager

    final class AppDelegateStub: NSObject, NSWindowDelegate {
        var asked = 0
        let own = UndoManager()
        func windowShouldClose(_ sender: NSWindow) -> Bool { asked += 1; return false }
        func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? { own }
    }

    func testTheWindowsUndoManagerReachesTheDesigner() throws {
        let p = try project()
        let m = try views.designer(p.appendingPathComponent("recipes/docket-change-to-action.yaml"))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled, .closable], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let app = AppDelegateStub()
        window.delegate = app
        let router = WindowUndoRouter.install(on: window)
        XCTAssertTrue(window.delegate === router)
        XCTAssertTrue(WindowUndoRouter.install(on: window) === router, "installed once")
        XCTAssertTrue(window.undoManager === app.own, "no workbench shown: the app's own")
        router.model = m
        XCTAssertTrue(window.undoManager === m.undoManager, "the Designer's stack is the window's")
        // Edit › Undo (the window's undo manager) undoes a canvas edit, with its name.
        m.selection = .block("matcher")
        m.nudgeSelection(dx: 8, dy: 0)
        let moved = m.layout.positions["matcher"]
        XCTAssertEqual(window.undoManager?.undoMenuItemTitle, "Undo Move matcher")
        window.undoManager?.undo()
        XCTAssertNotEqual(m.layout.positions["matcher"], moved)
        XCTAssertEqual(m.undoSteps, 0)
        // Other delegate messages still reach the app's delegate.
        XCTAssertFalse(window.delegate?.windowShouldClose?(window) ?? true)
        XCTAssertEqual(app.asked, 1)
        // Text has the keyboard: the window's own stack answers.
        let tv = NSTextView(frame: NSRect(x: 0, y: 0, width: 100, height: 20))
        window.contentView?.addSubview(tv)
        window.makeFirstResponder(tv)
        if window.firstResponder === tv { XCTAssertTrue(router.undoManager(for: window) === app.own) }
        router.model = nil
        XCTAssertTrue(router.undoManager(for: window) === app.own)
    }

    // MARK: Snapshots

    func testSnapshotsLightAndDark() throws {
        let p = try project()
        let size = CGSize(width: 1440, height: 960)
        for theme in [ThemeName.daylight, .midnight] {
            let suffix = theme.isDark ? "dark" : "light"
            // The request → … → review → write recipe, the write selected (its inspector).
            let w = try views.designer(fixtureURL(p), size: size)
            w.selection = .block("tracker_task")
            try views.render(views.page(theme, tab: .designer) { WorkbenchView(model: w, theme: theme, snapshot: true) }, size, "f3plus-write-block-\(suffix)")
            // The request block's inspector.
            w.selection = .block("request")
            try views.render(views.page(theme, tab: .designer) { WorkbenchView(model: w, theme: theme, snapshot: true) }, size, "f3plus-request-block-\(suffix)")
            // C5: the reader wired straight to the write.
            let c = try views.designer(fixtureURL(p), size: size)
            _ = try? c.editor.connect(PortRef("reader", "warrant"), PortRef("tracker_task", "warrant"))
            c.checkNow(announce: false)
            XCTAssertTrue(c.problems.contains { $0.check == "C5" }, "C5 fires on the canvas")
            c.selection = .block("tracker_task")
            try views.render(views.page(theme, tab: .designer) { WorkbenchView(model: c, theme: theme, snapshot: true) }, size, "f3plus-c5-write-\(suffix)")
            // Retrieval settings on the docket's shortlist, with the Appendix A palette.
            let d = try views.designer(p.appendingPathComponent("recipes/docket-change-to-action.yaml"), size: size)
            d.setRetrieval("shortlist", RetrievalSettings(method: .hybrid, k: 8, index: "provisions"))
            d.selection = .block("shortlist")
            try views.render(views.page(theme, tab: .designer) { WorkbenchView(model: d, theme: theme, snapshot: true) }, size, "f3plus-retrieval-\(suffix)")
            // A pattern dropped from the palette.
            let e = try WorkbenchModel.newRecipe(nil, project: p.path)
            e.viewport = CGSize(width: 900, height: 700)
            e.addPattern("two-answers-judge", at: GraphPoint(x: 40, y: 360))
            e.fit()
            try views.render(views.page(theme, tab: .designer) { WorkbenchView(model: e, theme: theme, snapshot: true) }, size, "f3plus-pattern-\(suffix)")
        }
    }
}

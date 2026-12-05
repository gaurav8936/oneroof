import XCTest
import SwiftUI
import AppKit
@testable import OneRoofWorkbench
@testable import OneRoofCore

/// LAB-2521 · LAB-2607 – LAB-2612 · LAB-2670 · V2 F3 · Factory Build in the workbench: the Designer opens a recipe file
/// with its sidecars, edits through the inspector's model calls, and saves through the codec and the sidecars (untouched
/// parts keep every byte, layout.json has no zoom, notes and view state land in their files); new recipes from a type and
/// the empty recipe; collapse (D61); the reference is read-only. Snapshots of the Library, the Designer, the wire
/// inspector, the empty recipe and the types gallery, light and dark, go to `app/build/test-artifacts/factory/`.
@MainActor
final class FactoryBuildViewTests: XCTestCase {
    static var out: URL {
        let u = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("build/test-artifacts/factory")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    static var reference: String { WorkbenchSnapshotTests.reference }

    /// A copy of the Acme 2015 reference to edit (the reference itself is never written).
    func project() throws -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("f3-project-\(UUID().uuidString)")
        try FileManager.default.copyItem(at: URL(fileURLWithPath: Self.reference), to: u)
        addTeardownBlock { try? FileManager.default.removeItem(at: u) }
        return u
    }

    func docketURL(_ p: URL) -> URL { p.appendingPathComponent("recipes/docket-change-to-action.yaml") }

    @discardableResult
    func render<V: View>(_ v: V, _ size: CGSize, _ name: String, minColours: Int = 8) throws -> CGImage {
        let r = ImageRenderer(content: v.frame(width: size.width, height: size.height))
        r.scale = 2
        let img = try XCTUnwrap(r.cgImage, "rendered \(name)")
        let rep = NSBitmapImageRep(cgImage: img)
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        try png.write(to: Self.out.appendingPathComponent(name + ".png"))
        var seen = Set<UInt32>()
        let stepX = max(1, rep.pixelsWide / 60), stepY = max(1, rep.pixelsHigh / 60)
        for y in stride(from: 0, to: rep.pixelsHigh, by: stepY) {
            for x in stride(from: 0, to: rep.pixelsWide, by: stepX) {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                seen.insert(UInt32(c.redComponent * 31) << 10 | UInt32(c.greenComponent * 31) << 5 | UInt32(c.blueComponent * 31))
            }
        }
        XCTAssertGreaterThan(seen.count, minColours, "\(name) is not blank")
        return img
    }

    /// The Build page as the app draws it: the header (Check | Build, tabs) over the content.
    func page<C: View>(_ theme: ThemeName, tab: FactoryBuildTab, @ViewBuilder _ content: () -> C) -> some View {
        let t = theme.tokens
        return VStack(spacing: 0) {
            FactoryBuildHeader(mode: .constant(.build), tab: .constant(tab), interactive: false) {
                HStack(spacing: 14) {
                    Text("DESIGNING  Acme 2015 · my copy ▾").wbFont(12, .semibold).foregroundStyle(t.text.color)
                    Text("RUNNING ON ● Emulator · 127.0.0.1:8115 ▾").wbFont(12, .semibold).foregroundStyle(t.text.color)
                }
            }
            content()
        }
        .background(t.window.color)
        .environment(\.wbTheme, t)
        .environment(\.colorScheme, t.isDark ? .dark : .light)
    }

    func designer(_ url: URL, size: CGSize = CGSize(width: 1440, height: 960)) throws -> WorkbenchModel {
        let m = try WorkbenchModel.designer(recipe: url)
        m.viewport = CGSize(width: size.width - 232 - 300 - 2, height: size.height - 84 - 46 - 30 - 44 - 1)
        m.fit()
        return m
    }

    // MARK: Save path (LAB-2670)

    func testEditingTheDocketInBuildAndSavingKeepsUntouchedBytesAndWritesTheSidecars() throws {
        let p = try project()
        let url = docketURL(p)
        let original = try Data(contentsOf: url)
        let m = try designer(url)
        XCTAssertTrue(m.designer)
        XCTAssertFalse(m.isDirty)
        XCTAssertEqual(m.problems.filter { $0.severity == .error }.map(\.message), [], "Acme 2015 opens clean")
        m.setSays("guard>mapper", "Changes that matter go on to the register.")
        m.setRetries("matcher", 2)
        m.notes["matcher"] = "Trained on synthetic pairs; real F1 0.71 alone."
        XCTAssertTrue(m.isDirty)
        try m.save()
        XCTAssertFalse(m.isDirty)
        let saved = try String(contentsOf: url, encoding: .utf8)
        let before = String(decoding: original, as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: false)
        let after = saved.split(separator: "\n", omittingEmptySubsequences: false)
        let added = after.filter { !before.contains($0) }
        let removed = before.filter { !after.contains($0) }
        XCTAssertTrue((2...3).contains(added.count), "the says line, the retries key (and a comma): \(added)")
        XCTAssertTrue(added.contains { $0.contains("Changes that matter go on to the register.") })
        XCTAssertLessThanOrEqual(removed.count, 2, "\(removed)")
        XCTAssertTrue(saved.contains("\"retries\": 2"))

        let layout = try String(contentsOf: LayoutSidecar.url(for: url), encoding: .utf8)
        XCTAssertFalse(layout.contains("zoom"), "D67: layout.json holds no zoom")
        XCTAssertTrue(layout.contains("\"positions\""))
        let notes = try String(contentsOf: CanvasSidecars.notesURL(for: url), encoding: .utf8)
        XCTAssertTrue(notes.contains("real F1 0.71 alone"))
        let view = try String(contentsOf: ViewStateStore.url(project: p), encoding: .utf8)
        XCTAssertTrue(view.contains("\"zoom\""), "zoom is per person, in .oneroof/view.json")

        // Reopened: the edits, the note and the layout are back; nothing is dirty.
        let again = try designer(url)
        XCTAssertEqual(again.graph.wire("guard>mapper")?.says, "Changes that matter go on to the register.")
        XCTAssertEqual(again.notes["matcher"], "Trained on synthetic pairs; real F1 0.71 alone.")
        XCTAssertEqual(again.layout.positions["matcher"], m.layout.positions["matcher"])
        XCTAssertFalse(again.isDirty)
    }

    func testTheReferenceIsReadOnly() throws {
        let p = try project()
        let url = docketURL(p)
        let original = try Data(contentsOf: url)
        let m = try WorkbenchModel.designer(recipe: url, readOnly: true)
        m.setSays("guard>mapper", "edited")
        XCTAssertNotNil(m.saveRefusal)
        m.saveFromRunBar()
        XCTAssertEqual(m.message, WorkbenchModel.DesignerError.readOnly.errorDescription)
        XCTAssertEqual(try Data(contentsOf: url), original)
    }

    func testANewRecipeFromEachTypeSavesAndReopensClean() throws {
        let p = try project()
        for type in RecipeTypes.all {
            let m = try WorkbenchModel.newRecipe(type, project: p.path)
            XCTAssertTrue(m.isDirty, "a new recipe is unsaved")
            m.checkNow()
            XCTAssertEqual(m.problems.filter { $0.severity == .error }.map(\.message), [], type.id)
            try m.save()
            let url = try XCTUnwrap(m.definitionURL)
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), type.id)
            let back = try WorkbenchModel.designer(recipe: url)
            XCTAssertFalse(back.isDirty)
            XCTAssertEqual(back.graph.blocks.map(\.id), m.graph.blocks.map(\.id), type.id)
            XCTAssertEqual(back.problems.filter { $0.severity == .error }.map(\.message), [], "\(type.id) reopened")
            XCTAssertEqual(try back.codec.file(from: back.graph, preserving: back.original), back.original, "\(type.id) saves the same bytes again")
        }
    }

    func testTheEmptyRecipeStartsFromATypeAsOneUndoStep() throws {
        let p = try project()
        let m = try WorkbenchModel.newRecipe(nil, project: p.path)
        XCTAssertTrue(m.showsTypeStrip)
        XCTAssertEqual(m.readiness.count, 4)
        m.startFrom(RecipeTypes.named("documents-to-record")!)
        XCTAssertFalse(m.showsTypeStrip)
        XCTAssertEqual(m.graph.settings["recipe"]?.string, "untitled-recipe", "the recipe keeps its id")
        XCTAssertTrue(m.graph.blocks.contains { $0.id == "strong_reader" })
        m.undo()
        XCTAssertTrue(m.showsTypeStrip)
        // Filling the slots by hand instead.
        m.fillSlot("reader", as: .lm, model: "claude-haiku-4-5")
        m.fillSlot("field_check", as: .code)
        m.fillSlot("write", as: .code)
        XCTAssertEqual(m.readiness, [])
        try m.save()
        let back = try WorkbenchModel.designer(recipe: try XCTUnwrap(m.definitionURL))
        XCTAssertEqual(back.graph.blocks.filter { $0.typeRef?.part == .role }.map(\.id), ["reader", "field_check", "write"])
        XCTAssertTrue(back.graph.ghosts.isEmpty)
    }

    func testAnEmptyRecipeSavedWithOpenSlotsKeepsThemInTheSidecar() throws {
        let p = try project()
        let m = try WorkbenchModel.newRecipe(nil, project: p.path)
        try m.save()
        let back = try WorkbenchModel.designer(recipe: try XCTUnwrap(m.definitionURL))
        XCTAssertEqual(back.graph.ghosts.map(\.id), ["reader", "field_check", "write"])
        XCTAssertNotNil(back.graph.wire("reader>field_check"), "the slots' wires come back from layout.json")
        XCTAssertEqual(back.readiness.first, "3 open slots")
    }

    func testCollapsingAFrameIsAViewChangeKeptPerPerson() throws {
        let p = try project()
        let m = try WorkbenchModel.newRecipe(RecipeTypes.named("fan-out-merge"), project: p.path)
        try m.save()
        let undoBefore = m.undoSteps
        m.toggleCollapsed("group:lanes")
        XCTAssertEqual(m.undoSteps, undoBefore, "collapse is not an edit")
        let proxy = FrameCollapse.proxyId("group:lanes")
        XCTAssertNotNil(m.scene.placed(proxy))
        XCTAssertNil(m.scene.placed("worker_1"))
        m.click(block: proxy, extend: false)
        XCTAssertEqual(m.selection, .frame("group:lanes"))
        try m.saveSidecars()
        let back = try WorkbenchModel.designer(recipe: try XCTUnwrap(m.definitionURL))
        XCTAssertEqual(back.collapsed, ["group:lanes"], "view.json keeps it")
        XCTAssertFalse(try String(contentsOf: LayoutSidecar.url(for: try XCTUnwrap(m.definitionURL)), encoding: .utf8).contains("collapsed"))
    }

    func testTheWireInspectorsOtherwiseAndC9() throws {
        let p = try project()
        let m = try designer(docketURL(p))
        m.setCondition("guard>mapper", .outputIn("changes", ["material", "inserted", "deleted"]))
        m.checkNow()
        let r = try XCTUnwrap(WireReading.otherwise("guard>mapper", in: m.graph))
        XCTAssertEqual(r.output, "changes")
        XCTAssertEqual(r.routes.filter { $0.targets.isEmpty }.map(\.value), ["moved", "reworded"])
        XCTAssertTrue(m.problems.contains { $0.check == "C9" && $0.severity == .error }, "C9 refuses the missing otherwise")
        m.addOtherwise(from: "guard", output: "changes", values: ["moved", "reworded"])
        m.checkNow()
        XCTAssertFalse(m.problems.contains { $0.check == "C9" })
        XCTAssertEqual(WireReading.otherwise("guard>mapper", in: m.graph)?.routes.allSatisfy { $0.targets == ["end"] }, true)
        XCTAssertTrue(WireReading.fileText(m.graph.wire("guard>mapper")!).contains("\"when\""))
    }

    func testAProjectSearchHitInAnotherRecipeOpensItInTheDesigner() throws {
        let p = try project()
        let m = try designer(docketURL(p))
        var opened: BlockHit?
        m.versions.openHit = { opened = $0 }
        m.openProjectSearch()
        let hit = try XCTUnwrap(ProjectBlockSearch.search("lookup", in: ProjectIndex.load(project: p)).first { $0.recipe == "obligation-lookup" })
        m.commitProjectSearch(hit)
        XCTAssertEqual(opened, hit, "a hit elsewhere goes to the app's opener")
        let other = try WorkbenchModel.designer(hit: hit)
        XCTAssertEqual(other.selection, .block(hit.block))
        XCTAssertTrue(other.designer)
        XCTAssertEqual(other.graph.settings["recipe"]?.string, "obligation-lookup")
    }

    func testTheLibrarysStripShowsSavedPartsAndEngineParts() throws {
        let p = try project()
        let lib = FactoryLibraryModel(project: p.path)
        XCTAssertTrue(lib.partsLine.hasPrefix("none saved yet"), lib.partsLine)
        XCTAssertTrue(lib.sharedLine.contains("reviewer-router"), lib.sharedLine)
    }

    func testTheRehearseTabRunsF4sOverlayOnTheOpenRecipe() throws {
        let p = try project()
        let m = try designer(docketURL(p))
        XCTAssertTrue(FactoryBuildTab.rehearse.available)
        XCTAssertTrue(FactoryBuildTab.inFlight.available, "V2 F7 enables In flight")
        let r = try XCTUnwrap(m.startRehearse(project: p.path))
        XCTAssertTrue(m.isRehearsing)
        XCTAssertFalse(r.isRefused, "\(r.blockers)")
        XCTAssertFalse(r.chips.isEmpty)
        m.stopRehearse()
        XCTAssertFalse(m.isRehearsing)
        // An empty recipe with open slots is refused, with the reasons.
        let e = try WorkbenchModel.newRecipe(nil, project: p.path)
        if let er = e.startRehearse(project: p.path) { XCTAssertTrue(er.isRefused) } else { XCTAssertNotNil(e.message) }
    }

    // MARK: Snapshots (compare by eye with screens-v2 02-1, 02-2, 02-3, 02-4, 00-3)

    func testSnapshotsLightAndDark() throws {
        let p = try project()
        let size = CGSize(width: 1440, height: 960)
        for theme in [ThemeName.daylight, .midnight] {
            let suffix = theme.isDark ? "dark" : "light"

            // 02-1 · Library.
            let lib = FactoryLibraryModel(project: p.path, builders: [
                try RecipeCodec().graph(from: Data(RecipesV2.buildAndCheck.json.utf8)),
                try RecipeTypes.graph(RecipeTypes.named("fix-until-pass")!, id: "fix-until-green"),
            ], example: true)
            try render(page(theme, tab: .library) { FactoryLibraryView(model: lib, interactive: false) }, size, "f3-library-\(suffix)")

            // 02-2 · Designer, the matcher selected.
            let d = try designer(docketURL(p), size: size)
            d.selection = .block("matcher")
            try render(page(theme, tab: .designer) { WorkbenchView(model: d, theme: theme, snapshot: true) }, size, "f3-designer-\(suffix)")

            // 02-3 · A wire: guard → mapper's condition, with moved and reworded left without a path (C9 refuses).
            let w = try designer(docketURL(p), size: size)
            w.setCondition("guard>mapper", .outputIn("changes", ["material", "inserted", "deleted"]))
            w.setSays("guard>mapper", "Changes that matter go on to the register.")
            w.checkNow()
            w.selection = .wire("guard>mapper")
            try render(page(theme, tab: .designer) { WorkbenchView(model: w, theme: theme, snapshot: true) }, size, "f3-wire-\(suffix)")

            // 02-4 · The empty recipe, nothing selected: the recipe's settings.
            let e = try WorkbenchModel.newRecipe(nil, project: p.path)
            e.viewport = CGSize(width: size.width - 534, height: 560)
            e.fit()
            try render(page(theme, tab: .designer) { WorkbenchView(model: e, theme: theme, snapshot: true) }, size, "f3-empty-recipe-\(suffix)")

            // The review queue's slots, and an async lane with badges.
            let q = try designer(docketURL(p), size: size)
            q.setSLA("review", after: "24h", then: "end")
            q.setRetries("interpreter", 2); q.setTimeout("interpreter", "30s")
            q.selection = .block("review")
            try render(page(theme, tab: .designer) { WorkbenchView(model: q, theme: theme, snapshot: true) }, size, "f3-review-queue-\(suffix)")

            let a = try WorkbenchModel.newRecipe(RecipeTypes.named("documents-to-record"), project: p.path)
            a.viewport = CGSize(width: size.width - 534, height: 640)
            a.makeAsyncLane(["fast_reader", "prover"])
            a.fit()
            try render(page(theme, tab: .designer) { WorkbenchView(model: a, theme: theme, snapshot: true) }, size, "f3-async-lane-\(suffix)")

            // F4's overlay hosted by the Rehearse tab.
            let rh = try designer(docketURL(p), size: size)
            rh.startRehearse(project: p.path)
            try render(page(theme, tab: .rehearse) { WorkbenchView(model: rh, theme: theme, snapshot: true) }, size, "f3-rehearse-tab-\(suffix)")

            // 00-3 · The eight types with their cost-mix bars.
            try render(RecipeTypesGallery(interactive: false).environment(\.wbTheme, theme.tokens), CGSize(width: 1240, height: 1500), "f3-recipe-types-\(suffix)")
        }
    }
}

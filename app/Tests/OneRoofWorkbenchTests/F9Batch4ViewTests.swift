import XCTest
import SwiftUI
import AppKit
@testable import OneRoofWorkbench
@testable import OneRoofCore

/// LAB-2653 · LAB-2654 · LAB-2655 · LAB-2656 · V2 F9 batch 4 as the person sees it: ⌘C / ⌘V between two workbenches
/// (one undo step, re-prefixed on a clash), presentation mode (read-only, lit step by step, notes from notes.json), the
/// agent-type editor (the new type in the Designer's palette, its rule a canvas check), the Factory Library's Templates…
/// and Import… previews, and an imported draft open in the Designer with its ghosts. Snapshots, light and dark, go to
/// `app/build/test-artifacts/f9b4/` (gitignored).
@MainActor
final class F9Batch4ViewTests: XCTestCase {
    static var out: URL {
        let u = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("build/test-artifacts/f9b4")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    static var reference: String { WorkbenchSnapshotTests.reference }

    var tmp = ""
    override func setUpWithError() throws {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("f9b4v-\(UUID().uuidString.prefix(8))").path
        try FileManager.default.createDirectory(atPath: tmp, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(atPath: tmp); ProjectPortTypes.shared.removeAll() }

    func acmeCopy() throws -> String {
        let p = tmp + "/acme-\(UUID().uuidString.prefix(6))"
        try FileManager.default.copyItem(atPath: Self.reference, toPath: p)
        try? FileManager.default.removeItem(atPath: p + "/emulator-state")
        if var sys = SystemProjectChecks.read(p, "system.yaml"), sys["read_only"] != nil {
            sys = sys.setting(["read_only": false]); try BuildPlaceFiles.write(sys, project: p, rel: "system.yaml")
            _ = try? ProjectManifest.refresh(project: p, paths: ["system.yaml"])
        }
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

    func themes(_ body: (ThemeName, String) throws -> Void) rethrows {
        for theme in [ThemeName.daylight, .midnight] { try body(theme, theme.isDark ? "dark" : "light") }
    }

    func designer(_ project: String, _ recipe: String = "docket-change-to-action") throws -> WorkbenchModel {
        let m = try WorkbenchModel.designer(recipe: URL(fileURLWithPath: project + "/recipes/\(recipe).yaml"))
        m.viewport = CGSize(width: 1440 - 232 - 300, height: 900 - 46 - 30 - 40)
        m.fit()
        return m
    }

    // MARK: LAB-2654

    func testCopyInOneWorkbenchAndPasteInAnotherIsOneUndoStep() throws {
        let p = try acmeCopy()
        let a = try designer(p)
        a.selection = .of(["guard", "mapper"])
        let text = try XCTUnwrap(a.copySelection(to: nil))
        XCTAssertTrue(a.message?.contains("Copied 2 blocks") ?? false)
        XCTAssertTrue(text.contains("oneroof_blocks: 1"))
        let b = try designer(p, "obligation-lookup")
        let before = b.graph, steps = b.undoSteps
        let ids = b.paste("In the review thread:\n```yaml\n" + text + "```")
        XCTAssertEqual(ids, ["guard", "mapper"])
        XCTAssertEqual(b.selection.blockIds, ["guard", "mapper"])
        XCTAssertEqual(b.undoSteps, steps + 1)
        b.editor.undo()
        XCTAssertEqual(b.graph, before)
        // Back into the first workbench: the ids are taken, so the set is re-prefixed and the message says so.
        let again = a.paste(text)
        XCTAssertEqual(again, ["copy-guard", "copy-mapper"])
        XCTAssertTrue(a.message?.contains("copy-") ?? false)
        XCTAssertTrue(a.messageIsWarning)
        // Garbage is refused with the reason, nothing changes.
        let g0 = a.graph
        XCTAssertEqual(a.paste("not blocks"), [])
        XCTAssertEqual(a.graph, g0)
        XCTAssertTrue(a.message?.contains("oneroof_blocks") ?? false)
        // With nothing selected, copy says what to do.
        a.selection = .none
        XCTAssertNil(a.copySelection(to: nil))
    }

    // MARK: LAB-2656

    func testPresentationModeLightsTheWalkIsReadOnlyAndRestoresTheWorkbench() throws {
        let p = try acmeCopy()
        let url = URL(fileURLWithPath: p + "/recipes/docket-change-to-action.yaml")
        try CanvasSidecars.writeNotes(["_intro": "How a docket change becomes an action, in eleven steps.",
                                       "matcher": "A small trained model compares each old provision with its new one. It runs on our own machine.",
                                       "guard": "The guard can only escalate: it never silences a change."], definition: url)
        let m = try designer(p)
        m.selection = .block("guard")
        let zoom = m.zoom
        let pr = m.startPresentation()
        XCTAssertTrue(m.isPresenting)
        XCTAssertEqual(m.selection, .none)
        XCTAssertEqual(pr.step.note, "How a docket change becomes an action, in eleven steps.")
        XCTAssertEqual(m.states, [:], "the opening card shows the graph plain")
        // Walk to the matcher: what came before is lit, the rest dim, the matcher holds its number.
        while pr.step.block != "matcher" && !pr.atEnd { pr.next() }
        XCTAssertEqual(pr.step.block, "matcher")
        XCTAssertTrue(pr.step.written)
        XCTAssertEqual(m.states["matcher"], .lit)
        XCTAssertEqual(m.states["router"], .dim)
        XCTAssertEqual(m.tokens["matcher"], "\(pr.step.n)")
        XCTAssertFalse(pr.wireSteps.isEmpty)
        // Read-only: a delete is refused while presenting.
        m.editor.remove(["guard"])
        XCTAssertNotNil(m.graph.block("guard"))
        try themes { theme, mode in
            m.viewport = CGSize(width: 1440, height: 900 - 46); m.fit()
            try render(PresentationView(model: m, presentation: pr, snapshot: true).environment(\.wbTheme, theme.tokens)
                        .environment(\.colorScheme, theme.isDark ? .dark : .light), CGSize(width: 1440, height: 900), "f9b4-presentation-\(mode)")
            try render(WorkbenchView(model: m, theme: theme, snapshot: true), CGSize(width: 1440, height: 900), "f9b4-presentation-in-workbench-\(mode)")
        }
        pr.last()
        XCTAssertTrue(pr.atEnd)
        XCTAssertEqual(Set(m.states.filter { $0.value == .lit }.keys), Set(m.graph.blocks.map(\.id)))
        m.stopPresentation()
        XCTAssertFalse(m.isPresenting)
        XCTAssertEqual(m.states, [:])
        XCTAssertEqual(m.selection, .block("guard"))
        XCTAssertEqual(m.zoom, zoom)
        XCTAssertNil(m.editor.structureLock)
        m.editor.remove(["guard"])
        XCTAssertNil(m.graph.block("guard"), "editing again after Esc")
    }

    // MARK: LAB-2655

    func testANewTypeFromTheEditorIsInTheDesignersPaletteAndItsRuleIsACanvasCheck() throws {
        let p = try acmeCopy()
        let e = AgentTypeEditorModel(project: p)
        XCTAssertFalse(e.readOnly)
        e.newPortId = "summary"; e.newPortCarries = "a one-paragraph summary a person can read"
        e.addPortType()
        XCTAssertEqual(e.types.portTypes.map(\.id), ["summary"])
        e.id = "summariser"; e.name = "Summariser"; e.kind = .lm; e.line = "reads a document, writes a summary"
        e.takes = [PortRow(name: "document", type: "document")]
        e.gives = [PortRow(name: "summary", type: "summary")]
        e.addRule(.followedBy, targets: ["person", "gate"])
        e.addRule(.modelPinned)
        XCTAssertEqual(e.problems, [])
        XCTAssertEqual(e.previewBlock.ports.output("summary")?.type, PortType("summary"))
        try themes { theme, mode in
            try render(AgentTypeEditorView(model: e, theme: theme, snapshot: true), CGSize(width: 1440, height: 820), "f9b4-type-editor-\(mode)")
        }
        XCTAssertTrue(e.save(), e.message ?? "")
        XCTAssertTrue(FileManager.default.fileExists(atPath: p + "/types.yaml"))
        // A bad type is refused before it is written.
        e.new(); e.id = "router"; e.gives = []
        XCTAssertFalse(e.problems.isEmpty)
        XCTAssertFalse(e.save())
        // The Designer lists it under Your types and runs its rule.
        let m = try designer(p)
        let section = try XCTUnwrap(m.palette.first { $0.section == "Your types" })
        XCTAssertEqual(section.items.map(\.label), ["Summariser"])
        XCTAssertTrue(m.checks.contains { $0.id == "T:summariser" })
        m.selection = .none
        m.addFromPalette(section.items[0])
        let id = try XCTUnwrap(m.selection.block)
        m.checkNow(announce: true)
        let mine = m.problems.filter { $0.check == "T:summariser" }
        XCTAssertEqual(mine.count, 2, mine.map(\.message).joined(separator: "\n"))
        XCTAssertTrue(mine.allSatisfy { $0.blocks.contains(id) })
        XCTAssertFalse(m.problems.contains { $0.check == "R0" && $0.message.contains("not a port type") }, "the project's port type is a port type")
        try themes { theme, mode in
            try render(WorkbenchView(model: m, theme: theme, snapshot: true), CGSize(width: 1440, height: 900), "f9b4-type-in-designer-\(mode)")
        }
    }

    // MARK: Item 5 · Library Templates… and Import…; LAB-2653 draft in the Designer

    func testTheLibrarysTemplatesAndImportPreviewsCreateAndOpenRecipes() throws {
        let p = try acmeCopy()
        let lib = FactoryLibraryModel(project: p)
        let n = lib.cards.count
        lib.showTemplates()
        let t = try XCTUnwrap(lib.importer)
        XCTAssertEqual(t.mode, .templates)
        XCTAssertTrue(t.library.recipes.contains { $0.id == "draw-this-repo" })
        XCTAssertTrue(t.library.recipes.contains { $0.id == "docket-change-to-action" && $0.source.hasPrefix("project") }, "the project's own recipes are templates too")
        t.selected = .recipe("maker-checker")
        XCTAssertNotNil(t.previewGraph)
        try themes { theme, mode in
            try render(FactoryLibraryView(model: lib, interactive: false).environment(\.wbTheme, theme.tokens), CGSize(width: 1440, height: 1000), "f9b4-library-templates-\(mode)")
        }
        let rel = try XCTUnwrap(t.createSelected(), t.message ?? "")
        XCTAssertTrue(rel.hasPrefix("recipes/"))
        lib.refresh()
        XCTAssertEqual(lib.cards.count, n + 1)
        XCTAssertNotNil(lib.card(forCreated: rel))
        t.selected = .agent("verifier")
        XCTAssertEqual(t.createSelected(), "agents/verifier.yaml")
        // Export, then read the folder back (the round trip batch 3 tested in the core, through the panel).
        let files = t.export(to: tmp + "/out")
        XCTAssertTrue(files.contains("templates/INDEX.json"))
        t.addFolder(URL(fileURLWithPath: tmp + "/out"))
        XCTAssertEqual(t.library.refused, [])

        // Import… a state graph: the preview lists what is left to decide; Save draft opens in the Designer with its ghost.
        let file = tmp + "/desk_graph.py"
        try CodeImport.examples[.stateGraph]!.write(toFile: file, atomically: true, encoding: .utf8)
        lib.showImport(URL(fileURLWithPath: file))
        let d = try XCTUnwrap(lib.importer)
        XCTAssertEqual(d.mode, .draft)
        XCTAssertTrue(d.draftSource.contains("state graph"))
        XCTAssertTrue(d.open.contains { $0.target == "triage" })
        try themes { theme, mode in
            try render(FactoryLibraryView(model: lib, interactive: false).environment(\.wbTheme, theme.tokens), CGSize(width: 1440, height: 1000), "f9b4-library-import-\(mode)")
        }
        let saved = try XCTUnwrap(d.saveDraft(), d.message ?? "")
        let m = try designer(p, (saved as NSString).lastPathComponent.replacingOccurrences(of: ".yaml", with: ""))
        XCTAssertEqual(m.graph.ghosts.map(\.id), ["triage"])
        try themes { theme, mode in
            try render(WorkbenchView(model: m, theme: theme, snapshot: true), CGSize(width: 1440, height: 900), "f9b4-imported-draft-\(mode)")
        }
        // A factory blueprint goes through the same panel (batch 3's importer).
        try FactoryBlueprintImport.example.write(toFile: tmp + "/factory.yaml", atomically: true, encoding: .utf8)
        lib.showImport(URL(fileURLWithPath: tmp + "/factory.yaml"))
        XCTAssertTrue(lib.importer?.draftSource.hasPrefix("factory blueprint") ?? false)
        // Something else is refused with why.
        try "hello".write(toFile: tmp + "/notes.txt", atomically: true, encoding: .utf8)
        lib.showImport(URL(fileURLWithPath: tmp + "/notes.txt"))
        XCTAssertTrue(lib.importer?.messageIsError ?? false)
        XCTAssertNil(lib.importer?.saveDraft())
        // The read-only reference refuses to create.
        let ref = FactoryLibraryModel(project: Self.reference, example: true)
        ref.showTemplates()
        XCTAssertNil(ref.importer?.createSelected())
        XCTAssertTrue(ref.importer?.message?.contains("read-only") ?? false)
    }
}

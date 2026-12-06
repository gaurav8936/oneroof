import XCTest
import SwiftUI
import AppKit
@testable import OneRoofWorkbench
@testable import OneRoofCore

/// LAB-2672 · "Bump all users" from the Parts palette section: the preview lists each other recipe's diff and writes
/// nothing; Bump writes them (one undo each on the bump stack) and bumps the open recipe on the canvas (one undo step).
@MainActor
final class PartsBumpViewTests: XCTestCase {
    private var project: URL!
    override func setUpWithError() throws {
        project = FileManager.default.temporaryDirectory.appendingPathComponent("f9-bump-wb-\(UUID().uuidString)")
        let ref = URL(fileURLWithPath: WorkbenchSnapshotTests.reference)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        for f in ["recipes", "agents", "models.yaml"] { try FileManager.default.copyItem(at: ref.appendingPathComponent(f), to: project.appendingPathComponent(f)) }
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: project) }

    func testBumpAllUsersPreviewsThenBumpsEveryRecipeOneUndoEach() throws {
        let m = try WorkbenchModel.open(recipe: project.appendingPathComponent("recipes/docket-change-to-action.yaml"))
        m.reloadParts()
        m.selection = .blocks(["matcher", "guard"])
        _ = try XCTUnwrap(m.saveAsPart("guard-check"))
        // A second recipe on disk uses the part too.
        let other = project.appendingPathComponent("recipes/obligation-lookup.yaml")
        let codec = RecipeCodec()
        var g = try codec.graph(from: Data(contentsOf: other))
        _ = try Parts.insert(try XCTUnwrap(m.partsLibrary?.part("guard-check")), version: 1, into: &g)
        try codec.file(from: g, preserving: try Data(contentsOf: other)).write(to: other)
        // v2.
        var body = try XCTUnwrap(m.partsLibrary?.part("guard-check")?.version(1)).body
        var stages = body["stages"]!.array; var gs = stages[1].object; gs["procedure"] = .string("v2"); stages[1] = .object(gs); body["stages"] = .array(stages)
        try m.partsLibrary!.save(body: body, as: "guard-check")
        m.reloadParts()

        let before = try Data(contentsOf: other)
        let depth = m.undoSteps
        m.previewBumpAll("guard-check")
        let plan = try XCTUnwrap(m.versions.bumpPlan)
        XCTAssertEqual(plan.items.map(\.name), ["obligation-lookup"], "the open recipe is bumped on the canvas, not from disk")
        XCTAssertTrue(plan.items[0].preview.contains("guard-check v1 → v2"), plan.items[0].preview)
        XCTAssertEqual(try Data(contentsOf: other), before, "the preview writes nothing")
        XCTAssertEqual(m.undoSteps, depth)
        // The preview renders in the palette section (light), with each recipe's diff.
        let r = ImageRenderer(content: PartsPaletteSection(model: m, interactive: false).frame(width: 300, height: 700).environment(\.wbTheme, ThemeName.daylight.tokens))
        XCTAssertNotNil(r.cgImage)

        m.applyBumpAll()
        XCTAssertNil(m.versions.bumpPlan)
        let bumped = try codec.graph(from: Data(contentsOf: other))
        XCTAssertEqual(bumped.partUses.map(\.ref.description), ["guard-check@v2"])
        XCTAssertEqual(m.graph.partUses.map(\.ref.description), ["guard-check@v2"])
        XCTAssertEqual(m.undoSteps, depth + 1, "the canvas bump is one undo step")
        XCTAssertEqual(m.editor.undoManager.undoActionName, "Bump guard-check in this recipe to v2")
        XCTAssertEqual(m.versions.bumpSession.undo.undoName, "Bump guard-check in obligation-lookup to v2")
        m.undoLastBump()
        XCTAssertEqual(try Data(contentsOf: other), before)
        m.undo()
        XCTAssertEqual(m.graph.partUses.map(\.ref.description), ["guard-check@v1"])
    }
}

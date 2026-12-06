import XCTest
import SwiftUI
import AppKit
@testable import OneRoofWorkbench
@testable import OneRoofCore

/// LAB-2630 / LAB-2631 / LAB-2632 · V2 F9 · The workbench side: Compare with… (a version, the saved file, History from
/// git), the Parts section (save, use linked, update, detach, one undo step each), ⇧⌘K project search, and snapshots
/// in light and dark (`app/build/test-artifacts/workbench/f9-*.png`).
@MainActor
final class WorkbenchVersionsTests: XCTestCase {
    private var project: URL!

    override func setUpWithError() throws {
        // A copy of Acme 2015's recipes and agents, so parts can be written.
        project = FileManager.default.temporaryDirectory.appendingPathComponent("f9-wb-\(UUID().uuidString)")
        let ref = URL(fileURLWithPath: WorkbenchSnapshotTests.reference)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        for f in ["recipes", "agents", "models.yaml"] { try FileManager.default.copyItem(at: ref.appendingPathComponent(f), to: project.appendingPathComponent(f)) }
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: project) }

    private func docket() throws -> WorkbenchModel {
        let m = try WorkbenchModel.open(recipe: project.appendingPathComponent("recipes/docket-change-to-action.yaml"))
        m.editor.tidy()
        m.viewport = CGSize(width: 1440 - 232 - 300 - 2, height: 900 - 46 - 30 - 44 - 1)
        m.fit()
        return m
    }

    /// The docket as an "older version": one more block wired from the guard, no router → review wire, and the
    /// interpreter on another model.
    private func olderDocket(_ g: Graph) -> Graph {
        var old = g
        old.blocks.insert(Block(id: "legacy", kind: .code, typeRef: TypeRef(.role, "legacy", inputs: ["changes"], outputs: ["note"]), label: "legacy"), at: 4)
        old.roles.append(GraphRole(id: "legacy", by: "code"))
        old.wires.append(GraphWire(id: "guard>legacy", from: PortRef("guard", "changes"), to: PortRef("legacy", "changes")))
        old.wires.removeAll { $0.id == "router>review" }
        if let i = old.roles.firstIndex(where: { $0.id == "interpreter" }) { old.roles[i].model = "claude-sonnet-4-5" }
        return old
    }

    func testCompareOverlayMarksAddedRemovedAndChanged() throws {
        let m = try docket()
        XCTAssertNil(m.diffOverlay)
        m.compare(with: olderDocket(m.graph), label: "v0")
        let o = try XCTUnwrap(m.diffOverlay)
        XCTAssertEqual(o.mark(block: "legacy"), .removed)
        XCTAssertEqual(o.mark(wire: "guard>legacy"), .removed)
        XCTAssertEqual(o.mark(wire: "router>review"), .added)
        XCTAssertEqual(o.mark(block: "interpreter"), .changed)
        XCTAssertEqual(o.mark(block: "guard"), .same)
        XCTAssertNotNil(o.scene.placed("legacy"), "the removed block is drawn as a ghost")
        XCTAssertEqual(m.announcements.last, "Compared with v0: 1 block removed · 1 block changed · 1 wire added · 1 wire removed")
        XCTAssertTrue(m.whatChangedText?.contains("~ interpreter\n      model: claude-sonnet-4-5 → claude-haiku-4-5") ?? false, m.whatChangedText ?? "")
        // Editing the canvas while comparing re-diffs.
        m.selection = .block("router"); m.deleteSelection()
        XCTAssertEqual(m.diffOverlay?.mark(block: "router"), .removed)
        m.undo()
        XCTAssertEqual(m.diffOverlay?.mark(block: "router"), .same)
        // Compare with saved: nothing changed yet.
        m.compareWithSaved()
        XCTAssertEqual(m.diffOverlay?.diff.isEmpty, true)
        m.closeCompare()
        XCTAssertNil(m.diffOverlay)
    }

    func testHistoryFromGitOnTheReferenceRecipe() throws {
        let m = try docket()
        m.versions.recipeURL = URL(fileURLWithPath: WorkbenchSnapshotTests.reference).appendingPathComponent("recipes/docket-change-to-action.yaml")
        m.openHistory()
        XCTAssertTrue(m.versions.historyOpen)
        guard let oldest = m.versions.history.last, m.versions.history.count >= 2 else { throw XCTSkip("no git history here: \(m.versions.historyNote ?? "")") }
        m.compare(with: oldest)
        let o = try XCTUnwrap(m.diffOverlay)
        XCTAssertEqual(o.label, oldest.short)
        XCTAssertEqual(o.mark(wire: "checker>router"), .removed, "format 2 had checker → router")
        XCTAssertEqual(o.mark(wire: "router>review"), .added)
        // A copy outside any repository has no history.
        let loose = try docket()
        loose.openHistory()
        XCTAssertTrue(loose.versions.history.isEmpty || GitDiff.repoRoot(for: project.path) != nil)
    }

    func testPartsSaveUseUpdateDetachAreOneUndoStepEach() throws {
        let m = try docket()
        XCTAssertEqual(m.projectRoot?.standardizedFileURL.path, project.standardizedFileURL.path)
        m.reloadParts()
        XCTAssertTrue(m.versions.parts.isEmpty)
        // Save the matcher and the guard as a part.
        m.selection = .blocks(["matcher", "guard"])
        let depth = m.undoSteps
        let ref = try XCTUnwrap(m.saveAsPart("guard-check"))
        XCTAssertEqual(ref, PartRef("guard-check", 1))
        XCTAssertEqual(m.undoSteps, depth + 1)
        XCTAssertEqual(m.graph.partUses.map(\.ref), [ref])
        XCTAssertEqual(m.versions.parts.map(\.id), ["guard-check"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: project.appendingPathComponent("parts/guard-check.yaml").path))
        XCTAssertEqual(m.partStatus(m.graph.partUses[0]), .current)
        // The selected group is the next save's frame.
        m.selection = .block("guard")
        XCTAssertEqual(m.partCandidateFrame?.id, "group:guard_check")

        // Use it again: a prefixed, linked copy, selected, one step.
        let use = try XCTUnwrap(m.usePart("guard-check", version: 1))
        XCTAssertEqual(use.prefix, "guard_check_2_")
        XCTAssertEqual(m.selection, .frame("group:guard_check_2"))
        XCTAssertNotNil(m.layout.positions["guard_check_2_guard"], "placed by Tidy")
        XCTAssertEqual(m.undoSteps, depth + 2)

        // Bump the part outside the workbench; the canvas stays pinned until it updates.
        var body = try XCTUnwrap(m.partsLibrary?.part("guard-check")?.version(1)).body
        var stages = body["stages"]!.array; var gs = stages[1].object; gs["procedure"] = .string("v2"); stages[1] = .object(gs); body["stages"] = .array(stages)
        try m.partsLibrary!.save(body: body, as: "guard-check")
        m.reloadParts()
        XCTAssertEqual(m.partStatus(use), .behind(latest: 2))
        m.updatePart(use, to: 2)
        XCTAssertEqual(m.graph.block("guard_check_2_guard")?.properties["procedure"]?.string, "v2")
        XCTAssertEqual(m.partStatus(m.graph.partUses.first { $0.frame == use.frame }!), .current)
        XCTAssertNil(m.graph.block("guard")?.properties["procedure"], "the first use is still on v1")
        XCTAssertEqual(m.undoSteps, depth + 3)

        // Detach the first use, then undo it.
        m.detachPart(m.graph.partUses[0])
        XCTAssertEqual(m.graph.partUses.map(\.frame), ["group:guard_check_2"])
        m.undo()
        XCTAssertEqual(m.graph.partUses.count, 2)
        XCTAssertEqual(m.editor.undoManager.undoActionName, "Update guard-check to v2")
    }

    func testProjectSearchGoesToTheBlockOrNamesTheRecipe() throws {
        let m = try docket()
        m.openProjectSearch()
        m.versions.projectSearch?.query = "where is guard used"
        XCTAssertEqual(m.projectSearchResults.map(\.id), ["docket-change-to-action/guard"])
        m.commitProjectSearch()
        XCTAssertNil(m.versions.projectSearch)
        XCTAssertEqual(m.selection, .block("guard"))
        XCTAssertTrue(m.announcements.last?.hasPrefix("guard in docket-change-to-action") ?? false)

        m.openProjectSearch()
        m.versions.projectSearch?.query = "every block on a hosted model"
        XCTAssertEqual(m.projectSearchResults.count, 3)
        m.moveProjectSearch(1)
        var opened: BlockHit?
        m.versions.openHit = { opened = $0 }
        m.commitProjectSearch()
        XCTAssertEqual(opened?.id, "document-to-record/fast_reader", "another recipe: the app opens it")
        m.versions.openHit = nil
        m.openProjectSearch(); m.versions.projectSearch?.query = "strong"
        m.commitProjectSearch()
        XCTAssertEqual(m.message, "strong reader is in document-to-record (document-to-record.yaml): language model")
    }

    func testFNineSnapshotsLightAndDark() throws {
        let snap = WorkbenchSnapshotTests()
        for theme in [ThemeName.daylight, .midnight] {
            let tag = theme == .daylight ? "light" : "dark"
            let m = try docket()
            m.selection = .blocks(["matcher", "guard"])
            _ = m.saveAsPart("guard-check")
            m.selection = .none
            m.compare(with: olderDocket(m.graph), label: "v0")
            m.versions.recipeURL = URL(fileURLWithPath: WorkbenchSnapshotTests.reference).appendingPathComponent("recipes/docket-change-to-action.yaml")
            m.openHistory()
            m.fit()
            try snap.render(WorkbenchView(model: m, theme: theme, snapshot: true), CGSize(width: 1440, height: 900), "f9-compare-\(tag)")

            m.versions.historyOpen = false
            m.closeCompare()
            m.openProjectSearch()
            m.versions.projectSearch?.query = "every block on a hosted model"
            try snap.render(WorkbenchView(model: m, theme: theme, snapshot: true), CGSize(width: 1440, height: 900), "f9-search-\(tag)")
        }
    }
}

import XCTest
import SwiftUI
@testable import OneRoofWorkbench
@testable import OneRoofCore

/// LAB-2604 · LAB-2606 · V2 F2 · The run bar lists exactly what `oneroof-check` lists for Acme 2015; problems reach the
/// workbench through `CanvasProblemsSource` (badges on blocks and wires); fixes and "Fix all safe" are one undo step.
@MainActor
final class WorkbenchChecksTests: XCTestCase {
    static var reference: String { WorkbenchSnapshotTests.reference }

    func model(_ name: String, _ edit: (inout Graph) -> Void = { _ in }) throws -> WorkbenchModel {
        var g = try RecipeCodec().graph(from: Data(contentsOf: URL(fileURLWithPath: Self.reference).appendingPathComponent("recipes/\(name)")))
        edit(&g)
        let m = WorkbenchModel(graph: g, layout: TidyLayout().layout(g))
        m.useChecks(CheckContext.load(project: Self.reference))
        return m
    }

    struct Row: Equatable { var id, check, severity, message: String }
    func rows(_ ps: [CanvasProblem]) -> [Row] { ps.map { Row(id: $0.id, check: $0.check, severity: $0.severity.rawValue, message: $0.message) } }
    func rows(_ v: JSONValue?) -> [Row] {
        (v?.array ?? []).map { Row(id: $0["id"]?.string ?? "", check: $0["check"]?.string ?? "", severity: $0["severity"]?.string ?? "", message: $0["message"]?.string ?? "") }
    }

    func testTheCLIListsWhatTheRunBarListsOnAcme2015() throws {
        let report = ProjectCheck.run(project: Self.reference)
        let json = try JSONValue(data: Data(report.jsonText.utf8))
        XCTAssertEqual(report.recipes.count, 3)
        for (i, r) in report.recipes.enumerated() {
            let m = try model(String(r.file.dropFirst("recipes/".count)))
            XCTAssertEqual(rows(m.problems), rows(json["recipes"]?[i]?["problems"]), r.file)
            XCTAssertEqual(json["recipes"]?[i]?["summary"]?.string, CanvasChecks.summary(m.problems))
            XCTAssertEqual(CanvasChecks.summary(m.problems), "● Ready · 0 problems")
        }
        // The built CLI prints the same report, when it has been built (swift build --product oneroof-check).
        let bin = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(".build/debug/oneroof-check").path
        if FileManager.default.isExecutableFile(atPath: bin) {
            let p = Process(); p.executableURL = URL(fileURLWithPath: bin); p.arguments = [Self.reference, "--json"]
            let out = Pipe(); p.standardOutput = out
            try p.run(); p.waitUntilExit()
            XCTAssertEqual(p.terminationStatus, 0)
            let printed = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .newlines)
            XCTAssertEqual(printed, report.jsonText)
        }
    }

    func testABrokenRecipeShowsTheSameProblemsInTheRunBarAndTheCLI() throws {
        // Copy Acme, break the docket (no path for the matcher's escalation, an unread output), and compare both views.
        let tmp = NSTemporaryDirectory() + "wb-checks-" + UUID().uuidString
        defer { try? FileManager.default.removeItem(atPath: tmp) }
        _ = try SystemProjectChecks.copyProject(from: Self.reference, to: tmp)
        let url = URL(fileURLWithPath: tmp).appendingPathComponent("recipes/docket-change-to-action.yaml")
        var g = try RecipeCodec().graph(from: Data(contentsOf: url))
        g.wires.removeAll { $0.id == "matcher>review" }
        g.blocks[g.blocks.firstIndex { $0.id == "mapper" }!].properties["recorded_only"] = nil
        try RecipeCodec().save(g, layout: GraphLayout(), to: url)

        let report = ProjectCheck.run(project: tmp)
        let docket = try XCTUnwrap(report.recipes.first { $0.file.hasSuffix("docket-change-to-action.yaml") })
        let m = WorkbenchModel(graph: try RecipeCodec().load(url).graph)
        m.useChecks(CheckContext.load(project: tmp))
        XCTAssertEqual(rows(m.problems), rows(docket.problems))
        XCTAssertEqual(Set(m.problems.map(\.check)), ["C7", "C9"])
        XCTAssertEqual(CanvasChecks.summary(m.problems), "● 1 problem · 1 warning")
        XCTAssertFalse(report.ok)

        // Badges: the block with the error rings red; the wires the check names draw refused.
        XCTAssertEqual(m.state(of: "matcher"), .error)
        XCTAssertEqual(m.state(of: "mapper"), .normal, "a warning does not ring the block")
        XCTAssertTrue(m.refused("matcher>guard"))
        XCTAssertFalse(m.refused("guard>mapper"))
        XCTAssertEqual(m.severity(ofBlock: "mapper"), .warning)
    }

    func testFixAllSafeIsOneUndoStepInTheWorkbench() throws {
        let m = try model("docket-change-to-action.yaml") { g in g.blocks[g.blocks.firstIndex { $0.id == "mapper" }!].properties["recorded_only"] = nil }
        XCTAssertEqual(m.problems.map(\.check), ["C7"])
        XCTAssertEqual(m.safeFixCount, 1)
        let pv = try XCTUnwrap(m.safeFixPreview)
        XCTAssertEqual(pv.fixes, ["Mark unmapped recorded only"])
        m.fixAllSafe()
        XCTAssertEqual(m.problems, [])
        XCTAssertEqual(m.undoSteps, 1)
        m.undo()
        m.checkNow()
        XCTAssertEqual(m.problems.map(\.check), ["C7"])
        XCTAssertNil(try model("docket-change-to-action.yaml").safeFixPreview, "nothing to fix on the reference")
    }

    func testChecksRerunOffTheMainActorAfterAnEdit() async throws {
        let m = try model("docket-change-to-action.yaml")
        XCTAssertEqual(m.problems, [])
        m.editor.remove(["checker"])
        for _ in 0..<40 where m.problems.isEmpty { try await Task.sleep(nanoseconds: 25_000_000) }
        XCTAssertTrue(m.problems.contains { $0.check == "C10" || $0.check == "R0" || $0.check == "C9" }, "\(m.problems.map(\.id))")
        let source: CanvasProblemsSource = m
        XCTAssertEqual(source.problems.map(\.id), m.problems.map(\.id))
    }

    func testTheRunBarRendersProblems() throws {
        let m = try model("docket-change-to-action.yaml") { g in g.wires.removeAll { $0.id == "matcher>review" } }
        m.viewport = CGSize(width: 1200, height: 720)
        m.fit()
        let r = ImageRenderer(content: WorkbenchView(model: m, theme: .daylight, snapshot: true).frame(width: 1400, height: 820))
        r.scale = 2
        let img = try XCTUnwrap(r.cgImage)
        let rep = NSBitmapImageRep(cgImage: img)
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: WorkbenchSnapshotTests.out.appendingPathComponent("workbench-problems.png"))
        XCTAssertEqual(img.width, 2800)
    }
}

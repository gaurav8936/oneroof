import XCTest
import SwiftUI
import AppKit
@testable import OneRoofWorkbench
@testable import OneRoofCore

/// LAB-2526 · V2 F8 · New system in the workbench: the model redraws the graph as answers change, selects a block to
/// read why it is there, and hands Create project to the host; snapshots of the questions and the drawn graph (screen
/// 00-4's answers, a selected block's reason, and the empty start), light and dark, in
/// `app/build/test-artifacts/new-system/` (gitignored).
@MainActor
final class NewSystemViewTests: XCTestCase {
    static var out: URL {
        let u = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("build/test-artifacts/new-system")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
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

    func page(_ model: NewSystemModel, _ theme: ThemeName) -> some View {
        let t = theme.tokens
        return NewSystemPage(model: model, interactive: false, trailing: AnyView(HStack(spacing: 14) {
            Text("DESIGNING  New project ▾").wbFont(12, .semibold).foregroundStyle(t.text.color)
            Text("RUNNING ON ● Emulator · 127.0.0.1:8115 ▾").wbFont(12, .semibold).foregroundStyle(t.text.color)
        }))
        .environment(\.wbTheme, t)
        .environment(\.colorScheme, t.isDark ? .dark : .light)
    }

    let size = CGSize(width: 1500, height: 1040)

    /// Screen 00-4's answers: answer 6 is empty.
    var screenAnswers: SixAnswers { var a = SixAnswers.example; a.knows = ""; return a }

    // MARK: Model

    func testTypingRedrawsTheGraphAndKeepsAReasonOnEveryBlock() {
        let m = NewSystemModel()
        XCTAssertFalse(m.canCreate, "a name is needed")
        XCTAssertEqual(m.plan.ghosts.count, 6)
        m.answers.name = "Rule desk"
        m.binding(2).wrappedValue = "Does it matter to us"
        XCTAssertEqual(m.plan.primary, .ruleChange)
        XCTAssertNotNil(m.plan.block("matter"))
        m.binding(5).wrappedValue = "Legal advice sent without a lawyer"
        XCTAssertNotNil(m.plan.blocks.first { $0.id.hasPrefix("lock_legal") })
        XCTAssertTrue(m.canCreate)
        XCTAssertTrue(m.plan.blocks.allSatisfy { !$0.why.isEmpty })
    }

    func testSelectingABlockShowsWhyAndAnsweringAwayDropsTheSelection() {
        let m = NewSystemModel(answers: .example)
        m.select("matter")
        XCTAssertEqual(m.selectedBlock?.agentType, "matcher")
        XCTAssertTrue(m.selectedBlock!.why.contains("small trained model"))
        m.select("matter")
        XCTAssertNil(m.selected, "a second click deselects")
        m.select("say_why")
        m.answers.decide = "Extract the fields from each invoice"
        XCTAssertNil(m.selected, "the block left the graph")
        XCTAssertEqual(m.plan.primary, .documents)
    }

    func testCreateProjectAndStartFromTheReferenceGoToTheHost() {
        let m = NewSystemModel(answers: .example)
        var made: SixAnswers?, ref = false
        m.create = { made = $0 }
        m.startFromReference = { ref = true }
        m.create(m.answers)
        m.startFromReference()
        XCTAssertEqual(made, .example)
        XCTAssertTrue(ref)
    }

    func testTheDraftLaysOutEveryBlockWithoutOverlaps() {
        var many = SixAnswers.example
        many.never = "move money · legal advice without a lawyer · approve a vendor · restricted data to a hosted model"
        for a in [SixAnswers.example, screenAnswers, SixAnswers(name: "Bare"), many] {
            let p = NewSystemPlan(a)
            let rects = p.blocks.map(NewSystemDraft.rect)
            for i in rects.indices { for j in rects.indices where j > i { XCTAssertFalse(rects[i].intersects(rects[j]), "\(p.blocks[i].id) overlaps \(p.blocks[j].id)") } }
            let s = NewSystemDraft.size(p)
            XCTAssertTrue(rects.allSatisfy { $0.maxX <= s.width && $0.maxY <= s.height })
        }
    }

    // MARK: Snapshots

    func testSnapshotsOfTheQuestionsAndTheDrawnGraph() throws {
        for (theme, suffix) in [(ThemeName.daylight, "light"), (.midnight, "dark")] {
            try render(page(NewSystemModel(answers: screenAnswers), theme), size, "f8-new-system-screen-\(suffix)")
            let why = NewSystemModel(answers: .example)
            why.select("matter")
            try render(page(why, theme), size, "f8-new-system-why-\(suffix)")
            try render(page(NewSystemModel(answers: SixAnswers(name: "")), theme), size, "f8-new-system-empty-\(suffix)")
            let docs = NewSystemModel(answers: SixAnswers(name: "Vendor desk", comesIn: "Vendor invoices and SOC 2 reports, uploaded or by email",
                                                          decide: "Extract the fields and check each against our floors",
                                                          signsOff: "AP lead and the Controller, before payment", written: "A record in the ERP",
                                                          never: "Change bank details from an email; customer data to a hosted model",
                                                          knows: "25 invoices we already checked by hand"))
            try render(page(docs, theme), size, "f8-new-system-documents-\(suffix)")
        }
        for name in ["screen", "why", "empty", "documents"] {
            for s in ["light", "dark"] { XCTAssertTrue(FileManager.default.fileExists(atPath: Self.out.appendingPathComponent("f8-new-system-\(name)-\(s).png").path)) }
        }
    }
}

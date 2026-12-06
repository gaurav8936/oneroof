import XCTest
import SwiftUI
@testable import OneRoofWorkbench
@testable import OneRoofCore

/// LAB-2753 · the Cast page's Import from Intake approvals: the limits listed, a field picked, two rules on top (one
/// undo step), and the palette section renders.
@MainActor
final class CastImportViewTests: XCTestCase {
    func testImportFromIntakeApprovalsOnTheCastPage() throws {
        let p = try SystemProject.load(AcmeFacts.t5Reference)
        let m = CastPageModel(project: p, run: nil)
        XCTAssertEqual(m.approvalLimits.compactMap(\.who), ["rev-acme-ap", "rev-acme-ciso", "rev-acme-procurement"])
        let ap = try XCTUnwrap(m.approvalLimits.first { $0.who == "rev-acme-ap" })
        XCTAssertFalse(m.limitFields(ap).isEmpty, "the gate's fields are offered")
        let before = try XCTUnwrap(m.doc.person("rev-acme-ap")).rules
        m.importApproval(ap, field: "record.fields.total")
        let rules = try XCTUnwrap(m.doc.person("rev-acme-ap")).rules
        XCTAssertEqual(rules.prefix(2).map(\.answer), ["approve", "escalate"])
        XCTAssertEqual(m.selected, "rev-acme-ap")
        XCTAssertTrue(m.message?.contains("approval limit imported") == true, m.message ?? "")
        m.undo()
        XCTAssertEqual(m.doc.person("rev-acme-ap")?.rules, before)
        let r = ImageRenderer(content: CastPage(model: m, snapshot: true).frame(width: 1440, height: 1000).environment(\.wbTheme, ThemeName.daylight.tokens))
        XCTAssertNotNil(r.cgImage)
    }
}

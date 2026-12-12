import XCTest
@testable import OneRoofCore

/// LAB-3097…3101 · the resizable side columns: a drag on the edge changes the width within its limits, from either side.
final class PaneWidthTests: XCTestCase {
    func testSavedWidthIsUsedInsideItsLimits() {
        let p = PaneWidth.buildPalette
        XCTAssertEqual(p.width(saved: nil), 232)
        XCTAssertEqual(p.width(saved: 300), 300)
        XCTAssertEqual(p.width(saved: 10), p.min)
        XCTAssertEqual(p.width(saved: 5000), p.max)
        XCTAssertEqual(p.width(saved: .nan), 232)
        XCTAssertEqual(p.width(saved: -50), p.min)
    }

    func testDraggingTheTrailingEdgeRightWidensALeftColumn() {
        let p = PaneWidth.toolsList
        XCTAssertEqual(p.dragged(from: 340, delta: 100, trailing: true), 440)
        XCTAssertEqual(p.dragged(from: 340, delta: -100, trailing: true), 240)
        XCTAssertEqual(p.dragged(from: 340, delta: -400, trailing: true), p.min)
    }

    func testDraggingTheLeadingEdgeLeftWidensARightColumn() {
        let p = PaneWidth.buildInspector
        XCTAssertEqual(p.dragged(from: 300, delta: -100, trailing: false), 400)
        XCTAssertEqual(p.dragged(from: 300, delta: 100, trailing: false), p.min)
    }

    func testKeyboardStepsAndUniqueKeys() {
        XCTAssertEqual(PaneWidth.inboxList.stepped(from: 440, up: true), 460)
        XCTAssertEqual(PaneWidth.inboxList.stepped(from: 440, up: false), 420)
        let keys = PaneWidth.all.map(\.storeKey)
        XCTAssertEqual(Set(keys).count, keys.count)
        for p in PaneWidth.all { XCTAssertTrue(p.min <= p.preferred && p.preferred <= p.max, p.key) }
    }
}

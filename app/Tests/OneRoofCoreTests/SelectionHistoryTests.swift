import XCTest
@testable import OneRoofCore

/// LAB-2927 · Back / Forward through looked-at sessions.
final class SelectionHistoryTests: XCTestCase {
    func testBackForwardLikeABrowser() {
        var h = SelectionHistory()
        for id in ["a", "b", "b", "c"] { h.push(id) }
        XCTAssertEqual(h.items, ["a", "b", "c"], "the same session twice in a row is one step")
        XCTAssertEqual(h.back(), "b")
        XCTAssertEqual(h.back(), "a")
        XCTAssertNil(h.back())
        XCTAssertEqual(h.forward(), "b")
        h.push("d")
        XCTAssertEqual(h.items, ["a", "b", "d"], "a new selection drops what was ahead")
        XCTAssertFalse(h.canGoForward)
    }

    func testClosedSessionsAreSkippedAndTheListIsBounded() {
        var h = SelectionHistory()
        for id in ["a", "gone", "c"] { h.push(id) }
        XCTAssertEqual(h.back { $0 != "gone" }, "a")
        for n in 0..<80 { h.push("s\(n)") }
        XCTAssertEqual(h.items.count, SelectionHistory.limit)
        XCTAssertEqual(h.items.last, "s79")
    }
}

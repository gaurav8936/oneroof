import XCTest
@testable import OneRoofCore

/// LAB-2018 · Needs you: selecting a row (a Decided ask too) scrolls the list to it; the list column starts at the top.
final class NeedsYouScrollTests: XCTestCase {
    private func decided(_ at: Date) -> Decision {
        Decision(sessionId: "s", agent: .claude, kind: .runCommand, command: "ls", why: "w", touches: "t", risk: .low, ifNo: "n",
                 pattern: "ls", repo: "r", askedAt: at.addingTimeInterval(-5), answeredAt: at, answer: .allowOnce)
    }

    func test_LAB2018_selectingADecidedAskScrollsToItsRow() {
        let done = (0..<12).map { decided(Date().addingTimeInterval(-Double($0) * 60)) }
        let rows = ScrollFeed.listRowIds(open: ["a", "plan-p"], decided: done)
        XCTAssertEqual(rows.count, 14)
        let last = done[11].id.uuidString
        XCTAssertEqual(ScrollFeed.scrollTarget(selected: last, rows: rows), last, "a Decided row far below the fold is scrolled to")
        XCTAssertEqual(ScrollFeed.scrollTarget(selected: "plan-p", rows: rows), "plan-p")
    }

    func test_LAB2018_noScrollForNothingOrAGoneRow() {
        let rows = ScrollFeed.listRowIds(open: ["a"], decided: [])
        XCTAssertNil(ScrollFeed.scrollTarget(selected: nil, rows: rows))
        XCTAssertNil(ScrollFeed.scrollTarget(selected: UUID().uuidString, rows: rows), "a row that left the list is not scrolled to")
    }
}

import XCTest
@testable import OneRoofCore

/// LAB-3103 · the Experiments frontier's model names never sit on each other (2.2.2 drew "mistral-small…" over
/// "gemini-2.5-flash-lite" when two models cost about the same and passed about as often).
final class ChartLabelsTests: XCTestCase {
    func boxes(_ pts: [(x: Double, y: Double, width: Double, height: Double)]) -> [ChartLabels.Box] {
        zip(ChartLabels.place(pts), pts).map { ChartLabels.Box(x: $0.0.x, y: $0.0.y, width: $0.1.width, height: $0.1.height) }
    }

    func testCloseNeighboursDoNotOverlap() {
        // The 2.2.2 case: three models within a few points of each other.
        let pts: [(x: Double, y: Double, width: Double, height: Double)] = [
            (x: 300, y: 140, width: 190, height: 13), (x: 318, y: 138, width: 170, height: 13), (x: 210, y: 160, width: 150, height: 13)]
        let b = boxes(pts)
        for i in b.indices { for j in b.indices where i < j { XCTAssertFalse(b[i].crosses(b[j]), "\(i) and \(j) overlap") } }
    }

    func testALoneLabelSitsJustAboveItsPoint() {
        let p = ChartLabels.place([(x: 100, y: 100, width: 80, height: 13)])
        XCTAssertEqual(p[0].x, 106); XCTAssertEqual(p[0].y, 100 - 13 - 3)
    }

    func testLabelsStayInsideTheRightEdge() {
        let p = ChartLabels.place([(x: 590, y: 100, width: 80, height: 13)], maxX: 600)
        XCTAssertLessThanOrEqual(p[0].x + 80, 600)
    }
}

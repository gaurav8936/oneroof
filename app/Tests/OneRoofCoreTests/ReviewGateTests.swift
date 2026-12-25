import XCTest
@testable import OneRoofCore

/// ONR-152: a lead the owner is watching (Idle, not Ready) still gets its review; a busy or blocked one does not.
final class ReviewGateTests: XCTestCase {
    func test_ONR152_readyAndIdleAreAtRest_workingAndNeedsYouAreNot() {
        XCTAssertTrue(ReviewGate.atRest(.done))
        XCTAssertTrue(ReviewGate.atRest(.idle), "looking at a finished lead turns Ready into Idle; the review must still start")
        for s: SessionStatus in [.running, .needsYou, .exited, .planned, .next, .doNotUse] { XCTAssertFalse(ReviewGate.atRest(s), "\(s)") }
    }

    func test_ONR152_theOrchestratorUsesTheGateForTheLeadAndTheReviewer() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/OneRoof/AppModel+ReviewOrchestrator.swift").path
        let src = try String(contentsOfFile: file, encoding: .utf8)
        XCTAssertFalse(src.contains("item.status == .done,"), "the lead's round must not wait for Ready only")
        XCTAssertFalse(src.contains("rev?.status == .done"), "a reviewer must not count as finished at Ready only")
        XCTAssertGreaterThanOrEqual(src.components(separatedBy: "ReviewGate.atRest(").count - 1, 2)
    }
}

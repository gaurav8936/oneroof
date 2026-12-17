import XCTest
@testable import OneRoofCore

/// ONR-80 (review R1 #3) · overlapping Resumes keep their own answers.
final class CatalogResumeTrackerTests: XCTestCase {
    private func started() -> CatalogResumeTracker {
        var t = CatalogResumeTracker()
        t.begin("A", waits: true); t.endCall()
        t.begin("B", waits: true); t.endCall()
        return t
    }

    func test_failA_thenSucceedB() {
        var t = started()
        t.finished("A", error: "Launch failed: x"); t.error("Launch failed: x")
        t.finished("B", error: nil)
        XCTAssertEqual(t.notes["A"], .failed("Launch failed: x"), "A shows its own failure at once")
        XCTAssertNil(t.notes["B"], "B opened: no note")
        t.error("something unrelated")
        XCTAssertEqual(t.notes["A"], .failed("Launch failed: x")); XCTAssertNil(t.notes["B"])
        XCTAssertTrue(t.pending.isEmpty)
    }

    func test_succeedB_thenFailA() {
        var t = started()
        t.finished("B", error: nil)
        t.finished("A", error: "Resume failed: y"); t.error("Resume failed: y")
        XCTAssertEqual(t.notes["A"], .failed("Resume failed: y")); XCTAssertNil(t.notes["B"])
        t.error("later"); t.finished("B", error: "stale")
        XCTAssertNil(t.notes["B"], "a row no longer waiting is untouched")
    }

    func test_synchronousRefusalLandsOnTheRowBeingResumed() {
        var t = CatalogResumeTracker()
        t.begin("A", waits: true); t.endCall()
        t.begin("B", waits: true); t.error("B can't start"); t.endCall()
        XCTAssertEqual(t.notes["B"], .failed("B can't start"))
        if case .starting? = t.notes["A"] {} else { XCTFail("A still waits for its own answer") }
        t.begin("C", waits: false); t.endCall()
        XCTAssertNil(t.notes["C"], "Open only brings a running row forward")
    }
}

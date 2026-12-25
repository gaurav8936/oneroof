import XCTest
@testable import OneRoofCore

/// ONR-129 (2026-12-17): two sessions shared the project tag, so one session's review claimed the other's commits.
/// A commit carrying `One-Roof-Thread` belongs to that session only; one without keeps the key rule.
final class CommitThreadTests: XCTestCase {
    let mine = ReviewDiff.threadKey(session: "AAAA-1")   // thread aaaa-1
    let log = ["a1 ONR-130 · [onr-bugs-and-asks] mine\taaaa-1",
               "b2 ONR-141 · [onr-bugs-and-asks] another session's\tbbbb-2",
               "c3 ONR-100 · [onr-bugs-and-asks] no trailer (made outside One Roof)\t",
               "d4 unrelated subject"]

    func test_ONR129_trailerDecidesWhenPresent_keyRuleOtherwise() {
        let own = ReviewDiff.ownCommits(log, keys: ["[onr-bugs-and-asks]", mine])
        XCTAssertEqual(own, ["a1 ONR-130 · [onr-bugs-and-asks] mine", "c3 ONR-100 · [onr-bugs-and-asks] no trailer (made outside One Roof)"])
        XCTAssertFalse(own.contains { $0.hasPrefix("b2") }, "another session's commit is never mine, whatever its tag")
    }

    func test_ONR129_aKeylessSessionStillFindsItsOwnTrailerCommits() {
        XCTAssertEqual(ReviewDiff.ownCommits(log, keys: [mine]), ["a1 ONR-130 · [onr-bugs-and-asks] mine"])
        XCTAssertEqual(ReviewDiff.deliverableCommits(log, keys: [mine]).map { String($0.prefix(2)) }, ["a1", "c3", "d4"],
                       "no keys: every commit except another session's")
    }

    func test_ONR129_oldLogsWithoutTabsBehaveAsBefore() {
        XCTAssertEqual(ReviewDiff.ownCommits(["e5 ONR-5 · fix"], keys: ["ONR-5"]), ["e5 ONR-5 · fix"])
        XCTAssertTrue(ReviewDiff.ownCommits(["e5 ONR-5 · fix"], keys: []).isEmpty)
        XCTAssertTrue(ReviewDiff.logFormat.contains("trailers:key=One-Roof-Thread"))
    }
}

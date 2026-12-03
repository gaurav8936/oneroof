import XCTest
@testable import OneRoofCore

/// LAB-2364: a project attached to several teams shows under each of them in New session.
final class LinearMultiTeamProjectTests: XCTestCase {
    func testHomeTeamIsTheCodePrefixWhenAttached() {
        XCTAssertEqual(LinearWorkstream.homeTeam(name: "CMN-FOCUS-20261207 · Focus", teams: ["ZIB", "LAB", "CMN"]), "CMN")
    }

    func testHomeTeamFallsBackToTheFirstTeam() {
        XCTAssertEqual(LinearWorkstream.homeTeam(name: "HERMES, OPENCLAW, MUSE etc?", teams: ["LAB"]), "LAB")
        XCTAssertEqual(LinearWorkstream.homeTeam(name: "AGM-AGENCIUM-v1 · Observability", teams: ["ZIB"]), "ZIB")
        XCTAssertEqual(LinearWorkstream.homeTeam(name: "X", teams: []), "")
    }

    func testCrossTeamProjectIsInEveryAttachedTeam() {
        let p = LinearWorkstream(id: "p", name: "CMN-FOCUS-20261207 · Focus", state: "started", url: "", team: "CMN",
                                 milestones: [], teams: ["ZIB", "LAB", "CMN"])
        XCTAssertTrue(p.inTeam("CMN")); XCTAssertTrue(p.inTeam("LAB")); XCTAssertTrue(p.inTeam("ZIB"))
        XCTAssertFalse(p.inTeam("GBL"))
    }

    func testSingleTeamProjectKeepsItsTeam() {
        let p = LinearWorkstream(id: "p", name: "ZIB-ADMIN-HEALTH · Admin", state: "backlog", url: "", team: "ZIB", milestones: [])
        XCTAssertEqual(p.teams, ["ZIB"]); XCTAssertTrue(p.inTeam("ZIB")); XCTAssertFalse(p.inTeam("CMN"))
    }
}

import XCTest
@testable import OneRoofCore

/// LAB-3017 · the rail's agent consumption card: which seats the compact card lists, its "+N", its red dot and what
/// VoiceOver reads.
final class RailConsumptionTests: XCTestCase {
    private let seats: [RailConsumption.Seat] = [
        .init("C1", 27), .init("C2", 14), .init("CX", 65), .init("GM", nil), .init("KM", nil), .init("AG", 6), .init("OC", nil), .init("GS", nil),
    ]

    func testMostUsedFirstAndSeatsWithoutAReadingLast() {
        XCTAssertEqual(RailConsumption.ranked(seats).map(\.label), ["CX", "C1", "C2", "AG", "GM", "KM", "OC", "GS"])
        XCTAssertEqual(RailConsumption.ranked([.init("C1", 10), .init("C2", 10)]).map(\.label), ["C1", "C2"], "ties keep their order")
    }

    func testCompactCardListsTheTopSeatsAndCountsTheRest() {
        let three = RailConsumption.compact(seats, limit: 3)
        XCTAssertEqual(three.shown.map(\.label), ["CX", "C1", "C2"]); XCTAssertEqual(three.more, 5)
        let two = RailConsumption.compact(seats, limit: 2)
        XCTAssertEqual(two.shown.map(\.label), ["CX", "C1"]); XCTAssertEqual(two.more, 6)
        let few = RailConsumption.compact([.init("C1", 3)], limit: 3)
        XCTAssertEqual(few.shown.count, 1); XCTAssertEqual(few.more, 0, "no +0 chip")
        XCTAssertEqual(RailConsumption.compact([], limit: 3).more, 0)
    }

    func testShortRailListsTwoSeats() {
        XCTAssertEqual(RailConsumption.compactLimit(railHeight: 560), 2)
        XCTAssertEqual(RailConsumption.compactLimit(railHeight: 900), 3)
    }

    func testRedDotFollowsTheWarnLevel() {
        XCTAssertFalse(RailConsumption.warns(seats), "65 % is under the 75 % warn level")
        XCTAssertTrue(RailConsumption.warns(seats + [.init("X2", 75)]))
        XCTAssertFalse(RailConsumption.warns([.init("C1", nil)]))
        XCTAssertEqual(SeatLevel.warn, 75); XCTAssertEqual(SeatLevel.bad, 90)
    }

    func testSpokenLabel() {
        XCTAssertEqual(RailConsumption.spoken([.init("C1", 27), .init("CX", 65.4), .init("GM", nil)]),
                       "Agent consumption, CX 65%, C1 27%, GM quota unavailable")
        XCTAssertTrue(RailConsumption.spoken([.init("C1", 91)]).hasSuffix("a seat is near its limit"))
        XCTAssertEqual(RailConsumption.spoken([]), "Agent consumption, no seats set up")
    }

    func testBarFractionIsClamped() {
        XCTAssertEqual(RailConsumption.fraction(nil), 0); XCTAssertEqual(RailConsumption.fraction(140), 1); XCTAssertEqual(RailConsumption.fraction(27), 0.27, accuracy: 1e-9)
    }
}

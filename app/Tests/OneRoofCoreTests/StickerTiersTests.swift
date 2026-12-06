import XCTest
@testable import OneRoofCore

/// LAB-2490 (Parked, tiers inside Active) and LAB-2491 (bold sticker colours).
final class StickerTiersTests: XCTestCase {
    private func item(_ name: String, _ tags: [String], status: SessionStatus = .idle, parent: String? = nil) -> BoardItem {
        var s = Session(name: name, repoPath: "/p")
        s.tags = tags
        s.parentSessionId = parent
        return BoardItem(id: name, session: s, status: status, adopted: false)
    }

    func testParkedIsABuiltInStickerYouCanPick() {
        let p = Sticker.resolve("Parked")
        XCTAssertTrue(p.builtIn)
        XCTAssertEqual(p.id, "parked")
        XCTAssertTrue(Sticker.pickable(for: []).contains { $0.id == "parked" })
        XCTAssertFalse(p.meaning.isEmpty)
    }

    func testTierFromStickers() {
        XCTAssertEqual(Board.activeTier(tags: []), .now)
        XCTAssertEqual(Board.activeTier(tags: ["WIP", "Blocked"]), .now)
        XCTAssertEqual(Board.activeTier(tags: ["parked"]), .parked)
        XCTAssertEqual(Board.activeTier(tags: ["Shipped"]), .shipped)
        XCTAssertEqual(Board.activeTier(tags: ["shipped", "parked"]), .parked, "parked work is not done")
    }

    func testActiveIsOrderedNowThenParkedThenShipped() {
        let items = [item("a-shipped", ["shipped"]), item("b-parked", ["parked"]), item("c", []), item("d-wip", ["wip"]),
                     item("e-blocked", ["blocked"]), item("f-parked", ["parked"], status: .running)]
        let active = Board.group(items, by: .status).first { $0.title == "Active" }!
        XCTAssertEqual(active.items.map(\.id), ["d-wip", "c", "e-blocked", "b-parked", "f-parked", "a-shipped"])
    }

    func testOtherGroupingsKeepTheirOrder() {
        let items = [item("b", ["parked"]), item("a", [])]
        let byRepo = Board.group(items, by: .repo).first!
        XCTAssertEqual(byRepo.items.map(\.id), ["a", "b"])
    }

    func testRunTerminalTakesItsParentsTier() {
        let parent = item("p", ["parked"]), run = item("p-run", [], parent: "p")
        let tiers = Board.activeTiers([parent, run])
        XCTAssertEqual(tiers["p-run"], .parked)
    }

    func testBoldColoursAreReadable() {
        for p in Pastel.all {
            XCTAssertGreaterThanOrEqual(RGB.contrast(p.boldInk, p.bold), 3.0, "\(p.name) chip text must stand out (bold text, AA large)")
            XCTAssertNotEqual(p.bold, p.lightFill)
        }
    }
}

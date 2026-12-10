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

    // LAB-2895: Priority sorts Active: Important → Next → WIP → the rest → Low.
    func test_LAB2895_priorityOrdersNow() {
        let ranks = [["important"], ["next"], ["wip"], [], ["low"]].map { Board.nowRank(tags: $0) }
        XCTAssertEqual(ranks, ranks.sorted())
        XCTAssertEqual(Set(ranks).count, 5)
        XCTAssertEqual(Board.activeTier(tags: ["low"]), .now, "Low is still open work, not parked")
    }

    func test_LAB2895_menuGroupsCoverTheSetOnce() {
        let all = Sticker.priorityIds + Sticker.statusIds + Sticker.kindIds
        XCTAssertEqual(Set(all).count, all.count)
        XCTAssertEqual(Sticker.group(all).count, all.count, "every id is a built-in sticker")
        XCTAssertEqual(Sticker.resolve("Low").id, "low")
    }

    func test_LAB2895_reviewAndIdeaNoLongerLookLikeShipped() {
        let bold = { (id: String) in Sticker.resolve(id).pastel.bold }
        XCTAssertNotEqual(Sticker.resolve("review").pastel.name, Sticker.resolve("shipped").pastel.name)
        XCTAssertEqual(Sticker.resolve("review").pastel.name, "butter")
        XCTAssertEqual(Set((Sticker.priorityIds + Sticker.statusIds + Sticker.kindIds).map(bold)).count, 11, "every sticker has its own colour")
        XCTAssertFalse(Sticker.rowColors.contains { $0.name == "slate" })
    }

    /// Owner, 2026-12-09: "you can't have low and important priority and parked at the same time" — one per group.
    func test_LAB2895_onePerGroup() {
        XCTAssertEqual(Sticker.toggled(["important"], "next"), ["next"], "a new priority replaces the old one")
        XCTAssertEqual(Sticker.toggled(["blocked", "low", "bug"], "wip"), ["low", "bug", "wip"], "status replaces status only")
        XCTAssertEqual(Sticker.toggled(["idea", "wip"], "research"), ["wip", "research"], "kind replaces kind only")
        XCTAssertEqual(Sticker.toggled(["next", "wip"], "next"), ["wip"], "clicking the one that is on takes it off")
        XCTAssertEqual(Sticker.toggled(["Low"], "low"), [], "matches the stored spelling")
        XCTAssertEqual(Sticker.toggled(["mine", "theirs"], "ours"), ["mine", "theirs", "ours"], "your own stickers stack")
    }

    /// The 2.1.5 pile-up ("Priority: Important, Low, Parked", "Status: Blocked, Review"): one click cleans the group.
    func test_LAB2895_oneClickCleansAPiledUpGroup() {
        let piled = ["important", "low", "parked", "blocked", "review", "idea", "research"]
        let t = Sticker.toggled(piled, "next")
        XCTAssertEqual(t.filter { Sticker.groupIds(of: Sticker.resolve($0).id) == Sticker.priorityIds }, ["next"])
        XCTAssertEqual(t.filter { Sticker.statusIds.contains($0) }, ["blocked", "review"], "other groups wait for their own click")
        XCTAssertEqual(Sticker.toggled(t, "review").filter { Sticker.statusIds.contains($0) }, ["review"], "clicking one that is on keeps only it")
        XCTAssertEqual(Sticker.toggled(Sticker.toggled(t, "review"), "review").filter { Sticker.statusIds.contains($0) }, [], "then a second click takes it off")
        XCTAssertEqual(Board.nowRank(tags: t), 1, "Next as a sticker sorts second in Now")
    }
}

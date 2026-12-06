import XCTest
@testable import OneRoofCore

/// LAB-2591 · V2 F0 · The snapshot undo service: 100 random edits undo to the start and redo to the end, every step
/// named; an edit that changes nothing or throws registers nothing. (The canvas's own stack is `GraphEditor`, covered
/// by `GraphEditUndoTests`; this is the same pattern for any value.)
final class SnapshotUndoTests: XCTestCase {
    struct Doc: Equatable {
        var title = "r01"
        var probes: [String] = []
        var people: [String: String] = [:]
    }
    struct Refused: Error {}

    func testAHundredRandomEditsUndoToIdentityAndRedoToTheEnd() {
        let u = SnapshotUndo(Doc())
        var rng = CanvasFixtures.Seeded(2591)
        var states = [u.value]
        var names: [String] = []
        var applied = 0
        while applied < 100 {
            let before = u.value
            let name: String
            switch Int.random(in: 0..<5, using: &rng) {
            case 0: name = "Add probe"; u.apply(name) { $0.probes.append(["writes", "asks", "never", "within"].randomElement(using: &rng)!) }
            case 1: name = "Remove probe"; u.apply(name) { if !$0.probes.isEmpty { $0.probes.removeLast() } }
            case 2: name = "Answer"; u.apply(name) { $0.people["p\(Int.random(in: 0..<4, using: &rng))"] = ["approve", "reject"].randomElement(using: &rng)! }
            case 3: name = "Rename"; u.set(name, to: Doc(title: "t\(Int.random(in: 0..<3, using: &rng))", probes: u.value.probes, people: u.value.people))
            default: name = "Move probe"; u.apply(name) { if $0.probes.count > 1 { $0.probes.swapAt(0, $0.probes.count - 1) } }
            }
            if u.value != before { states.append(u.value); names.append(name); applied += 1 }
            XCTAssertEqual(u.depth, applied)
        }
        // Undo walks back through every state, each named as its edit, to the start.
        for i in stride(from: 100, to: 0, by: -1) {
            XCTAssertEqual(u.undoName, names[i - 1])
            u.undo()
            XCTAssertEqual(u.value, states[i - 1], "undo \(101 - i)")
        }
        XCTAssertEqual(u.value, Doc()); XCTAssertFalse(u.canUndo); XCTAssertEqual(u.depth, 0)
        for i in 1...100 {
            XCTAssertEqual(u.redoName, names[i - 1])
            u.redo()
            XCTAssertEqual(u.value, states[i])
        }
        XCTAssertFalse(u.canRedo); XCTAssertEqual(u.depth, 100)
    }

    func testANoOpOrARefusedEditRegistersNothing() {
        let u = SnapshotUndo(Doc())
        var seen = 0
        u.onChange = { _ in seen += 1 }
        u.apply("Nothing") { $0.title = "r01" }
        XCTAssertFalse(u.canUndo)
        XCTAssertThrowsError(try u.apply("Refused") { d -> Void in d.title = "x"; throw Refused() })
        XCTAssertEqual(u.value.title, "r01"); XCTAssertFalse(u.canUndo); XCTAssertEqual(seen, 0)
        u.apply("Add probe writes") { $0.probes.append("writes") }
        XCTAssertEqual(u.undoManager.undoActionName, "Add probe writes")
        XCTAssertEqual(seen, 1)
        u.undo(); XCTAssertEqual(u.redoName, "Add probe writes"); XCTAssertEqual(seen, 2)
        // A new edit after an undo drops the redo, as every editor does.
        u.apply("Add probe asks") { $0.probes.append("asks") }
        XCTAssertFalse(u.canRedo)
        u.reset(to: Doc(title: "saved"))
        XCTAssertFalse(u.canUndo); XCTAssertEqual(u.depth, 0); XCTAssertEqual(u.value.title, "saved")
    }
}

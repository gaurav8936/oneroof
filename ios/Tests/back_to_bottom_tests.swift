// ONR-212 · Back to bottom judged from the agent's screen: bash ios/Tests/run.sh
import Foundation

var failures = 0
func expectTrue(_ v: Bool, _ name: String) { if v { print("ok   \(name)") } else { failures += 1; print("FAIL \(name)") } }

func screen(_ foot: [String], rows: Int = 40) -> [String] { Array(repeating: "", count: rows - foot.count) + foot }

// the line exactly as Claude Code draws it (the owner's screenshot, 2026-12-19), over other text
let shot = screen(["  11 +     Jump to bottom (click) ↓ : Arra", "Update available · run brew upgrade claude-code",
                   "────────", "> ", "────────", "[Claude1] gaurav · Max 20x", "▸▸ auto mode on"])
let m = BackToBottom.marker(in: shot)
expectTrue(m != nil, "finds Claude Code's line at the foot of the screen")
expectTrue(m?.row == 33 && m?.col == 11, "its row and column")
expectTrue(m.map { BackToBottom.hit($0, row: 33, col: $0.center) } == true, "a tap in its middle hits it")
expectTrue(m.map { BackToBottom.hit($0, row: 33, col: $0.col + $0.length) } == true, "one cell of slack at the end")
expectTrue(m.map { !BackToBottom.hit($0, row: 32, col: $0.center) } == true, "the row above is not the line")
expectTrue(m.map { !BackToBottom.hit($0, row: 33, col: 2) } == true, "the start of the row is not the line")
expectTrue(BackToBottom.marker(in: screen(["x Jump to bottom (click) and more"])) != nil, "the (click) form without the arrow")

// not the line
expectTrue(BackToBottom.marker(in: screen(["> ", "status"])) == nil, "no line at the bottom: none")
expectTrue(BackToBottom.marker(in: ["Jump to bottom (click) ↓"] + Array(repeating: "", count: 39)) == nil,
           "high on the screen (quoted in the conversation): not the line")
expectTrue(BackToBottom.marker(in: screen(["the Jump to bottom line does nothing when tapped"])) == nil,
           "a sentence naming it: not the line")
expectTrue(BackToBottom.marker(in: []) == nil, "an empty screen")

// away from the newest line
expectTrue(BackToBottom.away(alternate: true, scrolledBack: 0, marker: m, phoneAway: false),
           "agent shows its line, phone's count is 0 (the 11:55 screenshot): away")
expectTrue(BackToBottom.away(alternate: true, scrolledBack: 3, marker: nil, phoneAway: false),
           "an agent with no such line, phone took it back: away")
expectTrue(!BackToBottom.away(alternate: true, scrolledBack: 0, marker: nil, phoneAway: true), "full screen at its end: not away")
expectTrue(BackToBottom.away(alternate: false, scrolledBack: 0, marker: nil, phoneAway: true), "a shell scrolled back: away")

// the step count follows the agent
expectTrue(BackToBottom.stepsAfter(markerWas: true, markerIs: false, scrolledBack: 7) == 0, "line gone: count reset")
expectTrue(BackToBottom.stepsAfter(markerWas: true, markerIs: true, scrolledBack: 7) == 7, "line still there: count kept")
expectTrue(BackToBottom.stepsAfter(markerWas: false, markerIs: false, scrolledBack: 2) == 2, "never shown: count kept")

// Review R1 #2: the phrase named to the left of the real line on the same row
let two = BackToBottom.marker(in: screen(["// Jump to bottom   Jump to bottom (click) ↓ x"]))
expectTrue(two?.col == 20, "a mention left of the real line on its row: the real line's column (got \(two?.col ?? -1))")

// Review R1 #3: one Character per terminal column, wide characters keep their second cell
let cells: [Character?] = ["✅", "\u{0}", " ", "J", "u", "m", "p", nil, "x"]
let rowText = BackToBottom.row(cells: cells)
expectTrue(rowText.count == cells.count, "row keeps one character per column (\(rowText.count) of \(cells.count))")
let wide = BackToBottom.marker(in: screen([BackToBottom.row(cells: ["⚠", "\u{0}", " "] + Array("Jump to bottom (click) ↓").map { Optional($0) })]))
expectTrue(wide?.col == 3, "after a wide character the column is the terminal's (got \(wide?.col ?? -1))")

// Review R1 #1: queued downward steps stop when the line goes
expectTrue(BackToBottom.pendingAfter(markerWas: true, markerIs: false, pending: -380) == 0, "line gone: queued Down steps stop")
expectTrue(BackToBottom.pendingAfter(markerWas: true, markerIs: true, pending: -380) == -380, "line still there: keep going")
expectTrue(BackToBottom.pendingAfter(markerWas: true, markerIs: false, pending: 5) == 5, "an upward scroll in progress is the person's: kept")
expectTrue(BackToBottom.pendingAfter(markerWas: false, markerIs: false, pending: -3) == -3, "never shown: untouched")

print(failures == 0 ? "back to bottom: all passed" : "back to bottom: \(failures) FAILED")
exit(failures == 0 ? 0 : 1)

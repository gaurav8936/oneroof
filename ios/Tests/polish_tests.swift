import Foundation
// LAB-2782 / LAB-2783 · diff line numbers, the comment prompt, and what read-aloud says.
var failures = 0
func eq<T: Equatable>(_ a: T, _ b: T, _ what: String) { if a == b { print("ok   \(what)") } else { failures += 1; print("FAIL \(what): \(a) != \(b)") } }

let diff = ["--- a/total.ts", "+++ b/total.ts", "@@ -12,4 +12,5 @@ export function total", " const a = 1", "-const taxed = x", "+const discounted = y", "+return z", " }"]
eq(DiffLines.numbers(diff), [nil, nil, nil, 12, nil, 13, 14, 15], "new-file line numbers across a hunk")
eq(DiffLines.numbers(["@@ -1 +40,2 @@", "+a", "@@ -90,1 +100,1 @@", " b"]), [nil, 40, nil, 100], "two hunks restart the count")
eq(DiffLines.prompt(path: "src/total.ts", line: 13, code: "  const discounted = y", note: "round to cents"),
   "In src/total.ts:13 (`const discounted = y`): round to cents", "comment prompt names file:line and the code")
eq(DiffLines.prompt(path: "a.ts", line: nil, code: "x", note: "n"), "In a.ts (`x`): n", "no line number: path only")
eq(SpeakText.clean("Done.\n```ts\nlet a = 1\n```\nAll **tests** pass in `total.ts`."), "Done.\n(code block)\nAll tests pass in total.ts.", "code fences skipped, marks dropped")
// LAB-2841 · the session's size fitted to the phone (cells ~0.6 of the text size, snapped to 1/3 pt like a 3x screen)
let cw: (Double) -> Double = { ($0 * 0.6 * 3).rounded() / 3 }
eq(TerminalFit.font(cols: 40, width: 390, maxFont: 13, cellWidth: cw), 13, "a narrow session keeps the owner's text size")
let f100 = TerminalFit.font(cols: 100, width: 390, maxFont: 13, cellWidth: cw)
eq(100 * cw(f100) <= 390 && 100 * cw(f100 + 0.25) > 390, true, "100 columns: the largest text that fits the width (\(f100) pt)")
eq(TerminalFit.font(cols: 200, width: 390, maxFont: 13, cellWidth: cw), 6, "200 columns: 6 pt floor (then it pans sideways)")
eq(TerminalFit.font(cols: 0, width: 390, maxFont: 13, cellWidth: cw), 13, "no size: the owner's text size")
let nat = TerminalFit.natural(width: 390, height: 600, cellW: 7.8, cellH: 15.6)
eq([nat.cols, nat.rows], [50, 38], "the phone's own size at its text size")
let fr = TerminalFit.frame(cols: 100, rows: 30, cellW: 3.67, cellH: 7.2)
eq([Int(fr.width / 3.67), Int(fr.height / 7.2)], [100, 30], "the view's frame gives exactly the session's cells")
let sz = TerminalFit.size(["type": "size", "cols": 120, "rows": 40, "yours": true])
eq([sz?.cols ?? 0, sz?.rows ?? 0], [120, 40], "a size message")
eq(sz?.yours ?? false, true, "whose size it is")
eq(TerminalFit.size(["type": "size", "cols": 0, "rows": 40]) == nil, true, "a bad size is ignored")
eq(TerminalFit.size(["type": "welcome"]) == nil, true, "other messages are not sizes")
print(failures == 0 ? "ALL PASS" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)

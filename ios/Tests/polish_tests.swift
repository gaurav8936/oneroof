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
print(failures == 0 ? "ALL PASS" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)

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

// ONR-216 · TerminalSizeTake: take on open and on reconnect, stay passive on Mac keypress, recover on phone scroll
do {
    var st = TerminalSizeTake()
    st.connectionOpened()
    // Layout before welcome must not send take or burn the per-connection budget
    eq(st.shouldTakeOnLayout(started: true, hasSocket: true, fittedFont: 6, userFont: 13), false, "no take before welcome")
    eq(st.tookOnConnection, false, "pre-welcome layout does not burn take budget")
    st.markReady()
    st.sizeUpdated(yours: false)
    // Layout without a socket must not burn take budget either
    eq(st.shouldTakeOnLayout(started: true, hasSocket: false, fittedFont: 6, userFont: 13), false, "no take when socket is nil")
    eq(st.tookOnConnection, false, "nil-socket layout does not burn take budget")
    // Live + wide: takes once
    eq(st.shouldTakeOnLayout(started: true, hasSocket: true, fittedFont: 6, userFont: 13), true, "takes wide session on open")
    eq(st.everTook, true, "records everTook")
    eq(st.shouldTakeOnLayout(started: true, hasSocket: true, fittedFont: 6, userFont: 13), false, "does not double-take on same connection")
    st.sizeUpdated(yours: true)
    eq(st.holdsSize, true, "holdsSize true after server confirms yours")

    // Mac keypress takes size back while connected: stays passive while idle (SimBattery step E)
    st.sizeUpdated(yours: false)
    eq(st.holdsSize, false, "holdsSize false after Mac takes size back")
    eq(st.shouldTakeOnLayout(started: true, hasSocket: true, fittedFont: 6, userFont: 13), false, "does not auto-retake after Mac keypress")

    // Active phone scroll on shrunk screen recovers once
    eq(st.shouldTakeOnScroll(started: true, hasSocket: true, fittedFont: 6, userFont: 13), true, "active phone scroll recovers shrunk view")
    eq(st.shouldTakeOnScroll(started: true, hasSocket: true, fittedFont: 6, userFont: 13), false, "scroll recovery does not spam before confirmation")
    st.sizeUpdated(yours: true)
    eq(st.holdsSize, true, "holdsSize restored after scroll recovery")

    // Disconnect and reconnect (ONR-216 root cause): layout during disconnect does not burn budget;
    // reconnecting resets budget so wide laptop size is immediately retaken
    st.disconnected()
    eq(st.shouldTakeOnLayout(started: true, hasSocket: false, fittedFont: 6, userFont: 13), false, "no take while disconnected")
    st.connectionOpened()
    st.markReady()
    st.sizeUpdated(yours: false)
    eq(st.shouldTakeOnLayout(started: true, hasSocket: true, fittedFont: 6, userFont: 13), true, "retakes wide session after reconnect")
    st.sizeUpdated(yours: true)
    eq(st.holdsSize, true, "holdsSize restored after reconnect")

    // Narrow session (>= 85% of user font) never takes on open or scroll
    var narrow = TerminalSizeTake()
    narrow.connectionOpened()
    narrow.markReady()
    narrow.sizeUpdated(yours: true)
    narrow.sizeUpdated(yours: false)
    eq(narrow.shouldTakeOnLayout(started: true, hasSocket: true, fittedFont: 12, userFont: 13), false, "narrow session never takes on layout")
    eq(narrow.shouldTakeOnScroll(started: true, hasSocket: true, fittedFont: 12, userFont: 13), false, "narrow session never takes on scroll")

    // Read-only mirror (e.g. tmux, never confirms yours: true): tries once on open, never spams on scroll
    var mirror = TerminalSizeTake()
    mirror.connectionOpened()
    mirror.markReady()
    mirror.sizeUpdated(yours: false)
    eq(mirror.shouldTakeOnLayout(started: true, hasSocket: true, fittedFont: 6, userFont: 13), true, "mirror tries once on open")
    eq(mirror.shouldTakeOnScroll(started: true, hasSocket: true, fittedFont: 6, userFont: 13), false, "mirror that never confirmed ownership does not retake on scroll")
}
print(failures == 0 ? "ALL PASS" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)

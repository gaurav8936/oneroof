# XCUITest waits ~60 s per gesture: SwiftTerm's blinking cursor keeps the app from going idle

**Symptom:** every tap/swipe in the simulator battery took about a minute ("Wait for app to idle" timeouts). The
accessibility readout went missing at random.

**Why:**
- SwiftTerm blinks its cursor with a repeating `UIView.animate`, so the app is never idle.
- A SwiftUI `TimelineView` readout does the same.

**Fix:**
- In UI-test mode (`-OneRoofUITest YES`) the app sets `UIView.setAnimationsEnabled(false)`.
- Test state is written to a file 4x/s (`-OneRoofUITestFile`), not to an accessibility element.

**Related:** iOS app prewarming can hand XCUITest a process started without the launch args. The app writes
`<file>.ready` in test mode, and the test relaunches (up to 4x) until it appears.

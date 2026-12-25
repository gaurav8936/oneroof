# macOS 27.2: the main window's size and position are never saved

**Found:** 2026-12-14 · **Issue:** ONR-50 · **Fix:** `439a0f97`

Symptom: One Roof reopens every window at the first-launch size; `WindowFrameMemoryTests` fails ("AppKit drops a name set before NSWindowController(window:)" no longer true).

Why: on macOS 27.2, `NSWindowController.windowFrameAutosaveName` no longer sets the window's `frameAutosaveName` (macOS 14–26 did), so LAB-1281's controller-only naming saved nothing.

Fix: `MainWindowController` sets the name on the controller, then on the window itself when `window.frameAutosaveName != autosave`. The test now checks the frame ends up named on whatever macOS runs it.

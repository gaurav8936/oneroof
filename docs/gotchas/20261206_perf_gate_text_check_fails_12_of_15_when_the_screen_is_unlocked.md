# Perf gate: text check 'OR4242MK' fails 12 of 15 when the screen is unlocked

**Symptom:** `oneroof-test --suite perf` fails with `gesture text check: text 'OR4242MK' count = 1 (got 0, from surface)` six times, and `perf A/B: not attempted (a failure other than a measured regression)`.

**Cause:** `SelfTestHarness` `textcount` reads the drawn terminal surface when one exists (screen unlocked) and roofd's text only when the screen is locked. The surface read misses the marker in 12 of 15 gestures. Night gates (screen locked) read roofd and pass 9/9, so the miss stayed hidden: 2.0.15 (19:43, unlocked) failed the same way; 2.0.16 (03:38, locked) passed.

**Also:** a failed text check stops the A/B, so budget misses (fling-machine, open-learn) cannot be settled against the previous release.

**What to do:** look at the `from surface` / `from roofd` source before calling it a regression; compare with the last gate run in the same screen state. Fix tracked in LAB-2834. 2.1.0 shipped on the owner's override (2026-12-06).

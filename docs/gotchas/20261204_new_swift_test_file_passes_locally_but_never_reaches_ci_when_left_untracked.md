# A new Swift test file passes locally but never reaches CI when it is left untracked

**Found:** 2026-12-04 (LAB-2490, One Roof 2.0.16) · **Scope:** every SwiftPM package (`app/`)

**Symptom.** `swift test` on this Mac runs the new tests and they pass, the feature commit lands and ships, but the
test file was never `git add`-ed. SwiftPM compiles every `.swift` file in the target folder, tracked or not, so local
runs hide it; CI, the lift branch and the release never see the tests. Here: `StickerTiersTests.swift` (6 tests)
stayed untracked after `ddf30d4` and was only caught by the last-call sweep (committed as `1d45dcd`).

**Check before committing a feature that adds tests:**
```bash
git -C ~/Projects/labs/oneroof status --porcelain app/Tests app/Sources | grep '^??'   # any untracked Swift file?
```
Commit by explicit path (shared branch), and include the new test file in the same commit as the code it tests.

# GLM-5.3 on OpenCode, and reviewers that could not save their verdicts

**Status:** IN QA (ONR-200, ONR-205 in QA; ONR-171 fix committed, dev release pending) · **Date:** 2026-12-19 · **Workstream:** ONR-200 · ONR-171 · ONR-205 (ONR-BUGS-AND-ASKS)

> **One line:** open-weight sessions (GLM-5.3 on OpenCode) died after about seven requests because the kit held a worst-case price per request and never gave it back; that, every limit of One Roof's own, a 32K context and a hidden home folder are fixed and proven live, and the reason Antigravity's reviews always "errored" (an old reviewer whose fence refused its own verdict file, reused forever) is fixed too.

## 1. What the owner saw

- A GLM-5.3 OpenCode session started, ran about a minute, then repeated the same block on every turn.
- Every adversarial review round said "Antigravity: ERROR", and the Antigravity status line said "not-logged-in · Google AI Pro · WRONG ACCOUNT" while the owner was signed in on Google AI Ultra.

## 2. Why, and what changed

| Problem | Cause | Fix | Where |
|---|---|---|---|
| Session dies after ~7 requests | The bridge reserved a worst-case price per request (every byte priced as a token + the full reply cap, ~$0.14) and never released it; real cost was ~$0.02. The $1 session envelope ran out and every later request was refused. | Each answered request is settled to the provider's reported usage, per request id, all-or-nothing per ledger. | kit `caac5abc`, `935a822c`, `3deef11f`, `8813f613` |
| Limits | $1 session / $10 shared ceilings, 80 requests, 12 steps, 1 h session, 180 KB requests, 90 s provider wait, "one error stops the run". | Owner: "the limits are set directly in the Fireworks API key". Profiles are `uncapped: true`: none of these apply; real spend is still recorded. | kit `fe3e8692`, `c6d8b2a1`; oneroof `540d232b`, `c71681a8` |
| Constant summarising | OpenCode was told 32,768 tokens for every model. | The verified window (GLM-5.3 on Fireworks: 1,040K, checked 2026-12-18). | kit `faea2696`; oneroof `57d93da5` |
| Skills see 0 repos | The session's private home had no `Projects`. | A `Projects` link to the real workspace; the where-are-we scan follows it (`find -H`). | kit `faea2696`, `fdc1a7b9` |
| "WRONG ACCOUNT" | The status line read the old Gemini CLI file (empty since 12-14) and had "Google AI Pro" typed in. | Reads Antigravity's own sign-in log line; plan Google AI Ultra; "can't tell" is no longer a warning. | `_common` `3fd52db` (ONR-205) |
| Antigravity review "ERROR" every round | The reviewer was started on dev.23 with `deny write_file(~/Projects)`; Antigravity's deny beats `--add-dir`, so every verdict write was refused. The ONR-171/ONR-199 fixes only built correct fences for NEW reviewers, and the reuse check only recognised the older one-round fence, so this reviewer was reused forever. Its lost verdict held a real bug Codex missed. | A reviewer whose fence blocks its own folders, or whose last round ended without a verdict file, is replaced by a fresh one (reason "the previous reviewer could not write its verdict"). | oneroof ONR-171 commit (this report's change) |

## 3. Proof

- Live, One Roof 2.2.6-dev.23+c71681a8: GLM-5.3 lead ran a 10-step task: 13 requests (old wall: 8), no stop, context 5% of 1,040K, $0.60.
- Live, 2.2.6-dev.24+2b1148c5: 10 requests, no stop, the where-are-we scan inside the session found 41 repos (was 0), $0.51.
- Tests: kit hosted suites 101 pass, each new test fails on the old code; full kit suite failures identical to the pre-change baseline. One Roof: hosted/settings and reviewer test groups pass; the ONR-171 test replays the live reviewer's exact arguments and asserts the old check missed it.
- Review: Codex found 3 real issues over 3 rounds (fixed) then passed; Antigravity's unsaved verdict (read from its screen) found a 4th (fixed in `8813f613`).

## 4. Still open

- Kit fixes `935a822c`, `3deef11f`, `8813f613` are not on the kit's `main` yet (main = `dc0b129c`); ship needs the owner's go, then a dev release.
- oneroof `main` is untouched (918 commits since 2026-10-20) and waits for the next prod release.
- ONR-174: reviews still pull in an unrelated worktree that shares the commit tag.
- ONR-201: `roof session run` gives a hosted lead only 3 s to start.

## Review loop 3, round 3 (Codex) — fixed and shipped (2026-12-19 09:49)

- **Spend above the estimate.** When the provider reported more than a request's reservation, the excess was not
  counted, so capped profiles could go past their limit. The kit now charges the excess to the phase, shared and
  per-task totals (kit `e09d37d9`, on main `f333cdef`). Uncapped profiles, which One Roof writes, are unchanged.
- **Status line.** The Antigravity status line now reads only Antigravity's own sign-in log, so an old Gemini CLI
  login can no longer show a false "WRONG ACCOUNT" (`_common 1540513`).
- **Installed.** One Roof 2.2.6-dev.27+eb224aec carries both the kit fix and the session popover that shows
  provider-reported spend apart from held estimates.

# wt-land `--test` that greps the tail of `swift test` refuses a green run

**Found:** 2026-12-20 (ONR-210 land) · **Applies to:** `wt-land.sh --test` for the One Roof app

**Symptom:** `--test "cd app && swift test 2>&1 | tail -3 | grep -q ' 0 failures'"` failed with "tests failed …
Live is untouched", although the same code passed the full suite (2,936 tests, 0 failures) minutes earlier and
again right after.

**Why (most likely; the failing output was not kept):** the "Executed N tests … 0 failures" summary is not
always in the last three lines of `swift test` output, so the `grep` finds nothing and the check fails.

**Fix:** save the whole log and check it all:

```sh
--test 'cd app && swift test > ../../../scratchpad/t.log 2>&1; L=../../../scratchpad/t.log;
  grep -q "Executed [0-9]* tests, with .*0 failures" $L && ! grep -qE "with [1-9][0-9]* failures|error: " $L'
```

(The worktree's `app/` is three levels below `labs/oneroof`, so `../../../scratchpad` is the repo's scratchpad.)

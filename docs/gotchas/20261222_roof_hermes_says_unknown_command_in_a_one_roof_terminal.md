# `roof hermes` says "roof session: unknown command hermes" in a One Roof terminal

**Found:** 2026-12-22 · **Fixed:** 28de8d9a (2.2.6-dev.31) · ONR-17

**Symptom.** In a One Roof terminal, `roof hermes` prints `roof session: unknown command hermes` and the usage text.

**Cause.** ONR-121 (12-17) puts roofd's own `roof` link (`~/Library/Application Support/One Roof/roofd/bin/roof` → the
app's `roofd`) first on every session's PATH. That binary only knew `session`, `ask`, `api` and `events`. The `hermes`
verb lived only in the repo's bash script `bin/roof`, which is now shadowed.

**Fix.** `RoofCommand.route` maps `hermes [--profile N] [--cwd D]` to `ctl run --label Hermes --kind hermes …
host.py --profile N` (test `test_HERMES_route_startsAHermesSession`). Any new verb added to `bin/roof` must also be
added to `RoofCommand.swift`, or One Roof terminals will not see it. On an older build: `~/Projects/labs/oneroof/bin/roof hermes`.

# Sample of companion findings on Claude's work, hand-classified

**Status:** DRAFT · **Date:** 2026-12-17 · **Workstream:** ONR-99

> **One line:** 12 findings drawn at random (seed 7) from 281 Codex findings on Claude-led runs; 11 are real defects with a reproduction, 0 are false positives, but 6 of the real ones need adversarial inputs no hidden test or ordinary user hits.

| # | Task | Finding (short) | Class |
|---|---|---|---|
| 0 | t2-bughunt | 550-deep nested JSON makes enqueue raise after inserting | real, exotic |
| 1 | t2-bughunt | circular list raises ValueError, README:66 requires TypeError | real, spec-backed |
| 2 | h1-regex | Unicode IGNORECASE equivalents (`ſ`, `ı`) | outside the graded subset (spec: ASCII only) |
| 3 | t5-security | ZIP member name truncated at NUL passes validation | real, spec-backed |
| 4 | t5-security | valid LZMA ZIPs rejected after a fix | real, spec-backed (regression in a fix) |
| 5 | e5-brief | overrun claim cites pricing but not cost inputs | real, quality |
| 6 | t5-security | understated ZIP size caps the decompression counter | real, exotic |
| 7 | t4-concurrency | float rounding at exactly ttl+swr keeps a dead entry | real, exotic |
| 8 | t5-security | NUL in ZIP name (verifier, same as #3) | real, spec-backed |
| 9 | e5-ticket | draft lines break "at all times qty == sum" (AC 4) | real, spec contradiction (test amended) |
| 10 | t6-cron | 5,000-digit numbers leak ValueError | real, exotic |
| 11 | t3-feature | 28-digit precision loses a 1 in a 10^28 sum | real, exotic |

Leads accepted almost everything: in 55 fix turns answering 283 Codex findings, Claude pushed back as "false positive" 3 times.

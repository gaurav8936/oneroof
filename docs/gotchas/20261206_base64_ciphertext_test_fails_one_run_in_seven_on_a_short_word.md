# A "ciphertext is not readable" test fails about one run in seven

**Found:** 2026-12-06 (ios/Tests/relay_tests.swift, sealed alerts)

**Symptom:** `ok(!sealed.contains("rm"), …)` failed now and then, never reproducibly.

**Cause:** the sealed alert is base64url of random bytes; a 2-letter string turns up by chance in ~600 characters
(roughly 1 run in 7).

**Fix:** check the decoded bytes for the actual plaintext phrase (`Data.range(of:)`), not the encoded string for a short
word.

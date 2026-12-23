# A new API key saved in Bitwarden still gets 401 until `secret sync`

**Found:** 2026-12-22 · ONR-17 (Hermes on Claude Haiku)

**Symptom.** The owner saves a new key under the same Bitwarden item name, the script writes it with
`secret file <item> <path>`, and the provider still answers HTTP 401.

**Cause.** When Bitwarden is locked, `_common/scripts/secret` reads the Keychain cache, and that cache still held the
old value (last synced 12-15). Nothing refreshes it when an item changes.

**Fix.** Run `~/Projects/_common/scripts/secret sync` (unlocks Bitwarden, refreshes the cache), then re-run the script
that writes the key. After saving a key, always sync before testing it.

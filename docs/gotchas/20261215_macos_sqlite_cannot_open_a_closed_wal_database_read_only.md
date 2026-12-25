# macOS SQLite can't open a closed WAL database read-only ("unable to open database file")

**Symptom:** the helper failed to read Antigravity conversation DBs (`~/.gemini/antigravity/.../*.db`) with
`unable to open database file`. Pull-to-read showed nothing on the phone.

**Why:** the DBs are WAL mode. After Antigravity closes one, its `-wal`/`-shm` are gone. A `mode=ro` open must create
the `-shm`, and the system/Xcode SQLite refuses that read-only. This surfaced after an Xcode update, because the helper
runs on Xcode's bundled Python 3.9 (ONR-53).

**Fix:** if no `-wal` exists, open `file:<path>?mode=ro&immutable=1` (bridge/roof_bridge.py `_agy_open`).
Test: `bridge/tests/test_agy_gemini.py::test_a_finished_wal_conversation_reads_without_its_shm`.

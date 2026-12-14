# Hermes runs shell commands without a permission request, even with approvals.mode manual

**Status:** ACTIVE · **Date:** 2026-12-13 · **Workstream:** LAB-AGENT-FRAMEWORKS (LAB-3127 → LAB-3145)

> **One line:** over ACP, Hermes asks before file edits but runs `terminal` commands it does not class as dangerous
> (`date`, `curl …`) with no `session/request_permission`, so a host cannot rely on the agent to gate Shell.

- **Symptom:** spike run 6 (the spike data folder (`agent-frameworks/spike/run6-fw-allow.jsonl`, not in git)): `terminal: date` and
  `terminal: curl https://api.open-meteo.com/…` ran, then only `write_file` raised a permission request. The client
  had advertised `terminal: false`; Hermes uses its own terminal tool.
- **Cause:** Hermes' approvals cover edits and a "dangerous command" list; ordinary commands, including network
  calls, pass.
- **Fix (Stage 0):** One Roof gates Shell itself: remove the terminal toolset from the ACP profile
  (`platform_toolsets.acp`), or route every command through the host as a Shell card. Unknown kinds always ask.

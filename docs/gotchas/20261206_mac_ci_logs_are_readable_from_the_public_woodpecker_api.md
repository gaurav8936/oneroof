# Mac CI failure logs: read them from Woodpecker's public API, no token

**Symptom:** a test-mac pipeline fails; the web page shows only "Sign in"; the token file is off-limits to agents.

**Fact:** `oneroof` is a public repo, so Woodpecker serves its pipelines and logs without a token:
- steps: `curl -s https://ci.zibajoon.com/api/repos/6/pipelines/<n>` → `workflows[].children[]` (id, name, state)
- log: `curl -s https://ci.zibajoon.com/api/repos/6/logs/<n>/<step-id>` → JSON lines with base64 `data` (can be null)

**Why it matters:** 2.1.0 lost hours re-running CI after raising a timeout that was not the problem; the log showed the same test failing at 60 s with low load (LAB-2831). Read the log before changing anything.

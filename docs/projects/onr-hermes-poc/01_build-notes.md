# ONR-HERMES-POC · Build notes

**Status:** BUILT (M1, M2, ONR-20; M3 pending the owner's live run) · **Date:** 2026-12-13 · **Workstream:** ONR-HERMES-POC

> **One line:** Hermes runs as a One Roof session kind (`hermes`, badge HM) through a Python ACP host behind a capped
> gateway; every permission is a typed card that roofd queues and the Inbox answers, never by keystrokes; the same
> card queue lets any agent hand the owner a script as a Shell card (`roof ask`), off by default.

## As built

| Piece | Where | Notes |
|---|---|---|
| ACP client | `tools/acp_host/acp.py` | JSON-RPC over stdio; advertises no fs/terminal; refuses every client method; maps each permission to a card kind; picks `allow_once`, never an "always" option; an approver error means deny |
| Capped gateway | `tools/acp_host/gateway.py` | Loopback, throwaway token, real key from the profile's key file; daily cap per profile; model allow-list; own pricing; per-call ledger; probes (`/api/show`) not served and not counted; OpenRouter balance check |
| Clean launch | `tools/acp_host/launch.py` | Allow-listed env; Hermes config rewritten at every start: manual approvals (30 min), no update checks, no lazy installs, no plugins, no tool-search bridge, `platform_toolsets.acp` = profile tools, `disabled_toolsets` = terminal, code_execution, delegation, computer_use, cronjob |
| Host | `tools/acp_host/host.py` | The Hermes session's process: banner, prompts, streaming, `▸` tool lines, cards via `roofd ask`, OSC 7501 Working/Ready, receipts, cost per turn, metrics |
| Card queue | `app/roofd/Sources/roofd/Holder.swift` (`ask`, `askStatus`, `askDone`, `askCancel`), `AskCommand.swift` (`roofd ask`) | A waiting card makes the session `blocked`; `info.asks` lists cards; answers go through roofd; Shell scripts run by the holder after Allow, SHA-256 checked, 30 min timeout, 64 KB output |
| Card rules | `app/Sources/OneRoofCore/Asks.swift` | Kinds, validation (title, secrets, script inside ~/Projects or tmp, ≤ 64 KB, Shell cards switch), `Decision.card` |
| Inbox | `EngineHub.swift`, `Inbox.swift` | A card is a Decision (`card:<seq>:…`); Allow once / Deny only; answered via `RoofdRuntime.askDone`; a card answered on the phone closes on the Mac |
| Phone | `bridge/roof_bridge.py` | `question()` returns the card as a two-choice menu; picking 1/2 calls `askDone` (`by: iphone`) |
| Session kind | `AgentKind.hermes` (`ownsTerminal`) | No screen matching; no permission flags; badge HM |
| Switch | Settings › Permissions › Shell cards (`settings.shellCards`, default off) → `ONEROOF_SHELL_CARDS=1` in sessions started after | Off: `roof ask --script` exits 5 with a plain reason |
| CLI | `bin/roof` `ask`, `hermes`; `roof session run --kind hermes` | |
| Receipts | `~/Library/Application Support/One Roof/receipts/<date>.jsonl` | asked, answered (by), ran (code, ms, sha256), tool_call, permission, model_call |

## Decisions made while building

- **D1 (Shell for Hermes):** terminal toolset removed, not routed. Real Hermes was offered exactly `patch, read_file,
  search_files, todo_list, web_extract, web_search, write_file`.
- **Tool-search bridge off.** With it on, Hermes adds `tool_search / tool_describe / tool_call`, which reach deferred
  tools; off, the model sees only the profile's tools.
- **Cards are not screen-scraped.** A new holder queue (mirroring `roof-open`) instead of drawing a menu for the
  scraper: typed, answerable from the phone, and usable by agents whose Bash output never reaches the PTY.
- **Hermes is a session kind, not a hosted agent.** `ownsTerminal` covers both; the hosted-connection setup
  (ae.hostedsession) is not involved.
- **Started with `roof hermes`** (roofd `create` with `kind: hermes`, adopted by the app). The New session sheet is
  unchanged for the POC.

## Measured (13 Dec, this Mac, mock model)

| Measure | Value | Spike |
|---|---|---|
| First start of a new profile | 133 s (Hermes prepares its venv) | 386 s first bootstrap |
| Warm start (initialize + session/new) | **3.2 s** | 5.1 s |
| Tools offered | 7, no terminal | 57 plugins, terminal on |
| System prompt | ~21.6k characters (estimate ~5–6k tokens; a real model will report it) | 13–17k tokens per call |
| Model calls per simple turn | 3 (answer, title, …) | |

Owner-run numbers (real model, Inbox timing, iPhone) go in [STATUS](STATUS.md).

## Tests

- `python3 -m unittest discover -s tests/acp_host` (16): gateway (key swap, bad token, allow-list, cap, ledger, probes,
  balance), launch (clean env, toolsets, locked config), ACP (deny / allow once, card kinds, approver crash = deny,
  client methods refused, no owner keys), host end to end with a fake agent.
- `swift test --filter AskCard` (11): card rules, Inbox buttons (no Always), runtime parsing; roofd end to end:
  blocked until answered, deny = 3, Shell cards off = 5, script runs with its exit code, changed script never runs,
  outside a session = 5.
- Full OneRoofCoreTests: 2,531 tests, 0 failures.

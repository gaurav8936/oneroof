# OpenCode and Goose with hosted models

OpenCode and Goose run the coding session on your Mac. Together AI, OpenRouter or Fireworks runs the model remotely. You do not need a local model or GPU.

## Set up a connection

1. Open Settings → Seats & accounts → Hosted coding.
2. Enter a connection name, provider and exact model ID. Choose the path to an external credential file; never paste a key into a model, argument or name field.
3. Open Runtime installation. Select Python 3.11+ with PyYAML, a kit containing `ae/hostedsession.py`, OpenCode 1.19.5 and Goose 1.57.0, and a private storage folder. These installations and your credential must be outside the repository the session edits.
4. Refresh catalogue prices for Together or OpenRouter. For Fireworks, enter verified rates from its official model page. Rates are USD per million input/output tokens; verify the date today.
5. There is no dollar ceiling (since 2.2.6-dev.24). One Roof reserves a worst-case estimate while a request is in flight, then records what the provider reports it cost; a failed request keeps its estimate. Your provider key's own limits are the only limits: One Roof sets no request count, request size, turn count or session time of its own, and one provider error fails only that request.
6. Save connection and runtime. Optional MCP settings import only reviewed server definitions, never other agent account settings.

## Start and continue

Open New session, choose OpenCode or Goose and the saved connection, and start at ~/Projects or in any repository, as with every other agent. At ~/Projects the kit, Python, the agent and the credential stay off limits to the agent's tools. Enter the opening message and launch. First launch prepares private native settings and verifies the pinned executable, guard and remaining budget. Provider authentication is checked when the first request is made.

Answer native permissions in the terminal or in the Inbox. Goose's approval menu shows all four of its options there (Allow once, Always Allow, Deny, Cancel), each pressing its own key. OpenCode's allow options can only be picked in its terminal because its selection is shown by color; its Reject works from the Inbox (it sends Escape). When either agent finishes a turn, it waits in the Inbox with what it said last and a reply box. Unknown menus stay manual. The normal composer sends follow-up messages into the same live conversation.

The session popover identifies provider/model and shows the request count, the spend the provider reported for answered requests, and separately the estimates still held for failed or in-flight requests. Reopening a running session reattaches; it does not send the opening twice. Closing or relaunching ends the live native conversation; relaunch starts a new one with retained budget counters. Save a handoff before ending important work.

Hosted objective steps require `agent`, exact `model` and `hosted_connection_id`. Hosted loops support one bounded round with native approvals. Timed/recurring paid starts remain disabled.

## Verified models

One connection per provider is enough. In New session, the connection's menu lists every model below for its provider; pick one per session. The connection's key and spend ledger stay the same; the session uses that model's listed prices. Settings › Hosted coding still accepts any exact model ID by hand.

Only open-weight coding models are listed (published weights; no commercial or API-only ones). Each row passed a check with **both** OpenCode and Goose through the supervised hosted session. Rows verified 2026-10-31: a reply, one real tool call (reading a file), and a follow-up answered from memory. Rows verified 2026-12-16 passed the **coding check**: in a small repo with a failing test, the agent fixed the bug through tool calls without touching the test, and the unchanged test then passed when run independently. Prices are USD per million input / output tokens: Together from its live catalogue on the verified date, OpenRouter from its live catalogue on 2026-12-16, Fireworks from its pricing pages. Check today's price on the provider before relying on it.

<!-- MODEL-TABLE-BEGIN -->
| Model | Provider | Model ID | Input $/M | Output $/M | Verified |
|---|---|---|---|---|---|
| GLM-5.3-Flash | Together AI | `zai-org/GLM-5.3-Flash` | $0.15 | $0.5 | 2026-10-31 |
| DeepSeek V4.1 Flash | Together AI | `deepseek-ai/DeepSeek-V4.1-Flash` | $0.3 | $1.2 | 2026-10-31 |
| gpt-oss-120b | Together AI | `openai/gpt-oss-120b` | $0.15 | $0.6 | 2026-10-31 |
| MiniMax M3 | Together AI | `MiniMaxAI/MiniMax-M3` | $0.3 | $1.2 | 2026-10-31 |
| GLM-5.3-Flash | Fireworks | `accounts/fireworks/models/glm-5p3-flash` | $0.15 | $0.5 | 2026-12-16 |
| GLM-5.3 | Fireworks | `accounts/fireworks/models/glm-5p3` | $1.4 | $4.4 | 2026-12-16 |
| Kimi K3 | Fireworks | `accounts/fireworks/models/kimi-k3` | $3 | $15 | 2026-12-16 |
| DeepSeek V4.1 Flash | Fireworks | `accounts/fireworks/models/deepseek-v4p1-flash` | $0.3 | $1.2 | 2026-12-16 |
| MiniMax M3 | Fireworks | `accounts/fireworks/models/minimax-m3` | $0.3 | $1.2 | 2026-12-16 |
| MiniMax M3.1 Flash | Fireworks | `accounts/fireworks/models/minimax-m3p1-flash` | $0.15 | $0.6 | 2026-12-16 |
| Inkling 2 Small | Fireworks | `accounts/fireworks/models/inkling-2-small` | $0.3 | $1 | 2026-12-16 |
| Nemotron Lightning 3.5 | Fireworks | `accounts/fireworks/models/nemotron-lightning-3p5-30b-a3b` | $0.05 | $0.2 | 2026-12-16 |
| HY4 Flash | Fireworks | `accounts/fireworks/models/hy4-flash` | $0.07 | $0.281 | 2026-12-16 |
| Muse Spark Open | Fireworks | `accounts/fireworks/models/muse-spark-open` | $1.25 | $4.25 | 2026-12-16 |
| gpt-oss-120b | Fireworks | `accounts/fireworks/models/gpt-oss-120b` | $0.15 | $0.6 | 2026-10-31 |
| GLM-5.3-Flash | OpenRouter | `z-ai/glm-5.3-flash` | $0.074 | $0.24 | 2026-10-31 |
| Qwen3-Coder-Next | OpenRouter | `qwen/qwen3-coder-next` | $0.12 | $0.8 | 2026-10-31 |
| Kimi K2.7 Code | OpenRouter | `moonshotai/kimi-k2.7-code` | $0.63 | $3.5 | 2026-10-31 |
| DeepSeek V4.1 Flash | OpenRouter | `deepseek/deepseek-v4.1-flash` | $0.05 | $0.48 | 2026-10-31 |
| gpt-oss-120b | OpenRouter | `openai/gpt-oss-120b` | $0.09 | $0.36 | 2026-10-31 |
| MiniMax M3 | OpenRouter | `minimax/minimax-m3` | $0.3 | $1.2 | 2026-10-31 |
<!-- MODEL-TABLE-END -->

Checked the same day and left out:

<!-- NOT-OFFERED-BEGIN -->
- Together AI `Qwen/Qwen3-Coder-Next-FP8`: the provider rejected the model for both agents (HTTP 400; not served on demand)
- Together AI `moonshotai/Kimi-K2.7-Code`: the provider rejected the model for both agents (HTTP 400; not served on demand)
- Fireworks `accounts/fireworks/models/inkling-2-mini`: failed the coding check on OpenCode twice (never edited the file; claimed python3 was blocked), 2026-12-16
- Fireworks `accounts/fireworks/models/qwen4-max`: no published open weights (API-only), so not an open-weight model, 2026-12-16
- OpenRouter `mistralai/devstral-2512`: OpenRouter no longer serves it (not in its catalogue, 2026-12-16)
<!-- NOT-OFFERED-END -->

## If launch is blocked

**Key missing.** When a route has no key (no connection, or its key file is gone or empty), New session says "<Provider> key missing" under the route and offers **Add <Provider> key…**. Paste the key there: One Roof saves it in its own private folder (`~/Library/Application Support/One Roof/HostedKeys/<provider>.key`, readable only by you; every hosted launch puts it under protected_read) and points the provider's connection at it, so Start works straight away.

**Not signed in.** When a subscription seat (Claude, Codex, Gemini, Kimi) has no sign-in, New session says "<Seat> is not signed in" where the seat is picked and offers **Sign in…**, which opens a terminal running that seat's own sign-in (for example `CODEX_HOME=~/.codex-2 codex login`).

Check the error first. Confirm the key file is readable, the model ID matches the provider, today's rates are verified, runtime paths are executable, the kit is outside the editable repo and the session has requests left. Never delete a ledger: it is the spend record. A changed guard requires repairing the managed installation. A provider error can still consume a reservation; consult the provider for final billing.

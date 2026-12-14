# Spike: Hermes Agent as a supervised session, one real errand

**Status:** DONE (2026-12-13) · **Workstream:** LAB-AGENT-FRAMEWORKS · **Issue:** LAB-3127

> **One line:** Hermes Agent ran a real errand on this Mac through a stand-in for One Roof: a clean environment, a
> capped key it never saw, and a typed approval for the file write. Denied, nothing was written and the agent said
> so; allowed once, the file appeared. Two runs cost about $0.34 at a deliberately high price list. One gap:
> **shell commands ran without asking**, so One Roof must gate Shell itself.

Raw material (not in git): the local data folder `agent-frameworks/spike/` (probe, proxy, JSONL logs, ledgers).

## Setup (isolated, nothing global)

- `git clone --depth 1 NousResearch/hermes-agent` (commit 405e2a59) into the local data folder (`agent-frameworks/hermes-agent`).
- Own home and runtime: `HERMES_HOME` and `HERMES_RUNTIME_DIR` under the local data folder (`agent-frameworks/hermes-home`),
  started through the repo's `scripts/run-in-hermes-env`. No install script, no rc-file edits, no `~/.hermes`.
- First bootstrap: **386 s, 2.1 GB**, with its own Python 3.14, Node, uv, Chromium and computer-use driver.
- Locked config: `updates.check false`, `model_catalog.enabled false`, `security.allow_lazy_installs false`,
  `approvals.mode manual`, `terminal.home_mode profile`, `skills.hub_sync false`.
- Launcher (`hermes.sh`): `env -i` plus an allow-list. The model endpoint is the proxy; the key is a throwaway token.

## What stood in for One Roof

| Piece | Spike stand-in | Becomes (design § 6, Stage 0) |
|---|---|---|
| ACP client | `acp_probe.py`: initialize, session/new, session/prompt; answers permission requests by policy; logs every frame | ACP holder in roofd |
| Model gateway | `cap_proxy.py`: loopback, throwaway token, real key read from a file, $ cap, model allow-list, ledger | Capped model gateway per profile |
| Inbox | The probe's `--policy deny` / `--policy allow_once` | Typed Inbox cards (Mac, iPhone, iPad) |

## Runs

| Run | Date | Model | Result |
|---|---|---|---|
| 1 · handshake | 12 Dec | none | `initialize` + `session/new` work; cold start 17.7 s, warm 5.1 s, peak RSS 270 MB |
| 2 · clean env | 12 Dec | none | Same, with `env -i`: the owner's shell keys no longer reach the agent |
| 3–4 · errand (OpenRouter) | 12 Dec | Claude Haiku 4.5 | Stopped at OpenRouter HTTP 402: account balance empty (key limit fine). 1 call, $0.014 |
| **5 · errand, write denied** | 13 Dec | DeepSeek V4.1 Flash (Fireworks) | Web search → `write_file` → **permission asked** → denied → file absent. Agent: it would not "route around that approval by writing via the shell" |
| **6 · errand, write allowed once** | 13 Dec | same | Web search → `terminal: date` → `terminal: curl open-meteo` → `write_file` → **permission asked** → allow once → file written, 3 lines, with source URL |

The errand: *find the current weather in San Francisco from the web, write a 3-line summary (conditions,
temperature, source URL) to `errand.md`.* Runs 5 and 6 took 20 s and 15 s end to end.

**Cost (runs 5–6):** 9 model calls, 108,773 prompt tokens, 1,664 completion tokens. Fireworks reports no cost, so
the proxy priced tokens at a deliberately high $3 in / $10 out per 1M: **$0.343**, under the $2 cap. The real bill is
lower. Calls took 0.5–2.6 s each.

## Findings for One Roof

1. **Clean environment is mandatory.** Run 1 inherited the owner's `OPENAI_API_KEY` and a messaging token. `env -i`
   plus an allow-list fixes it; One Roof's ACP launcher must never use a login shell.
2. **The capped gateway works as designed.** The agent only ever saw a loopback URL and a throwaway token; the
   proxy held the key, enforced the model allow-list and kept a per-call ledger. Upstreams are swappable
   (OpenRouter, Fireworks) with no change to the agent. When the upstream reports no cost, the gateway must price
   tokens itself.
3. **Approvals arrive typed and are honoured.** Each `write_file` raised `session/request_permission` with
   `allow_once` / `deny`; deny left no file and the agent reported the denial plainly instead of working around it.
4. **Gap: Shell is not gated by the agent.** In run 6, `terminal: date` and `terminal: curl …` (network) ran
   **without** a permission request, even with `approvals.mode manual` and a client that advertised
   `terminal: false`. Hermes uses its own terminal tool and only asks for commands it classes as dangerous.
   **Stage 0 must gate Shell in One Roof:** either remove the terminal toolset from the ACP profile, or route it
   through the host so every command becomes a Shell card. Unknown kinds always ask.
5. **Prompt size is the cost driver.** About 13–17k prompt tokens per call before any work (system prompt plus the
   tools of 57 default plugins). Stage 0 should start Hermes with an explicit small toolset
   (`platform_toolsets.acp`), which also shrinks the attack surface.
6. **Provider balance is a failure mode of its own.** Runs 3–4 failed on an empty account balance while the key's
   own limit had room. The gateway should check the upstream balance at session start and show it in Cost.
7. **ACP gives typed controls for free.** `session/new` returns `configOptions` (approval policy, model, effort)
   that become the session's header menus with no per-agent code.

## Next

- LAB-3145 (Stage 0) takes findings 1, 2, 4, 5 and 6 as acceptance points.
- Hermes is left pointed at the Fireworks proxy config (backed up in `hermes-home/config.yaml.bak-*`); nothing runs
  in the background.

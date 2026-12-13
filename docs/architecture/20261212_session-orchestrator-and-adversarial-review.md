# Session Orchestrator, Multi-Model Delegation & Closed-Loop Adversarial Review (`LAB-3139`)

**Status:** Shipped (One Roof 2.2.4) · **Date:** 2026-12-12 · **Workstream:** LAB-ONEROOF-v2.2.4

> **One line:** One Roof mirrors OpenAI Agents SDK primitives (Lead Orchestrator, Agents-as-Tools multi-model delegation with a subscription-first billing guard, and a bounded cross-family adversarial review loop) natively over `roofd`.

---

## 1. Research Summary: OpenAI Agents SDK vs. Anthropic Subagents vs. One Roof

To design One Roof's orchestrated coding-session loop cleanly, we evaluated the **OpenAI Agents SDK** (Python / TypeScript) and **Anthropic's Claude Agent SDK** against One Roof's multi-vendor desktop runtime (`roofd`):

| Pattern / Primitive | OpenAI Agents SDK | Anthropic Agent SDK | One Roof Native (`roofd` + `SessionOrchestration`) |
|---|---|---|---|
| **Core Loop** | `Runner` + `Sessions` (multi-turn state) | Hierarchical Orchestrator → Subagents | `roofd` live sessions + `SessionStoreV2` (SQLite) |
| **Subagent Invocation** | **`agent.as_tool()` ("Agents as Tools")**: parent invokes specialist as a nested tool and retains control | Isolated background subagents / agent teams | **Delegation Roster** (`ONEROOF_MAX_SUBAGENTS`, `ONEROOF_DELEGATION_ROSTER`) over `roof session` / `run-agent` in isolated git worktrees |
| **Control Transfer** | **Handoffs** (`transfer_to_<agent>`) | Task handoff between turns | Quota rotation + explicit cross-family review handoff |
| **Guardrails & Bounds** | **Input / Output Guardrails** + bounded turn limits to avoid infinite critique loops | Approval hooks + scoped permissions | **Billing guard** (subscription seats by default; explicit opt-in for metered API models) + **bounded review loop (`maxRounds = 3`)** + Rule 1 (no auto-push/merge) |
| **Cross-Vendor Subscriptions** | API-key only (OpenAI / LiteLLM) | Anthropic API / Claude Code only | **All vendor subscriptions (`Claude`, `Codex`, `Antigravity`, `Kimi`) + hosted open-weight APIs (`OpenCode`, `Goose`) under one orchestrator** |

### Key Architectural Decision
Mirror the **OpenAI Agents SDK primitives** (`Lead Orchestrator` + `Agents as Tools` + `Bounded Output Guardrail Review Loop`) **natively in One Roof (`Swift` / `OneRoofCore` + `AppModel`)** rather than embedding a Python/TS API-only SDK runtime:
1. Preserves **$0 API flat subscription execution** across Claude Max, Codex Plus/Pro, Antigravity, and Kimi Code.
2. Keeps every delegated helper and every adversarial review round **observable live** in One Roof's Sessions, Subagents, Review, and Inbox surfaces.
3. Remains **MCP / OpenAI Agents SDK compatible**: the `SessionOrchestration` contract (`Lead`, `DelegationRoster`, `ReviewLoop`) is cleanly serializable JSON so future MCP `ask_agent` / OpenAI Agents SDK bridges can plug directly into the same `roofd` bus.

---

## 2. The Three Pillars Implemented in `2.2.4-dev.7`

### Pillar 1 — `Auto (Best Fit)` in `New Session`
- Keeps the familiar **Where Are We / Team / Project / Issue / What should happen / Done when** session workflow intact.
- Adds **`Auto (Best Fit)`** as the first track on `New Session`: `Router.suggest` scores task kind + live 5h/7d seat headroom + routing policy and previews the chosen **Lead / Planner** + reason transparently before launch.

### Pillar 2 — Lead Planner + Bounded Multi-Model Delegation Roster
- Configurable delegation cap: **`Solo (0)` · `Up to 2` · `Up to 3` · `Up to 5`** coding agents.
- **Billing Guard (default ON):** Delegation pool draws only from **subscription seats** (`Claude`, `Codex`, `Antigravity`, `Kimi`) unless the user explicitly checks **`Include metered open-weight API models ($ cap)`**.
- One Roof injects a structured **Delegation Roster** into the Lead's opening prompt (and persists it in `Session.orchestration`), instructing the Lead to invoke authorized cross-vendor coding agents via `run-agent` / `roof session` in isolated git worktrees whenever independent parallel slices or specialist checks help.

### Pillar 3 — Closed-Loop Adversarial Review Orchestrator (Zero Extra Clicks)
- Available on **every** New Session (both `Auto` and manual model picks):
  - `Off` | **`Auto (different model family)`** | `Pick reviewer…` (with configurable `maxRounds`, default `3`).
- **State Machine (`ReviewLoopPhase`):**
  1. `awaitingDeliverable` — primary coding agent works on the task.
  2. Primary coder finishes a turn (`running → done`) AND target repo has a non-empty `git diff` / new commit since launch (or since the last reviewed snapshot):
     - Transition to `reviewing` (`round += 1`), write a deterministic review workspace under `scratchpad/review-loops/<sessionId>/round-<N>/`, and automatically spawn a **read-only cross-family adversarial reviewer session** (`parentSessionId = coder.id`) that writes its structured verdict file (`VERDICT: PASS` or `VERDICT: FINDINGS` with exact `file:line` critiques) to `verdict.md`.
  3. **When the reviewer finishes (`verdict.md` written or reviewer exits/completes):**
     - **`PASS`** → transition to **`passed` (`Verified ✓ · round N/max`)**, post a crisp completion note + desktop notification, stop loop.
     - **`FINDINGS` and `round < maxRounds`** → transition to **`fixing`**, automatically send the reviewer's structured findings back into the **live primary coding session** (`runtime.send`), and wait for the coder's next finished turn to trigger Round `N + 1`!
     - **`FINDINGS` and `round >= maxRounds`** → transition to **`needsDecision`**, halt the loop deterministically (never loops infinitely), and surface findings in the session header & Inbox so the owner decides next steps.
  4. **Manual controls always available on the session:** `Run review now`, `Pause loop`, `Stop loop`, and `Open reviewer session` — zero lock-in, full human-in-the-loop control.

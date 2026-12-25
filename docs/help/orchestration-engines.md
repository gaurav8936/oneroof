# Orchestration engines

**Settings › Permissions › Orchestration engine** picks which engine decides a session's review loop. There are three:

| Engine | What decides | Needs |
|---|---|---|
| **One Roof native (default)** | One Roof's own Swift engine, as always. | Nothing |
| **OpenAI Agents SDK** | The OpenAI Agents SDK: an agent whose tools are the loop's decisions, run by the SDK's Runner, checked by an output guardrail, kept in a SQLite session. Its model is a One Roof policy, so it makes no API calls and costs nothing. | The runtime (below) |
| **LangGraph** | A LangGraph StateGraph: the event is routed along the graph's edges, and every decision is checkpointed in SQLite, so it can be replayed. | The runtime (below) |

## What changes and what does not

Every engine starts the same sessions you can see: the lead and its reviewers, in the session list, under the lead. One Roof still notices each change, launches the reviewers, reads their verdicts and types findings into the lead. Only the decisions move to the engine:

- **A change was made:** start a review round, or wait (a round is running, the change was already reviewed, or the round limit is reached).
- **Every reviewer answered:** pass, send the findings back to the lead (rounds left), or ask you (out of rounds, or a reviewer failed).

All three use the same rules, so the same change and the same verdicts lead to the same result on every engine.

## Where you see it

- The review pill on the session's tab names the engine ("Review 1/3 · LangGraph").
- Its popover shows **ENGINE** and the latest decisions with their reasons.
- Each session keeps its decisions (`engineDecisions` on the session). The opt-in engines also keep their own record in `~/Library/Application Support/One Roof/Orchestration/review-engines.sqlite`.

## Pinned per session

A session keeps the engine it started on. Changing the setting affects only sessions started after it, so a running review never changes engine halfway. Sessions started before this setting existed run on native.

## The runtime, and the fallback

The two opt-in engines run in the optional Python runtime, `oneroof-orch` (`orchestration/` in the One Roof repo; `uv sync` there makes `orchestration/.venv/bin/oneroof-orch`, or set `ONEROOF_ORCH_BIN` to its path). The setting's line says whether it is available and which versions it has.

- **Missing or old runtime when a session starts:** the session starts on One Roof native, with a notice in its review popover saying why.
- **The runtime fails during a session:** that session's review **pauses** with the reason in the popover. It never switches engine silently. Fix the runtime and press Resume, or start a new session on native.

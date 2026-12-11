# Decision: observability — OpenTelemetry GenAI spans, a local store on the Mac, optional export to a self-hosted Langfuse

**Status:** DECIDED (owner, 2026-12-10; recorded by the agent) · **Date:** 2026-12-10 · **Workstream:** LAB-ONEROOF-v2.2.0 · **Linear:** LAB-2993 (umbrella LAB-2965)

> **One line:** One Roof records what it and the agents do as OpenTelemetry spans named after the GenAI semantic conventions, keeps them in a local store on the Mac that is always on, and can export them over OTLP to a self-hosted Langfuse the owner connects (off by default); PostHog stays on the websites only.

## Context

On 9 Dec the 2.1.8 release gate failed on a slowdown that came from the Mac's state (disk pressure), and nothing had recorded that state (LAB-2949). One Roof and the agents were not instrumented: cost, errors, tool calls and loops were visible only in each agent's own transcript. The owner has used Langfuse before and asked for observability "at every level". The owner's words on 10 Dec: "Live views on local is fine. PostHog for the sites is fine."

## Options

| Option | For | Against |
|---|---|---|
| (a) Langfuse as the only store (self-hosted, required) | rich UI, evals, sessions | a server (Postgres, ClickHouse, Redis, S3) must run before One Roof records anything; nothing works offline |
| **(b) A local store on the Mac, always on, plus an optional OTLP export** | works with no server; One Roof's own Trace place shows it; one switch sends the same spans to Langfuse | two places to look when export is on |
| (c) PostHog for the app too | already used for the sites | product analytics, not traces; would send agent data to a third party |

## Decision

**(b).**

- **Trace model:** OpenTelemetry spans (32-hex trace id, 16-hex span id, parent, name, kind, start, end, status, attributes). Attribute names follow the OpenTelemetry **GenAI semantic conventions** where one exists (`gen_ai.operation.name` = `invoke_agent` · `chat` · `execute_tool`, `gen_ai.request.model`, `gen_ai.usage.input_tokens` / `output_tokens`, `gen_ai.tool.name`, `gen_ai.tool.call.id`, `gen_ai.conversation.id`, `error.type`) and `oneroof.*` otherwise (cache tokens, estimated cost, account, payloads, redaction count). Code: `app/Sources/OneRoofCore/Telemetry/TraceSpan.swift` (`SpanKeys`).
- **Local store, always on:** JSON lines in `~/Library/Application Support/One Roof/telemetry/` (`spans-<day>-<writer>.jsonl`, `metrics-<day>-<writer>.jsonl`), one file per day per process (the app, roofd), written in batches (every 5 s or 64 spans, one `O_APPEND` write each). Kept 14 days by default (Trace › Settings). A test run with its own store (`ONEROOF_STORE`) or a test roofd (`ROOFD_DIR`) writes beside that store instead, never into the owner's.
- **What is recorded:** the app (launch, place opens, session launches, Linear calls as tool spans, alerts, exports), roofd (each session from start to exit, each loop run), agent transcripts (Claude Code, Codex, Kimi: one trace per session, one span per turn with tokens, cache and an estimated cost, one child span per tool call), and anything another lane records through the span API (`Tracer.shared`, `TracedToolCall`).
- **Privacy:** redaction runs before a span is stored (keys, tokens, URL passwords, private keys, emails, the owner's own patterns), payloads are cut at 2,000 characters, Clear all deletes everything. Transcripts are read, never written.
- **Export (optional, off by default):** OTLP/HTTP with a JSON body to `<base>/api/public/otel/v1/traces`, `Authorization: Basic base64(public key:secret key)`, batches of 500, each span sent once. The base URL and public key are in `telemetry/settings.json`; the secret key is in the Keychain. Payloads leave the Mac only when "Also send payloads" is on. Proven against a local stub receiver (a test fixture: `OTLPExportTests`, `app/scripts/test/otlp-stub.py`); connecting the owner's real Langfuse is the owner's step.
- **PostHog:** the websites only, never the app.

## Consequences

- One Roof's Trace place (Traces, Cost, Settings) and the Machine page read the local store, whether or not Langfuse runs.
- Cost is an estimate from list prices per million tokens (Anthropic's, checked 2026-12-10; the owner can add others in `telemetry/prices.json`); subscription seats are not billed per token. A model with no price says "no price", never a guess.
- Every gate and A/B run records the Mac's state (`env.json` `machine`, LAB-2999), so a slowdown from the machine is on record next to the numbers.
- Not in this decision: Langfuse's own dashboards and evals (they come with the owner's instance), an Inbox item per alert (alerts use the notification path for now), Factory and experiment-run spans (the lanes that own them call the span API).

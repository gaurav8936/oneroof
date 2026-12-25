# One Roof help: Observability, the Trace place and the span API

**Status:** LIVE (next release, 2.2.0) · **Date:** 2026-12-10 · **Linear:** LAB-2965 (LAB-2993–2999)

> **One line:** One Roof records what it, roofd, your agents and the studio systems do as traces (OpenTelemetry spans), keeps them on this Mac, and shows them in **Trace** (⌃⌘9: Traces, Cost, Settings) and on the **Resources** page; it can also send them to your own Langfuse.

## What is recorded

| Where | Spans |
|---|---|
| One Roof | `app.launch` (from the process start), `place.open <place>` (click to page built), `session.launch`, every Linear call (`execute_tool linear.graphql`), alerts, exports |
| roofd | `session <name>` from the program's start to its exit (exit code or signal), `loop.run <loop>` per loop run (failed runs are errors) |
| Agents | One trace per Claude Code, Codex or Kimi session from the last 7 days: `invoke_agent` (the session) → `turn n · <your ask>` (tokens in and out, cache reads and writes, model, estimated cost) → `execute_tool <name>` (arguments, result, size, how long, error) |
| Studio systems | Whatever Factory, Experiments, Tools and other places record through the span API (below) |

Metrics: each seat's quota percent and the number of running sessions, once a minute.

Everything is written to `~/Library/Application Support/One Roof/telemetry/` as JSON lines, one file per day. Agent transcripts are read in place, read-only, and only the files that changed are read again.

## Trace › Traces

The list on the left has every trace, newest first: its name, when, how long, tool calls, estimated cost and an error count. **Show** filters (All · Agents · One Roof · Studio and tools · Errors); the field finds a trace by name or account. Pick a trace and the **waterfall** shows its spans as bars on one time line, children indented under their parent: agent turns in the accent colour, tool calls green, errors red. Click a bar to see the span below: its status and error, its **input and output** (already redacted: a line says how many items were taken out), and every attribute.

## Trace › Cost

Today's and the last 7 days' estimated cost, errors and tool calls in the last 24 hours, then: **cost per day, account and model**, **errors per agent and tool** (with the last message), the **slowest tools** by p95, **quota burn** (each seat's percent now and how fast it rose in the last hour), and **loop runs** (runs and failures). Costs are estimates from list prices per million tokens; a subscription seat is not billed per token. A model without a price says "no price": put your own prices in `telemetry/prices.json`, for example `{"gpt-5.3-codex": {"input": 1.25, "output": 10, "cacheRead": 0.125}}`.

## Resources: Agents and tools

The Resources page (⌃⌘5) has a card under its tiles: estimated cost today, errors in the last 24 hours, the top rows of cost, errors, slow tools and quota burn, and **Open Trace**.

## Alerts

Once a minute One Roof checks four lines and posts a macOS notification (the same permission as the other notifications; a click opens Trace):

- agent cost today over $50,
- 20 errors in an hour,
- a tool call slower than 120 s,
- a seat over 90 % of its window.

Change or turn off each in **Trace › Settings › Alerts** (0 turns one off). Each fires once per day (cost, quota), per hour (errors) or per call (slow tool).

## Privacy: what stays on the Mac

- **Redaction runs before a span is stored**, so what is stored, and what any export sends, is already redacted: API keys and tokens (OpenAI, GitHub, Slack and AWS keys, JWTs, Bearer headers, key=…), passwords in addresses, private keys, email addresses, and your own patterns (regular expressions, one per line). Each becomes `[redacted:<kind>]`. **Try it** shows what a line becomes.
- Payloads are cut at 2,000 characters (change it in Settings).
- Spans and metrics are **kept forever** by default (ONR-101). Turning off **Keep spans forever** is an opt-in limit (1–180 days); a limit you set before ONR-101 other than the old 14-day default is kept. **Clear all** deletes every span, metric and agent trace on this Mac; your settings and your agents' own transcripts stay.
- Nothing leaves the Mac unless you turn on the export. PostHog is used for the websites only, never in the app.
- A test run (its own store) or a test roofd writes its spans beside that store, never into yours.

## Send traces to your own Langfuse (optional)

Off by default. To connect a self-hosted Langfuse:

1. In Langfuse, open your project's **Settings › API keys** and create a key pair (a public key `pk-lf-…` and a secret key `sk-lf-…`).
2. In One Roof, open **Trace › Settings › Export to Langfuse** and turn on **Send traces to my self-hosted Langfuse**.
3. **Langfuse address:** your instance's base address, for example `http://localhost:3000`.
4. **Public key:** paste `pk-lf-…`. **Secret key:** paste `sk-lf-…` and press **Save key** (it is kept in the Keychain, never in a file).
5. Press **Send now**. The line at the top of Settings says how many spans went and the HTTP status. After that One Roof sends new spans once a minute; each span is sent once.

Spans go to `<address>/api/public/otel/v1/traces` over OTLP/HTTP (JSON) with your keys as Basic auth, one resource per source (`one-roof-app`, `one-roof-roofd`, `one-roof-agent`, `one-roof-studio`). Without **Also send payloads**, only names, times, tokens, cost and errors leave the Mac.

## For lanes and places: the span API

Any code in One Roof (OneRoofCore or the app) records through `Tracer.shared`. A span:

```swift
let run = Tracer.shared.begin("factory.run", source: .studio, attributes: ["oneroof.recipe": "maker-checker"])
run.set("oneroof.rounds", 2)
run.end()                                  // or run.end(error: "budget used up")
```

A tool call (one span per call, the same shape for agents and studio systems):

```swift
Tracer.shared.toolCall(TracedToolCall(
    system: "factory",                     // who called it: factory · experiments · tools · one-roof …
    tool: "swift test",                    // what was called
    arguments: "--filter X", result: output,   // redacted and cut before they are stored
    start: t0, end: Date(), error: nil,    // an error string makes the span an error
    parent: run.context,                   // hang it under a run (or nil for its own trace)
    source: .studio))
```

Also: `Tracer.shared.span("name") { s in … }` (ends the span, and marks a thrown error), `Tracer.shared.event("name", start:, end:)` for something that already happened, and `Tracer.shared.metric("name", value)`. Recording is cheap: spans queue in memory and are written every 5 s or every 64 spans. Attribute names: use the `SpanKeys` constants (`gen_ai.*` from the OpenTelemetry GenAI conventions, `oneroof.*` otherwise). Put user text in `SpanKeys.input` / `SpanKeys.output` only: those are the fields that are redacted.

## Release gate: the Mac's state (env.json)

Every `oneroof-test` run samples the Mac at the start and every 30 s: free disk, disk I/O (MB/s), load average, process count, mdworker count, Spotlight CPU, swap. The summary is in the run's `env.json` under `machine`, each journey run (`run-app.sh`, also used by the targeted A/B) writes its own `env.json` snapshot, and the report shows the numbers under **Regressions**. When the Mac was busy (under 20 GB free, over 150 MB/s disk I/O, load over 20, more than 6 mdworkers, Spotlight over 80 % CPU, or over 6 GB swap) the report says so, and next to a regression it says the regression may come from the machine. `python3 app/scripts/test/machine_context.py snapshot` prints one sample.

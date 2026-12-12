# Agents that do things: the landscape

**Status:** DRAFT for owner review · **Date:** 2026-12-12 · **Workstream:** LAB-AGENT-FRAMEWORKS (P0 · Landscape, LAB-3122, LAB-3123)

> **One line:** The do-things agents fall into two groups. One group runs on your Mac and speaks open protocols
> (Hermes Agent, OpenClaw): One Roof can host and supervise these today. The other runs only in a vendor's cloud
> (Meta Muse, OpenAI dots, Manus, ChatGPT agent): One Roof can only point at these and watch what they post.

All facts were checked on 2026-12-12. Sources are at the end. **UNVERIFIED** marks a claim from a single
secondary source that has not been re-checked.

## What "Muse" and "Dots" are (LAB-3123)

The names came by voice. Both are real products:

- **Muse = Meta Muse.** Meta's personal agent, launched 8 Sep 2026 in the US on iOS, Android and muse.ai, running
  on the Muse Spark model. It sends emails, books travel, fills forms and buys things (checkout through Link by
  Stripe). It runs in a per-person "Muse Secure VM", where a separate **Sentinel** agent must approve anything that
  reaches the internet. Plans: Power $20/mo, Maximum $100/mo.
- **Dots = OpenAI dots.** Always-on agents launched at DevDay on 29 Sep 2026, running on GPT-6 Astra. Each dot
  has its own cloud computer and browser and 4,000+ app plugins. In the background a dot can only **read** from
  your apps; anything that writes needs your approval. Available to ChatGPT Pro, Business Premium and Enterprise,
  with the first dot included.

Neither has a public API or local runtime that a Mac app can drive (none found on 2026-12-12).

## The two groups

### Group A: local, open, can be hosted by One Roof

| | **Hermes Agent** (Nous Research) | **OpenClaw** (ex-Clawdbot / Moltbot) |
|---|---|---|
| Licence | MIT | Open source (the core licence was not confirmed in primary docs: **UNVERIFIED**); the `openclaw/agent-skills` repo is MIT |
| Runs as | Python CLI + a **gateway daemon** | Node CLI + a **Gateway** (WebSocket, default port 18789) |
| Channels | 16+ through the gateway: Telegram, Discord, Slack, WhatsApp, Signal, Matrix, email … | 10+: Telegram, WhatsApp, Discord, Slack, Signal, iMessage, Teams, Google Chat, Matrix … |
| Memory | Persistent, in its home folder (`~/.hermes/memories`, already noted in our `adding-an-agent.md`) | Persistent, per agent, in its state folder |
| Scheduler | Built-in cron; the gateway ticks every 60 s and runs each job in an isolated session, delivering results to a channel | Cron jobs in the Gateway |
| Skills | **agentskills.io / SKILL.md compatible** | **AgentSkills compatible** (SKILL.md + YAML frontmatter) |
| Tools | MCP client (connects to MCP servers, filters tools), browser, web, vision, sub-agents | Browser, home automation, voice, ClawHub skills |
| **ACP** | **Yes**: runs inside ACP editors (Zed, JetBrains, VS Code) | **Yes**: `openclaw acp` serves ACP over stdio and forwards to a Gateway session; `--session agent:<id>:<key>`, `--url wss://…`, `--token-file` |
| Models | BYOK, 200+ models | BYOK (Claude, OpenAI, Gemini, DeepSeek …) |
| Safety record | No incidents found | **ClawHub marketplace malware**: hundreds of malicious skills documented through 2026 (Dark Reading, Bitdefender; counts vary by report). VirusTotal scanning was added in Feb 2026, but the risk remains. Rule: **never install from ClawHub** |

**Why this matters for One Roof:** both agents speak **ACP (Agent Client Protocol)**, JSON-RPC over stdio. Through
it a host gets typed events (`session/update`, with `tool_call_update` in ACP v2) and **typed permission requests**
(`session/request_permission`, which in v2 has a title and a structured subject). A host doesn't need to
screen-scrape them: it gets structured questions it can put in the Inbox and answer from the phone. Both also read
the same SKILL.md skills that One Roof's kit already syncs (`tools/sync-skills.sh` already links skills into
`~/.hermes`).

Other local options worth knowing (from the research lane):
- **Claude Agent SDK** (Anthropic): a library rather than a product. It has hooks, permissions, MCP, skills, and
  computer and browser tools. It is the obvious engine if One Roof ever builds its own do-things agent.
- **Agent Zero** (MIT, Docker Linux desktop) and **Open Interpreter** (Apache 2.0, Rust rewrite in 2026): both
  can be hosted, but they are less suited to always-on use than Hermes or OpenClaw.
- **browser-use** (MIT): a browser-automation library. It could be a tool, but it is not an agent to host.

### Group B: cloud-only; One Roof can link and watch, not host

| | Meta Muse | OpenAI dots | Manus | ChatGPT agent / Operator | Perplexity Comet |
|---|---|---|---|---|---|
| Where it runs | Muse Secure VM (Meta) | Own cloud computer (OpenAI) | Cloud | ChatGPT | Comet browser |
| Approvals | Sentinel agent gates egress | Writes need approval; some tasks always the user's | Per task (**UNVERIFIED**) | User-driven | "Take control" prompt |
| Reachable by a host | No API found | No dots API found; dots appear **in Slack and Teams** | Ownership changed in 2025–26; API **UNVERIFIED** | No | No |
| Cost model | $20 / $100 per month | In ChatGPT Pro / Business Premium | **UNVERIFIED** | ChatGPT Pro | Free + Max |

**What One Roof can honestly do with these:** show them as **remote seats** (name, plan, monthly cost, a link to
open them), and, where they post into a place we already read (dots in Slack), show their posts and approvals
next to everything else. That is watching, not supervising.

## Standards that matter

| Standard | What it is | Role in One Roof |
|---|---|---|
| **ACP** (Agent Client Protocol, Zed; JetBrains and others; Apache-2.0) | JSON-RPC 2.0 over stdio between a client (editor/host) and an agent: sessions, streamed updates, tool calls, permission requests. v2 is out. | **The hosting protocol.** One Roof becomes an ACP client. Hermes and OpenClaw speak it; so do Claude Code (adapter), Codex, Gemini CLI and Goose per the research lane |
| **MCP** | Tools and data for agents (Linux Foundation, Agentic AI Foundation) | One Roof can **serve** an MCP server (Inbox, approvals, loops, costs) that hosted agents call. One Roof only reads MCP configs today (`MCPImport.swift`) |
| **Agent Skills / SKILL.md** | Portable skill folders | **Shared skills**: the kit's curated skills work in Hermes and OpenClaw as they are |
| **AGENTS.md** | Always-on project instructions | Already used by the kit; include it in agent homes |
| **A2A** | Agent-to-agent delegation | Not needed for v1 |

## Takeaways

1. **Host Group A over ACP.** It gives structured status, questions and approvals for free, and the same client
   later can replace screen-scraping for the coding agents too.
2. **Hermes Agent first, OpenClaw second.** Hermes is MIT, has no marketplace incident, and is already partly
   in the kit (skills and guard). OpenClaw has the larger following and more channels but a live supply-chain risk.
   We would host it only with curated skills and ClawHub blocked.
3. **Group B = remote seats + watching.** Don't build against APIs that don't exist. Revisit if Meta or OpenAI
   publish one.
4. **Their gateways and cron are a second surface.** An always-on agent is a daemon, not a session. One Roof needs
   a "resident agent" concept: start and stop it, its health, its cron jobs shown with Loops, and its channels.

## Sources (checked 2026-12-12)

- Meta Muse: [about.fb.com announcement](https://about.fb.com/news/2026/09/introducing-muse-personal-ai-agent/) ·
  [Axios](https://axios.com/2026/09/08/meta-debuts-muse-personal-ai-agent) ·
  [TechCrunch](https://techcrunch.com/2026/09/08/meta-debuts-its-muse-ai-agent-will-consumers-trust-it/)
- OpenAI dots: [The Next Web](https://thenextweb.com/news/openai-dots-always-on-ai-agents-cloud-computers-devday) ·
  [TechCrunch](https://techcrunch.com/2026/09/29/openai-launches-dots-its-bubbly-agentic-avatar/) ·
  [Axios](https://www.axios.com/2026/09/29/openai-dev-day-2026-dots-space-sol) ·
  [Decrypt](https://decrypt.co/379584/openai-gave-ai-agents-their-own-computers-devday-2026-everything-announced)
- OpenClaw ACP: [docs.openclaw.ai/cli/acp](https://docs.openclaw.ai/cli/acp) · skills:
  [docs.openclaw.ai/tools/skills](https://docs.openclaw.ai/th/tools/skills) ·
  [github.com/openclaw/agent-skills](https://github.com/openclaw/agent-skills) · malware:
  [Dark Reading](https://darkreading.com/cyber-risk/malicious-openclaw-skills-clawhub-threaten-ai-supply-chain)
- Hermes Agent: [docs](https://hermes-agent.nousresearch.com/docs) ·
  [skills](https://hermes-agent.nousresearch.com/docs/user-guide/features/skills) ·
  [cron](https://hermes-agent.nousresearch.com/docs/user-guide/features/cron) ·
  [repo](https://github.com/NousResearch/hermes-agent)
- ACP: [tool calls](https://agentclientprotocol.com/protocol/tool-calls) ·
  [v2 permission requests](https://agentclientprotocol.com/rfds/v2/permission-requests) · [zed.dev/acp](https://zed.dev/acp)
- Agent Skills: [Anthropic engineering](https://www.anthropic.com/engineering/equipping-agents-for-the-real-world-with-agent-skills)
- Group A extras and Group B rows other than Muse and dots: research lane report, 2026-12-12 (sources: the
  [Agent Zero](https://github.com/agent0ai/agent-zero), [browser-use](https://github.com/Browser-Use/browser-use)
  and [Open Interpreter](https://github.com/openinterpreter/open-interpreter) repos and the
  [Claude Agent SDK docs](https://code.claude.com/docs/en/agent-sdk/overview)).
